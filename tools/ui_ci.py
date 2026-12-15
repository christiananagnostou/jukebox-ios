import json
import os
from pathlib import Path
import subprocess

from tools.ui_test import CI_SUITES, ROOT, selected_tests


FOCUSED = {
    "accounts": ("App/Features/Connection/", "App/Acceptance/QuickConnectFixtureHTTP.swift",
                 "UITests/AccountTests.swift", "Sources/JukeboxCore/Connection/"),
    "media": ("App/Features/Media/", "UITests/MediaTests.swift", "Sources/JukeboxCore/Media/"),
    "catalog": ("App/Features/Library/", "UITests/LibraryTests.swift", "UITests/TimelineTests.swift"),
    "playback": ("App/Features/Player/", "UITests/PlayerTests.swift", "UITests/QueueAndLyricsTests.swift"),
    "launch": ("App/Features/Dashboard/", "UITests/HomeTests.swift"),
}


def changes(base):
    if not base:
        return []
    diff = subprocess.run(
        ["git", "diff", "--no-renames", "--name-only", "-z", base, "HEAD", "--"],
        capture_output=True, cwd=ROOT,
    )
    if diff.returncode:
        print("Base revision unavailable. Running all simulator checks.")
        return []
    return [os.fsdecode(name) for name in diff.stdout.split(b"\0") if name]


def groups(payload):
    pr = payload.get("pull_request")
    if not pr:
        check = payload.get("inputs", {}).get("check", "").strip()
        if check:
            selected_tests([check])
            return [check]
        return list(CI_SUITES)
    if pr["draft"]:
        return []
    paths = changes(pr["base"]["sha"])
    tooling = {"tools/ui_ci.py", "tools/ui_test.py", "tools/core.py",
               ".github/workflows/library-timeline.yml", ".github/workflows/core-tests.yml"}
    if not paths:
        return list(CI_SUITES)
    changed = [Path(p) for p in paths if p not in tooling and not p.startswith("tools/tests/")
               and not p.endswith(".md")]
    if not changed:
        return []
    for suite, owners in FOCUSED.items():
        if all(any(path.is_relative_to(owner) for owner in owners) for path in changed):
            return [suite]
    return list(CI_SUITES)


def plan(checks):
    if len(checks) == 1:
        return checks[0], []
    return "", checks


if __name__ == "__main__":
    checks = groups(json.loads(Path(os.environ["GITHUB_EVENT_PATH"]).read_text()))
    print("Simulator selection:", ", ".join(checks) or "compile both targets only")
    inline, matrix = plan(checks)
    with Path(os.environ["GITHUB_OUTPUT"]).open("a") as output:
        print(f"inline={inline}", file=output)
        print(f"groups={json.dumps(matrix)}", file=output)
