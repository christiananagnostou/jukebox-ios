# Local validation for Jukebox agents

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

Use `python3 -B -m tools.native_slot status` before planning an interactive session. If busy, continue non-native work. The Core and UI runners take the shared lock automatically. Queue a single focused command and let it wait. For a direct foreground build, use `python3 -B -m tools.native_slot xcodebuild` with your normal arguments and `-jobs 1`. Keep DerivedData in your worktree. Coordinate the lifetime of any simulator outside the command. Shut down only the simulator you created. Never point a test at someone else's device.

### If PosterBoard quits unexpectedly

A stack of macOS alerts can come from one simulator repeatedly restarting PosterBoard. Check the newest `~/Library/Logs/DiagnosticReports/PosterBoard-*.ips`. In the [crash report](https://developer.apple.com/documentation/xcode/interpreting-the-json-format-of-a-crash-report), look for `parentProc` equal to `launchd_sim` and match the UUID at the end of `coalitionName` to `xcrun simctl list devices`. Alert windows can outlive a test run. Use the report time and device ID to identify the affected run.

- Stop your test and shut down only the matching simulator you created with `xcrun simctl shutdown "$SIMULATOR_UDID"`. If it belongs to someone else, notify the owner. Leave crash reporting enabled and keep the reports private.
- Use a fresh disposable device under the shared lock. Retry just the interrupted checks. A simulator shutdown can cause an XCTest launch error. Record interrupted cases separately from app failures.
- Local `tools.ui_test` checks for two or more distinct crashes in the last 24 hours before using a device. If you explicitly pass a shut-down simulator with `--simulator`, the runner also checks during the run and stops that device on the first new matching report. Automatically chosen or already running devices only get the initial check. Copies and delayed reports from older runs do not trigger a shutdown. Hosted jobs skip this local safeguard.

## Before publishing

When the shared native slot is busy, the runner prints the wait in seconds as soon as it acquires the lock. Record it separately from simulator setup, first case startup and test execution. The outer preflight time already includes its native waits.

Use a current local `origin/main`. The command does no fetching, pushing, dispatching or merging. It compares your commit with the merge base, checks whitespace, previews the ready PR jobs, and runs the local syntax and tooling checks. On macOS it checks the project and app transport settings too. Local changes at either boundary or a changed HEAD invalidate the result.

Choose the applicable checks. Replace the example class, journey and device ID with your own.

```sh
python3 -B -m tools.verify --ready
python3 -B -m tools.verify --ready --core BookGuideTests
python3 -B -m tools.verify --ready --ui testListeningDashboard --simulator "$SIMULATOR_UDID"
```

Combine the two flags to do both in a single invocation. Repeating a flag combines its selections and runs overlapping tests once. Bare `--core` runs the quick suite and prints the deferred clock tests. Use it separately from named Core filters. Without either flag the command starts no Core or simulator tests. A Swift parse alone cannot check types. Run native tests for changed behavior and record any checks you could not run. Reuse relevant evidence from the same revision. After changing code, repeat affected checks.

Ready checks and fresh reproductions from a GitHub job skip optional screenshot attachments. Screenshots used in assertions still run. For a [build review](design-review.md), first try `python3 -B -m tools.ui_capture album-origin --result "$RESULT"` with the existing .xcresult path and a literal capture name from the test. If the capture is missing, use `python3 -B -m tools.ui_capture album-origin --jobs 1 --simulator "$SIMULATOR_UDID"`. For a full visual run, `tools.ui_test` keeps attachments by default. A prebuilt `.xctestrun` retains its original mode.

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

The Native UI and combined simulator jobs run every selected case first. With `--retry-flakes` they can recover once inside that job if Xcode records a complete result and each failure matches a [known case and diagnostic](ui_test.py). Only failed cases run again, in the original order, on the same build and device. A warning and job summary retain the failure names, counts and timings. A second failure, unrelated assertion, crash, skip, duplicate, missing or unexpected case leaves the job red. Audio validation remains separate.

Normal local runs and `--repeat` stay strict. A new commit, new CI job or manual rerun starts fresh. Passing cases are never copied across jobs. Retrying only failures preserves the selected first pass. It does not exercise a passing test a second time to detect instability. Use `--repeat` locally when investigating intermittent behavior.

Publish once per reviewable revision. Reserve hosted Macs for required native checks, full integration and cases needing a clean runner. Check the actual plan for the current head. Earlier branches can request Macs even in draft. Keep incomplete edits local unless collaboration needs a draft.

Use one watch for the PR once the expected checks appear. When a test fails, inspect the failing case and reproduce it locally before another hosted run. For runner assignment failures, `python3 -B -m tools.ci_retry RUN_ID` previews eligible work. Use `--retry` once the workflow finishes and only for a confirmed missing runner. Never cancel another agent's work to make room. A changed revision needs new validation. A green local report, an older commit or a skipped draft check cannot replace the ready revision's required checks.
