#!/usr/bin/env python3
"""Run the pinned blind RTL measurement and publish source-free verdicts."""

import argparse
from collections import Counter, defaultdict
from contextlib import contextmanager
import csv
from datetime import datetime
from dataclasses import asdict
import gzip
import hashlib
import importlib.util
import io
import json
import os
from pathlib import Path
import re
import resource
import shutil
import subprocess
import sys
import tempfile

from suites import (BLOCKS, BOUNDARIES, DESIGNER_MARKERS, DESIGNER_RUNNERS, DV_MARKERS,
                    PROFILES, designer_build, designer_trials, dv_build, pool_trials,
                    queue_trials, scheduler_trials, tx_trials)

BASE = '1280fdd9053042a17be99af4b781fbba963d332a'
POPULATION = 'b186bbcf2d89ef40b97cd9fd65001795f6db79d7'
MEASUREMENT = 'mutation/blind/measurement'
HERE = Path(__file__).resolve().parent
NAMES = dict(zip(('Resource pools', 'Descriptor queues', 'Scheduler', 'Payload memory and TX'),
                 BLOCKS, strict=True))
COUNTS = dict(zip(BLOCKS, (20, 20, 30, 40), strict=True))
ID = re.compile(r'm-[0-9a-f]{18}\Z')
COMPLETE = {'PASS', 'DETECTED', 'NOT_APPLICABLE'}
COVERAGE = {'CAMPAIGN', 'DIRECTED_TRIGGER', 'MANDATORY_BIN', 'MISSING_TRIGGERS',
            'SEED_ACTIVITY', 'SEED_DISTINCT', 'SHORT_SEED', 'WITNESS',
            'QUEUE_ACTIVITY_FLOOR', 'QUEUE_COVERAGE', 'STORE_COVERAGE', 'NEXT_EDGE_REUSE_NEIGHBOR'}
INFRASTRUCTURE = {'CONFIG', 'DIRECTED_CONFIG', 'EMPTY_OBSERVATION', 'MONITOR_EDGE_COUNT',
                  'POOL_CONFIG', 'POOL_SELECTION', 'QUEUE_CONFIG', 'QUEUE_SELECTION',
                  'QUEUE_SAMPLE_COUNT', 'QUEUE_COMPACT_ABI', 'REPLAY_OPEN', 'SIMULATOR_SEED',
                  'TRACE', 'TRACE_OPEN', 'TRACE_PATH', 'COVERAGE_PATH', 'COVERAGE_OPEN',
                  'COMMIT_TRACE_PATH', 'COMMIT_TRACE_OPEN', 'LENGTH_SWEEP_CONFIG',
                  'MISSING_DETECTOR', 'MISSING_ASSERTION', 'NO_PHYSICAL_CHECKS',
                  'COUNTS', 'MISSING_SAMPLE', 'NO_SAMPLE', 'DUPLICATE_SAMPLE',
                  'MIXED_CYCLE', 'EDGE_SEQUENCE', 'OBSERVATION_DETECTOR',
                  'REPLAY', 'SEED_REPLAY', 'TRACE_INPUT', 'STIMULUS_RANDOM'}
WATCHDOG = {'DRAIN', 'QUEUE_DRAIN', 'SHUTDOWN_WATCHDOG'}
POOL_ASSERTION_FILES = {'tm_cell_pool.sv', 'tm_descriptor_pool.sv', 'tm_reservation_accounting.sv',
                        'tm_resource_pools.sv'}
DESIGNER_ASSERTION_FILES = {'tm_drr_assertions.sv', 'tm_scheduler_assertions.sv',
                            'tm_memory_tx_assertions.sv'}
# The frozen adapter has one property without a SystemVerilog label.
UNLABELED_DV_ASSERTIONS = {('memory_tx_candidate_adapter.sv', '87')}
BASE_BINDINGS = {
    'pools': 'tm_resource_pools', 'queues': 'tm_queues', 'scheduler': 'tm_scheduler',
    'modeled-queue': 'tm_scheduler_core', 'A': 'tm_memory_tx', 'B': 'tm_memory_tx_system', 'C': 'tm_memory_tx_pooled',
    'store': 'tm_payload_store',
}


def digest(data):
    return hashlib.sha256(data).hexdigest()


def file_hash(path):
    with Path(path).open('rb') as stream:
        return hashlib.file_digest(stream, 'sha256').hexdigest()


def git(root, *args, data=None):
    return subprocess.run(['git', '-C', str(root), *args], input=data, check=True,
                          stdout=subprocess.PIPE, stderr=subprocess.PIPE).stdout


