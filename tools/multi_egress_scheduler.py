"""Run the independent scheduler fixture and exact-source production campaigns."""
import argparse
import json
import os
import re
import resource
import shlex
import shutil
import subprocess
import time
from pathlib import Path
from uuid import uuid4

from evidence import Case, IGNORED, ROOT, Run, completed, output, sha, utc
from registry import read, sources

PREPARATION = 'multi-egress-scheduler-preparation'
CANDIDATE = 'multi-egress-scheduler-candidate'
FORMAL = 'multi-egress-scheduler-formal'
SUITE = 'multi-egress-scheduler/suites.json'
LOCKS = ('tools/dependencies.json', 'tools/packages.lock.json')
PRODUCTION_TOPS = {
    'rtl/multi_egress/tm_scheduler.sv',
    'rtl/multi_egress/tm_scheduler_core.sv',
    'rtl/multi_egress/tm_queues.sv',
    'dv/multi_egress_scheduler/scheduler_production.sv',
}
CONTRACTS = tuple(
    f'docs/spec/{name}.md' for name in ('multi-egress-traffic-manager',
                                      'multi-egress-interfaces', 'verification',
                                      'formal', 'reset-timing')
)
FORMAL_MUTATIONS = {
    'mutation-wrong-visit': ('resume-quantum', 'cover-park', 'a_quantum_event'),
    'mutation-early-successor': ('post-edge-window', 'cover-slots', 'a_window'),
    'mutation-bad-debit': ('port-debit', 'cover-slots', 'a_port_charge'),
    'mutation-repeated-park': ('repeated-park', 'parked-bmc', 'a_new_park'),
}
RUNNER_FILES = ('Makefile', 'tools/run.py', 'tools/multi_egress_scheduler.py',
                'tools/evidence.py', 'tools/failure_capture.py', 'tools/registry.py',
                'tools/dependencies.json', 'tools/packages.lock.json')


def launch_run(args, profile, declared):
    stamp = utc().replace(':', '')
    directory = args.output.resolve() / f'{args.action}-{profile}-{stamp}-{uuid4().hex[:8]}'
    registry = f'verification/sources/{args.action}.json'
    identity = [*RUNNER_FILES, *CONTRACTS, registry, f'verification/{SUITE}',
                *declared['sources'], *declared['headers']]
    if args.action == CANDIDATE:
        identity.extend(('tools/scheduler_mutations.py', 'tools/qualify_scheduler.sh'))
    if args.action == FORMAL:
        identity.extend(('tools/formal_symbols.py', 'tools/scheduler_mutations.py',
                         'formal/multi_egress_scheduler/fp-sched.md'))
    run = Run(directory, profile, source_paths=identity)
    run.scope = 'Independent scheduler signal-fixture campaign'
    return run


