from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

from tools.ci_plan import ROOT, jobs, local_changes
from tools.ui_test import CI_SUITES, selected_tests


class PlanTests(unittest.TestCase):
    def test_preview_reads_only_changed_test_files_and_matches_runnable_selections(self):
        for path in ("App/JukeboxApp.swift", "UITests/AccountTests.swift", "UITests/HomeTests.swift",
                     "App/Features/Player/Player.swift", "UITests/MediaTests.swift"):
            with self.subTest(path=path), patch("tools.ui_test.simulator_cases", side_effect=AssertionError):
                planned = jobs([path])
            self.assertTrue(planned)
            for check in planned:
                names, count = check.rsplit(" (", 1)
                self.assertEqual(count, f"{len(selected_tests(names.split()))} UI tests)")
        self.assertEqual(jobs(["App/JukeboxApp.swift"]),
                         [f"{name} ({len(cases)} UI tests)" for name, cases in CI_SUITES.items()])

    def test_workflow_triggers_and_counts(self):
        self.assertEqual(jobs(["Package.docs/x"]), [])
        self.assertEqual(len(jobs(["Package.resolved"])), 1)
        self.assertEqual(len(jobs(["App/One/Two/Nested.plist"])), 5)
        self.assertEqual(jobs(["README.md", "tools/tests/test_ci_plan.py"]), [])
        self.assertEqual(jobs(["tools/ui_ci.py", "tools/verify.py", "tools/ci_plan.py"]), ["Simulator build only"])
        self.assertEqual(len(jobs(["Tests/JukeboxCoreTests/Example.swift"])), 1)
        for path in ("App/Info.plist", "App/Resources/Example.plist", "Package.swift"):
            self.assertEqual(len(jobs([path])), 5)
            self.assertEqual(jobs([path], draft=True), [])
        self.assertEqual(len(jobs(["App/Features/Library/Timeline.swift"])), 1)
        self.assertEqual(len(jobs(["App/Features/Library/Timeline.swift", "App/Shared.swift"])), 4)

    def test_home_checks_share_a_job_up_to_the_largest_suite_then_split(self):
        limit = max(map(len, CI_SUITES.values()))
        launch = set(CI_SUITES["launch"])
        extra = sorted(set(selected_tests(CI_SUITES)) - launch)
        for total in (limit, limit + 1):
            cases = extra[:total - len(launch)]
            with self.subTest(total=total), patch("tools.ui_ci.fixture_cases", return_value=cases):
                planned = jobs(["UITests/HomeTests.swift"])
                self.assertEqual(len(planned), 1 if total == limit else 2)
                names = [check.rsplit(" (", 1)[0].split() for check in planned]
                self.assertCountEqual([case for group in names for case in selected_tests(group)],
                                      launch.union(cases))

    def test_local_entry_points_do_not_expand_a_runner_build_or_narrow_native_checks(self):
        commands = ["tools/ci_retry.py", "tools/local_batch.py", "tools/ui_failed.py"]
        runner = ["tools/ui_ci.py", "tools/tests/test_ci_plan.py", "README.md"]
        full = jobs(["App/JukeboxApp.swift"])
        self.assertEqual(len(full), 4)
        for additions in ([commands[0]], [commands[1]], [commands[2]], commands):
            with self.subTest(additions=additions):
                paths = runner + additions
                self.assertEqual(jobs(additions), [])
                self.assertEqual(jobs(paths), ["Simulator build only"])
                self.assertEqual(jobs(paths, draft=True), [])
                for other in ("tools/new.py", "tools/ci_batch.py", "App/Features/Library/Timeline.swift",
                              "App/JukeboxApp.swift", "UITests/AccountTests.swift"):
                    self.assertEqual(jobs([*paths, other]), full)
                self.assertEqual(jobs([*paths, "Package.swift"]), jobs(["Package.swift"]))

    def test_both_workflows_defer_macs_on_draft_and_wake_on_ready(self):
        for name, job in (("core-tests", "core"), ("library-timeline", "simulator")):
            workflow = (ROOT / ".github/workflows" / (name + ".yml")).read_text()
            self.assertIn("types: [opened, synchronize, reopened, ready_for_review, converted_to_draft]", workflow)
            self.assertIn(f"  {job}:\n    if: github.event_name != 'pull_request' || "
                          "github.event.pull_request.draft != true\n", workflow)
        self.assertEqual(jobs(["Tests/JukeboxCoreTests/Example.swift"], draft=True), [])
        self.assertEqual(jobs(["App/JukeboxApp.swift"], draft=True), [])

    def test_includes_committed_staged_unstaged_and_new_files_without_changing_the_index(self):
        with TemporaryDirectory() as tmp, patch("tools.ci_plan.ROOT", Path(tmp)):
            def git(*args):
                return subprocess.check_output(["git", *args], cwd=tmp)

            git("init", "-q")
            git("config", "user.name", "Fixture")
            git("config", "user.email", "fixture@example.invalid")
            git("config", "commit.gpgSign", "false")
            root = Path(tmp)
            (root / ".gitignore").write_text("ignored\n")
            (root / "before").touch()
            git("add", ".")
            git("commit", "-qm", "base")
            git("branch", "baseline")
            (root / "committed").touch()
            git("add", ".")
            git("commit", "-qm", "change")
            git("mv", "before", "after")
            (root / "space here").touch()
            (root / ".gitignore").write_text("ignored\nignored2\n")
            (root / "ignored").touch()
            status = git("status", "--porcelain")
            common, paths = local_changes("baseline")
            self.assertEqual(common, git("rev-parse", "baseline").decode().strip())
            self.assertEqual(paths, [".gitignore", "after", "before", "committed", "space here"])
            self.assertEqual(git("status", "--porcelain"), status)
