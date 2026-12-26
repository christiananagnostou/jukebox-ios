from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

from tools.prepare import tone


class ToneFixtureTests(unittest.TestCase):
    def test_repair_is_atomic_and_valid_tone_is_reused(self):
        with TemporaryDirectory() as directory:
            path = Path(directory) / "tone.wav"
            tone(path)
            full = path.read_bytes()
            damaged = full[:-4]
            path.write_bytes(damaged)
            with patch("wave.Wave_write.writeframes", side_effect=OSError), self.assertRaises(OSError):
                tone(path)
            self.assertEqual(path.read_bytes(), damaged)
            tone(path)
            self.assertEqual(path.read_bytes(), full)
            path.write_bytes(full[:4] + (36).to_bytes(4, "little") + full[8:44])
            tone(path)
            self.assertEqual(path.read_bytes(), full)
            with patch("wave.Wave_write.writeframes", side_effect=AssertionError):
                tone(path)
