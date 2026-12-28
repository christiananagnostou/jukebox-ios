from contextlib import redirect_stdout
import io
from pathlib import Path
import sys
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch
from uuid import uuid4

from tools import ui_failed as failed


class FailedUITests(unittest.TestCase):
    one = "testDashboardLoadingCardGeometry"
    two = "testHomeFavoritesFiltersTheRegularMusicLibrary"
    three = "testLibraryLoadingReservesSongRowsAndLargeArtistGrid"

    def record(self, name, result):
        return f"2026-12-26T16:54:52.4511010Z Test Case '-[JukeboxUITests.JukeboxUITests {name}]' {result} (8.3 seconds).\n"

    def test_preview_uses_exact_job_and_excludes_passed_skipped_and_recovered_cases(self):
        log = "".join(self.record(name, result) for name, result in [
            (self.one, "failed"), (self.two, "passed"), (self.three, "failed"),
            (self.one, "passed"), ("testOther", "skipped")])
        job = b'{"status": "completed", "conclusion": "failure"}'
        with patch("subprocess.check_output", side_effect=[job, log.encode()]) as fetch, \
                patch("subprocess.call") as launch, redirect_stdout(io.StringIO()) as preview:
            failed.main(["123"])
        self.assertEqual([c.args[0][2] for c in fetch.call_args_list],
                         ["repos/{owner}/{repo}/actions/jobs/123", "repos/{owner}/{repo}/actions/jobs/123/logs"])
        launch.assert_not_called()
        self.assertEqual([line for line in preview.getvalue().splitlines() if line.startswith("test")], [self.three])

    def test_reproduction_from_a_hosted_log_uses_the_hosted_capture_mode(self):
        with patch.object(failed, "job_cases", return_value=[(self.one, "failed")]), \
                patch("subprocess.call", return_value=0) as run, redirect_stdout(io.StringIO()):
            failed.main(["123", "--simulator", str(uuid4())])
        self.assertIn("--no-captures", run.call_args.args[0])

    def test_bundle_reruns_only_failures_on_the_selected_simulator_and_propagates_status(self):
        with TemporaryDirectory() as base:
            bundle = Path(base, "First run.xcresult")
            bundle.mkdir()
            product = Path(base, "fixture.xctestrun")
            product.touch()
            device = str(uuid4())
            results = {"testNodes": [{"nodeType": "Test Case", "name": name + "()", "result": status}
                                      for name, status in [(self.one, "Failed"), (self.two, "Passed"),
                                                           (self.three, "Failed")]]}
            with patch.object(failed.ui_test, "output", return_value=results) as read, \
                    patch("subprocess.call", return_value=65) as launch, redirect_stdout(io.StringIO()):
                self.assertEqual(failed.main([str(bundle), "--simulator", device, "--xctestrun", str(product)]), 65)
            self.assertEqual(read.call_args.args[-1], str(bundle.resolve()))
            launch.assert_called_once_with(
                [sys.executable, "-B", "-m", "tools.ui_test", self.one, self.three, "--jobs", "1",
                 "--simulator", device, "--wait-for-boot", "--xctestrun", str(product.resolve())],
                cwd=failed.ui_test.ROOT)

    def test_empty_unknown_partial_or_injected_selections_do_not_expand_to_a_suite(self):
        for rows in [[], [(self.one, "Passed")], [(self.one, "failed"), (self.one, "started")],
                     [(self.one, "Failed"), ("testMissing", "Failed")], [("launch", "Failed")],
                     [("--list", "Failed")]]:
            with self.subTest(rows=rows), self.assertRaises(ValueError):
                failed.failed_names(rows)

    def test_active_successful_and_cancelled_jobs_never_launch(self):
        for job in [b'{"status":"in_progress"}', b'{"status":"completed","conclusion":"success"}',
                    b'{"status":"completed","conclusion":"cancelled"}']:
            with self.subTest(job=job), patch("subprocess.check_output", return_value=job) as fetch, \
                    patch("subprocess.call") as launch, patch("sys.stderr", io.StringIO()), self.assertRaises(SystemExit):
                failed.main(["123", "--simulator", str(uuid4())])
            self.assertEqual(fetch.call_count, 1)
            launch.assert_not_called()
