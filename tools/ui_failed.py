import argparse
import json
from pathlib import Path
import re
import subprocess
import sys
from uuid import UUID

from tools import ui_test


CASE = re.compile(
    r"^[\dT:.Z+-]+ Test Case '-\[JukeboxUITests\.JukeboxUITests (test\w+)\]' "
    r"(started|passed|failed|skipped)\b", re.MULTILINE)


def job_cases(job):
    endpoint = f"repos/{{owner}}/{{repo}}/actions/jobs/{job}"
    info = json.loads(subprocess.check_output(["gh", "api", endpoint]))
    if info["status"] != "completed" or info["conclusion"] != "failure":
        raise ValueError("Choose a completed, failed job")
    log = subprocess.check_output(["gh", "api", endpoint + "/logs", "--allow-escape-sequences"])
    return CASE.findall(log.decode(errors="replace"))


def failed_names(records):
    latest = dict(records)
    failed = [name for name, outcome in latest.items() if outcome.lower() == "failed"]
    if not failed:
        raise ValueError("No failed simulator cases found. Check the original job or result bundle.")
    if not set(failed) <= ui_test.simulator_cases():
        raise ValueError("Failed tests do not match the runnable UI fixtures in this checkout")
    return failed


def main(argv=None):
    parser = argparse.ArgumentParser(description="Reproduce only failed UI cases locally. Preview by default.")
    parser.add_argument("source", help="Path to one .xcresult bundle or a numeric GitHub Actions job ID")
    parser.add_argument("--simulator", type=UUID, help="Run the listed cases on your own simulator")
    parser.add_argument("--xctestrun", type=Path, help="Reuse a matching local simulator build")
    args = parser.parse_args(argv)
    if args.xctestrun and not args.simulator:
        parser.error("--xctestrun requires --simulator")
    try:
        hosted = re.fullmatch(r"[1-9][0-9]*", args.source)
        if hosted:
            records = job_cases(args.source)
        elif Path(args.source).suffix == ".xcresult":
            path = Path(args.source).resolve(strict=True)
            records = ui_test.cases(ui_test.output("xcrun", "xcresulttool", "get", "test-results", "tests",
                                                  "--path", str(path)))
        else:
            parser.error("Supply a .xcresult path or the job ID after /job/ in the GitHub URL")
        names = failed_names(records)
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        parser.exit(1, f"{error}\n")
    print("Failed UI tests for local diagnosis", *names, sep="\n", flush=True)
    if args.simulator:
        command = [sys.executable, "-B", "-m", "tools.ui_test", *names, "--jobs", "1",
                   "--simulator", str(args.simulator), "--wait-for-boot"]
        if args.xctestrun:
            command.extend(["--xctestrun", str(args.xctestrun.resolve())])
        elif hosted:
            command.append("--no-captures")
        return subprocess.call(command, cwd=ui_test.ROOT)
    print("Preview only. Add --simulator UUID to run these cases locally.")


if __name__ == "__main__":
    sys.exit(main())
