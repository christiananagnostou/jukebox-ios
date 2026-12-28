from contextlib import contextmanager
from datetime import datetime
import json
import os
from pathlib import Path
from stat import S_ISREG
import subprocess
import sys
from threading import Event, Thread
import time
from uuid import UUID


REPORTS = Path.home() / "Library/Logs/DiagnosticReports"
POLL_SECONDS = 4
REPORT_WINDOW = 24 * 60 * 60


def posterboard_reports(udid, folder, seen, *, since=0):
    target = f"com.apple.CoreSimulator.SimDevice.{udid}".casefold()
    cutoff = time.time() - REPORT_WINDOW
    matches = set()
    try:
        paths = list(folder.glob("PosterBoard-*.ips"))
    except OSError:
        return matches
    for path in paths:
        try:
            stat = path.lstat()
            version = (path.name, stat.st_mtime_ns, stat.st_size)
            if version in seen or stat.st_mtime < cutoff or not S_ISREG(stat.st_mode):
                continue
            with path.open(encoding="utf-8") as report:
                metadata = json.loads(report.readline())
                if not isinstance(metadata, dict) or str(metadata.get("bug_type")) != "309":
                    continue
                body = json.load(report)
            seen.add(version)
            if (not isinstance(body, dict) or body.get("parentProc") != "launchd_sim"
                    or body.get("procName") != "PosterBoard"
                    or str(body.get("coalitionName")).casefold() != target):
                continue
            captured = datetime.strptime(body["captureTime"], "%Y-%m-%d %H:%M:%S.%f %z")
            if captured.timestamp() >= max(cutoff, since):
                matches.add(UUID(str(metadata["incident_id"])))
        except (OSError, ValueError, TypeError, KeyError):
            continue
    return matches


@contextmanager
def check_simulator(udid, *, owned):
    if os.environ.get("GITHUB_ACTIONS") == "true":
        yield
        return
    started = time.time()
    seen = set()
    before = posterboard_reports(udid, REPORTS, seen)
    message = (f"PosterBoard crashed on simulator {udid}. "
               "Use a new disposable simulator. See tools/local-validation.md.")
    if len(before) >= 2:
        raise RuntimeError(message)
    if not owned:
        yield
        return

    device = str(UUID(str(udid))).upper()
    done = Event()
    crashed = Event()

    def ensure_running():
        if crashed.is_set():
            raise RuntimeError(message)

    def watch():
        while True:
            finished = done.wait(POLL_SECONDS)
            if posterboard_reports(device, REPORTS, seen, since=started) - before:
                crashed.set()
                print(message, file=sys.stderr, flush=True)
                try:
                    subprocess.run(["xcrun", "simctl", "shutdown", device], timeout=30, check=True)
                except (OSError, subprocess.SubprocessError) as error:
                    print(f"Check that simulator {device} stopped. {error}", file=sys.stderr)
                return
            if finished:
                return

    monitor = Thread(target=watch, daemon=True)
    monitor.start()
    try:
        yield ensure_running
    finally:
        done.set()
        monitor.join()
    ensure_running()
