import argparse
from collections import Counter
import json
from pathlib import Path
import re
import subprocess
import sys
from uuid import UUID, uuid4

ROOT = Path(__file__).resolve().parent.parent
SUITES = {
    "opening": (
        "testReturningAccountShowsOpeningThenRetriesOfflineWithoutSignIn",
        "testQuickConnectSignInCancellationAndDeviceApproval",
        "testPlaylistLoadingReservesTheSongRowsAndCachedReturnIsPlayable",
        "testArtistPortraitGlassEdgesAndAlbumBack",
        "testRecentlyPlayedShowsSixAlbumsAsSingleNavigationTargets",
        "testHomeOpensPlaylistArtistAndPagedGenreAlbums",
        "testMusicSearchLinksAndPersistentPlayer",
    ),
    "library": (
        "testReleaseYearsSharedRangeAllAndArtistExclusion",
        "testOverviewScrubsAcrossGapsWithoutChangingZoom",
        "testLibraryOffersThreeAlbumAndArtistLayoutsAndKeepsOtherTabsInTheCatalog",
        "testLibraryTimelineControlsStayAboveTheMiniPlayer",
        "testTimelineReturnsToTheSameScrolledAlbumList",
        "testTimelineScrollsHorizontallyThroughYearsAndKeepsItsHeight",
        "testTimelineOpensYearCollageWithoutMovingTheRulerAndRestoresAlbum",
        "testTimelinePagesCrowdedYearHorizontallyAndRestoresItsPage",
    ),
    "player": (
        "testAlbumPlayerQueue",
        "testQueueSearchShowsOneMatchAndReturnsToCurrentSong",
        "testPlayerSheetReturnQualityAndQueueActions",
        "testLyricsFollowAndBrowseIndependently",
        "testShortLandscapePlayerControlsAndReturn",
        "testLargeTextPlayerAndMiniPlayer",
        "testBrowsePlaylistsAndPlayARepeatedSongOrAnotherList",
    ),
    "media": (
        "testDismissAndRestoreMiniPlayerAcrossMedia",
        "testGameCollectionHasSeparateSearchAndFormatViews",
        "testMediaOverviewNarrowsLibraryAndChangesFavorite",
        "testMediaRootsKeepActiveTabSearchAndLayoutAcrossSwitches",
        "testMovieStartsAndReturnsToMusic",
        "testPhotoPagingAndGamesFolderChoice",
        "testPDFReaderFollowsPageNavigation",
        "testAudiobookPauseSkipAndResume",
    ),
}


def selected_tests(names):
    available = {case: (case,) for suite in SUITES.values() for case in suite}
    available.update(SUITES)
    unknown = set(names) - available.keys()
    if unknown:
        raise ValueError("Unknown suite or check: " + ", ".join(sorted(unknown)))
    return list(dict.fromkeys(case for name in names for case in available[name]))


def destination(devices, requested):
    candidates = []
    for runtime, rows in devices.items():
        match = re.match(r"com\.apple\.CoreSimulator\.SimRuntime\.iOS-(\d+)-(\d+)(?:-|$)", runtime)
        if not match:
            continue
        version = tuple(map(int, match.groups()))
        if version < (27, 0):
            continue
        for row in rows:
            if not row.get("isAvailable") or "iPhone" not in row.get("deviceTypeIdentifier", ""):
                continue
            if not requested and not row["name"].startswith("iPhone"):
                continue
            if requested and str(requested).lower() != row["udid"].lower():
                continue
            candidates.append((row.get("state") == "Booted", row["name"] == "iPhone 17", version, row["udid"]))
    if not candidates:
        raise RuntimeError("No matching iPhone simulator with iOS 27 or later")
    return max(candidates)[-1]


def cases(node):
    if isinstance(node, list):
        for child in node:
            yield from cases(child)
    elif isinstance(node, dict):
        if node.get("nodeType") == "Test Case":
            yield node["name"].removesuffix("()"), node["result"]
        else:
            for child in node.values():
                yield from cases(child)


def verify(results, tests):
    actual = Counter(cases(results))
    expected = Counter((name, "Passed") for name in tests)
    if actual != expected:
        raise RuntimeError(f"Unexpected UI results {actual - expected}. Missing {expected - actual}.")


def output(*args):
    return json.loads(subprocess.check_output(args, cwd=ROOT))


def diagnostic(line):
    return line.startswith(("Test Case ", "Testing failed:", "Failing tests:", "** TEST")) or (
        " error:" in line or " failed:" in line or "XCTAssert" in line
    )


def diagnostic_lines(lines):
    remaining = 0
    for line in lines:
        if line.lstrip().startswith(("Testing failed:", "Failing tests:")):
            remaining = 16
        if remaining or diagnostic(line):
            yield line.rstrip()
        if remaining:
            remaining -= 1


def main():
    parser = argparse.ArgumentParser(description="Build once and run verified iPhone simulator journeys")
    parser.add_argument("checks", nargs="+", help="Suite (" + ", ".join(SUITES) + ") or a case in one of those suites")
    parser.add_argument("--jobs", type=int, default=3, help="Number of concurrent Xcode build tasks")
    parser.add_argument("--simulator", type=UUID, help="iPhone simulator ID")
    parser.add_argument("--boot", action="store_true", help="Boot the selected simulator before testing")
    parser.add_argument("--derived-data", type=Path, default=ROOT / ".build" / "ui")
    args = parser.parse_args()
    if args.jobs < 1:
        parser.error("--jobs must be positive")
    try:
        tests = selected_tests(args.checks)
    except ValueError as error:
        parser.error(str(error))
    devices = output("xcrun", "simctl", "list", "devices", "available", "-j")["devices"]
    udid = destination(devices, args.simulator)
    derived = args.derived_data.resolve()
    derived.mkdir(exist_ok=True, parents=True)
    result = derived / f"Checks-{uuid4().hex[:10]}.xcresult"
    print(f"Running {len(tests)} checks. Results in {result}", flush=True)
    subprocess.run([sys.executable, "-B", "-m", "tools.prepare"], cwd=ROOT, check=True)
    if args.boot:
        subprocess.run(["xcrun", "simctl", "bootstatus", udid, "-b"], check=True, timeout=240)
    command = [
        "xcodebuild", "test", "-project", "Jukebox.xcodeproj", "-scheme", "Jukebox",
        "-configuration", "Debug", "-destination", f"platform=iOS Simulator,id={udid}",
        "-derivedDataPath", str(derived), "-jobs", str(args.jobs), "-parallel-testing-enabled", "NO",
        "-collect-test-diagnostics", "never", "-resultBundlePath", str(result),
        "CODE_SIGNING_ALLOWED=NO", "ONLY_ACTIVE_ARCH=YES", "COMPILER_INDEX_STORE_ENABLE=NO",
        "SWIFT_OPTIMIZATION_LEVEL=-Onone",
        *(f"-only-testing:JukeboxUITests/JukeboxUITests/{name}" for name in tests),
    ]
    with subprocess.Popen(
        command, cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace"
    ) as process:
        for line in diagnostic_lines(process.stdout):
            print(line, flush=True)
    if process.returncode:
        raise SystemExit(f"Xcode failed with status {process.returncode}. Details in {result}")
    verify(output("xcrun", "xcresulttool", "get", "test-results", "tests", "--path", str(result)), tests)
    print(f"All {len(tests)} simulator checks passed.")


if __name__ == "__main__":
    main()
