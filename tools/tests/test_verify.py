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
