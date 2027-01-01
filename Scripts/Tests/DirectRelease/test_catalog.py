"""Check authoring inputs without changing the checkout or running the app."""
from pathlib import Path
import runpy
import shutil
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[3]
generator = runpy.run_path(str(ROOT / 'Scripts/generate_catalog.py'))


class CatalogTests(unittest.TestCase):
    def test_reviewed_files_reproduce_the_packaged_bytes(self):
        self.assertEqual(generator['render'](ROOT), (ROOT / generator['CATALOG']).read_bytes())
        sample = ROOT / 'Packages/ThoroughlyCore/Tests/ThoroughlyCoreTests/Fixtures/Plugins/template.json'
        self.assertEqual(sample.read_bytes(), (ROOT / 'Plugins/template.json').read_bytes())

    def test_inventory_drift_is_rejected(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            anchor = generator['ANCHOR']
            (root / anchor).mkdir(parents=True)
            shutil.copy(ROOT / anchor / 'plugins.json', root / anchor)
            folder = root / 'Plugins/builtin'
            shutil.copytree(ROOT / 'Plugins/builtin', folder)
            render = generator['render']
            self.assertEqual(render(root), render(ROOT))
            plugin = folder / 'npm.json'
            extra = folder / 'extra.json'
            shutil.copy(plugin, extra)
            with self.assertRaises(ValueError):
                render(root)
            extra.unlink()
            plugin.rename(root / 'original')
            with self.assertRaises(ValueError):
                render(root)
            plugin.write_text('{"schemaVersion":1,"id":"thoroughly.npm"}')
            with self.assertRaises(ValueError):
                render(root)
            plugin.write_text('{"id":"a","id":"b"}')
            with self.assertRaisesRegex(ValueError, 'duplicate'):
                render(root)
