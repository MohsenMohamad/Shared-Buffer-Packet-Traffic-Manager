"""Run individual proof families against the exact composed RTL."""

import json
import re
from copy import copy

from evidence import Case, completed, output, sha
from formal_solver import smtbmc_engine, verify_solver
from formal_symbols import check_sources
from hdl_dependencies import GitInputs, WorktreeInputs, hdl_dependencies

PROPERTY_GROUP = {
    'cleanup': 0, 'credit': 1, 'allocate': 2, 'control': 3, 'cleanup-rotation': 4,
    'tx': 5, 'prefix': 6, 'descriptor': 7, 'cleanup-mark': 8, 'stage-ring': 9, 'receive-suffix': 10,
    'cleanup-deadline': 11, 'drain-isolation': 12, 'stage-pointers': 13, 'status-fifo': 14,
    'capture-fifo': 15, 'drain-witness': 16, 'cleanup-release': 17, 'cleanup-physical-mark': 18,
    'allocation-offers': 19, 'pool-selection': 20, 'credit-deltas': 21, 'pool-credit-transitions': 22,
    'stage-arrivals': 23, 'stage-grant-cadence': 24, 'tx-due-route': 25, 'tx-read-service': 26,
    'abort-reservation': 27, 'abort-installation': 28, 'assembly-position': 29,
    'protected-minimum-bound': 30,
    'capture-declines-full-exchange': 34,
    'descriptor-pool-population': 35,
    'tx-due-configured': 36,
    'tx-read-configured': 37,
    'receiving-physical-count': 38,
    'tx-configured-witness': 39,
    'tx-due-slot-detector': 40,
    'write-offer-choice': 41,
    'tx-return-acceptance': 42,
    'tx-output-presentation': 43,
    'queue-singleton-order': 44,
    'tx-held-final-witness': 45,
    'stage-position-range': 46,
    'zero-cell-deadline-witness': 47,
    'small-status-pressure': 48,
    'tx-frame-ownership': 49,
    'physical-prefix-witness': 50,
    'tx-slot-lifetime': 51,
    'full-stage-discard-witness': 52,
    'publication-shape': 53,
    'admission-prefix-fixed': 54,
    'admission-prefix-dynamic': 55,
    'physical-link-memory': 56,
    'physical-empty-mark-witness': 57,
    'cell-pool-population': 58,
    'cell-pool-population-neighbor': 59,
    'ingress-descriptor-handoff': 60,
    'publication-identity-witness': 61,
    'publication-identity-neighbor': 62,
    'admission-mask-arithmetic': 63,
    'admission-mask-fixed': 64,
    'admission-mask-dynamic': 65,
    'admission-mask-resolution': 66,
    'admission-mask-unprotected-neighbor': 67,
    'tx-read-owner-handoff': 68,
    'tx-read-owner-witness': 69,
    'tx-read-owner-neighbor': 70,
    'stage-service-bound': 71,
    'stage-arrival-witness': 72,
    'stage-arrival-neighbor': 73,
    'lane-reserved-credit': 74,
    'pool-reserved-delta': 75,
    'composed-reserved-credit': 76,
    'empty-abort-credit-witness': 77,
    'empty-abort-credit-neighbor': 78,
    'credit-event-projection': 79,
    'credit-event-witness': 80,
    'credit-event-neighbor': 81,
    'resolved-admission-resources': 82,
    'resolved-descriptor-witness': 83,
    'resolved-descriptor-neighbor': 84,
    'dynamic-floor-comparator': 85,
    'dynamic-floor-witness': 86,
    'dynamic-floor-neighbor': 87,
    'tx-binding-window': 88,
    'tx-binding-window-witness': 89,
    'tx-binding-window-neighbor': 90,
    'fixed-scalar-classifier': 91,
    'tx-field-projection': 92,
    'tx-field-projection-witness': 93,
    'tx-field-projection-neighbor': 94,
    'fixed-scalar-witness': 95,
    'fixed-scalar-neighbor': 96,
    'descriptor-population-partition': 97,
    'descriptor-population-partition-neighbor': 98,
    'descriptor-event-map': 99,
    'descriptor-event-witness': 100,
    'descriptor-event-neighbor': 101,
    'rx-descriptor-ownership': 102,
    'rx-publication-slot-witness': 103,
    'rx-publication-slot-neighbor': 104,
    'descriptor-ownership-step': 105,
    'descriptor-publication-freshness': 106,
    'descriptor-count-step': 107,
    'descriptor-ownership-witness': 108,
    'descriptor-ownership-neighbor': 109,
    'rx-reservation-record': 110,
    'rx-reservation-record-witness': 111,
    'rx-reservation-record-neighbor': 112,
    'integer-credit-step': 113,
    'physical-write-credit-step': 114,
    'integer-credit-witness': 115,
    'integer-credit-neighbor': 116,
    'physical-publication-head': 117,
    'physical-publication-head-witness': 118,
    'physical-publication-head-neighbor': 119,
    'all-return-lanes-witness': 120,
    'zero-unreserved-write-witness': 121,
    'staged-chain-order': 122,
    'staged-chain-order-witness': 123,
    'staged-chain-order-neighbor': 124,
    'tx-held-credit-transfer': 125,
    'rx-held-credit-transfer': 126,
    'rx-held-credit-witness': 127,
    'rx-held-credit-neighbor': 128,
    'tx-held-credit-witness': 129,
    'tx-held-credit-neighbor': 130,
    'held-credit-port-routing': 131,
    'full-tx-retirement-witness': 132,
    'physical-publication-extent': 133,
    'physical-publication-extent-witness': 134,
    'physical-publication-extent-neighbor': 135,
    'tx-physical-walk': 136,
    'tx-physical-walk-witness': 137,
    'tx-physical-walk-neighbor': 138,
    'small-final-stage-service': 139,
    'small-status-owner-roles': 140,
    'small-status-younger-bound': 141,
    'small-status-capacity-bound': 142,
    'small-integer-free-credit': 143,
    'early-cell-turnover-witness': 144,
    'reset-read-recovery-witness': 145,
    'admission-queue-operands': 146,
    'admission-selected-table': 147,
    'admission-queue-operands-witness': 149,
    'admission-queue-operands-neighbor': 150,
    'admission-selected-table-witness': 151,
    'admission-selected-table-neighbor': 152,
    'paired-cell-generations': 153,
    'paired-cell-link-witness': 154,
    'paired-cell-link-neighbor': 155,
    'protected-queue-spend': 156,
    'queue-metadata-generation': 158,
    'queue-metadata-generation-witness': 159,
    'queue-metadata-generation-neighbor': 160,
    'protected-queue-spend-witness': 161,
    'protected-queue-spend-neighbor': 162,
    'empty-dynamic-floor': 164,
    'empty-dynamic-floor-witness': 167,
    'empty-dynamic-floor-neighbor': 168,
    'descriptor-retirement-ordinal': 165,
    'descriptor-retirement-boundary-witness': 169,
    'descriptor-retirement-boundary-neighbor': 170,
    'written-publication-history': 171,
    'written-publication-history-witness': 172,
    'written-publication-history-neighbor': 173,
    'published-frame-lifetime': 174,
    'live-floor-equivalence': 175,
    'first-queue-contribution': 176,
    'published-frame-bank-witness': 177,
    'published-frame-bank-neighbor': 178,
    'prefetched-published-frame': 179,
    'masked-queue-sum': 180,
    'live-floor-wiring': 181,
    'primary-queue-order-step': 182,
    'primary-queue-order-reset': 183,
    'primary-queue-refill-witness': 184,
    'primary-queue-refill-neighbor': 185,
    'primary-queue-turnover': 186,
    'primary-descriptor-ownership-step': 187,
    'primary-descriptor-publication-freshness': 188,
    'primary-descriptor-ownership-reset': 189,
    'small-physical-ownership-step': 190,
    'small-physical-ownership-reset': 191,
    'small-physical-return-address-witness': 192,
    'small-physical-return-address-neighbor': 193,
    'small-receiving-suffix-bound': 194,
    'primary-old-physical-return': 195,
    'primary-first-physical-return-witness': 196,
    'primary-first-physical-return-neighbor': 197,
    'primary-consumer-assignments': 198,
    'primary-second-read-address-witness': 199,
    'primary-second-read-address-neighbor': 200,
    'primary-paired-assignment-step': 201,
    'primary-paired-assignment-reset': 202,
    'primary-live-assignment-interval': 203,
    'primary-assignment-extent-step': 204,
    'primary-assignment-extent-reset': 205,
    'primary-stage-residue-bound': 206,
    'cleanup-mark-reservation-witness': 207,
    'cleanup-mark-reservation-neighbor': 208,
    'primary-stage-wrap-witness': 209,
    'primary-capture-fifo-step': 210,
    'primary-capture-fifo-reset': 211,
    'primary-drain-overlap-witness': 212,
    'cleanup-reuse-and-contention-witness': 213,
    'tx-payload-preservation': 214,
    'tx-payload-capture-witness': 215,
    'tx-payload-capture-neighbor': 216,
    'tx-held-final-all-egress-witness': 217,
    'tx-full-retirement-all-egress-witness': 218,
}
TOP = 'ingress_production_formal'
HARNESS = f'formal/multi_egress_ingress/{TOP}.sv'
POOL_TOP = 'ingress_pool_transition_formal'
DESCRIPTOR_POOL_TOP = 'ingress_descriptor_population_formal'
CELL_POOL_TOP = 'ingress_cell_population_formal'
STAGE_BOUND_TOP = 'ingress_stage_service_bound'
POOL_HARNESS = f'formal/multi_egress_ingress/{POOL_TOP}.sv'
LANE_TOP = 'ingress_lane_capacity_formal'
ADMISSION_TOP = 'ingress_admission_prefix_formal'
QUEUE_ORDER_TOP = 'ingress_queue_order_formal'
FORMAL_MUTATIONS = 'verification/multi-egress-ingress/formal-mutations.json'