def save(path, value):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(value, indent=2, sort_keys=True) + '\n')


def projection(root):
    raw = git(root, 'show', f'{POPULATION}:{MEASUREMENT}/manifest.csv')
    rows = {}
    for row in csv.DictReader(io.StringIO(raw.decode())):
        ident = row['mutant_id']
        sha = row['patch_sha256']
        if not ID.fullmatch(ident) or ident in rows or not re.fullmatch(r'[0-9a-f]{64}', sha):
            raise ValueError('Malformed or duplicate opaque manifest identity')
        profiles = [int(key) for key in row['applicable_profiles'].split(';')]
        latencies = [int(key) for key in row['applicable_ram_latencies'].split(';')]
        if not profiles or not set(profiles) <= {0, 1} or not latencies or not set(latencies) <= {1, 2}:
            raise ValueError('Malformed configuration applicability')
        patch = f'{MEASUREMENT}/{ident}.patch'
        git(root, 'cat-file', '-e', f'{POPULATION}:{patch}')
        rows[ident] = dict(id=ident, block=NAMES[row['block']], patch=patch, sha256=sha,
                           profiles=profiles, latencies=latencies)
    if Counter(row['block'] for row in rows.values()) != COUNTS:
        raise ValueError('Unexpected measurement population counts')
    return [rows[key] for key in sorted(rows)]


def pilot(population):
    return {block: [r['id'] for r in population if r['block'] == block][:2] for block in BLOCKS}


def variants(row):
    for profile, number in PROFILES.items():
        if number not in row['profiles']:
            continue
        latencies = row['latencies'] if row['block'] == 'memory-tx' else [None]
        for latency in latencies:
            for side, boundary in BOUNDARIES[row['block']]:
                yield profile, latency, side, boundary


@contextmanager
def isolated(root, row, private):
    with tempfile.TemporaryDirectory(prefix='source-', dir=private) as temporary:
        source = Path(temporary) / 'tree'
        git(root, 'worktree', 'add', '--quiet', '--detach', str(source), BASE)
        try:
            base_tree = git(source, 'rev-parse', 'HEAD^{tree}').decode().strip()
            if git(source, 'status', '--porcelain'):
                raise ValueError('Fresh worktree is dirty')
            changed = []
            if row.get('patch'):
                patch = git(root, 'show', f'{POPULATION}:{row["patch"]}')
                if digest(patch) != row['sha256']:
                    raise ValueError('Patch SHA-256 mismatch')
                git(source, 'apply', '--index', '--whitespace=nowarn', '-', data=patch)
                fields = git(source, 'diff', '--cached', '--name-status', '--no-renames',
                             '-z', BASE).decode().rstrip('\0').split('\0')
                if len(fields) < 2 or len(fields) % 2:
                    raise ValueError('Empty or malformed mutation')
                for mode, name in zip(fields[::2], fields[1::2], strict=True):
                    if mode != 'M' or not re.fullmatch(r'rtl/multi_egress/tm_[a-z0-9_]+\.sv', name):
                        raise ValueError('Patch modifies an unregistered production path')
                    changed.append(name)
            if git(source, 'diff', '--name-only') or git(source, 'ls-files', '--others', '--exclude-standard'):
                raise ValueError('Working inputs differ from the exact study index')
            tree = git(source, 'write-tree').decode().strip()
            if bool(changed) == (base_tree == tree):
                raise ValueError('Unexpected effective tree identity')
            registration = dict(
                baseline=BASE, baseline_tree=base_tree, population=POPULATION,
                effective_tree=tree, mutation_patch_sha256=row.get('sha256'),
                production={name: file_hash(source / name) for name in changed},
            )
            save(private / 'registration.json', registration)
            yield source, registration
        finally:
            git(root, 'worktree', 'remove', '--force', str(source))


def command(argv, directory, stem, timeout, cwd):
    from evidence import execute

    step = execute(argv, directory, stem, timeout, cwd=cwd)
    step['duration_seconds'] = (datetime.fromisoformat(step['end_utc']) -
                                datetime.fromisoformat(step['start_utc'])).total_seconds()
    step['output_sha256'] = {key: file_hash(step[key]) for key in ('stdout', 'stderr')}
    save(directory / (stem + '.json'), step)
    return step


def load_designer(source, block):
    location = source / 'dv/designer' / DESIGNER_RUNNERS[block]
    sys.path.insert(0, str(location.parent))
    spec = importlib.util.spec_from_file_location('frozen_designer_runner', location)
    runner = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(runner)
    # Designer entry points put their tooling directory first for their own imports.
    return runner


