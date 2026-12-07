"""Launch scheduler preparation and report the production binding status."""
import argparse
import json
import os
import resource
from pathlib import Path
from uuid import uuid4

from evidence import Case, IGNORED, ROOT, Run, completed, output, utc
from registry import read, sources

PREPARATION = 'multi-egress-scheduler-preparation'
CANDIDATE = 'multi-egress-scheduler-candidate'
SUITE = 'multi-egress-scheduler/suites.json'
CONTRACTS = tuple(
    f'docs/spec/{name}.md' for name in ('multi-egress-traffic-manager',
                                      'multi-egress-interfaces', 'verification',
                                      'formal', 'reset-timing')
)
RUNNER_FILES = ('Makefile', 'tools/run.py', 'tools/multi_egress_scheduler.py',
                'tools/evidence.py', 'tools/failure_capture.py', 'tools/registry.py',
                'tools/dependencies.json', 'tools/packages.lock.json')


def launch_run(args, profile, declared):
    stamp = utc().replace(':', '')
    directory = args.output.resolve() / f'{args.action}-{profile}-{stamp}-{uuid4().hex[:8]}'
    registry = f'verification/sources/{args.action}.json'
    identity = [*RUNNER_FILES, *CONTRACTS, registry, f'verification/{SUITE}',
                *declared['sources'], *declared['headers']]
    run = Run(directory, profile, source_paths=identity)
    run.scope = 'Independent scheduler signal-fixture campaign'
    return run


def build(run, args, top, registered):
    case = Case(run, 'uvm-build')
    case.data['source_capture_paths'] = run.provenance['source_identity_paths']
    uvm = Path(os.environ.get('UVM_HOME', '')) / 'src'
    if uvm.resolve() != ROOT / '.deps/src/uvm/src':
        case.finish('TOOL_ERROR', 'UVM_HOME must select the locked installation')
        return None
    version = case.execute(['verilator', '--version'], timeout=30, stem='version')
    if version['result'] != 'PASS':
        case.finish(version['result'], version['first_failure'])
        return None
    run.versions['verilator'] = output(version).strip()
    argv = ['verilator', '--binary', '--timing', '--assert', '--timescale', '1ns/1ps',
            '+define+UVM_NO_DPI', '--build-jobs', str(args.jobs), '--output-groups', '4',
            '--output-split', '20000', '--output-split-cfuncs', '500', '-CFLAGS', '-O0',
            '+incdir+' + str(uvm), str(uvm / 'uvm_pkg.sv')]
    if run.profile == 'small':
        argv.append('+define+SCHEDULER_SMALL')
    argv.extend('+incdir+' + path for path in registered['include_dirs'])
    argv.extend(registered['sources'])
    argv.extend(['--top-module', top, '--Mdir', str(case.path / 'obj')])
    step = case.execute(argv, timeout=args.build_timeout, stem='compile')
    result, reason = step['result'], step['first_failure']
    executable = case.path / 'obj' / ('V' + top)
    if IGNORED.search(output(step)):
        result, reason = 'UNSUPPORTED', 'A required SystemVerilog construct was ignored'
    elif result == 'PASS' and not executable.is_file():
        result, reason = 'TOOL_ERROR', 'Compiler did not create the simulation executable'
    return executable if case.finish(result, reason) else None


def simulate(run, args, executable, name, switches, seed=None, replay=None):
    case = Case(run, name, seed)
    case.data['source_capture_paths'] = run.provenance['source_identity_paths']
    if executable is None:
        case.finish('NOT_RUN', 'The HDL build did not qualify')
        return None
    trace = case.path / 'observed.hex'
    case.data['artifacts']['sampled_edge_stream'] = str(trace)
    argv = [str(executable), '+UVM_NO_RELNOTES', f'+SCHED_CAPTURE={trace}', *switches]
    if replay is not None:
        argv.append(f'+SCHED_REPLAY={replay}')
        case.data['artifacts']['replay_input'] = str(replay)
    step = case.execute(argv, timeout=args.timeout, cwd=case.path, stem='simulate')
    result, reason = completed(step, 'SCHEDULER_PREPARATION_PASS')
    if result == 'PASS' and output(step).splitlines().count('SCHEDULER_PREPARATION_PASS') != 1:
        result, reason = 'FAIL', 'Missing unique HDL completion marker'
    return trace if case.finish(result, reason) else None


def campaign(args, profile):
    declared = read(f'sources/{args.action}.json')
    run = launch_run(args, profile, declared)
    if args.action == CANDIDATE:
        run.scope = 'Production scheduler candidate'
        binding = Case(run, 'production-binding')
        if declared.get('binding_status') == 'pending':
            binding.finish('NOT_RUN', 'Production scheduler source and passive observation binding are pending')
        else:
            binding.finish('TOOL_ERROR', 'The runner has no registered scheduler production binding')
        return run.finish()

    try:
        registered = sources(args.action)
    except (OSError, ValueError, KeyError) as error:
        Case(run, 'source-validation').finish('TOOL_ERROR', str(error))
        return run.finish()
    executable = build(run, args, declared['top'], registered)
    if args.smoke:
        simulate(run, args, executable, 'transport-smoke', ['+SCHED_SMOKE'])
        return run.finish()
    simulate(run, args, executable, 'directed', ['+SCHED_DIRECTED'])
    selection = read(SUITE)['preparation']
    replay_plan = selection['replay']
    replay_seed = replay_plan['seed']
    baseline = None
    for seed in selection['seeds']:
        trace = simulate(run, args, executable, f'seed-{seed}', [f'+SCHED_SEED={seed}'], seed)
        if seed == replay_seed:
            baseline = trace
    for repeat in range(1, replay_plan['repeats'] + 1):
        name = f'seed-{replay_seed}-replay-{repeat}'
        if baseline is None:
            Case(run, name, replay_seed).finish('NOT_RUN', 'The replay baseline did not complete')
        else:
            simulate(run, args, executable, name, [f'+SCHED_SEED={replay_seed}'], replay_seed, baseline)
    return run.finish()


def main(argv):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', choices=(PREPARATION, CANDIDATE))
    parser.add_argument('--profile', choices=('primary', 'small'))
    parser.add_argument('--jobs', type=int, default=2)
    parser.add_argument('--timeout', type=float, default=120)
    parser.add_argument('--build-timeout', type=float, default=1200)
    parser.add_argument('--output', type=Path, default=ROOT / '.build/runs')
    parser.add_argument('--smoke', action='store_true', help='Check only the signal and monitor transport')
    args = parser.parse_args(argv)
    if not 1 <= args.jobs <= 8 or not 0 < args.timeout <= 3600 or not 0 < args.build_timeout <= 3600:
        parser.error('jobs must be 1..8 and timeouts must be >0 and <=3600 seconds')
    if args.action == CANDIDATE and args.smoke:
        parser.error('smoke is available only for preparation')
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    activation = ROOT / '.tools/environment.json'
    if args.action == PREPARATION and activation.is_file():
        os.environ.update(json.loads(activation.read_text()))
    profiles = (args.profile,) if args.profile else ('primary', 'small')
    return max([campaign(args, profile) for profile in profiles])
