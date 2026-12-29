import argparse
from collections import Counter, deque
import json
import os
from pathlib import Path
import platform
import re
import subprocess
import sys
import time
from uuid import UUID, uuid4

from tools.native_slot import native_slot
from tools.project import ROOT, check_build
from tools.session_check import run_session_check
from tools.simulator_health import check_simulator


HEADER_MENUS = "testRootHeaderNativeEdgesAndMenus"
MOTION = "testOverflowTextMotionLifecycleAndStableActions"
MUSIC_SEARCH = "testMusicSearchLinksAndPersistentPlayer"
ACCOUNT_HAPTICS = "testAccountHapticsDefaultOnAndPersistAcrossTabs"
MEDIA_FILTERS = "testMediaFiltersAndSortResetWithoutChangingLayout"
ACCOUNTS = (
    ACCOUNT_HAPTICS,
    "testPlaybackReportWithAPausedQueue",
    "testReturningAccountShowsOpeningThenRetriesOfflineWithoutSignIn",
    "testQuickConnectSignInCancellationAndDeviceApproval",
    "testPasswordSignInWithKeyboardNextAndGo",
    "testPairMacRecoversFromRevocationAtLargeType",
    "testDesktopInvitationRequiresConfirmationAndKeepsQueueSeparate",
    "testTotalsOnlyPairingAndListeningUseOneSetting",
    "testPlayHereMovesTheSameSongInBothDirections",
)
OPENING = (
    *ACCOUNTS,
    "testPlaylistLoadingReservesTheSongRowsAndCachedReturnIsPlayable",
    "testArtistPortraitGlassEdgesAndAlbumBack",
    "testRecentlyPlayedShowsSixAlbumsAsSingleNavigationTargets",
    "testHomeOpensPlaylistArtistAndPagedGenreAlbums",
    "testFavoriteAlbumAppearsFirstOnHomeAndCanBeRemovedThere",
    "testHomeFavoritesFiltersTheRegularMusicLibrary",
    "testDashboardLoadingCardGeometry",
    "testHomeShelfRefreshAndLibraryShortcut",
)
BROWSE = (
    "testForYouMixAndListeningStayInHome",
    "testAlbumDiscoveryKeepsSelectionsAndPlaysAnOrderedPair",
    "testNextAlbumCoverFlowSelectsAndStops",
    "testListeningDashboard",
    "testListeningHomeSummaryMatchesTheWeekAcrossDevices",
    "testLibraryLoadingReservesSongRowsAndLargeArtistGrid",
    "testAlbumArtworkReturnsToShelfGridAndList",
    "testVisibleHomeCoversStayLoadedUnderCachePressure",
    "testHomeAndPlaylistPullToRefresh",
    "testDownloadRemovalConfirmsAbovePlayerAndCancelsSafely",
    "testReleaseYearsSharedRangeAllAndArtistExclusion",
    "testLibraryOffersThreeAlbumAndArtistLayoutsAndKeepsOtherTabsInTheCatalog",
)
COLLECTIONS = (
    "testSplitBarKeepsAlbumAndPlaybackAcrossPhotoDetails",
    "testEmptySearchBroadensMusicAndRefocusesPhotos",
    "testLargeTextCollectionsKeepsPlayerAndLastChoiceReachable",
    "testMediaRootsKeepActiveTabSearchAndLayoutAcrossSwitches",
)
TIMELINE = (
    "testOverviewScrubsAcrossGapsWithoutChangingZoom",
    "testLibraryTimelineControlsStayAboveTheMiniPlayer",
    "testTimelineReturnsToTheSameScrolledAlbumList",
    "testTimelineScrollsHorizontallyThroughYearsAndKeepsItsHeight",
    "testTimelineOpensYearCollageWithoutMovingTheRulerAndRestoresAlbum",
    "testTimelinePagesCrowdedYearHorizontallyAndRestoresItsPage",
)
AUDIO_FILES = (
    "testOriginalAudioExportOffersFilesWithoutStartingPlayback",
    "testOfflineDownloadsSurviveRelaunchAndPlayRepeatedSongs",
    "testAlbumDownloadsWhileAppIsInBackground",
)
NOW_PLAYING = (
    "testPlayerAppearancePersistsAndSwitchesDuringLyrics",
    "testQueueUndoAndPlaylistConfirmation",
    "testSplitBarKeepsPlaybackAndMediaGesturesIndependent",
    "testMiniPlayerUpwardGestureAndSheetDismissal",
    "testPlayerSheetWidthAndInterruptedDrag",
    "testPlayerCoverGesturesKeepThePausedTrack",
    "testAlbumPlayerQueue",
    "testQueueSwipeRemovalContrastAndUndo",
    "testQueueSearchShowsOneMatchAndReturnsToCurrentSong",
    "testPlayerSheetReturnQualityAndQueueActions",
    "testLyricsFollowAndBrowseIndependently",
    "testShortLandscapePlayerControlsAndReturn",
    "testLargeTextPlayerAndMiniPlayer",
    "testSearchDarkLargeFocusAndOrigin",
    "testBrowsePlaylistsAndPlayARepeatedSongOrAnotherList",
)
VIEWERS = (
    MEDIA_FILTERS,
    "testDismissAndRestoreMiniPlayerAcrossMedia",
    "testMediaOverviewNarrowsLibraryAndChangesFavorite",
    "testMovieStartsAndReturnsToMusic",
    "testPhotoPagingAndFolderNavigation",
    "testPhotoDashboardPinsFoldersAndOffersAnExplicitImport",
    "testBooksHomeReservesTheReaderAndAudioRow",
    "testBooksMediaPickerTabsAndSeparateIndexes",
    "testPDFReaderFollowsPageNavigation",
    "testBookNavigationUsesSameDestinationsAcrossFormats",
    "testBookmarkRibbonMenuJumpsWithoutChangingMarks",
    "testLibraryBookmarksCombineBooksAndOpenSavedPages",
    "testReaderAppearanceBookmarksAndFinishedShelf",
    "testFinishedBooksTimelineGridAndUndoPreserveResume",
    "testReadEPUBAndComicInLibrary",
    "testBookDownloadOpenAndRemove",
    "testAudiobookChapterTimer",
    "testReadingListsAndFavorites",
    "testBookProgressAtLargeTypeAfterImmediateBack",
    "testAudiobookPauseSkipAndResume",
)