def selection(block, profile, side, boundary, directory):
    if side == 'designer':
        return list(designer_trials(block, boundary))
    if block == 'pools':
        return list(pool_trials())
    if block == 'queues':
        return list(queue_trials())
    if block == 'scheduler':
        from registry import read
        return list(scheduler_trials(read('multi-egress-scheduler/suites.json')['candidate']))
    import multi_egress_memory_tx as tx
    return list(tx_trials(tx, profile, boundary, directory))


def source_set(block):
    from registry import read, sources

    name = f'multi-egress-{block}-candidate'
    if block != 'pools':
        return sources(name)
    data = read('sources/' + name + '.json')
    return dict(sources=[*data['production_sources'], *data['verification_sources']],
                headers=[*data['production_headers'], *data['verification_headers']],
                include_dirs=data['include_dirs'])


def hierarchy(command_line, directory, timeout, cwd):
    import evidence

    args = [*command_line]
    args[1] = '--json-only'
    argv = args
    takes_value = {'--build-jobs', '--output-groups', '--output-split',
                   '--output-split-cfuncs', '-CFLAGS'}
    for option in takes_value:
        if option in argv:
            index = argv.index(option)
            del argv[index:index + 2]
    index = argv.index('--Mdir') + 1
    argv[index] = directory / 'hierarchy'
    step = command(argv, directory, 'elaborate', timeout, cwd)
    if step['result'] != 'PASS' or evidence.IGNORED.search(evidence.output(step)):
        return step, None
    top = argv[argv.index('--top-module') + 1]
    output_dir = argv[index]
    prefix = output_dir / ('V' + top)
    tree = json.loads(prefix.with_suffix('.tree.json').read_text())
    files = json.loads(prefix.with_suffix('.tree.meta.json').read_text())['files']
    modules = {item['addr']: item for item in tree['modulesp'] if item['type'] == 'MODULE'}
    pending = [item for item in modules.values() if item['origName'] == top]
    if len(pending) != 1:
        raise ValueError('Missing or ambiguous elaborated bench top')
    visited = set()
    binding = defaultdict(set)
    while pending:
        item = pending.pop()
        address = item['addr']
        if address in visited:
            continue
        visited.add(address)
        location = files[item['loc'].split(',', 1)[0]]['realpath']
        path = Path(location)
        if path.is_relative_to(cwd):
            binding[str(path.relative_to(cwd))].add(item['origName'])
        pending.extend(modules[node['modp']] for node in descendants(item)
                       if node.get('type') == 'CELL' and node.get('modp') in modules)
    save(directory / 'elaborated-modules.json', {key: sorted(value) for key, value in binding.items()})
    shutil.rmtree(output_dir)
    return step, binding


def descendants(value):
    todo = [value]
    while todo:
        item = todo.pop()
        if isinstance(item, dict):
            yield item
            todo.extend(field for field in item.values() if isinstance(field, (list, dict)))
        elif isinstance(item, list):
            todo.extend(item)


def observation_arguments(block, side, boundary, path, trial, directory):
    seed = trial.seed
    options = list(trial.switches)
    replay = directory / trial.replay if trial.replay else None
    if side == 'designer':
        if boundary == 'park-witness':
            return options, []
        options += [f'+seed={seed}']
        if block == 'pools':
            if replay:
                options += [f'+trace_in={replay / "edges.hex"}']
                return options, []
            artifact = path / 'edges.hex'
            return [*options, f'+trace_out={artifact}'], [artifact]
        stimulus = path / 'stimulus.hex'
        observed = path / 'observed.hex'
        if replay:
            if not (replay / 'stimulus.hex').is_file() or not (replay / 'observed.hex').is_file():
                raise ValueError('Missing sealed replay input')
            options += [f'+stimulus_in={replay / "stimulus.hex"}', f'+observed_in={replay / "observed.hex"}']
            return options, []
        return [*options, f'+stimulus_out={stimulus}', f'+observed_out={observed}'], [stimulus, observed]
    coverage = path / 'coverage.dat'
    options += [f'+verilator+coverage+file+{coverage}']
    if block == 'pools':
        options += [f'+FIXTURES={directory / "fixtures"}', f'+EVIDENCE_DIR={path}']
        if trial.name == 'seed-17-and-replay':
            trace_names = ('seed-17', 'replay-17')
        else:
            trace_names = (trial.name,)
        return options, [path / 'bins.txt', coverage, *(path / (name + '.edges') for name in trace_names)]
    trace = path / 'observed.hex'
    if block == 'queues':
        options += [f'+QUEUE_CAPTURE={trace}']
        if replay:
            options += [f'+QUEUE_REPLAY={replay / "observed.hex"}']
    elif block == 'scheduler':
        options += [f'+SCHED_CAPTURE={trace}']
        if replay:
            options += [f'+SCHED_REPLAY={replay / "observed.hex"}']
    else:
        if boundary == 'store':
            return options, [coverage]
        bins = path / 'bins.txt'
        commits = path / 'physical-commits.hex'
        options += [f'+TX_TRACE={trace}', f'+TX_BINS={bins}', f'+TX_COMMITS={commits}']
        if replay:
            options += [f'+TX_REPLAY={replay / "observed.hex"}']
        return options, [coverage, trace, bins]
    return options, [coverage, trace]


