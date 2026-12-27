from pathlib import Path
from subprocess import CompletedProcess
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

from tools.core import CLOCK_TESTS, batches, core_bundle, main, select, verify


class CoreRunnerTests(unittest.TestCase):
    def setUp(self):
        slot = patch("tools.core.native_slot")
        self.slot = slot.start()
        self.addCleanup(slot.stop)

    one = "JukeboxCoreTests.ModelTests/testOne"
    clock = "JukeboxCoreTests.StoreTests/testNativeQueueEditKeepsThePlayingAndNextItemsThroughNaturalHandoff"

    def test_partitions_include_new_tests_once_and_isolate_playback_clocks(self):
        cases = [self.one, self.clock, "JukeboxCoreTests.FutureTests/testNew"]
        groups = batches(select(cases, []))
        self.assertCountEqual(cases, [case for group in groups.values() for case in group])
        self.assertNotIn(self.clock, groups["core"])
        self.assertEqual(select(cases, ["ModelTests", "testOne"]), [self.one])

    def test_one_job_serializes_compilation_and_playback_processes(self):
        with patch("sys.argv", ["core", "--jobs", "1"]), patch("builtins.print"), \
                patch("tools.core.core_bundle"), patch("tools.core.ThreadPoolExecutor") as workers, \
                patch("subprocess.check_output", return_value=f"{self.one}\n{self.clock}") as build:
            order = []
            self.slot.return_value.__enter__.side_effect = lambda: order.append("enter")
            self.slot.return_value.__exit__.side_effect = lambda *_: order.append("exit")
            build.side_effect = lambda *_args, **_kwargs: order.append("build") or build.return_value
            workers.return_value.__exit__.side_effect = lambda *_: order.append("finished")
            main()
            self.assertEqual(order, ["enter", "build", "finished", "exit"])
            command = build.call_args.args[0]
            self.slot.assert_called_once_with()
            self.assertEqual(command[command.index("--jobs") + 1], "1")
            workers.assert_called_once_with(max_workers=1)
            self.assertEqual(workers.return_value.__enter__.return_value.submit.call_count, 2)

    def test_quick_is_explicit_and_every_clock_still_runs_once_by_default(self):
        names = [self.one, *(f"JukeboxCoreTests.Audio/{case}" for case in CLOCK_TESTS)]
        for flags, expected in (([], names), (["--quick"], [self.one])):
            with patch("sys.argv", ["core", *flags]), patch("builtins.print"), \
                    patch("tools.core.core_bundle"), patch("tools.core.run") as execute, \
                    patch("subprocess.check_output", return_value="\n".join(names)):
                main()
                self.assertCountEqual(expected, [name for job in execute.call_args_list for name in job.args[2]])

    def test_repeat_builds_once_and_runs_every_selected_batch_each_time(self):
        with patch("sys.argv", ["core", "--jobs", "1", "--repeat", "3"]), patch("builtins.print"), \
                patch("tools.core.core_bundle"), patch("tools.core.run") as run, \
                patch("subprocess.check_output", return_value=f"{self.one}\n{self.clock}") as build:
            main()
            build.assert_called_once()
            self.assertEqual([job.args[2] for job in run.call_args_list], [[self.one], [self.clock]] * 3)

    def test_missing_pass_in_second_xctest_process_stops_before_third(self):
        passed = "Test Case '-[JukeboxCoreTests.ModelTests testOne]' passed (0.010 seconds).\n"
        results = [CompletedProcess([], 0, stdout=output) for output in (passed, "")]
        with patch("sys.argv", ["core", "ModelTests", "--repeat", "3"]), patch("builtins.print"), \
                patch("tools.core.core_bundle", return_value=Path("suite.xctest")), \
                patch("subprocess.run", side_effect=results) as execute, \
                patch("subprocess.check_output", return_value=f"{self.one}\n{self.clock}") as build:
            with self.assertRaisesRegex(ValueError, "Missing"):
                main()
            build.assert_called_once()
            self.assertEqual(execute.call_count, 2)
            for call in execute.call_args_list:
                self.assertEqual(call.args[0], ["xcrun", "xctest", "-XCTest", self.one, "suite.xctest"])

    def test_invalid_repeat_stops_before_discovery(self):
        for count in ("0", "-1"):
            with patch("sys.argv", ["core", "--repeat", count]), patch("sys.stderr"), \
                    patch("subprocess.check_output") as build, self.assertRaises(SystemExit):
                main()
            build.assert_not_called()

    def test_quick_cannot_silently_drop_an_explicit_test(self):
        with patch("sys.argv", ["core", "--quick", "StoreTests"]), patch("sys.stderr"), \
                self.assertRaises(SystemExit):
            main()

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
