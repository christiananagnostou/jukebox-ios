from contextlib import redirect_stdout
import io
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
from uuid import uuid4

from tools.ci_batch import combine, git, main, matrix
from tools.local_batch import main as local_batch
from tools.ui_test import CI_SUITES


class BatchTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.addCleanup(os.chdir, os.getcwd())
        os.chdir(directory.name)
        git("init", "-q", "-b", "main")
        git("config", "user.name", "Fixture")
        git("config", "user.email", "fixture@example.invalid")
        git("config", "commit.gpgSign", "false")
        self.base = self.commit("shared", "base")
        git("checkout", "-q", "--detach", self.base)
        self.one = self.commit("a", "first")
        git("checkout", "-q", "--detach", self.base)
        self.two = self.commit("b", "second")
        git("checkout", "-q", "--detach", self.base)

    def commit(self, name, text):
        Path(name).write_text(text)
        git("add", "--", name)
        git("commit", "-qm", text)
        return git("rev-parse", "HEAD")

    def test_repeatable_tree_and_no_changes_to_branches_index_or_worktree(self):
        Path("a-local-edit").write_text("keep")
        before = git("status", "--porcelain")
        candidate, tree = combine(self.base, [self.one, self.two])
        self.assertEqual((candidate, tree), combine(self.base, [self.one, self.two]))
        self.assertEqual(git("ls-tree", "--name-only", tree).split(), ["a", "b", "shared"])
        self.assertEqual(git("status", "--porcelain"), before)
        for ref in ("HEAD", "main"):
            self.assertEqual(git("rev-parse", ref), self.base)

    def test_checked_out_tree_must_match_and_leave_main_unchanged(self):
        heads = [self.one, self.two]
        _, tree = combine(self.base, heads)
        with patch.dict(os.environ, GITHUB_ACTIONS="true", GITHUB_SHA=self.base), redirect_stdout(io.StringIO()):
            with patch("sys.argv", ["ci_batch", "--checkout", "--expect-tree", self.base, *heads]), \
                    patch("sys.stderr", io.StringIO()), self.assertRaises(SystemExit):
                main()
            self.assertEqual(git("rev-parse", "HEAD"), self.base)
            with patch("sys.argv", ["ci_batch", "--checkout", "--expect-tree", tree, *heads]):
                main()
        self.assertEqual(git("rev-parse", "HEAD^{tree}"), tree)
        self.assertEqual(git("rev-parse", "main"), self.base)

    def test_conflicts_and_redundant_or_invalid_inputs_stop_planning(self):
        other = self.commit("a", "incompatible")
        with self.assertRaisesRegex(ValueError, "Cannot combine"):
            combine(self.base, [self.one, other])
        for heads in ([self.one], [self.one, self.one], [self.one, self.base],
                      [self.one, "HEAD"], [self.one, "--all"], [str(i) for i in range(6)]):
            with self.subTest(heads=heads), self.assertRaises(ValueError):
                combine(self.base, heads)

    def test_dirty_workspace_cannot_be_replaced(self):
        Path("a").write_text("uncommitted")
        with patch.dict(os.environ, GITHUB_ACTIONS="true", GITHUB_SHA=self.base), \
                patch("sys.argv", ["ci_batch", "--checkout", self.one, self.two]), \
                patch("sys.stderr", io.StringIO()), self.assertRaises(SystemExit):
            main()
        self.assertEqual(Path("a").read_text(), "uncommitted")

    def test_matrix_keeps_full_groups_and_one_audio_job(self):
        self.assertEqual(matrix(CI_SUITES), list(CI_SUITES))
        for suites in ({}, {"media": ["a"]}, {"now-playing": [], "media": ["a"]},
                       {"now-playing": ["a"], "media": ["a"]},
                       {"playback": ["a"], "now-playing": ["b"]}, {"playback": ["a"], "core": ["b"]}):
            with self.assertRaises(ValueError):
                matrix(suites)

    def test_ten_local_heads_share_one_verification_and_keep_the_original_worktree(self):
        git("update-ref", "refs/remotes/origin/main", self.base)
        heads = [self.one, self.two]
        for i in range(8):
            git("checkout", "-q", "--detach", self.base)
            heads.append(self.commit(f"feature-{i}", str(i)))
        git("checkout", "-q", "--detach", self.base)
        Path("uncommitted").write_text("keep")
        directory = Path.cwd() / "candidate"
        simulator = "09772a59-493b-4d0b-895b-aa581930cb59"
        base_status = git("status", "--porcelain")
        with redirect_stdout(io.StringIO()) as log:
            local_batch(heads)
            self.assertEqual(git("status", "--porcelain"), base_status)
            tree = log.getvalue().split()[-1]
            with patch("tools.local_batch.run") as verify:
                local_batch([*heads, "--checkout", str(directory), "--run", "--expect-tree", tree,
                             "--core", "Book", "Book", "--ui", "launch", "--core", "Album", "--ui", "media", "media",
                             "--simulator", simulator])
                verify.assert_called_once()
                self.assertEqual(verify.call_args.kwargs, {"cwd": directory, "check": True})
                self.assertEqual(verify.call_args.args[0][1:], [
                    "-B", "-m", "tools.verify", "--ready", "--core", "Book", "Album", "--ui", "launch",
                    "media", "--simulator", simulator,
                ])
        self.assertEqual(git("-C", str(directory), "rev-parse", "HEAD^{tree}"), tree)
        self.assertEqual(git("rev-parse", "HEAD"), self.base)
        self.assertEqual(Path("uncommitted").read_text(), "keep")
        with self.assertRaises(ValueError):
            combine(self.base, heads)

    def test_filters_cannot_become_options_in_the_next_command(self):
        for check in ("--core=--help", "--ui=--help", "--core=", "--ui="):
            with self.subTest(check=check), patch("tools.local_batch.commit") as commit, patch("sys.stderr"), \
                    self.assertRaises(SystemExit):
                local_batch([self.one, self.two, "--checkout", "candidate", "--run", "--simulator", str(uuid4()),
                             "--ui", "launch", "--core", "Book", check])
            commit.assert_not_called()

    def test_local_batch_refuses_dangerous_or_stale_inputs_before_checkout(self):
        git("update-ref", "refs/remotes/origin/main", self.base)
        old = git("worktree", "list")
        for options in (["--checkout", "."], ["--run"], ["--ui", "launch"],
                        ["--checkout", "other", "--run", "--core", "--core", "Book"],
                        ["--checkout", "other", "--run", "--ui", "launch"],
                        ["--checkout", "other", "--expect-tree", "wrong"]):
            with patch("sys.stderr", io.StringIO()), redirect_stdout(io.StringIO()), self.assertRaises(SystemExit):
                local_batch([self.one, self.two, *options])
        self.assertEqual(git("worktree", "list"), old)

    def test_changed_local_head_invalidates_a_completed_run(self):
        git("update-ref", "refs/remotes/origin/main", self.base)
        git("branch", "topic", self.one)
        with patch("tools.local_batch.run", side_effect=lambda *_, **kw: git("branch", "-f", "topic", self.two)), \
                patch("sys.stderr", io.StringIO()) as err, redirect_stdout(io.StringIO()), self.assertRaises(SystemExit):
            local_batch(["topic", self.two, "--checkout", "candidate", "--run"])
        self.assertIn("Base or branch changed", err.getvalue())