def build(run, args, top, registered, stage, mutation=None):
    name = 'uvm-build' if stage == 'fixture' else f'{stage}-uvm-build'
    if mutation:
        name = f'{stage}-{mutation}-build'
    case = Case(run, name)
    case.data['source_capture_paths'] = run.provenance['source_identity_paths']
    uvm = Path(os.environ.get('UVM_HOME', '')) / 'src'
    if stage == 'fixture' and uvm.resolve() != ROOT / '.deps/src/uvm/src':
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
    if stage != 'fixture':
        argv.append('+define+SCHEDULER_PRODUCTION')
        if mutation is None:
            argv.append('--coverage')
    if stage == 'modeled-queue':
        argv.append('+define+SCHEDULER_MODELED_QUEUE')
    argv.extend('+incdir+' + path for path in registered['include_dirs'])
    source_files = registered['sources']
    if mutation is not None:
        from scheduler_mutations import create
        try:
            original, modified = create(ROOT, case.path, mutation)
        except (OSError, ValueError) as error:
            case.finish('NOT_RUN', str(error))
            return None
        case.data['artifacts']['disposable_source'] = str(modified)
        case.data.update(mutation_source=str(original), mutation_sha256=sha(modified))
        source_files = [str(modified) if path == original else path for path in source_files]
    argv.extend(source_files)
    argv.extend(['--top-module', top, '--Mdir', str(case.path / 'obj')])
    step = case.execute(argv, timeout=args.build_timeout, stem='compile')
    result, reason = step['result'], step['first_failure']
    executable = case.path / 'obj' / ('V' + top)
    if IGNORED.search(output(step)):
        result, reason = 'UNSUPPORTED', 'A required SystemVerilog construct was ignored'
    elif result == 'PASS' and not executable.is_file():
        result, reason = 'TOOL_ERROR', 'Compiler did not create the simulation executable'
    if case.finish(result, reason):
        return executable
    if args.prune_builds and (case.path / 'obj').is_dir():
        shutil.rmtree(case.path / 'obj')
    return None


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
    production = args.action == CANDIDATE
    mutation = '+SCHED_EXPECT_RTL_FAILURE' in switches
    native = production and not mutation and '+SCHED_RTL_NEIGHBOR' not in switches
    marker = ('SCHEDULER_MUTATION_PASS' if mutation else
              'SCHEDULER_PRODUCTION_PASS' if production else 'SCHEDULER_PREPARATION_PASS')
    database = case.path / 'coverage.dat'
    if native:
        argv.append(f'+verilator+coverage+file+{database}')
    step = case.execute(argv, timeout=args.timeout, cwd=case.path, stem='simulate')
    result, reason = completed(step, marker)
    if result == 'PASS' and output(step).splitlines().count(marker) != 1:
        result, reason = 'FAIL', 'Missing unique HDL completion marker'
    if result == 'PASS' and native:
        if not database.is_file() or database.stat().st_size == 0:
            result, reason = 'TOOL_ERROR', 'Native coverage database is missing'
        else:
            case.data['artifacts']['native_coverage'] = str(database)
    if production and result != 'PASS':
        public = [line for line in output(step).splitlines() if line.startswith('SCHED_PUBLIC ')]
        if public:
            report = case.path / 'public-failure.txt'
            identity = run.provenance
            report.write_text(
                f'command={args.command}\ncandidate={args.candidate_sha}\ndv={args.dv_sha}\n'
                f'combined={identity["source_revision"]}\ntree={identity["effective_tree"]}\n'
                f'profile={run.profile}\ncase={name}\nseed={seed}\n'
                + '\n'.join(public) + '\n')
            case.data['artifacts']['public_failure'] = str(report)
    return trace if case.finish(result, reason) else None


def git(*args):
    return subprocess.check_output(['git', *args], cwd=ROOT, text=True,
                                   stderr=subprocess.DEVNULL, timeout=30).strip()


