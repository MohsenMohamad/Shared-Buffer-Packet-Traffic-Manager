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
from ci_policy import DEDICATED_BRANCH, complete_paths, paths_between, plan, qualification, request
from ci_dependencies import REGISTRY
from ci_registration import campaigns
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
        names = {'repository', 'capability', 'block-gates', 'memory-tx-qualification'}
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

    def test_full_summary_requires_every_ingress_designer_configuration(self):
        selection = plan('push', {}, None, None, ROOT)
        needs, jobs = self.results(selection)
        expected = {
            f'block-gate-designer-rx-{profile}-{latency}'
            for profile in ('primary', 'small') for latency in (1, 2)
        }
        self.assertEqual({name for name in selection['matrix'] if 'designer-rx-' in name}, expected)
        self.assertTrue(selection['expected']['ingress-preparation'])
        self.assertTrue(qualification(needs, jobs)[0])
        for omitted in expected:
            with self.subTest(omitted=omitted):
                self.assertFalse(qualification(needs, [job for job in jobs if job['name'] != omitted])[0])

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
                ('rtl/pools.sv', {'pools', 'pools-designer', 'datapath', 'ingress-designer'}, 2),
                ('rtl/queues.sv', {'queues', 'queues-designer', 'datapath', 'ingress-designer'}, 2),
                ('rtl/scheduler.sv', {'scheduler', 'scheduler-designer', 'datapath', 'ingress-designer'}, 2),
                ('rtl/memory.sv', {'memory', 'memory-designer', 'datapath', 'ingress-designer'}, 2),
                ('rtl/multi_egress/tm_ingress.sv', {'ingress', 'datapath', 'ingress-designer'}, 2),
                ('rtl/multi_egress/tm_packet_datapath.sv', {'datapath', 'ingress-designer'}, 2),
                ('dv/designer/ingress_smoke.py', {'ingress', 'ingress-designer', 'datapath'}, 2),
                ('dv/designer/memory_tx_sources.py', {'memory-designer', 'ingress-designer'}, 2),
                ('rtl/unused.sv', set(), 2),
                ('dv/designer/scheduler_park_witness.py', {'scheduler-designer'}, 2),
                ('docs/results/multi-egress-scheduler.md', set(), 2),
                ('docs/spec/ingress.md', {'ingress', 'datapath', 'ingress-designer'}, 2),
                ('rtl/include/leaf.svh', {'pools','queues','scheduler','memory',
                                         'pools-designer','queues-designer','scheduler-designer','memory-designer','datapath','ingress-designer'}, 2),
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
                    if 'ingress-designer' in expected:
                        ingress = registry['ingress-designer']
                        self.assertLessEqual(set(ingress['gates']), set(selected['block_gates']))
                        smoke = self.event(draft=True, labels=['smoke-ci'])
                        smoke['pull_request']['base']['sha'] = base
                        smoke_plan = plan('pull_request', smoke, [filename], (base, head), root)
                        self.assertEqual(smoke_plan['tier'], 1)
                        self.assertIn('smoke-ingress', smoke_plan['capability'])
                        self.assertFalse(smoke_plan['block_gates'])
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
