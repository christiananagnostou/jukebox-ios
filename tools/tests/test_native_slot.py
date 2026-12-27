import os
from pathlib import Path
import select
import subprocess
import sys
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

from tools.native_slot import main, native_slot
from tools.project import ROOT


class NativeSlotTests(unittest.TestCase):
    def setUp(self):
        tmp = TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.path = Path(tmp.name) / "slot"

    def start(self):
        process = subprocess.Popen([
            sys.executable, "-B", "-c",
            "from tools.native_slot import native_slot\n"
            f"with native_slot(path={str(self.path)!r}):\n"
            "    print('entered', flush=True)\n"
            "    input()\n",
        ], cwd=ROOT, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
        self.addCleanup(process.stdout.close)
        self.addCleanup(process.stdin.close)
        self.addCleanup(process.wait, timeout=5)
        self.addCleanup(process.kill)
        return process

    def message(self, process):
        self.assertTrue(select.select([process.stdout], [], [], 10)[0], "No signal from lock contender")
        return process.stdout.readline().strip()

    def test_second_process_waits_and_takes_over_when_the_owner_is_terminated(self):
        first = self.start()
        self.assertEqual(self.message(first), "entered")
        second = self.start()
        self.assertIn("Waiting", self.message(second))
        with self.assertRaises(BlockingIOError), native_slot(wait=False, path=self.path):
            self.fail("A second owner entered")
        first.kill()
        self.assertEqual(self.message(second), "entered")
        second.communicate("\n", timeout=5)
        self.assertEqual(second.returncode, 0)
        with native_slot(wait=False, path=self.path):
            pass

    def test_wait_time_excludes_execution_and_only_appears_after_contention(self):
        with patch("tools.native_slot.fcntl.flock", side_effect=[BlockingIOError(), None, None]), \
                patch("tools.native_slot.time.monotonic", side_effect=[2.0, 11.5]), patch("builtins.print") as log:
            with native_slot(path=self.path):
                log.assert_called_with("Waited 9.5s for the Jukebox native slot.", file=sys.stderr, flush=True)
            log.reset_mock()
            with native_slot(path=self.path):
                log.assert_not_called()

    def test_exception_releases_the_slot_and_links_are_rejected(self):
        with self.assertRaises(ValueError), native_slot(path=self.path):
            raise ValueError()
        with native_slot(wait=False, path=self.path):
            pass
        link = self.path.with_name("link")
        link.symlink_to(self.path)
        with self.assertRaises(OSError), native_slot(path=link):
            self.fail("A symlink was followed")

    def test_xcodebuild_receives_each_argument_and_inherits_the_lock(self):
        with patch("sys.argv", ["native_slot", "xcodebuild", "-jobs", "1", "a b"]), \
                patch("tools.native_slot.native_slot", return_value=native_slot(path=self.path)), \
                patch("os.set_inheritable") as inherit, patch("os.execvp") as execute:
            def check_descriptor(*_):
                inherit.assert_called_once()
                fd, enabled = inherit.call_args.args
                self.assertIs(enabled, True)
                self.assertTrue(os.path.samestat(os.fstat(fd), self.path.stat()))

            execute.side_effect = check_descriptor
            main()
            execute.assert_called_once_with("xcodebuild", ["xcodebuild", "-jobs", "1", "a b"])
