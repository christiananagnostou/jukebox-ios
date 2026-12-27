import json
from pathlib import Path
import plistlib
import subprocess
import sys
import time
from uuid import UUID, uuid4


BUNDLE = "dev.jukebox.ios"


def simctl(*args):
    return subprocess.check_output(["xcrun", "simctl", *args], text=True, timeout=60).strip()


def run_session_check(simulator, app, *, disposable=False):
    if disposable is not True:
        raise ValueError("Session checks require a disposable simulator")
    udid = str(UUID(str(simulator))).upper()
    info = plistlib.loads((app / "Info.plist").read_bytes())
    if info.get("CFBundleIdentifier") != BUNDLE or info.get("DTPlatformName") != "iphonesimulator":
        raise ValueError("Expected Jukebox for iOS Simulator")
    start = time.monotonic()
    run_id = str(uuid4()).upper()
    container = Path(simctl("get_app_container", udid, BUNDLE, "data"))
    if not container.is_absolute():
        raise RuntimeError("Missing Jukebox simulator data container")
    report = container / "Documents/session-events-report.json"
    finished = False
    try:
        simctl("launch", "--terminate-running-process", udid, BUNDLE,
               "--fixture", "--muted", f"--session-check={run_id}")
        deadline = time.monotonic() + 90
        while time.monotonic() < deadline:
            if report.is_file():
                result = json.loads(report.read_text())
                if result.get("run_id") == run_id:
                    if result.get("finished") is not True or "failure" in result:
                        raise RuntimeError(f"Audio session failed: {result.get('failure', 'incomplete report')}")
                    finished = True
                    break
            time.sleep(0.25)
        else:
            raise TimeoutError("No fresh audio session report")
    finally:
        try:
            simctl("terminate", udid, BUNDLE)
        except (subprocess.SubprocessError, OSError) as error:
            if finished:
                raise
            print(f"Simulator termination also failed: {error}", file=sys.stderr)
    print(f"Audio session passed in {time.monotonic() - start:.1f}s.", flush=True)
