import argparse
import json
import subprocess
import time


WORKFLOWS = {".github/workflows/core-tests.yml", ".github/workflows/library-timeline.yml"}
UNASSIGNED = "The job was not acquired by Runner of type hosted even after multiple attempts"


def github(path, *, post=False):
    command = ["gh", "api", "repos/{owner}/{repo}/" + path]
    if post:
        subprocess.run([*command, "--method", "POST", "--silent"], check=True, timeout=30)
    else:
        return json.loads(subprocess.check_output(command, timeout=30))


def candidates(run):
    page = github(f"actions/runs/{run['id']}/jobs?per_page=100")
    if page["total_count"] != len(page["jobs"]):
        raise ValueError("Incomplete job list")
    eligible = []
    for job in page["jobs"]:
        if job["status"] != "completed" or job["run_attempt"] != run["run_attempt"]:
            raise ValueError("The run changed during inspection")
        if job["conclusion"] == "success":
            continue
        name = job["name"]
        if (run["conclusion"] == "success" or job["conclusion"] != "cancelled"
                or job["steps"] != [] or job["runner_id"]
                or not (name == "core" or name.startswith("simulator ("))):
            raise ValueError(f"Review {name} ({job['conclusion']}) before retrying")
        notes = github(f"check-runs/{job['id']}/annotations")
        failures = [note["message"] for note in notes if note["annotation_level"] == "failure"]
        if failures != [UNASSIGNED]:
            raise ValueError(f"No clear hosted runner shortage for {name}")
        eligible.append(name)
    if run["conclusion"] == "success":
        names = {job["name"] for job in page["jobs"]}
        if run["path"] == ".github/workflows/core-tests.yml":
            if "core" not in names:
                raise ValueError("Missing Core job")
        elif "plan" not in names or not any(name.startswith("simulator (") for name in names):
            raise ValueError("Missing simulator plan or native job")
    elif not eligible:
        raise ValueError("No unassigned jobs")
    return eligible


def recover(run_id, wait_minutes, retry):
    path = f"actions/runs/{run_id}"
    deadline = time.monotonic() + 60 * wait_minutes
    run = github(path)
    if (run["event"] != "pull_request" or run["path"] not in WORKFLOWS
            or not run["head_repository"] or run["head_repository"]["id"] != run["repository"]["id"]
            or len(run["pull_requests"]) != 1):
        raise ValueError("Expected one same-repository Core or Native UI pull request")
    attempt = run["run_attempt"]
    while run["status"] != "completed":
        left = deadline - time.monotonic()
        if left <= 0:
            raise ValueError(f"Run {run_id} is still {run['status']}")
        time.sleep(min(120, left))
        run = github(path)
        if run["run_attempt"] != attempt:
            raise ValueError("Another attempt has already started")
    names = candidates(run)
    number = run["pull_requests"][0]["number"]
    pr = github(f"pulls/{number}")
    if (pr["state"] != "open" or pr["draft"] or pr["base"]["ref"] != "main"
            or pr["head"]["sha"] != run["head_sha"]):
        raise ValueError("The run no longer matches an open, ready PR to main")
    if run["conclusion"] == "success":
        print(f"Run {run_id} passed for #{number} at {run['head_sha']}")
        return
    print(f"#{number} attempt {attempt} never got a runner for " + ", ".join(names), flush=True)
    if not retry:
        print("Preview only. Pass --retry to request one retry of those jobs.")
        return
    current = github(path)
    if current["run_attempt"] != attempt or current["status"] != "completed":
        raise ValueError("Another attempt has already started")
    github(f"{path}/rerun-failed-jobs", post=True)
    print(f"Requested a retry for {run['html_url']}")


def main():
    parser = argparse.ArgumentParser(description="Check for hosted Macs that GitHub failed to assign")
    parser.add_argument("run", type=int, help="Numeric GitHub Actions run ID")
    parser.add_argument("--wait", type=int, default=0, metavar="MINUTES", help="Wait up to this long for completion")
    parser.add_argument("--retry", action="store_true", help="Request one retry if only unassigned jobs failed")
    args = parser.parse_args()
    if args.wait < 0 or args.run <= 0:
        parser.error("Supply a positive run ID and a nonnegative wait")
    try:
        recover(args.run, args.wait, args.retry)
    except (OSError, ValueError, subprocess.SubprocessError) as error:
        parser.exit(1, f"{error}\n")


if __name__ == "__main__":
    main()
