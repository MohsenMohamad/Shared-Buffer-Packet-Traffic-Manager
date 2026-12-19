"""Run independent ingress checks on an exact, isolated production composition."""

import argparse
from concurrent.futures import ThreadPoolExecutor
import gzip
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
from uuid import uuid4

from evidence import Case, ROOT, Run, completed, output, sha
from hdl_dependencies import GitInputs, WorktreeInputs, hdl_dependencies
from multi_egress_memory_tx import checked_toolchain

REGISTRY = 'verification/multi-egress-ingress/campaigns.json'
SOURCE_SET = 'verification/multi-egress-ingress/composed-sources.json'
TOP = 'ingress_candidate_top'
PROFILES = {'primary': 0, 'small': 1}


def git(root, *args):
    return subprocess.check_output(['git', '-C', root, *args], text=True, timeout=120).strip()


def combined_checkout(root, candidate, registry):
    dv = git(ROOT, 'rev-parse', 'HEAD')
    base = registry['base_revision']
    if git(ROOT, 'status', '--porcelain') or git(ROOT, 'merge-base', dv, candidate) != base:
        raise ValueError('Use a clean DV checkout based on the registered main revision')
    if git(ROOT, 'diff', '--name-only', base, dv, '--', 'rtl', 'dv/designer'):
        raise ValueError('The DV revision edits production or designer sources')
    tree = git(ROOT, 'merge-tree', '--write-tree', candidate, dv)
    merged = git(ROOT, 'commit-tree', tree, '-p', candidate, '-p', dv,
                 '-m', 'Combine production ingress and independent verification')
    git(ROOT, 'worktree', 'add', '--no-checkout', '--detach', str(root), merged)
    git(root, 'sparse-checkout', 'set', '--no-cone', '/*', '!/dv/designer/',
        '!/experiments/blind-verification/', '!/docs/results/multi-egress-ingress-candidate.md')
    git(root, 'checkout', '--detach', merged)
    return {'dv_revision': dv, 'production_revision': candidate, 'combined_revision': merged,
            'effective_tree': tree, 'merge_resolution': None, 'dirty': False}


def build(run, args, root, identity, uvm, profile, latency, boundary):
    config = f'{boundary}-{profile}-l{latency}'
    case = Case(run, config + '-build')
    declaration = json.loads((root / SOURCE_SET).read_text())
    sources = [*declaration['sources'], *declaration[boundary]]
    include_dirs = declaration['include_dirs']
    inputs = WorktreeInputs(root, GitInputs(root, identity['combined_revision']))
    dependencies = hdl_dependencies(
        inputs, sources, declaration['headers'], include_dirs,
        external={'uvm_macros.svh': str(uvm / 'uvm_macros.svh')}, uvm=uvm,
    )
    executable = case.path / 'obj' / f'V{TOP}'
    flags = ['-DTM20_EXTERNAL_RAM'] if boundary == 'external-ram' else []
    step = case.execute([
        'verilator', '--binary', '--timing', '--assert', '--timescale', '1ns/1ps',
        '--top-module', TOP, '--Mdir', executable.parent, '-j', str(args.jobs),
        '-MAKEFLAGS', 'OPT_FAST=-O0', '-DUVM_NO_DPI', '-DTM_INGRESS_ASSERTIONS',
        '-DTM_POOL_ASSERTIONS', '-DTM_QUEUE_ASSERTIONS',
        f'-GPROFILE={PROFILES[profile]}', f'-GMEM_RD_LATENCY={latency}', *flags,
        f'-I{uvm}', *(f'-I{directory}' for directory in include_dirs),
        str(uvm / 'uvm_pkg.sv'), *sources,
    ], timeout=args.build_timeout, cwd=root, stem='compile')
    result = step['result'] if executable.is_file() or step['result'] != 'PASS' else 'TOOL_ERROR'
    case.finish(result, step['first_failure'] or ('Missing executable' if result != 'PASS' else None),
                source_order=sources, source_dependencies=dependencies,
                parameters={'profile': profile, 'latency': latency, 'boundary': boundary})
    return executable if result == 'PASS' else None


def simulate(run, args, executable, name, workload, seed, edges, replay=None):
    case = Case(run, name, seed=seed)
    samples = case.path / 'observations.hex'
    command = [str(executable), f'+workload={workload}', f'+active_edges={edges}',
               f'+verilator+seed+{seed}', f'+record={samples}']
    if replay:
        command.append(f'+replay={replay}')
    step = case.execute(command, timeout=args.timeout, cwd=case.path, stem='simulation')
    result, reason = completed(step, 'TM20_PRODUCTION_PASS')
    if result == 'PASS' and (not samples.is_file() or samples.stat().st_size == 0):
        result, reason = 'FAIL', 'Missing sampled observations'
    case.finish(result, reason, parameters={'workload': workload, 'seed': seed, 'active_edges': edges},
                artifacts={'observation_trace': str(samples)})
    return samples if result == 'PASS' else None


