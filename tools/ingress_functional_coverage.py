"""Stream only successful production observations through the frozen SV sampler."""

import json
from pathlib import Path
import shutil
import sys

from evidence import Case, completed, output, sha

PREPARATION = Path('dv/ingress_preparation')
CROSS_TOP = 'ingress_cross_top'
SOURCES = ('ingress_raw_pkg', 'ingress_e2e_pkg', 'ingress_policy_pkg', 'ingress_oracle_pkg',
           'ingress_coverage_pkg', 'ingress_live_fixture_pkg', CROSS_TOP)


def functional_comparison(run, args, root, configuration, profile, random_workloads):
    traces = []
    for case in run.cases:
        info = case.data
        trace = info['artifacts'].get('ingress_trace')
        if (info['test'].startswith(configuration + '-') and info.get('result') == 'PASS' and
                trace and not info['test'].endswith('-replay') and not info.get('mutation')):
            traces.append({'observations': trace,
                           'random': info['parameters']['workload'] in random_workloads})
    return compare_checked_traces(run, args, root, configuration, profile, traces)


def archived_observations(directory, root, configuration, archive_dv, rtl, partitions, random_workloads):
    """Validate every checked baseline and replay before admitting archived traces."""
    sources = [PREPARATION / (name + '.sv') for name in SOURCES]
    sources.append(PREPARATION / 'coverage_stream.py')
    digests = {str(source): sha(root / source) for source in sources}
    keys = ('dv_revision', 'production_revision', 'effective_tree')
    required = {}
    for part, workloads in partitions.items():
        names = {}
        for workload, seed, edges, replay in workloads:
            name = f'{configuration}-{workload}-{seed}'
            parameters = {'workload': workload, 'seed': seed, 'active_edges': edges}
            names[name] = (parameters, False)
            if replay:
                names[f'{name}-replay'] = (parameters, True)
        required[part] = names
    traces = []
    seen = set()
    effective_tree = None
    for path in sorted(directory.rglob('candidate-identity/manifest.json')):
        run_path = path.parent.parent
        part = next(iter(partitions)) if len(partitions) == 1 else run_path.parent.parent.name.rsplit('-', 1)[-1]
        if part in seen or part not in required:
            raise ValueError(f'Unexpected or duplicate observation partition {part}')
        seen.add(part)
        binding = json.loads(path.read_text())
        identity = [binding[key] for key in keys]
        if (binding['result'] != 'PASS' or binding['dirty'] or identity[:2] != [archive_dv, rtl]
                or (effective_tree is not None and identity[2] != effective_tree)
                or any(binding['source_digests'].get(source) != digest for source, digest in digests.items())):
            raise ValueError(f'Archived candidate or frozen reader identity mismatch in {part}')
        effective_tree = identity[2]
        expected_names = set(required[part])
        actual = {child.name for child in run_path.iterdir() if child.is_dir() and
                  child.name.startswith(f'{configuration}-') and
                  child.name not in {f'{configuration}-build', f'{configuration}-functional-build',
                                     f'{configuration}-functional-comparison'}}
        if actual != expected_names:
            raise ValueError(f'Unexpected archived case set for {configuration}/{part}')
        for name, (parameters, replay) in required[part].items():
            data = json.loads((run_path / name / 'manifest.json').read_text())
            filenames = ['observations.hex.gz']
            if configuration.startswith(('store-', 'external-ram-')):
                filenames.append('transport.hex.gz')
            if (data['result'] != 'PASS' or data['dirty'] or data['test'] != name or data.get('mutation') or
                    data['parameters'] != parameters or [data[key] for key in keys] != identity or
                    any(not (run_path / name / file).is_file() or not (run_path / name / file).stat().st_size
                        for file in filenames)):
                raise ValueError(f'Unchecked or mismatched archived case {name}')
            if not replay:
                traces.append({'observations': str(run_path / name / filenames[0]),
                               'random': parameters['workload'] in random_workloads})
    if seen != set(required):
        raise ValueError(f'Missing archived observation partitions {sorted(set(required) - seen)}')
    return traces, effective_tree