def retain_observations(directory):
    """Archive large observations after their registered replay consumers finish."""
    for path in sorted(directory.iterdir()):
        if path.suffix not in ('.hex', '.edges', '.dat', '.vcd') or path.stat().st_size < 65536:
            continue
        with path.open('rb') as raw, gzip.open(path.with_suffix(path.suffix + '.gz'), 'wb',
                                               compresslevel=1) as archived:
            shutil.copyfileobj(raw, archived)
        path.unlink()


def detector(line):
    pool = re.search(r'POOL_CHECK_FAILED\s+(\w+)\s+', line)
    if pool:
        return 'dv-scoreboard', pool[1]
    assertion = re.search(r'([^\s:]+\.svh?):(\d+)[^\n]*Assertion failed in ([^:\s]+)', line)
    if assertion:
        path, source_line, hierarchy = assertion.groups()
        filename = Path(path).name
        if filename == 'memory_tx_serializer.sv':
            if 'Serializer witness mismatch at beat ' in line:
                return 'dv-scoreboard', 'Serializer witness mismatch'
            if 'SERIALIZER_FEEDBACK at beat ' in line:
                return 'dv-scoreboard', 'SERIALIZER_FEEDBACK'
            if hierarchy.split('.')[-1] in {'edge_valid', 'edge_hold'}:
                return 'dv-assertion', hierarchy.split('.')[-1]
        if path.startswith('rtl/') or '/rtl/' in path or filename in POOL_ASSERTION_FILES | {'tm_queues.sv'}:
            label = re.search(r'\bPOOL_ASSERT ([a-zA-Z0-9_]+)', line)
            return 'embedded-rtl-assertion', label[1] if label else hierarchy.split('.')[-1]
        if filename in DESIGNER_ASSERTION_FILES:
            return 'designer-assertion', hierarchy.split('.')[-1]
        if path.endswith('memory_tx_bench.sv') and 'MEM-09:' in line:
            return 'dv-assertion', 'MEM-09'
        if (filename, source_line) in UNLABELED_DV_ASSERTIONS and "'assert' failed" in line:
            return 'dv-assertion', f'{filename}:{source_line}'
        if ('dv/' in path and re.search(r'(?:assertions|probe)\.svh?$', path)):
            return 'dv-assertion', hierarchy.split('.')[-1]
    fatal = re.search(r'UVM_(?:FATAL|ERROR)\s+(\S+\.svh?)\(\d+\)\s*@[^\n]*?\[([^\]]+)\]', line)
    if not fatal:
        fatal = re.search(r'(\S+\.svh?):\d+(?::\d+)?:\s*(?:Assertion failed in [^:]+:|%?Fatal:)\s+([A-Z][A-Z0-9_]+)', line)
    if not fatal:
        return None
    path, name = fatal.groups()
    if name == 'POOL_ASSERT' and Path(path).name in POOL_ASSERTION_FILES:
        label = re.search(r'\bPOOL_ASSERT ([a-zA-Z0-9_]+)', line)
        if label:
            return 'embedded-rtl-assertion', label[1]
    if name == 'RESET' and Path(path).name == 'tm_memory_tx_smoke_test.svh':
        return 'designer-scoreboard', name
    if name == 'POOL_SMOKE' and path.endswith('tm_pool_smoke_pkg.sv'):
        message = line.split('[POOL_SMOKE]', 1)[1].strip()
        if message.startswith('expected ') or message.startswith(('missing scenario', 'open replay')):
            return 'infrastructure', 'pool-internal-self-check'
        if message == 'drain_progress':
            return 'functional-watchdog', message
        if message in {'random_active_or_completion', 'edge_was_not_scored'}:
            return 'coverage' if message.startswith('random') else 'infrastructure', message
        return 'designer-scoreboard', message.split()[-1] if message else 'POOL_SMOKE'
    if name == 'QUEUE_DETECTOR':
        observed = re.search(r'\bobserved=([A-Z0-9_]+)', line)
        if not observed or observed[1] in INFRASTRUCTURE or observed[1] == 'SAMPLE':
            return 'infrastructure', observed[1] if observed else name
        return 'dv-scoreboard', observed[1]
    if name in COVERAGE or name.startswith(('COV_', 'COVERAGE_', 'NATIVE_TARGET')):
        return 'coverage', name
    if name in INFRASTRUCTURE or name.startswith(('QUEUE_CAPTURE', 'POOL_CONFIG', 'REPLAY_')):
        return 'infrastructure', name
    if name in WATCHDOG and any(p in path for p in ('test.svh', 'sequence.svh', 'bench.sv', 'queue_driver.svh')):
        return 'functional-watchdog', name
    if 'scoreboard.svh' in path or 'smoke_model.svh' in path:
        side = 'designer' if 'designer/' in path or '_smoke_' in path else 'dv'
        return side + '-scoreboard', name
    if 'queue_' in path and name.startswith('QUEUE_') and name not in COVERAGE:
        return 'dv-scoreboard', name
    if name == 'STORE_READ_DATA' and 'store_bench.sv' in path:
        return 'dv-scoreboard', name
    if name.startswith('STORE_') and 'store_bench.sv' in path:
        return 'infrastructure', name
    if name.startswith('PARK_WITNESS_') and 'park_witness.sv' in path:
        return 'designer-scoreboard', name
    return 'unattributed', name


