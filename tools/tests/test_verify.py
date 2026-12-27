import contextlib
import io
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import call, patch
from uuid import uuid4

from tools import verify


class VerifyTests(unittest.TestCase):
    def test_repeated_selections_share_one_run_per_target_in_request_order(self):
        with patch.object(verify.sys, "platform", "darwin"), patch.object(verify, "run") as run, \
                patch.object(verify, "parse_swift"), contextlib.redirect_stdout(io.StringIO()):
            verify.main(["--core", "BookGuideTests", "--ui", "accounts", "--core", "MediaCatalogTests",
                         "BookGuideTests", "--ui", "playback", "accounts"])
        self.assertEqual([c for c in run.call_args_list if c.args[0] in ("tools.core", "tools.ui_test")], [
            call("tools.core", "BookGuideTests", "MediaCatalogTests", "--jobs", "1"),
            call("tools.ui_test", "accounts", "playback", "--jobs", "1"),
        ])

    def test_invalid_requests_stop_before_core_or_preflight(self):
        for args in (["--core", "--core", "Book"], ["--core", "Book", "--core"],
                     ["--core=--help", "--core", "Book"], ["--core="], ["--ui=--help"],
                     ["--ui", "launch", "--simulator", str(uuid4()), "--ui", "catalog", "--simulator", str(uuid4())],
                     ["--core", "Book", "--ui", "mistyped", "--ui", "launch"]):
            with self.subTest(args=args), patch.object(verify.sys, "platform", "darwin"), patch("sys.stderr"), \
                    patch.object(verify, "parse_swift") as parse, patch.object(verify, "run") as run, \
                    self.assertRaises(SystemExit):
                verify.main(args)
            parse.assert_not_called()
            run.assert_not_called()

    def test_ready_stops_before_starting_the_next_native_job_on_a_changed_commit(self):
        for completed in (0, 1):
            revisions = [("head", "base")] * (completed + 1) + [("next", "base")]
            with self.subTest(completed=completed), patch.object(verify.sys, "platform", "darwin"), \
                    patch.object(verify, "revision", side_effect=revisions), patch("subprocess.run"), \
                    patch.object(verify, "parse_swift"), patch.object(verify, "run") as run, \
                    self.assertRaisesRegex(SystemExit, "changed during validation"):
                verify.main(["--ready", "--core", "Book", "--ui", "accounts", "--simulator", str(uuid4())])
            native = [c.args[0] for c in run.call_args_list if c.args[0] in ("tools.core", "tools.ui_test")]
            self.assertEqual(native, ["tools.core"] * completed)

    @patch.object(verify.sys, "platform", "darwin")
    @patch.object(verify, "parse_swift")
    @patch.object(verify, "run")
    def test_ready_checks_a_stable_commit_and_forwards_focused_tests(self, run, parse):
        with tempfile.TemporaryDirectory() as tmp, patch.object(verify, "ROOT", Path(tmp)):
            def git(*args):
                return subprocess.check_output(["git", *args], cwd=tmp).decode().strip()

            git("init", "-q")
            git("config", "user.name", "Fixture")
            git("config", "user.email", "fixture@example.invalid")
            git("config", "commit.gpgSign", "false")
            git("commit", "-qm", "base", "--allow-empty")
            base = git("rev-parse", "HEAD")
            git("update-ref", "refs/remotes/origin/main", base)
            git("commit", "-qm", "edit", "--allow-empty")
            head = git("rev-parse", "HEAD")
            device = str(uuid4())
            with contextlib.redirect_stdout(io.StringIO()) as log:
                verify.main(["--ready", "--core", "BookGuideTests", "--ui", "testListeningDashboard",
                             "--simulator", device])
            self.assertIn(head, log.getvalue())
            self.assertIn(base, log.getvalue())
            self.assertEqual(run.call_args_list[0], call("tools.ci_plan", "--base", base))
            self.assertIn(call("tools.comments", "--base", base), run.call_args_list)
            self.assertEqual(run.call_args_list[-2:], [
                call("tools.core", "BookGuideTests", "--jobs", "1"),
                call("tools.ui_test", "testListeningDashboard", "--jobs", "1", "--simulator", device,
                     "--no-captures"),
            ])
            self.assertEqual(git("status", "--porcelain"), "")
            parse.side_effect = lambda: git("commit", "-qm", "another edit", "--allow-empty")
            with self.assertRaisesRegex(SystemExit, "changed during validation"):
                verify.main(["--ready"])
            parse.side_effect = lambda: (Path(tmp) / "new.swift").touch()
            with self.assertRaisesRegex(SystemExit, "Uncommitted"):
                verify.main(["--ready"])
            parse.reset_mock()
            git("add", "new.swift")
            with self.assertRaisesRegex(SystemExit, "Uncommitted"):
                verify.main(["--ready"])
            parse.assert_not_called()

    def test_ready_rejects_implicit_devices_and_incomplete_checks_before_running(self):
        for flags in (["--ready", "--ui", "launch"], ["--syntax-only", "--ready"], ["--syntax-only", "--core"]):
            with self.subTest(flags=flags), patch("sys.stderr"), patch.object(verify, "revision") as revision, \
                    patch.object(verify, "parse_swift") as parse, self.assertRaises(SystemExit):
                verify.main(flags)
            revision.assert_not_called()
            parse.assert_not_called()

    def test_parses_all_targets_and_core_tests_without_launching_other_checks(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            tests = root / "Tests/JukeboxCoreTests/Examples"
            tests.mkdir(parents=True)
            case = tests / "Untracked.swift"
            case.touch()
            with patch.object(verify, "ROOT", root), patch.object(verify, "sources",
                    side_effect=lambda target: [root / f"{target}.swift"]), \
                    patch("subprocess.run") as run, contextlib.redirect_stdout(io.StringIO()):
                verify.main(["--syntax-only"])
            run.assert_called_once()
            command = run.call_args.args[0]
            self.assertEqual(command[:3], ["swiftc", "-frontend", "-parse"])
            self.assertTrue(run.call_args.kwargs["check"])
            expected = [root / f"{target}.swift" for target in verify.TARGETS] + [case]
            self.assertCountEqual(command[-len(expected):], expected)

    def test_syntax_error_prevents_native_work(self):
        with patch.object(verify.sys, "platform", "darwin"), patch.object(verify, "run") as run, \
                patch.object(verify, "parse_swift", side_effect=subprocess.CalledProcessError(1, "swiftc")):
            with self.assertRaises(subprocess.CalledProcessError):
                verify.main(["--core", "--ui", "launch"])
        run.assert_not_called()

    @patch.object(verify, "parse_swift")
    @patch.object(verify, "run")
    def test_default_is_local_and_native_runs_are_explicit(self, run, parse):
        device = str(uuid4())
        with patch.object(verify.sys, "platform", "darwin"), contextlib.redirect_stdout(io.StringIO()):
            verify.main([])
            self.assertEqual(run.call_args_list, [
                call("tools.app_transport"), call("tools.comments"),
                call("unittest", "discover", "-s", "tools/tests"),
                call("unittest", "tools.lint.test_swift_comments"),
            ])
            run.reset_mock()
            verify.main(["--core", "--ui", "accounts", "testListeningDashboard", "--simulator", device])
            self.assertEqual(run.call_args_list[-2:], [
                call("tools.core", "--quick", "--jobs", "1"),
                call("tools.ui_test", "accounts", "testListeningDashboard", "--jobs", "1", "--simulator", device),
            ])
