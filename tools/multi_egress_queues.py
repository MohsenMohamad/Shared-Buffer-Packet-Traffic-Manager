"""Build and execute the queue preparation HDL in the isolated source set."""
import argparse
import json
import os
from pathlib import Path
from uuid import uuid4

from evidence import Case, IGNORED, ROOT, Run, completed, output, utc
from registry import read, sources

PREPARATION = 'multi-egress-queues-preparation'
CANDIDATE = 'multi-egress-queues-candidate'
SEEDS = (17, 31, 53, 67, 89, 113, 149, 197)
MAIN_FILES = ('Makefile', 'tools/run.py', 'tools/registry.py', 'tools/evidence.py',
              'tools/failure_capture.py', 'tools/multi_egress_queues.py',
              'tools/dependencies.json', 'tools/packages.lock.json')


def create_case(run, name, paths, seed=None):
    case = Case(run, name, seed)
    case.data.update(source_capture_paths=paths, source_set=run.source_set)
    return case


def build(run, args, registered, paths):
    case = create_case(run, 'uvm-build', paths)
    uvm = Path(os.environ.get('UVM_HOME', str(ROOT / '.deps/src/uvm'))) / 'src'
    if uvm.resolve() != ROOT / '.deps/src/uvm/src':
        case.finish('TOOL_ERROR', 'UVM_HOME must select the locked installation')
        return None
    version = case.execute(['verilator', '--version'], stem='version', timeout=30)
    if version['result'] != 'PASS':
        case.finish(version['result'], version['first_failure'])
        return None
    run.versions['verilator'] = output(version).strip()
    top = read('sources/' + PREPARATION + '.json')['top']
    argv = ['verilator', '--binary', '--timing', '--assert', '--coverage',
            '--timescale', '1ns/1ps', '+define+UVM_NO_DPI', '--build-jobs', str(args.jobs),
            '--output-groups', '4', '--output-split', '20000', '--output-split-cfuncs', '500',
            '-CFLAGS', '-O0', '+incdir+' + str(uvm), str(uvm / 'uvm_pkg.sv')]
    if run.profile == 'small':
        argv.append('+define+QUEUE_SMALL')
    argv.extend('+incdir+' + path for path in registered['include_dirs'])
    argv.extend(registered['sources'])
    argv.extend(['--top-module', top, '--Mdir', str(case.path / 'obj')])
    compiled = case.execute(argv, timeout=args.build_timeout, stem='compile')
    result, reason = compiled['result'], compiled['first_failure']
    executable = case.path / 'obj' / ('V' + top)
    if IGNORED.search(output(compiled)):
        result, reason = 'UNSUPPORTED', 'Required HDL assertion or coverage was ignored'
    elif result == 'PASS' and not executable.is_file():
        result, reason = 'TOOL_ERROR', 'Compiler did not create the executable'
    return executable if case.finish(result, reason) else None


def simulate(run, args, executable, paths, name, seed=None, replay=None):
    case = create_case(run, name, paths, seed)
    trace = case.path / 'observed.hex'
    if executable is None:
        case.finish('NOT_RUN', 'UVM compilation did not qualify')
        return None
    argv = [str(executable), '+UVM_NO_RELNOTES', f'+QUEUE_CAPTURE={trace}']
    argv.append('+QUEUE_DIRECTED' if seed is None else f'+QUEUE_SEED={seed}')
    if replay is not None:
        argv.append(f'+QUEUE_REPLAY={replay}')
        case.data['artifacts']['replay_input'] = str(replay)
    case.data['artifacts']['sealed_monitor_trace'] = str(trace)
    step = case.execute(argv, timeout=args.timeout, cwd=case.path, stem='simulate')
    result, reason = completed(step, 'QUEUE_PREPARATION_PASS')
    if result == 'PASS' and output(step).splitlines().count('QUEUE_PREPARATION_PASS') != 1:
        result, reason = 'FAIL', 'Expected exactly one HDL completion marker'
    return trace if case.finish(result, reason) else None


def execute_profile(args, profile):
    registry_path = 'verification/sources/' + args.action + '.json'
    settings = read('sources/' + args.action + '.json')
    registered = sources(PREPARATION) if args.action == PREPARATION else {}
    identity = [*MAIN_FILES, registry_path, *registered.get('sources', []), *registered.get('headers', [])]
    prefix = args.action + '-' + profile + '-' + utc().replace(':', '') + '-' + uuid4().hex[:8]
    run = Run(args.output.resolve() / prefix, profile, source_paths=identity)
    run.scope = 'Semantic queue preparation fixture only'
    run.source_set = args.action
    if args.action == CANDIDATE:
        run.scope = 'Production queue candidate binding'
        case = create_case(run, 'candidate-binding', identity)
        if settings['binding'] is None:
            case.finish('NOT_RUN', 'Production queue observation adapter is unbound')
        else:
            case.finish('NOT_IMPLEMENTED', 'Production queue candidate execution is unavailable')
        return run.finish()

    executable = build(run, args, registered, identity)
    simulate(run, args, executable, identity, 'directed')
    baseline = None
    for seed in SEEDS:
        trace = simulate(run, args, executable, identity, f'seed-{seed}', seed)
        if seed == 17:
            baseline = trace
    if baseline is None:
        create_case(run, 'seed-17-replay', identity, 17).finish('NOT_RUN', 'No passing seed-17 trace')
    else:
        simulate(run, args, executable, identity, 'seed-17-replay', 17, replay=baseline)
    return run.finish()


def main(argv):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', choices=(PREPARATION, CANDIDATE))
    parser.add_argument('--profile', choices=('primary', 'small'))
    parser.add_argument('--jobs', type=int, default=2)
    parser.add_argument('--timeout', type=float, default=120)
    parser.add_argument('--build-timeout', type=float, default=1200)
    parser.add_argument('--output', type=Path, default=ROOT / '.build/runs')
    args = parser.parse_args(argv)
    if not 1 <= args.jobs <= 8 or not 0 < args.timeout <= 3600 or not 0 < args.build_timeout <= 3600:
        parser.error('jobs must be 1..8; timeouts must be >0 and <=3600 seconds')
    activation = ROOT / '.tools/environment.json'
    if activation.is_file() and args.action == PREPARATION:
        os.environ.update(json.loads(activation.read_text()))
    profiles = (args.profile,) if args.profile else ('primary', 'small')
    results = [execute_profile(args, profile) for profile in profiles]
    return max(results)
