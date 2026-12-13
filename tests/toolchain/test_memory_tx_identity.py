"""Check the registered merge and native evidence compatibility."""
from copy import deepcopy
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / 'tools'))
from memory_tx_identity import check_coverage_compatibility, check_production_digests, verify_merged_checkout


class MemoryTxIdentityTests(unittest.TestCase):
    def test_registered_git_merge_keeps_original_identity_and_rejects_rtl_drift(self):
        with TemporaryDirectory() as directory:
            root = Path(directory)

            def git(*args):
                return subprocess.check_output(['git', *args], cwd=root, text=True).strip()

            git('init', '-q', '-b', 'main')
            git('config', 'user.name', 'Qualification test')
            git('config', 'user.email', 'qualification@example.invalid')
            rtl = root / 'rtl' / 'control.sv'
            rtl.parent.mkdir()
            rtl.write_text('module before; endmodule\n')
            git('add', 'rtl')
            git('commit', '-qm', 'Original main')
            base = git('rev-parse', 'HEAD')
            git('switch', '-q', '-c', 'candidate')
            rtl.write_text('module qualified; endmodule\n')
            git('commit', '-qam', 'Qualified candidate')
            candidate = git('rev-parse', 'HEAD')
            git('switch', '-q', 'main')
            git('merge', '-q', '--no-ff', '-m', 'Merge candidate', candidate)
            merge = git('rev-parse', 'HEAD')
            registration = dict(original_base=base, qualified_candidate_revision=candidate,
                                merged_production_revision=merge)
            (root / 'note.md').write_text('Independent verification\n')
            git('add', 'note.md')
            git('commit', '-qm', 'DV notes')
            evidence = verify_merged_checkout('HEAD', registration, root)
            self.assertNotEqual(candidate, merge)
            self.assertEqual(evidence['qualified_candidate_revision'], candidate)
            self.assertEqual(evidence['candidate_tree'], git('rev-parse', f'{merge}^{{tree}}'))
            rtl.write_text('module changed; endmodule\n')
            git('commit', '-qam', 'Production change')
            with self.assertRaisesRegex(ValueError, 'production tree differs'):
                verify_merged_checkout('HEAD', registration, root)
            changed_merge = git('commit-tree', git('rev-parse', 'HEAD^{tree}'),
                                '-p', base, '-p', candidate, '-m', 'Altered merge')
            with self.assertRaisesRegex(ValueError, 'merge tree differs'):
                verify_merged_checkout('HEAD', dict(registration, merged_production_revision=changed_merge), root)

    def test_production_manifest_requires_same_sources_and_headers(self):
        expected = {'rtl/control.sv': 'control', 'rtl/include/types.svh': 'header'}
        earlier = {'source_digests': dict(expected, **{'dv/test.sv': 'old'})}
        current = {'source_digests': dict(expected, **{'dv/test.sv': 'new'})}
        check_production_digests(expected, earlier, current)
        for changed in ({'rtl/control.sv': 'modified', 'rtl/include/types.svh': 'header'},
                        {'rtl/control.sv': 'control'},
                        dict(expected, **{'rtl/extra.sv': 'extra'})):
            with self.subTest(changed=changed), self.assertRaisesRegex(ValueError, 'production inputs differ'):
                check_production_digests(expected, earlier, {'source_digests': changed})

    def test_rejects_incompatible_native_evidence(self):
        parameters = dict(profile='small', latency=2, stage='C')
        old_catalog = dict(parameters=parameters, verilator_sha256='binary',
                           uvm_filter='uvm', coverage_filters=['uvm'], points={'point': 1})
        old_build = dict(parameters=parameters, locked_uvm_digests={'uvm.sv': 'locked'},
                         build_tool_identities={name: {'sha256': name} for name in
                                                ('verilator', 'verilator_bin', 'verilator_coverage')},
                         artifacts={'coverage_configuration': '/old/code.vlt'},
                         steps=[{'argv': ['verilator', '/old/code.vlt', '--binary',
                                          '--coverage-toggle', '--Mdir', '/old/obj']}])
        new_build = deepcopy(old_build)
        new_build['artifacts']['coverage_configuration'] = '/new/code.vlt'
        new_build['steps'][0]['argv'][1] = '/new/code.vlt'
        new_build['steps'][0]['argv'][-1] = '/new/obj'
        check_coverage_compatibility(old_build, new_build, old_catalog, dict(old_catalog, points={'point': 2}))
        for key, value in (('parameters', dict(parameters, stage='B')),
                           ('coverage_filters', ['different']), ('verilator_sha256', 'different'),
                           ('points', {'different': 1})):
            with self.subTest(key=key), self.assertRaises(ValueError):
                check_coverage_compatibility(old_build, new_build, old_catalog, dict(old_catalog, **{key: value}))
        new_build['steps'][0]['argv'][3] = '--coverage-expr'
        with self.assertRaisesRegex(ValueError, 'instrumentation'):
            check_coverage_compatibility(old_build, new_build, old_catalog, old_catalog)
