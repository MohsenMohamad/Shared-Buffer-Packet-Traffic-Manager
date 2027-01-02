"""Guard CI concurrency, handoff lifetime and the producer/consumer boundary."""
from pathlib import Path
import re
import unittest
from unittest.mock import patch
import sys

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools"))
from cleanup_toolchain_artifact import cleanup, producer_attempt


class WorkflowTests(unittest.TestCase):
    def setUp(self):
        self.workflow = (ROOT / '.github/workflows/toolchain.yml').read_text()
        section = self.workflow.split('\njobs:\n', 1)[1]
        self.jobs = dict(re.findall(
            r'^  ([a-z][\w-]*):\n(.*?)(?=^  [a-z][\w-]*:\n|\Z)', section, re.M | re.S))

    def test_prs_share_a_group_but_every_main_manual_run_and_attempt_is_independent(self):
        group = re.search(r'^  group: (.+)$', self.workflow, re.M).group(1)
        # Irrelevant labels get a unique prefix and cannot supersede active CI.
        labels, group = group.split('}}ci-', 1)
        for label in ('smoke-ci', 'affected-ci', 'full-ci'):
            self.assertIn(f'"{label}"', labels)
        self.assertIn("format('label-{0}-', github.run_id)", labels)
        group = 'ci-' + group
        # Read the formats from the actual expression. A shared ref-based group
        # or different argument list fails this contract, not just sample cases.
        match = re.fullmatch(
            r"ci-\$\{\{ github.event_name == 'pull_request' && "
            r"format\('([^']+)', github.event.pull_request.number\) \|\| "
            r"format\('([^']+)', github.run_id, github.run_attempt\) \}\}", group)
        self.assertIsNotNone(match)
        pr_format, run_format = match.groups()
        def key(event, run_id, attempt=1, pr=6):
            return 'ci-' + (pr_format.format(pr) if event == 'pull_request'
                            else run_format.format(run_id, attempt))
        self.assertEqual(key('pull_request', 100), key('pull_request', 101))
        self.assertNotEqual(key('pull_request', 100), key('pull_request', 101, pr=7))
        # Three main runs cover active + older pending + newly queued work.
        independent = [key('push', run_id) for run_id in (100, 101, 102)]
        independent += [key('workflow_dispatch', run_id) for run_id in (103, 104)]
        independent += [key('push', 100, attempt=2)]
        self.assertEqual(len(independent), len(set(independent)))
        self.assertRegex(self.workflow,
                         r"cancel-in-progress: \$\{\{ github.event_name == 'pull_request' \}\}")

    def test_cleanup_requires_summary_success_and_uses_original_attempt(self):
        consumers = {name for name, body in self.jobs.items()
                     if 'needs.prepare.outputs.artifact' in body and name != 'cleanup-handoff'}
        self.assertEqual(consumers, {'capability', 'block-gates', 'pool-preparation', 'queue-qualification',
                                     'memory-tx-qualification', 'ingress-preparation',
                                     'ingress-simulation-parts', 'ingress-simulation-scans'})
        summary = self.jobs['full-ci-summary']
        dependencies = re.search(r'^    needs: \[([^]]+)\]$', summary, re.M).group(1)
        self.assertTrue(consumers <= set(dependencies.split(', ')))
        job = self.jobs['cleanup-handoff']
        self.assertIn("needs.full-ci-summary.result == 'success'", job)
        self.assertIn('needs.prepare.outputs.artifact-id', job)
        self.assertIn('--artifact-name "${{ needs.prepare.outputs.artifact }}"', job)
        self.assertEqual(len(re.findall(r'^\s+actions: write$', self.workflow, re.M)), 1)
        name_from_original_producer = 'toolchain-101-1'
        self.assertEqual(producer_attempt('101', name_from_original_producer), '1')
        self.assertEqual(producer_attempt('102', name_from_original_producer), '')
        self.assertEqual(producer_attempt('101', ''), '')
        metadata = {'id': 55, 'name': name_from_original_producer, 'workflow_run': {'id': 101}}
        with patch('cleanup_toolchain_artifact.api_request', return_value=metadata) as api:
            self.assertEqual(cleanup('org/repo', '101', '2', '55', 'test')['status'], 'retention-fallback')
            self.assertEqual([c.args[0] for c in api.call_args_list], ['GET'])
            api.reset_mock()
            self.assertEqual(cleanup('org/repo', '101', '1', '55', 'test')['status'], 'deleted')
            self.assertEqual([c.args[0] for c in api.call_args_list], ['GET', 'DELETE'])

    def test_only_handoff_retention_is_shortened_and_cancellation_fallback_is_announced(self):
        prepare = self.jobs['prepare']
        handoff = re.search(r'      - name: Transfer prepared installation\n(.*?)'
                            r'(?=      - name:|\Z)', prepare, re.S).group(1)
        self.assertIn('id: handoff', handoff)
        self.assertIn('retention-days: 1\n', handoff)
        self.assertIn('steps.handoff.outputs.artifact-id', prepare)
        self.assertLess(prepare.index('Record handoff retention fallback'),
                        prepare.index('Transfer prepared installation'))
        self.assertIn('retention-days: 14', prepare)
        replay = self.jobs['pool-preparation']
        self.assertIn('retention-days: 14', replay)
        self.assertIn('run: make multi-egress-pools-preparation JOBS=2', replay)
        self.assertIn('path: .build/runs/', replay)

    def test_each_consumer_runs_current_validation_and_cannot_build_on_a_miss(self):
        hardware = (ROOT / '.github/workflows/hardware-job.yml').read_text()
        for name in ('capability', 'block-gates'):
            self.assertIn('uses: ./.github/workflows/hardware-job.yml', self.jobs[name])
        bodies = [hardware, *(self.jobs[name] for name in ('pool-preparation',
                                                          'queue-qualification', 'memory-tx-qualification'))]
        for body in bodies:
            self.assertIn('python3 tools/toolchain_cache.py validate', body)
            self.assertIn('tar --zstd -xpf', body)
            self.assertIn('run-id: ${{ github.run_id }}', body)
            self.assertNotIn('make setup', body)
            self.assertNotIn('toolchain_cache.py prepare', body)

    def test_ingress_consumer_builds_from_the_reviewed_projection(self):
        body = self.jobs['ingress-preparation']
        self.assertIn('make multi-egress-ingress-preparation', body)
        self.assertIn('path: |', body)
        self.assertIn('.build/tm18-projections/', body)
        self.assertNotIn('make setup', body)
        self.assertNotIn('toolchain_cache.py prepare', body)

    def test_ingress_collection_uses_existing_matrix_and_full_gate_stays_strict(self):
        hardware = (ROOT / '.github/workflows/hardware-job.yml').read_text()
        block = self.jobs['block-gates']
        self.assertIn("ingress-collection: ${{ needs.policy.outputs.ingress_collection == 'true' }}", block)
        self.assertNotIn('ingress-collection', self.jobs['capability'])
        simulation = hardware.split('id: campaign-ingress-simulation', 1)[1].split('      - name:', 1)[0]
        self.assertIn('coverage=--functional-comparison', simulation)
        self.assertIn('coverage=--functional-collection', simulation)
        self.assertIn('coverage="--simulation-part $INGRESS_PART"', simulation)
        self.assertIn('coverage="--functional-archive ', simulation)
        self.assertIn('--require-archive-coverage', simulation)
        self.assertIn("ingress-require-coverage: ${{ needs.policy.outputs.ingress_partial == 'false' }}",
                      self.jobs['ingress-simulation-scans'])
        self.assertEqual(simulation.count('make multi-egress-ingress-candidate'), 1)

    def test_scoped_dispatch_publishes_a_distinct_check_context(self):
        self.assertIn("name: ${{ needs.policy.outputs.ingress_partial == 'true' && "
                      "'partial-ingress-summary' || 'full-ci-summary' }}", self.jobs['full-ci-summary'])
        self.assertIn('ingress_partial: ${{ steps.decision.outputs.ingress_partial }}', self.jobs['policy'])

    def test_exact_restore_is_identified_and_save_requires_success(self):
        prepare = self.jobs['prepare']
        self.assertIn('--restored-key', prepare)
        self.assertIn('steps.cache.outputs.cache-matched-key', prepare)
        save = re.search(r'      - name: Save only a complete validated installation\n(.*?)'
                         r'(?=      - name:|\Z)', prepare, re.S).group(1)
        self.assertIn("success() && steps.cache.outputs.cache-hit != 'true'", save)
        setup = re.search(r'      - name: Validate restored installation or build once on a cold miss\n'
                          r'(.*?)(?=      - name:|\Z)', prepare, re.S).group(1)
        self.assertNotIn('continue-on-error', setup)


if __name__ == '__main__':
    unittest.main()
