from datetime import datetime, timedelta, timezone
import json
import os
from pathlib import Path
from tempfile import TemporaryDirectory
from threading import Event
from types import SimpleNamespace
import unittest
from unittest.mock import patch
from uuid import uuid4

from tools import simulator_health as health, ui_test


class SimulatorHealthTests(unittest.TestCase):
    def setUp(self):
        temp = TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.folder = Path(temp.name)
        self.incidents = {}
        self.device = str(uuid4()).upper()
        self.other = str(uuid4()).upper()
        self.patch(patch.object(health, "REPORTS", self.folder))
        self.patch(patch.dict(os.environ, GITHUB_ACTIONS="false"))
        self.patch(patch.object(health, "POLL_SECONDS", 0.01))
        self.patch(patch("sys.stderr"))
        self.run_command = self.patch(patch("subprocess.run"))

    def patch(self, patcher):
        self.addCleanup(patcher.stop)
        return patcher.start()

    def report(self, name, udid=None, **changes):
        meta = {"bug_type": "309", "incident_id": str(self.incidents.setdefault(name, uuid4()))}
        captured = datetime.now(timezone.utc).strftime("%Y-%m-%d %H:%M:%S.%f %z")
        data = {"captureTime": captured, "parentProc": "launchd_sim", "procName": "PosterBoard",
                "coalitionName": "com.apple.CoreSimulator.SimDevice." + (udid or self.device)}
        path = self.folder / f"PosterBoard-{name}.ips"
        path.write_text(json.dumps(meta) + '\n' + json.dumps({**data, **changes}, indent=2))
        return path

    def test_only_recent_simulator_reports_for_exact_device_count(self):
        match = self.report("one", self.device.lower())
        self.report("host", parentProc="launchd")
        self.report("app", procName="Jukebox")
        self.report("guest", self.other)
        self.report("prefix", self.device + "-other")
        self.report("partial").write_text('{"bug_type":"309"}\n{')
        self.report("malformed").write_text('{"bug_type":"309"}\n[]')
        (self.folder / "PosterBoard-alias.ips").symlink_to(match)
        diagnostic = self.report("diagnostic")
        diagnostic.write_text(diagnostic.read_text().replace('"309"', '"298"'))
        os.utime(self.report("old"), (1, 1))
        seen = set()
        self.assertEqual(health.posterboard_reports(self.device, self.folder, seen), {self.incidents["one"]})
        self.assertEqual(health.posterboard_reports(self.device, self.folder, seen), set())
        self.report("partial")
        self.assertEqual(health.posterboard_reports(self.device, self.folder, seen), {self.incidents["partial"]})

    def test_repeat_crash_prevents_launch_without_touching_running_devices(self):
        self.report("first")
        self.report("second")
        for owned in (True, False):
            with self.assertRaisesRegex(RuntimeError, "PosterBoard"):
                with health.check_simulator(self.device, owned=owned):
                    self.fail("The run must not start")
        self.run_command.assert_not_called()

    def test_new_report_stops_only_the_owned_target_once(self):
        self.report("previous")
        stopped = Event()
        self.run_command.side_effect = lambda *a, **kw: stopped.set()
        with self.assertRaisesRegex(RuntimeError, self.device):
            with health.check_simulator(self.device, owned=True) as ensure_running:
                self.report("new")
                self.assertTrue(stopped.wait(3))
                with patch("subprocess.Popen") as launch, self.assertRaisesRegex(RuntimeError, "PosterBoard"):
                    ui_test.xcode(["test"], ensure_running=ensure_running)
                launch.assert_not_called()
        self.run_command.assert_called_once_with(
            ["xcrun", "simctl", "shutdown", self.device], timeout=30, check=True)

    def test_updated_copy_of_an_existing_report_does_not_stop_the_run(self):
        original = self.report("old")
        (self.folder / "PosterBoard-renamed.ips").write_bytes(original.read_bytes())
        with health.check_simulator(self.device, owned=True):
            self.report("old", version=2)
            earlier = datetime.now(timezone.utc) - timedelta(minutes=1)
            self.report("delayed", captureTime=earlier.strftime("%Y-%m-%d %H:%M:%S.%f %z"))
        self.run_command.assert_not_called()

    def test_report_written_at_exit_fails_run_and_rejects_non_device_targets(self):
        with self.assertRaises(ValueError):
            with health.check_simulator("all", owned=True):
                self.fail("Expected a single UUID")
        with patch.object(health, "POLL_SECONDS", 60), self.assertRaisesRegex(RuntimeError, "PosterBoard"):
            with health.check_simulator(self.device, owned=True):
                self.report("after")
        self.run_command.assert_called_once_with(
            ["xcrun", "simctl", "shutdown", self.device], timeout=30, check=True)

    def test_unrelated_crash_and_test_error_leave_guest_alone(self):
        with self.assertRaisesRegex(RuntimeError, "fixture failure"):
            with health.check_simulator(self.device, owned=True):
                self.report("other", self.other)
                raise RuntimeError("fixture failure")
        self.run_command.assert_not_called()

    def test_existing_or_automatic_guest_is_never_stopped(self):
        with health.check_simulator(self.device, owned=False):
            self.report("existing")
        self.run_command.assert_not_called()

    def test_hosted_run_skips_local_reports(self):
        with patch.dict(os.environ, GITHUB_ACTIONS="true"), patch.object(health, "posterboard_reports") as read:
            with health.check_simulator(self.device, owned=True):
                pass
        read.assert_not_called()
        self.run_command.assert_not_called()

    def test_runner_monitors_only_explicit_initially_stopped_destination(self):
        for state, request, expected in [("Booted", self.device, False), ("Shutdown", None, False),
                                         ("Shutdown", self.device, True)]:
            args = SimpleNamespace(derived_data=self.folder, build_only=False, simulator=request, repeat=1)
            row = {"isAvailable": True, "deviceTypeIdentifier": "iPhone", "name": "iPhone 17",
                   "udid": self.device, "state": state}
            devices = {"com.apple.CoreSimulator.SimRuntime.iOS-27-0": [row]}
            with patch.object(ui_test, "output", return_value={"devices": devices}), \
                    patch.object(ui_test, "check_simulator") as guard, \
                    patch.object(ui_test, "run_on_simulator", return_value="result"), patch("builtins.print"):
                self.assertEqual(ui_test.execute(args, ["test"]), "result")
            guard.assert_called_once_with(self.device, owned=expected)