CI_SUITES = {
    "launch": (HEADER_MENUS, *OPENING, MOTION),
    "catalog": BROWSE + TIMELINE,
    "now-playing": (*NOW_PLAYING, MUSIC_SEARCH),
    "media": COLLECTIONS + VIEWERS + AUDIO_FILES,
}

SUITES = {
    **CI_SUITES,
    "accounts": ACCOUNTS,
    "settings-listening": (
        "testAccountMenuReopensConnectionDetailsAcrossTabs",
        "testActiveConnectionDetailsAtLargeText",
        "testInspectCancelAndRemoveOneOfThreeSameNameConnections",
        "testListeningLargeText",
        "testListeningScrub",
    ),
    "library-controls": (
        ACCOUNT_HAPTICS,
        MEDIA_FILTERS,
        "testReadOnlyPlaylistOpensEditableCopyWithOriginalOrderAndRepeats",
        "testMusicBrowseLayoutsSortFilterAndRetention",
    ),
    "opening": (HEADER_MENUS, *OPENING, MUSIC_SEARCH),
    "browsing": (MOTION, *BROWSE, *COLLECTIONS),
    "timeline": TIMELINE,
    "player": NOW_PLAYING + AUDIO_FILES,
    "playback": CI_SUITES["now-playing"] + AUDIO_FILES,
    "viewers": VIEWERS,
    "library": (HEADER_MENUS, MOTION, *BROWSE, *TIMELINE),
}
SPECIAL = {
    "testColdSavedQueueResumeMeasurements", "testQuickConnectSignsInAndOutOfAnIsolatedLiveAccount",
    "testGuestReduceMotionPlayerInputAndRestoration", "testLongLibraryListScrollingPerformance",
    "testTabletDarkLargeArtworkPlayer", "testTabletGlobalSearchAlbumPlayer",
}


