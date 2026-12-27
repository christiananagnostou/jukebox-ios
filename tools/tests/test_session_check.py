import json
from pathlib import Path
import plistlib
import subprocess
import tempfile
import unittest
from unittest.mock import call, patch
from uuid import uuid4

from tools.session_check import BUNDLE, run_session_check


class SessionCheckTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.app = Path(directory.name) / "Jukebox.app"
        self.app.mkdir()
        self.plist = self.app / "Info.plist"
        self.plist.write_bytes(plistlib.dumps({"CFBundleIdentifier": BUNDLE, "DTPlatformName": "iphonesimulator"}))
        self.report = Path(directory.name) / "Documents/session-events-report.json"
        self.report.parent.mkdir()
        self.udid, self.run_id = (str(uuid4()).upper() for _ in range(2))
        command = patch("tools.session_check.simctl", return_value=directory.name)
        self.simctl = command.start()
        self.addCleanup(command.stop)
        identifier = patch("tools.session_check.uuid4", return_value=self.run_id)
        identifier.start()
        self.addCleanup(identifier.stop)

    def test_requires_disposable_simulator_uuid_and_matching_build_before_install(self):
        with self.assertRaises(ValueError):
            run_session_check(self.udid, self.app)
        with self.assertRaises(ValueError):
            run_session_check("booted", self.app, disposable=True)
        for bundle, platform in [(BUNDLE, "iphoneos"), ("other", "iphonesimulator")]:
            self.plist.write_bytes(plistlib.dumps({"CFBundleIdentifier": bundle, "DTPlatformName": platform}))
            with self.assertRaises(ValueError):
                run_session_check(self.udid, self.app, disposable=True)
        self.simctl.assert_not_called()

    def test_waits_for_fresh_success_and_stops_the_muted_fixture(self):
        self.report.write_text(json.dumps({"run_id": "old", "finished": True}))
        fresh = json.dumps({"run_id": self.run_id, "finished": True})

        def update(_):
            self.report.write_text(fresh)

        with patch("tools.session_check.time.sleep", side_effect=update) as wait, patch("builtins.print"):
            run_session_check(self.udid, self.app, disposable=True)
            wait.assert_called_once()
        self.assertEqual(self.simctl.call_args_list, [
            call("get_app_container", self.udid, BUNDLE, "data"),
            call("launch", "--terminate-running-process", self.udid, BUNDLE,
                 "--fixture", "--muted", f"--session-check={self.run_id}"),
            call("terminate", self.udid, BUNDLE),
        ])

    def test_termination_cannot_mask_a_failed_launch(self):
        failure = subprocess.CalledProcessError(1, "terminate")
        self.simctl.side_effect = [str(self.app.parent), TimeoutError("launch"), failure]
        with patch("sys.stderr"), self.assertRaisesRegex(TimeoutError, "launch"):
            run_session_check(self.udid, self.app, disposable=True)
        self.simctl.assert_called_with("terminate", self.udid, BUNDLE)
        self.report.write_text(json.dumps({"run_id": self.run_id, "finished": True}))
        self.simctl.side_effect = [str(self.app.parent), "", failure]
        with self.assertRaises(subprocess.CalledProcessError):
            run_session_check(self.udid, self.app, disposable=True)

    def test_fails_closed_and_stops_after_incomplete_failed_or_missing_reports(self):
        with patch("tools.session_check.time.monotonic", side_effect=[0, 0, 91]), self.assertRaises(TimeoutError):
            run_session_check(self.udid, self.app, disposable=True)
        self.simctl.assert_called_with("terminate", self.udid, BUNDLE)
        for result in [{}, {"finished": 1}, {"finished": True, "failure": "reset"}]:
            self.simctl.reset_mock()
            self.report.write_text(json.dumps({"run_id": self.run_id, **result}))
            with self.assertRaises(RuntimeError):
                run_session_check(self.udid, self.app, disposable=True)
            self.simctl.assert_called_with("terminate", self.udid, BUNDLE)
