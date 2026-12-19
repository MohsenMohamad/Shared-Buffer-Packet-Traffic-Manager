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
    outputs = {'inputs': str(listing), 'comparison': str(case.path / 'component-coverage.jsonl')}
    if result == 'PASS':
        print(next(line for line in output(step).splitlines() if line.startswith(
            'TM18_COMPONENT_HIT_COUNTS')), flush=True)
        result, reason = 'INCONCLUSIVE', 'Production mandatory-bin and reachable-denominator review remains open'
    case.finish(result, reason, artifacts=outputs)
