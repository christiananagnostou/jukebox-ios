import json
import tempfile
import unittest
from pathlib import Path

from tools.game_catalog import catalog


class GameCatalogTests(unittest.TestCase):
    def test_disc_metadata_excludes_paths_hidden_files_and_links(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            games = root / "Collection"
            console = games / "Console"
            console.mkdir(parents=True)
            (console / "Cloud Relay.ISO").write_bytes(b"example")
            (console / "Manual.txt").touch()
            (console / ".discard.iso").touch()
            (console / "alias.iso").symlink_to(console / "Cloud Relay.ISO")
            (console / "loop").symlink_to(games, target_is_directory=True)
            (games / ".old").mkdir()
            (games / ".old" / "old.cue").touch()
            result = json.loads(catalog(games))
            self.assertEqual(result, {"version": 1, "games": [
                {"title": "Cloud Relay", "system": "Console", "format": "iso", "bytes": 7}
            ]})

    def test_no_partial_catalog_for_empty_directory(self):
        with tempfile.TemporaryDirectory() as temp:
            with self.assertRaises(ValueError):
                catalog(Path(temp))
