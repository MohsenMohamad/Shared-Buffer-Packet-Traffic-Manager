"""Run independent ingress checks on an exact, isolated production composition."""

import argparse
from concurrent.futures import ThreadPoolExecutor
import gzip
import json
import os
from pathlib import Path
from random import Random
import re
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory
from uuid import uuid4

from evidence import Case, IGNORED, ROOT, Run, completed, output, sha
from hdl_dependencies import GitInputs, WorktreeInputs, hdl_dependencies
from ingress_native_coverage import read_database, review
from ingress_formal import FORMAL_MUTATIONS, PROPERTY_GROUP, run_formal
from ingress_functional_coverage import (COMPOSITION_DIRECTED_CASES, archived_observations, compare_checked_traces, finish_collection,
                                         functional_comparison)
from multi_egress_memory_tx import checked_toolchain

REGISTRY = 'verification/multi-egress-ingress/campaigns.json'
SOURCE_SET = 'verification/multi-egress-ingress/composed-sources.json'
MUTATIONS = 'verification/multi-egress-ingress/mutations.json'
TOP = 'ingress_candidate_top'
PROFILES = {'primary': 0, 'small': 1}
TARGETED_FAMILIES = ('ecn', 'dynamic', 'admission', 'prefix', 'primary_prefix', 'reset', 'overlap')
TARGETED_CASES = tuple(f'targeted_{family}_{category}' for family in TARGETED_FAMILIES
                       for category in ('directed', 'random'))
REJECTED_DRAIN_CASES = ('rejected_drain_neighbor', 'rejected_drain_overlap')
DIRECTED_CASES = ('length_sweep', 'abort_neighbor', 'abort_overlap', *REJECTED_DRAIN_CASES,
                  'status_metadata_reuse', 'older_write_younger_abort', 'older_write_younger_neighbor')
MUTATION_NEIGHBORS = ('mutation_idle_disabled', 'mutation_idle_run', 'mutation_reject_only', 'mutation_cursor_last',
                      'admission_rank_hole', 'admission_precedence', 'multicell_release',
                      'ecn_credit_overlap', 'ecn_credit_neighbor', 'shutdown_hold',
                      'alpha_rounding', 'alpha_rounding_neighbor', 'protected_minimum', 'protected_minimum_neighbor',
                      'disposition_reuse', 'disposition_reuse_neighbor', 'returned_credit_overlap', 'returned_credit_neighbor',
                      'capture_pressure', 'capture_pressure_neighbor')
NATIVE_CONFIGURATION = 'native_configuration'
NATIVE_CREDIT_PRESSURE = 'native_credit_pressure'
NATIVE_DIRECTED = 'native_directed_witnesses'
NATIVE_THRESHOLD = 'native_threshold_pressure'
NATIVE_STAGE_PRESSURE = 'native_stage_pressure'
NATIVE_RESERVED_BOUNDARY = 'native_reserved_boundary'
NATIVE_CONTROL_DIRECTIONS = 'native_control_directions'
CLOSURE_DIRECTED_CASES = ('status_depth_pressure', 'format_lifetime', 'status_full_pressure',
                         'reset_staging_reuse', 'disposition_order', 'admission_boundaries', 'staging_geometry')
RESET_PENDING_GRANT = 'reset_pending_grant'
STANDALONE_LIFETIME = 'standalone_lifetime'
ABORT_CELL_REUSE = 'abort_cell_reuse'
RESET_TRANSPORT_REUSE = 'reset_transport_reuse'
SHAPING_CASES = ('perf-queue-shape', 'perf-port-shape', 'perf-dual-shape')
SUPPLEMENTAL_PERFORMANCE = {
    'primary': ('perf-offset', 'perf-independent', 'perf-rotate', 'perf-stall',
                'perf-incast-short', 'perf-incast-long', *SHAPING_CASES, 'perf-held-final', 'perf-beat130'),
    'small': ('perf01-60', 'perf01-65', 'perf-small-max', 'perf01-mixed', 'perf-offset', 'perf-independent'),
}


def git(root, *args, env=None):
    return subprocess.check_output(['git', '-C', root, *args], text=True,
                                   timeout=120, env=env).strip()


def combined_tree(root, candidate, dv):
    merge = subprocess.run(
        ['git', '-C', ROOT, 'merge-tree', '--write-tree', '--name-only', '-z', candidate, dv],
        capture_output=True, text=True, timeout=120, check=False,
    )
    fields = merge.stdout.split('\0')
    tree = fields[0]
    if merge.returncode == 0:
        return tree, None
    conflict_paths = fields[1:fields.index('', 1)] if '' in fields[1:] else fields[1:]
    dv_metadata = {'docs/bugs.md', 'tests/toolchain/test_ci_policy.py'}
    if merge.returncode != 1 or not conflict_paths or not set(conflict_paths) <= dv_metadata:
        raise ValueError(f'Unresolved candidate merge: {conflict_paths or merge.stderr.strip()}')
    resolution = {}
    with TemporaryDirectory(dir=root.parent) as temporary:
        env = {**os.environ, 'GIT_INDEX_FILE': str(Path(temporary) / 'index')}
        git(ROOT, 'read-tree', tree, env=env)
        for path in conflict_paths:
            blob = git(ROOT, 'rev-parse', f'{dv}:{path}')
            git(ROOT, 'update-index', '--cacheinfo', f'100644,{blob},{path}', env=env)
            resolution[path] = {'source': dv, 'blob': blob}
        tree = git(ROOT, 'write-tree', env=env)
    return tree, resolution


