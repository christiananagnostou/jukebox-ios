import argparse
import json
import os
from pathlib import Path
import re
import subprocess


def git(*args, **kwargs):
    return subprocess.check_output(["git", *args], text=True, **kwargs).strip()


def combine(base, heads):
    if not 2 <= len(heads) <= 5 or len(set(heads)) != len(heads):
        raise ValueError("Supply two to five distinct commit IDs")
    return integrate(base, heads)


def integrate(base, heads):
    if len(heads) < 2 or len(set(heads)) != len(heads):
        raise ValueError("Supply at least two distinct commit IDs")
    for head in heads:
        if not re.fullmatch("[0-9a-f]{40}", head) or git("cat-file", "-t", head) != "commit":
            raise ValueError(f"Expected a full commit ID, got {head!r}")
    current = base
    stamp = git("show", "-s", "--format=%cI", base)
    identity = {f"GIT_{role}_{field}": value for role in ("AUTHOR", "COMMITTER")
                for field, value in (("NAME", "Batch check"), ("EMAIL", "batch@example.invalid"), ("DATE", stamp))}
    for head in heads:
        if git("merge-base", current, head) == head:
            raise ValueError(f"{head} is already included")
        try:
            tree = git("merge-tree", "--write-tree", current, head)
        except subprocess.CalledProcessError as error:
            raise ValueError(f"Cannot combine {head} with {current}:\n{error.output}") from error
        current = git("commit-tree", tree, "-p", current, "-p", head, "-m", "Temporary integration",
                      env={**os.environ, **identity})
    return current, tree


def matrix(suites):
    tests = [test for group in suites.values() for test in group]
    if (not 1 <= len(suites) <= 4 or "core" in suites or not all(suites.values()) or len(tests) != len(set(tests))
            or len(suites.keys() & {"now-playing", "playback"}) != 1):
        raise ValueError("Expected nonempty, disjoint simulator groups with one native audio check")
    return list(suites)


def main():
    parser = argparse.ArgumentParser(description="Check a temporary combination of commits without pushing it")
    parser.add_argument("heads", nargs="+", help="Full commit IDs in merge order")
    parser.add_argument("--checkout", action="store_true", help="Check out the result in a disposable Actions job")
    parser.add_argument("--expect-tree", help="Refuse a different combined tree")
    args = parser.parse_args()
    base = git("rev-parse", "HEAD")
    if args.checkout and (os.environ.get("GITHUB_ACTIONS") != "true" or base != os.environ.get("GITHUB_SHA")
                          or git("status", "--porcelain")):
        parser.error("Checkout requires a clean Actions worker on the dispatched commit")
    try:
        commit, tree = combine(base, args.heads)
    except ValueError as error:
        parser.error(str(error))
    print(f"Base {base}\nHeads {' '.join(args.heads)}\nCombined tree {tree}", flush=True)
    if args.expect_tree is not None and tree != args.expect_tree:
        parser.error(f"Expected {args.expect_tree}, got {tree}")
    if args.checkout:
        git("checkout", "--quiet", "--detach", commit)
        if not args.expect_tree:
            from tools.ui_test import CI_SUITES
            with Path(os.environ["GITHUB_OUTPUT"]).open("a") as output:
                print(f"tree={tree}", file=output)
                print("checks=" + json.dumps(matrix(CI_SUITES)), file=output)


if __name__ == "__main__":
    main()
