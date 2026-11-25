import base64
import math
import random
import unittest

from tools.continuity.match import score


def invented(seed):
    rng = random.Random(seed)
    state = [-26.0] * 6
    result = []
    for _ in range(300):
        state = [min(-8, max(-58, 0.80 * s + 0.20 * -30 + rng.uniform(-12, 12))) for s in state]
        result.append(state)
    return result


def pack(rows):
    return base64.b64encode(bytes(round((v + 120) * 2) for row in rows for v in row)).decode()


def capture(rows):
    eq = [-5, 1, -4, 2, -6, 1]
    return [tuple(10 ** ((value + eq[i] - 9) / 10) for i, value in enumerate(row)) for row in rows for _ in range(2)]


class AlbumContinuityTests(unittest.TestCase):
    def test_mastered_silence_is_part_of_the_reference(self):
        left, right = invented(1), invented(2)
        quiet = [-120.0] * 6
        left[-25:] = [quiet] * 25
        right[:20] = [quiet] * 20
        for shift, status in [(0, 'aligned'), (2, 'possible_gap'), (3, 'possible_gap'),
                              (-2, 'possible_overlap_or_skip'), (5, 'gap'), (20, 'gap'), (-8, 'overlap_or_skip')]:
            with self.subTest(shift=shift):
                sequence = left + ([quiet] * shift if shift > 0 else []) + right[max(0, -shift):]
                value = score(capture(sequence), {'tail': pack(left), 'durationMS': 62000, 'tailStartMS': 50000},
                              {'head': pack(right)})
                self.assertEqual(value['outcome'], status)
                self.assertEqual(value['added_ms'], 40 * shift)

    def test_replayed_audio_and_missing_evidence(self):
        a, b = invented(9), invented(20)
        left = {'tail': pack(a), 'durationMS': 62000, 'tailStartMS': 50000}
        expected = {'head': pack(b)}
        repeat = score(capture(a + b[:141] + b[101:]), left, expected)
        self.assertEqual(repeat['outcome'], 'content_discontinuity')
        quiet = [[-120.] * 6] * 650
        self.assertEqual(score(capture(quiet), left, expected)['outcome'], 'insufficient')
        self.assertEqual(score(capture(a + invented(40)), left, expected)['outcome'], 'insufficient')
        with self.assertRaises(ValueError):
            score([[math.nan] * 6] * 700, left, expected)