def combined_checkout(root, candidate, registry):
    dv = git(ROOT, 'rev-parse', 'HEAD')
    base = registry['base_revision']
    if git(ROOT, 'status', '--porcelain') or git(ROOT, 'merge-base', dv, candidate) != base:
        raise ValueError('Use a clean DV checkout based on the registered main revision')
    if git(ROOT, 'diff', '--name-only', base, dv, '--', 'rtl', 'dv/designer'):
        raise ValueError('The DV revision edits production or designer sources')
    tree, resolution = combined_tree(root, candidate, dv)
    author, email = git(ROOT, 'show', '-s', '--format=%an%n%ae', dv).splitlines()
    merged = git(ROOT, '-c', f'user.name={author}', '-c', f'user.email={email}',
                 'commit-tree', tree, '-p', candidate, '-p', dv,
                 '-m', 'Combine production ingress and independent verification')
    git(ROOT, 'worktree', 'add', '--no-checkout', '--detach', str(root), merged)
    git(root, 'sparse-checkout', 'set', '--no-cone', '/*', '!/dv/designer/',
        '!/experiments/blind-verification/', '!/docs/results/multi-egress-ingress-candidate.md')
    git(root, 'checkout', '--detach', merged)
    return {'dv_revision': dv, 'production_revision': candidate, 'combined_revision': merged,
            'effective_tree': tree, 'merge_resolution': resolution, 'dirty': False}


def build(run, args, root, identity, uvm, profile, latency, boundary, plant=None, diagnostic=False):
    config = f'{boundary}-{profile}-l{latency}'
    suffix = '-mutant-replay-build' if diagnostic else '-mutant-build' if plant else '-build'
    case = Case(run, config + suffix)
    declaration = json.loads((root / SOURCE_SET).read_text())
    component = boundary in ('standalone', 'pools')
    ordered = declaration['sources']
    prefix = [source for source in ordered if source.startswith('rtl/')]
    dv_sources = [source for source in ordered if not source.startswith('rtl/')]
    if component:
        sources = [*prefix, *(declaration['pool'] if boundary == 'pools' else []),
                   *declaration['component'], *dv_sources[:-1],
                   *declaration['component_caller'], dv_sources[-1]]
    else:
        sources = [*prefix, *declaration['composed'], *declaration[boundary], *dv_sources]
    include_dirs = declaration['include_dirs']
    inputs = WorktreeInputs(root, GitInputs(root, identity['combined_revision']))
    dependencies = hdl_dependencies(
        inputs, sources, declaration['headers'], include_dirs,
        external={'uvm_macros.svh': str(uvm / 'uvm_macros.svh')}, uvm=uvm,
    )
    effective_sources = sources
    mutation = {}
    if plant:
        source = plant['path']
        if source not in sources or not (source.startswith('rtl/multi_egress/tm_ingress') or
                                         source in ('rtl/multi_egress/tm_resource_pools.sv',
                                                    'rtl/multi_egress/tm_descriptor_pool.sv',
                                                    'rtl/multi_egress/tm_packet_datapath.sv')):
            raise ValueError(f'Mutation source outside the registered ingress build: {source}')
        original = inputs.read(source).decode()
        changes = [plant, *plant.get('additional_edits', ())]
        anchors = [change['before'] for change in changes]
        if len(set(anchors)) != len(anchors) or any(original.count(anchor) != 1 for anchor in anchors):
            raise ValueError(f'Mutation anchor is absent, ambiguous or repeated: {source}')
        mutated = original
        for change in changes:
            mutated = mutated.replace(change['before'], change['after'], 1)
        edits = {source: mutated}
        if diagnostic:
            assertion = plant['diagnostic_assertion']
            path, anchor, label = (assertion[key] for key in ('path', 'before', 'name'))
            if path not in sources or not re.fullmatch(r'assert_[a-z_]+', label):
                raise ValueError('Invalid diagnostic assertion source or label')
            text = edits[path] if path in edits else inputs.read(path).decode()
            if text.count(anchor) != 1:
                raise ValueError(f'Diagnostic assertion anchor is absent or ambiguous: {path}')
            action = f'else $display("TM20_CENSORED_ASSERTION {label}");'
            replacement = action if anchor.startswith('else $fatal(') else anchor.removesuffix(';') + ' ' + action
            edits[path] = text.replace(anchor, replacement, 1)
        replacements = {}
        for path, text in edits.items():
            replacement = case.path / 'mutated-rtl' / Path(path).name
            replacement.parent.mkdir(exist_ok=True)
            replacement.write_text(text)
            replacements[path] = {'path': str(replacement), 'sha256': sha(replacement)}
        mutation = {**plant, 'diagnostic_replay': diagnostic, 'replacements': replacements}
        effective_sources = [replacements[name]['path'] if name in replacements else name for name in sources]
    executable = case.path / 'obj' / f'V{TOP}'
    flags = {'external-ram': ['-DTM20_EXTERNAL_RAM'], 'store': [],
             'standalone': ['-DTM20_COMPONENT'],
             'pools': ['-DTM20_COMPONENT', '-DTM20_REAL_POOLS']}[boundary]
    if args.native_coverage:
        coverage_config = case.path / 'ingress.vlt'
        excluded = [source for source in sources if not source.startswith(
            ('rtl/multi_egress/tm_ingress', 'rtl/multi_egress/tm_packet_datapath'))]
        coverage_config.write_text("`verilator_config\n" +
                                   ''.join(f'coverage_off -file "*{name}"\n' for name in [*excluded, str(uvm) + '/*']))
        flags.extend([str(coverage_config), '--coverage-line', '--coverage-branch', '--coverage-expr',
                      '--coverage-toggle', '--coverage-per-instance', '--coverage-max-width', '512'])
    step = case.execute([
        'verilator', '--binary', '--timing', '--assert', '--timescale', '1ns/1ps',
        '--top-module', TOP, '--Mdir', executable.parent, '-j', str(args.jobs),
        '-MAKEFLAGS', 'OPT_FAST=-O0', '-DUVM_NO_DPI', '-DTM_INGRESS_ASSERTIONS',
        '-DTM_POOL_ASSERTIONS', '-DTM_QUEUE_ASSERTIONS',
        f'-GPROFILE={PROFILES[profile]}', f'-GMEM_RD_LATENCY={latency or 1}', *flags,
        f'-I{uvm}', *(f'-I{directory}' for directory in include_dirs),
        str(uvm / 'uvm_pkg.sv'), *effective_sources,
    ], timeout=args.build_timeout, cwd=root, stem='compile')
    result, reason = step['result'], step['first_failure']
    if result == 'PASS' and IGNORED.search(output(step)):
        result, reason = 'UNSUPPORTED', 'Required SystemVerilog construct was ignored'
    if result == 'PASS' and not executable.is_file():
        result, reason = 'TOOL_ERROR', 'Missing executable'
    artifacts = {}
    binary = case.path / executable.name
    if result == 'PASS':
        executable.replace(binary)
        shutil.rmtree(executable.parent)
        artifacts = {'binary': str(binary), 'sha256': sha(binary)}
    case.finish(result, reason, source_order=[str(uvm / 'uvm_pkg.sv'), *effective_sources],
                mutation=mutation,
                source_dependencies=dependencies, artifacts=artifacts,
                parameters={'profile': profile, 'latency': latency, 'boundary': boundary})
    return binary if result == 'PASS' else None


