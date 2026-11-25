import unittest

from tools.continuity.clocks import evaluate, handoff


def track(start):
    return dict(inserts=1, ends=1, samples=599, firstMS=30, lastMS=59_930,
                firstTickMS=start + 30, lastTickMS=start + 59_930,
                firstAnchorMS=start, lastAnchorMS=start, itemDurationMS=60_000, endMediaMS=59_998,
                backward=0, forward=0, maxWaitMS=0, nextReadyMS=1800)


class AlbumPlayerClockTests(unittest.TestCase):
    def test_native_time_and_sampling_window_are_independent(self):
        first = track(1000)
        next_track = track(61_000)
        joined = handoff(first, next_track)
        self.assertEqual((joined['estimate_ms'], joined['tick_interval_ms'], joined['status']),
                         (0, 100, 'within_poll_resolution'))
        self.assertEqual(joined['next_ready_lead_ms'], 58_200)
        notifications = handoff({**first, 'nextQueuedMS': 900, 'endTickMS': 61_025},
                                {**next_track, 'advanceTickMS': 61_012})
        self.assertEqual(notifications['next_queued_lead_ms'], 59_100)
        self.assertEqual(notifications['selection_minus_end_notice_ms'], -13)
        self.assertIsNone(joined['selection_minus_end_notice_ms'])
        for offset, status in [(120, 'review'), (320, 'clock_delay'), (-320, 'clock_overlap')]:
            changed = {**next_track, 'firstAnchorMS': 61_000 + offset}
            self.assertEqual(handoff(first, changed)['status'], status)
        self.assertEqual(handoff(first, {**next_track, 'firstTickMS': 61_530})['status'], 'sampling_gap')

    def test_unavailable_end_does_not_use_catalog_duration_as_a_player_time(self):
        first = track(0)
        first.pop('itemDurationMS')
        self.assertEqual(handoff(first, track(60_000))['end_time_source'], 'endMediaMS')
        first['endMediaMS'] = 0
        boundary = handoff(first, track(60_000))
        self.assertEqual(boundary['status'], 'inconclusive')
        self.assertIsNone(boundary['estimate_ms'])

    def test_complete_album_requires_each_occurrence_and_native_end(self):
        tracks = [track(60_000 * i) for i in range(3)]
        report = dict(stage='complete', failure=0, natural_end=True, checked_queue=True, seeks=0,
                      commands=0, route_errors=0, tracks=tracks, visited=[0, 1, 2])
        durations = [60_000] * 3
        self.assertTrue(evaluate(report, durations)['passed'])
        self.assertIn('track_order', evaluate({**report, 'visited': [0, 2]}, durations)['issues'])
        for key, value in [('ends', 0), ('inserts', 2), ('backward', 1), ('forward', 1), ('maxWaitMS', 700),
                           ('lastAnchorMS', 4000), ('samples', 0), ('lastMS', 10_000)]:
            with self.subTest(key=key):
                changed = [dict(t) for t in tracks]
                changed[0][key] = value
                self.assertFalse(evaluate({**report, 'tracks': changed}, durations)['passed'])