def classify(log, step, marker, artifacts, side, workload):
    if step['result'] == 'TIMEOUT':
        return dict(status='TIMEOUT')
    for line in log.splitlines():
        hit = detector(line)
        if hit:
            kind, name = hit
            status = {'coverage': 'COVERAGE_ONLY', 'infrastructure': 'INVALID',
                      'unattributed': 'INVALID'}.get(kind, 'DETECTED')
            if kind == 'embedded-rtl-assertion':
                checked = 'CENSORED'
            else:
                checked = 'DETECTED' if kind == side + '-scoreboard' else 'UNKNOWN'
            edge = re.search(r'\b(?:edge|cycle)[= ](\d+)', line, re.I)
            record = dict(status=status, detector_source=kind, detector=name, edge=int(edge[1]) if edge else None,
                          checker=checked, observed_phase=workload if workload != 'combined' else 'unknown')
            if name in {'Serializer witness mismatch', 'SERIALIZER_FEEDBACK'}:
                record['detector_boundary'] = 'standalone serializer witness'
                beat = re.search(r'\bbeat (\d+)', line)
                if beat:
                    record['failing_beat'] = int(beat[1])
            return record
    if step['result'] != 'PASS' or re.search(r'UVM_(?:ERROR|FATAL)\s*(?:@|:.*[1-9])', log):
        return dict(status='INVALID')
    observed = re.compile(rf'^(?:{re.escape(marker)}(?: |$)|UVM_INFO .*?(?:\[{re.escape(marker)}\]|\] {re.escape(marker)}(?: |$)))')
    if sum(bool(observed.match(line)) for line in log.splitlines()) != 1:
        return dict(status='INVALID', reason='Completion record missing or ambiguous')
    if any(not file.is_file() or not file.stat().st_size for file in artifacts):
        return dict(status='INVALID', reason='Missing checked observation evidence')
    stats = defaultdict(int)
    for name, value in re.findall(r'\b(edges|activity|samples|read_checks|slot_edges|publications|bindings|frames)=(\d+)\b', log):
        stats[name] += int(value)
    return dict(status='PASS', checker='COMPLETED', checked_counts=dict(stats))


