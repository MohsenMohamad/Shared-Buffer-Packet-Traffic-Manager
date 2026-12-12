"""Launch the independent memory/TX fixture or fail closed when unbound."""
import argparse
from concurrent.futures import ThreadPoolExecutor
import json
import os
from pathlib import Path
import resource
import shutil
from uuid import uuid4

from evidence import Case, IGNORED, ROOT, Run, completed, output, sha
from registry import read, sources

PREPARATION = 'multi-egress-memory-tx-preparation'
CANDIDATE = 'multi-egress-memory-tx-candidate'
SUITES = 'multi-egress-memory-tx/suites.json'
WORKLOADS = ('mixed', 'saturated', 'single_egress', 'sparse', 'reset')
SEEDS = (17, 31, 53, 71, 97, 131, 193, 257)
PROFILES = {'primary': 0, 'small': 1}
TOOL_INPUTS = ('Makefile', 'tools/run.py', 'tools/registry.py', 'tools/evidence.py',
               'tools/failure_capture.py', 'tools/multi_egress_memory_tx.py',
               'tools/dependencies.json', 'tools/packages.lock.json')
CONTRACTS = ('docs/implementation/memory-tx-boundary.md', 'docs/spec/payload-memory.md',
             'docs/spec/multi-egress-traffic-manager.md', 'docs/spec/multi-egress-interfaces.md',
             'docs/spec/verification.md', 'docs/spec/formal.md', 'docs/spec/reset-timing.md',
             'verification/requirements.json')


def checked_toolchain(installation):
    activation = installation / '.tools/environment.json'
    if activation.is_file():
        os.environ.update(json.loads(activation.read_text()))
    stamp = json.loads((installation / '.tools/setup.json').read_text())
    uvm = (installation / '.deps/src/uvm').resolve()
    if Path(os.environ.get('UVM_HOME', '')).resolve() != uvm:
        raise ValueError('Use UVM_HOME from the selected installation')
    if stamp['sources'] != json.loads((ROOT / 'tools/dependencies.json').read_text()):
        raise ValueError('Toolchain sources differ from the lock')
    if stamp['packages'] != json.loads((ROOT / 'tools/packages.lock.json').read_text())['packages']:
        raise ValueError('Toolchain packages differ from the lock')
    if not stamp['uvm_digests'] or any(
            not name.startswith('.deps/src/uvm/') or sha(installation / name) != digest
            for name, digest in stamp['uvm_digests'].items()):
        raise ValueError('UVM input differs from the lock')
    verilator = shutil.which('verilator')
    if not verilator or not Path(verilator).resolve().is_relative_to(installation / '.tools/install'):
        raise ValueError('Use Verilator from the selected installation')
    return uvm / 'src'


def case(run, name):
    result = Case(run, name)
    result.data['source_capture_paths'] = run.provenance['source_identity_paths']
    return result


def simulate(run, args, executable, name, parameters, marker, switches=()):
    sim = case(run, name)
    trace = sim.path / 'observed.hex'
    vector = sim.path / 'bins.txt'
    native = sim.path / 'coverage.dat'
    sim.data['artifacts'].update(sampled_edge_stream=str(trace),
                                 coverage_vector=str(vector), simulator_coverage=str(native))
    sim.data['parameters'] = parameters
    step = sim.execute([str(executable), '+UVM_NO_RELNOTES', f'+TX_TRACE={trace}',
                        f'+TX_BINS={vector}', f'+verilator+coverage+file+{native}', *switches],
                       timeout=args.timeout, cwd=sim.path, stem='simulation')
    passed = sim.finish(*completed(step, marker))
    return (trace, vector) if passed else None


def scenario(run, args, executable, parameters, workload, seed, name=None, switches=(),
             marker='MEMORY_TX_SCENARIO_PASS'):
    selection = (f'+UVM_TESTNAME=memory_tx_{workload}_test',
                 f'+verilator+seed+{seed}', f'+TX_SEED={seed}') if workload else ()
    return simulate(run, args, executable, name or f'{workload}-{seed}',
                    dict(parameters, workload=workload or 'directed', seed=seed), marker,
                    (*selection, *switches))


