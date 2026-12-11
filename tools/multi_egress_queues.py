"""Build and execute the queue preparation HDL in the isolated source set."""
import argparse
import json
import os
import re
import shutil
import subprocess
from pathlib import Path
from uuid import uuid4

from evidence import Case, IGNORED, ROOT, Run, completed, output, sha, utc
from formal_solver import DEFAULT_SOLVER, SMT_SOLVERS, smtbmc_engine, verify_solver
from registry import read, sources

PREPARATION = 'multi-egress-queues-preparation'
COMPACT_PREPARATION = 'multi-egress-queues-compact-preparation'
PREPARATION_ACTIONS = (PREPARATION, COMPACT_PREPARATION)
CANDIDATE = 'multi-egress-queues-candidate'
FORMAL = 'multi-egress-queues-formal'
FROZEN_PREPARATION = 'de814bcf6c74f4cb9fcb04c5e445104376d8dea3'
SEEDS = (17, 31, 53, 67, 89, 113, 149, 197)
MAIN_FILES = ('Makefile', 'tools/run.py', 'tools/registry.py', 'tools/evidence.py',
              'tools/failure_capture.py', 'tools/multi_egress_queues.py',
              'tools/dependencies.json', 'tools/packages.lock.json', 'tools/qualify_queues.sh')


def create_case(run, name, paths, seed=None):
    case = Case(run, name, seed)
    case.data.update(source_capture_paths=paths, source_set=run.source_set)
    return case


def build(run, args, registered, paths, mutation=None):
    case = create_case(run, 'uvm-build' if mutation is None else f'build-{mutation}', paths)
    uvm = Path(os.environ.get('UVM_HOME', str(ROOT / '.deps/src/uvm'))) / 'src'
    if run.source_set in PREPARATION_ACTIONS and uvm.resolve() != ROOT / '.deps/src/uvm/src':
        case.finish('TOOL_ERROR', 'UVM_HOME must select the locked installation')
        return None
    version = case.execute(['verilator', '--version'], stem='version', timeout=30)
    if version['result'] != 'PASS':
        case.finish(version['result'], version['first_failure'])
        return None
    run.versions['verilator'] = output(version).strip()
    top = read('sources/' + run.source_set + '.json')['top']
    argv = ['verilator', '--binary', '--timing', '--assert', '--coverage',
            '--timescale', '1ns/1ps', '+define+UVM_NO_DPI', '--build-jobs', str(args.jobs),
            '--output-groups', '4', '--output-split', '20000', '--output-split-cfuncs', '500',
            '-CFLAGS', '-O0', '+incdir+' + str(uvm), str(uvm / 'uvm_pkg.sv')]
    if run.profile == 'small':
        argv.append('+define+QUEUE_SMALL')
    argv.extend('+incdir+' + path for path in registered['include_dirs'])
    source_files = registered['sources']
    if run.source_set == CANDIDATE:
        argv.extend(('+define+QUEUE_PRODUCTION', '+define+QUEUE_COMPACT_PREPARATION'))
    elif run.source_set == COMPACT_PREPARATION:
        argv.append('+define+QUEUE_COMPACT_PREPARATION')

    if mutation is not None:
        argv.append('+define+QUEUE_MUTATION_ONLY')
        original = ROOT / QUEUE_RTL
        old, new = MUTATIONS[mutation]
        content = original.read_text()
        if content.count(old) != 1:
            case.finish('NOT_RUN', 'Mutation anchor does not identify exactly one statement')
            return None
        mutated = case.path / original.name
        mutated.write_text(content.replace(old, new))
        case.data['mutation_source_sha256'] = sha(mutated)
        case.data['artifacts']['disposable_mutation_source'] = str(mutated)
        source_files = [str(mutated) if path == QUEUE_RTL else path for path in source_files]
    argv.extend(source_files)
    argv.extend(['--top-module', top, '--Mdir', str(case.path / 'obj')])
    compiled = case.execute(argv, timeout=args.build_timeout, stem='compile')
    result, reason = compiled['result'], compiled['first_failure']
    executable = case.path / 'obj' / ('V' + top)
    if IGNORED.search(output(compiled)):
        result, reason = 'UNSUPPORTED', 'Required HDL assertion or coverage was ignored'
    elif result == 'PASS' and not executable.is_file():
        result, reason = 'TOOL_ERROR', 'Compiler did not create the executable'
    return executable if case.finish(result, reason) else None