def fixture_cases(path):
    return set(re.findall(r"\bfunc\s+(test\w+)\s*\(\s*\)", path.read_text())) - SPECIAL


def simulator_cases():
    return {name for path in (ROOT / "UITests").glob("*.swift") for name in fixture_cases(path)}


def expand_checks(names):
    tests = {}
    for name in names:
        members = SUITES.get(name, (name,))
        if not members:
            raise ValueError(f"Empty UI suite: {name}")
        tests.update(dict.fromkeys(members))
    return list(tests)


def selected_tests(names):
    tests = expand_checks(names)
    unknown = set(tests) - simulator_cases()
    if unknown:
        raise ValueError("Unknown suite or check: " + ", ".join(sorted(unknown)))
    return tests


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


def checked_cases(results, tests):
    recorded = list(cases(results))
    actual = Counter(name for name, _ in recorded)
    expected = Counter(tests)
    if not expected or len(expected) != len(tests):
        raise RuntimeError("Empty or duplicate UI selection")
    if actual != expected:
        missing = sorted((expected - actual).elements())
        extra = sorted((actual - expected).elements())
        raise RuntimeError(f"Expected {len(tests)} UI cases, recorded {len(recorded)}. "
                           f"Missing {missing}. Unexpected or duplicate {extra}.")
    return recorded


def verify(results, tests):
    incomplete = [name for name, status in checked_cases(results, tests) if status != "Passed"]
    if incomplete:
        raise RuntimeError(f"UI cases without a pass: {', '.join(incomplete)}")


KEYBOARD = "XCTAssertTrue failed - Search keyboard remained visible"
SNAPSHOT_TIMEOUT = "Failed to get matching snapshots: Timed out while evaluating UI query."
TRANSIENT = {
    HEADER_MENUS: {KEYBOARD},
    "testMediaRootsKeepActiveTabSearchAndLayoutAcrossSwitches": {KEYBOARD},
    "testQuickConnectSignInCancellationAndDeviceApproval": {
        "failed - The text field did not settle inside the app window",
        SNAPSHOT_TIMEOUT,
    },
    "testPasswordSignInWithKeyboardNextAndGo": {"failed - Field still empty after typing. Keyboard visible true"},
    "testOfflineDownloadsSurviveRelaunchAndPlayRepeatedSongs": {
        "XCTAssertTrue failed - music-category-Playlists", SNAPSHOT_TIMEOUT,
    },
    "testTimelineReturnsToTheSameScrolledAlbumList": {SNAPSHOT_TIMEOUT},
    "testPlayerCoverGesturesKeepThePausedTrack": {"XCTAssertTrue failed - Fast cover pull did not dismiss"},
    "testQueueSearchShowsOneMatchAndReturnsToCurrentSong": {
        "XCTAssertTrue failed - Queue did not return to the paused result",
        "failed - The text field did not settle inside the app window",
    },
    "testMovieStartsAndReturnsToMusic": {"XCTAssertTrue failed - Movie did not open. Play control visible false"},
}