def verify_sources(run, args, registered):
    for name, revision in (('candidate', args.candidate_sha), ('DV', args.dv_sha)):
        if not revision or not re.fullmatch(r'[0-9a-f]{40}', revision):
            raise ValueError(f'{name} requires a full commit SHA')
        if git('cat-file', '-t', revision) != 'commit':
            raise ValueError(f'{name} SHA must name a commit')
        git('merge-base', '--is-ancestor', revision, 'HEAD')
    if git('status', '--porcelain'):
        raise ValueError('Production qualification requires a clean combined worktree')
    paths = registered['sources'] + registered['headers']
    tops = PRODUCTION_TOPS
    if args.action == FORMAL:
        tops = {path for path in tops if path.startswith('rtl/')} | {
            'formal/multi_egress_scheduler/scheduler_formal.sv',
        }
    if not tops.issubset(paths) or any(p.startswith('dv/designer/') for p in paths):
        raise ValueError('Production modules and the independent adapter are required')
    include_paths = {Path(p).name: p for p in paths}
    include_paths['uvm_macros.svh'] = 'locked UVM'
    for path in paths:
        includes = re.findall(r'(?m)^\s*`include\s+"([^"]+)"', (ROOT / path).read_text())
        if any(include not in include_paths for include in includes):
            raise ValueError(f'Unregistered HDL include in {path}')
    checked_dv_inputs = ['tools/scheduler_mutations.py']
    if args.action == FORMAL:
        checked_dv_inputs.append('tools/formal_symbols.py')
    for path in [*paths, *RUNNER_FILES, *CONTRACTS, *checked_dv_inputs,
                 f'verification/sources/{args.action}.json', f'verification/{SUITE}']:
        revision = args.candidate_sha if path.startswith('rtl/') or path in LOCKS else args.dv_sha
        if git('hash-object', path) != git('rev-parse', f'{revision}:{path}'):
            raise ValueError(f'Unexpected build input: {path}')

    uvm = Path(os.environ.get('UVM_HOME', '')).resolve()
    installation = uvm.parents[2]
    stamp = json.loads((installation / '.tools/setup.json').read_text())
    uvm_files = stamp['uvm_digests']
    if (uvm != installation / '.deps/src/uvm' or not uvm_files or
            stamp['sources'] != json.loads((ROOT / LOCKS[0]).read_text())):
        raise ValueError('Use the validated toolchain installation')
    for path, digest in uvm_files.items():
        if not path.startswith('.deps/src/uvm/') or sha(installation / path) != digest:
            raise ValueError(f'Locked UVM input mismatch: {path}')
    tool_digests = {}
    tools = (('yosys', 'yosys-abc', 'yosys-smtbmc', 'sby', 'z3') if args.action == FORMAL else
             ('verilator', 'verilator_bin', 'verilator_coverage'))
    if args.formal_solver == 'bitwuzla':
        from formal_smoke_bitwuzla import bitwuzla_installation
        run.provenance['bitwuzla_installation'] = bitwuzla_installation(installation)
        tools += ('bitwuzla',)
    for name in tools:
        executable = shutil.which(name)
        if not executable or not Path(executable).resolve().is_relative_to(installation / '.tools/install'):
            raise ValueError(f'{name} must come from the locked installation')
        tool_digests[name] = sha(executable)
    if args.formal_solver:
        executable = shutil.which(args.formal_solver)
        run.versions[args.formal_solver] = subprocess.check_output(
            [executable, '--version'], text=True, timeout=30).strip()
        run.provenance['solver_executable'] = executable
    run.provenance.update(candidate_revision=args.candidate_sha, dv_revision=args.dv_sha,
                          effective_tree=git('rev-parse', 'HEAD^{tree}'),
                          locked_uvm_digests=uvm_files, build_tool_digests=tool_digests,
                          toolchain_setup_sha256=sha(installation / '.tools/setup.json'))


def mutations(run, args, stage, declared, registered, executable):
    from scheduler_mutations import MUTATIONS

    chosen = (args.only_mutation,) if args.only_mutation else tuple(MUTATIONS)
    originals = []
    for mutation in chosen:
        switches = [f'+SCHED_RTL_WITNESS={mutation}']
        prefix = f'{stage}-{mutation}'
        originals.append(simulate(run, args, executable, prefix + '-original', switches))
        modified = build(run, args, declared['top'], registered, stage, mutation)
        simulate(run, args, modified, prefix + '-legal-neighbor', [*switches, '+SCHED_RTL_NEIGHBOR'])
        simulate(run, args, modified, prefix + '-detect', [*switches, '+SCHED_EXPECT_RTL_FAILURE'])
        if args.prune_builds and modified is not None:
            shutil.rmtree(modified.parent)
    return originals


def run_stage(run, args, stage, declared, registered, selection):
    executable = build(run, args, declared['top'], registered, stage)
    try:
        simulate_stage(run, args, stage, declared, registered, selection, executable)
    finally:
        if args.prune_builds and executable is not None:
            shutil.rmtree(executable.parent)


