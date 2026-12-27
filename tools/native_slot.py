import argparse
from contextlib import contextmanager
import fcntl
import os
from pathlib import Path
import stat
import sys
import time


LOCK = Path("/tmp") / f"jukebox-native-{os.getuid()}.lock"


@contextmanager
def native_slot(wait=True, path=LOCK):
    fd = os.open(path, os.O_CREAT | os.O_RDWR | os.O_NOFOLLOW | os.O_NONBLOCK, 0o600)
    try:
        info = os.fstat(fd)
        if not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid() or info.st_nlink != 1:
            raise RuntimeError(f"Unexpected native lock file at {path}")
        try:
            fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            if not wait:
                raise
            print("Waiting for another Jukebox build or test to finish on this Mac.", flush=True)
            start = time.monotonic()
            fcntl.flock(fd, fcntl.LOCK_EX)
            print(f"Waited {time.monotonic() - start:.1f}s for the Jukebox native slot.", file=sys.stderr, flush=True)
        yield fd
    finally:
        os.close(fd)


def main():
    parser = argparse.ArgumentParser(description="Run xcodebuild in the shared Jukebox native slot")
    parser.add_argument("--no-wait", action="store_true", help="Exit with status 75 when the Mac is busy")
    parser.add_argument("command", choices=["status", "xcodebuild"])
    parser.add_argument("options", nargs=argparse.REMAINDER)
    args = parser.parse_args()
    try:
        with native_slot(wait=args.command != "status" and not args.no_wait) as fd:
            if args.command == "status":
                print("Jukebox native slot available")
                return
            os.set_inheritable(fd, True)
            os.execvp("xcodebuild", ["xcodebuild", *args.options])
    except BlockingIOError:
        print("Jukebox native slot busy", file=sys.stderr)
        sys.exit(os.EX_TEMPFAIL)


if __name__ == "__main__":
    main()
