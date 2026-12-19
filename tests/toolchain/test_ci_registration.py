"""Exercise the registration boundary without a native build or hosted runner."""
import json
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / 'tools'))
from check_ci_registration import check
from ci_dependencies import REGISTRY
from ci_policy import plan, qualification
from ci_registration import parse


class RegistrationTests(unittest.TestCase):
    def setUp(self):
        self.temp = TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.registry = {
            'fixture': {'class': 'hosted', 'paths': ['rtl/base.sv'], 'manifests': [],
                        'smoke': [], 'gates': ['base-check'], 'jobs': ['base-job'], 'targets': ['base']},
            'integration': {'class': 'integration', 'paths': ['rtl/'], 'manifests': [],
                            'integrates': ['fixture'], 'gates': [], 'jobs': [], 'smoke': []},
            '_execution': {
                'capability': [], 'smoke': [], 'local_targets': ['lint'],
                'workflows': {'toolchain.yml': {
                    'policy': {'class': 'administration'},
                    'prepare': {'class': 'toolchain'},
                    'block-gates': {'class': 'executor', 'matrix': {
                        'gate': '${{ fromJSON(needs.policy.outputs.block_gates) }}'}},
                    'full-ci-summary': {'class': 'administration'},
                 }, 'hardware-job.yml': {'run': {'class': 'executor'}}},
            },
        }
        self.workflow_path = '.github/workflows/toolchain.yml'
        self.workflow = '''jobs:
  policy:
    outputs:
      block_gates: ${{ steps.select.outputs.block_gates }}
    steps: [{id: select, run: 'true'}]
  prepare:
    steps: [{run: 'true'}]
  block-gates:
    needs: [policy, prepare]
    if: ${{ needs.policy.outputs.block_gates != '' && needs.policy.outputs.block_gates != '[]' }}
    name: block-gate-${{ matrix.gate }}
    strategy:
      matrix:
        gate: ${{ fromJSON(needs.policy.outputs.block_gates) }}
    uses: ./.github/workflows/hardware-job.yml
    with:
      gate: ${{ matrix.gate }}
  full-ci-summary:
    needs: [base-job, block-gates]
    steps: [{run: 'true'}]
'''
        self.workflow += self.job('base-job')
        self.write(self.workflow_path, self.workflow)
        self.write('.github/workflows/hardware-job.yml', self.executor('base-check'))
        self.write('rtl/base.sv', '// public fixture\n')
        self.write('Makefile', 'base lint:\n\ttrue\n_internal:\n\ttrue\n')
        self.write('tools/run.py', 'gates = dict()\n')
        self.save()
        self.git('init', '-q')
        self.git('config', 'user.name', 'CI registration fixture')
        self.git('config', 'user.email', 'ci@example.invalid')
        self.git('add', '.')
        self.git('commit', '-qm', 'Registered base')
        self.base = self.git('rev-parse', 'HEAD')

    def git(self, *args):
        return subprocess.check_output(['git', *args], cwd=self.root, text=True).strip()

    def write(self, name, value):
        path = self.root / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(value)

    def save(self):
        self.write(REGISTRY, json.dumps(self.registry))

    def job(self, name):
        return f"""  {name}:
    needs: [policy, prepare]
    if: ${{{{ contains(fromJSON(needs.policy.outputs.jobs || '[]'), '{name}') }}}}
    steps: [{{run: 'make base'}}]
"""

    def executor(self, gate):
        return f"""jobs:
  run:
    steps:
      - id: campaign-base
        if: ${{{{ inputs.gate == '{gate}' }}}}
        run: make base
"""

    def test_unregistered_job_fails(self):
        self.write(self.workflow_path, self.workflow + self.job('unregistered'))
        with self.assertRaisesRegex(ValueError, 'unregistered.*unregistered'):
            check(self.root, self.base)

    def test_unregistered_matrix_entry_fails(self):
        self.write('.github/workflows/hardware-job.yml', self.executor('extra-check'))
        with self.assertRaisesRegex(ValueError, 'unregistered.*extra-check'):
            check(self.root, self.base)
        self.write('.github/workflows/hardware-job.yml', self.executor('base-check'))
        self.write(self.workflow_path, self.workflow.replace("    steps: [{run: 'make base'}]",
                   "    strategy: {matrix: {profile: [small, primary]}}\n    steps: [{run: 'make base'}]"))
        with self.assertRaisesRegex(ValueError, 'unregistered or stale matrix'):
            check(self.root, self.base)

    def test_stale_target_and_invalid_dependency_fail(self):
        self.registry['fixture']['targets'].append('missing')
        self.save()
        with self.assertRaisesRegex(ValueError, 'stale.*missing'):
            check(self.root)
        self.registry['fixture']['targets'].pop()
        self.registry['integration']['integrates'].append('unknown')
        self.save()
        with self.assertRaisesRegex(ValueError, 'Unknown campaign dependency'):
            check(self.root)

    def test_removed_mandatory_integration_and_jobs_fail(self):
        self.registry['fixture']['jobs'].clear()
        self.registry['_execution']['migrations'] = {'fixture/jobs/base-job': 'docs/decisions/fake.md'}
        self.write('docs/decisions/fake.md', '# Proposed migration\n')
        self.save()
        with self.assertRaisesRegex(ValueError, 'Cannot remove.*base-job'):
            check(self.root, self.base)
        self.registry['fixture']['jobs'].append('base-job')
        self.registry['integration']['integrates'] = ['integration']
        self.save()
        with self.assertRaisesRegex(ValueError, 'Cyclic campaign dependency|Cannot remove'):
            check(self.root, self.base)

    def test_hidden_or_optional_job_fails(self):
        for altered in (self.workflow.replace('needs: [base-job, block-gates]', 'needs: [policy]'),
                        self.workflow.replace("contains(fromJSON(needs.policy.outputs.jobs || '[]'), 'base-job')", 'false'),
                        self.workflow.replace("    steps: [{run: 'make base'}]", "    continue-on-error: true\n    steps: [{run: 'make base'}]"),
                        self.workflow.replace("needs.policy.outputs.block_gates != '[]'", 'false')):
            self.write(self.workflow_path, altered)
            with self.assertRaisesRegex(ValueError, 'missing from full-ci-summary|required policy|Optional execution'):
                check(self.root, self.base)

    def test_new_campaign_is_required_on_introducing_pr(self):
        self.registry['new-suite'] = {'class':'hosted', 'paths':['rtl/new.sv'], 'manifests':[],
                                     'targets':['new'], 'gates':['new-check'], 'smoke':[], 'jobs':['new-job']}
        self.write('rtl/new.sv', '// fixture\n')
        self.write('.github/workflows/hardware-job.yml', self.executor('base-check') + '''      - id: campaign-new
        if: ${{ inputs.gate == 'new-check' }}
        run: make new
''')
        self.write('Makefile', (self.root/'Makefile').read_text() + 'new:\n\ttrue\n')
        self.write(self.workflow_path, self.workflow.replace('needs: [base-job, block-gates]',
                                                              'needs: [base-job, block-gates, new-job]')
                   + self.job('new-job').replace('make base', 'make new'))
        self.save()
        check(self.root, self.base)
        self.git('add', '.')
        self.git('commit', '-qm', 'Register new suite')
        event = {'action': 'synchronize', 'pull_request': {'draft': False, 'base': {'sha': self.base}}}
        result = plan('pull_request', event, [REGISTRY], (self.base, self.git('rev-parse', 'HEAD')), self.root)
        self.assertEqual(result['tier'], 3)
        self.assertEqual(result['jobs'], ['base-job', 'new-job'])
        self.assertTrue(result['expected']['new-job'])
        self.assertIn('block-gate-new-check', result['matrix'])
        needs = {name: {'result': 'success' if enabled else 'skipped'}
                 for name, enabled in result['expected'].items()}
        needs['policy']['outputs'] = {'plan': json.dumps(result)}
        names = [*result['matrix'], 'base-job', 'policy', 'prepare-toolchain',
                 'repository / repository-contracts', 'repository / python-unit-syntax']
        actual = [{'name': name, 'conclusion': 'success'} for name in names]
        self.assertIn('new-job (missing, expected success)', qualification(needs, actual)[1])
        self.assertTrue(qualification(needs, actual + [{'name': 'new-job', 'conclusion': 'success'}])[0])
        missing_matrix = [job for job in actual if job['name'] != 'block-gate-new-check']
        self.assertIn('block-gate-new-check (missing, expected success)', qualification(needs, missing_matrix)[1])

    def test_extra_cases_and_administration_do_not_need_hardware_registrations(self):
        self.registry['_execution']['workflows']['toolchain.yml']['audit'] = {'class': 'administration'}
        self.save()
        self.write(self.workflow_path, self.workflow.replace("    steps: [{run: 'make base'}]",
                   "    steps: [{run: 'make base'}, {run: 'make base'}]") + "  audit:\n    steps: [{run: 'true'}]\n")
        check(self.root, self.base)
        self.write(self.workflow_path, (self.root / self.workflow_path).read_text()
                   .replace("  audit:\n    steps: [{run: 'true'}]", "  audit:\n    steps: [{run: 'make base'}]"))
        with self.assertRaisesRegex(ValueError, 'Administrative job .* uses hardware'):
            check(self.root, self.base)

    def test_duplicate_json_keys_fail(self):
        with self.assertRaisesRegex(ValueError, 'Duplicate registration key'):
            parse('{"duplicate": {}, "duplicate": {}}')


if __name__ == '__main__':
    unittest.main()
