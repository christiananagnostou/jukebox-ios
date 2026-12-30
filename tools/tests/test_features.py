from collections import Counter
import json
import re
import unittest

from tools.project import ROOT


DOCS = ROOT / "docs"
STATES = ("implemented", "partial", "proposed", "out_of_scope")


class FeatureGuideTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.data = json.loads((DOCS / "features.json").read_text())
        cls.features = cls.data["features"]
        cls.guide = (DOCS / "features.md").read_text()

    def test_roadmap_ids_status_index_and_totals(self):
        ids = [f["id"] for f in self.features]
        self.assertTrue(set(range(1, 52)).issubset(ids))
        self.assertEqual(len(ids), len(set(ids)))
        self.assertCountEqual(ids, map(int, re.findall(r'<a name="item(\d+)">', self.guide)))
        counts = Counter(f["status"] for f in self.features)
        self.assertEqual(set(self.data["statuses"]), set(STATES))
        self.assertLessEqual(counts.keys(), set(STATES))
        numbers = " | ".join(f"**{counts[state]}**" for state in STATES)
        self.assertIn(f"| **All {len(ids)}** | {numbers} |", self.guide)
        for area in {f["area"] for f in self.features}:
            row = next(line for line in self.guide.splitlines() if line.startswith(f"| [{area}](#"))
            cells = row.split("|")[2:-1]
            self.assertEqual(len(cells), len(STATES))
            for state, cell in zip(STATES, cells):
                expected = [f["id"] for f in self.features if f["area"] == area and f["status"] == state]
                self.assertCountEqual(expected, map(int, re.findall(r"\[(\d+)\]\(#item\1\)", cell)))

    def test_feature_rows_and_evidence(self):
        self.assertIn(self.data["reviewed_commit"], self.guide)
        self.assertIn("](docs/features.md)", (ROOT / "README.md").read_text())
        operations = set()
        for f in self.features:
            with self.subTest(item=f["id"]):
                row = next(line for line in self.guide.splitlines() if f'name="item{f["id"]}"' in line)
                status = f["status"].replace("_", " ").capitalize()
                self.assertIn(f'[{f["id"]} · {f["title"]}](../{f["sources"][0]})', row)
                self.assertIn(f"**{status}**", row)
                for key in ("capability", "current", "gap", "next_step"):
                    self.assertTrue(f[key].strip())
                    self.assertIn(f[key], row)
                test = f["related_test"]
                self.assertIn(f'[Test](../{test["file"]})', row)
                for path in [*f["sources"], test["file"]]:
                    self.assertTrue((ROOT / path).resolve().is_relative_to(ROOT))
                    self.assertTrue((ROOT / path).is_file(), path)
                source = (ROOT / f["sources"][0]).read_text()
                self.assertRegex(source, rf'\b{re.escape(f["entry_point"])}\b')
                self.assertIn(f'func {test["name"]}(', (ROOT / test["file"]).read_text())
                operations.update(f["roadmap_operations"])
                operations.update(f["used_operations"])
        self.assertEqual(operations, self.data["operations"].keys())
