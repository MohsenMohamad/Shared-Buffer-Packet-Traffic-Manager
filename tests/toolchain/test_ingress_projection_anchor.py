"""Exercise the TM18 exporter across the squash boundary using public provenance."""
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


class IngressAnchorTests(unittest.TestCase):
    def test_fresh_history_and_frozen_byte_checks(self):
        with TemporaryDirectory() as directory:
            root = Path(directory) / 'checkout'
            root.mkdir()

            def git(*args):
                return subprocess.check_output(['git', *args], cwd=root, stderr=subprocess.DEVNULL).strip()

            git('init', '-q')
            git('fetch', '-q', '--no-tags', ROOT.as_uri(), preparation.FREEZE_ANCHOR)
            git('checkout', '-q', '--detach', 'FETCH_HEAD')
            for revision in (preparation.ORIGINAL_FREEZE, '0b0330e98b87b024576d346aea821893610e9ee2'):
                with self.assertRaises(subprocess.CalledProcessError):
                    git('cat-file', '-e', revision)

            def descendant():
                return git('-c', 'user.name=Fixture', '-c', 'user.email=fixture@example.invalid',
                           'commit-tree', git('write-tree').decode(), '-p', preparation.FREEZE_ANCHOR,
                           '-m', 'Projection fixture').decode()

            with patch.object(preparation, 'ROOT', root):
                output = Path(directory) / 'projection'
                preparation.project_sources(output, descendant())
                identity = json.loads((output / 'source-identity.json').read_text())
                self.assertEqual(identity['freeze'], preparation.ORIGINAL_FREEZE)
                self.assertEqual(identity['freeze_anchor'], preparation.FREEZE_ANCHOR)
                self.assertEqual(identity['projection_blob'], preparation.PROJECTION_BLOB)

                with self.assertRaises(subprocess.CalledProcessError):
                    preparation.project_sources(output, preparation.BASE)

                manifest = preparation.DV / 'projection.json'
                pinned_bytes = preparation.pinned_bytes

                def tamper_source(path, blob, revision=preparation.BASE):
                    data = pinned_bytes(path, blob, revision)
                    return data + b'altered' if path == Path('docs/spec/ingress.md') else data

                with patch.object(preparation, 'pinned_bytes', side_effect=tamper_source):
                    with self.assertRaisesRegex(ValueError, 'Unexpected reviewed bytes'):
                        preparation.project_sources(output, descendant())

                document = json.loads((root / manifest).read_text())
                document['files'][0]['projected_sha256'] = '0' * 64
                (root / manifest).write_text(json.dumps(document))
                git('add', str(manifest))
                with self.assertRaisesRegex(ValueError, 'differ from the committed freeze'):
                    preparation.project_sources(output, descendant())
                with patch.object(preparation, 'PROJECTION_BLOB', '0' * 40):
                    with self.assertRaisesRegex(ValueError, 'Unexpected original blob'):
                        preparation.project_sources(output, descendant())
