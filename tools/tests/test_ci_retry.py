import io
import unittest
from unittest.mock import call, patch

from tools.ci_retry import recover, UNASSIGNED


class HostedRetryTests(unittest.TestCase):
    def setUp(self):
        self.run = dict(id=7, run_attempt=2, event="pull_request", path=".github/workflows/library-timeline.yml",
                        head_repository={"id": 1}, repository={"id": 1}, pull_requests=[{"number": 80}],
                        status="completed", conclusion="cancelled", head_sha="abc", html_url="example")
        self.pr = dict(state="open", draft=False, base={"ref": "main"}, head={"sha": "abc"})
        self.job = dict(id=11, name="simulator (launch)", status="completed", conclusion="cancelled",
                        runner_id=0, steps=[], run_attempt=2)
        self.notes = [{"annotation_level": "failure", "message": UNASSIGNED}]
        self.jobs = [dict(self.job, name="plan", conclusion="success"), self.job]
        api = patch("tools.ci_retry.github", side_effect=self.response)
        self.api = api.start()
        self.addCleanup(api.stop)
        output = patch("sys.stdout", new_callable=io.StringIO)
        output.start()
        self.addCleanup(output.stop)

    def response(self, path, *, post=False):
        return {"actions/runs/7": self.run,
                "actions/runs/7/jobs?per_page=100": dict(total_count=len(self.jobs), jobs=self.jobs),
                "check-runs/11/annotations": self.notes, "check-runs/12/annotations": self.notes,
                "pulls/80": self.pr, "actions/runs/7/rerun-failed-jobs": None}[path]

    def writes(self):
        return [action for action in self.api.call_args_list if action.kwargs.get("post")]

    def test_preview_and_one_retry_for_two_unassigned_jobs(self):
        self.jobs.append(dict(self.job, name="simulator (catalog)", id=12))
        recover(7, 0, False)
        self.assertEqual(self.writes(), [])
        recover(7, 0, True)
        self.assertEqual(self.writes(), [call("actions/runs/7/rerun-failed-jobs", post=True)])

    def test_never_retries_a_test_failure_or_a_started_or_superseded_job(self):
        for change in [dict(conclusion="failure"), dict(steps=[{}]), dict(runner_id=5),
                       dict(run_attempt=1), dict(name="comments"), dict(status="queued")]:
            with self.subTest(change), patch.dict(self.job, change), self.assertRaises(ValueError):
                recover(7, 0, True)
        self.notes.clear()
        with self.assertRaises(ValueError):
            recover(7, 0, True)
        self.notes.append(dict(annotation_level="failure", message="Cancelled by user"))
        with self.assertRaises(ValueError):
            recover(7, 0, True)
        self.assertEqual(self.writes(), [])

    def test_mixed_cancellation_and_real_failure_stops_the_whole_retry(self):
        self.jobs.append(dict(self.job, id=12, name="simulator (catalog)", conclusion="failure"))
        with self.assertRaisesRegex(ValueError, "catalog"):
            recover(7, 0, True)
        self.assertEqual(self.writes(), [])

    def test_aborts_for_stale_head_draft_closed_or_unrelated_workflow(self):
        for change in [dict(head={"sha": "next"}), dict(draft=True), dict(state="closed"),
                       dict(base={"ref": "release"})]:
            with self.subTest(change), patch.dict(self.pr, change), self.assertRaises(ValueError):
                recover(7, 0, True)
        for change in [dict(event="push"), dict(path="other"), dict(head_repository={"id": 2}),
                       dict(pull_requests=[])]:
            with self.subTest(change), patch.dict(self.run, change), self.assertRaises(ValueError):
                recover(7, 0, True)
        self.assertEqual(self.writes(), [])

    def test_limit_and_unchanged_attempt_are_checked_before_posting(self):
        with patch.dict(self.run, status="queued"), self.assertRaises(ValueError):
            recover(7, 0, True)
        self.api.side_effect = [self.run, dict(total_count=3, jobs=self.jobs)]
        with self.assertRaisesRegex(ValueError, "Incomplete"):
            recover(7, 0, True)
        self.api.side_effect = [self.run, dict(total_count=2, jobs=self.jobs), self.notes,
                                self.pr, dict(self.run, run_attempt=3)]
        with self.assertRaisesRegex(ValueError, "Another attempt"):
            recover(7, 0, True)
        self.assertEqual(self.writes(), [])

    def test_wait_for_siblings_ends_on_success_without_posting(self):
        self.job["conclusion"] = "success"
        self.api.side_effect = [dict(self.run, status="in_progress"), dict(self.run, conclusion="success"),
                                dict(total_count=2, jobs=self.jobs), self.pr]
        with patch("tools.ci_retry.time.sleep") as pause:
            recover(7, 10, True)
        pause.assert_called_once_with(120)
        self.assertEqual(self.writes(), [])

    def test_success_requires_current_ready_pr_and_completed_native_checks(self):
        self.run["conclusion"] = "success"
        self.job["conclusion"] = "success"
        for change in [dict(head={"sha": "new"}), dict(draft=True), dict(state="closed")]:
            with self.subTest(change), patch.dict(self.pr, change), self.assertRaises(ValueError):
                recover(7, 0, False)
        for change in [dict(conclusion="skipped"), dict(run_attempt=1), dict(status="queued"),
                       dict(conclusion="cancelled"), dict(name="plan")]:
            with self.subTest(change), patch.dict(self.job, change), self.assertRaises(ValueError):
                recover(7, 0, True)
        self.jobs.pop()
        with self.assertRaises(ValueError):
            recover(7, 0, False)
        self.run["path"] = ".github/workflows/core-tests.yml"
        self.jobs[0]["name"] = "core"
        recover(7, 0, True)
        self.jobs.clear()
        with self.assertRaises(ValueError):
            recover(7, 0, False)
        self.assertEqual(self.writes(), [])
