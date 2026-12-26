import json
import os
from pathlib import Path
import subprocess

from tools.ui_test import CI_SUITES, ROOT, fixture_cases, selected_tests


FOCUSED = {
    "accounts": ("App/Features/Connection/", "App/Acceptance/QuickConnectFixtureHTTP.swift",
                 "UITests/AccountTests.swift", "Sources/JukeboxCore/Connection/"),
    "media": ("App/Features/Media/", "UITests/MediaTests.swift", "Sources/JukeboxCore/Media/"),
    "catalog": ("App/Features/Library/", "UITests/LibraryTests.swift", "UITests/TimelineTests.swift"),
    "playback": ("App/Features/Player/", "UITests/PlayerTests.swift", "UITests/QueueAndLyricsTests.swift",
                 "tools/session_check.py"),
    "launch": ("App/Features/Dashboard/", "UITests/HomeTests.swift"),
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
    if not declared:
        return [suite]
    selected = set(selected_tests([suite]))
    extra = sorted(declared.intersection(selected_tests(CI_SUITES)) - selected)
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
    if pr["draft"]:
        return []
    return pr_checks(changes(pr.get("head", {}).get("sha")))


def pr_checks(paths):
    tooling = {"tools/ui_ci.py", "tools/ui_test.py", "tools/core.py", "tools/verify.py", "tools/ci_plan.py",
               ".github/workflows/library-timeline.yml", ".github/workflows/core-tests.yml"}
    if not paths:
        return list(CI_SUITES)
    changed = [
        Path(p) for p in paths
        if p not in tooling and p != "tools/native_slot.py"
        and not p.startswith("tools/tests/") and not p.endswith(".md")
    ]
    if not changed:
        return []
    for suite, owners in FOCUSED.items():
        if all(any(path.is_relative_to(owner) for owner in owners) for path in changed):
            return focused_checks(suite, changed)
    return list(CI_SUITES)


def plan(checks):
    return checks or ["build"]


if __name__ == "__main__":
    checks = plan(groups(json.loads(Path(os.environ["GITHUB_EVENT_PATH"]).read_text())))
    print("Simulator selection:", ", ".join(checks))
    with Path(os.environ["GITHUB_OUTPUT"]).open("a") as output:
        print(f"checks={json.dumps(checks)}", file=output)
