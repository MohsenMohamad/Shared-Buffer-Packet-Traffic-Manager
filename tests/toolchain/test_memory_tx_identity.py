"""Check the registered merge and native evidence compatibility."""
from copy import deepcopy
from pathlib import Path
import json
import subprocess
import sys
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / 'tools'))
from ci_policy import memory_tx_decision, paths_between
import memory_tx_identity as identity
from memory_tx_identity import check_coverage_compatibility, check_production_digests, verify_merged_checkout


class MemoryTxIdentityTests(unittest.TestCase):
    def test_qualified_dependency_closure_and_matrix_selection(self):
        with TemporaryDirectory() as directory:
            root = Path(directory)

            def git(*args):
                return subprocess.check_output(['git', *args], cwd=root, text=True).strip()

            def write(name, contents):
                file = root / name
                file.parent.mkdir(parents=True, exist_ok=True)
                file.write_text(contents)

            def commit(message):
                git('add', '.')
                git('commit', '-qm', message)
                return git('rev-parse', 'HEAD')

            git('init', '-q', '-b', 'main')
            git('config', 'user.name', 'Qualification test')
            git('config', 'user.email', 'qualification@example.invalid')
            rtl = 'rtl/control.sv'
            shared = 'rtl/include/shared.svh'
            manifest = identity.manifest_path(identity.SIMULATION)
            write(rtl, '`include "shared.svh"\nmodule before; endmodule\n')
            write(shared, '`include "leaf.svh"\n')
            write('rtl/include/leaf.svh', '`define QUALIFIED 1\n')
            base = commit('Original main')
            git('switch', '-q', '-c', 'candidate')
            write(rtl, '`include "shared.svh"\nmodule qualified; endmodule\n')
            candidate = commit('Qualified candidate')
            git('switch', '-q', 'main')
            git('merge', '-q', '--no-ff', '-m', 'Merge candidate', candidate)
            merge = git('rev-parse', 'HEAD')
            registration = dict(original_base=base, qualified_candidate_revision=candidate,
                                merged_production_revision=merge)
            write(identity.MERGED_SOURCE_REGISTRY, json.dumps(registration))
            write(identity.RUNNER, 'PROFILES = {"small": 1}\n')
            for source_set in (*identity.SOURCE_SETS, identity.PREPARATION):
                declaration = dict(top='qualified', sources=[], headers=[], include_dirs=[])
                if source_set != identity.PREPARATION:
                    declaration.update(sources=[rtl], headers=[shared, 'rtl/include/leaf.svh'],
                                       include_dirs=['rtl/include'])
                if source_set == identity.SIMULATION:
                    declaration['extends'] = identity.PREPARATION
                write(identity.manifest_path(source_set), json.dumps(declaration))
            qualification = commit('Register approved recipes')
            event = {'action': 'synchronize', 'pull_request': {}}

            with (patch.object(identity, 'QUALIFICATION', qualification),
                  patch.object(identity, 'CONFIG_FILES', ()),
                  patch.object(identity, 'COMPILE_DEFINITIONS', frozenset({'PROFILES'}))):
                evidence = verify_merged_checkout(qualification, registration, root)
                self.assertEqual(evidence['qualified_candidate_revision'], candidate)
                self.assertEqual(evidence['candidate_tree'], git('rev-parse', f'{merge}^{{tree}}'))
                cases = (
                    ('rtl/unrelated.sv', 'module unrelated; endmodule\n', None, 'independent'),
                    (rtl, 'module changed; endmodule\n', 'production inputs differ', 'complete'),
                    ('rtl/include/leaf.svh', '`define QUALIFIED 2\n', 'production inputs differ', 'complete'),
                    (shared, None, 'Missing build input', 'complete'),
                    (manifest, '{}', 'source manifest differs', 'complete'),
                    ('shared.svh', '// shadow\n', 'shadowed include', 'complete'),
                    ('rtl/shared.svh', '// shadow beside the source\n', 'shadowed include', 'complete'),
                    (identity.RUNNER, 'PROFILES = {"small": 0}\n', 'compile configuration differs', 'complete'),
                    ('.github/workflows/toolchain.yml', 'name: CI\n', None, 'complete'),
                )
                for name, content, error, selection in cases:
                    with self.subTest(name=name):
                        git('switch', '--detach', qualification)
                        if content is None:
                            (root / name).unlink()
                        else:
                            write(name, content)
                        head = commit(f'Change {name}')
                        paths = paths_between(root, qualification, head)
                        result = memory_tx_decision('pull_request', event, True, paths,
                                                    (qualification, head), root)
                        self.assertEqual(result[0], selection)
                        if error:
                            with self.assertRaisesRegex(ValueError, error):
                                verify_merged_checkout(head, registration, root)
                        else:
                            self.assertEqual(evidence, verify_merged_checkout(head, registration, root))

                git('switch', '--detach', qualification)
                write('rtl/shared.svh', '// ignored shadow\n')
                with self.assertRaisesRegex(ValueError, 'shadowed include'):
                    verify_merged_checkout(qualification, registration, root, worktree=True)

                changed_merge = git('commit-tree', git('rev-parse', 'HEAD^{tree}'),
                                    '-p', base, '-p', candidate, '-m', 'Altered merge')
                with self.assertRaisesRegex(ValueError, 'merge tree differs'):
                    verify_merged_checkout(qualification, dict(registration, merged_production_revision=changed_merge),
                                           root)

    def test_complete_archive_requires_all_24_matching_identities(self):
        with TemporaryDirectory() as directory:
            root = Path(directory)
            evidence = {'production_inputs': {'rtl/control.sv': 'qualified'}}
            for profile in ('small', 'primary'):
                for latency in (1, 2):
                    for boundary in ('A', 'B', 'C', 'formal', 'partitions', 'mutations'):
                        path = root / f'verified-merge-{profile}-l{latency}-{boundary}.json'
                        path.write_text(json.dumps(evidence))
            identity.check_matrix_artifacts(root, evidence)
            path.write_text('{}')
            with self.assertRaisesRegex(ValueError, 'Archived Memory/TX production identity differs'):
                identity.check_matrix_artifacts(root, evidence)
            path.unlink()
            with self.assertRaisesRegex(ValueError, 'Unexpected or missing Memory/TX identities'):
                identity.check_matrix_artifacts(root, evidence)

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
