"""Legal workload selection and build commands for the pinned benches."""

from dataclasses import dataclass
from pathlib import Path
import random

PROFILES = {'primary': 0, 'small': 1}
SEEDS = (17, 31, 53)
BLOCKS = ('pools', 'queues', 'scheduler', 'memory-tx')
BOUNDARIES = {
    'pools': (('designer', 'component'), ('dv', 'component')),
    'queues': (('designer', 'component'), ('dv', 'component')),
    'scheduler': (('designer', 'real-queue'), ('designer', 'park-witness'),
                  ('dv', 'modeled-queue'), ('dv', 'real-queue')),
    'memory-tx': (('designer', 'A'), ('designer', 'B'), ('dv', 'A'),
                  ('dv', 'B'), ('dv', 'C'), ('dv', 'store')),
}
DESIGNER_RUNNERS = dict(zip(BLOCKS, (
    'multi_egress_pools.py', 'multi_egress_queues.py', 'multi_egress_scheduler.py', 'memory_tx_smoke.py'
), strict=True))
DESIGNER_MARKERS = dict(zip(BLOCKS, (
    'POOL_UVM_COMPLETE', 'QUEUE_UVM_COMPLETE', 'SCHEDULER_UVM_COMPLETE', 'MEMORY_TX_SMOKE_COMPLETE'
), strict=True))
DV_MARKERS = dict(zip(BLOCKS, (
    'POOL_CANDIDATE_PASS', 'QUEUE_PRODUCTION_PASS', 'SCHEDULER_PRODUCTION_PASS',
    'MEMORY_TX_SCENARIO_PASS'
), strict=True))


@dataclass(frozen=True)
class Trial:
    name: str
    category: str
    seed: int | None = None
    switches: tuple = ()
    replay: str | None = None


def designer_trials(block, boundary):
    if boundary == 'park-witness':
        yield Trial('park-wrap', 'directed')
        yield Trial('park-closed-neighbor', 'directed', switches=('+neighbor',))
        return
    if block == 'pools':
        for name in ('descriptor', 'cell', 'peak', 'abort', 'identity', 'reset', 'producer'):
            yield Trial(name, 'directed', 17, (f'+case={name}',))
        for seed in SEEDS:
            yield Trial(f'random-{seed}', 'random', seed, ('+case=random',))
        yield Trial('random-17-replay', 'random', 17, ('+case=random',), 'random-17')
        return
    if block != 'memory-tx':
        yield Trial('directed', 'directed', 17, ('+directed_only',))
    neighbors = {
        'queues': (),
        'scheduler': ('empty_beat', 'early_final', 'busy_disable'),
        'memory-tx': ('ram_collision', 'bad_append'),
    }
    for probe in neighbors[block]:
        yield Trial(f'legal-{probe}', 'directed', 17, (f'+neighbor={probe}',))
    for seed in SEEDS:
        yield Trial(f'seed-{seed}', 'combined', seed)
    yield Trial('seed-17-replay', 'combined', 17, replay='seed-17')


def pool_trials():
    for name in ('sparse-grants', 'cell-next-edge', 'descriptor-empty-return',
                 'descriptor-one-prefix', 'descriptor-two-prefix', 'cell-exchange',
                 'cell-exhaustion', 'return-lanes', 'full-grant-same-q',
                 'full-grant-different-q', 'abort-accounting', 'final-cleanup',
                 'active-reset', 'identity-and-drain', 'crosses'):
        yield Trial(name, 'directed', switches=(f'+POOL_CASE={name}',))
    yield Trial('seed-17-and-replay', 'random', 17, ('+POOL_SEED=17', '+POOL_REPLAY'))
    for seed in (31, 53, 67, 89, 113, 149, 197):
        yield Trial(f'seed-{seed}', 'random', seed, (f'+POOL_SEED={seed}',))


def queue_trials():
    yield Trial('directed', 'directed', switches=('+UVM_TESTNAME=blind_queue_legal_test',))
    yield Trial('tx-slot-legal', 'directed', switches=('+QUEUE_DIRECTED', '+QUEUE_TX_SLOT'))
    for seed in SEEDS:
        yield Trial(f'seed-{seed}', 'random', seed, (f'+QUEUE_SEED={seed}',))
    yield Trial('seed-17-replay', 'random', 17, ('+QUEUE_SEED=17',), 'seed-17')


