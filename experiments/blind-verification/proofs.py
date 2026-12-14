"""Registered independent proof routes and counterexample attribution."""

from argparse import Namespace
from datetime import datetime
import json
from pathlib import Path
import re

from suites import PROFILES

POOL_LEMMAS = ('selection', 'cell-bitmap', 'descriptor-bitmap', 'credit-deltas',
               'credit-conservation', 'reserved-credit', 'reset-and-lanes', 'caller-budget')
SCHED_FOCUSED = ('parked-bmc', 'bucket-prove', 'cover-park', 'cover-slots',
                 'legal-bmc-park', 'legal-bmc-slots')
SCHED_PARTITIONS = ('slot-prove', 'visit-prove', 'charge-prove', 'lane0-prove',
                    'lane1-prove', 'ownership-prove', 'integration-prove')


def jobs_for(row):
    block = row['block']
    for profile, number in PROFILES.items():
        if number not in row['profiles']:
            continue
        if block == 'memory-tx':
            for latency in row['latencies']:
                for name in tx_jobs(profile):
                    yield profile, latency, name
        elif block == 'pools':
            for mode in ('primary-prefix',) if profile == 'primary' else (*POOL_LEMMAS, 'cover', 'exhaustion'):
                yield profile, None, mode
        elif block == 'queues' and profile == 'small':
            for mode in ('invariant', 'cover', 'capacity-cover', 'bmc'):
                yield profile, None, mode
        elif block == 'scheduler':
            tasks = ('integration-prove',) if profile == 'primary' else (*SCHED_FOCUSED, *SCHED_PARTITIONS, 'cover')
            for mode in tasks:
                yield profile, None, mode


def tx_jobs(profile):
    yield 'bmc-composition-17-600'
    yield 'cover-overlap-96-900'
    yield 'cover-ownership-64-300'
    yield 'prove-ownership-4-180' if profile == 'small' else 'bmc-ownership-28-360'
    for partition in ('arbiter', 'slots', 'store', 'returns', 'reader', 'serializer',
                      'return_path', 'wiring', 'links'):
        proof = 'pdr' if partition in ('slots', 'return_path') else 'prove'
        depth = 12 if partition in ('wiring', 'links') else 48
        yield f'{proof}-{partition}-{depth}-600'
        if partition != 'wiring':
            yield f'cover-{partition}-48-300'


def measure(args, identity):
    from evidence import Run
    from registry import read, sources
    from study import BASE, git
    from multi_egress_pools import formal_campaign as pool
    from multi_egress_queues import CANDIDATE as queue_set, formal_campaign as queue
    from multi_egress_scheduler import FORMAL as sched_set, run_formal as scheduler

    block, job = args.row['block'], args.formal
    root = Path.cwd()
    limit = 480 if block in ('pools', 'queues') else 600
    if block == 'scheduler' and (job in SCHED_PARTITIONS or job == 'cover'):
        limit = 3600 if args.profile == 'small' else 600
    if block == 'memory-tx':
        route, partition, depth, wall = job.split('-')
        revision = memory_identity(root, identity)
        import multi_egress_memory_tx as tx

        tx.formal_campaign(Namespace(
            candidate_revision=revision, dv_revision=BASE, installation=args.installation,
            output=args.output, formal='prove-pdr' if route == 'pdr' else route,
            formal_store=False, formal_partition=None if partition == 'composition' else partition,
            formal_plant=None, formal_neighbor=False, formal_depth=int(depth), timeout=int(wall),
        ), args.profile, args.latency)
    else:
        if block == 'pools':
            from multi_egress_pools import CANDIDATE_SET, CANDIDATE_DV, FORMAL_DV, PRODUCTION, SOURCES
            source_paths = sorted(set([CANDIDATE_SET, *CANDIDATE_DV, *FORMAL_DV, *PRODUCTION, *SOURCES]))
        else:
            registry = sources(queue_set if block == 'queues' else sched_set)
            source_paths = [*registry['sources'], *registry['headers']]
            if block == 'queues':
                from multi_egress_queues import FORMAL_HARNESS
                source_paths.append(FORMAL_HARNESS)
        run = Run(args.output / 'proof', args.profile, source_paths)
        run.provenance.update(identity)
        options = Namespace(formal_mode=job, timeout=limit, formal_solver=None, candidate_revision=BASE)
        if block == 'pools':
            if identity['effective_tree'] != identity['baseline_tree']:
                options.candidate_revision = synthetic_commit(root, identity['effective_tree'], BASE)
            import sys
            sys.path.insert(0, str(root / 'dv/multi_egress_pools'))
            from replay_types import PROFILES as POOL_PROFILES
            options.depth = options.formal_caller = options.proof_engine = options.bmc_engine = None
            pool(run, options, POOL_PROFILES[args.profile])
            run.finish()
        elif block == 'queues':
            run.source_set = queue_set
            queue(run, options, sources(queue_set), source_paths)
        elif block == 'scheduler':
            scheduler(run, options, read('sources/' + sched_set + '.json'), sources(sched_set))
    results = [read_result(path, identity) for path in sorted(args.output.glob('*/*/manifest.json'))]
    if not results:
        return dict(id=args.row['id'], block=block, profile=args.profile, latency=args.latency,
                    environment='dv', boundary='formal', formal=job, status='INVALID', executions=[])
    statuses = {item['status'] for item in results}
    status = next((value for value in ('DETECTED', 'INVALID', 'TIMEOUT', 'INCONCLUSIVE')
                   if value in statuses), 'PASS' if 'PASS' in statuses else 'NOT_APPLICABLE')
    return dict(id=args.row['id'], block=block, profile=args.profile, latency=args.latency,
                environment='dv', boundary='formal', formal=job, status=status,
                effective_tree=identity['effective_tree'], executions=results)