def simulate(run, args, executable, paths, name, seed=None, replay=None, plusargs=()):
    production = run.source_set == CANDIDATE
    case = create_case(run, name, paths, seed)
    trace = case.path / 'observed.hex'
    if executable is None:
        case.finish('NOT_RUN', 'UVM compilation did not qualify')
        return None
    database = case.path / 'coverage.dat'
    argv = [str(executable), '+UVM_NO_RELNOTES', f'+QUEUE_CAPTURE={trace}',
            f'+verilator+coverage+file+{database}', *plusargs]
    argv.append('+QUEUE_DIRECTED' if seed is None else f'+QUEUE_SEED={seed}')
    if replay is not None:
        argv.append(f'+QUEUE_REPLAY={replay}')
        case.data['artifacts']['replay_input'] = str(replay)
    case.data['artifacts']['sealed_monitor_trace'] = str(trace)
    step = case.execute(argv, timeout=args.timeout, cwd=case.path, stem='simulate')
    marker = {
        CANDIDATE: 'QUEUE_PRODUCTION_PASS',
        PREPARATION: 'QUEUE_PREPARATION_PASS',
        COMPACT_PREPARATION: 'QUEUE_COMPACT_PREPARATION_PASS',
    }[run.source_set]
    result, reason = completed(step, marker)
    if result == 'PASS' and output(step).splitlines().count(marker) != 1:
        result, reason = 'FAIL', 'Expected exactly one HDL completion marker'
    if production and result == 'PASS':
        if not database.is_file() or database.stat().st_size == 0:
            case.finish('TOOL_ERROR', 'Missing native production code coverage')
            return None
        case.data['artifacts']['native_coverage'] = str(database)
    return trace if case.finish(result, reason) else None



QUEUE_RTL = 'rtl/multi_egress/tm_queues.sv'
LOCKS = ('tools/dependencies.json', 'tools/packages.lock.json')
MUTATIONS = {
    'bypass': (
        "            present: pop[egress], qid: selected_qid[egress], desc: selected_head[egress]",
        "            present: pop[egress] || (select_head[egress].present && publish &&\n"
        "                      selected_qid[egress] == publication_qid),\n"
        "            qid: selected_qid[egress], desc: selected_head[egress]",
    ),
    'refill': (
        '.publication_desc(publication.desc), .successor(successor[EGRESS]),',
        '.publication_desc(publication.desc), .successor(queue_state[queue_id].head),',
    ),
    'lane': (
        'assign pop[egress] = select_head[egress].present',
        'assign pop[egress] = (egress != N_TX-1) && select_head[egress].present',
    ),
}


def git(*args):
    return subprocess.check_output(['git', *args], cwd=ROOT, text=True, timeout=30).strip()


