"""Protect native coverage exclusions and equivalent-boundary checks."""
from pathlib import Path
import sys
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / 'tools'))
from memory_tx_native import coverage_disposition, summarize_families
from memory_tx_native_audit import COMPOSED, POOLED, STANDALONE, correspondence


def counter(module, signal, hierarchy='', page='v_toggle/example'):
    return dict(f=f'rtl/multi_egress/{module}.sv', l='20', n='7', t='toggle', o=signal,
                h=hierarchy, page=page)


def record(point):
    return '\x01' + '\x01'.join(f'{key}\x02{value}' for key, value in point.items())


class NativeCoverageTests(unittest.TestCase):
    def test_pooled_closure_rules_retain_reachable_neighbors(self):
        def disposition(module, signal, profile='small', stage='C'):
            return coverage_disposition(counter(module, signal), dict(profile=profile, stage=stage))[0]

        self.assertEqual(disposition('tm_tx_reader', 'binding.qid[2]:1->0'), 'constant')
        self.assertEqual(disposition('tm_tx_reader', 'binding.qid[1]:1->0'), 'unresolved')
        self.assertEqual(disposition('tm_tx_reader', 'binding.qid[2]:1->0', stage='A'), 'unresolved')
        self.assertEqual(disposition('tm_tx_reader', 'next_owner.qid[2]:1->0'), 'unresolved')
        self.assertEqual(disposition('tm_memory_tx_pooled', 'cleanup_released[4]:1->0'), 'contract-constrained')
        self.assertEqual(disposition('tm_memory_tx_pooled', 'cleanup_released[4]:1->0', profile='primary'), 'unresolved')
        self.assertEqual(disposition('tm_memory_tx_pooled', 'cleanup_released[1]:1->0'), 'unresolved')
        self.assertEqual(disposition('tm_cell_links', 'successors[15][0]:1->0'), 'structurally-unreachable')
        self.assertEqual(disposition('tm_cell_links', 'successors[14][0]:1->0'), 'unresolved')
        self.assertEqual(disposition('tm_cell_links', 'successors[15][0]:1->0', stage='B'), 'unresolved')

    def test_fixed_destination_excludes_only_the_output_lane_field(self):
        config = dict(profile='small', latency=2, stage='C')
        disposition = lambda module, signal: coverage_disposition(counter(module, signal), config)[0]
        self.assertEqual(disposition('tm_memory_tx_pooled', 'egress[1].destination[0]:1->0'), 'constant')
        self.assertEqual(disposition('tm_memory_tx_pooled', 'egress[1].source[0]:1->0'), 'unresolved')
        self.assertEqual(disposition('tm_tx_reader', 'egress[1].destination[0]:1->0'), 'unresolved')

    def test_reservation_count_checks_profile_and_retains_reachable_high_bit(self):
        signal = counter('tm_memory_tx_pooled', 'reserve_cells[0][4]:0->1')
        self.assertEqual(coverage_disposition(signal, {'profile': 'small'})[0], 'contract-constrained')
        self.assertEqual(coverage_disposition(signal, {'profile': 'primary'})[0], 'unresolved')
        nearby = counter('tm_memory_tx_pooled', 'reserve_cells[0][1]:0->1')
        self.assertEqual(coverage_disposition(nearby, {'profile': 'small'})[0], 'unresolved')
        config = counter('tm_memory_tx_system', 'port_config[0].bucket.rate[19]:0->1')
        self.assertEqual(coverage_disposition(config, {'profile': 'small', 'stage': 'B'})[0], 'unresolved')

    def test_equivalent_datapath_retains_integration_control_and_parameter_neighbors(self):
        def catalog(stage, prefix, signals):
            records = [counter('tm_tx_serializer', signal, prefix + suffix, page)
                       for signal, suffix, page in signals]
            return dict(parameters=dict(profile='small', latency=2, stage=stage), candidate_revision='rtl',
                        dv_revision='dv', verilator_sha256='tool', uvm_filter='filter',
                        points={record(p): int(stage != 'C') for p in records},
                        unhit=[dict(p, disposition='unresolved') for p in records] if stage == 'C' else [])
        suffix = '.controller.g_tx[*].serializer'
        signals = [('payload[0]:0->1', suffix, 'page1'), ('ready:0->1', suffix, 'page1'),
                   ('payload[1]:0->1', suffix, 'page2'), ('running:0->1', '', 'interface')]
        pooled = catalog('C', POOLED, signals)
        composed = catalog('B', COMPOSED, [*signals[:2], ('payload[1]:0->1', suffix, 'page1'), signals[-1]])
        standalone = catalog('A', STANDALONE, [])
        matches = correspondence(pooled, composed, standalone)
        self.assertEqual([m['credit'] for m in matches], [True, False, False, False])
        self.assertEqual(matches[2]['relation'], 'no-identical-earlier-point')
        self.assertEqual(matches[3]['relation'], 'B-hit')
        composed['parameters']['latency'] = 1
        with self.assertRaises(ValueError):
            correspondence(pooled, composed, standalone)

    def test_family_counts_preserve_directions_bits_and_instances(self):
        points = [counter('tm_tx_slots', 'payload[1][7]:0->1', 'a'),
                  counter('tm_tx_slots', 'payload[2][7]:1->0', 'b')]
        row, = summarize_families(points)
        self.assertEqual((row['count'], row['bits'], row['instances']), (2, [7], ['a', 'b']))
        self.assertEqual(row['directions'], {'0->1': 1, '1->0': 1})