def retry_selection(tests, results, summary):
    recorded = checked_cases(results, tests)
    failed = {name for name, status in recorded if status == "Failed"}
    if not failed or any(status not in ("Passed", "Failed") for _, status in recorded):
        raise RuntimeError("Cannot retry an incomplete or inconsistent XCTest run")
    counts = {"totalTestCount": len(tests), "failedTests": len(failed), "passedTests": len(tests) - len(failed),
              "skippedTests": 0, "expectedFailures": 0}
    if summary["result"] != "Failed" or any(
            type(summary.get(key)) is not int or summary[key] != count for key, count in counts.items()):
        raise RuntimeError("XCTest summary disagrees with the selected tests")
    matched = set()
    for issue in summary["testFailures"]:
        name = issue["testName"].removesuffix("()")
        if (issue["targetName"] != "JukeboxUITests"
                or issue["testIdentifierString"] != f"JukeboxUITests/{name}()"
                or name not in failed or issue["failureText"] not in TRANSIENT.get(name, ())):
            raise RuntimeError("Unrecognized test failure. No automatic retry. Failed cases: "
                               + ", ".join(sorted(failed)))
        matched.add(name)
    if matched != failed:
        raise RuntimeError("Missing XCTest failure details")
    return [name for name in tests if name in failed]


class TestFailure(SystemExit):
    def __init__(self, result):
        super().__init__(f"Xcode test failure in {result}")
        self.result = result


def run_tests(command, derived, tests, retry_flakes, ensure_running=None):
    def run(names):
        filters = [f"-only-testing:JukeboxUITests/JukeboxUITests/{name}" for name in names]
        return xcode([*command, *filters], derived, ensure_running)

    def read(result, section):
        return output("xcrun", "xcresulttool", "get", "test-results", section, "--path", str(result))

    started = time.monotonic()
    try:
        result = run(tests)
    except TestFailure as failure:
        if not retry_flakes:
            raise
        elapsed = time.monotonic() - started
        first = read(failure.result, "tests")
        retry = retry_selection(tests, first, read(failure.result, "summary"))
        print(f"::warning::First pass failed: {', '.join(retry)}. Rechecking {len(retry)} of {len(tests)}.",
              flush=True)
        started = time.monotonic()
        retried = run(retry)
        if retried == failure.result:
            raise RuntimeError("Expected a new result bundle for the retry")
        verify(read(retried, "tests"), retry)
        report = (f"First XCTest run: {elapsed:.1f}s. Recovered after one retry: {', '.join(retry)}. "
                  f"Rechecked {len(retry)} of {len(tests)} on the same build in {time.monotonic() - started:.1f}s. "
                  f"Retained {len(tests) - len(retry)} passes.")
        print(report, flush=True)
        if path := os.environ.get("GITHUB_STEP_SUMMARY"):
            with open(path, "a") as stream:
                print(report, file=stream)
        return retried
    else:
        verify(read(result, "tests"), tests)
        return result


def output(*args):
    return json.loads(subprocess.check_output(args, cwd=ROOT))


def diagnostic(line):
    return line.startswith(("Test Case ", "Testing failed:", "Failing tests:", "** TEST")) or (
        " error:" in line or " failed:" in line or "XCTAssert" in line
    )


def diagnostic_lines(lines):
    remaining = 0
    recent = deque(maxlen=8)
    for line in lines:
        if line.startswith("Test Case ") and " started" in line:
            recent.clear()
        activity = re.match(r"\s*t =\s*[\d.]+s\s+(Launch|Open|Terminate|Wait for|Tap|Find|Press|Swipe|Set Up|Tear Down)\b", line)
        if activity:
            recent.append(activity[0].strip())
        if re.match(r"\s*t =\s*[\d.]+s\s+", line):
            continue
        if " error:" in line or line.startswith("Test Case ") and " failed" in line:
            yield from recent
            recent.clear()
        if line.lstrip().startswith(("Testing failed:", "Failing tests:", "Undefined symbols for architecture")):
            remaining = 16
        if remaining or diagnostic(line):
            yield line.rstrip()
        if remaining:
            remaining -= 1


