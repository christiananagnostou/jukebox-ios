import argparse
from pathlib import Path
import subprocess
from subprocess import run
import sys
import time
from uuid import UUID

from tools.ci_batch import git, integrate


def commit(ref):
    return git("rev-parse", "--verify", "--end-of-options", ref + "^{commit}")


def check_inputs(base, refs, heads):
    if base != commit("refs/remotes/origin/main") or heads != [commit(ref) for ref in refs]:
        raise ValueError("Base or branch changed. Plan a new batch before publishing.")


def main(argv=None):
    parser = argparse.ArgumentParser(description="Plan a local integration of trusted committed changes")
    parser.add_argument("refs", nargs="+", help="Local branch names or commit IDs in integration order")
    parser.add_argument("--checkout", type=Path, help="Create a new detached worktree at this unused path")
    parser.add_argument("--expect-tree", help="Require the exact tree ID printed by the batch owner")
    parser.add_argument("--run", action="store_true", help="Run the combined checkout's local verification")
    parser.add_argument("--core", nargs="*", help="Core filters, or the quick suite if empty")
    parser.add_argument("--ui", nargs="+", help="Simulator suites or cases to run together")
    parser.add_argument("--simulator", type=UUID, help="Your dedicated simulator UUID for --ui")
    args = parser.parse_args(argv)
    if args.run and not args.checkout:
        parser.error("--run needs a new --checkout directory")
    if not args.run and (args.core is not None or args.ui or args.simulator):
        parser.error("Test options require --run")
    if bool(args.ui) != bool(args.simulator):
        parser.error("Use --ui and --simulator together")
    started = time.monotonic()
    try:
        base = commit("refs/remotes/origin/main")
        heads = [commit(ref) for ref in args.refs]
        candidate, tree = integrate(base, heads)
        print(f"Base {base}")
        for ref, head in zip(args.refs, heads):
            print(f"  {head}  {ref}")
        print(f"Combined tree {tree}", flush=True)
        if args.expect_tree is not None and args.expect_tree != tree:
            raise ValueError("Tree differs from the reviewed batch")
        check_inputs(base, args.refs, heads)
        if not args.checkout:
            return
        destination = args.checkout.absolute()
        if destination.exists() or destination.is_symlink():
            raise ValueError("The batch directory must not already exist")
        git("worktree", "add", "--quiet", "--detach", str(destination), candidate)
        print(f"Inspect {candidate} in {destination}", flush=True)
        if args.run:
            command = [sys.executable, "-B", "-m", "tools.verify", "--ready"]
            if args.core is not None:
                command.extend(["--core", *dict.fromkeys(args.core)])
            if args.ui:
                command.extend(["--ui", *dict.fromkeys(args.ui), "--simulator", str(args.simulator)])
            run(command, cwd=destination, check=True)
            check_inputs(base, args.refs, heads)
            if (git("-C", str(destination), "rev-parse", "HEAD") != candidate
                    or git("-C", str(destination), "status", "--porcelain", "--untracked-files=all")):
                raise ValueError("Combined checkout changed during verification")
            print(f"Verified requested checks for {len(heads)} heads, tree {tree}, in {time.monotonic()-started:.1f}s.")
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        parser.error(str(error))


if __name__ == "__main__":
    main()