def synthetic_commit(root, tree, *parents):
    from study import git

    keys = [key for parent in parents for key in ('-p', parent)]
    return git(root, '-c', 'user.name=Blind RTL Study', '-c',
               'user.email=blind-rtl-study@users.noreply.github.com',
               'commit-tree', tree, *keys, '-m', 'Disposable blind study source identity').decode().strip()


def memory_identity(root, identity):
    """Register the exact tree for the ordinary memory/TX two-parent verifier."""
    from study import BASE, git

    candidate = synthetic_commit(root, identity['effective_tree'], BASE)
    combined = synthetic_commit(root, identity['effective_tree'], BASE, candidate)
    git(root, 'reset', '--quiet', '--hard', combined)
    if git(root, 'rev-parse', 'HEAD^{tree}').decode().strip() != identity['effective_tree']:
        raise ValueError('Formal registration changed the executable tree')
    return candidate


def read_result(path, identity):
    from study import file_hash

    data = json.loads(path.read_text())
    parameters = data.get('parameters') or {}
    mode = data.get('mode', parameters.get('mode'))
    configuration = dict(mode=mode, depth=data.get('depth', parameters.get('depth')),
                         engine=data.get('engine', parameters.get('engine')))
    steps = data.get('steps', [])
    elapsed = sum((datetime.fromisoformat(s['end_utc']) - datetime.fromisoformat(s['start_utc'])).total_seconds()
                  for s in steps)
    result = dict(name=data['test'], **configuration, duration_seconds=elapsed,
                  evidence_sha256=file_hash(path))
    if not steps:
        return dict(result, status='INVALID')
    sby = steps[0]
    log = Path(sby['stdout']).read_text(errors='replace') + Path(sby['stderr']).read_text(errors='replace')
    work = path.parent / 'work'
    active = work / 'model/design.il'
    if active.is_file() and identity['production']:
        # Slang preserves active paths in design.il source attributes, before proof-cone optimization.
        indices = set(re.findall(r'(?m)^\s*attribute \\src "([^"\n]+)"', active.read_text(errors='replace')))
        if indices and not any(any(source in item or Path(source).name in item for item in indices)
                               for source in identity['production']):
            return dict(result, status='NOT_APPLICABLE')
    status = data['result']
    if status == 'PASS' and 'DONE (PASS' in log:
        model = work / 'model/design_prep.il'
        check = 'cover' if mode == 'cover' else 'assert'
        if not model.is_file() or not re.search(r'(?m)^\s*cell \$' + check + ' ',
                                                model.read_text(errors='replace')):
            return dict(result, status='INVALID', reason='Prepared model has no required property cells')
        return dict(result, status='PASS')
    if status == 'TIMEOUT':
        return dict(result, status='TIMEOUT')
    if status == 'INCONCLUSIVE' or (status == 'FAIL' and mode == 'cover'):
        return dict(result, status='INCONCLUSIVE')
    counterexample = work / 'engine_0/trace.vcd'
    property_hits = re.findall(r'Assert failed in [^:\n]+: ([^\n]+)', log)
    depths = re.findall(r'(?:failed assertion|at step|in step|counterexample.{0,20}frame)[^\n]*?(\d+)\s*(?=\n|$)',
                        log, re.I)
    if (status == 'FAIL' and mode != 'cover' and 'DONE (FAIL,' in log
            and sby['returncode'] == 2 and counterexample.is_file() and property_hits):
        return dict(result, status='DETECTED', detector_source='independent-formal-property',
                    detectors=sorted(set(property_hits)), counterexample_depth=int(depths[-1]) if depths else None,
                    counterexample_sha256=file_hash(counterexample))
    return dict(result, status='INVALID')
