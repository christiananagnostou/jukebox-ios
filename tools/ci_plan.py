import argparse
import fnmatch
import os
import re
import subprocess

from tools.project import ROOT
from tools.ui_ci import plan, pr_checks
from tools.ui_test import selected_tests


def local_changes(base):
    def git(*args):
        return subprocess.check_output(["git", *args], cwd=ROOT)

    revision = git("rev-parse", "--verify", "--end-of-options", base + "^{commit}").strip()
    common = git("merge-base", revision, "HEAD").strip()
    tracked = git("diff", "--name-only", "--no-renames", "-z", common, "--")
    new = git("ls-files", "--others", "--exclude-standard", "-z")
    return sorted({os.fsdecode(name) for name in (tracked + new).split(b"\0") if name})


def inputs(workflow):
    lines = (ROOT / ".github/workflows" / workflow).read_text().splitlines()
    start, = [i for i, line in enumerate(lines) if re.fullmatch(r"    paths:(?: &[\w-]+)?", line)]
    patterns = []
    for line in lines[start + 1:]:
        if not line.startswith("      "):
            break
        match = re.fullmatch(r"      - '([\w./-]+(?:\*|\*\*|\*\*/\*\.plist)?)'", line)
        if not match:
            raise ValueError(f"Unsupported path filter in {workflow}: {line!r}")
        patterns.append(match[1])
    if not patterns:
        raise ValueError(f"No path filters in {workflow}")
    return patterns


def triggered(workflow, paths):
    def matches(path, pattern):
        if "**" not in pattern and path.count("/") != pattern.count("/"):
            return False
        return fnmatch.fnmatchcase(path, pattern) or (
            "/**/" in pattern and fnmatch.fnmatchcase(path, pattern.replace("/**/", "/"))
        )

    return any(matches(path, pattern) for pattern in inputs(workflow) for path in paths)


def jobs(paths, draft=False):
    result = []
    if triggered("core-tests.yml", paths):
        result.append("Core (includes transport validation)")
    if triggered("library-timeline.yml", paths):
        for check in plan([] if draft else pr_checks(paths)):
            if check == "build":
                result.append("Simulator build only")
            else:
                result.append(f"{check} ({len(selected_tests(check.split()))} UI tests)")
    return result


def main():
    parser = argparse.ArgumentParser(description="Estimate Mac jobs for the local changes before pushing")
    parser.add_argument("--base", default="origin/main", help="Local reference for the PR base")
    parser.add_argument("--draft", action="store_true", help="Preview draft routing")
    args = parser.parse_args()
    try:
        paths = local_changes(args.base)
        checks = jobs(paths, args.draft)
    except (subprocess.CalledProcessError, ValueError) as error:
        parser.error(str(error))
    print(f"Estimated Mac jobs against {args.base} including uncommitted files: {len(checks)}")
    for check in checks:
        print(f"  {check}")


if __name__ == "__main__":
    main()
