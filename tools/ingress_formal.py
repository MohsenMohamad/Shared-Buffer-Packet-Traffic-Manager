"""Run individual proof families against the exact composed RTL."""

import json

from evidence import Case, completed, output, sha
from formal_solver import smtbmc_engine, verify_solver
from formal_symbols import check_sources
from hdl_dependencies import GitInputs, WorktreeInputs, hdl_dependencies

PROPERTY_GROUP = {'cleanup': 0, 'credit': 1, 'allocate': 2, 'control': 3, 'cleanup-rotation': 4, 'tx': 5, 'prefix': 6, 'descriptor': 7}
TOP = 'ingress_production_formal'
HARNESS = f'formal/multi_egress_ingress/{TOP}.sv'


def run_formal(run, args, combined, identity, source_set, profiles, latencies):
    declarations = json.loads((combined / source_set).read_text())
    sources = [file for file in declarations['sources'] if file.startswith('rtl/')]
    sources += [*declarations['composed'], HARNESS]
    headers = [file for file in declarations['headers'] if file.startswith('rtl/')]
    headers.extend(['formal/multi_egress_ingress/ingress_formal_tx.svh',
                    'formal/multi_egress_ingress/ingress_formal_admission.svh'])
    includes = [directory for directory in declarations['include_dirs'] if directory.startswith('rtl/')]
    check_sources([combined / path for path in (*sources, *headers)], [combined / path for path in includes])
    inputs = WorktreeInputs(combined, GitInputs(combined, identity['combined_revision']))
    dependencies = hdl_dependencies(inputs, sources, headers, includes)
    engine = smtbmc_engine()
    script = ' '.join([*(f'-I{combined / path}' for path in includes),
                       *(str(combined / file) for file in sources)])
    for profile, number in profiles.items():
        for latency in latencies:
            name = f'formal-{args.property_group}-{args.formal}-{profile}-l{latency}'
            case = Case(run, name)
            config = case.path / 'proof.sby'
            proof = case.path / 'proof'
            parameters = {
                'group': args.property_group, 'mode': args.formal, 'depth': args.formal_depth,
                'engine': engine, 'profile': profile, 'latency': latency, 'timeout_seconds': args.timeout,
            }
            config.write_text(f'[options]\nmode {args.formal}\ndepth {args.formal_depth}\n'
                              f'\n[engines]\n{engine}\n\n[script]\nread_slang --top {TOP} '
                              f'-GPROFILE={number} -GMEM_RD_LATENCY={latency} '
                              f'-GCHECK_GROUP={PROPERTY_GROUP[args.property_group]} {script}\n'
                              f'select -assert-none t:$anyseq t:$anyconst\nprep -top {TOP}\n')
            step = case.execute(['sby', '-d', proof, config], timeout=args.timeout,
                                cwd=combined, stem='sby')
            transcript = output(step)
            result, reason = completed(step, 'DONE (PASS,')
            if result != 'TIMEOUT' and 'DONE (FAIL,' in transcript:
                result, reason = 'FAIL', 'Counterexample or required cover not reached'
            if result != 'TIMEOUT' and 'DONE (UNKNOWN,' in transcript:
                result, reason = 'INCONCLUSIVE', 'Engine returned UNKNOWN'
            result, reason = verify_solver(case, engine, transcript, result, reason)
            case.finish(result, reason, parameters=parameters, source_order=sources,
                        source_dependencies=dependencies, sby_sha256=sha(config),
                        artifacts={'config': str(config), 'proof': str(proof)})
