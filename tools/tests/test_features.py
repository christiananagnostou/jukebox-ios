import json
import re
import unittest

from tools.features import GUIDE, INVENTORY, render
from tools.project import ROOT, safe_path


class FeatureGuideTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.data = json.loads(INVENTORY.read_text())

    def test_generated_tables_are_current(self):
        guide = GUIDE.read_text()
        self.assertEqual(guide, render(guide, self.data), "Run python3 -B -m tools.features")
        self.assertIn("](docs/features.md)", (ROOT / "README.md").read_text())

    def test_rebuild_preserves_prose_and_replaces_stale_rows(self):
        marker = "<!-- /features:index -->"
        guide = GUIDE.read_text().replace(marker, marker + "\n\nNew contributor notes.")
        stale = guide.replace(self.data["features"][0]["current"], "Stale description")
        self.assertNotEqual(guide, stale)
        self.assertEqual(guide, render(stale, self.data))
        with self.assertRaises(ValueError):
            render(guide.replace(marker, ""), self.data)

    def test_inventory_and_evidence(self):
        features = self.data["features"]
        ids = [f["id"] for f in features]
        self.assertTrue(set(range(1, 52)).issubset(ids))
        self.assertEqual(len(ids), len(set(ids)))
        self.assertCountEqual(self.data["area_order"], {f["area"] for f in features})
        self.assertEqual(set(self.data["statuses"]), {"implemented", "partial", "proposed", "out_of_scope"})
        operations = set()
        for f in features:
            with self.subTest(item=f["id"]):
                for key in ("title", "capability", "current", "gap", "next_step"):
                    self.assertTrue(f[key].strip())
                paths = [safe_path(ROOT, path) for path in f["sources"]]
                self.assertTrue(all(path.is_file() for path in paths))
                symbol = re.escape(f["entry_point"])
                self.assertRegex(paths[0].read_text(), rf"\b(?:class|actor|struct|enum|func|protocol) {symbol}\b")
                test = f["related_test"]
                self.assertIn(f'func {test["name"]}(', safe_path(ROOT, test["file"]).read_text())
                operations.update(f["roadmap_operations"])
                operations.update(f["used_operations"])
        self.assertEqual(operations, self.data["operations"].keys())
