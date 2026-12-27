import argparse
import subprocess
import sys
import time
from uuid import UUID

from tools.project import ROOT, TARGETS, sources
from tools.ui_test import selected_tests


def parse_checks(parser, argv):
    parser.add_argument("--core", nargs="*", action="append", metavar="MATCH",
                        help="Core filters or the quick suite if empty. Repeated filters run together.")
    parser.add_argument("--ui", nargs="+", action="extend", metavar="CHECK",
                        help="Simulator suites or cases. Repeated selections run together.")
    parser.add_argument("--simulator", type=UUID, action="append", help="Your dedicated simulator UUID for --ui")
    args = parser.parse_args(argv)
    if args.simulator:
        if len(set(args.simulator)) > 1:
            parser.error("Choose a single simulator for this run")
        args.simulator = args.simulator[0]
    if args.core is not None:
        if any(args.core) and not all(args.core):
            parser.error("Choose either bare --core for quick checks or named Core filters")
        args.core = list(dict.fromkeys(name for group in args.core for name in group))
    if args.ui:
        args.ui = list(dict.fromkeys(args.ui))
    for name in [*(args.core or []), *(args.ui or [])]:
        if not name.strip() or name.startswith("-"):
            parser.error("Supply a nonempty test name without a leading dash")
    return args


def parse_swift():
    files = [file for target in TARGETS for file in sources(target)]
    files.extend((ROOT / "Tests/JukeboxCoreTests").rglob("*.swift"))
    subprocess.run(["swiftc", "-frontend", "-parse", "-swift-version", "6", "-D", "DEBUG",
                    "-D", "JUKEBOX_CI", *sorted(files)], cwd=ROOT, check=True)
    print(f"Parsed {len(files)} Swift files. Compilation and native tests are separate.", flush=True)


def run(module, *args):
    subprocess.run([sys.executable, "-B", "-m", module, *args], cwd=ROOT, check=True)


def revision():
    def git(*args):
        return subprocess.check_output(["git", *args], cwd=ROOT).strip()

    if git("status", "--porcelain", "--untracked-files=all", "--ignore-submodules=none"):
        raise SystemExit("Uncommitted changes. Use tools.verify while editing and --ready on a clean commit.")
    head = git("rev-parse", "--verify", "HEAD").decode()
    base = git("merge-base", head, "refs/remotes/origin/main").decode()
    return head, base


def main(argv=None):
    parser = argparse.ArgumentParser(description="Check the current checkout before pushing or requesting a Mac")
    parser.add_argument("--syntax-only", action="store_true", help="Check Swift syntax and source paths only")
    parser.add_argument("--ready", action="store_true", help="Check a clean commit and preview its GitHub jobs locally")
    args = parse_checks(parser, argv)
    native = args.core is not None or bool(args.ui)
    if args.syntax_only and (native or args.ready):
        parser.error("--syntax-only cannot be combined with --ready or native checks")
    if args.ready and args.ui and not args.simulator:
        parser.error("--ready with --ui requires your own --simulator UUID")
    if args.simulator and not args.ui:
        parser.error("--simulator needs --ui")
    if sys.platform != "darwin" and native:
        parser.error("Native checks require a Mac")
    if args.ui:
        try:
            selected_tests(args.ui)
        except ValueError as error:
            parser.error(str(error))
    start = time.monotonic()

    def check_revision():
        if args.ready and revision() != (head, base):
            raise SystemExit("Commit or merge base changed during validation. Run --ready again.")

    if args.ready:
        head, base = revision()
        subprocess.run(["git", "diff", "--check", base, head, "--"], cwd=ROOT, check=True)
        run("tools.ci_plan", "--base", base)
    parse_swift()
    if args.syntax_only:
        return
    if sys.platform == "darwin":
        run("tools.app_transport")
    if args.ready:
        run("tools.comments", "--base", base)
    else:
        run("tools.comments")
    run("unittest", "discover", "-s", "tools/tests")
    run("unittest", "tools.lint.test_swift_comments")
    if args.core is not None:
        check_revision()
        run("tools.core", *(args.core or ["--quick"]), "--jobs", "1")
    if args.ui:
        check_revision()
        device = ["--simulator", str(args.simulator)] if args.simulator else []
        mode = ["--no-captures"] if args.ready else []
        run("tools.ui_test", *args.ui, "--jobs", "1", *device, *mode)
    if args.ready:
        check_revision()
        print(f"Local revision {head} against merge base {base}")
        print("Core:", (" ".join(args.core) or "quick") if args.core is not None else "not requested")
        print("UI:", " ".join(args.ui or []) or "not requested")
    print(f"Requested local checks passed in {time.monotonic() - start:.1f}s.")


if __name__ == "__main__":
    try:
        main()
    except subprocess.CalledProcessError as failure:
        sys.exit(failure.returncode)
