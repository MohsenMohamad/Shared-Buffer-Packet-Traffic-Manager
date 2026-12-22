"""Stream only successful production observations through the frozen SV sampler."""

import json
from pathlib import Path
import shutil
import sys

from evidence import Case, completed, output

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