def simulate_stage(run, args, stage, declared, registered, selection, executable):
    prefix = '' if stage == 'fixture' else stage + '-'
    if args.stress_only:
        simulate(run, args, executable, prefix + 'stress', ['+SCHED_STRESS'])
        return
    if args.mutations_only:
        mutations(run, args, stage, declared, registered, executable)
        return
    if args.witness:
        switches = {
            'parked-cursor': ['+SCHED_PARKED_CURSOR'],
            'parked-cursor-neighbor': ['+SCHED_PARKED_CURSOR', '+SCHED_PARKED_CURSOR_NEIGHBOR'],
        }[args.witness]
        simulate(run, args, executable, prefix + args.witness, switches)
        return
    if args.smoke:
        simulate(run, args, executable, prefix + 'transport-smoke', ['+SCHED_SMOKE'])
        return
    traces = []
    if stage != 'fixture':
        for name, options in (
            ('parked-cursor', ['+SCHED_PARKED_CURSOR']),
            ('parked-cursor-neighbor', ['+SCHED_PARKED_CURSOR', '+SCHED_PARKED_CURSOR_NEIGHBOR']),
        ):
            traces.append(simulate(run, args, executable, prefix + name, options))
    traces.append(simulate(run, args, executable, prefix + 'directed', ['+SCHED_DIRECTED']))
    replay_plan = selection['replay']
    replay_seed = replay_plan['seed']
    baseline = None
    if stage != 'fixture':
        switches = ['+SCHED_ADAPTER_WITNESS']
        traces.append(simulate(run, args, executable, prefix + 'adapter-legal', switches))
        for fault in ('old-head-bypass', 'lost-lane', 'shifted-edge', 'missing-slot-write',
                      'duplicate-slot-write', 'wrong-slot-destination'):
            simulate(run, args, executable, prefix + fault,
                     [*switches, f'+SCHED_OBSERVATION_FAULT={fault}'])
    if stage != 'fixture':
        traces.append(simulate(run, args, executable, prefix + 'stress', ['+SCHED_STRESS']))
        traces.append(simulate(run, args, executable, prefix + 'full-queue-depths',
                               ['+SCHED_STRESS', '+SCHED_DEPTH_SWEEP']))
        traces.append(simulate(run, args, executable, prefix + 'numeric-endpoints',
                               ['+SCHED_STRESS', '+SCHED_NUMERIC_SWEEP']))
    for seed in selection['seeds']:
        trace = simulate(run, args, executable, f'{prefix}seed-{seed}', [f'+SCHED_SEED={seed}'], seed)
        traces.append(trace)
        if seed == replay_seed:
            baseline = trace
    for repeat in range(1, replay_plan['repeats'] + 1):
        name = f'{prefix}seed-{replay_seed}-replay-{repeat}'
        if baseline is None:
            Case(run, name, replay_seed).finish('NOT_RUN', 'The replay baseline did not complete')
        else:
            simulate(run, args, executable, name, [f'+SCHED_SEED={replay_seed}'], replay_seed, baseline)
    if args.mutations and stage == 'real-queue':
        traces.extend(mutations(run, args, stage, declared, registered, executable))
    if stage != 'fixture':
        code_coverage(run, stage, traces)