def simulation(row, registration, profile, latency, side, boundary, directory, installation, jobs):
    import evidence

    block = row['block']
    cwd = Path.cwd()
    uvm = installation / '.deps/src/uvm/src'
    trials = selection(block, profile, side, boundary, directory)
    if not trials or len({trial.name for trial in trials}) != len(trials):
        raise ValueError('Empty or duplicate workload selection')
    marker = (DESIGNER_MARKERS if side == 'designer' else DV_MARKERS)[block]
    if side == 'designer':
        top, flags, build_limit = designer_build(load_designer(cwd, block), PROFILES[profile],
                                                latency, boundary, jobs, uvm)
        wall_limit = 120
        if boundary == 'park-witness':
            marker = 'PARK_WITNESS_COMPLETE'
    else:
        top, flags = dv_build(block, source_set(block), profile, latency, boundary, jobs, uvm, directory)
        build_limit = 1200
        wall_limit = {'pools': 1200, 'queues': 120, 'scheduler': 600, 'memory-tx': 300}[block]
        if boundary == 'store':
            marker = 'MEMORY_TX_STORE_PASS'
    obj = directory / 'obj'
    argv = ['verilator', '--binary', *flags, '--top-module', top, '--Mdir', obj]
    elab, bound = hierarchy(argv, directory, wall_limit, cwd)
    records = []
    result = dict(id=row['id'], block=block, profile=profile, latency=latency,
                  environment=side, boundary=boundary, effective_tree=registration['effective_tree'],
                  executions=records, expected=[asdict(item) for item in trials],
                  elaboration_seconds=elab['duration_seconds'])
    if bound is None:
        return dict(result, status='INVALID', reason='Elaboration failed')
    expected = BASE_BINDINGS.get(boundary, BASE_BINDINGS.get(block))
    names = {name for group in bound.values() for name in group}
    if expected not in names:
        return dict(result, status='INVALID', reason='Expected RTL binding missing')
    changed = set(registration['production'])
    if changed and not changed <= set(bound):
        if not (changed & set(bound)):
            return dict(result, status='NOT_APPLICABLE', reason='Affected module outside elaborated boundary')
        return dict(result, status='INVALID', reason='Only part of the changed source is elaborated')
    built = command(argv, directory, 'compile', build_limit, cwd)
    result.update(build_seconds=built['duration_seconds'], build_evidence=built['output_sha256'])
    binary = obj / ('V' + top)
    try:
        if (built['result'] != 'PASS' or evidence.IGNORED.search(evidence.output(built)) or
                not binary.is_file() or not os.access(binary, os.X_OK)):
            return dict(result, status='INVALID', reason='No usable simulation executable')
        result['executable_sha256'] = file_hash(binary)
        if block == 'pools' and side == 'dv':
            sys.path.insert(0, str(cwd / 'dv/multi_egress_pools'))
            from replay_types import PROFILES as POOL_PROFILES
            from stimulus import generate_candidate
            generate_candidate(directory / 'fixtures', POOL_PROFILES[profile])
        categories = set()
        complete = {}
        replay_sources = {trial.replay for trial in trials if trial.replay is not None}
        for trial in trials:
            metadata = dict(name=trial.name, category=trial.category, seed=trial.seed)
            if trial.category in categories:
                records.append(dict(metadata, status='STOPPED_AFTER_DETECTION'))
                continue
            if trial.replay is not None and complete.get(trial.replay) != 'PASS':
                records.append(dict(metadata, status='NOT_RUN', reason='Replay prerequisite failed'))
                continue
            path = directory / trial.name
            path.mkdir()
            options, observations = observation_arguments(block, side, boundary, path, trial, directory)
            prefix = ['stdbuf', '-oL'] if block == 'pools' and side == 'dv' else []
            step = command([*prefix, binary, '+UVM_NO_RELNOTES', *options], path,
                           'simulate', wall_limit, path)
            record = classify(evidence.output(step), step, marker, observations, side, trial.category)
            records.append(dict(metadata, **record, duration_seconds=step['duration_seconds'],
                                evidence_sha256=step['output_sha256'],
                                observation_sha256={item.name: file_hash(item) for item in observations
                                                    if item.is_file()}))
            complete[trial.name] = record['status']
            if trial.name not in replay_sources:
                retain_observations(path)
            if row.get('patch') and record['status'] == 'DETECTED':
                categories.add(trial.category)
        for name in sorted(replay_sources):
            replay_path = directory / name
            if replay_path.is_dir():
                retain_observations(replay_path)
        statuses = {record['status'] for record in records}
        status = ('DETECTED' if 'DETECTED' in statuses else 'PASS' if statuses == {'PASS'}
                  else 'INCOMPLETE')
        return dict(result, status=status)
    finally:
        if obj.is_dir():
            shutil.rmtree(obj)


def worker(args):
    source = Path.cwd()
    sys.path.insert(0, str(source / 'tools'))
    assert source != HERE.parent.parent, 'Worker requires an isolated measurement tree'
    registration = json.loads((args.private / 'registration.json').read_text())
    args.output.mkdir()
    if args.formal:
        from proofs import measure
        return measure(args, registration)
    return simulation(args.row, registration, args.profile, args.latency, args.side,
                      args.boundary, args.output, args.installation, args.jobs)


