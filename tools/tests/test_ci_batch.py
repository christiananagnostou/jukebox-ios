from contextlib import redirect_stdout
import io
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

from tools.ci_batch import combine, git, main, matrix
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
