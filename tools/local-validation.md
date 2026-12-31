# Validating Jukebox

Develop in a separate checkout. Keep the worktree with the task until it lands. Run the narrowest check that can expose the issue during iteration. Keep changes local until the result needs review or independent validation.

| Task | Local command or evidence |
| --- | --- |
| Syntax or source paths | `python3 -B -m tools.verify --syntax-only` |
| Fast project checks while editing | `python3 -B -m tools.verify` |
| Core regression | `python3 -B -m tools.core BookGuideTests --jobs 1` |
| Repeated Core regression | Add `--repeat 5` to run five fresh processes after one build |
| UI change | Capture the named preview before and after. Choose a journey with `python3 -B -m tools.ui_test --list` and run it on a simulator you own. |
| Clean, committed revision | `python3 -B -m tools.verify --ready` |

## One Mac, many worktrees

Use `python3 -B -m tools.native_slot status` before planning an interactive session. If busy, continue non-native work. The Core and UI runners take the shared lock automatically. Queue a single focused command and let it wait. For a direct foreground build, use `python3 -B -m tools.native_slot xcodebuild` with your normal arguments and `-jobs 1`. Add `--no-wait` before the command to return status 75 if busy. Keep DerivedData in your worktree. Coordinate the lifetime of any simulator outside the command. Shut down only the simulator you created. Never point a test at someone else's device.

### If PosterBoard quits unexpectedly

