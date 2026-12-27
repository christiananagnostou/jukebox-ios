import argparse
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import re
import subprocess
import sys
import time

from tools.native_slot import native_slot
from tools.project import ROOT


CLOCK_TESTS = {
    "testMixedOriginalFormatsAdvanceSeekAndEndOnceInOrder": "formats",
    "testBufferedProgressiveStreamSurvivesThirteenSecondUpstreamIdle": "buffer",
    "testNativeHighStreamRepeatedOpeningEndsOnce": "buffer",
    "testNativeQueueEditKeepsThePlayingAndNextItemsThroughNaturalHandoff": "queue",
    "testLengthlessProgressiveMP3StartsBeforeEOFAndEndsNaturally": "queue",
    "testNativeHighStreamConnectionLossEndsOnce": "queue",
    "testDownstreamBackpressureDoesNotConsumeInputIdleDeadline": "buffer",
    "testBulkBodyPrefixWaitsForCompletionAndPreservesExactBytes": "queue",
    "testHighQualityProbeResumesAtFourMinutesWithoutReplayingTheOpening": "queue",
    "testRetirementCancelsHeldResponseWithoutLatePublication": "buffer",
    "testRangedNativeWAVMP3FLACAdvanceAndSeek": "queue",
}


def batches(names):
    groups = {}
    for name in names:
        group = CLOCK_TESTS.get(name.split("/")[-1], "core")
        groups.setdefault(group, []).append(name)
    return groups


def select(discovered, filters):
    if not discovered or len(set(discovered)) != len(discovered):
        raise ValueError("Empty or duplicate test discovery")
    if any(not re.fullmatch(r"JukeboxCoreTests\.\w+/test\w+", name) for name in discovered):
        raise ValueError("Unknown SwiftPM test format. Run swift test to inspect discovery.")
    for term in filters:
        if not term or not any(term in name for name in discovered):
            raise ValueError(f"No Core test matches {term!r}")
    return [name for name in discovered if not filters or any(term in name for term in filters)]


def verify(output, tests):
    results = re.findall(r"Test Case '-\[([\w.]+) (\w+)\]' passed \(", output)
    actual = Counter(f"{group}/{case}" for group, case in results)
    expected = Counter(tests)
    if actual != expected:
        raise ValueError(f"Unexpected passes {actual - expected}. Missing {expected - actual}")


def run(bundle, group, tests):
    start = time.monotonic()
    result = subprocess.run(
        ["xcrun", "xctest", "-XCTest", ",".join(tests), str(bundle)], cwd=ROOT,
        stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace",
    )
    if result.returncode:
        print(result.stdout.partition("Environment: {")[0], file=sys.stderr)
        raise RuntimeError(f"{group} failed with exit {result.returncode}")
    verify(result.stdout, tests)
    print(f"{group}: {len(tests)} passed in {time.monotonic() - start:.2f}s", flush=True)


def core_bundle(directory):
    bundles = list((directory / "debug").glob("JukeboxCore*.xctest"))
    if len(bundles) != 1 or not bundles[0].is_dir():
        raise ValueError(f"Expected one Core test bundle in {directory / 'debug'}")
    return bundles[0]


def main():
    parser = argparse.ArgumentParser(description="Run the full macOS Core suite or matching XCTest names")
    parser.add_argument("match", nargs="*", help="Test class or method substring")
    parser.add_argument("--quick", action="store_true", help="Local iteration without the long playback and network clocks")
    parser.add_argument("--jobs", type=int, default=3, help="Maximum concurrent compiler jobs or XCTest processes")
    parser.add_argument("--repeat", type=int, default=1, help="Repeat the selection in fresh processes after one build")
    parser.add_argument("--scratch-path", type=Path, default=ROOT / ".build/core")
    args = parser.parse_args()
    if args.jobs < 1:
        parser.error("Expected positive --jobs")
    if args.repeat < 1:
        parser.error("Expected positive --repeat")
    if args.quick and args.match:
        parser.error("Use --quick or explicit test names")
    with native_slot():
        execute(args, parser)


def execute(args, parser):
    start = time.monotonic()
    directory = args.scratch_path.resolve()
    names = subprocess.check_output([
        "swift", "test", "list", "--scratch-path", str(directory),
        "--jobs", str(args.jobs), "--disable-index-store", "-debug-info-format", "none",
        "-Xswiftc", "-driver-batch-count", "-Xswiftc", str(args.jobs),
    ], cwd=ROOT, text=True).splitlines()
    try:
        tests = select(names, args.match)
        bundle = core_bundle(directory)
    except ValueError as error:
        parser.error(str(error))
    groups = batches(tests)
    if args.quick:
        if "core" not in groups:
            parser.error("No quick tests discovered")
        tests = groups["core"]
        print(f"Deferring {len(names) - len(tests)} clock tests. Omit --quick for full verification.")
        for group, cases in groups.items():
            if group != "core":
                print("  " + ", ".join(name.split("/")[-1] for name in cases))
        groups = {"core": tests}
    print(f"Running {len(tests)}/{len(names)} tests in {len(groups)} processes", flush=True)
    with ThreadPoolExecutor(max_workers=min(args.jobs, len(groups))) as workers:
        for index in range(args.repeat):
            if args.repeat > 1:
                print(f"Run {index + 1} of {args.repeat}", flush=True)
            jobs = [workers.submit(run, bundle, group, cases) for group, cases in groups.items()]
            for job in jobs:
                job.result()
    print(f"All {len(tests) * args.repeat} Core tests passed in {time.monotonic() - start:.2f}s including build.")


if __name__ == "__main__":
    main()
