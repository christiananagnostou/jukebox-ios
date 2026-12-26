import subprocess
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

from tools.local import main


class LocalCheckTests(unittest.TestCase):
    def setUp(self):
        directory = TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        temp = patch("tools.local.tempfile.gettempdir", return_value=directory.name)
        temp.start()
        self.addCleanup(temp.stop)

    def test_each_runner_receives_one_job_and_propagates_failures(self):
        for runner, module, options in (("core", "tools.core", ["--quick"]),
                                        ("ui", "tools.ui_test", ["accounts", "--repeat", "2"])):
            with self.subTest(runner=runner), patch("subprocess.check_output", return_value=b"1\n"), \
                    patch("subprocess.run") as run:
                run.return_value.returncode = 65
                self.assertEqual(main([runner, *options]), 65)
                command = run.call_args.args[0]
                self.assertEqual(command[:3], ["nice", "-n", "15"])
                self.assertEqual(command[4:], ["-B", "-m", module, *options, "--jobs", "1"])

    def test_pressure_or_concurrent_check_refuses_to_start_then_releases_the_slot(self):
        def competing_check(*args, **kwargs):
            with self.assertRaisesRegex(SystemExit, "Another local"):
                main(["ui", "accounts"])
            return subprocess.CompletedProcess(args, 0)

        with patch("subprocess.check_output", side_effect=[b"2", b"4", b"1", b"1"]), \
                patch("subprocess.run", side_effect=competing_check) as run:
            for _ in range(2):
                with self.assertRaisesRegex(SystemExit, "pressure"):
                    main(["core"])
            run.assert_not_called()
            self.assertEqual(main(["core"]), 0)
            self.assertEqual(main(["ui", "accounts"]), 0)
            self.assertEqual(run.call_count, 2)

    def test_cannot_override_the_job_limit(self):
        for options in (["--jobs", "3"], ["--jobs=3"], ["--jobs=2", "--"]):
            with patch("sys.stderr"), patch("subprocess.run") as run, self.assertRaises(SystemExit):
                main(["core", *options])
            run.assert_not_called()
