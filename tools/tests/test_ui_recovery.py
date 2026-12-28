from pathlib import Path
import unittest
from unittest.mock import patch

from tools import ui_test as ui


class RecoveryTests(unittest.TestCase):
    failed = "testMediaRootsKeepActiveTabSearchAndLayoutAcrossSwitches"
    guard = "testOfflineDownloadsSurviveRelaunchAndPlayRepeatedSongs"
    stable = "testOriginalAudioExportOffersFilesWithoutStartingPlayback"
    selection = [failed, stable, guard]

    def setUp(self):
        self.summary = {
            "result": "Failed", "totalTestCount": 3, "passedTests": 2, "failedTests": 1,
            "skippedTests": 0, "expectedFailures": 0,
            "testFailures": [self.issue(self.failed, ui.KEYBOARD)],
        }
        self.first = [self.case(name) for name in self.selection]
        self.first[0]["result"] = "Failed"

    def case(self, name):
        return {"nodeType": "Test Case", "name": name + "()", "result": "Passed"}

    def issue(self, name, message):
        return {"targetName": "JukeboxUITests", "testIdentifierString": f"JukeboxUITests/{name}()",
                "testName": name + "()", "failureText": message}

    def test_retry_rules_only_name_current_ci_journeys(self):
        self.assertLessEqual(ui.TRANSIENT.keys(), set(ui.selected_tests(ui.CI_SUITES)))
        for case, messages in ui.TRANSIENT.items():
            for message in messages:
                with self.subTest(case=case, message=message):
                    self.summary["testFailures"] = [self.issue(case, message)]
                    failed = dict(self.case(case), result="Failed")
                    selected = [case, self.stable, "control"]
                    self.assertEqual(ui.retry_selection(selected, [failed, self.case(self.stable),
                                                                    self.case("control")], self.summary), [case])

    def test_retired_failures_remain_required_and_no_longer_trigger_retries(self):
        for case, error in (("testAlbumArtworkReturnsToShelfGridAndList", "failed - Back did not restore the previous view"),
                            ("testDashboardLoadingCardGeometry", "XCTAssertTrue failed - Held dashboard did not load")):
            self.assertIn(case, ui.selected_tests(ui.CI_SUITES))
            records = [dict(self.case(case), result="Failed"), *self.first[1:]]
            summary = dict(self.summary, testFailures=[self.issue(case, error)])
            with self.assertRaisesRegex(RuntimeError, case):
                ui.retry_selection([case, *self.selection[1:]], records, summary)

    def test_result_mismatch_identifies_missing_and_extra_even_when_counts_match(self):
        for extra in ("unexpected", self.stable):
            records = [self.case(self.failed), self.case(self.stable), self.case(extra)]
            for check in (ui.verify, lambda rows, tests: ui.retry_selection(tests, rows, self.summary)):
                with self.assertRaisesRegex(RuntimeError, f"Missing .*{self.guard}.*Unexpected or duplicate .*{extra}"):
                    check(records, self.selection)
        for names in ([], [self.stable, self.stable]):
            with self.assertRaisesRegex(RuntimeError, "Empty or duplicate"):
                ui.verify([self.case(name) for name in names], names)

    def test_snapshot_stall_is_scoped_to_the_case_and_cannot_hide_another_failure(self):
        timeline = "testTimelineReturnsToTheSameScrolledAlbumList"
        selected = [timeline, self.stable, self.guard]
        records = [dict(self.case(name), result="Failed" if name != self.stable else "Passed")
                   for name in selected]
        timeout = "Failed to get matching snapshots: Timed out while evaluating UI query."
        issues = [self.issue(name, timeout) for name in (self.guard, timeline)]
        summary = dict(self.summary, failedTests=2, passedTests=1, testFailures=issues)
        self.assertEqual(ui.retry_selection(selected, records[::-1], summary), [timeline, self.guard])
        for text in ("dev.jukebox.ios crashed", "XCTAssertTrue failed", timeout + " Extra failure"):
            mixed = dict(summary, testFailures=[*issues, self.issue(timeline, text)])
            with self.assertRaises(RuntimeError):
                ui.retry_selection(selected, records, mixed)
        with self.assertRaises(RuntimeError):
            ui.retry_selection(self.selection, self.first,
                               dict(self.summary, testFailures=[self.issue(self.failed, timeout)]))

    def test_rejects_missing_duplicate_unexpected_skipped_and_inconsistent_results(self):
        for records in ([], self.first[:-1], [*self.first, self.first[1]],
                        [*self.first[:-1], self.case("unexpected")],
                        [*self.first[:-1], dict(self.first[-1], result="Skipped")],
                        [*self.first[:-1], dict(self.first[-1], result="Failed")]):
            with self.assertRaises(RuntimeError):
                ui.retry_selection(self.selection, records, self.summary)
        for key, value in (("result", "Passed"), ("totalTestCount", 4), ("passedTests", 3),
                           ("failedTests", 2), ("skippedTests", 1), ("expectedFailures", 1),
                           ("failedTests", True), ("skippedTests", None), ("expectedFailures", False),
                           ("testFailures", [])):
            with self.assertRaises(RuntimeError):
                ui.retry_selection(self.selection, self.first, dict(self.summary, **{key: value}))

    def test_unrelated_assertion_in_the_same_case_stays_red(self):
        issue, = self.summary["testFailures"]
        for extra in (dict(issue, testName=self.guard), dict(issue, targetName="OtherTests"),
                      dict(issue, testIdentifierString="Other/test()"), dict(issue, failureText="XCTAssertEqual failed"),
                      dict(issue, failureText=ui.KEYBOARD + " after a crash")):
            with self.assertRaises(RuntimeError):
                ui.retry_selection(self.selection, self.first, dict(self.summary, testFailures=[issue, extra]))

    def test_two_failures_are_selected_once_in_original_order_even_if_xcode_reorders_results(self):
        self.first[-1]["result"] = "Failed"
        self.summary.update(failedTests=2, passedTests=1)
        self.summary["testFailures"].insert(0, self.issue(self.guard, "XCTAssertTrue failed - music-category-Playlists"))
        self.assertEqual(ui.retry_selection(self.selection, self.first[::-1], self.summary),
                         [self.failed, self.guard])

    def test_retry_retains_original_build_and_device_and_checks_only_failures(self):
        command = ["test-without-building", "-xctestrun", "same", "-destination", "id=phone"]
        passed = [self.case(self.failed)]
        for result in (passed, [], [*passed, self.case(self.guard)], passed * 2,
                       [dict(passed[0], result="Failed")]):
            with patch.object(ui, "xcode", side_effect=[ui.TestFailure("one"), "two"]) as launch, \
                    patch.object(ui, "output", side_effect=[self.first, self.summary, result]) as read, \
                    patch.dict(ui.os.environ, {"GITHUB_STEP_SUMMARY": ""}), patch("builtins.print"):
                if result == passed:
                    ui.run_tests(command, Path("same"), self.selection, True)
                else:
                    with self.assertRaises(RuntimeError):
                        ui.run_tests(command, Path("same"), self.selection, True)
                first, retry = [c.args[0] for c in launch.call_args_list]
                self.assertEqual(first[:-3], command)
                self.assertEqual(retry, command + [first[-3]])
                self.assertEqual([c.args[-1] for c in read.call_args_list], ["one", "one", "two"])

    def test_persistent_failures_local_runs_and_build_errors_do_not_get_extra_attempts(self):
        for enabled, error, count in ((True, ui.TestFailure("first"), 2),
                                      (False, ui.TestFailure("first"), 1), (True, SystemExit(65), 1)):
            with patch.object(ui, "xcode", side_effect=error) as launch, \
                    patch.object(ui, "output", side_effect=[self.first, self.summary]), patch("builtins.print"), \
                    self.assertRaises(SystemExit):
                ui.run_tests(["test-without-building"], Path("same"), self.selection, enabled)
            self.assertEqual(launch.call_count, count)

    def test_no_reuse_of_the_first_result_even_if_reported_as_a_pass(self):
        with patch.object(ui, "xcode", side_effect=[ui.TestFailure("one"), "one"]), \
                patch.object(ui, "output", side_effect=[self.first, self.summary]), patch("builtins.print"), \
                self.assertRaisesRegex(RuntimeError, "new result"):
            ui.run_tests(["test-without-building"], Path("same"), self.selection, True)

    def test_xcode_status_and_failure_records_must_agree(self):
        failed = "Test Case 'fixture' failed (1.0 seconds)."
        for code, lines, eligible in [(65, [failed], True), (70, [failed], False),
                                      (65, ["Testing failed:", failed], False),
                                      (65, [failed, "xcodebuild: error: transport lost"], False),
                                      (65, ["Runner crashed"], False)]:
            with self.subTest(lines=lines, code=code), patch("subprocess.Popen") as launch, patch("builtins.print"):
                process = launch.return_value.__enter__.return_value
                process.stdout, process.returncode = lines, code
                with self.assertRaises(SystemExit) as error:
                    ui.xcode(["test-without-building"], Path("same"))
                self.assertEqual(isinstance(error.exception, ui.TestFailure), eligible)

    def test_retry_cannot_consume_an_external_build_or_change_repeat_semantics(self):
        for options in ([], ["--prepare-ci-simulator", "--xctestrun", "old"],
                        ["--prepare-ci-simulator", "--repeat", "2"], ["--prepare-ci-simulator", "--build-only"]):
            with patch("sys.argv", ["ui_test", "--retry-flakes", *options]), patch("sys.stderr"), \
                    patch.object(ui, "execute") as execute, self.assertRaises(SystemExit):
                ui.main()
            execute.assert_not_called()
