"""Stream only successful production observations through the frozen SV sampler."""

import json
from pathlib import Path
import re
import shutil
import sys

from evidence import Case, completed, output, sha

PREPARATION = Path('dv/ingress_preparation')
CROSS_TOP = 'ingress_cross_top'
ACCEPTANCE = Path('dv/multi_egress_ingress/ingress_coverage_acceptance.svh')
APPLICABILITY_PROOF_RTL = '93aa7e8262b7733addc23b9d9189385547d41115'
COMPOSITION_DIRECTED_CASES = ('publication_singleton', 'three_link_overlap')
SOURCES = ('ingress_raw_pkg', 'ingress_e2e_pkg', 'ingress_policy_pkg', 'ingress_oracle_pkg',
           'ingress_coverage_pkg', 'ingress_live_fixture_pkg', CROSS_TOP)
READER_INPUTS = [*(PREPARATION / (source + '.sv') for source in SOURCES),
                 *(PREPARATION / source for source in ('coverage_stream.py', 'ingress_cross_samples.svh',
                                                        'ingress_structural_coverage.svh'))]


def functional_comparison(run, args, root, configuration, profile, random_workloads):
    traces = []
    for case in run.cases:
        info = case.data
        trace = info['artifacts'].get('ingress_trace')
        if (info['test'].startswith(configuration + '-') and info.get('result') == 'PASS' and
                trace and not info['test'].endswith('-replay') and not info.get('mutation')):
            entry = {'observations': trace, 'random': info['parameters']['workload'] in random_workloads}
            if configuration.startswith(('store-', 'external-ram-')):
                observation = info['artifacts'].get('functional_observations')
                if observation:
                    entry['composition'] = observation
                elif info['parameters']['workload'] in COMPOSITION_DIRECTED_CASES:
                    raise ValueError(f"Missing checked production composition file for {info['test']}")
            traces.append(entry)
    return compare_checked_traces(run, args, root, configuration, profile, traces)


def archived_observations(directory, root, configuration, archive_dv, rtl, partitions, random_workloads):
    """Validate every checked baseline and replay before admitting archived traces."""
    digests = {str(source): sha(root / source) for source in READER_INPUTS}
    keys = ('dv_revision', 'production_revision', 'effective_tree')
    required = {}
    case_names = set()
    for part, workloads in partitions.items():
        names = {}
        for workload, seed, edges, replay in workloads:
            name = f'{configuration}-{workload}-{seed}'
            parameters = {'workload': workload, 'seed': seed, 'active_edges': edges}
            entries = [(name, False), (f'{name}-replay', True)] if replay else [(name, False)]
            for entry, is_replay in entries:
                if entry in case_names:
                    raise ValueError(f'Duplicate registered observation case {entry}')
                names[entry] = (parameters, is_replay)
                case_names.add(entry)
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
            steps = data.get('steps', [])
            filenames = ['observations.hex.gz']
            if configuration.startswith(('store-', 'external-ram-')):
                filenames.append('transport.hex.gz')
            if (data['result'] != 'PASS' or data['dirty'] or data['test'] != name or data.get('mutation') or
                    data['parameters'] != parameters or [data[key] for key in keys] != identity or
                    len(steps) != 1 or steps[0]['result'] != 'PASS' or steps[0]['returncode'] != 0 or
                    any(not (run_path / name / file).is_file() or not (run_path / name / file).stat().st_size
                        for file in filenames)):
                raise ValueError(f'Unchecked or mismatched archived case {name}')
            argv = steps[0]['argv']
            expected_replays = {'+replay=': 'observations.hex'}
            if len(filenames) > 1:
                expected_replays['+tx_replay='] = 'transport.hex'
            for flag, file in expected_replays.items():
                selected = [arg.removeprefix(flag) for arg in argv if arg.startswith(flag)]
                if replay:
                    if len(selected) != 1 or Path(selected[0]).parts[-2:] != (name.removesuffix('-replay'), file):
                        raise ValueError(f'Archived replay command does not bind the baseline for {name}')
                elif selected:
                    raise ValueError(f'Archived baseline used replay inputs for {name}')
            if not replay:
                entry = {'observations': str(run_path / name / filenames[0]),
                         'random': parameters['workload'] in random_workloads}
                if len(filenames) > 1:
                    record = run_path / name / 'production-functional.txt'
                    selected = [arg.removeprefix('+functional_record=') for arg in argv
                                if arg.startswith('+functional_record=')]
                    if selected or record.exists() or parameters['workload'] in COMPOSITION_DIRECTED_CASES:
                        if (len(selected) != 1 or Path(selected[0]).parts[-2:] != (name, record.name)
                                or not record.is_file() or not record.stat().st_size):
                            raise ValueError(f'Unchecked production composition file for {name}')
                        entry['composition'] = str(record)
                traces.append(entry)
    if seen != set(required):
        raise ValueError(f'Missing archived observation partitions {sorted(set(required) - seen)}')
    return traces, effective_tree


def production_reader(root, destination):
    """Wire the production-only gate to the unchanged frozen sampler."""
    source = (root / PREPARATION / f'{CROSS_TOP}.sv').read_text()
    hook = '    initial begin : run_coverage\n'
    score = '        misses = gate.report(report_fd, 1);\n'
    result = '        if (PRODUCTION)\n            $display("TM20_FROZEN_CROSS_COMPARISON missing=%0d", misses);'
    if source.count(hook) != 1 or source.count(score) != 1 or source.count(result) != 1:
        raise ValueError('Frozen coverage reader integration points changed')
    source = source.replace(hook, f'    `include "{ACCEPTANCE.name}"\n\n{hook}')
    source = source.replace(score, '        scan_production_composition({report_path, ".composition"});\n' + score)
    source = source.replace(result, f'        if (PRODUCTION) begin\n{result.splitlines()[1]}\n'
                                    '            report_production_acceptance({report_path, ".acceptance"}, misses);\n'
                                    '        end')
    destination.write_text(source)


