import json
import os
from pathlib import Path
import re
import subprocess

from tools.ui_test import CI_SUITES, ROOT, SUITES, expand_checks, fixture_cases, selected_tests


FOCUSED = {
    "accounts": ("App/Features/Connection/", "App/Acceptance/QuickConnectFixtureHTTP.swift",
                 "UITests/AccountTests.swift", "Sources/JukeboxCore/Connection/"),
    "media": ("App/Features/Media/", "UITests/MediaTests.swift", "Sources/JukeboxCore/Media/",
              "UITests/BookDownloadTests.swift", "UITests/BookFormatTests.swift", "UITests/BookReaderTests.swift"),
    "catalog": ("App/Features/Library/", "UITests/LibraryTests.swift", "UITests/TimelineTests.swift"),
    "playback": ("App/Features/Player/", "UITests/PlayerTests.swift", "UITests/QueueAndLyricsTests.swift",
                 "tools/session_check.py"),
    "launch": ("App/Features/Dashboard/", "UITests/HomeTests.swift"),
}

SETTINGS_HELPER_USERS = {
    "testRootHeaderNativeEdgesAndMenus", "testSearchDarkLargeFocusAndOrigin",
    "testPlayerAppearancePersistsAndSwitchesDuringLyrics",
}


def changes(head):
    if not head:
        return []
    merge = subprocess.run(
        ["git", "rev-list", "--parents", "-1", "HEAD"], text=True, capture_output=True, cwd=ROOT,
    )
    commits = merge.stdout.split()
    if merge.returncode or len(commits) != 3 or commits[2] != head:
        print("Cannot verify the PR merge parents. Running all simulator checks.")
        return []
    revision, base, _ = commits
    diff = subprocess.run(
        ["git", "diff", "--no-renames", "--name-only", "-z", base, revision, "--"],
        capture_output=True, cwd=ROOT,
    )
    if diff.returncode:
        print("Base revision unavailable. Running all simulator checks.")
        return []
    return [os.fsdecode(name) for name in diff.stdout.split(b"\0") if name]


def focused_checks(suite, paths):
    declared = set()
    for path in paths:
        if path.parts[0] != "UITests":
            continue
        source = ROOT / path
        if source.is_symlink() or not source.is_file():
            return list(CI_SUITES)
        declared.update(fixture_cases(source))
        if path == Path("UITests/AccountTests.swift"):
            declared.update(SETTINGS_HELPER_USERS)
    if not declared:
        return [suite]
    selected = set(SUITES[suite])
    extra = sorted(declared.intersection(expand_checks(CI_SUITES)) - selected)
    limit = max(map(len, CI_SUITES.values()))
    if len(selected) + len(extra) <= limit:
        return [" ".join([suite, *extra])]
    return [suite, *(" ".join(extra[i:i+limit]) for i in range(0, len(extra), limit))]


def groups(payload):
    if "schedule" in payload:
        return ["settings-listening library-controls"]
    pr = payload.get("pull_request")
    if not pr:
        checks = list(dict.fromkeys(payload.get("inputs", {}).get("check", "").split()))
        if checks:
            tests = selected_tests(checks)
            if len(checks) > 1 and len(tests) > max(map(len, CI_SUITES.values())):
                raise ValueError("Batch exceeds the largest CI group. Split it or leave check empty for full CI.")
            return [" ".join(checks)]
        return list(CI_SUITES)
    return pr_checks(changes(pr.get("head", {}).get("sha")), base="HEAD^1")


def build_number_only(base):
    path = ROOT / "App/Info.plist"
    if not base or path.is_symlink() or not path.is_file():
        return False
    try:
        old = subprocess.check_output(["git", "show", f"{base}:App/Info.plist"], cwd=ROOT, stderr=subprocess.DEVNULL)
        new = path.read_bytes()
    except (OSError, subprocess.CalledProcessError):
        return False
    version = rb"(<key>CFBundleVersion</key>\s*<string>)[0-9]+</string>"
    before, count = re.subn(version, rb"\1</string>", old)
    after, updated = re.subn(version, rb"\1</string>", new)
    return count == updated == 1 and old != new and before == after


def owned_by(suite, path):
    if suite == "media" and path.parent == Path("Tests/JukeboxCoreTests/Media"):
        return path.suffix == ".swift"
    return any(path.is_relative_to(owner) for owner in FOCUSED[suite])


def pr_checks(paths, base=None):
    tooling = {"tools/ui_ci.py", "tools/ui_test.py", "tools/ui_capture.py", "tools/core.py",
               "tools/verify.py", "tools/ci_plan.py",
               ".github/workflows/library-timeline.yml", ".github/workflows/core-tests.yml"}
    if not paths:
        return list(CI_SUITES)
    changed = [
        Path(p) for p in paths
        if p not in tooling and p != "tools/native_slot.py"
        and not p.startswith("tools/tests/") and not p.endswith(".md")
    ]
    local_commands = {Path("tools/ci_retry.py"), Path("tools/local_batch.py"), Path("tools/ui_failed.py")}
    if set(changed) <= local_commands:
        return []
    if len(changed) > 1 and Path("App/Info.plist") in changed and build_number_only(base):
        changed.remove(Path("App/Info.plist"))
    for suite in FOCUSED:
        if all(owned_by(suite, path) for path in changed):
            return focused_checks(suite, changed)
    return list(CI_SUITES)


def plan(checks):
    return checks or ["build"]


if __name__ == "__main__":
    payload = json.loads(Path(os.environ["GITHUB_EVENT_PATH"]).read_text())
    checks = plan(groups(payload))
    if payload.get("pull_request", {}).get("draft"):
        print("Draft. Simulator checks deferred until ready:", ", ".join(checks))
    else:
        print("Simulator selection:", ", ".join(checks))
    with Path(os.environ["GITHUB_OUTPUT"]).open("a") as output:
        print(f"checks={json.dumps(checks)}", file=output)