def cases(args, registry, boundary):
    if args.workload == 'length_sweep':
        yield 'length_sweep', 17, 1, False
        return
    if args.smoke:
        yield 'mixed', 17, 256, False
        return
    for workload in ([args.workload] if args.workload else registry['workloads']):
        for seed in ([args.seed] if args.seed else registry['seeds']):
            yield workload, seed, registry['run_edges'], seed == registry['cold_replay_seed']
    if not args.workload and not args.seed and boundary in registry['long_contention']['boundaries']:
        long_run = registry['long_contention']
        yield 'contention', long_run['seed'], long_run['run_edges'], False


def simulate_pair(run, args, executable, config, workload, seed, edges, cold):
    name = f'{config}-{workload}-{seed}'
    baseline = simulate(run, args, executable, name, workload, seed, edges)
    if cold:
        if baseline:
            replay = simulate(run, args, executable, name + '-replay', workload, seed, edges, baseline)
            if replay:
                replay.unlink()
        else:
            Case(run, name + '-replay', seed=seed).finish('NOT_RUN', 'Baseline did not pass')
    if baseline:
        archive = baseline.with_suffix('.hex.gz')
        with baseline.open('rb') as source, gzip.open(archive, 'wb', compresslevel=3) as target:
            shutil.copyfileobj(source, target)
        baseline.unlink()


def main(argv=None):
    registry = json.loads((ROOT / REGISTRY).read_text())
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--candidate-revision', required=True)
    parser.add_argument('--installation', type=lambda value: Path(value).resolve(), default=ROOT)
    parser.add_argument('--jobs', type=int, choices=range(1, 9), default=2)
    parser.add_argument('--profile', choices=PROFILES)
    parser.add_argument('--latency', type=int, choices=(1, 2))
    parser.add_argument('--boundary', choices=registry['boundaries'])
    parser.add_argument('--workload', choices=[*registry['workloads'], 'length_sweep'])
    parser.add_argument('--seed', type=int, choices=registry['seeds'])
    parser.add_argument('--smoke', action='store_true')
    parser.add_argument('--output', type=lambda value: Path(value).resolve(), default=ROOT / '.build/runs')
    parser.add_argument('--build-timeout', type=int, default=1800)
    parser.add_argument('--timeout', type=int, default=1200)
    args = parser.parse_args(argv)
    if args.candidate_revision != registry['production_revision']:
        print('NOT_RUN: candidate revision does not match the pinned production commit')
        return 64
    if args.boundary in ('standalone', 'pools'):
        print(f'NOT_RUN: missing independent {args.boundary} production adapter')
        return 64
    if args.smoke and (args.workload or args.seed):
        parser.error('Smoke has a registered workload and seed')
    if args.workload == 'length_sweep' and args.seed:
        parser.error('The directed sweep uses seed 17')

    run = Run(args.output / f'tm20-{uuid4().hex[:12]}', source_paths=[
        REGISTRY, SOURCE_SET, 'tools/multi_egress_ingress.py', 'tools/dependencies.json',
        'tools/packages.lock.json', 'dv/multi_egress_ingress', 'dv/ingress_preparation',
    ])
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
        for boundary in ([args.boundary] if args.boundary else ('external-ram', 'store')):
            for profile in ([args.profile] if args.profile else PROFILES):
                for latency in ([args.latency] if args.latency else registry['boundaries'][boundary]):
                    executable = build(run, args, root, identity, uvm, profile, latency, boundary)
                    if executable:
                        name = f'{boundary}-{profile}-l{latency}'
                        with ThreadPoolExecutor(max_workers=args.jobs) as workers:
                            tasks = [workers.submit(simulate_pair, run, args, executable, name, *case)
                                     for case in cases(args, registry, boundary)]
                            for task in tasks:
                                task.result()
    except (OSError, ValueError, KeyError, subprocess.SubprocessError) as error:
        failure = binding if 'result' not in binding.data else Case(run, 'execution')
        failure.finish('TOOL_ERROR', str(error))
    finally:
        if root.is_dir():
            git(ROOT, 'worktree', 'remove', str(root))
    return run.finish()


if __name__ == '__main__':
    sys.exit(main())