def verify_sources(run, args, registered):
    if args.preparation_revision != FROZEN_PREPARATION:
        raise ValueError('Preparation revision differs from the frozen queue preparation')
    for label, revision in (('candidate', args.candidate_revision),
                            ('frozen preparation', args.preparation_revision)):
        if not revision or not re.fullmatch(r'[0-9a-f]{40}', revision):
            raise ValueError(f'{label} requires a full lowercase commit SHA')
        if git('cat-file', '-t', revision) != 'commit':
            raise ValueError(f'{label} SHA must name a commit')
        git('merge-base', '--is-ancestor', revision, 'HEAD')
    if git('status', '--porcelain'):
        raise ValueError('Run production qualification in a clean disposable worktree')
    paths = registered['sources'] + registered['headers']
    if QUEUE_RTL not in paths or any(path.startswith('dv/designer/') for path in paths):
        raise ValueError('Queue RTL and independent DV source set required')
    names = {Path(path).name for path in paths} | {'uvm_macros.svh'}
    for path in paths:
        includes = re.findall(r'(?m)^\s*`include\s+"([^"]+)"', (ROOT / path).read_text())
        if set(includes) - names:
            raise ValueError(f'Unregistered HDL includes in {path}: {includes}')
    for path in (path for path in paths if path.startswith('rtl/')):
        if git('hash-object', path) != git('rev-parse', f'{args.candidate_revision}:{path}'):
            raise ValueError(f'Build input differs from the validated revision: {path}')

    uvm = Path(os.environ['UVM_HOME']).resolve()
    installation = uvm.parents[2]
    stamp = json.loads((installation / '.tools/setup.json').read_text())
    uvm_paths = stamp['uvm_digests']
    if (uvm != installation / '.deps/src/uvm' or not uvm_paths or
            stamp['sources'] != json.loads((ROOT / LOCKS[0]).read_text()) or
            stamp['packages'] != json.loads((ROOT / LOCKS[1]).read_text())['packages']):
        raise ValueError('Select the validated, locked toolchain before running the candidate')
    for path, digest in uvm_paths.items():
        if not path.startswith('.deps/src/uvm/') or sha(installation / path) != digest:
            raise ValueError(f'Locked UVM input mismatch: {path}')
    tools = (('yosys', 'yosys-smtbmc', 'yosys-abc', 'sby', args.formal_solver or DEFAULT_SOLVER)
             if args.action == FORMAL
             else ('verilator', 'verilator_bin', 'verilator_coverage'))
    tool_digests = {}
    for name in tools:
        executable = shutil.which(name)
        if not executable or not Path(executable).resolve().is_relative_to(installation / '.tools/install'):
            raise ValueError(f'{name} must come from the qualified installation')
        tool_digests[name] = sha(executable)
    run.provenance.update(effective_tree=git('rev-parse', 'HEAD^{tree}'),
                          locked_uvm_digests=uvm_paths, build_tool_digests=tool_digests,
                          toolchain_setup_sha256=sha(installation / '.tools/setup.json'))


def render_code_coverage(run, identity, traces):
    case = create_case(run, 'production-code-coverage', identity)
    if not all(traces):
        case.finish('NOT_RUN', 'Required baseline simulation coverage is missing')
        return
    database = case.path / 'coverage.dat'
    step = case.execute(['verilator_coverage', '--write', database,
                         *(trace.with_name('coverage.dat') for trace in traces)],
                        stem='merge')
    if step['result'] != 'PASS':
        case.finish(step['result'], step['first_failure'])
        return
    by_file = {}
    for line in database.read_text().splitlines():
        point = re.fullmatch(r"C '(.*)' (\d+)", line)
        if not point:
            continue
        fields = dict(part.split('\x02', 1) for part in point[1].split('\x01') if '\x02' in part)
        source = fields.get('f', '')
        kind = fields.get('t', '')
        if 'rtl/multi_egress/tm_queue' in source and kind in ('line', 'branch', 'expr', 'toggle'):
            metric = by_file.setdefault(Path(source).name, {}).setdefault(kind, {'hit': 0, 'total': 0})
            metric['hit'] += int(int(point[2]) != 0)
            metric['total'] += 1
    if not by_file:
        case.finish('TOOL_ERROR', 'No production RTL points in native code coverage')
        return
    report = case.path / 'production-code-coverage.json'
    report.write_text(json.dumps(by_file, indent=2, sort_keys=True) + '\n')
    case.data['artifacts'].update(native_coverage=str(database), production_code_coverage=str(report))
    case.finish('PASS')


def production_campaign(run, args, registered, identity):
    executable = build(run, args, registered, identity)
    traces = [simulate(run, args, executable, identity, 'directed')]
    for seed in (17, 31, 53):
        trace = simulate(run, args, executable, identity, f'seed-{seed}', seed)
        traces.append(trace)
        if seed == 17:
            if trace is None:
                create_case(run, 'seed-17-replay', identity, 17).finish('NOT_RUN', 'No passing seed-17 trace')
            else:
                simulate(run, args, executable, identity, 'seed-17-replay', 17, replay=trace)
    render_code_coverage(run, identity, traces)
    simulate(run, args, executable, identity, 'tx-slot-legal', plusargs=('+QUEUE_TX_SLOT',))
    simulate(run, args, executable, identity, 'tx-slot-early',
             plusargs=('+QUEUE_TX_SLOT', '+QUEUE_TX_SLOT_EARLY'))
    if args.mutations:
        for mutation in MUTATIONS:
            simulate(run, args, executable, identity, f'{mutation}-baseline',
                     plusargs=(f'+QUEUE_RTL_MUTATION={mutation}', '+QUEUE_MUTATION_BASELINE'))
    if args.prune_builds and executable and all(case.data['result'] == 'PASS' for case in run.cases):
        shutil.rmtree(executable.parent)
    if args.mutations:
        for mutation in MUTATIONS:
            selected = (f'+QUEUE_RTL_MUTATION={mutation}',)
            binary = build(run, args, registered, identity, mutation)
            neighbor = simulate(run, args, binary, identity, f'{mutation}-neighbor',
                                plusargs=(*selected, '+QUEUE_LEGAL_NEIGHBOR'))
            detection = simulate(run, args, binary, identity, f'{mutation}-detect', plusargs=selected)
            if args.prune_builds and neighbor and detection:
                shutil.rmtree(binary.parent)
    return run.finish()



