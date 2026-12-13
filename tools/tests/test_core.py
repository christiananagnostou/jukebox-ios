from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

from tools.core import batches, core_bundle, select, verify


class CoreRunnerTests(unittest.TestCase):
    one = "JukeboxCoreTests.ModelTests/testOne"
    clock = "JukeboxCoreTests.StoreTests/testNativeQueueEditKeepsThePlayingAndNextItemsThroughNaturalHandoff"

    def test_partitions_include_new_tests_once_and_isolate_playback_clocks(self):
        cases = [self.one, self.clock, "JukeboxCoreTests.FutureTests/testNew"]
        groups = batches(select(cases, []))
        self.assertCountEqual(cases, [case for group in groups.values() for case in group])
        self.assertNotIn(self.clock, groups["core"])
        self.assertEqual(select(cases, ["ModelTests", "testOne"]), [self.one])

    def test_unknown_focused_filters_and_invalid_discovery_fail_closed(self):
        for cases in ([], [self.one, self.one], [self.one, "NewTest/testOne"], [""]):
            with self.assertRaises(ValueError):
                select(cases, [])
        with self.assertRaises(ValueError):
            select([self.one], ["testOne", "testMissing"])

    def test_only_one_current_swiftpm_product_is_accepted(self):
        with TemporaryDirectory() as path:
            root = Path(path)
            products = root / "debug"
            with self.assertRaises(ValueError):
                core_bundle(root)
            first = products / "JukeboxCoreTests.xctest"
            second = products / "JukeboxCorePackageTests.xctest"
            first.mkdir(parents=True)
            self.assertEqual(core_bundle(root), first)
            first.rename(second)
            self.assertEqual(core_bundle(root), second)
            first.mkdir()
            with self.assertRaises(ValueError):
                core_bundle(root)

    def test_xctest_exit_zero_alone_is_insufficient(self):
        passed = "Test Case '-[JukeboxCoreTests.ModelTests testOne]' passed (0.010 seconds).\n"
        verify(passed, [self.one])
        for output in ("", passed * 2, passed.replace("passed", "skipped"), passed.replace("One", "Two")):
            with self.assertRaises(ValueError):
                verify(output, [self.one])