def run_formal(run, args, combined, identity, source_set, profiles, latencies):
    declarations = json.loads((combined / source_set).read_text())
    sources = [file for file in declarations['sources'] if file.startswith('rtl/')]
    top = {'pool-credit-transitions': POOL_TOP,
           'descriptor-pool-population': DESCRIPTOR_POOL_TOP,
           'descriptor-population-partition': DESCRIPTOR_POOL_TOP,
           'descriptor-population-partition-neighbor': DESCRIPTOR_POOL_TOP,
           'cell-pool-population': CELL_POOL_TOP,
           'cell-pool-population-neighbor': CELL_POOL_TOP,
           'stage-service-bound': STAGE_BOUND_TOP,
           'full-stage-discard-witness': LANE_TOP,
           'admission-prefix-fixed': ADMISSION_TOP,
           'admission-prefix-dynamic': ADMISSION_TOP,
           'admission-mask-arithmetic': ADMISSION_TOP,
           'admission-mask-fixed': ADMISSION_TOP,
           'admission-mask-dynamic': ADMISSION_TOP,
           'admission-mask-resolution': ADMISSION_TOP,
           'admission-mask-unprotected-neighbor': ADMISSION_TOP,
           'resolved-admission-resources': ADMISSION_TOP,
           'resolved-descriptor-witness': ADMISSION_TOP,
           'resolved-descriptor-neighbor': ADMISSION_TOP,
           'admission-queue-operands': ADMISSION_TOP,
           'admission-queue-operands-witness': ADMISSION_TOP,
           'admission-queue-operands-neighbor': ADMISSION_TOP,
           'admission-selected-table': ADMISSION_TOP,
           'admission-selected-table-witness': ADMISSION_TOP,
           'admission-selected-table-neighbor': ADMISSION_TOP,
           'protected-queue-spend': ADMISSION_TOP,
           'protected-queue-spend-witness': ADMISSION_TOP,
           'protected-queue-spend-neighbor': ADMISSION_TOP,
           'empty-dynamic-floor': ADMISSION_TOP,
           'empty-dynamic-floor-witness': ADMISSION_TOP,
           'empty-dynamic-floor-neighbor': ADMISSION_TOP,
           'live-floor-equivalence': ADMISSION_TOP,
           'first-queue-contribution': ADMISSION_TOP,
           'masked-queue-sum': ADMISSION_TOP,
           'live-floor-wiring': ADMISSION_TOP,
           'primary-queue-order-step': QUEUE_ORDER_TOP,
           'primary-queue-order-reset': QUEUE_ORDER_TOP,
           'primary-queue-refill-witness': QUEUE_ORDER_TOP,
           'primary-queue-refill-neighbor': QUEUE_ORDER_TOP,
           'primary-queue-turnover': QUEUE_ORDER_TOP,
           'dynamic-floor-comparator': ADMISSION_TOP,
           'dynamic-floor-witness': ADMISSION_TOP,
           'dynamic-floor-neighbor': ADMISSION_TOP,
           'fixed-scalar-classifier': ADMISSION_TOP,
           'fixed-scalar-witness': ADMISSION_TOP,
           'fixed-scalar-neighbor': ADMISSION_TOP}.get(args.property_group, TOP)
    if top in (POOL_TOP, DESCRIPTOR_POOL_TOP, CELL_POOL_TOP):
        sources += [*declarations['pool'], POOL_HARNESS]
    elif top == STAGE_BOUND_TOP:
        sources += [f'formal/multi_egress_ingress/{STAGE_BOUND_TOP}.sv']
    elif top == LANE_TOP:
        sources += ['rtl/multi_egress/tm_ingress_lane.sv', f'formal/multi_egress_ingress/{LANE_TOP}.sv']
    elif top == QUEUE_ORDER_TOP:
        queue_units = {'tm_queue_merge.sv', 'tm_queue_links.sv', 'tm_queue_head_cache.sv', 'tm_queues.sv'}
        sources += [path for path in declarations['composed'] if path.rsplit('/', 1)[-1] in queue_units]
        sources.append(f'formal/multi_egress_ingress/{QUEUE_ORDER_TOP}.sv')
    elif top == ADMISSION_TOP:
        sources += ['rtl/multi_egress/tm_ingress_admission.sv', f'formal/multi_egress_ingress/{ADMISSION_TOP}.sv']
    else:
        sources += [*declarations['composed'], POOL_HARNESS, HARNESS]
    headers = [file for file in declarations['headers'] if file.startswith('rtl/')]
    headers.extend(['formal/multi_egress_ingress/ingress_formal_tx.svh',
                    'formal/multi_egress_ingress/ingress_formal_admission.svh',
                    'formal/multi_egress_ingress/ingress_formal_staging.svh',
                    'formal/multi_egress_ingress/ingress_formal_capture.svh',
                    'formal/multi_egress_ingress/ingress_formal_cell_lifetimes.svh',
                    'formal/multi_egress_ingress/ingress_formal_physical_ownership.svh'])
    includes = [directory for directory in declarations['include_dirs'] if directory.startswith('rtl/')]
    check_sources([combined / path for path in (*sources, *headers)], [combined / path for path in includes])
    inputs = WorktreeInputs(combined, GitInputs(combined, identity['combined_revision']))
    dependencies = hdl_dependencies(inputs, sources, headers, includes)
    engine = 'abc pdr' if top == STAGE_BOUND_TOP and args.formal == 'prove' else smtbmc_engine()
    for profile, number in profiles.items():
        for latency in latencies:
            name = f'formal-{args.property_group}-{args.formal}-{profile}-l{latency}'
            clean_passed = formal_case(run, args, combined, sources, dependencies, includes,
                                       engine, top, name, profile, number, latency)
            if args.formal_mutation:
                mutation = json.loads((combined / FORMAL_MUTATIONS).read_text())[args.formal_mutation]
                mutant_name = name + '-' + args.formal_mutation
                if clean_passed:
                    formal_case(run, args, combined, sources, dependencies, includes,
                                engine, top, mutant_name, profile, number, latency, mutation=mutation)
                    if 'neighbor_latency' in mutation or 'neighbor_group' in mutation:
                        neighbor_latency = mutation.get('neighbor_latency', latency)
                        neighbor_args = copy(args)
                        neighbor_args.property_group = mutation.get('neighbor_group', args.property_group)
                        formal_case(run, neighbor_args, combined, sources, dependencies, includes,
                                    engine, top, mutant_name + '-neighbor', profile, number, neighbor_latency,
                                    mutation=mutation, expect_failure=False)
                        neighbor_args.formal = 'cover'
                        formal_case(run, neighbor_args, combined, sources, dependencies, includes,
                                    engine, top, mutant_name + '-neighbor-cover', profile, number, neighbor_latency,
                                    mutation=mutation, expect_failure=False)
                else:
                    Case(run, mutant_name).finish('NOT_RUN', 'Clean formal control did not pass')