A stack of macOS alerts can come from one simulator repeatedly restarting PosterBoard. Check the newest `~/Library/Logs/DiagnosticReports/PosterBoard-*.ips`. In the [crash report](https://developer.apple.com/documentation/xcode/interpreting-the-json-format-of-a-crash-report), look for `parentProc` equal to `launchd_sim` and match the UUID at the end of `coalitionName` to `xcrun simctl list devices`. Alert windows can outlive a test run. Use the report time and device ID to identify the affected run.

- Stop your test and shut down only the matching simulator you created with `xcrun simctl shutdown "$SIMULATOR_UDID"`. If it belongs to someone else, notify the owner. Leave crash reporting enabled and keep the reports private.
- Use a fresh disposable device under the shared lock. Retry just the interrupted checks. A simulator shutdown can cause an XCTest launch error. Record interrupted cases separately from app failures.
- Local `tools.ui_test` checks for two or more distinct crashes in the last 24 hours before using a device. If you explicitly pass a shut-down simulator with `--simulator`, the runner also checks during the run and stops that device on the first new matching report. Automatically chosen or already running devices only get the initial check. Copies and delayed reports from older runs do not trigger a shutdown. Hosted jobs skip this local safeguard.

## Before publishing

When the shared native slot is busy, the runner prints the wait in seconds as soon as it acquires the lock. Record it separately from simulator setup, first case startup and test execution. The outer preflight time already includes its native waits.

Refresh `origin/main` before validation. On a shallow clone, make sure the merge base is present. The `tools.verify --ready` command does no fetching, pushing, dispatching or merging. It compares your commit with the merge base, checks whitespace, previews the ready PR jobs, and runs the local syntax and tooling checks. On macOS it also checks app transport settings. Run `python3 -B -m tools.project` separately for project membership. Local changes at either boundary or a changed HEAD invalidate the result.

Choose the applicable checks. Replace the example class, journey and device ID with your own.

```sh
python3 -B -m tools.verify --ready
python3 -B -m tools.verify --ready --core BookGuideTests
python3 -B -m tools.verify --ready --ui testListeningDashboard --simulator "$SIMULATOR_UDID"
```

Combine the two flags to do both in a single invocation. Repeating a flag combines its selections and runs overlapping tests once. Bare `--core` runs the quick suite and prints the deferred clock tests. Use it separately from named Core filters. Without either flag the command starts no Core or simulator tests. A Swift parse alone cannot check types. Run native tests for changed behavior and record any checks you could not run. Reuse relevant evidence from the same revision. After changing code, repeat affected checks.

Ready checks and fresh reproductions from a GitHub job skip optional screenshot attachments. Screenshots used in assertions still run. For a [build review](design-review.md), first try `python3 -B -m tools.ui_capture album-origin --result "$RESULT"` with the existing .xcresult path and a literal capture name from the test. If the capture is missing, use `python3 -B -m tools.ui_capture album-origin --jobs 1 --simulator "$SIMULATOR_UDID"`. For a full visual run, `tools.ui_test` keeps attachments by default. A prebuilt `.xctestrun` retains its original mode.

## Full and specialized checks

Use `xcrun simctl list devices available` to find your simulator. Set `SIMULATOR_UDID` to its UUID. For the full local Core and PR simulator selections, run both commands.

```sh
python3 -B -m tools.core --jobs 1
python3 -B -m tools.ui_test launch catalog now-playing media --jobs 1 --simulator "$SIMULATOR_UDID"
```

Check the [current groups](ui_test.py) before quoting coverage. This local selection excludes the separate hosted native audio check, hardware, live accounts and specialized iPad journeys. Core uses incremental SwiftPM builds. Use `--quick` to defer long playback checks or `swift test --jobs 1` for a conventional run. Direct Swift commands bypass the native slot. Reserve the Mac with the other owners first, including for the timing and Jellyfin checks below.

| Question | Check |
| --- | --- |
| Does a gesture fail intermittently? | `python3 -B -m tools.ui_test testAudiobookPauseSkipAndResume --repeat 3 --jobs 1 --simulator "$SIMULATOR_UDID"` builds once and stops at the first failure. |
| Does the filter bar fit? | Prepare fixtures and test the **JukeboxAppTests** scheme. Its host runs an invented, muted catalog and measures the production bar at 320 points. Use the Jukebox scheme for journeys. |
| Did source membership change? | `python3 -B -m tools.project` checks synchronized groups. The simulator build checks compiler file lists against disk. |
| Is queue size delaying restoration? | Run the following 48-launch Core fixture. It reports milliseconds to authenticated Home and to usable Music for empty, 40-entry and 7,790-entry queues with fixed request delays. |

```sh
swift test --jobs 1 -Xswiftc -DMEASURE_ACCOUNT_STARTUP --filter AccountStartupTimingTests
```

### Check the onscreen keyboard

On a physical iPhone, XCTest can expose individual keys while both the keyboard container and “Next keyboard” are absent. Use `enterText` for a real field tap and expected value. Use `app.waitForKeyboard(visible:)` for transitions and `app.isKeyboardVisible` for immediate checks. Keep the container, individual keys and “Next keyboard” button in a single accessibility query. Dismissal requires all three signals to disappear together. For geometry, unwrap `app.keyboardFrame` to use the panel or the combined key frames.

Run `testPhotoSearchShowsContainingFolderAndReturns` on the affected device with the invented catalog. Verify that Return dismisses the keyboard, tapping the field reopens it with the query intact, and a second Return restores the tab bar and photo row positions.

### Test against Jellyfin 12.4

To repeat the Jellyfin 12.4 compatibility check on a Mac, unpack the stock server and Jellyfin FFmpeg and pass their executable paths to the test. [Jellyfin 12.4 release](https://github.com/jellyfin/jellyfin/releases/tag/v12.4)

```sh
swift build --build-system native --build-tests --jobs 1 -Xswiftc -DSTOCK_JELLYFIN_TEST --scratch-path .build/stock
python3 -B -m tools.stock_test --scratch-path .build/stock \
  --jellyfin /path/to/jellyfin --ffmpeg /path/to/ffmpeg
```

The check starts a temporary loopback server, signs in with a password and Quick Connect, plays the same FLAC in Original and High through AVPlayer, and verifies a private playlist copy with a repeated song. It also checks direct and converted video and audiobook playback, a second client observing a pause and resuming an audiobook, photo decoding, PDF pages, the library index, Home filters, favorites and watched status. It removes the fixture server and accounts when it finishes.

## Measure a device Release build

For app size comparisons, keep the SDK, destination, fixture generator and packaging options identical. Use a fresh worktree per revision. Run this unsigned check in each one.

```sh
python3 -B -m tools.prepare
python3 -B -m tools.native_slot xcodebuild -quiet -project Jukebox.xcodeproj \
  -scheme Jukebox -configuration Release -destination 'generic/platform=iOS' \
  -derivedDataPath "$PWD/.build/device" -jobs 1 CODE_SIGNING_ALLOWED=NO \
  DEPLOYMENT_POSTPROCESSING=YES STRIP_INSTALLED_PRODUCT=YES STRIP_STYLE=all \
  DEBUG_INFORMATION_FORMAT=dwarf-with-dsym build
products=.build/device/Build/Products/Release-iphoneos
find "$products/Jukebox.app" -type f -exec stat -f %z {} + | awk '{bytes += $1} END {print bytes}'
xcrun dwarfdump --uuid "$products/Jukebox.app/Jukebox" "$products/Jukebox.app.dSYM"
```

The byte count covers the local app bundle. For App Store estimates use an [app thinning size report](https://developer.apple.com/documentation/xcode/reducing-your-app-s-size).

For an authorized signed device build, use the same four packaging settings with your usual signing configuration. Xcode separates symbols before signing. Keep the matching dSYM outside the app, indexed by the UUID printed for both files. Leave these overrides off for normal debugging and profiling.

## Reproduce failed simulator cases

Run `python3 -B -m tools.ui_failed PATH.xcresult` with the failing result bundle, or replace the path with the numeric **job ID** after `/job/` in a GitHub Actions URL. The GitHub option reads that exact job with the signed-in `gh` CLI. The preview lists only cases whose last recorded outcome was a failure.

Add `--simulator UUID` to run that selection locally with one worker. To reuse an existing build, append `--xctestrun PATH.xctestrun` only when it matches the revision under investigation. After editing code, omit that option to rebuild. This command reproduces failures for diagnosis. It cannot establish that the full suite passed or update a GitHub check.

## On GitHub

Run `python3 -B -m tools.ci_plan` locally before publishing. It checks changes against your local `origin/main`, including uncommitted and new nonignored files. Add `--draft` to preview deferred native jobs. A plan estimates work. Only the actual run establishes results.

1. Publish one tested revision. Use a draft while more edits are expected. Drafts run Linux checks and defer Macs. Mark ready when complete. Verify the expected jobs after a push, draft change or retry.
2. Start one `gh pr checks NUMBER --watch --fail-fast --interval 30` once the jobs appear. Keep the handle, work on other tasks and inspect the first failure promptly. Reuse the current run. Never cancel someone else’s work.
3. Before an authorized merge compare `gh pr view NUMBER --json headRefOid` with the tested commit and `gh pr checks NUMBER` with the expected list. Missing, pending or skipped required results leave verification open. An older revision or a local pass cannot satisfy them.

### Which jobs run

The [planner](ui_ci.py) selects the affected suites for a mapped feature, including dependent test cases. Shared, mixed or unknown app changes run all four groups. Runner-only paths can select a build check. The [Core workflow](../.github/workflows/core-tests.yml) covers package, test, project and transport changes. The weekly run groups Settings, Listening and Library controls.

For independent coverage use **Actions → Native UI → Run workflow**. Enter fixture names or suites separated by spaces in **check**, such as `testAudiobookPauseSkipAndResume testAudiobookChapterTimer`. Overlapping selections run once. A batch must fit the largest group. Leaving the field empty requests the full matrix.

For two to five trusted heads in this repository, plan with `python3 -B -m tools.ci_batch SHA1 SHA2` on the intended base. **Combined checks** on main accepts full IDs in dependency order. Linux checks and conflict detection precede Mac work. Each runner reproduces the combined tree. Results cover only that base, order and tree. Individual PRs still require their own checks.

### When a job fails

Reproduce actual failures [locally](#reproduce-failed-simulator-cases). For an unassigned Mac, preview with `python3 -B -m tools.ci_retry RUN_ID`. Add `--wait 120 --retry` to wait up to two hours and request one retry on a current ready PR. Each unsuccessful job must have zero steps and the runner shortage annotation. A test failure, manual cancellation or newer commit stops this retry. Check the resulting run.

The Native UI and combined simulator jobs run every selected case first. With `--retry-flakes` they can recover once inside that job if Xcode records a complete result and each failure matches a [known case and diagnostic](ui_test.py). Only failed cases run again, in the original order, on the same build and device. A warning and job summary retain the failure names, counts and timings. A second failure, unrelated assertion, crash, skip, duplicate, missing or unexpected case leaves the job red. Audio validation remains separate.

Normal local runs and `--repeat` stay strict. A new commit, new CI job or manual rerun starts fresh. Passing cases are never copied across jobs. Retrying only failures preserves the selected first pass. It does not exercise a passing test a second time to detect instability. Use `--repeat` locally when investigating intermittent behavior.