def scheduler_trials(registry):
    for name, switches in (
        ('parked-cursor', ('+SCHED_PARKED_CURSOR',)),
        ('parked-cursor-neighbor', ('+SCHED_PARKED_CURSOR', '+SCHED_PARKED_CURSOR_NEIGHBOR')),
        ('directed', ('+SCHED_DIRECTED',)),
        ('adapter-legal', ('+SCHED_ADAPTER_WITNESS',)),
        ('stress', ('+SCHED_STRESS',)),
        ('full-queue-depths', ('+SCHED_STRESS', '+SCHED_DEPTH_SWEEP')),
        ('numeric-endpoints', ('+SCHED_STRESS', '+SCHED_NUMERIC_SWEEP')),
    ):
        yield Trial(name, 'directed', switches=switches)
    for seed in registry['seeds']:
        yield Trial(f'seed-{seed}', 'random', seed, (f'+SCHED_SEED={seed}',))
    plan = registry['replay']
    seed = plan['seed']
    for repeat in range(1, plan['repeats'] + 1):
        yield Trial(f'seed-{seed}-replay-{repeat}', 'random', seed,
                    (f'+SCHED_SEED={seed}',), f'seed-{seed}')


def tx_trial(name, seed, workload='', switches=(), replay=None, category='random'):
    flags = (f'+verilator+seed+{seed}', f'+TX_SEED={seed}') if seed else ()
    if workload:
        flags += (f'+UVM_TESTNAME=memory_tx_{workload}_test',)
    return Trial(name, category, seed, (*flags, *switches), replay)


def tx_trials(registry, profile, stage, path):
    if stage == 'store':
        yield Trial('store-pin-walk', 'directed')
        return
    if stage == 'C':
        for seed in SEEDS:
            options = ('+TX_NATIVE_TARGETS',) if seed == 17 else ()
            yield tx_trial(f'pooled-{seed}', seed, switches=options, category='combined')
        for witness in ('range', 'ordering', 'reset-successor'):
            yield tx_trial(f'pooled-native-{witness}', 17,
                           switches=(f'+TX_NATIVE_CLOSURE={witness}',), category='directed')
        return
    yield tx_trial('directed-legal', 0, switches=(
        '+TX_LEGAL_DIRECTED', '+TX_NATIVE_TARGETS', '+TX_NATIVE_CLOSURE'), category='directed')
    yield tx_trial('length-sweep', 0, switches=('+TX_LENGTH_SWEEP',), category='directed')
    if stage == 'B':
        yield tx_trial('composed-stress', 401, 'mixed', ('+TX_COMPOSED_STRESS',))
        if profile == 'primary':
            prefix = path / 'service-lengths'
            for ingress in range(4):
                rng = random.Random(104729 + ingress)
                lengths = (60, 64, 65, 72, 129, 1536)
                prefix.with_name(f'{prefix.name}-{ingress}.txt').write_text(
                    ''.join(f'{rng.choice(lengths)}\n' for _ in range(2048 + 9216 + 1)))
            for mode in ('60', '65', '1536', 'mix', 'independent', 'balanced'):
                yield tx_trial(f'service-{mode}', 17, 'mixed',
                               (f'+TX_SERVICE={mode}', f'+TX_SERVICE_LENGTHS={prefix}'),
                               category='stress')
    for workload in registry.WORKLOADS:
        for seed in registry.CANDIDATE_SEEDS:
            yield tx_trial(f'{workload}-{seed}', seed, workload)
        switches = ('+TX_WRITE_NEIGHBOR',) if workload == 'mixed' else ()
        yield tx_trial(f'{workload}-17-replay', 17, workload, switches, f'{workload}-17')


def simulation_flags(jobs, uvm):
    return [
        '--timing', '--assert', '--timescale', '1ns/1ps', '+define+UVM_NO_DPI',
        '--build-jobs', str(jobs), '--output-groups', '4', '--output-split', '20000',
        '--output-split-cfuncs', '500', '-CFLAGS', '-O0', '+incdir+' + str(uvm),
    ]