def formal_case(run, args, combined, sources, dependencies, includes, engine,
                top, name, profile, number, latency, mutation=None, expect_failure=True):
    case = Case(run, name)
    config = case.path / 'proof.sby'
    proof = case.path / 'proof'
    parameters = {
        'group': args.property_group, 'mode': args.formal, 'depth': args.formal_depth,
        'engine': engine, 'top': top, 'profile': profile, 'latency': latency, 'timeout_seconds': args.timeout,
    }
    effective = [combined / path for path in sources]
    if mutation:
        original = combined / mutation['path']
        contents = original.read_text()
        if original not in effective or contents.count(mutation['before']) != 1:
            raise ValueError(f"Formal mutation anchor absent or ambiguous: {mutation['path']}")
        replacement = case.path / 'disposable-rtl' / original.name
        replacement.parent.mkdir()
        replacement.write_text(contents.replace(mutation['before'], mutation['after'], 1))
        effective = [replacement if file == original else file for file in effective]
        parameters['mutation'] = {**mutation, 'sha256': sha(replacement), 'source': str(replacement)}
    script = ' '.join([*(f'-I{combined / path}' for path in includes), *map(str, effective)])
    group = (f'-GCHECK_GROUP={PROPERTY_GROUP[args.property_group]} '
             if top in (TOP, ADMISSION_TOP, DESCRIPTOR_POOL_TOP, CELL_POOL_TOP, QUEUE_ORDER_TOP) else '')
    config.write_text(f'[options]\nmode {args.formal}\ndepth {args.formal_depth}\ntimeout {args.timeout}\n'
                      f'\n[engines]\n{engine}\n\n[script]\nread_slang --top {top} '
                      f'-GPROFILE={number} -GMEM_RD_LATENCY={latency} '
                      f'{group}{script}\n'
                      f'select -assert-none t:$anyseq t:$anyconst\nprep -top {top}\n')
    step = case.execute(['sby', '-d', proof, config], timeout=args.timeout + 30, cwd=combined, stem='sby')
    transcript = output(step)
    result, reason = completed(step, 'DONE (PASS,')
    if 'DONE (TIMEOUT,' in transcript:
        result, reason = 'TIMEOUT', f'SBY stopped the proof after {args.timeout}s'
    if result != 'TIMEOUT' and 'DONE (FAIL,' in transcript:
        result, reason = 'FAIL', 'Counterexample or required cover not reached'
    if result != 'TIMEOUT' and 'DONE (UNKNOWN,' in transcript:
        result, reason = 'INCONCLUSIVE', 'Engine returned UNKNOWN'
    if mutation and expect_failure and result in ('PASS', 'FAIL'):
        failing = {label.strip().split('.')[-1] for label in
                   re.findall(r'Assert failed in [^:\n]+: ([^\n]+)', transcript)}
        witness = proof / 'engine_0/trace.vcd'
        expected_step = mutation.get('expected_step')
        property_name = re.escape(mutation['property'])
        step_matches = expected_step is None or re.search(
            rf'failed assertion [^\n]*\.{property_name}\b[^\n]*\bstep {expected_step}\b', transcript,
        )
        if failing == {mutation['property']} and step['returncode'] == 2 and witness.is_file() and step_matches:
            result, reason = 'PASS', None
        else:
            expected = f' at step {expected_step}' if expected_step is not None else ''
            result, reason = 'FAIL', f"Expected only {mutation['property']}{expected} on a reachable counterexample"
    result, reason = verify_solver(case, engine, transcript, result, reason)
    case.finish(result, reason, parameters=parameters, source_order=list(map(str, effective)),
                source_dependencies=dependencies, sby_sha256=sha(config),
                artifacts={'config': str(config), 'proof': str(proof)})
    return result == 'PASS'