def uncovered_reason(fields, profile, covered_branches):
    point = fields.get('o', '')
    path = fields.get('f', '')
    if (path == 'rtl/multi_egress/tm_class_select.sv' and fields.get('t') == 'expr' and
            point == '(found==0 && group_eligible[candidate+:1]==1) => 1' and
            (path, fields['l'], fields['h'], 'if') in covered_branches):
        return 'The locked Verilator samples this expression after the taken branch sets found; the branch counter is hit'
    toggle = re.fullmatch(r'(.+)\[(\d+)\]:[01]->[01]', point)
    if fields.get('t') != 'toggle' or not toggle:
        return None
    signal, bit = toggle[1], int(toggle[2])
    max_length = 192 if profile == 'small' else 1536
    length_signal = (signal == 'length' or re.search(r'(?:\.metadata|_metadata(?:\[\d+\])?)\.length$', signal) or
                     re.search(r'(?:^|\.)head_length(?:\[\d+\])?$', signal))
    if length_signal and bit >= max_length.bit_length():
        return f'Frame-length encoding above the legal {max_length}-byte maximum'
    max_cells = (max_length + 63) // 64
    if (re.search(r'(?:\.metadata|_metadata(?:\[\d+\])?)\.cells$', signal) and
            bit >= max_cells.bit_length()):
        return f'Published cell count is limited to {max_cells}'
    if path == 'rtl/multi_egress/tm_token_bucket.sv' and signal == 'capacity' and bit < 16:
        return 'Integer byte capacity has zero Q16.16 fractional bits'
    visit_sources = {'rtl/multi_egress/tm_drr_state.sv', 'rtl/multi_egress/tm_scheduler_core.sv',
                     'rtl/multi_egress/tm_scheduler.sv'}
    if (path in visit_sources and bit == 12 and
            re.fullmatch(r'deficit(?:\[\d+\])?|g_class\[\d+\]\.next_deficit', signal)):
        return 'Retained credit is below one quantum and credit after a miss is below one frame'
    if (path == 'rtl/multi_egress/tm_drr_state.sv' and bit == 13 and
            re.fullmatch(r'g_class\[\d+\]\.credit', signal)):
        return 'Headroom above the maximum quantum plus residual credit'
    if path in {*visit_sources, 'rtl/multi_egress/tm_frame_slots.sv'} and re.fullmatch(
            r'slot_control(?:\[\d+\])+\.destination', signal):
        return 'The destination field in each physical bank reports its fixed index'
    if bit >= 2 and re.fullmatch(r'(?:binding|dispatched)\[\d+\]\.qid', signal):
        return 'The upper QID bits identify the fixed physical egress lane'
    if (bit >= 2 and path == 'rtl/multi_egress/tm_queues.sv' and
            re.fullmatch(r'selected_qid\[\d+\]', signal)):
        return 'The upper QID bits are assigned the elaborated egress index'
    if (bit >= 2 and path == 'rtl/multi_egress/tm_frame_slots.sv' and signal == 'binding.qid'):
        return 'The upper QID bits identify the fixed physical egress lane'
    if bit >= 2 and path in {'rtl/multi_egress/tm_scheduler_core.sv', 'rtl/multi_egress/tm_scheduler.sv'}:
        stored_qid = re.fullmatch(r'(?:slot_capture|slots)\[(\d+)\]\[\d+\]\.qid|'
                                  r'(?:active_owner|next_owner)\[(\d+)\]\.qid', signal)
        if stored_qid:
            lane = int(stored_qid[1] or stored_qid[2])
            if not (lane & (1 << (bit - 2))):
                return 'This QID bit is zero for both the fixed physical egress and an empty slot'
    return None


def code_coverage(run, stage, traces):
    case = Case(run, f'{stage}-code-coverage')
    completed_traces = [trace for trace in traces if trace is not None]
    if not completed_traces:
        case.finish('NOT_RUN', 'No native coverage from passing cases')
        return
    database = case.path / 'production.dat'
    step = case.execute(['verilator_coverage', '--write', database,
                         *(trace.with_name('coverage.dat') for trace in completed_traces)],
                        timeout=120, stem='merge')
    if step['result'] != 'PASS':
        case.finish(step['result'], step['first_failure'])
        return
    counts = {}
    uncovered = []
    points = []
    for line in database.read_text().splitlines():
        point = re.fullmatch(r"C '(.*)' (\d+)", line)
        if not point:
            continue
        fields = dict(part.split('\x02', 1) for part in point[1].split('\x01') if '\x02' in part)
        path = fields.get('f', '')
        kind = fields.get('t', '')
        if not path.startswith('rtl/') or kind not in {'line', 'branch', 'expr', 'toggle'}:
            continue
        points.append((fields, int(point[2]) > 0))
    covered_branches = {(fields['f'], fields['l'], fields['h'], fields['o'])
                        for fields, hit in points if hit and fields['t'] == 'branch'}
    for fields, hit in points:
        path, kind = fields['f'], fields['t']
        item = counts.setdefault(path, {}).setdefault(kind, {'covered': 0, 'total': 0})
        item['total'] += 1
        item['covered'] += hit
        if not hit:
            reason = uncovered_reason(fields, run.profile, covered_branches)
            uncovered.append(dict(path=path, kind=kind, line=fields.get('l'),
                                  column=fields.get('n'), point=fields.get('o'),
                                  hierarchy=fields.get('h'),
                                  reason=reason or 'Requires stimulus or source review'))
    if not counts:
        case.finish('TOOL_ERROR', 'No production RTL coverage points')
        return
    report = case.path / 'code-coverage.json'
    complete = len(traces) == len(completed_traces)
    unresolved = sum(point['reason'] == 'Requires stimulus or source review' for point in uncovered)
    report.write_text(json.dumps(dict(complete=complete, review_complete=complete and not unresolved,
                                     unresolved=unresolved, counts=counts, uncovered=uncovered),
                                 indent=2) + '\n')
    case.data['artifacts'].update(native_coverage=str(database), code_coverage=str(report))
    case.finish('PASS', collection_complete=complete, unresolved=unresolved)
    audit = Case(run, f'{stage}-code-coverage-review')
    audit.data['artifacts']['code_coverage'] = str(report)
    if not complete:
        audit.finish('NOT_RUN', 'Required passing simulation coverage is missing')
    elif unresolved:
        audit.finish('INCONCLUSIVE', f'{unresolved} native points require stimulus or source review')
    else:
        audit.finish('PASS')