def adopt_record(previous, result_path, row, profile, latency, side, boundary, formal,
                 effective_tree, run_id, accepted, retry_detectors=()):
    """Retain complete evidence for the same source tree and configuration."""
    if not previous.is_file():
        return None
    prior = json.loads(previous.read_text())
    expected = (row['id'], row['block'], profile, latency, side, boundary, formal)
    identity = ('id', 'block', 'profile', 'latency', 'environment', 'boundary', 'formal')
    if tuple(prior.get(field) for field in identity) != expected:
        return None
    executions = prior.get('executions', [])
    execution_states = {'PASS', 'DETECTED', 'STOPPED_AFTER_DETECTION'}
    if retry_detectors:
        if any(test['status'] == 'INVALID' and test.get('detector') in retry_detectors
               for test in executions):
            return None
        accepted = accepted | {'INCOMPLETE'}
        execution_states.update({'INVALID', 'TIMEOUT', 'COVERAGE_ONLY', 'NOT_RUN'})
    if prior.get('effective_tree') != effective_tree or prior['status'] not in accepted:
        return None
    if formal:
        execution_states.update({'NOT_APPLICABLE', 'INCONCLUSIVE', 'TIMEOUT'})
    if prior['status'] != 'NOT_APPLICABLE' and (
            not executions or any(test['status'] not in execution_states for test in executions)):
        return None
    prior['reused_evidence_run'] = run_id
    prior['reused_evidence_sha256'] = file_hash(previous)
    save(result_path, prior)
    return prior


