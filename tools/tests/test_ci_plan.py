from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

from tools.ci_plan import jobs, local_changes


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
            self.assertEqual(len(jobs([path], draft=True)), 2)
        self.assertEqual(len(jobs(["UITests/HomeTests.swift"])), 2)
        self.assertEqual(len(jobs(["App/Features/Library/Timeline.swift"])), 1)
        self.assertEqual(len(jobs(["App/Features/Library/Timeline.swift", "App/Shared.swift"])), 4)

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
            self.assertEqual(local_changes("baseline"),
                             [".gitignore", "after", "before", "committed", "space here"])
            self.assertEqual(git("status", "--porcelain"), status)
