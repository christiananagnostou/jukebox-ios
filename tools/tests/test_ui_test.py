import unittest
from unittest.mock import patch
from uuid import uuid4

from tools.ui_test import (
    CI_SUITES, ROOT, SPECIAL, SUITES, destination, diagnostic, diagnostic_lines, selected_tests, verify, xcode,
)
from tools.add_source import PROJECT, source_membership


class SimulatorTests(unittest.TestCase):
    def test_only_a_pretest_waiter_stall_can_restart_once_with_fresh_results(self):
        stall = ["Testing failed:", "Runner never finished bootstrapping at XCTWaiter(StallHandling)"]
        for lines, attempts in [
            (stall, 2), (["Test Case 'first' started.", *stall], 1),
            (["error: Timed out while launching application via Xcode."], 1),
            (["app.swift:42: error: XCTAssertTrue failed", *stall], 1),
            (["Testing failed:", "Runner crashed"], 1),
        ]:
            with self.subTest(lines=lines), patch("subprocess.Popen") as launch, patch("builtins.print"):
                process = launch.return_value.__enter__.return_value
                process.stdout, process.returncode = lines, 65
                with self.assertRaises(SystemExit):
                    xcode(["test-without-building"], ROOT)
                self.assertEqual(launch.call_count, attempts)
                self.assertEqual(len({call.args[0][-1] for call in launch.call_args_list}), attempts)

    def test_only_available_supported_phones_are_eligible(self):
        def phone(name, kind="iPhone", available=True):
            return {"name": name, "deviceTypeIdentifier": kind, "isAvailable": available, "udid": str(uuid4())}

        default, custom = phone("iPhone 17"), phone("Disposable")
        key = "com.apple.CoreSimulator.SimRuntime.iOS-"
        devices = {
            key + "iPhone19-27-1": [],
            key + "26-4": [phone("iPhone 17")],
            key + "27-0-iPhone19": [default],
            key + "27-0": [custom, phone("iPhone 17", available=False), phone("iPhone 17", "iPad")],
        }
        self.assertEqual(destination(devices, None), default["udid"])
        self.assertEqual(destination(devices, custom["udid"]), custom["udid"])
        with self.assertRaises(RuntimeError):
            destination(devices, uuid4())

    def test_every_selected_case_must_pass_exactly_once(self):
        case = {"nodeType": "Test Case", "name": "first()", "result": "Passed"}
        verify({"testNodes": [{"children": [case]}]}, ["first"])
        for actual in ([], [case, case], [dict(case, result="Skipped")], [dict(case, name="other()")]):
            with self.assertRaises(RuntimeError):
                verify(actual, ["first"])

    def test_reports_failing_assertions_and_skips_build_noise(self):
        self.assertTrue(diagnostic("JukeboxUITests.swift:47: error: assertion failed"))
        self.assertTrue(diagnostic("Test Case 'Queue test' passed"))
        self.assertFalse(diagnostic("CompileSwift normal arm64"))
        self.assertFalse(diagnostic("    t =   2.0s     Tap the button"))

    def test_keeps_the_launch_error_following_xcodes_failure_heading(self):
        report = list(diagnostic_lines([
            "CompileSwift normal arm64\n", "Testing failed:\n",
            "\tUnable to open the simulator.\n", "** TEST FAILED **\n",
        ]))
        self.assertEqual(report, [
            "Testing failed:", "\tUnable to open the simulator.", "** TEST FAILED **",
        ])
        report = list(diagnostic_lines(["Failing tests:", "  MissingCase()"] + ["detail"] * 30))
        self.assertIn("  MissingCase()", report)
        self.assertLessEqual(len(report), 16)

    def test_individual_checks_are_scoped_and_deduplicated(self):
        first, *rest = SUITES["media"]
        self.assertEqual(selected_tests([first, "media", first]), [first, *rest])
        self.assertEqual(selected_tests([first]), [first])
        with self.assertRaises(ValueError):
            selected_tests(["media", "testMissing"])

    def test_target_sources_cannot_cross_into_the_app(self):
        project = (ROOT / PROJECT).read_text()
        name = next(n for n in source_membership(project) if n.startswith("UITests/"))
        swapped = project.replace(name, "App/InvalidTestFile.swift")
        with self.assertRaisesRegex(ValueError, "does not belong"):
            source_membership(swapped)

    def test_suites_match_the_test_target(self):
        sources = source_membership((ROOT / PROJECT).read_text())
        source = "\n".join((ROOT / name).read_text() for name in sources if name.startswith("UITests/"))
        for names in SUITES.values():
            for name in names:
                self.assertEqual(source.count(f"func {name}("), 1, name)

    def test_ci_shards_preserve_the_entire_local_run_once(self):
        local = selected_tests(["opening", "library", "media", "player"])
        self.assertCountEqual(local, [name for cases in CI_SUITES.values() for name in cases])
        self.assertGreaterEqual(len(local), 33)
        self.assertIn("testRootHeaderNativeEdgesAndMenus", selected_tests(["library"]))
        self.assertIn("testSearchDarkLargeFocusAndOrigin", local)
        self.assertIn("testOverflowTextMotionLifecycleAndStableActions", local)

    def test_focused_fixtures_do_not_admit_special_device_checks(self):
        extra = "testHomeReordersHidesAndRestoresSixSections"
        self.assertEqual(selected_tests([extra]), [extra])
        for name in SPECIAL:
            with self.assertRaises(ValueError):
                selected_tests([name])
