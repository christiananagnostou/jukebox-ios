from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch
import wave

from tools.prepare import tone


class ToneFixtureTests(unittest.TestCase):
    def test_replace_dual_mono_with_one_channel_at_the_same_duration_and_rate(self):
        with TemporaryDirectory() as directory:
            path = Path(directory) / "tone.wav"
            with wave.open(str(path), "wb") as old:
                old.setparams((2, 2, 48_000, 0, "NONE", "not compressed"))
                old.writeframes(bytes(4 * 48_000 * 18))
            tone(path)
            with wave.open(str(path), "rb") as stream:
                self.assertEqual(stream.getparams()[:4], (1, 2, 48_000, 18 * 48_000))
                self.assertEqual(stream.readframes(1), bytes(2))
                stream.setpos(48_000)
                self.assertNotEqual(stream.readframes(480), bytes(960))
                stream.setpos(18 * 48_000 - 1)
                self.assertEqual(stream.readframes(1), bytes(2))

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