def simulate(run, args, executable, name, workload, seed, edges, replay=None, retain_raw=False,
             mutation=None, clean=None, expect_mutation=True, censored_case=None):
    case = Case(run, name, seed=seed)
    samples = {'ingress': case.path / 'observations.hex'}
    command = [str(executable), f'+workload={workload}', f'+active_edges={edges}',
               f'+verilator+seed+{seed}', f"+record={samples['ingress']}"]
    if name.startswith(('store-', 'external-ram-')):
        samples['transport'] = case.path / 'transport.hex'
        command.append(f"+tx_record={samples['transport']}")
    if replay:
        command.append(f"+replay={replay['ingress']}")
        if 'transport' in replay:
            command.append(f"+tx_replay={replay['transport']}")
    if workload == 'perf-independent':
        lengths = case.path / 'ingress-lengths.txt'
        small = '-small-' in name
        choices = (60, 64, 65, 72, 129, 192 if small else 1536)
        with lengths.open('w') as stream:
            for p in range(2 if small else 4):
                generator = Random(104729 + p)
                stream.write(' '.join(str(generator.choice(choices)) for _ in range(edges // 8 + 1)) + '\n')
        command.append(f'+perf_lengths={lengths}')
    if mutation and expect_mutation:
        command.extend([f"+mutation_detector={mutation['detector']}", f"+mutation_edge={mutation['edge']}",
                        f"+mutation_clean={clean['ingress']}"])
    if censored_case:
        command.append(f"+mutation_censored_trace={censored_case.data['artifacts']['ingress_trace']}")
    coverage = case.path / 'production-functional.txt'
    if not mutation and not replay:
        command.append(f'+functional_record={coverage}')
    native = case.path / 'native.dat'
    if args.native_coverage:
        command.append(f'+verilator+coverage+file+{native}')
    step = case.execute(command, timeout=args.timeout, cwd=case.path, stem='simulation')
    marker = 'TM20_MUTATION_DETECTED' if mutation and expect_mutation else 'TM20_PRODUCTION_PASS'
    result, reason = completed(step, marker)
    if result == 'PASS' and censored_case:
        label = mutation['diagnostic_assertion']['name']
        if f'TM20_CENSORED_ASSERTION {label}' not in output(step):
            result, reason = 'FAIL', 'The replay did not activate the logged assertion'
    detector = None
    if result != 'PASS' and result != 'TIMEOUT':
        transcript = output(step)
        designer = re.search(r'Assertion failed in [^\n]*\.(assert_[a-zA-Z0-9_]+):', transcript)
        independent = re.search(r'UVM_FATAL[^\n]*?\[([A-Z][A-Z0-9_]+)\]', transcript)
        if designer:
            detector = designer[1]
            result = 'FAIL'
            reason = (f'Independent result censored by embedded assertion {detector}' if mutation else
                      f'Embedded RTL assertion {detector} terminated first')
        elif independent:
            detector = independent[1]
        else:
            observed = re.search(
                r'%(?:Error|Fatal): [^\n]*Assertion failed[^\n]*:[ \t]*([A-Z][A-Z_0-9]+) edge=',
                transcript,
            )
            if observed:
                detector = observed[1]
                result, reason = 'FAIL', f'Independent physical observer {detector} terminated first'
    if result == 'PASS' and any(not path.is_file() or path.stat().st_size == 0 for path in samples.values()):
        result, reason = 'FAIL', 'Missing sampled observations'
    if result == 'PASS' and not (mutation or replay) and (not coverage.is_file() or not coverage.stat().st_size):
        result, reason = 'FAIL', 'No successful production functional observations'
    if result == 'PASS' and args.native_coverage and (not native.is_file() or not native.stat().st_size):
        result, reason = 'TOOL_ERROR', 'Missing native coverage database'
    artifacts = {}
    for key, path in samples.items():
        if not path.is_file():
            continue
        artifact = path
        if result == 'PASS':
            artifact = path.with_suffix('.hex.gz')
            with path.open('rb') as source, gzip.open(artifact, 'wb', compresslevel=3) as target:
                shutil.copyfileobj(source, target)
            if not retain_raw:
                path.unlink()
        artifacts[f'{key}_trace'] = str(artifact)
    if result == 'PASS' and coverage.is_file():
        artifacts['functional_observations'] = str(coverage)
    if result == 'PASS' and args.native_coverage and not replay:
        artifacts['native_coverage'] = str(native)
    if censored_case:
        artifacts['censored_replay'] = str(censored_case.path / 'manifest.json')
    case.finish(result, reason, parameters={'workload': workload, 'seed': seed, 'active_edges': edges},
                artifacts=artifacts, mutation=mutation, first_detector=detector)
    return samples if result == 'PASS' and retain_raw else None


def closure_workloads(profile):
    yield from (*CLOSURE_DIRECTED_CASES, 'format_reset', 'format_turnover')
    if profile == 'primary':
        yield 'status_double_completion'
    yield from COMPOSITION_DIRECTED_CASES


def cases(args, registry, boundary, profile):
    long_run = registry['long_contention']
    if args.workload == NATIVE_CONTROL_DIRECTIONS:
        yield 'native_status_lanes', 17, 1, False
        if profile == 'primary':
            yield 'native_minimum_levels', 17, 1, False
        return
    if args.workload == NATIVE_DIRECTED:
        for workload in closure_workloads(profile):
            yield workload, 17, 1, False
        return
    if args.workload in ('qualification_witnesses', 'composition_witnesses'):
        witnesses = CLOSURE_DIRECTED_CASES if args.workload == 'qualification_witnesses' else COMPOSITION_DIRECTED_CASES
        for workload in witnesses:
            yield workload, 17, 1, False
        return
    if args.workload == STANDALONE_LIFETIME:
        for workload in (RESET_PENDING_GRANT, 'disposition_order'):
            yield workload, 17, 1, False
        return
    if args.supplemental_performance:
        workloads = SHAPING_CASES if getattr(args, 'shaping_only', False) else SUPPLEMENTAL_PERFORMANCE[profile]
        for workload in workloads:
            yield workload, 17, registry['perf01']['end_edge_exclusive'], False
        return
    if args.performance:
        for lengths in registry['perf01']['lengths']:
            name = str(lengths[0]) if len(lengths) == 1 else 'mixed'
            yield f'perf01-{name}', 17, registry['perf01']['end_edge_exclusive'], False
        return
    if args.workload == 'rejected_drain_pair':
        for workload in REJECTED_DRAIN_CASES:
            yield workload, 17, 1, False
        return
    if args.workload in (*DIRECTED_CASES, *MUTATION_NEIGHBORS, *CLOSURE_DIRECTED_CASES,
                         *COMPOSITION_DIRECTED_CASES, 'format_reset', 'format_turnover', 'status_double_completion',
                         ABORT_CELL_REUSE, RESET_TRANSPORT_REUSE, RESET_PENDING_GRANT,
                         NATIVE_CONFIGURATION, NATIVE_CREDIT_PRESSURE,
                         NATIVE_THRESHOLD, NATIVE_STAGE_PRESSURE, NATIVE_RESERVED_BOUNDARY):
        yield args.workload, 17, 1, False
        return
    if args.workload in TARGETED_CASES:
        seed = args.seed or 17
        yield args.workload, seed, 1, seed == 17 and args.workload.endswith('_random')
        return
    if args.directed:
        for workload in (*DIRECTED_CASES, *(name for name in TARGETED_CASES if name.endswith('_directed'))):
            if profile == 'primary' or 'primary_prefix' not in workload:
                yield workload, 17, 1, False
        return
    if args.smoke:
        yield 'abort_neighbor', 17, 1, False
        yield 'mixed', 17, 256, False
        return
    if args.seed == long_run['seed']:
        yield 'contention', long_run['seed'], long_run['run_edges'], False
        return
    for workload in ([args.workload] if args.workload else registry['workloads']):
        for seed in ([args.seed] if args.seed else registry['seeds']):
            yield workload, seed, registry['run_edges'], seed == registry['cold_replay_seed']
    if not args.workload and not args.seed:
        for workload in (*DIRECTED_CASES, *TARGETED_CASES):
            if profile == 'small' and 'primary_prefix' in workload:
                continue
            randomized = workload.endswith('_random')
            yield workload, 17, 1, randomized
            if randomized:
                yield workload, 53, 1, False
        yield 'closure_hazards', 17, registry['run_edges'], True
    if not args.workload and not args.seed and boundary in long_run['boundaries']:
        yield 'contention', long_run['seed'], long_run['run_edges'], False
        if args.native_coverage:
            yield NATIVE_CONFIGURATION, 17, 1, False
    if getattr(args, 'closure_directed', False) and not args.workload and not args.seed:
        for workload in closure_workloads(profile):
            yield workload, 17, 1, False
        yield RESET_PENDING_GRANT, 17, 1, False
        if boundary != 'standalone':
            yield ABORT_CELL_REUSE, 17, 1, False
        if boundary in long_run['boundaries']:
            yield RESET_TRANSPORT_REUSE, 17, 1, False
        if args.native_coverage:
            yield NATIVE_CREDIT_PRESSURE, 17, 1, False
            yield NATIVE_STAGE_PRESSURE, 17, 1, False
            yield 'native_status_lanes', 17, 1, False
            if profile == 'primary':
                yield NATIVE_THRESHOLD, 17, 1, False
                yield 'native_minimum_levels', 17, 1, False
            else:
                yield NATIVE_RESERVED_BOUNDARY, 17, 1, False


def simulation_partitions(workloads, registry):
    """Keep every cold replay in its baseline's deterministic partition."""
    partitions = {'first': [], 'second': []}
    first_seeds = set(registry['seeds'][::2])
    for index, case in enumerate(workloads):
        workload, seed, _, _ = case
        if workload in registry['workloads']:
            first = seed in first_seeds or seed == registry['long_contention']['seed']
        else:
            first = index % 2 == 0
        partitions['first' if first else 'second'].append(case)
    return partitions


def simulate_pair(run, args, executable, config, workload, seed, edges, cold):
    name = f'{config}-{workload}-{seed}'
    baseline = simulate(run, args, executable, name, workload, seed, edges, retain_raw=cold)
    if cold and baseline:
        simulate(run, args, executable, name + '-replay', workload, seed, edges, replay=baseline)
        for trace in baseline.values():
            trace.unlink()
    elif cold:
        Case(run, name + '-replay', seed=seed).finish('NOT_RUN', 'Baseline did not pass')


def mutation_trial(run, args, root, identity, uvm, plant):
    boundary, profile, latency = 'store', 'small', 1
    clean = build(run, args, root, identity, uvm, profile, latency, boundary)
    if not clean:
        Case(run, args.mutation).finish('NOT_RUN', 'Clean candidate did not build')
        return
    control = simulate(run, args, clean, 'store-mutation-control', plant['workload'], 17, 1, retain_raw=True)
    if not control:
        Case(run, args.mutation).finish('NOT_RUN', 'Clean activating case did not pass')
        return
    mutant = build(run, args, root, identity, uvm, profile, latency, boundary, plant=plant)
    if mutant:
        simulate(run, args, mutant, f'store-mutation-{args.mutation}', plant['workload'], 17, 1,
                 mutation=plant, clean=control)
        first_attempt = run.cases[-1]
        assertion = plant.get('diagnostic_assertion')
        if (assertion and first_attempt.data.get('first_detector') == assertion['name'] and
                first_attempt.data['artifacts'].get('ingress_trace')):
            diagnostic = build(run, args, root, identity, uvm, profile, latency, boundary, plant, diagnostic=True)
            if diagnostic:
                simulate(run, args, diagnostic, f'store-mutation-{args.mutation}-diagnostic', plant['workload'], 17, 1,
                         mutation=plant, clean=control, censored_case=first_attempt)
                if run.cases[-1].data['result'] == 'PASS':
                    run.cases.remove(first_attempt)
        simulate(run, args, mutant, f'store-mutation-{args.mutation}-neighbor', plant['neighbor'], 17, 1,
                 mutation=plant, expect_mutation=False)
    else:
        Case(run, args.mutation).finish('NOT_RUN', 'Disposable candidate did not build')
    for trace in control.values():
        trace.unlink()


def native_review(run, name, profile, latency, boundary, expected_baselines):
    case = Case(run, name + '-native-review')
    records = [record for record in run.cases if record.data['test'].startswith(name + '-') and
               record.data.get('result') == 'PASS' and 'native_coverage' in record.data['artifacts']]
    if ({record.data['test'] for record in records} != set(expected_baselines) or
            len(records) != len(expected_baselines) or not records):
        case.finish('NOT_RUN', 'Incomplete or duplicate registered native observations')
        return
    databases = [Path(record.data['artifacts']['native_coverage']).resolve() for record in records]
    if any(database != (record.path / 'native.dat').resolve() or not database.is_file()
           for record, database in zip(records, databases, strict=True)):
        case.finish('NOT_RUN', 'A registered native database is absent or comes from another case')
        return
    population = None
    hits = set()
    for database in databases:
        points = read_database(database)
        if not points or (population is not None and points.keys() != population):
            case.finish('TOOL_ERROR', 'Registered native observations have inconsistent point populations')
            return
        if population is None:
            population = set(points)
        hits.update(key for key, count in points.items() if count)
    combined = case.path / 'combined.dat'
    point_report = case.path / 'points.json'
    step = case.execute(['verilator_coverage', '--write', combined, *databases], stem='aggregate')
    if step['result'] != 'PASS':
        case.finish(step['result'], step['first_failure'])
        return
    merged = read_database(combined)
    if merged.keys() != population or {key for key, count in merged.items() if count} != hits:
        case.finish('TOOL_ERROR', 'Native aggregation changed the point population or the union of hits')
        return
    open_points = review(combined, point_report, {'profile': profile, 'latency': latency, 'boundary': boundary,
                                                 'production_revision': run.provenance['production_revision']})
    case.finish('FAIL' if open_points else 'PASS',
                f'{open_points} unexplained production points' if open_points else None,
                input_cases=sorted(expected_baselines), point_population=len(population),
                artifacts={'point_report': str(point_report), 'merged_coverage': str(combined)})


def main(argv=None):
    registry = json.loads((ROOT / REGISTRY).read_text())
    long_run = registry['long_contention']
    mutations = json.loads((ROOT / MUTATIONS).read_text())
    formal_mutations = json.loads((ROOT / FORMAL_MUTATIONS).read_text())
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--candidate-revision', required=True)
    parser.add_argument('--installation', type=lambda value: Path(value).resolve(), default=ROOT)
    parser.add_argument('--jobs', type=int, choices=range(1, 9), default=2)
    parser.add_argument('--profile', choices=PROFILES)
    parser.add_argument('--latency', type=int, choices=(1, 2))
    parser.add_argument('--boundary', choices=registry['boundaries'])
    parser.add_argument('--workload', choices=[*registry['workloads'], *DIRECTED_CASES, *MUTATION_NEIGHBORS,
                                               *CLOSURE_DIRECTED_CASES,
                                               *TARGETED_CASES, *COMPOSITION_DIRECTED_CASES, NATIVE_CONFIGURATION,
                                               NATIVE_CREDIT_PRESSURE, NATIVE_DIRECTED, NATIVE_THRESHOLD,
                                               NATIVE_STAGE_PRESSURE, NATIVE_RESERVED_BOUNDARY, NATIVE_CONTROL_DIRECTIONS,
                                               'qualification_witnesses', 'composition_witnesses', 'format_reset',
                                               'format_turnover', 'status_double_completion', ABORT_CELL_REUSE,
                                               RESET_TRANSPORT_REUSE, RESET_PENDING_GRANT, STANDALONE_LIFETIME,
                                               'closure_hazards', 'rejected_drain_pair'])
    parser.add_argument('--seed', type=int, choices=[*registry['seeds'], long_run['seed']])
    parser.add_argument('--smoke', action='store_true')
    parser.add_argument('--performance', action='store_true')
    parser.add_argument('--supplemental-performance', action='store_true')
    parser.add_argument('--shaping-only', action='store_true')
    parser.add_argument('--directed', action='store_true')
    parser.add_argument('--native-coverage', action='store_true')
    parser.add_argument('--functional-comparison', action='store_true')
    parser.add_argument('--functional-collection', action='store_true',
                        help='Execute one full simulation shard and report coverage closure separately')
    parser.add_argument('--simulation-part', choices=('first', 'second'))
    parser.add_argument('--functional-archive', type=lambda value: Path(value).resolve())
    parser.add_argument('--archive-dv')
    parser.add_argument('--archive-run')
    parser.add_argument('--archive-whole', action='store_true',
                        help='Review a prior unpartitioned simulation artifact')
    parser.add_argument('--archive-extension', nargs=3, metavar=('DIRECTORY', 'DV_REVISION', 'RUN_ID'),
                        help='Add the registered checked directed witnesses from a second archive')
    parser.add_argument('--archive-composition', nargs=3, metavar=('DIRECTORY', 'DV_REVISION', 'RUN_ID'),
                        help='Add the checked physical composition witnesses from a third archive')
    parser.add_argument('--archive-format-reset', nargs=3, metavar=('DIRECTORY', 'DV_REVISION', 'RUN_ID'),
                        help='Add the checked reset during malformed-frame drain observations')
    parser.add_argument('--archive-format-turnover', nargs=3, metavar=('DIRECTORY', 'DV_REVISION', 'RUN_ID'),
                        help='Add the checked abort drain and staged-prefix turnover observations')
    parser.add_argument('--archive-status-double', nargs=3, metavar=('DIRECTORY', 'DV_REVISION', 'RUN_ID'),
                        help='Add the checked primary full-ring double completion')
    parser.add_argument('--closure-directed', action='store_true',
                        help='Include the targeted production coverage witnesses in the checked campaign')
    parser.add_argument('--require-archive-coverage', action='store_true',
                        help='Require same-revision partition evidence and a passing SV comparison')
    parser.add_argument('--mutation', choices=mutations)
    parser.add_argument('--formal', choices=('bmc', 'prove', 'cover'))
    parser.add_argument('--formal-mutation', choices=formal_mutations)
    parser.add_argument('--formal-depth', type=int, default=32)
    parser.add_argument('--property-group', choices=PROPERTY_GROUP, default='cleanup')
    parser.add_argument('--output', type=lambda value: Path(value).resolve(), default=ROOT / '.build/runs')
    parser.add_argument('--build-timeout', type=int, default=1800)
    parser.add_argument('--timeout', type=int, default=1200)
    args = parser.parse_args(argv)
    if args.candidate_revision != registry['production_revision']:
        print('NOT_RUN: candidate revision does not match the pinned production commit')
        return 64
    if args.workload == NATIVE_CONFIGURATION and (args.boundary not in long_run['boundaries'] or args.seed):
        parser.error('The native configuration sweep uses a composed boundary and the registered seed')
    if (args.workload in (NATIVE_CREDIT_PRESSURE, NATIVE_DIRECTED, NATIVE_THRESHOLD,
                          NATIVE_STAGE_PRESSURE, NATIVE_RESERVED_BOUNDARY, NATIVE_CONTROL_DIRECTIONS)
            and (args.boundary != 'store' or args.seed)):
        parser.error('Native witnesses use the storage boundary and the registered seed')
    if args.workload == NATIVE_THRESHOLD and args.profile != 'primary':
        parser.error('The native threshold pressure witness requires the primary profile')
    if args.workload == NATIVE_RESERVED_BOUNDARY and args.profile != 'small':
        parser.error('The native eight-credit witness requires the small profile')
    if args.latency is not None and args.boundary in ('standalone', 'pools'):
        parser.error('The component boundary has no read latency')
    if args.workload == 'status_double_completion' and args.profile != 'primary':
        parser.error('The full-ring double-completion witness requires the primary profile')
    if args.workload == ABORT_CELL_REUSE and args.boundary not in ('pools', *long_run['boundaries']):
        parser.error('Abort cell reuse requires a real cell pool')
    if args.workload == RESET_TRANSPORT_REUSE and args.boundary not in long_run['boundaries']:
        parser.error('Transport reset reuse requires the composed production datapath')
    if args.workload == STANDALONE_LIFETIME and (args.boundary != 'standalone' or args.seed):
        parser.error('Standalone lifetime witnesses use the standalone boundary and the registered seed')
    partial = (args.functional_collection, args.simulation_part, args.functional_archive)
    extra_archives = []
    if any(partial) and (sum(bool(value) for value in partial) != 1 or not args.profile or not args.boundary or
            (args.boundary in long_run['boundaries'] and args.latency is None) or
            any((args.performance, args.supplemental_performance, args.native_coverage, args.functional_comparison,
                 args.formal, args.formal_mutation, args.mutation, args.smoke, args.directed, args.workload, args.seed))):
        parser.error('Functional collection requires one complete simulation configuration')
    if args.functional_archive:
        if not (re.fullmatch(r'[0-9a-f]{40}', args.archive_dv or '') and
                re.fullmatch(r'[1-9][0-9]*', args.archive_run or '')):
            parser.error('Archived observations require the immutable DV revision and source run ID')
        if args.require_archive_coverage and args.archive_whole:
            parser.error('Required coverage must use both registered partitions')
        if args.archive_composition and not args.archive_extension:
            parser.error('Composition evidence requires the directed archive')
        if args.archive_composition and args.boundary in ('standalone', 'pools') and not args.archive_format_turnover:
            parser.error('Component composition evidence requires the preceding framing archives')
        if args.archive_format_reset and (not args.archive_extension or
                (args.boundary in ('external-ram', 'store') and not args.archive_composition)):
            parser.error('Framing reset evidence requires the registered preceding archives')
        if args.archive_format_turnover and not args.archive_format_reset:
            parser.error('Framing turnover evidence requires the framing reset archive')
        if args.archive_status_double and (args.profile != 'primary' or not args.archive_format_turnover
                                           or not args.archive_composition):
            parser.error('Primary double-completion evidence requires the preceding framing and composition archives')
        used_archives = {args.archive_run}
        used_directories = {args.functional_archive}
        for prefix, archive, workloads in (('extension', args.archive_extension, CLOSURE_DIRECTED_CASES),
                                           ('composition', args.archive_composition, COMPOSITION_DIRECTED_CASES),
                                           ('format_reset', args.archive_format_reset, ('format_reset',)),
                                           ('turnover', args.archive_format_turnover, ('format_turnover',)),
                                           ('status_double', args.archive_status_double, ('status_double_completion',))):
            if not archive:
                continue
            directory, extension_dv, extension_run = archive
            directory = Path(directory).resolve()
            if (not args.archive_whole or args.closure_directed or not re.fullmatch(r'[0-9a-f]{40}', extension_dv)
                    or not re.fullmatch(r'[1-9][0-9]*', extension_run) or extension_run in used_archives
                    or directory in used_directories):
                parser.error('Directed extensions require a distinct archive and a complete historical baseline')
            used_archives.add(extension_run)
            used_directories.add(directory)
            extra_archives.append((prefix, directory, extension_dv, extension_run,
                                   [(workload, 17, 1, False) for workload in workloads]))
    elif any((args.archive_dv, args.archive_run, args.archive_whole, args.require_archive_coverage,
              args.archive_extension, args.archive_composition, args.archive_format_reset, args.archive_format_turnover,
              args.archive_status_double)):
        parser.error('Archive provenance is only valid when reviewing archived observations')
    if args.seed == long_run['seed'] and (args.workload != 'contention' or
            (args.boundary is not None and args.boundary not in long_run['boundaries'])):
        parser.error('The long seed selects contention at a composed boundary')
    if (args.latency is not None and args.boundary is None and
            not (args.formal or args.performance or args.supplemental_performance)):
        parser.error('Select a storage-connected boundary to constrain latency')
    if args.mutation and any((args.boundary, args.profile, args.latency, args.formal,
                              args.workload, args.seed, args.performance, args.supplemental_performance, args.native_coverage,
                              args.functional_comparison,
                              args.smoke, args.directed)):
        parser.error('The registered mutations use their pinned small/L=1 storage controls')
    if args.formal_mutation and (args.formal != 'bmc' or
            args.property_group != formal_mutations[args.formal_mutation]['group']):
        parser.error('Select the registered bounded property group for the formal mutation')
    if args.formal:
        if args.property_group == 'drain-witness' and args.formal == 'prove':
            parser.error('The fixed drain trace is a bounded witness, not an unbounded proof')
        if args.property_group == 'tx-configured-witness' and args.formal != 'cover':
            parser.error('The configured TX witness uses a separate cover-only environment')
        if (args.property_group in ('early-cell-turnover-witness', 'reset-read-recovery-witness') and
                args.formal != 'cover'):
            parser.error('The resource lifetime witness is cover-only')
        if (args.property_group in ('small-final-stage-service', 'small-status-owner-roles',
                                    'small-status-younger-bound', 'small-status-capacity-bound',
                                    'small-integer-free-credit') and
                args.profile != 'small'):
            parser.error('Select the small profile for this property group')
        if any((args.boundary, args.workload, args.seed, args.performance, args.supplemental_performance, args.native_coverage,
                              args.functional_comparison,
                args.smoke, args.directed)) or args.formal_depth < 1:
            parser.error('Formal uses a distinct production composition and a positive bound')
    if args.shaping_only and (not args.supplemental_performance or args.profile != 'primary'):
        parser.error('The focused shaping workload requires primary supplemental performance')
    if args.supplemental_performance:
        if args.performance or args.smoke or args.directed or args.workload or args.seed or args.mutation:
            parser.error('Supplemental performance has its own workloads and seed')
        if args.boundary not in (None, 'store'):
            parser.error('Supplemental performance uses the matching production storage')
        args.boundary = 'store'
    if args.performance:
        if args.boundary not in (None, 'store') or args.profile not in (None, 'primary'):
            parser.error('PERF-01 requires the primary profile with actual storage')
        if args.smoke or args.directed or args.workload or args.seed:
            parser.error('PERF-01 has its own registered workload and seed')
        args.boundary = 'store'
        args.profile = 'primary'
    if (args.smoke or args.directed) and (args.workload or args.seed or (args.smoke and args.directed)):
        parser.error('Select one registered smoke, directed, or individual case')
    if ((args.workload in (*DIRECTED_CASES, *MUTATION_NEIGHBORS, *CLOSURE_DIRECTED_CASES,
                          *COMPOSITION_DIRECTED_CASES, 'rejected_drain_pair', 'composition_witnesses', 'format_reset',
                          'format_turnover', 'status_double_completion', ABORT_CELL_REUSE, RESET_TRANSPORT_REUSE,
                          RESET_PENDING_GRANT) or
         (args.workload and args.workload.endswith('_directed'))) and args.seed):
        parser.error('Directed witnesses use seed 17')

    if args.workload and 'primary_prefix' in args.workload:
        if args.profile not in (None, 'primary'):
            parser.error('Expanded prefix witnesses require primary')
        args.profile = 'primary'

    run = Run(args.output / f'tm20-{uuid4().hex[:12]}', source_paths=[
        REGISTRY, SOURCE_SET, MUTATIONS, FORMAL_MUTATIONS, 'tools/multi_egress_ingress.py', 'tools/dependencies.json',
        'tools/packages.lock.json', 'dv/multi_egress_ingress', 'dv/ingress_preparation',
        'tools/ingress_formal.py', 'tools/ingress_functional_coverage.py', 'tools/ingress_native_coverage.py',
        'formal/multi_egress_ingress',
    ])
    run.scope = 'Independent production ingress composition at the pinned RTL revision'
    comparison = None
    if any(partial):
        name = f'{args.boundary}-{args.profile}-l{args.latency or 0}'
        workloads = list(cases(args, registry, args.boundary, args.profile))
        partitions = simulation_partitions(workloads, registry)
        if args.simulation_part:
            workloads = partitions[args.simulation_part]
        baselines = [f'{name}-{workload}-{seed}' for workload, seed, _, _ in workloads]
        expected_cases = {'candidate-identity', f'{name}-build', *baselines,
                          *(f'{case}-replay' for case, (_, _, _, cold) in zip(baselines, workloads) if cold)}
        if args.functional_collection:
            expected_cases.update((f'{name}-functional-build', f'{name}-functional-comparison'))
        elif args.functional_archive:
            expected_cases = {'candidate-identity', 'archived-observations', f'{name}-functional-build',
                              f'{name}-functional-comparison'}
        expected_inputs = len(baselines) + sum(len(rows) for *_, rows in extra_archives)
    root = run.path / 'sources'
    binding = Case(run, 'candidate-identity')
    try:
        identity = combined_checkout(root, args.candidate_revision, registry)
        uvm = checked_toolchain(args.installation)
        compiler = subprocess.check_output(['verilator', '--version'], text=True, timeout=30).strip()
        setup = args.installation / '.tools/setup.json'
        run.versions['verilator'] = compiler
        run.provenance.update(identity, installation_stamp_sha256=sha(setup),
                              uvm_source_digests=json.loads(setup.read_text())['uvm_digests'])
        binding.finish('PASS', **identity)
        if args.formal:
            profiles = {args.profile: PROFILES[args.profile]} if args.profile else PROFILES
            run_formal(run, args, root, identity, SOURCE_SET, profiles,
                       [args.latency] if args.latency else [1, 2])
        if args.mutation:
            mutation_trial(run, args, root, identity, uvm, mutations[args.mutation])
        random_workloads = [*registry['workloads'], 'closure_hazards',
                            *(case for case in TARGETED_CASES if case.endswith('_random'))]
        if args.functional_archive:
            source = Case(run, 'archived-observations')
            if args.require_archive_coverage and args.archive_dv != identity['dv_revision']:
                raise ValueError('Required coverage must use observations from this DV revision')
            tree, _ = combined_tree(root, args.candidate_revision, args.archive_dv)
            traces, archived_tree = archived_observations(
                args.functional_archive, root, name, args.archive_dv, args.candidate_revision,
                {'whole': workloads} if args.archive_whole else partitions, random_workloads,
            )
            if tree != archived_tree:
                raise ValueError('Archived effective tree does not match the recorded DV and RTL revisions')
            extension = {}
            for prefix, directory, extension_dv, extension_run, extension_cases in extra_archives:
                extension_tree, _ = combined_tree(root, args.candidate_revision, extension_dv)
                extra_traces, observed_tree = archived_observations(
                    directory, root, name, extension_dv, args.candidate_revision,
                    {prefix: extension_cases}, set(),
                )
                if extension_tree != observed_tree:
                    raise ValueError('Directed extension tree does not match the recorded DV and RTL revisions')
                if {Path(row['observations']).parent.name for row in traces} & {
                        Path(row['observations']).parent.name for row in extra_traces}:
                    raise ValueError('Baseline and directed extension contain duplicate production cases')
                traces.extend(extra_traces)
                extension.update({f'{prefix}_dv_revision': extension_dv, f'{prefix}_effective_tree': extension_tree,
                                  f'{prefix}_run': extension_run, f'{prefix}_input_count': len(extra_traces)})
            source.finish('PASS', observation_dv_revision=args.archive_dv, observation_effective_tree=archived_tree,
                          observation_run=args.archive_run, input_count=len(traces), **extension)
            comparison = compare_checked_traces(run, args, root, name, PROFILES[args.profile], traces)
        boundaries = registry['boundaries'] if args.seed != long_run['seed'] else long_run['boundaries']
        for boundary in (() if args.formal or args.mutation or args.functional_archive else
                         ([args.boundary] if args.boundary else boundaries)):
            for profile in ([args.profile] if args.profile else PROFILES):
                for latency in ([args.latency] if args.latency else registry['boundaries'][boundary]):
                    executable = build(run, args, root, identity, uvm, profile, latency, boundary)
                    if executable:
                        name = f'{boundary}-{profile}-l{latency}'
                        selected_cases = workloads if args.simulation_part else list(cases(args, registry, boundary, profile))
                        with ThreadPoolExecutor(max_workers=args.jobs) as workers:
                            tasks = [workers.submit(simulate_pair, run, args, executable, name, *case)
                                     for case in selected_cases]
                            for task in tasks:
                                task.result()
                        if args.native_coverage or args.functional_collection or args.functional_comparison:
                            baseline_cases = [f'{name}-{workload}-{seed}' for workload, seed, _, _ in selected_cases]
                            required_cases = set(baseline_cases)
                            required_cases.update(f'{case}-replay' for case, (_, _, _, replay) in
                                                  zip(baseline_cases, selected_cases, strict=True) if replay)
                            recorded = [case.data['test'] for case in run.cases
                                        if case.data['test'].startswith(f'{name}-') and case.data['test'] != f'{name}-build']
                            if set(recorded) != required_cases or len(recorded) != len(required_cases):
                                Case(run, name + '-simulation-validation').finish(
                                    'NOT_RUN', 'Incomplete or duplicate registered simulation cases')
                        if args.native_coverage:
                            native_review(run, name, profile, latency, boundary, baseline_cases)
                        if args.functional_comparison or args.functional_collection:
                            comparison = functional_comparison(run, args, root, name, PROFILES[profile], random_workloads)
    except (OSError, ValueError, KeyError, subprocess.SubprocessError) as error:
        failure = binding if 'result' not in binding.data else Case(run, 'execution')
        failure.finish('TOOL_ERROR', str(error))
    finally:
        if root.is_dir():
            git(ROOT, 'worktree', 'remove', str(root))
    if args.functional_collection or args.functional_archive:
        return finish_collection(run, expected_cases, comparison, expected_inputs, args.require_archive_coverage)
    if args.simulation_part and (not workloads or {case.data['test'] for case in run.cases} != expected_cases
                                or len(run.cases) != len(expected_cases)):
        Case(run, 'partition-validation').finish('NOT_RUN', 'Incomplete registered simulation partition')
    return run.finish()


if __name__ == '__main__':
    sys.exit(main())
