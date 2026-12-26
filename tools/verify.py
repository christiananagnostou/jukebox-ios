import argparse
import subprocess
import sys
import time
from uuid import UUID

from tools.project import ROOT, TARGETS, sources


def parse_swift():
    files = [file for target in TARGETS for file in sources(target)]
    files.extend((ROOT / "Tests/JukeboxCoreTests").rglob("*.swift"))
    subprocess.run(["swiftc", "-frontend", "-parse", "-swift-version", "6", "-D", "DEBUG",
                    "-D", "JUKEBOX_CI", *sorted(files)], cwd=ROOT, check=True)
    print(f"Parsed {len(files)} Swift files. Compilation and native tests are separate.", flush=True)


def run(module, *args):
    subprocess.run([sys.executable, "-B", "-m", module, *args], cwd=ROOT, check=True)


def main(argv=None):
    parser = argparse.ArgumentParser(description="Check the current checkout before pushing or requesting a Mac")
    parser.add_argument("--syntax-only", action="store_true", help="Check Swift syntax and source paths only")
    parser.add_argument("--core", action="store_true", help="Also run the quick Core suite on macOS")
    parser.add_argument("--ui", nargs="+", help="Also run these named simulator checks on macOS")
    parser.add_argument("--simulator", type=UUID, help="Simulator ID for --ui")
    args = parser.parse_args(argv)
    if args.syntax_only and (args.core or args.ui):
        parser.error("--syntax-only does not run native checks")
    if args.simulator and not args.ui:
        parser.error("--simulator needs --ui")
    if sys.platform != "darwin" and (args.core or args.ui):
        parser.error("Native checks require a Mac")
    start = time.monotonic()
    parse_swift()
    if args.syntax_only:
        return
    if sys.platform == "darwin":
        run("tools.app_transport")
    run("tools.comments")
    run("unittest", "discover", "-s", "tools/tests")
    run("unittest", "tools.lint.test_swift_comments")
    if args.core:
        run("tools.core", "--quick", "--jobs", "1")
    if args.ui:
        device = ["--simulator", str(args.simulator)] if args.simulator else []
        run("tools.ui_test", *args.ui, "--jobs", "1", *device)
    print(f"Requested local checks passed in {time.monotonic() - start:.1f}s.")


if __name__ == "__main__":
    try:
        main()
    except subprocess.CalledProcessError as failure:
        sys.exit(failure.returncode)