def run_formal(run, args, declared, registered):
    from scheduler_mutations import create

    includes = ['-I' + str(ROOT / directory) for directory in registered['include_dirs']]
    profile_parameter = '-GPROFILE=0' if run.profile == 'primary' else '-GPROFILE=1'
    tasks = {
        'prove': ('prove', 32, declared['top'], '-GPROFILE=1'),
        'cover': ('cover', 52, declared['top'], '-GPROFILE=1'),
        'bmc': ('bmc', 24, declared['top'], '-GPROFILE=1'),
        'parked-bmc': ('bmc', 36, declared['top'], '-GPROFILE=1 -GPARKED_WITNESS=1'),
        'bucket-prove': ('prove', 3, 'scheduler_bucket_formal', ''),
        'slot-prove': ('prove', 5, 'scheduler_slot_formal', '-GPROFILE=1'),
        'visit-prove': ('prove', 3, 'scheduler_visit_formal', ''),
        'charge-prove': ('prove', 4, 'scheduler_charge_formal', '-GPROFILE=1'),
        'lane0-prove': ('prove', 4, 'scheduler_lane_formal', '-GPROFILE=1 -GFOCUS_LANE=0'),
        'lane1-prove': ('prove', 4, 'scheduler_lane_formal', '-GPROFILE=1 -GFOCUS_LANE=1'),
        'ownership-prove': ('prove', 3, 'scheduler_ownership_formal', '-GPROFILE=1'),
        'integration-prove': ('prove', 3, 'scheduler_integration_formal', profile_parameter),
        'cover-park': ('cover', 32, declared['top'], '-GPROFILE=1 -GCOVER_WITNESS=1'),
        'cover-slots': ('cover', 30, declared['top'], '-GPROFILE=1 -GCOVER_WITNESS=2'),
    }
    focused = ('parked-bmc', 'bucket-prove', 'cover-park', 'cover-slots',
               'legal-bmc-park', 'legal-bmc-slots', *FORMAL_MUTATIONS)
    partitions = ('bucket-prove', 'slot-prove', 'visit-prove', 'charge-prove',
                  'lane0-prove', 'lane1-prove', 'ownership-prove', 'integration-prove')
    if args.formal_mode == 'focused':
        task_names = focused
    elif args.formal_mode == 'partitioned':
        task_names = partitions
    elif args.formal_mode:
        task_names = (args.formal_mode,)
    else:
        task_names = (*focused, *partitions[1:], 'prove-pdr', 'prove', 'cover', 'bmc')
    tasks['prove-pdr'] = tasks['prove']
    for family in ('park', 'slots'):
        _, depth, top, parameters = tasks['cover-' + family]
        tasks['legal-bmc-' + family] = ('bmc', depth, top, parameters)
    for task in task_names:
        case = Case(run, 'fp-sched-' + task)
        paths = [ROOT / path for path in registered['sources']]
        expected_failure = None
        settings = task
        if task in FORMAL_MUTATIONS:
            mutation, settings, expected_failure = FORMAL_MUTATIONS[task]
            try:
                original, modified = create(ROOT, case.path, mutation)
            except (OSError, ValueError) as error:
                case.finish('NOT_RUN', str(error))
                continue
            paths = [modified if path == ROOT / original else path for path in paths]
            case.data.update(mutation_source=str(original), mutation_sha256=sha(modified))
            case.data['artifacts']['disposable_source'] = str(modified)
        mode, depth, top, parameters = tasks[settings]
        if expected_failure:
            mode = 'bmc'
        source_argv = ' '.join([*includes, *map(str, paths)])
        solver = args.formal_solver or 'z3'
        engine = 'abc pdr' if task == 'prove-pdr' else f'smtbmc {solver}'
        config = case.path / 'fp-sched.sby'
        config.write_text(
            f'[options]\nmode {mode}\ndepth {depth}\n\n[engines]\n{engine}\n'
            f'\n[script]\nread_slang --top {top} {parameters} {source_argv}\n'
            f'select -assert-none t:$anyseq t:$anyconst\nprep -top {top}\n'
        )
        case.data['artifacts'].update(formal_config=str(config), proof_output=str(case.path / 'work'))
        start = time.monotonic()
        step = case.execute(['sby', '-f', '-d', case.path / 'work', config],
                            timeout=args.timeout, stem='sby')
        elapsed = round(time.monotonic() - start, 3)
        result, reason = completed(step, 'DONE (PASS,')
        stdout = output(step)
        if args.formal_solver:
            commands = [line.split('starting process ', 1)[1] for line in stdout.splitlines()
                        if 'starting process ' in line and 'yosys-smtbmc' in line]
            model = case.path / 'work/model/design_smt2.smt2'
            case.data.update(wall_seconds=elapsed,
                             smt_model_sha256=sha(model) if model.is_file() else None,
                             peak_child_rss_kib=resource.getrusage(resource.RUSAGE_CHILDREN).ru_maxrss,
                             smtbmc_commands=commands)
            if result == 'PASS' and (not commands or
                    any(f' -s {solver} ' not in command for command in commands)):
                result, reason = 'TOOL_ERROR', f'Missing executed smtbmc {solver} command'
        if result != 'TIMEOUT' and 'DONE (FAIL,' in stdout:
            result, reason = 'FAIL', 'Counterexample or unreached cover'
        elif result != 'TIMEOUT' and 'DONE (UNKNOWN,' in stdout:
            result, reason = 'INCONCLUSIVE', 'Engine returned UNKNOWN'
        if expected_failure and result != 'TIMEOUT':
            counterexample = case.path / 'work' / 'engine_0' / 'trace.vcd'
            names = re.findall(r'Assert failed in [^:\n]+: ([^\n]+)', stdout)
            named = any(name.split('.')[-1].strip() == expected_failure for name in names)
            if step['returncode'] == 2 and result == 'FAIL' and named and counterexample.is_file():
                case.data['artifacts']['counterexample'] = str(counterexample)
                result, reason = 'PASS', None
            else:
                result, reason = 'FAIL', f'Expected an SBY counterexample for {expected_failure}'
        case.finish(result, reason, mode=mode, task=task, depth=depth, expected_failure=expected_failure,
                    engine=engine, timeout_seconds=args.timeout)
    return run.finish()