def compare_checked_traces(run, args, root, configuration, profile, traces):
    if not ({info['random'] for info in traces} == {False, True}):
        Case(run, configuration + '-functional-comparison').finish(
            'NOT_RUN', 'Both checked directed and random observations are required')
        return

    build = Case(run, configuration + '-functional-build')
    obj = build.path / 'obj'
    binary = build.path / f'V{CROSS_TOP}'
    reader = build.path / f'{CROSS_TOP}.sv'
    production_reader(root, reader)
    sources = ['rtl/include/multi_egress/tm_multi_fixed.sv',
               *(str(PREPARATION / (source + '.sv')) for source in SOURCES[:-1]), str(reader)]
    applicability = (['-DTM20_PROVED_APPLICABILITY_93AA7E8']
                     if args.candidate_revision == APPLICABILITY_PROOF_RTL else [])
    step = build.execute([
        'verilator', '--binary', '--assert', '--top-module', CROSS_TOP, '-GPRODUCTION=1',
        '--Mdir', obj, '-j', str(args.jobs), '-MAKEFLAGS', 'OPT_FAST=-O0',
        f'-I{PREPARATION}', f'-I{ACCEPTANCE.parent}', *applicability, *sources,
    ], timeout=args.build_timeout, cwd=root, stem='compile')
    compiled = obj / binary.name
    if step['result'] != 'PASS' or not compiled.is_file():
        build.finish('TOOL_ERROR' if step['result'] == 'PASS' else step['result'],
                     step['first_failure'] or 'No executable cross reader')
        return
    compiled.replace(binary)
    shutil.rmtree(obj)
    build.finish('PASS', source_order=sources, frozen_reader_sha256=sha(root / PREPARATION / f'{CROSS_TOP}.sv'),
                 production_reader_sha256=sha(reader), acceptance_sha256=sha(root / ACCEPTANCE))

    case = Case(run, configuration + '-functional-comparison')
    listing = case.path / 'checked-production-inputs.json'
    listing.write_text(json.dumps(traces, indent=2) + '\n')
    report = case.path / 'component-coverage.jsonl'
    composition = report.with_suffix('.jsonl.composition')
    composition.write_text(''.join(f"{int(row['random'])} {row['composition']}\n"
                                   for row in traces if 'composition' in row))
    step = case.execute([sys.executable, root / PREPARATION / 'coverage_stream.py',
                         binary, listing, case.path, str(profile)], timeout=args.timeout,
                        cwd=root, stem='compare-frozen')
    result, reason = completed(step, 'TM20_FROZEN_CROSS_COMPARISON')
    acceptance = report.with_suffix('.jsonl.acceptance')
    outputs = {'inputs': str(listing), 'composition_inputs': str(composition),
               'comparison': str(report), 'acceptance': str(acceptance)}
    collected = False
    if result == 'PASS':
        transcript = output(step)
        verdicts = re.findall(r'^TM20_PRODUCTION_COVERAGE (PASS|HOLD)$', transcript, re.M)
        if len(verdicts) != 1 or any(not path.is_file() or not path.stat().st_size for path in (report, acceptance)):
            result, reason = 'TOOL_ERROR', 'Missing unique SV coverage verdict or report'
        else:
            collected = True
            if verdicts == ['HOLD']:
                result, reason = 'FAIL', 'Live SV coverage comparison found uncovered applicable identities'
        for line in transcript.splitlines():
            if line.startswith('TM18_COMPONENT_HIT_COUNTS'):
                print(line, flush=True)
    case.finish(result, reason, artifacts=outputs, observations_collected=collected, input_count=len(traces))
    return case if collected else None


def finish_collection(run, expected_cases, comparison, expected_inputs, require_coverage=False):
    observed = {case.data['test'] for case in run.cases}
    input_count = comparison.data['input_count'] if comparison is not None else 0
    collected = (comparison is not None and comparison.data.get('observations_collected')
                 and comparison.data['result'] in ('PASS', 'FAIL') and input_count == expected_inputs)
    execution_ok = (collected and observed == expected_cases
                    and len(run.cases) == len(expected_cases)
                    and all(case.data.get('result') == 'PASS' for case in run.cases if case is not comparison))
    if not execution_ok and all(case.data.get('result') == 'PASS' for case in run.cases if case is not comparison):
        Case(run, 'collection-validation').finish('NOT_RUN', 'Incomplete registered simulation or observation set')
    run.finish()
    collection = dict(schema_version=1, execution_result='PASS' if execution_ok else 'INCOMPLETE',
                      functional_observations='PASS' if collected else 'INCOMPLETE',
                      functional_coverage=comparison.data['result'] if execution_ok else 'INCOMPLETE',
                      functional_inputs={'completed': input_count, 'required': expected_inputs},
                      native_coverage='NOT_RUN', production_qualification='NOT_RUN',
                      missing_cases=sorted(expected_cases - observed), unexpected_cases=sorted(observed - expected_cases),
                      run_summary='summary.json')
    result_path = run.path / 'collection-summary.json'
    result_path.write_text(json.dumps(collection, indent=2) + '\n')
    print(f'Simulation evidence {collection["execution_result"]}: {result_path}', flush=True)
    return 0 if execution_ok and (not require_coverage or collection['functional_coverage'] == 'PASS') else 1
