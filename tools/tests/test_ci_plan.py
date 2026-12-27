from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

from tools.ci_plan import ROOT, jobs, local_changes


class PlanTests(unittest.TestCase):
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
        self.assertEqual(len(jobs(["UITests/HomeTests.swift"])), 2)
        self.assertEqual(len(jobs(["App/Features/Library/Timeline.swift"])), 1)
        self.assertEqual(len(jobs(["App/Features/Library/Timeline.swift", "App/Shared.swift"])), 4)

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