def campaign(args, profile):
    declared = read(f'sources/{args.action}.json')
    run = launch_run(args, profile, declared)
    production = args.action in (CANDIDATE, FORMAL)
    try:
        registered = sources(args.action)
        if production:
            run.scope = (f'FP-SCHED production {profile}-profile formal' if args.action == FORMAL else
                         'Independent production scheduler simulation')
            verify_sources(run, args, registered)
    except (OSError, ValueError, KeyError, IndexError, subprocess.SubprocessError) as error:
        Case(run, 'source-validation').finish('TOOL_ERROR', str(error))
        return run.finish()
    if args.action == FORMAL:
        return run_formal(run, args, declared, registered)
    selection = read(SUITE)['candidate' if production else 'preparation']
    stages = (args.stage,) if args.stage else selection.get('stages', ['fixture'])
    if not stages or not selection['seeds']:
        Case(run, 'selection').finish('NOT_RUN', 'Empty stage or seed selection')
    for stage in stages:
        run_stage(run, args, stage, declared, registered, selection)
    return run.finish()

def main(argv):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', choices=(PREPARATION, CANDIDATE, FORMAL))
    parser.add_argument('--profile', choices=('primary', 'small'))
    parser.add_argument('--jobs', type=int, default=2)
    parser.add_argument('--timeout', type=float, default=120)
    parser.add_argument('--build-timeout', type=float, default=1200)
    parser.add_argument('--output', type=Path, default=ROOT / '.build/runs')
    parser.add_argument('--formal-mode', choices=('prove-pdr', 'prove', 'cover', 'bmc', 'focused', 'parked-bmc', 'bucket-prove',
                                                      'slot-prove', 'visit-prove', 'charge-prove',
                                                      'lane0-prove', 'lane1-prove', 'ownership-prove',
                                                      'integration-prove', 'partitioned',
                                                      'cover-park', 'cover-slots', 'legal-bmc-park',
                                                      'legal-bmc-slots', *FORMAL_MUTATIONS))
    parser.add_argument('--formal-solver', choices=('z3', 'bitwuzla'),
                        help='Evaluate an explicit SMT solver on a single benchmark obligation')
    parser.add_argument('--stress-only', action='store_true')
    parser.add_argument('--mutations', action='store_true')
    parser.add_argument('--mutations-only', action='store_true')
    parser.add_argument('--only-mutation')
    parser.add_argument('--prune-builds', action='store_true')
    parser.add_argument('--candidate-sha')
    parser.add_argument('--dv-sha')
    parser.add_argument('--witness', choices=('parked-cursor', 'parked-cursor-neighbor'))
    parser.add_argument('--stage', choices=('modeled-queue', 'real-queue'))
    parser.add_argument('--smoke', action='store_true', help='Check only the signal and monitor transport')
    args = parser.parse_args(argv)
    if not 1 <= args.jobs <= 8 or not 0 < args.timeout <= 3600 or not 0 < args.build_timeout <= 3600:
        parser.error('jobs must be 1..8 and timeouts must be >0 and <=3600 seconds')
    args.command = shlex.join(['python3', 'tools/run.py', *argv])
    if args.mutations or args.mutations_only or args.only_mutation:
        from scheduler_mutations import MUTATIONS
        if (args.action != CANDIDATE or args.profile != 'small' or
                args.stage == 'modeled-queue' or args.witness):
            parser.error('RTL mutations use the real-queue small profile')
        if args.only_mutation and (not args.mutations_only or args.only_mutation not in MUTATIONS):
            parser.error('select a registered mutation with --mutations-only')
        if args.mutations_only:
            args.stage = 'real-queue'
    if args.stress_only and (args.action != CANDIDATE or args.witness or
                             args.mutations or args.mutations_only or args.smoke):
        parser.error('stress-only is a scoped production simulation')
    if args.action == FORMAL and (args.stage or args.witness or args.smoke):
        parser.error('FP-SCHED is scoped to the small production profile')
    if args.action == FORMAL and args.profile == 'primary' and args.formal_mode != 'integration-prove':
        parser.error('The primary formal job checks integration and physical lane mapping')
    if args.formal_solver and (args.action != FORMAL or args.formal_mode not in ('bucket-prove', 'bmc')):
        parser.error('--formal-solver requires FP-SCHED bucket-prove or bmc')
    if args.action != FORMAL and args.formal_mode:
        parser.error('formal mode requires the FP-SCHED command')
    if args.action == PREPARATION and (args.candidate_sha or args.dv_sha or args.stage or args.witness):
        parser.error('production options require the candidate action')
    if args.action == CANDIDATE and args.smoke:
        parser.error('candidate requires a checked production selection')
    if args.witness and args.smoke:
        parser.error('witness and smoke selections are mutually exclusive')
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    activation = ROOT / '.tools/environment.json'
    if args.action == PREPARATION and activation.is_file():
        os.environ.update(json.loads(activation.read_text()))
    profiles = (args.profile,) if args.profile else ('primary', 'small')
    if args.action == FORMAL:
        profiles = (args.profile or 'small',)
    return max([campaign(args, profile) for profile in profiles])