def compare_checked_traces(run, args, root, configuration, profile, traces):
    if not ({info['random'] for info in traces} == {False, True}):
        Case(run, configuration + '-functional-comparison').finish(
            'NOT_RUN', 'Both checked directed and random observations are required')
        return

    build = Case(run, configuration + '-functional-build')
    obj = build.path / 'obj'
    binary = build.path / f'V{CROSS_TOP}'
    sources = ['rtl/include/multi_egress/tm_multi_fixed.sv',
               *(str(PREPARATION / (source + '.sv')) for source in SOURCES)]
    step = build.execute([
        'verilator', '--binary', '--assert', '--top-module', CROSS_TOP, '-GPRODUCTION=1',
        '--Mdir', obj, '-j', str(args.jobs), '-MAKEFLAGS', 'OPT_FAST=-O0',
        f'-I{PREPARATION}', *sources,
    ], timeout=args.build_timeout, cwd=root, stem='compile')
    compiled = obj / binary.name
    if step['result'] != 'PASS' or not compiled.is_file():
        build.finish('TOOL_ERROR' if step['result'] == 'PASS' else step['result'],
                     step['first_failure'] or 'No executable cross reader')
        return
    compiled.replace(binary)
    shutil.rmtree(obj)
    build.finish('PASS', source_order=sources)

    case = Case(run, configuration + '-functional-comparison')
    listing = case.path / 'checked-production-inputs.json'
    listing.write_text(json.dumps(traces, indent=2) + '\n')
    step = case.execute([sys.executable, root / PREPARATION / 'coverage_stream.py',
                         binary, listing, case.path, str(profile)], timeout=args.timeout,
                        cwd=root, stem='compare-frozen')
    result, reason = completed(step, 'TM20_FROZEN_CROSS_COMPARISON')
    report = case.path / 'component-coverage.jsonl'
    outputs = {'inputs': str(listing), 'comparison': str(report)}
    if result == 'PASS' and (not report.is_file() or not report.stat().st_size):
        result, reason = 'TOOL_ERROR', 'Missing the frozen SV coverage report'
    collected = result == 'PASS'
    if result == 'PASS':
        for line in output(step).splitlines():
            if line.startswith('TM18_COMPONENT_HIT_COUNTS'):
                print(line, flush=True)
        result, reason = 'INCONCLUSIVE', 'Production mandatory-bin and reachable-denominator review remains open'
    case.finish(result, reason, artifacts=outputs, observations_collected=collected, input_count=len(traces))
    return case if collected else None


def finish_collection(run, expected_cases, comparison, expected_inputs):
    observed = {case.data['test'] for case in run.cases}
    input_count = comparison.data['input_count'] if comparison is not None else 0
    collected = (comparison is not None and comparison.data.get('observations_collected')
                 and comparison.data['result'] == 'INCONCLUSIVE' and input_count == expected_inputs)
    execution_ok = (collected and observed == expected_cases
                    and len(run.cases) == len(expected_cases)
                    and all(case.data.get('result') == 'PASS' for case in run.cases if case is not comparison))
    if not execution_ok and all(case.data.get('result') in ('PASS', 'INCONCLUSIVE') for case in run.cases):
        Case(run, 'collection-validation').finish('NOT_RUN', 'Incomplete registered simulation or observation set')
    run.finish()
    collection = dict(schema_version=1, execution_result='PASS' if execution_ok else 'INCOMPLETE',
                      functional_observations='PASS' if collected else 'INCOMPLETE', functional_coverage='INCONCLUSIVE',
                      functional_inputs={'completed': input_count, 'required': expected_inputs},
                      native_coverage='NOT_RUN', production_qualification='NOT_RUN',
                      missing_cases=sorted(expected_cases - observed), unexpected_cases=sorted(observed - expected_cases),
                      run_summary='summary.json')
    result_path = run.path / 'collection-summary.json'
    result_path.write_text(json.dumps(collection, indent=2) + '\n')
    print(f'Partial simulation execution {collection["execution_result"]}: {result_path}', flush=True)
    return 0 if execution_ok else 1