def designer_build(frozen, profile, latency, boundary, jobs, uvm):
    block = next(block for block, path in DESIGNER_RUNNERS.items() if path == Path(frozen.__file__).name)
    if boundary == 'park-witness':
        return 'tm_scheduler_park_witness', [
            '--timing', '--trace-vcd', '--trace-depth', '2', '--assert', '--timescale', '1ns/1ps',
            '-DTM_QUEUE_ASSERTIONS', '-DTM_SCHEDULER_PARK_ASSERTIONS',
            f'-DTM_SCHEDULER_SMOKE_PROFILE={profile}', '-I' + frozen.INCLUDE,
            '--build-jobs', str(jobs), *frozen.RTL, 'dv/designer/tm_scheduler_smoke_types.sv',
            'dv/designer/tm_scheduler_park_witness.sv', 'dv/designer/tm_drr_assertions.sv',
        ], 300
    flags = {
        'pools': ['--coverage-user', '-DTM_POOL_ASSERTIONS', f'-DTM_POOL_SMOKE_PROFILE={profile}'],
        'queues': ['-DTM_QUEUE_ASSERTIONS', f'-DTM_QUEUE_SMOKE_PROFILE={profile}'],
        'scheduler': ['-DTM_QUEUE_ASSERTIONS', f'-DTM_SCHEDULER_SMOKE_PROFILE={profile}'],
        'memory-tx': [f'-DTM_SMOKE_PROFILE={profile}', f'-DTM_SMOKE_LATENCY={latency}',
                      *(['-DTM_SMOKE_STANDALONE'] if boundary == 'A' else [])],
    }[block]
    assertions = getattr(frozen, 'ASSERTIONS', [])
    if isinstance(assertions, str):
        assertions = [assertions]
    return getattr(frozen, 'SMOKE_TOP', frozen.TOP), [
        *simulation_flags(jobs, uvm), *flags, '-I' + frozen.INCLUDE, '-Idv/designer',
        str(uvm / 'uvm_pkg.sv'), *frozen.RTL, *assertions,
        *(frozen.SOURCES if block == 'memory-tx' else frozen.BENCH),
    ], 900


def dv_build(block, registered, profile, latency, stage, jobs, uvm, directory):
    pid = PROFILES[profile]
    include = ['+incdir+' + path for path in registered['include_dirs']]
    rtl = registered['sources']
    if block == 'memory-tx':
        from memory_tx_native import tx_rtl

        config = directory / 'production-code.vlt'
        excluded = [path for path in rtl if path.startswith('rtl/') and not tx_rtl(path)]
        if stage != 'store':
            excluded.append(f'{uvm}/*')
        config.write_text('`verilator_config\n' +
                          ''.join(f'coverage_off -file "*{path}"\n' for path in excluded))
        coverage = [config, '--coverage-line', '--coverage-branch', '--coverage-expr',
                    '--coverage-toggle', '--coverage-max-width', '512']
        if stage == 'store':
            names = ('tm_multi_fixed', 'tm_payload_flat', 'tm_payload_banked',
                     'tm_payload_store', 'memory_tx_store_bench')
            return names[-1], [
                '--timing', '--assert', *coverage, '--timescale', '1ns/1ps',
                '--build-jobs', str(jobs), *include,
                *(p for p in rtl if Path(p).stem in names), f'-GPROFILE={pid}',
                f'-GMEM_RD_LATENCY={latency}',
            ]
        return 'memory_tx_bench', [
            *simulation_flags(jobs, uvm), *coverage, '--coverage-user',
            '--replication-limit', '65536', *include, str(uvm / 'uvm_pkg.sv'), *rtl,
            f'-GPROFILE={pid}', f'-GLATENCY={latency}',
            '+define+MEMORY_TX_PRODUCTION', f'-GSTAGE={"ABC".index(stage) + 1}',
        ]
    top, flags = {
        'pools': ('multi_egress_pool_candidate', [
            '--coverage-user', '--coverage-line', '+define+POOL_CANDIDATE',
            f'+define+POOL_PORTS={2 if pid else 4}']),
        'queues': ('blind_queue_bench', [
            '--coverage', '+define+QUEUE_PRODUCTION', '+define+QUEUE_COMPACT_PREPARATION',
            *(['+define+QUEUE_SMALL'] if pid else [])]),
        'scheduler': ('scheduler_bench', [
            '--coverage', '+define+SCHEDULER_PRODUCTION',
            *(['+define+SCHEDULER_SMALL'] if pid else []),
            *(['+define+SCHEDULER_MODELED_QUEUE'] if stage == 'modeled-queue' else [])]),
    }[block]
    wrapper = [Path(__file__).with_name('queue_legal.sv')] if block == 'queues' else []
    return top, [*simulation_flags(jobs, uvm), *flags, *include, str(uvm / 'uvm_pkg.sv'),
                 *rtl, *wrapper]
