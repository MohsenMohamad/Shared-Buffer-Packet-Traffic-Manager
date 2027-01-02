"""Exercise the frozen simulation selection and scoped collection verdict."""
import json
from pathlib import Path
import sys
from tempfile import TemporaryDirectory
from types import SimpleNamespace
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'tools'))
from evidence import Case, Run, sha
from ingress_functional_coverage import archived_observations, finish_collection, READER_INPUTS
from ingress_native_coverage import exclusion
from multi_egress_ingress import (cases, DIRECTED_CASES, MUTATION_NEIGHBORS, MUTATIONS, PROFILES, REGISTRY,
                                 NATIVE_CONFIGURATION, native_review, simulation_partitions)


class IngressCollectionTests(unittest.TestCase):
    def test_rotation_probe_requires_the_exact_checked_branch(self):
        params = {'production_revision': '93aa7e8262b7733addc23b9d9189385547d41115',
                  'profile': 'small', 'latency': 2}
        point = {'f': 'rtl/multi_egress/tm_ingress.sv', 'l': '110', 'n': '33', 't': 'expr',
                 'page': 'v_expr/tm_ingress__P1_M2', 'h': 'ingress_candidate_top.dut.datapath.rx',
                 'o': '(winner[1]==0 && eligible[port+:1]==1) => 1'}
        checked = {'v_branch/tm_ingress__P1_M2'}
        self.assertIsNotNone(exclusion(point, params, checked))
        self.assertIsNone(exclusion(point, params))
        self.assertIsNone(exclusion(point, params, {'v_branch/tm_ingress__P1'}))
        self.assertIsNone(exclusion(dict(point, h='other.rx'), params, checked))
        self.assertIsNone(exclusion(dict(point, o='(eligible[port+:1]==0) => 0'), params, checked))

    def test_native_minimum_tree_excludes_only_contract_unreachable_points(self):
        registry = json.loads((ROOT / REGISTRY).read_text())
        params = {'production_revision': registry['production_revision'], 'profile': 'small'}
        point = {'f': 'rtl/multi_egress/tm_ingress_admission.sv', 'l': '52', 't': 'toggle', 'o': ''}
        for tree in ('minimum_tree', 'deficit_tree'):
            self.assertIsNotNone(exclusion(dict(point, o=f'{tree}[1][5]:0->1'), params))
            self.assertIsNone(exclusion(dict(point, o=f'{tree}[1][4]:0->1'), params))
        self.assertIsNone(exclusion(dict(point, o='minimum_tree[1][10]:0->1'), dict(params, profile='primary')))
        self.assertIsNotNone(exclusion(dict(point, o='minimum_tree[1][11]:1->0'), dict(params, profile='primary')))
        self.assertIsNotNone(exclusion(dict(point, l='91', t='branch', o='cond_else'), params))
        expression = "((minimum_tree[(32'h8 * 32'sh0)[5:0]+:8] <= N_CELL[7:0])==0) => 0"
        self.assertIsNotNone(exclusion(dict(point, l='90', t='expr', o=expression), params))
        self.assertIsNone(exclusion(dict(point, l='90', t='expr', o=expression.replace(')==0', ')==1')), params))
        self.assertIsNone(exclusion(dict(point, l='91', t='branch', o='cond_else'),
                                    dict(params, production_revision='0' * 40)))

    def test_each_mutation_has_a_distinct_registered_legal_neighbor(self):
        plants = json.loads((ROOT / MUTATIONS).read_text())
        for name, plant in plants.items():
            with self.subTest(name=name):
                self.assertIn(plant['neighbor'], (*DIRECTED_CASES, *MUTATION_NEIGHBORS))
                self.assertNotEqual(plant['neighbor'], plant['workload'])

    def test_native_arithmetic_exclusion_respects_each_mask_and_signal_bound(self):
        params = {'production_revision': '93aa7e8262b7733addc23b9d9189385547d41115', 'profile': 'primary'}
        point = {'f': 'rtl/multi_egress/tm_ingress_admission.sv', 'l': '189', 't': 'toggle'}
        for direction in ('0->1', '1->0'):
            def reason(mask, signal, bit, profile='primary'):
                identity = f'g_classify[0].g_earlier[{mask}].g_possible.{signal}[{bit}]:{direction}'
                declaration = '188' if signal in ('after_reserve', 'excess') else '189'
                return exclusion(dict(point, l=declaration, o=identity), dict(params, profile=profile))
            self.assertIsNotNone(reason(0, 'used_alpha', 17))
            self.assertIsNone(reason(0, 'used_alpha', 16))
            self.assertIsNone(reason(14, 'used_alpha', 18))
            self.assertIsNotNone(reason(14, 'used_alpha', 19))
            self.assertIsNone(reason(1, 'used_alpha', 24))
            self.assertIsNotNone(reason(0, 'threshold_cost', 20))
            self.assertIsNotNone(reason(0, 'threshold_cost', 19))
            self.assertIsNone(reason(0, 'threshold_cost', 18))
            self.assertIsNone(reason(14, 'threshold_cost', 19))
            self.assertIsNotNone(reason(0, 'threshold_cost', 15, 'small'))
            self.assertIsNotNone(reason(2, 'threshold_cost', 15, 'small'))
            self.assertIsNone(reason(2, 'threshold_cost', 14, 'small'))
            for signal in ('after_reserve', 'excess'):
                self.assertIsNotNone(reason(0, signal, 11))
                self.assertIsNone(reason(0, signal, 10))
                self.assertIsNotNone(reason(2, signal, 5, 'small'))
                self.assertIsNone(reason(2, signal, 4, 'small'))

    def test_native_admission_exclusions_preserve_reachable_mask_and_demand_bits(self):
        registry = json.loads((ROOT / REGISTRY).read_text())
        params = {'production_revision': registry['production_revision'], 'profile': 'primary'}
        for direction in ('0->1', '1->0'):
            def reason(line, signal):
                point = {'f': 'rtl/multi_egress/tm_ingress_admission.sv', 'l': str(line), 't': 'toggle',
                         'o': f'{signal}:{direction}'}
                return exclusion(point, params)

            self.assertIsNotNone(reason(58, 'scenario_reason[2][4][0]'))
            self.assertIsNotNone(reason(57, 'scenario_grant[2][4]'))
            self.assertIsNone(reason(58, 'scenario_reason[2][8][0]'))
            self.assertIsNone(reason(57, 'scenario_grant[2][16]'))
            self.assertIsNotNone(reason(56, 'used_on_queue[0][1][5]'))
            self.assertIsNone(reason(56, 'used_on_queue[0][3][5]'))
            self.assertIsNotNone(reason(55, 'used_shared[0][0]'))
            self.assertIsNone(reason(55, 'used_cells[12][5]'))
            self.assertIsNotNone(reason(17, 'decision[0].requested[5]'))
            self.assertIsNone(reason(17, 'decision[0].requested[4]'))
            self.assertIsNotNone(reason(270, 'physical_decision[2].ingress[0]'))
            self.assertEqual(reason(270, 'physical_decision[2].ingress[1]') is None, direction == '0->1')
            self.assertIsNone(reason(270, 'physical_decision[4].ingress[1]'))

    def test_native_peer_loop_exclusions_preserve_nonprefix_cases(self):
        params = {'production_revision': '93aa7e8262b7733addc23b9d9189385547d41115', 'profile': 'primary'}
        point = {'f': 'rtl/multi_egress/tm_ingress_admission.sv', 'l': '167', 't': 'expr'}
        def no_peer(mask):
            return f"(((32'sh{mask:x} & (32'sh1 << peer)) != 32'sh0)==0) => 0"
        self.assertIsNotNone(exclusion(dict(point, o=no_peer(7)), params))
        self.assertIsNone(exclusion(dict(point, o=no_peer(5)), params))
        for mask in (2, 3):
            relation = f"(((32'sh{mask:x} & (32'sh1 << peer)) != 32'sh0)==1 && (header[peer] == header[port])==1) => 1"
            self.assertEqual(exclusion(dict(point, o=relation), params) is not None, mask == 2)

    def test_native_lane_wiring_excludes_only_its_constant_fields(self):
        params = {'production_revision': '93aa7e8262b7733addc23b9d9189385547d41115', 'profile': 'primary'}
        point = {'f': 'rtl/multi_egress/tm_ingress_lane.sv', 'l': '20', 't': 'toggle',
                 'h': 'ingress_candidate_top.dut.datapath.rx.g_ingress[2].lane'}
        self.assertIsNotNone(exclusion(dict(point, o='decision.ingress[0]:0->1'), params))
        self.assertIsNone(exclusion(dict(point, o='decision.ingress[1]:0->1'), params))
        self.assertIsNone(exclusion(dict(point, o='decision.ingress[0]:0->1', h='another.lane'), params))
        self.assertIsNotNone(exclusion(dict(point, l='107', o='expected_keep[0]:1->0'), params))
        self.assertIsNone(exclusion(dict(point, l='107', o='expected_keep[0]:0->1'), params))
        capture = dict(point, l='368', n='56', t='expr',
                       o='(service_pop==1 && (head[123] == service_first_q)==0) => 0')
        self.assertIsNotNone(exclusion(capture, params))
        self.assertIsNone(exclusion(dict(capture, n='55'), params))
        self.assertIsNone(exclusion(capture, dict(params, profile='small')))

    def test_native_demand_mirrors_exclude_only_original_credit_bits(self):
        params = {'production_revision': '93aa7e8262b7733addc23b9d9189385547d41115', 'profile': 'primary'}
        for direction in ('0->1', '1->0'):
            def reason(line, signal, profile='primary'):
                point = {'f': 'rtl/multi_egress/tm_ingress.sv', 'l': str(line), 't': 'toggle',
                         'o': f'{signal}:{direction}'}
                return exclusion(point, dict(params, profile=profile))

            self.assertIsNotNone(reason(67, 'local_decision[0].requested[5]'))
            self.assertIsNone(reason(67, 'local_decision[0].requested[4]'))
            self.assertIsNone(reason(67, 'decision[0].requested[5]'))
            self.assertIsNotNone(reason(73, 'cleanup[1].owner.cells[2]', 'small'))
            self.assertIsNone(reason(73, 'cleanup[1].owner.cells[1]', 'small'))
            self.assertIsNone(reason(73, 'cleanup[1].remaining[4]'))
            self.assertIsNotNone(reason(76, 'publication_q.metadata.cells[5]'))
            self.assertIsNone(reason(76, 'publication_q.metadata.length[10]'))

    def test_native_stage_position_bound_preserves_adjacent_bits_and_other_fields(self):
        params = {'production_revision': '93aa7e8262b7733addc23b9d9189385547d41115', 'profile': 'small'}
        point = {'f': 'rtl/multi_egress/tm_ingress_lane.sv', 't': 'toggle'}
        for direction in ('0->1', '1->0'):
            for line, signal in ((73, 'stage_metadata[3].position'), (78, 'position_q'),
                                 (82, 'staged_head.position'), (101, 'assembly_position')):
                def reason(bit, **configuration):
                    return exclusion(dict(point, l=str(line), o=f'{signal}[{bit}]:{direction}'),
                                     dict(params, **configuration))
                self.assertIsNone(reason(1))
                self.assertIsNotNone(reason(2))
                self.assertIsNone(reason(4, profile='primary'))
                self.assertIsNotNone(reason(5, profile='primary'))
            self.assertIsNone(exclusion(dict(point, l='73', o=f'stage_metadata[3].slot[4]:{direction}'), params))
            self.assertIsNone(exclusion(dict(point, l='168', o=f'position_q[4]:{direction}'), params))

    def test_native_committed_length_exclusions_keep_raw_lengths_and_real_source_bits(self):
        params = {'production_revision': '93aa7e8262b7733addc23b9d9189385547d41115', 'profile': 'primary'}
        for direction in ('0->1', '1->0'):
            def reason(module, line, signal, profile='primary'):
                point = {'f': f'rtl/multi_egress/{module}.sv', 'l': str(line), 't': 'toggle',
                         'o': f'{signal}:{direction}'}
                return exclusion(point, dict(params, profile=profile))
            self.assertIsNotNone(reason('tm_ingress_lane', 29, 'final_write.metadata.length[11]'))
            self.assertIsNone(reason('tm_ingress_lane', 29, 'final_write.metadata.length[10]'))
            self.assertIsNotNone(reason('tm_packet_datapath', 24, 'egress[0].length[8]', 'small'))
            self.assertIsNone(reason('tm_packet_datapath', 24, 'egress[0].length[7]', 'small'))
            self.assertIsNone(reason('tm_ingress_lane', 87, 'status_metadata[3].length[15]'))
            self.assertIsNotNone(reason('tm_ingress', 74, 'final_write[0].metadata.source[1]'))
            self.assertIsNone(reason('tm_ingress', 76, 'final_record.metadata.source[1]'))

    def test_native_materialized_count_bound_preserves_reachable_bits(self):
        params = {'production_revision': '93aa7e8262b7733addc23b9d9189385547d41115', 'profile': 'small'}
        for direction in ('0->1', '1->0'):
            for module, line, signal in (('tm_ingress', 73, 'cleanup[1].remaining'),
                                         ('tm_ingress_lane', 33, 'cleanup_q.remaining'),
                                         ('tm_ingress_lane', 83, 'chain_q.assigned'),
                                         ('tm_ingress_lane', 83, 'chain_after_write.assigned')):
                def reason(bit, profile):
                    point = {'f': f'rtl/multi_egress/{module}.sv', 'l': str(line), 't': 'toggle',
                             'o': f'{signal}[{bit}]:{direction}'}
                    return exclusion(point, dict(params, profile=profile))
                self.assertIsNone(reason(1, 'small'))
                self.assertIsNotNone(reason(2, 'small'))
                self.assertIsNone(reason(4, 'primary'))
                self.assertIsNotNone(reason(5, 'primary'))
            self.assertIsNone(exclusion({'f': 'rtl/multi_egress/tm_ingress_lane.sv', 'l': '83',
                                         't': 'toggle', 'o': f'chain_q.head[5]:{direction}'}, params))

    def test_native_fixed_fields_leave_live_ecn_results_and_allowance_in_scope(self):
        params = {'production_revision': '93aa7e8262b7733addc23b9d9189385547d41115', 'profile': 'primary'}
        for direction in ('0->1', '1->0'):
            def reason(module, line, signal):
                return exclusion({'f': f'rtl/multi_egress/{module}.sv', 'l': str(line), 't': 'toggle',
                                  'o': f'{signal}:{direction}'}, params)

            self.assertIsNotNone(reason('tm_ingress', 56, 'decision[0].result[1]'))
            self.assertIsNone(reason('tm_ingress', 56, 'decision[0].result[0]'))
            self.assertIsNotNone(reason('tm_ingress', 76, 'publication_q.metadata.mark_request'))
            self.assertIsNone(reason('tm_ingress', 43, 'publication.metadata.mark_request'))
            self.assertIsNotNone(reason('tm_packet_datapath', 24, 'egress[2].destination[0]'))
            self.assertEqual(reason('tm_packet_datapath', 24, 'egress[3].destination[0]') is None,
                             direction == '0->1')
            self.assertIsNone(reason('tm_packet_datapath', 24, 'egress[3].traffic_class[0]'))
            self.assertIsNotNone(reason('tm_ingress_admission', 181, 'g_classify[0].allowance[23]'))
            self.assertIsNone(reason('tm_ingress_admission', 181, 'g_classify[0].allowance[22]'))

    def test_native_fixed_ingress_and_keep_directions_preserve_initialization_hits(self):
        params = {'production_revision': '93aa7e8262b7733addc23b9d9189385547d41115', 'profile': 'primary'}
        point = {'f': 'rtl/multi_egress/tm_ingress_admission.sv', 'l': '270', 't': 'toggle'}
        self.assertIsNotNone(exclusion(dict(point, o='physical_decision[1].ingress[0]:1->0'), params))
        self.assertIsNone(exclusion(dict(point, o='physical_decision[1].ingress[0]:0->1'), params))
        point = dict(point, f='rtl/multi_egress/tm_ingress.sv', l='67')
        self.assertIsNotNone(exclusion(dict(point, o='local_decision[1].ingress[1]:0->1'), params))
        self.assertIsNone(exclusion(dict(point, o='local_decision[1].ingress[0]:1->0'), params))
        point = dict(point, f='rtl/multi_egress/tm_packet_datapath.sv', l='24')
        self.assertIsNotNone(exclusion(dict(point, o='egress[1].beat.keep[0]:1->0'), params))
        self.assertIsNone(exclusion(dict(point, o='egress[1].beat.keep[0]:0->1'), params))
        self.assertIsNone(exclusion(dict(point, o='egress[1].beat.keep[1]:1->0'), params))

    def test_native_staging_expression_exclusion_matches_only_impossible_outcomes(self):
        params = {'production_revision': '93aa7e8262b7733addc23b9d9189385547d41115', 'profile': 'primary'}
        point = {'f': 'rtl/multi_egress/tm_ingress_lane.sv', 't': 'expr'}
        self.assertIsNotNone(exclusion(dict(point, l='369', o='(abort_mark==1 && assembly_write==1) => 0'), params))
        self.assertIsNone(exclusion(dict(point, l='369', o='(abort_mark==1 && assembly_write==0) => 1'), params))
        self.assertIsNotNone(exclusion(dict(point, l='371', o="(cleanup_done==1 && (cleanup_q[10:0] <= 11'h1)==0) => 0"), params))
        self.assertIsNone(exclusion(dict(point, l='371', o="(cleanup_done==1 && (cleanup_q[10:0] <= 11'h1)==1) => 1"), params))

    def test_native_stage_rules_keep_other_elaborations_and_adjacent_directions(self):
        params = {'production_revision': '93aa7e8262b7733addc23b9d9189385547d41115',
                  'profile': 'small', 'latency': 2}
        lane = {'f': 'rtl/multi_egress/tm_ingress_lane.sv', 'l': '81', 'n': '19', 't': 'toggle',
                'h': 'ingress_candidate_top.dut.datapath.rx.g_ingress[1].lane',
                'page': 'v_toggle/tm_ingress_lane__P1_M2', 'o': 'receiving_closed_q[1]:0->1'}
        self.assertIsNotNone(exclusion(lane, params))
        self.assertIsNone(exclusion(lane, dict(params, profile='primary')))
        self.assertIsNone(exclusion(lane, dict(params, latency=1)))
        self.assertIsNone(exclusion(dict(lane, h=lane['h'].replace('[1]', '[2]')), params))
        self.assertIsNone(exclusion(dict(lane, n='20'), params))
        self.assertIsNone(exclusion(dict(lane, o='receiving_closed_q[0]:0->1'), params))
        room = dict(lane, l='17', n='31', o='candidate.stage_room:1->0')
        self.assertIsNotNone(exclusion(room, params))
        self.assertIsNone(exclusion(dict(room, o='candidate.stage_room:0->1'), params))
        primary = dict(params, profile='primary')
        lane = dict(lane, page='v_toggle/tm_ingress_lane__P0_M2', h=lane['h'].replace('[1]', '[3]'))
        self.assertIsNotNone(exclusion(lane, primary))
        after_write = dict(lane, l='102', n='19', o='closed_after_write[1]:0->1')
        self.assertIsNone(exclusion(after_write, primary))
        self.assertIsNotNone(exclusion(dict(after_write, o='closed_after_write[2]:0->1'), primary))
        self.assertIsNone(exclusion(dict(lane, l='92', n='20', o='status_count_q[3]:0->1'), primary))

    def test_frozen_simulation_selection_keeps_replay_and_soak_obligations(self):
        registry = json.loads((ROOT / REGISTRY).read_text())
        args = SimpleNamespace(supplemental_performance=False, performance=False, workload=None,
                               seed=None, directed=False, smoke=False, native_coverage=False)
        totals = [0, 0, 0, 0]
        for boundary, latencies in registry['boundaries'].items():
            for _ in latencies:
                for profile in PROFILES:
                    rows = list(cases(args, registry, boundary, profile))
                    partitions = simulation_partitions(rows, registry)
                    self.assertEqual([len([case for case in cases_ if case[0] in registry['workloads'] and
                                           case[1] in registry['seeds']]) for cases_ in partitions.values()], [50, 50])
                    self.assertCountEqual([case for part in partitions.values() for case in part], rows)
                    self.assertEqual(len(rows), len({(workload, seed) for workload, seed, _, _ in rows}))
                    frozen = [(workload, seed, replay) for workload, seed, edges, replay in rows
                              if workload in registry['workloads'] and edges == registry['run_edges']]
                    self.assertEqual(len(frozen), 100)
                    self.assertEqual({seed for _, seed, replay in frozen if replay}, {registry['cold_replay_seed']})
                    totals[0] += 1
                    totals[1] += len(frozen)
                    totals[2] += sum(replay for _, _, replay in frozen)
                    totals[3] += sum(edges == registry['long_contention']['run_edges'] for _, _, edges, _ in rows)
        self.assertEqual(totals, [12, 1200, 60, 8])
        args.native_coverage = True
        rows = list(cases(args, registry, 'store', 'primary'))
        self.assertEqual(rows[-1], (NATIVE_CONFIGURATION, 17, 1, False))

    def test_native_review_requires_complete_case_and_point_union(self):
        name = 'store-small-l1'
        expected = [name + '-mixed-17', name + '-length_sweep-17']
        cases = {'complete': 'PASS', 'missing': 'NOT_RUN', 'duplicate': 'NOT_RUN',
                 'population': 'TOOL_ERROR', 'lost-hit': 'TOOL_ERROR'}
        for scenario, outcome in cases.items():
            with self.subTest(scenario=scenario), TemporaryDirectory() as directory:
                with patch('evidence.provenance', return_value={'production_revision': 'a' * 40}), \
                     patch('failure_capture.capture_failure', return_value='fixture'):
                    run = Run(directory)
                    for index, testcase in enumerate(expected):
                        if scenario == 'missing' and index == 1:
                            continue
                        record = Case(run, testcase)
                        database = record.path / 'native.dat'
                        second = 'foreign' if scenario == 'population' and index == 1 else 'second'
                        database.write_text(f"C 'first' {int(index == 0)}\nC '{second}' {int(index == 1)}\n")
                        record.finish('PASS', artifacts={'native_coverage': str(database)})
                    if scenario == 'duplicate':
                        run.cases.append(run.cases[-1])

                    def aggregate(argv, **_):
                        Path(argv[2]).write_text(f"C 'first' 1\nC 'second' {int(scenario != 'lost-hit')}\n")
                        return {'result': 'PASS'}

                    with patch.object(Case, 'execute', side_effect=aggregate), \
                         patch('multi_egress_ingress.review', return_value=0) as review:
                        native_review(run, name, 'small', 1, 'store', expected)
                    self.assertEqual(run.cases[-1].data['result'], outcome)
                    self.assertEqual(review.call_count, int(scenario == 'complete'))
                    if scenario == 'complete':
                        self.assertEqual(run.cases[-1].data['point_population'], 2)
                        self.assertEqual(run.cases[-1].data['input_cases'], sorted(expected))

    def test_archive_requires_every_case_and_matching_reader_identity(self):
        config = 'store-primary-l1'
        identity = dict(dv_revision='a' * 40, production_revision='b' * 40, effective_tree='c' * 40,
                        dirty=False, result='PASS')
        files = READER_INPUTS
        parts = {'first': [('mixed', 17, 8192, True)], 'second': [('length_sweep', 17, 1, False)]}
        with TemporaryDirectory() as temp:
            directory = Path(temp)
            for part, ((workload, seed, edges, cold),) in parts.items():
                run = directory / ('artifact-' + part) / 'runs' / 'tm20-fixture'
                binding = run / 'candidate-identity' / 'manifest.json'
                binding.parent.mkdir(parents=True)
                binding.write_text(json.dumps(dict(identity, source_digests={str(file): sha(ROOT / file)
                                                                              for file in files})))
                name = f'{config}-{workload}-{seed}'
                for case in (name, name + '-replay') if cold else (name,):
                    output = run / case
                    output.mkdir()
                    argv = ['sim']
                    if case.endswith('-replay'):
                        argv += [f'+replay=/{name}/observations.hex', f'+tx_replay=/{name}/transport.hex']
                    (output / 'manifest.json').write_text(json.dumps(dict(
                        identity, test=case, steps=[dict(result='PASS', returncode=0, argv=argv)],
                        parameters=dict(workload=workload, seed=seed, active_edges=edges))))
                    for trace in ('observations.hex.gz', 'transport.hex.gz'):
                        (output / trace).write_bytes(b'archived checked trace')
            args = (directory, ROOT, config, identity['dv_revision'], identity['production_revision'], parts, {'mixed'})
            traces, tree = archived_observations(*args)
            self.assertEqual([trace['random'] for trace in traces], [True, False])
            self.assertEqual(tree, identity['effective_tree'])
            self.assertNotIn('composition', traces[1])
            composition_manifest = next(directory.rglob('*-length_sweep-17/manifest.json'))
            observations = composition_manifest.with_name('production-functional.txt')
            observations.write_text('WRITE-PUBLISH-RETURN/publication_with_old_singleton_pop\n')
            with self.assertRaisesRegex(ValueError, 'Unchecked production composition file'):
                archived_observations(*args)
            data = json.loads(composition_manifest.read_text())
            data['steps'][0]['argv'].append(f'+functional_record={observations}')
            composition_manifest.write_text(json.dumps(data))
            traces, _ = archived_observations(*args)
            self.assertEqual(traces[1]['composition'], str(observations))
            with self.assertRaisesRegex(ValueError, 'Duplicate registered observation case'):
                archived_observations(*args[:5], dict(parts, second=parts['first']), args[-1])
            archive = directory / 'artifact-second' / 'runs' / 'tm20-fixture' / 'candidate-identity' / 'manifest.json'
            hidden = archive.with_suffix('.saved')
            archive.rename(hidden)
            try:
                with self.assertRaisesRegex(ValueError, 'Missing archived observation partitions'):
                    archived_observations(*args)
            finally:
                hidden.rename(archive)
            replay = next(directory.rglob('*-replay/manifest.json'))
            record = json.loads(replay.read_text())
            replay.write_text(json.dumps(dict(record, result='FAIL')))
            with self.assertRaisesRegex(ValueError, 'Unchecked or mismatched archived case'):
                archived_observations(*args)
            wrong_input = [dict(record['steps'][0], argv=['sim', '+replay=/another-case/observations.hex',
                                                       '+tx_replay=/another-case/transport.hex'])]
            replay.write_text(json.dumps(dict(record, steps=wrong_input)))
            with self.assertRaisesRegex(ValueError, 'Archived replay command does not bind the baseline'):
                archived_observations(*args)
            replay.write_text(json.dumps(record))
            binding.write_text(json.dumps(dict(identity, source_digests={})))
            with self.assertRaisesRegex(ValueError, 'frozen reader identity mismatch'):
                archived_observations(*args)

    def test_coverage_verdict_is_distinct_from_observation_collection(self):
        for baseline, replay, input_count in (('PASS', 'PASS', 1), ('FAIL', 'NOT_RUN', 1),
                                              ('PASS', None, 1), ('PASS', 'PASS', 0)):
            with self.subTest(baseline=baseline, replay=replay, input_count=input_count), TemporaryDirectory() as temp:
                with patch('evidence.provenance', return_value={}), patch('failure_capture.capture_failure') as capture:
                    capture.return_value = 'fixture'
                    run = Run(temp)
                    Case(run, 'baseline').finish(baseline)
                    if replay is not None:
                        Case(run, 'baseline-replay').finish(replay)
                    comparison = Case(run, 'comparison')
                    comparison.finish('FAIL', observations_collected=True, input_count=input_count)
                    expected = {'baseline', 'baseline-replay', 'comparison'}
                    code = finish_collection(run, expected, comparison, 1)
                summary = json.loads((Path(temp) / 'collection-summary.json').read_text())
                run_summary = json.loads((Path(temp) / summary['run_summary']).read_text())
                passed = baseline == replay == 'PASS' and input_count == 1
                self.assertEqual(code, 0 if passed else 1)
                self.assertEqual(run_summary['result'], 'FAIL')
                self.assertEqual(summary['execution_result'], 'PASS' if passed else 'INCOMPLETE')
                self.assertEqual(summary['functional_observations'], 'PASS' if input_count else 'INCOMPLETE')
                self.assertEqual(summary['functional_coverage'], 'FAIL' if passed else 'INCOMPLETE')
                self.assertEqual(summary['native_coverage'], 'NOT_RUN')
                self.assertEqual(summary['production_qualification'], 'NOT_RUN')

    def test_authoritative_collection_rejects_uncovered_or_missing_comparison(self):
        for result, count, expected_code in (('PASS', 1, 0), ('FAIL', 1, 1), ('PASS', 0, 1), (None, 0, 1)):
            with self.subTest(result=result, count=count), TemporaryDirectory() as temp:
                with (patch('evidence.provenance', return_value={}),
                      patch('failure_capture.capture_failure', return_value='fixture')):
                    run = Run(temp)
                    Case(run, 'baseline').finish('PASS')
                    comparison = None
                    if result is not None:
                        comparison = Case(run, 'comparison')
                        comparison.finish(result, observations_collected=True, input_count=count)
                    self.assertEqual(finish_collection(run, {'baseline', 'comparison'}, comparison, 1,
                                                       require_coverage=True), expected_code)
