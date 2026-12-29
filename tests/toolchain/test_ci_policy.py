"""Qualify event requests, complete-diff classification and truthful summaries."""
from pathlib import Path
import json
import os
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'tools'))
from ci_policy import DEDICATED_BRANCH, INGRESS_SPLIT_GATES, complete_paths, paths_between, plan, qualification, request
from ci_dependencies import REGISTRY
from ci_registration import INGRESS_DISPATCH, campaigns, ingress_dispatch_gates
from check_light import syntax, units
import toolchain_cache as cache


class PolicyTests(unittest.TestCase):
    def event(self, action='synchronize', draft=False, labels=()):
        return dict(action=action, pull_request=dict(draft=draft,
                    labels=[dict(name=label) for label in labels],
                    base=dict(sha='a' * 40), head=dict(sha='b' * 40)))

    def test_tiers_and_trigger_precedence(self):
        cases = (
            ('pull_request', self.event(draft=True), ['rtl/tm.sv'], (0, 'normal')),
            ('pull_request', self.event(), ['rtl/tm.sv'], (2, 'normal')),
            ('pull_request', self.event(), ['README.md'], (0, 'normal')),
            ('pull_request', self.event('ready_for_review', True), ['README.md'], (2, 'normal')),
            ('pull_request', self.event(draft=True, labels=['smoke-ci']), [], (1, 'normal')),
            ('pull_request', self.event(draft=True, labels=['smoke-ci', 'affected-ci']), [], (2, 'normal')),
            ('pull_request', self.event(draft=True, labels=['affected-ci', 'full-ci']), [], (3, 'normal')),
            ('pull_request', dict(self.event('labeled', labels=['full-ci']), label={'name': 'bug'}), [], (0, 'normal')),
            ('pull_request', dict(self.event('labeled', labels=['full-ci']), label={'name': 'smoke-ci'}), [], (3, 'normal')),
            ('pull_request', {'action':'synchronize'}, None, (3, 'normal')),
            ('pull_request', self.event(labels=[None]), [], (3, 'normal')),
            ('push', {}, None, (3, 'normal')),
            ('workflow_dispatch', {}, None, (3, 'normal')),
            ('workflow_dispatch', {'inputs': {'ci_tier': 'smoke'}}, None, (1, 'normal')),
            ('workflow_dispatch', {'inputs': {'ci_tier': 'affected'}}, None, (2, 'normal')),
            ('workflow_dispatch', {'inputs': {'memory_tx_native_baseline': '100'}}, None, (2, 'coverage')),
            ('workflow_dispatch', {'inputs': {'memory_tx_native_baseline': '100', 'memory_tx_native_source': '200'}},
             None, (0, 'archive')),
            ('workflow_dispatch', {'inputs': {'memory_tx_native_baseline': '100', 'memory_tx_final_qualification': 'true'}},
             None, (3, 'final')),
        )
        for name, event, paths, expected in cases:
            with self.subTest(name=name, event=event):
                self.assertEqual(request(name, event, paths)[:2], expected)
        event = self.event(draft=True)
        event['pull_request']['head']['ref'] = DEDICATED_BRANCH
        self.assertEqual(request('pull_request', event, None)[:2], (3, 'final'))

    def test_git_uses_complete_base_to_head_not_final_commit(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            def git(*args):
                return subprocess.check_output(['git', *args], cwd=root, text=True).strip()
            git('init', '-q')
            git('config', 'user.name', 'Fixture')
            git('config', 'user.email', 'fixture@example.invalid')
            (root / 'README.md').write_text('base')
            git('add', '.'); git('commit', '-qm', 'base')
            base = git('rev-parse', 'HEAD')
            (root / 'code.py').write_text('pass')
            git('add', '.'); git('commit', '-qm', 'substantive')
            (root / 'README.md').write_text('last commit is prose')
            git('add', '.'); git('commit', '-qm', 'prose')
            event = self.event()
            event['pull_request']['base']['sha'] = base
            event['pull_request']['head']['sha'] = git('rev-parse', 'HEAD')
            paths = complete_paths(event, root)
            self.assertEqual(set(paths), {'README.md', 'code.py'})
            self.assertEqual(request('pull_request', event, paths)[0], 2)

    def test_incomplete_diff_is_never_a_cosmetic_classification(self):
        for data in (b'', b'README.md', b'\xff\0'):
            with patch('ci_policy.subprocess.check_output', side_effect=[b'a' * 40, data]):
                with self.assertRaises(ValueError):
                    complete_paths(self.event(), ROOT)
        with patch('ci_policy.subprocess.check_output', side_effect=subprocess.TimeoutExpired('git', 60)):
            with self.assertRaises(subprocess.TimeoutExpired):
                complete_paths(self.event(), ROOT)

    def results(self, selection):
        needs = {job: {'result': 'success' if requested else 'skipped'}
                 for job, requested in selection['expected'].items()}
        needs['policy']['outputs'] = {'plan': json.dumps(selection)}
        jobs = [{'name': name, 'conclusion': 'success'} for name in selection['matrix']]
        names = {'repository', 'capability', 'block-gates', 'memory-tx-qualification',
                 'ingress-simulation-parts', 'ingress-simulation-scans'}
        physical = [job if job != 'prepare' else 'prepare-toolchain'
                    for job, selected in selection['expected'].items() if selected and job not in names]
        jobs.extend({'name': name, 'conclusion': 'success'} for name in
                    ('repository / repository-contracts', 'repository / python-unit-syntax', *physical))
        return needs, jobs

    def test_summary_validates_exact_matrix_and_reused_success(self):
        selection = plan('push', {}, None, None, ROOT)
        needs, jobs = self.results(selection)
        self.assertTrue(qualification(needs, jobs)[0])
        self.assertEqual(len([name for name in selection['matrix'] if name.startswith('memory-tx-')]), 24)
        for bad in ('cancelled', 'failure', 'skipped', None):
            subset = jobs.copy()
            if bad:
                subset[0] = dict(jobs[0], conclusion=bad)
            else:
                subset.pop(0)
            self.assertFalse(qualification(needs, subset)[0])
        self.assertFalse(qualification(needs, jobs + [jobs[0]])[0])
        self.assertFalse(qualification(needs, jobs + [{'name': 'capability-unexpected', 'conclusion': 'success'}])[0])
        needs['prepare']['result'] = 'failure'
        self.assertFalse(qualification(needs, jobs)[0])

    def test_light_and_smoke_summary_scope(self):
        for tier, inputs in ((0, None), (1, {'ci_tier': 'smoke'})):
            selection = (plan('pull_request', self.event(draft=True), None, None, ROOT) if inputs is None
                         else plan('workflow_dispatch', {'inputs': inputs}, None, None, ROOT))
            needs, jobs = self.results(selection)
            self.assertEqual(selection['tier'], tier)
            self.assertIn('Production qualification unrequested', qualification(needs, jobs)[1])
            self.assertFalse(selection['expected']['memory-tx-qualification'])
        archive = plan('workflow_dispatch', {'inputs': {'memory_tx_native_baseline': '1',
                                                        'memory_tx_native_source': '2'}}, None, None, ROOT)
        self.assertFalse(archive['expected']['prepare'])
        self.assertTrue(archive['expected']['memory-tx-native-review'])
        self.assertFalse(archive['expected']['memory-tx-final-gate'])

    def test_ingress_dispatch_selects_only_registered_group(self):
        all_ingress = set()
        sizes = dict(zip(INGRESS_DISPATCH, (12, 4, 6, 32, 43)))
        normal = plan('workflow_dispatch', {'inputs': {'ci_tier': 'complete'}}, None, None, ROOT)
        registered = {gate for gate in normal['block_gates'] if gate.startswith('ingress-')} | set(normal['ingress_scans'])
        for group, count in sizes.items():
            with self.subTest(group=group):
                event = {'inputs': {'ci_tier': group, 'scheduler_safety': 'partitioned',
                                    'memory_tx_final_qualification': 'false'}}
                selection = plan('workflow_dispatch', event, [REGISTRY], None, ROOT)
                gates = set(selection['block_gates']) | set(selection['ingress_scans'])
                self.assertEqual(len(gates), count)
                self.assertFalse(gates & all_ingress)
                all_ingress.update(gates)
                expected = {'repository', 'policy', 'prepare', 'block-gates'}
                if group == 'ingress-simulation':
                    expected.update(('ingress-simulation-parts', 'ingress-simulation-scans'))
                    self.assertEqual({(part['gate'], part['part']) for part in selection['ingress_parts']},
                                     {(gate, part) for gate in INGRESS_SPLIT_GATES for part in ('first', 'second')})
                self.assertEqual({name for name, enabled in selection['expected'].items() if enabled}, expected)
                self.assertEqual({suite for suite, scope in selection['scopes'].items() if scope['requested']},
                                 {'ingress'})
                if group == 'ingress-formal':
                    self.assertFalse(any(gate.startswith('ingress-formal-mutation-') for gate in gates))
                if group == 'ingress-mutations':
                    self.assertEqual(sum(gate.startswith('ingress-formal-mutation-') for gate in gates), 11)
        self.assertEqual(all_ingress, registered)
        self.assertEqual(normal['tier'], 3)
        self.assertTrue(normal['expected']['ingress-preparation'])
        self.assertTrue(normal['expected']['capability'])
        self.assertTrue(normal['expected']['ingress-simulation-parts'])
        self.assertTrue(normal['expected']['ingress-simulation-scans'])

    def test_tier_three_requires_all_ingress_partitions_and_comparisons(self):
        selection = plan('workflow_dispatch', {'inputs': {'ci_tier': 'complete'}}, None, None, ROOT)
        self.assertEqual(set(selection['ingress_scans']), set(INGRESS_SPLIT_GATES))
        self.assertFalse(set(selection['block_gates']) & set(INGRESS_SPLIT_GATES))
        needs, jobs = self.results(selection)
        self.assertTrue(qualification(needs, jobs)[0])
        for gate in INGRESS_SPLIT_GATES:
            for suffix in ('first', 'second', 'comparison'):
                name = f'block-gate-{gate}-{suffix}'
                with self.subTest(name=name):
                    self.assertIn(name, selection['matrix'])
                    row = next(job for job in jobs if job['name'].removesuffix(' / run') == name)
                    self.assertFalse(qualification(needs, [job for job in jobs if job != row])[0])
                    self.assertFalse(qualification(needs, jobs + [row])[0])
                    failed = [dict(job, conclusion='failure') if job == row else job for job in jobs]
                    self.assertFalse(qualification(needs, failed)[0])

    def test_ingress_archive_requires_only_exact_comparison_jobs(self):
        event = {'inputs': {'ci_tier': 'ingress-simulation', 'ingress_observation_run': '51047671218'}}
        selection = plan('workflow_dispatch', event, None, None, ROOT)
        self.assertEqual(selection['ingress_archive'], '51047671218')
        self.assertFalse(selection['block_gates'])
        self.assertFalse(selection['ingress_parts'])
        self.assertEqual(selection['matrix'], [f'block-gate-{gate}-comparison' for gate in INGRESS_SPLIT_GATES])
        needs, jobs = self.results(selection)
        self.assertTrue(qualification(needs, jobs, selection)[0])
        self.assertFalse(qualification(needs, jobs[1:], selection)[0])
        for choice, source in (('ingress-native', '51047671218'), ('ingress-simulation', '../run')):
            with self.assertRaises(ValueError):
                request('workflow_dispatch', {'inputs': {'ci_tier': choice, 'ingress_observation_run': source}}, None)

        selection = plan('workflow_dispatch', {'inputs': {'ci_tier': 'ingress-simulation',
                                                            'ingress_split_only': 'true'}}, None, None, ROOT)
        self.assertFalse(selection['block_gates'])
        self.assertEqual(len(selection['ingress_parts']), 4)
        self.assertEqual(len(selection['matrix']), 6)
        with self.assertRaises(ValueError):
            request('workflow_dispatch', {'inputs': dict(event['inputs'], ingress_split_only=True)}, None)

    def test_ingress_archive_extension_requires_all_registered_comparisons(self):
        event = {'inputs': {'ci_tier': 'ingress-simulation', 'ingress_observation_run': '51047671218:52014354890'}}
        selection = plan('workflow_dispatch', event, None, None, ROOT)
        self.assertEqual(selection['ingress_archive'], '51047671218:52014354890')
        self.assertFalse(selection['ingress_parts'])
        self.assertFalse(selection['block_gates'])
        self.assertEqual(len(selection['ingress_scans']), 12)
        self.assertEqual(len(selection['matrix']), 12)
        needs, jobs = self.results(selection)
        self.assertTrue(qualification(needs, jobs, selection)[0])
        self.assertFalse(qualification(needs, jobs[:-1], selection)[0])
        with self.assertRaisesRegex(ValueError, 'distinct'):
            request('workflow_dispatch', {'inputs': dict(event['inputs'], ingress_observation_run='1:1')}, None)
        with self.assertRaisesRegex(ValueError, 'distinct'):
            request('workflow_dispatch', {'inputs': dict(event['inputs'], ingress_observation_run='1:2:1')}, None)
        event['inputs']['ingress_observation_run'] = '51047671218:52063249850:52063952350'
        composition = plan('workflow_dispatch', event, None, None, ROOT)
        self.assertEqual(len(composition['ingress_scans']), 8)
        self.assertTrue(all(gate.startswith(('ingress-sim-store-', 'ingress-sim-ram-'))
                            for gate in composition['ingress_scans']))
        self.assertFalse(composition['ingress_parts'])
        self.assertFalse(composition['block_gates'])
        event['inputs']['ingress_observation_run'] += ':52065513363'
        reset = plan('workflow_dispatch', event, None, None, ROOT)
        self.assertEqual(len(reset['ingress_scans']), 12)
        self.assertFalse(reset['ingress_parts'])
        self.assertFalse(reset['block_gates'])
        event['inputs']['ingress_observation_run'] += ':52105487133'
        turnover = plan('workflow_dispatch', event, None, None, ROOT)
        self.assertEqual(turnover['ingress_scans'], reset['ingress_scans'])
        self.assertFalse(turnover['ingress_parts'])
        self.assertFalse(turnover['block_gates'])
        event['inputs']['ingress_observation_run'] += ':52107712492'
        component = plan('workflow_dispatch', event, None, None, ROOT)
        self.assertEqual(len(component['ingress_scans']), 4)
        self.assertTrue(all(gate.startswith(('ingress-sim-pools-', 'ingress-sim-standalone-'))
                            for gate in component['ingress_scans']))
        self.assertFalse(component['ingress_parts'])
        self.assertFalse(component['block_gates'])
        event['inputs']['ingress_observation_run'] += ':52108932155'
        primary = plan('workflow_dispatch', event, None, None, ROOT)
        self.assertEqual(len(primary['ingress_scans']), 6)
        self.assertTrue(all('-primary-' in gate for gate in primary['ingress_scans']))
        self.assertFalse(primary['ingress_parts'])
        self.assertFalse(primary['block_gates'])
        event['inputs']['ingress_observation_run'] = 'small-structural-51047671218:52063249850:52063952350:52065513363:52105487133:52107712492'
        small = plan('workflow_dispatch', event, None, None, ROOT)
        self.assertEqual(small['ingress_archive'], event['inputs']['ingress_observation_run'].removeprefix('small-structural-'))
        self.assertEqual(len(small['ingress_scans']), 6)
        self.assertTrue(all('-small-' in gate for gate in small['ingress_scans']))
        self.assertFalse(small['ingress_parts'])

    def test_ingress_dispatch_rejects_empty_unknown_and_incompatible_requests(self):
        for choice in ('', None, 'ingress-all', 'ingress-simulation,ingress-native'):
            with self.subTest(choice=choice), self.assertRaises(ValueError):
                request('workflow_dispatch', {'inputs': {'ci_tier': choice}}, None)
        for key, value in (('scheduler_safety', 'composed'), ('memory_tx_final_qualification', 'true'),
                           ('memory_tx_native_baseline', '1234'), ('memory_tx_native_source', '1234'),
                           ('pool_candidate_revision', 'a' * 40), ('queue_candidate_revision', 'b' * 40)):
            with self.subTest(key=key), self.assertRaises(ValueError):
                request('workflow_dispatch', {'inputs': {'ci_tier': 'ingress-simulation', key: value}}, None)
        with self.assertRaisesRegex(ValueError, 'Empty or unknown'):
            ingress_dispatch_gates({'ingress': {'gates': []}}, 'ingress-simulation')
        with self.assertRaisesRegex(ValueError, 'No manual ingress group'):
            ingress_dispatch_gates({'ingress': {'gates': ['ingress-new-boundary']}}, 'ingress-simulation')

    def test_native_configuration_selection_is_manual_and_scoped(self):
        inputs = {'ci_tier': 'ingress-native', 'ingress_native_configuration_only': 'true'}
        selection = plan('workflow_dispatch', {'inputs': inputs}, None, None, ROOT)
        self.assertTrue(selection['ingress_native_configuration'])
        self.assertEqual(len(selection['block_gates']), 4)
        self.assertFalse(plan('push', {}, None, None, ROOT)['ingress_native_configuration'])
        with self.assertRaises(ValueError):
            request('workflow_dispatch', {'inputs': dict(inputs, ci_tier='complete')}, None)

    def test_ingress_summary_rechecks_dispatch_and_requires_every_job(self):
        event = {'inputs': {'ci_tier': 'ingress-simulation'}}
        selection = plan('workflow_dispatch', event, None, None, ROOT)
        needs, jobs = self.results(selection)
        ok, message, _ = qualification(needs, jobs, selection)
        self.assertTrue(ok)
        self.assertTrue(message.startswith('PARTIAL:'))
        self.assertIn('Complete production qualification remains open', message)
        self.assertFalse(qualification(needs, jobs)[0])
        for subset in (jobs[1:], [dict(jobs[0], conclusion='failure'), *jobs[1:]],
                       jobs + [jobs[0]], jobs + [{'name': 'block-gate-ingress-unselected / run',
                                                'conclusion': 'success'}]):
            self.assertFalse(qualification(needs, subset, selection)[0])
        for damaged in ('{', json.dumps(dict(selection, route='normal', tier=3)),
                        json.dumps(dict(selection, matrix=selection['matrix'][1:]))):
            needs['policy']['outputs']['plan'] = damaged
            self.assertFalse(qualification(needs, jobs, selection)[0])

    def test_native_archive_uses_registered_native_gate_selection(self):
        inputs = {'ci_tier': 'ingress-native', 'ingress_observation_run': '51048635302:51140730204'}
        selection = plan('workflow_dispatch', {'inputs': inputs}, None, None, ROOT)
        self.assertEqual(selection['ingress_native_archive'], inputs['ingress_observation_run'])
        self.assertEqual(len(selection['block_gates']), 4)
        self.assertTrue(all(gate.startswith('ingress-native-') for gate in selection['block_gates']))
        self.assertFalse(selection['ingress_scans'])
        for choice in ('complete', 'ingress-formal', 'ingress-mutations'):
            with self.assertRaises(ValueError):
                request('workflow_dispatch', {'inputs': dict(inputs, ci_tier=choice)}, None)
        with self.assertRaises(ValueError):
            request('workflow_dispatch', {'inputs': dict(inputs, ingress_native_configuration_only=True)}, None)
        for selection_input in ('credit-pressure', 'directed-witnesses', '51048635302:51140730204:52141227741',
                                '51048635302:51140730204:52141227741:52143018499',
                                '51048635302:51140730204:52141227741:52143018499:52143822248'):
            focused = plan('workflow_dispatch', {'inputs': dict(inputs, ingress_observation_run=selection_input)},
                           None, None, ROOT)
            self.assertEqual(focused['block_gates'], selection['block_gates'])
            self.assertEqual(focused['ingress_native_archive'], selection_input)
        pressure_primary = plan('workflow_dispatch', {'inputs': dict(inputs, ingress_observation_run='credit-pressure-primary')},
                                None, None, ROOT)
        self.assertEqual(pressure_primary['block_gates'], ['ingress-native-primary-1', 'ingress-native-primary-2'])
        threshold = plan('workflow_dispatch', {'inputs': dict(inputs, ingress_observation_run='threshold-pressure')},
                         None, None, ROOT)
        self.assertEqual(threshold['block_gates'], pressure_primary['block_gates'])
        all_archives = plan('workflow_dispatch', {'inputs': dict(inputs, ingress_observation_run=
            '51048635302:51140730204:52141227741:52143018499:52143822248:52293346577')}, None, None, ROOT)
        self.assertEqual(all_archives['block_gates'], selection['block_gates'])
        stage = plan('workflow_dispatch', {'inputs': dict(inputs, ingress_observation_run='stage-pressure')}, None, None, ROOT)
        self.assertEqual(stage['block_gates'], selection['block_gates'])
        self.assertEqual(stage['ingress_native_archive'], 'stage-pressure')
        reserved = plan('workflow_dispatch', {'inputs': dict(inputs, ingress_observation_run='reserved-boundary')},
                        None, None, ROOT)
        self.assertEqual(reserved['block_gates'], ['ingress-native-small-1', 'ingress-native-small-2'])
        controls = plan('workflow_dispatch', {'inputs': dict(inputs, ingress_observation_run='control-directions')},
                        None, None, ROOT)
        self.assertEqual(controls['block_gates'], selection['block_gates'])
        self.assertEqual(controls['ingress_native_archive'], 'control-directions')
        merged_stage = plan('workflow_dispatch', {'inputs': dict(inputs, ingress_observation_run=
            '51048635302:51140730204:52141227741:52143018499:52143822248:52293346577:52300000000')}, None, None, ROOT)
        self.assertEqual(merged_stage['block_gates'], selection['block_gates'])
        with self.assertRaisesRegex(ValueError, 'distinct'):
            request('workflow_dispatch', {'inputs': dict(inputs, ingress_observation_run='1:2:1')}, None)

    def test_scoped_directed_ingress_selection_uses_every_configuration(self):
        event = {'inputs': {'ci_tier': 'ingress-simulation', 'ingress_observation_run': 'directed'}}
        selection = plan('workflow_dispatch', event, None, None, ROOT)
        self.assertTrue(selection['ingress_directed_only'])
        self.assertFalse(selection['ingress_parts'])
        self.assertFalse(selection['ingress_scans'])
        self.assertEqual(len(selection['block_gates']), 12)

        for focus in ('reset-pending-grant', 'disposition-order', 'admission-boundaries', 'staging-geometry'):
            event['inputs']['ingress_observation_run'] = focus
            focused = plan('workflow_dispatch', event, None, None, ROOT)
            self.assertTrue(focused['ingress_directed_only'])
            self.assertEqual(focused['block_gates'], selection['block_gates'])
            self.assertFalse(focused['ingress_scans'])

        event['inputs']['ingress_observation_run'] = 'standalone-lifetime'
        standalone = plan('workflow_dispatch', event, None, None, ROOT)
        self.assertTrue(standalone['ingress_directed_only'])
        self.assertEqual(set(standalone['block_gates']), {'ingress-sim-standalone-primary-0',
                                                          'ingress-sim-standalone-small-0'})

        event['inputs']['ingress_observation_run'] = 'composition'
        selection = plan('workflow_dispatch', event, None, None, ROOT)
        self.assertTrue(selection['ingress_directed_only'])
        self.assertEqual(set(selection['block_gates']), {
            f'ingress-sim-{boundary}-{profile}-{latency}'
            for boundary in ('ram', 'store') for profile in ('primary', 'small') for latency in (1, 2)
        })
        event['inputs']['ingress_observation_run'] = 'admission-boundaries-composed'
        self.assertEqual(plan('workflow_dispatch', event, None, None, ROOT)['block_gates'], selection['block_gates'])
        event['inputs']['ingress_observation_run'] = 'component-composition'
        selection = plan('workflow_dispatch', event, None, None, ROOT)
        self.assertEqual(set(selection['block_gates']), {
            f'ingress-sim-{boundary}-{profile}-0'
            for boundary in ('standalone', 'pools') for profile in ('primary', 'small')
        })
        event['inputs']['ingress_observation_run'] = 'status-double-completion'
        selection = plan('workflow_dispatch', event, None, None, ROOT)
        self.assertEqual(set(selection['block_gates']), {
            'ingress-sim-standalone-primary-0', 'ingress-sim-pools-primary-0',
            'ingress-sim-store-primary-1', 'ingress-sim-store-primary-2',
            'ingress-sim-ram-primary-1', 'ingress-sim-ram-primary-2',
        })
        event['inputs']['ingress_observation_run'] = 'abort-cell-reuse'
        selection = plan('workflow_dispatch', event, None, None, ROOT)
        self.assertTrue(selection['ingress_directed_only'])
        self.assertFalse(selection['ingress_scans'])
        self.assertEqual(len(selection['block_gates']), 10)
        self.assertTrue(all('standalone' not in gate for gate in selection['block_gates']))
        event['inputs']['ingress_observation_run'] = 'reset-transport-reuse'
        selection = plan('workflow_dispatch', event, None, None, ROOT)
        self.assertTrue(selection['ingress_directed_only'])
        self.assertFalse(selection['ingress_scans'])
        self.assertEqual(set(selection['block_gates']), {
            f'ingress-sim-{boundary}-{profile}-{latency}'
            for boundary in ('ram', 'store') for profile in ('primary', 'small') for latency in (1, 2)
        })

    def test_scoped_mutation_replay_preserves_registered_closeout_gates(self):
        inputs = {'ci_tier': 'ingress-mutations', 'ingress_observation_run': 'closeout'}
        selection = plan('workflow_dispatch', {'inputs': inputs}, None, None, ROOT)
        self.assertEqual(set(selection['block_gates']), {
            'ingress-mutation-wrong-reservation-count', 'ingress-mutation-missing-cleanup-grant',
            'ingress-formal-mutation-descriptor-count',
        })
        inputs['ingress_observation_run'] = 'tx-due'
        selection = plan('workflow_dispatch', {'inputs': inputs}, None, None, ROOT)
        self.assertEqual(selection['block_gates'], ['ingress-formal-mutation-tx-due-slot'])
        inputs['ingress_observation_run'] = 'cleanup-deadline'
        selection = plan('workflow_dispatch', {'inputs': inputs}, None, None, ROOT)
        self.assertEqual(selection['block_gates'], ['ingress-formal-mutation-cleanup-deadline'])
        inputs['ingress_observation_run'] = 'descriptor-reuse'
        selection = plan('workflow_dispatch', {'inputs': inputs}, None, None, ROOT)
        self.assertEqual(selection['block_gates'], ['ingress-mutation-admission-reuses-cleanup-descriptor'])
        inputs['ingress_observation_run'] = 'descriptor-release'
        selection = plan('workflow_dispatch', {'inputs': inputs}, None, None, ROOT)
        self.assertEqual(selection['block_gates'], ['ingress-formal-mutation-descriptor-release'])
        inputs['ingress_observation_run'] = 'full-stage-discard'
        selection = plan('workflow_dispatch', {'inputs': inputs}, None, None, ROOT)
        self.assertEqual(selection['block_gates'], ['ingress-formal-mutation-full-stage-discard'])

    def test_configured_tx_scope_uses_only_the_four_registered_tx_shards(self):
        inputs = {'ci_tier': 'ingress-formal', 'ingress_observation_run': 'tx-configured'}
        selection = plan('workflow_dispatch', {'inputs': inputs}, None, None, ROOT)
        self.assertEqual(set(selection['block_gates']), {
            f'ingress-formal-tx-{profile}-{latency}' for profile in ('primary', 'small') for latency in (1, 2)
        })
        self.assertEqual(selection['ingress_formal_focus'], 'tx-configured')
        inputs['ingress_observation_run'] = 'small-status-pressure'
        selection = plan('workflow_dispatch', {'inputs': inputs}, None, None, ROOT)
        self.assertEqual(set(selection['block_gates']), {'ingress-formal-control-small-1',
                                                        'ingress-formal-control-small-2'})
        inputs['ingress_observation_run'] = 'physical-mark'
        selection = plan('workflow_dispatch', {'inputs': inputs}, None, None, ROOT)
        self.assertEqual(set(selection['block_gates']), {
            f'ingress-formal-cleanupmark-{profile}-{latency}' for profile in ('primary', 'small') for latency in (1, 2)
        })
        self.assertEqual(selection['ingress_formal_focus'], 'physical-mark')
        inputs['ingress_observation_run'] = 'physical-empty-mark-witness'
        selection = plan('workflow_dispatch', {'inputs': inputs}, None, None, ROOT)
        self.assertEqual(selection['block_gates'], ['ingress-formal-cleanupmark-primary-1',
                                                    'ingress-formal-cleanupmark-primary-2'])
        inputs['ingress_observation_run'] = 'tx-witness'
        selection = plan('workflow_dispatch', {'inputs': inputs}, None, None, ROOT)
        self.assertEqual(set(selection['block_gates']), {'ingress-formal-tx-primary-1', 'ingress-formal-tx-primary-2'})
        self.assertEqual(selection['ingress_formal_focus'], 'tx-witness')
        inputs['ingress_observation_run'] = 'tx-output-safety'
        selection = plan('workflow_dispatch', {'inputs': inputs}, None, None, ROOT)
        self.assertEqual(set(selection['block_gates']), {
            f'ingress-formal-tx-{profile}-{latency}' for profile in ('primary', 'small') for latency in (1, 2)
        })

    def test_formal_partitions_use_only_their_registered_shards(self):
        for focus, group in (('cell-pool-population', 'allocate'), ('ingress-descriptor-handoff', 'descriptor'),
                             ('admission-masks', 'prefix'), ('tx-read-owner-handoff', 'tx'),
                             ('stage-service', 'control'), ('reserved-credit', 'credit'),
                             ('admission-supply', 'prefix'), ('admission-comparator', 'prefix'), ('tx-premises', 'tx')):
            inputs = {'ci_tier': 'ingress-formal', 'ingress_observation_run': focus}
            selection = plan('workflow_dispatch', {'inputs': inputs}, None, None, ROOT)
            self.assertEqual(set(selection['block_gates']), {
                f'ingress-formal-{group}-{profile}-{latency}' for profile in ('primary', 'small') for latency in (1, 2)
            })
            self.assertEqual(selection['ingress_formal_focus'], focus)
        focus = {'ci_tier': 'ingress-formal', 'ingress_observation_run': 'reserved-projection'}
        projection = plan('workflow_dispatch', {'inputs': focus}, None, None, ROOT)
        self.assertEqual(set(projection['block_gates']), {'ingress-formal-credit-primary-1',
                                                          'ingress-formal-credit-primary-2'})
        self.assertEqual(projection['ingress_formal_focus'], 'reserved-projection')
        focus['ingress_observation_run'] = 'descriptor-population-primary'
        population = plan('workflow_dispatch', {'inputs': focus}, None, None, ROOT)
        self.assertEqual(set(population['block_gates']), {'ingress-formal-allocate-primary-1',
                                                          'ingress-formal-allocate-primary-2'})

    def test_shaping_focus_skips_unchanged_performance_workloads(self):
        inputs = {'ci_tier': 'ingress-performance', 'ingress_observation_run': 'shaping'}
        selection = plan('workflow_dispatch', {'inputs': inputs}, None, None, ROOT)
        self.assertEqual(selection['block_gates'], ['ingress-supplemental-primary-1', 'ingress-supplemental-primary-2'])

    def test_impact_from_complete_git_diff(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            def git(*args):
                return subprocess.check_output(['git', *args], cwd=root, text=True, stderr=subprocess.PIPE).strip()
            def write(path, text):
                file = root / path
                file.parent.mkdir(parents=True, exist_ok=True)
                file.write_text(text)
            git('init', '-q')
            git('config', 'user.name', 'Fixture')
            git('config', 'user.email', 'fixture@example.invalid')
            registry = json.loads((ROOT / REGISTRY).read_text())
            for block, record in campaigns(registry).items():
                record.pop('projection', None)
                record['manifests'] = [block] if block in ('pools', 'queues', 'scheduler', 'memory') else []
                if record['manifests']:
                    write(f'rtl/{block}.sv', '`include "shared.svh"\n')
                    write(f'verification/sources/{block}.json', json.dumps(dict(sources=[f'rtl/{block}.sv'],
                                 headers=['rtl/include/shared.svh','rtl/include/leaf.svh'], include_dirs=['rtl/include'])))
            write('rtl/include/shared.svh', '`include "leaf.svh"\n')
            write('rtl/include/leaf.svh', '// baseline\n')
            write(REGISTRY, json.dumps(registry))
            git('add', '.')
            git('commit', '-qm', 'Baseline')
            base = git('rev-parse', 'HEAD')
            cases = (
                ('rtl/pools.sv', {'pools', 'pools-designer', 'ingress', 'datapath'}, 2),
                ('rtl/queues.sv', {'queues', 'queues-designer', 'ingress', 'datapath'}, 2),
                ('rtl/scheduler.sv', {'scheduler', 'scheduler-designer', 'ingress', 'datapath'}, 2),
                ('rtl/memory.sv', {'memory', 'memory-designer', 'ingress', 'datapath'}, 2),
                ('rtl/multi_egress/tm_ingress.sv', {'ingress', 'datapath'}, 2),
                ('rtl/multi_egress/tm_packet_datapath.sv', {'datapath'}, 2),
                ('rtl/unused.sv', set(), 2),
                ('dv/designer/scheduler_park_witness.py', {'scheduler-designer'}, 2),
                ('docs/results/multi-egress-scheduler.md', set(), 2),
                ('docs/spec/ingress.md', {'ingress','datapath'}, 2),
                ('rtl/include/leaf.svh', {'pools','queues','scheduler','memory',
                                         'pools-designer','queues-designer','scheduler-designer','memory-designer','ingress','datapath'}, 2),
                ('shared.svh', set(campaigns(registry)) - {'blind-study'}, 3),
                ('tools/setup.sh', set(campaigns(registry)) - {'blind-study'}, 3),
                ('.github/workflows/toolchain.yml', set(campaigns(registry)) - {'blind-study'}, 3),
            )
            for filename, expected, tier in cases:
                with self.subTest(filename=filename):
                    git('switch', '--detach', base)
                    write(filename, '// change\n')
                    git('add', '.')
                    git('commit', '-qm', 'One change')
                    head = git('rev-parse', 'HEAD')
                    event = self.event()
                    event['pull_request']['base']['sha'] = base
                    selected = plan('pull_request', event, paths_between(root, base, head), (base, head), root)
                    self.assertEqual(selected['tier'], tier)
                    self.assertEqual({suite for suite, row in selected['scopes'].items() if row['requested']}, expected)
            git('switch', '--detach', base)
            git('mv', 'rtl/pools.sv', 'rtl/renamed.sv')
            git('commit', '-qm', 'Rename required source')
            head = git('rev-parse', 'HEAD')
            changed = paths_between(root, base, head)
            self.assertEqual(set(changed), {'rtl/pools.sv', 'rtl/renamed.sv'})
            self.assertEqual(plan('pull_request', event, changed, (base, head), root)['tier'], 3)
            self.assertEqual(plan('pull_request', self.event(), None, None, root)['tier'], 3)

    def test_workflow_reuses_original_handoff_and_cleans_only_after_validated_success(self):
        workflow = (ROOT / '.github/workflows/toolchain.yml').read_text()
        cleanup = workflow.split('  cleanup-handoff:\n')[1].split('  full-ci-summary:')[0]
        self.assertIn("needs.full-ci-summary.result == 'success'", cleanup)
        self.assertIn('--artifact-name "${{ needs.prepare.outputs.artifact }}"', cleanup)
        self.assertIn('artifact: ${{ steps.handoff-identity.outputs.name }}', workflow)
        self.assertNotIn('pull_request_target', workflow)
        self.assertIn('smoke-ci","affected-ci","full-ci', workflow)
        for job in ('capability', 'block-gates'):
            self.assertIn('      artifact: ${{ needs.prepare.outputs.artifact }}',
                          workflow.split(f'  {job}:\n')[1])
        for line in workflow.splitlines():
            if 'python3 tools/memory_tx_identity.py' in line:
                self.assertIn('--main refs/remotes/origin/main', line)

    def test_scheduler_acquisition_permits_isolated_offline_worktree(self):
        workflow = (ROOT / '.github/workflows/hardware-job.yml').read_text()
        source = workflow.split('      - name: Acquire complete scheduler history')[1]
        source = source.split('        run: |\n', 1)[1].split('      - name:', 1)[0]
        script = '\n'.join(line[10:] for line in source.splitlines())
        with tempfile.TemporaryDirectory() as temp:
            source = Path(temp) / 'source.git'
            target = Path(temp) / 'target'
            source.mkdir()
            target.mkdir()
            def git(root, *args):
                return subprocess.check_output(['git', *args], cwd=root, text=True, stderr=subprocess.PIPE).strip()
            git(source, 'init', '-q', '-b', 'main')
            git(source, 'config', 'user.name', 'Fixture')
            git(source, 'config', 'user.email', 'fixture@example.invalid')
            for path in ('Makefile', '.github/actions/native-prerequisites/action.yml',
                         'rtl/public.sv', 'dv/designer/private.sv'):
                file = source / path
                file.parent.mkdir(parents=True, exist_ok=True)
                file.write_text(path)
            git(source, 'add', '.')
            git(source, 'commit', '-qm', 'Source fixture')
            head = git(source, 'rev-parse', 'HEAD')
            result = subprocess.run(['bash', '-c', script], cwd=target, capture_output=True, text=True,
                                    env={**os.environ, 'CHECKOUT_TOKEN':'fixture', 'GITHUB_SHA':head,
                                         'GITHUB_SERVER_URL':f'file://{temp}', 'GITHUB_REPOSITORY':'source'})
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertTrue((target/'Makefile').is_file())
            self.assertTrue((target/'.github/actions/native-prerequisites/action.yml').is_file())
            self.assertFalse((target/'rtl').exists())
            source.rename(Path(temp)/'unavailable')
            qualification = target/'qualify'
            git(target, 'worktree', 'add', '--quiet', '--no-checkout', '--detach', str(qualification), head)
            git(qualification, 'sparse-checkout', 'set', '--no-cone', '/*', '!/dv/designer/')
            git(qualification, 'restore', '--source=HEAD', '--staged', '--worktree', '.')
            git(qualification, 'sparse-checkout', 'reapply')
            self.assertTrue((qualification/'rtl/public.sv').is_file())
            self.assertFalse((qualification/'dv/designer').exists())

    def test_light_rejects_missing_and_empty_selections(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            for target in (root / 'missing', root):
                with self.assertRaisesRegex(ValueError, 'selection'):
                    units(target)
            for paths in (b'', b'missing.py\0'):
                with patch('check_light.subprocess.check_output', return_value=paths):
                    with self.assertRaises((ValueError, OSError)):
                        syntax(root)

    def test_missing_install_is_actionable_and_never_calls_doctor(self):
        with tempfile.TemporaryDirectory() as directory, patch.object(cache, 'checked_step') as step:
            with self.assertRaisesRegex(ValueError, 'receive and unpack the producer handoff'):
                cache.validate({}, Path(directory))
            step.assert_not_called()


if __name__ == '__main__':
    unittest.main()
