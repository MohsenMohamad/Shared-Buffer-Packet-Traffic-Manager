"""Exercise the TM18 exporter across a squash boundary in isolated Git history."""
from hashlib import sha256
import importlib.util
import json
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
MODULE = ROOT / 'dv/ingress_preparation/run_preparation.py'
SPEC = importlib.util.spec_from_file_location('run_preparation', MODULE)
preparation = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(preparation)


def git(root, *args):
    return subprocess.check_output(['git', *args], cwd=root, stderr=subprocess.PIPE, text=True).strip()


def initialize(root):
    root.mkdir()
    git(root, 'init', '-q')
    git(root, 'config', 'user.name', 'Projection fixture')
    git(root, 'config', 'user.email', 'fixture@example.invalid')


class IngressAnchorTests(unittest.TestCase):
    def test_fresh_history_and_frozen_byte_checks(self):
        with TemporaryDirectory() as directory:
            source = Path(directory) / 'source'
            initialize(source)
            public = Path('docs/spec/ingress.md')
            (source / public).parent.mkdir(parents=True)
            contents = b'Public interface fixture\n'
            (source / public).write_bytes(contents)
            git(source, 'add', str(public))
            git(source, 'commit', '-qm', 'Historical main')
            base = git(source, 'rev-parse', 'HEAD')

            manifest = preparation.DV / 'projection.json'
            (source / manifest).parent.mkdir(parents=True)
            document = {'main': base, 'files': [{'path': str(public), 'lines': 'all',
                         'blob': git(source, 'rev-parse', f'{base}:{public}'),
                         'projected_sha256': sha256(contents).hexdigest()}]}
            (source / manifest).write_text(json.dumps(document))
            git(source, 'add', str(manifest))
            git(source, 'commit', '-qm', 'Original freeze')
            freeze = git(source, 'rev-parse', 'HEAD')
            git(source, 'commit', '--allow-empty', '-qm', 'Reviewed head')
            reviewed = git(source, 'rev-parse', 'HEAD')
            anchor = git(source, 'commit-tree', f'{reviewed}^{{tree}}', '-p', base, '-m', 'Squash reviewed head')
            projection_blob = git(source, 'rev-parse', f'{anchor}:{manifest}')

            checkout = Path(directory) / 'checkout'
            initialize(checkout)
            git(checkout, 'fetch', '-q', '--no-tags', source.as_uri(), anchor)
            git(checkout, 'checkout', '-q', '--detach', 'FETCH_HEAD')
            for revision in (freeze, reviewed):
                with self.assertRaises(subprocess.CalledProcessError):
                    git(checkout, 'cat-file', '-e', revision)

            def descendant():
                tree = git(checkout, 'write-tree')
                return git(checkout, 'commit-tree', tree, '-p', anchor, '-m', 'Projection fixture')

            with patch.multiple(preparation, ROOT=checkout, BASE=base, ORIGINAL_FREEZE=freeze,
                                FREEZE_ANCHOR=anchor, PROJECTION_BLOB=projection_blob):
                output = Path(directory) / 'projection'
                preparation.project_sources(output, descendant())
                identity = json.loads((output / 'source-identity.json').read_text())
                self.assertEqual(identity['freeze'], freeze)
                self.assertEqual(identity['freeze_anchor'], anchor)
                self.assertEqual(identity['projection_blob'], projection_blob)
                self.assertEqual((output / public).read_bytes(), contents)

                with self.assertRaises(subprocess.CalledProcessError):
                    preparation.project_sources(output, base)

                pinned_bytes = preparation.pinned_bytes

                def tamper_source(path, blob, revision):
                    data = pinned_bytes(path, blob, revision)
                    return data + b'altered' if path == public else data

                with patch.object(preparation, 'pinned_bytes', side_effect=tamper_source):
                    with self.assertRaisesRegex(ValueError, 'Unexpected reviewed bytes'):
                        preparation.project_sources(output, descendant())

                document['files'][0]['projected_sha256'] = '0' * 64
                (checkout / manifest).write_text(json.dumps(document))
                git(checkout, 'add', str(manifest))
                with self.assertRaisesRegex(ValueError, 'differ from the committed freeze'):
                    preparation.project_sources(output, descendant())
                with patch.object(preparation, 'PROJECTION_BLOB', '0' * 40):
                    with self.assertRaisesRegex(ValueError, 'Unexpected original blob'):
                        preparation.project_sources(output, descendant())