def xcode(command, results=None, ensure_running=None):
    for attempt in range(2):
        if ensure_running:
            ensure_running()
        result = results / f"Checks-{uuid4().hex[:10]}.xcresult" if results else None
        args = ["xcodebuild", *command]
        if result:
            print(f"Results in {result}", flush=True)
            args.extend(["-resultBundlePath", str(result)])
        stalled = started = test_failed = infrastructure_error = False
        start = time.monotonic()
        with subprocess.Popen(args, cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                              text=True, errors="replace") as process:
            for line in diagnostic_lines(process.stdout):
                if not started and line.startswith("Test Case "):
                    print(f"First case after {time.monotonic() - start:.1f}s.", flush=True)
                started |= "Test Case " in line or " error:" in line or "XCTAssert" in line
                test_failed |= line.startswith("Test Case ") and " failed (" in line
                infrastructure_error |= line.lstrip().startswith(("Testing failed:", "xcodebuild: error:"))
                stalled |= "never finished bootstrapping" in line and "XCTWaiter(StallHandling)" in line
                print(line, flush=True)
        if not process.returncode:
            return result
        if attempt == 0 and result and process.returncode == 65 and stalled and not started:
            print("::warning::XCTest stalled before any case started. Restarting the runner once.", flush=True)
            continue
        if result and process.returncode == 65 and test_failed and not infrastructure_error:
            raise TestFailure(result)
        raise SystemExit(f"Xcode failed with status {process.returncode}")


def build_settings(derived, jobs, *, no_captures=False):
    settings = [
        "-project", "Jukebox.xcodeproj", "-scheme", "Jukebox", "-configuration", "Debug",
        "-derivedDataPath", str(derived), "-jobs", str(jobs),
        "CODE_SIGNING_ALLOWED=NO", "ONLY_ACTIVE_ARCH=YES", "COMPILER_INDEX_STORE_ENABLE=NO",
        "SWIFT_OPTIMIZATION_LEVEL=-Onone", "DEBUG_INFORMATION_FORMAT=dwarf",
    ]
    if no_captures or os.environ.get("GITHUB_ACTIONS") == "true":
        settings.append("JUKEBOX_UI_CONDITIONS=JUKEBOX_CI")
    return settings


def prepare_simulator(udid, keyboard):
    subprocess.run(["xcrun", "simctl", "bootstatus", udid, "-b"], check=True, timeout=300)
    if keyboard:
        subprocess.run([
            "xcrun", "simctl", "spawn", udid, "defaults", "write", "com.apple.keyboard.preferences",
            "DidShowContinuousPathIntroduction", "-bool", "true",
        ], check=True, timeout=300)


def build(derived, jobs, *, no_captures=False):
    start = time.monotonic()
    subprocess.run([sys.executable, "-B", "-m", "tools.prepare"], cwd=ROOT, check=True)
    xcode(["build-for-testing", *build_settings(derived, jobs, no_captures=no_captures),
           "-destination", "generic/platform=iOS Simulator",
           f"ARCHS={platform.machine()}"])
    check_build(derived)
    print(f"Both simulator targets built and checked in {time.monotonic() - start:.1f}s.", flush=True)