FORMAL_HARNESS = 'formal/multi_egress_queues/queue_production_formal.sv'


def formal_campaign(run, args, registered, paths):
    from formal_symbols import check_sources

    include_dirs = registered['include_dirs']
    production = [name for name in registered['sources'] if name.startswith('rtl/')]
    inputs = [*production, 'dv/multi_egress_queues/queue_types.sv', FORMAL_HARNESS]
    headers = [name for name in registered['headers'] if name.startswith('rtl/')]
    check_sources([ROOT / name for name in inputs + headers], [ROOT / name for name in include_dirs])
    selected = (args.formal_mode,) if args.formal_mode else ('invariant', 'cover', 'capacity-cover', 'bmc')
    tests = []
    for selection in selected:
        if selection == 'invariant':
            tests.extend(('invariant-base', 'invariant-views', 'invariant-links',
                          'invariant-ports', 'invariant-metadata'))
        else:
            tests.append(selection)
    for test in tests:
        case = create_case(run, test, paths)
        if test in ('order', 'metadata'):
            mode = 'prove'
        elif test in ('cover', 'capacity-cover'):
            mode = 'cover'
        else:
            mode = 'bmc'
        group = {'invariant-views': 0, 'invariant-links': 1,
                 'invariant-ports': 2, 'invariant-metadata': 3}.get(test, -1)
        depth = {'cover': 22, 'capacity-cover': 130, 'bmc': 8}.get(test, 3)
        engine = smtbmc_engine(args.formal_solver) if mode in ('prove', 'cover') else 'abc bmc3'
        metadata = int(test in ('metadata', 'bmc', 'invariant-base', 'invariant-metadata'))
        top = 'queue_production_formal'
        flags = ' '.join('-I' + str(ROOT / path) for path in include_dirs)
        capacity = int(test == 'capacity-cover')
        read_hdl = (f'read_slang --top {top} -DQUEUE_SMALL -DQUEUE_COMPACT_PREPARATION -GCHECK_METADATA={metadata} '
                    f'-GCAPACITY_COVER={capacity} -GINDUCT_GROUP={group} '
                    + flags + ' ' + ' '.join(str(ROOT / path) for path in inputs))
        config = case.path / 'queue.sby'
        config.write_text(
            f'[options]\nmode {mode}\ndepth {depth}\n\n[engines]\n{engine}\n\n'
            f'[script]\n{read_hdl}\nselect -assert-none t:$anyseq t:$anyconst\nprep -top {top}\n'
        )
        case.data['artifacts'].update(formal_config=str(config), traces=str(case.path / 'work'))
        step = case.execute(['sby', '-f', '-d', case.path / 'work', config], timeout=args.timeout, stem='sby')
        result, reason = completed(step, 'DONE (PASS,')
        text = output(step)
        if re.search(r'DONE \(FAIL,', text):
            result, reason = 'FAIL', f'{mode} counterexample or unreached cover'
        elif re.search(r'DONE \(UNKNOWN,', text):
            result, reason = 'INCONCLUSIVE', f'{mode} returned UNKNOWN'
        interpretation = ('inductive preservation from an arbitrary invariant state' if group >= 0
                          else 'reset base of inductive invariant' if test == 'invariant-base'
                          else mode)
        result, reason = verify_solver(case, engine, text, result, reason)
        case.finish(result, reason, mode=mode, engine=engine, depth=depth, interpretation=interpretation)
    return run.finish()