def execute_suite(run, args, executable, parameters):
    capability = simulate(run, args, executable, 'native-randomization', parameters,
                          'MEMORY_TX_RANDOM_CAPABILITY_PASS',
                          ('+TX_CAPABILITY', '+verilator+seed+17'))
    directed = scenario(run, args, executable, parameters, None, 0, 'directed')
    if args.smoke or capability is None:
        return

    cases = [(workload, seed) for workload in WORKLOADS for seed in SEEDS]
    outcomes = {}
    with ThreadPoolExecutor(max_workers=args.jobs) as executor:
        for (workload, seed), result in zip(cases, executor.map(
                lambda item: scenario(run, args, executable, parameters, *item), cases)):
            outcomes[(workload, seed)] = result

    for workload in WORKLOADS:
        baseline = outcomes[(workload, 17)]
        if baseline is None:
            case(run, f'{workload}-17-replay').finish('NOT_RUN', 'Cold baseline did not complete')
            continue
        switches = [f'+TX_REPLAY={baseline[0]}']
        if workload == 'mixed':
            switches.append('+TX_WRITE_NEIGHBOR')
        scenario(run, args, executable, parameters, workload, 17,
                 f'{workload}-17-replay', switches)
    for index, fault in enumerate(('write-byte', 'write-address', 'live-cell'), start=1):
        scenario(run, args, executable, parameters, 'mixed', 17, fault,
                 (f'+TX_WRITE_FAULT={index}',), 'MEMORY_TX_WRITE_MUTATION_PASS')

    records = [directed, *outcomes.values()]
    if any(record is None for record in records):
        case(run, 'sv-coverage-closure').finish('NOT_RUN', 'A coverage input did not complete')
        return
    index = run.path / 'coverage-inputs.txt'
    index.write_text(''.join(f'{record[1]}\n' for record in records))
    simulate(run, args, executable, 'sv-coverage-closure', parameters,
             'MEMORY_TX_PREPARATION_PASS', (f'+TX_CLOSURE={index}',))


def campaign(args, profile, latency, suite):
    source_set = suite['source_set']
    declared = read(f'sources/{source_set}.json')
    registered = sources(source_set)
    identity = [*TOOL_INPUTS, *CONTRACTS, f'verification/{SUITES}',
                f'verification/sources/{source_set}.json',
                *registered['sources'], *registered['headers']]
    run = Run(args.output / f'{PREPARATION}-{profile}-l{latency}-{uuid4().hex[:8]}',
              profile, source_paths=identity)
    run.scope = 'Independent memory and TX signal fixture'
    build = case(run, 'uvm-build')
    build.data['parameters'] = {'profile': profile, 'latency': latency}
    try:
        uvm = checked_toolchain(args.installation.resolve())
    except (OSError, ValueError, KeyError) as error:
        build.finish('TOOL_ERROR', str(error))
        return run.finish()
    top = declared['top']
    executable = build.path / 'obj' / f'V{top}'
    command = ['verilator', '--binary', '--timing', '--assert', '--coverage-user', '--timescale', '1ns/1ps',
               '+define+UVM_NO_DPI', '--build-jobs', str(args.jobs), '--output-groups', '4',
               '--output-split', '20000', '--output-split-cfuncs', '500', '-CFLAGS', '-O0',
               '+incdir+' + str(uvm), str(uvm / 'uvm_pkg.sv'),
               *('+incdir+' + name for name in registered['include_dirs']),
               *registered['sources'], '--top-module', top, '--Mdir', str(executable.parent),
               f'-GPROFILE={PROFILES[profile]}', f'-GLATENCY={latency}']
    version = build.execute(['verilator', '--version'], timeout=30, stem='version')
    run.versions['verilator'] = output(version).strip()
    step = build.execute(command, timeout=args.build_timeout, stem='compile')
    if IGNORED.search(output(step)):
        build.finish('UNSUPPORTED', 'Required SystemVerilog construct was ignored')
    elif step['result'] != 'PASS':
        build.finish(step['result'], step['first_failure'])
    elif not executable.is_file():
        build.finish('TOOL_ERROR', 'Expected simulation executable is absent')
    else:
        build.finish('PASS')
        try:
            execute_suite(run, args, executable, build.data['parameters'])
        finally:
            if not args.keep_build:
                shutil.rmtree(executable.parent)
    return run.finish()


def main(argv):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', choices=(PREPARATION, CANDIDATE))
    parser.add_argument('--profile', choices=tuple(PROFILES))
    parser.add_argument('--latency', type=int, choices=(1, 2))
    parser.add_argument('--jobs', type=int, default=2, choices=range(1, 9))
    parser.add_argument('--timeout', type=int, default=300)
    parser.add_argument('--build-timeout', type=int, default=1200)
    parser.add_argument('--output', type=Path, default=ROOT / '.build/runs')
    parser.add_argument('--installation', type=Path, default=ROOT)
    parser.add_argument('--smoke', action='store_true')
    parser.add_argument('--keep-build', action='store_true')
    args = parser.parse_args(argv)
    if not 0 < args.timeout <= 3600 or not 0 < args.build_timeout <= 3600:
        parser.error('Timeouts must be in 1..3600 seconds')
    args.output = args.output.resolve()
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    suites = read(SUITES)
    if args.action == CANDIDATE:
        run = Run(args.output / f'{CANDIDATE}-{uuid4().hex[:8]}',
                  source_paths=[*TOOL_INPUTS, f'verification/{SUITES}'])
        case(run, 'binding').finish('NOT_RUN', 'Production memory/TX adapter is unbound')
        return run.finish()

    suite = suites['preparation']
    results = [
        campaign(args, profile, latency, suite)
        for profile in suite['profiles'] if args.profile in (None, profile)
        for latency in suite['read_latencies'] if args.latency in (None, latency)
    ]
    return max(results, default=1)