def main(arguments=None):
    parser = argparse.ArgumentParser(
        description="Build once and run verified iPhone simulator journeys",
        epilog="Use a simulator you own. A new PosterBoard crash stops an explicitly selected, initially shut-down guest.")
    parser.add_argument("checks", nargs="*", help="Suite (" + ", ".join(SUITES) + ") or fixture case")
    parser.add_argument("--jobs", type=int, default=3, help="Number of concurrent Xcode build tasks")
    parser.add_argument("--repeat", type=int, default=1, help="Run the same build N times, stopping on any failure")
    parser.add_argument("--simulator", type=UUID, help="iPhone simulator ID")
    parser.add_argument("--no-captures", action="store_true",
                        help="Match hosted runs by skipping optional screenshot attachments")
    parser.add_argument("--wait-for-boot", action="store_true",
                        help="Start the selected simulator before Xcode’s app launch timeout")
    parser.add_argument("--prepare-ci-simulator", action="store_true",
                        help="Boot a disposable simulator and mark its Slide to Type introduction as seen")
    parser.add_argument("--retry-flakes", action="store_true",
                        help="Recheck known intermittent failures once on the same fresh CI build")
    parser.add_argument("--derived-data", type=Path, default=ROOT / ".build" / "ui")
    modes = parser.add_mutually_exclusive_group()
    modes.add_argument("--list", action="store_true", help="Show runnable fixture checks")
    modes.add_argument("--build-only", action="store_true", help="Build for the host simulator architecture")
    modes.add_argument("--xctestrun", type=Path, help="Run the supplied build without recompiling")
    args = parser.parse_args(arguments)
    if args.no_captures and args.xctestrun:
        parser.error("A supplied build already has its capture mode set")
    if args.retry_flakes and (not args.prepare_ci_simulator or args.repeat != 1 or args.xctestrun
                              or args.build_only or args.list):
        parser.error("--retry-flakes requires a fresh --prepare-ci-simulator test run without --repeat")
    if args.repeat < 1 or (args.repeat != 1 and (args.list or args.build_only)):
        parser.error("--repeat requires a positive run count and selected tests")
    if args.list:
        print("\n".join(sorted(simulator_cases())))
        return
    if args.jobs < 1:
        parser.error("--jobs must be positive")
    if args.build_only and (args.checks or args.simulator):
        parser.error("--build-only does not run tests")
    if not args.build_only and not args.checks:
        parser.error("Choose at least one suite or fixture case")
    try:
        tests = selected_tests(args.checks)
    except ValueError as error:
        parser.error(str(error))
    with native_slot():
        return execute(args, tests)


def execute(args, tests):
    derived = args.derived_data.resolve()
    derived.mkdir(exist_ok=True, parents=True)
    if args.build_only:
        build(derived, args.jobs, no_captures=args.no_captures)
        return
    start = time.monotonic()
    devices = output("xcrun", "simctl", "list", "devices", "available", "-j")["devices"]
    udid = destination(devices, args.simulator)
    owned = args.simulator is not None and any(
        row.get("udid") == udid and row.get("state") == "Shutdown"
        for group in devices.values() for row in group)
    with check_simulator(udid, owned=owned) as ensure_running:
        result = run_on_simulator(args, tests, udid, derived, start, ensure_running)
    print(f"All {len(tests) * args.repeat} simulator checks passed in {time.monotonic() - start:.1f}s.")
    return result


def run_on_simulator(args, tests, udid, derived, start, ensure_running):
    audio_check = args.prepare_ci_simulator and not args.xctestrun and any(
        suite in args.checks for suite in ("playback", "now-playing"))
    if args.prepare_ci_simulator and not args.xctestrun:
        build(derived, args.jobs, no_captures=args.no_captures)
        prepare_simulator(udid, True)
        args.xctestrun, = (derived / "Build/Products").glob("*.xctestrun")
    elif args.wait_for_boot or args.prepare_ci_simulator:
        prepare_simulator(udid, args.prepare_ci_simulator)
    if args.xctestrun:
        command = ["test-without-building", "-xctestrun", str(args.xctestrun.resolve(strict=True))]
    else:
        subprocess.run([sys.executable, "-B", "-m", "tools.prepare"], cwd=ROOT, check=True)
        command = ["test", *build_settings(derived, args.jobs, no_captures=args.no_captures)]
    print(f"Ready for XCTest after {time.monotonic() - start:.1f}s.", flush=True)
    options = [
        "-destination", f"platform=iOS Simulator,id={udid}", "-parallel-testing-enabled", "NO",
        "-collect-test-diagnostics", "never",
    ]
    for index in range(args.repeat):
        if args.repeat > 1:
            print(f"Run {index + 1} of {args.repeat}", flush=True)
        result = run_tests([*command, *options], derived, tests, args.retry_flakes, ensure_running)
        command[0] = "test-without-building"
    if audio_check:
        if ensure_running:
            ensure_running()
        app = args.xctestrun.parent / "Debug-iphonesimulator/Jukebox.app"
        run_session_check(udid, app, disposable=args.prepare_ci_simulator)
    return result


if __name__ == "__main__":
    main()
