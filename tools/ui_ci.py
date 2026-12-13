import json
import os
from pathlib import Path
import subprocess

from tools.ui_test import CI_SUITES, ROOT, selected_tests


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
    if paths and all(path in tooling or path.startswith("tools/tests/") or path.endswith(".md")
                     for path in paths):
        return []
    return list(CI_SUITES)


if __name__ == "__main__":
    checks = groups(json.loads(Path(os.environ["GITHUB_EVENT_PATH"]).read_text()))
    print("Simulator selection:", ", ".join(checks) or "compile both targets only")
    with Path(os.environ["GITHUB_OUTPUT"]).open("a") as output:
        print(f"groups={json.dumps(checks)}", file=output)