def execute_profile(args, profile):
    source_set = CANDIDATE if args.action == FORMAL else args.action
    registry_path = 'verification/sources/' + source_set + '.json'
    declared = read('sources/' + source_set + '.json')
    identity = [*MAIN_FILES, registry_path, *declared['sources'], *declared['headers']]
    if args.action == FORMAL:
        identity.append('tools/formal_solver.py')
    if source_set == COMPACT_PREPARATION:
        identity.extend(('docs/spec/multi-egress-interfaces.md',
                         'docs/spec/multi-egress-traffic-manager.md',
                         'docs/spec/verification.md', 'docs/spec/reset-timing.md',
                         'docs/spec/formal.md', 'docs/implementation/queue-verification.md'))
    if args.action == FORMAL:
        identity.extend((FORMAL_HARNESS, 'tools/formal_symbols.py'))
    prefix = args.action + '-' + profile + '-' + utc().replace(':', '') + '-' + uuid4().hex[:8]
    run = Run(args.output.resolve() / prefix, profile, source_paths=identity)
    run.scope = 'Semantic queue preparation fixture only'
    run.source_set = source_set
    if source_set == CANDIDATE:
        run.scope = 'Production queue RTL with modeled publisher, scheduler, admission and retirement'
        run.provenance.update(candidate_revision=args.candidate_revision,
                              frozen_preparation_revision=args.preparation_revision)
        if declared.get('binding_status') == 'pending':
            create_case(run, 'source-validation', identity).finish(
                'NOT_RUN', 'Compact queue observation adapter and proof bindings are pending')
            return run.finish()
        if not (ROOT / QUEUE_RTL).is_file():
            create_case(run, 'source-validation', identity).finish('NOT_RUN', 'Production queue RTL is absent')
            return run.finish()
        try:
            registered = sources(source_set)
            verify_sources(run, args, registered)
        except (KeyError, OSError, ValueError, subprocess.SubprocessError) as error:
            create_case(run, 'source-validation', identity).finish('FAIL', str(error))
            return run.finish()
        if args.action == FORMAL:
            run.scope = 'FP-QUEUE and FP-ORDER, published small production geometry'
            return formal_campaign(run, args, registered, identity)
        return production_campaign(run, args, registered, identity)

    registered = sources(source_set)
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
    parser.add_argument('action', choices=(*PREPARATION_ACTIONS, CANDIDATE, FORMAL))
    parser.add_argument('--profile', choices=('primary', 'small'))
    parser.add_argument('--candidate-revision')
    parser.add_argument('--preparation-revision')
    parser.add_argument('--mutations', action='store_true')
    parser.add_argument('--prune-builds', action='store_true', help='Remove successful disposable build objects')
    parser.add_argument('--formal-mode', choices=('order', 'metadata', 'invariant', 'cover', 'capacity-cover', 'bmc'))
    parser.add_argument('--formal-solver', choices=SMT_SOLVERS, help='Select an explicit SMTBMC solver')
    parser.add_argument('--jobs', type=int, default=2)
    parser.add_argument('--timeout', type=float, default=120)
    parser.add_argument('--build-timeout', type=float, default=1200)
    parser.add_argument('--output', type=Path, default=ROOT / '.build/runs')
    args = parser.parse_args(argv)
    if not 1 <= args.jobs <= 8 or not 0 < args.timeout <= 3600 or not 0 < args.build_timeout <= 3600:
        parser.error('jobs must be 1..8; timeouts must be >0 and <=3600 seconds')
    if args.action in PREPARATION_ACTIONS and (
            args.candidate_revision or args.preparation_revision or args.mutations or args.prune_builds):
        parser.error('candidate switches require the production command')
    activation = ROOT / '.tools/environment.json'
    if activation.is_file() and args.action in PREPARATION_ACTIONS:
        os.environ.update(json.loads(activation.read_text()))
    if args.action == FORMAL and (args.profile == 'primary' or args.mutations or args.prune_builds):
        parser.error('queue formal uses the small geometry and separate proof modes')
    if args.formal_mode and args.action != FORMAL:
        parser.error('formal mode requires the formal command')
    if args.formal_solver and (args.action != FORMAL or args.formal_mode in ('invariant', 'bmc')):
        parser.error('--formal-solver requires an SMTBMC queue mode')
    profiles = ('small',) if args.action == FORMAL else (
        (args.profile,) if args.profile else ('primary', 'small'))
    results = [execute_profile(args, profile) for profile in profiles]
    return max(results)
