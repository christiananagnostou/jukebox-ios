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
    "testGameCollectionHasSeparateSearchAndFormatViews",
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
    "testMiniPlayerParksOnEitherSideAndKeepsItsSong",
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
    "testPhotoPagingAndGamesFolderChoice",
    "testPhotoDashboardPinsFoldersAndOffersAnExplicitImport",
    "testBooksHomeReservesTheReaderAndAudioRow",
    "testBooksMediaPickerTabsAndSeparateIndexes",
    "testPDFReaderFollowsPageNavigation",
    "testReaderAppearanceBookmarksAndFinishedShelf",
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


def selected_tests(names):
    available = {case: (case,) for case in simulator_cases()}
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


def xcode(command, results=None):
    for attempt in range(2):
        result = results / f"Checks-{uuid4().hex[:10]}.xcresult" if results else None
        args = ["xcodebuild", *command]
        if result:
            print(f"Results in {result}", flush=True)
            args.extend(["-resultBundlePath", str(result)])
        stalled = started = False
        start = time.monotonic()
        with subprocess.Popen(args, cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                              text=True, errors="replace") as process:
            for line in diagnostic_lines(process.stdout):
                if not started and line.startswith("Test Case "):
                    print(f"First case after {time.monotonic() - start:.1f}s.", flush=True)
                started |= "Test Case " in line or " error:" in line or "XCTAssert" in line
                stalled |= "never finished bootstrapping" in line and "XCTWaiter(StallHandling)" in line
                print(line, flush=True)
        if not process.returncode:
            return result
        if attempt == 0 and result and process.returncode == 65 and stalled and not started:
            print("::warning::XCTest stalled before any case started. Restarting the runner once.", flush=True)
            continue
        raise SystemExit(f"Xcode failed with status {process.returncode}")


def build_settings(derived, jobs):
    settings = [
        "-project", "Jukebox.xcodeproj", "-scheme", "Jukebox", "-configuration", "Debug",
        "-derivedDataPath", str(derived), "-jobs", str(jobs),
        "CODE_SIGNING_ALLOWED=NO", "ONLY_ACTIVE_ARCH=YES", "COMPILER_INDEX_STORE_ENABLE=NO",
        "SWIFT_OPTIMIZATION_LEVEL=-Onone", "DEBUG_INFORMATION_FORMAT=dwarf",
    ]
    if os.environ.get("GITHUB_ACTIONS") == "true":
        settings.append("OTHER_SWIFT_FLAGS=$(inherited) -DJUKEBOX_CI")
    return settings


def prepare_simulator(udid, keyboard):
    subprocess.run(["xcrun", "simctl", "bootstatus", udid, "-b"], check=True, timeout=300)
    if keyboard:
        subprocess.run([
            "xcrun", "simctl", "spawn", udid, "defaults", "write", "com.apple.keyboard.preferences",
            "DidShowContinuousPathIntroduction", "-bool", "true",
        ], check=True, timeout=300)


def build(derived, jobs):
    start = time.monotonic()
    subprocess.run([sys.executable, "-B", "-m", "tools.prepare"], cwd=ROOT, check=True)
    xcode(["build-for-testing", *build_settings(derived, jobs), "-destination", "generic/platform=iOS Simulator",
           f"ARCHS={platform.machine()}"])
    check_build(derived)
    print(f"Both simulator targets built and checked in {time.monotonic() - start:.1f}s.", flush=True)


def main():
    parser = argparse.ArgumentParser(description="Build once and run verified iPhone simulator journeys")
    parser.add_argument("checks", nargs="*", help="Suite (" + ", ".join(SUITES) + ") or fixture case")
    parser.add_argument("--jobs", type=int, default=3, help="Number of concurrent Xcode build tasks")
    parser.add_argument("--repeat", type=int, default=1, help="Run the same build N times, stopping on any failure")
    parser.add_argument("--simulator", type=UUID, help="iPhone simulator ID")
    parser.add_argument("--wait-for-boot", action="store_true",
                        help="Start the selected simulator before Xcode’s app launch timeout")
    parser.add_argument("--prepare-ci-simulator", action="store_true",
                        help="Boot a disposable simulator and mark its Slide to Type introduction as seen")
    parser.add_argument("--derived-data", type=Path, default=ROOT / ".build" / "ui")
    modes = parser.add_mutually_exclusive_group()
    modes.add_argument("--list", action="store_true", help="Show runnable fixture checks")
    modes.add_argument("--build-only", action="store_true", help="Build for the host simulator architecture")
    modes.add_argument("--xctestrun", type=Path, help="Run the supplied build without recompiling")
    args = parser.parse_args()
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
        execute(args, tests)


def execute(args, tests):
    derived = args.derived_data.resolve()
    derived.mkdir(exist_ok=True, parents=True)
    if args.build_only:
        build(derived, args.jobs)
        return
    start = time.monotonic()
    devices = output("xcrun", "simctl", "list", "devices", "available", "-j")["devices"]
    udid = destination(devices, args.simulator)
    audio_check = args.prepare_ci_simulator and not args.xctestrun and any(
        suite in args.checks for suite in ("playback", "now-playing"))
    if args.prepare_ci_simulator and not args.xctestrun:
        build(derived, args.jobs)
        prepare_simulator(udid, True)
        args.xctestrun, = (derived / "Build/Products").glob("*.xctestrun")
    elif args.wait_for_boot or args.prepare_ci_simulator:
        prepare_simulator(udid, args.prepare_ci_simulator)
    if args.xctestrun:
        command = ["test-without-building", "-xctestrun", str(args.xctestrun.resolve(strict=True))]
    else:
        subprocess.run([sys.executable, "-B", "-m", "tools.prepare"], cwd=ROOT, check=True)
        command = ["test", *build_settings(derived, args.jobs)]
    print(f"Ready for XCTest after {time.monotonic() - start:.1f}s.", flush=True)
    options = [
        "-destination", f"platform=iOS Simulator,id={udid}", "-parallel-testing-enabled", "NO",
        "-collect-test-diagnostics", "never",
        *(f"-only-testing:JukeboxUITests/JukeboxUITests/{name}" for name in tests),
    ]
    for index in range(args.repeat):
        if args.repeat > 1:
            print(f"Run {index + 1} of {args.repeat}", flush=True)
        result = xcode([*command, *options], derived)
        verify(output("xcrun", "xcresulttool", "get", "test-results", "tests", "--path", str(result)), tests)
        command[0] = "test-without-building"
    if audio_check:
        app = args.xctestrun.parent / "Debug-iphonesimulator/Jukebox.app"
        run_session_check(udid, app, disposable=args.prepare_ci_simulator)
    print(f"All {len(tests) * args.repeat} simulator checks passed in {time.monotonic() - start:.1f}s.")


if __name__ == "__main__":
    main()