def run_case(args, row, profile, latency, side, boundary, formal=None):
    identifier = '--'.join((row['id'], side, profile, str(latency or 0), boundary))
    if formal:
        identifier += '--' + formal
    private = args.output / 'private' / identifier
    private.mkdir(parents=True)
    result_path = args.output / 'opaque' / (identifier + '.json')
    if args.reuse_baseline:
        baseline_tree = git(args.root, 'rev-parse', BASE + '^{tree}').decode().strip()
        inherited = adopt_record(args.reuse_baseline / result_path.name, result_path, row, profile,
                                 latency, side, boundary, formal, baseline_tree, args.reuse_run, {'PASS'})
        if inherited:
            print(identifier, 'PASS', 'reused baseline', flush=True)
            return inherited
    try:
        with isolated(args.root, row, private) as (source, registration):
            reuse = args.reuse_pilot or args.reuse_simulation or args.reuse_formal
            if reuse:
                accepted = COMPLETE | {'INCONCLUSIVE', 'TIMEOUT'} if formal else COMPLETE
                inherited = adopt_record(reuse / result_path.name, result_path, row, profile,
                                         latency, side, boundary, formal, registration['effective_tree'],
                                         args.reuse_run, accepted, args.retry_detector)
                if inherited:
                    print(identifier, inherited['status'], 'reused measurement', flush=True)
                    return inherited
            payload = dict(row=row, private=str(private), profile=profile, latency=latency,
                           side=side, boundary=boundary, output=str(private / 'run'), jobs=args.jobs,
                           installation=str(args.installation), formal=formal)
            payload_path = private / 'request.json'
            save(payload_path, payload)
            with (private / 'worker.log').open('w') as journal:
                reply = subprocess.run([sys.executable, str(HERE / 'study.py'), 'worker', str(payload_path)],
                                       cwd=source, stdout=journal, stderr=subprocess.STDOUT, check=False)
            if reply.returncode or not (private / 'result.json').is_file():
                raise ValueError('Study worker failed; private worker log retained')
            result = json.loads((private / 'result.json').read_text())
            captures = source / '.build/runs/failures'
            if captures.is_dir():
                shutil.copytree(captures, private / 'failure-captures')

    except (OSError, ValueError, subprocess.SubprocessError, KeyError) as exc:
        (private / 'infrastructure.txt').write_text(repr(exc) + '\n')
        result = dict(id=row['id'], block=row['block'], profile=profile, latency=latency,
                      environment=side, boundary=boundary, status='INVALID', formal=formal)
    save(result_path, result)
    print(identifier, result['status'], flush=True)
    return result


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('action', choices=('plan', 'baseline', 'pilot', 'simulation', 'formal', 'worker'))
    p.add_argument('request', nargs='?', type=Path)
    p.add_argument('--root', type=Path, default=HERE.parent.parent)
    p.add_argument('--installation', type=Path)
    p.add_argument('--output', type=Path, default=Path('.build/blind-study'))
    p.add_argument('--jobs', type=int, choices=(1, 2, 3, 4), default=2)
    p.add_argument('--block', choices=BLOCKS)
    p.add_argument('--id')
    p.add_argument('--profile', choices=PROFILES)
    p.add_argument('--latency', type=int, choices=(1, 2))
    p.add_argument('--side', choices=('designer', 'dv'))
    p.add_argument('--boundary')
    p.add_argument('--shard', type=int)
    p.add_argument('--shards', type=int)
    p.add_argument('--gate', type=Path)
    p.add_argument('--reuse-baseline', type=Path)
    p.add_argument('--reuse-pilot', type=Path)
    p.add_argument('--reuse-simulation', type=Path)
    p.add_argument('--reuse-formal', type=Path)
    p.add_argument('--reuse-run', type=int)
    p.add_argument('--retry-detector', action='append', default=[])
    args = p.parse_args()
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    if args.action == 'worker':
        payload = json.loads(args.request.read_text())
        for key in ('private', 'output', 'installation'):
            payload[key] = Path(payload[key])
        save(payload['private'] / 'result.json', worker(argparse.Namespace(**payload)))
        return
    if not args.installation:
        args.installation = args.root
    args.installation = args.installation.resolve()
    args.output = args.output.resolve()
    population = projection(args.root)
    selected = pilot(population)
    if args.action == 'plan':
        save(args.output / 'population.json', population)
        save(args.output / 'pilot.json', selected)
        print('Projected', len(population), 'opaque records')
        return
    baseline = [dict(id='baseline-' + block, block=block, profiles=[0, 1], latencies=[1, 2])
                for block in BLOCKS]
    if args.action == 'baseline':
        rows = baseline
    else:
        from control import authorize
        rows = authorize(args, population, selected)
    env_file = args.installation / '.tools/environment.json'
    os.environ.update(json.loads(env_file.read_text()))
    if Path(os.environ['UVM_HOME']).resolve() != args.installation / '.deps/src/uvm':
        raise SystemExit('Prepared UVM source path differs from the installation root')
    stamp = args.installation / '.tools/setup.json'
    setup = json.loads(stamp.read_text())
    dependency_lock = json.loads(git(args.root, 'show', f'{BASE}:tools/dependencies.json'))
    package_lock = json.loads(git(args.root, 'show', f'{BASE}:tools/packages.lock.json'))
    if setup['sources'] != dependency_lock or setup['packages'] != package_lock['packages']:
        raise SystemExit('Installation stamp differs from the frozen locks')
    save(args.output / 'toolchain.json', {'setup_sha256': file_hash(stamp),
        'tools': {name: file_hash(shutil.which(name)) for name in (
            'verilator', 'verilator_bin', 'verilator_coverage', 'yosys', 'yosys-abc',
            'yosys-smtbmc', 'sby', 'bitwuzla', 'z3', os.environ.get('CXX', 'g++'))}})
    outputs = []
    reuse_options = {phase: getattr(args, 'reuse_' + phase) for phase in
                     ('baseline', 'pilot', 'simulation', 'formal')
                     if getattr(args, 'reuse_' + phase) is not None}
    if (reuse_options or args.reuse_run) and (set(reuse_options) != {args.action} or not args.reuse_run):
        p.error('Select the corresponding evidence directory and hosted run ID for reuse')
    if args.retry_detector and (args.action != 'simulation' or not args.reuse_simulation):
        p.error('Selective attribution correction requires prior simulation evidence')
    for row in rows:
        if args.block and row['block'] != args.block or args.id and row['id'] != args.id:
            continue
        if args.action in ('baseline', 'formal') and args.side in (None, 'dv'):
            from proofs import jobs_for
            for profile, latency, job in jobs_for(row):
                if args.profile and args.profile != profile or args.latency and args.latency != latency:
                    continue
                if not args.boundary or args.boundary == 'formal':
                    outputs.append(run_case(args, row, profile, latency, 'dv', 'formal', job))
        if args.action != 'formal':
            for profile, latency, side, boundary in variants(row):
                if (args.profile and args.profile != profile or args.latency and args.latency != latency or
                        args.side and args.side != side or args.boundary and args.boundary != boundary):
                    continue
                outputs.append(run_case(args, row, profile, latency, side, boundary))
    if not outputs:
        raise SystemExit('No executions selected')
    if args.action == 'baseline' and any(r['status'] != 'PASS' for r in outputs):
        raise SystemExit('Baseline did not pass every selected configuration')


if __name__ == '__main__':
    main()
