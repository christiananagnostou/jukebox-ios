import argparse
import fcntl
import os
from pathlib import Path
import subprocess
import sys
import tempfile

from tools.project import ROOT


def main(arguments=None):
    parser = argparse.ArgumentParser(
        description="Run one low-priority Core or simulator check at a time across local worktrees.")
    parser.add_argument("runner", choices=("core", "ui"))
    parser.add_argument("options", nargs=argparse.REMAINDER, help="Arguments for tools.core or tools.ui_test")
    args = parser.parse_args(arguments)
    if "--" in args.options or any(option.startswith("--jobs") for option in args.options):
        parser.error("Local checks use one job. Pass options directly, without -- or --jobs.")

    path = Path(tempfile.gettempdir()) / f"jukebox-checks-{os.getuid()}.lock"
    with os.fdopen(os.open(path, os.O_CREAT | os.O_RDWR | os.O_NOFOLLOW, 0o600), "r+") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise SystemExit("Another local Jukebox check is running. Retry when it finishes.")
        pressure = subprocess.check_output(["sysctl", "-n", "kern.memorystatus_vm_pressure_level"])
        if pressure.strip() != b"1":
            raise SystemExit("Memory pressure is elevated. No check started.")
        module = "tools.core" if args.runner == "core" else "tools.ui_test"
        return subprocess.run([
            "nice", "-n", "15", sys.executable, "-B", "-m", module, *args.options, "--jobs", "1",
        ], cwd=ROOT).returncode


if __name__ == "__main__":
    sys.exit(main())
