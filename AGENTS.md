# Working on Jukebox UI

Start visual changes with a named SwiftUI preview of the screen state you want to improve. A contributor should be able to see the same problem again without an account or a remembered sequence of taps.

## Keep reviews visible

For UI work, use the [local review workflow](tools/design-review.md) by default. Start or resume your own list with `python3 -B -m tools.design_review .build/reviews/design --init design`, substituting your stable owner name. Omit `--init` on subsequent runs. Share the tasks link at the start of a batch. Regenerate it as work starts or finishes, then share the latest build link with the changes first, actual fixture captures and a short check for each interaction. Use one comparison for a small fix. Keep each owner's files local and reuse the shared templates and catalog icon. Never put personal captures in the review. Distinguish a study, a simulator result and an installed build.

## Validate locally first

For multiple changes, follow the [shared development and release workflow](CONTRIBUTING.md). Assign one integration owner per batch, combine trusted commits with `tools.local_batch`, and run the union of focused checks once on the candidate. Share the ordered commit IDs and tree ID when dividing work across Macs.

1. Use a separate worktree per agent. Keep experiments and fixups local. Check the affected behavior with the smallest relevant test. Run `python3 -B -m tools.verify` while editing for quick cross-project checks. No GitHub request is needed.
2. Commit related edits together. Run `python3 -B -m tools.verify --ready` on the clean commit. Add `--core BookGuideTests` for a matching Core test or `--ui testListeningDashboard --simulator UUID` for a focused journey on your own simulator. Use the actual tests for your change. Repeated selections run together. Ready checks skip optional screenshots just like GitHub. The [local validation guide](tools/local-validation.md) covers shared Mac use, failures and which checks belong on GitHub.
3. Publish one tested revision when ready. Record the commit and checks in the PR. Use GitHub for independent integration, platform coverage and required checks. Reuse the current run and avoid a second manual matrix. Confirm the current head and every expected result before an authorized merge. A local pass or skipped job cannot authorize a merge.

For fixture tests, use `appears(within:)` for a positive existence check. Wait for the actual state you need before interacting or measuring. Keep absence windows, navigation checks and gesture assertions intact. A screenshot, sleep or extra tap cannot establish readiness.

## Before pushing

Keep a PR in draft while you expect more pushes. Drafts run Linux checks and defer Macs. Mark it ready when the change is complete, then verify the new native results for that revision. A skipped draft job provides no merge evidence.

Run `python3 -B -m tools.ci_plan` to estimate the Mac jobs for a ready PR. It uses your local `origin/main`, includes uncommitted and new nonignored files, and makes no network calls. Use `--draft` to check a draft. Inspect unexpected shared changes and keep unrelated edits separate. Run focused checks before pushing related fixes together. Reuse the current head’s CI run while it is pending. A local plan does not establish that a test passed.

## Watch pull request checks

Once the expected jobs appear on the current head, start one `gh pr checks NUMBER --watch --fail-fast --interval 30`. Keep the process handle and work on independent tasks while it polls. Inspect the first failure promptly. Other jobs may still be running.

After a push, rerun or draft change, check which jobs apply again. Before merging, compare `gh pr view NUMBER --json headRefOid` with the tested commit and `gh pr checks NUMBER` with the expected job list. A missing or pending job leaves verification open.

## Compose shared UI

Use atomic design to decide where a change belongs. Trace a similar screen in another collection before adding a component.

- Start with [AppTheme](App/DesignSystem/AppTheme.swift) for semantic type, colors, spacing, radii and touch targets. Use Dynamic Type for controls and captions. Reader font and page appearance preferences apply to the document only.
- Build from the smallest existing parts. Look in [DesignSystem](App/DesignSystem) for artwork, labels, actions, loading states, shelf headings and [Library controls](App/DesignSystem/LibraryControls.swift). A shared interaction should have one implementation, including accessibility, motion and hit testing.
- Use the [shared music menu](Design/Navigation.md#music-actions) for album and song buttons. Check tap, hold, slide, release and cancellation alongside scrolling.
- Start a cold load with [Loading states](Design/LoadingStates.md#choose-a-loading-layout) and the real content layout. Keep valid rows in place during refresh. Use one status for assistive technologies, never a separate loader per tile.
- Compose repeated arrangements into reusable views. For example, a detail header can place artwork, identity and actions while each feature supplies the content and behavior. Keep media-specific decisions such as page navigation, album playback and photo zoom in their features. Prefer a small view builder over a growing list of flags or a dependency on an unrelated feature store.
- Keep feature-only views beside their screen in `App/Features`. Promote a pattern to `App/DesignSystem` when it has real consumers across features. Exercise representative callers together when changing a shared component.
- Use [PageChrome](App/DesignSystem/PageChrome.swift) for pinned controls. Add `.pageBar(.top)` or `.pageBar(.bottom)` to the page and place Library choices in `LibraryControlRow`. A standalone scroll view uses `.pageScrollEdges()`. `BrowseScrollViewport` already provides it. For a mix of scrolling and fixed pages, `PagedViewport` keeps the document in place when the controls hide. Check both edges with the mini player and check that hiding the controls leaves no tint.
- For a short settings or choice drawer, follow the [drawer pattern](Design/Navigation.md#drawers). Start with the Settings form rows and `PageDrawer`. Reuse `LibrarySortSheet` for sorting and filters. Fit the initial height to the visible content and keep native expansion and collapse. Verify both heights, a nested choice and large text.

## Own state and resource lifetimes

For any data read, follow the [data-loading guide](docs/data-loading.md). Reuse MusicBrowser or MediaSpace, build a typed request and keep policy in MusicQueries or MediaPageReader. Use QueryCache for shared work. Keep credentials, permissions, writes and streams on their dedicated paths. Check cancellation, invalidation, account changes and request counts in the same batch.

Keep one owner for a query, selection or navigation path. Check the existing browser, artwork and storage code before adding state or another fetch. Keep loading and cache policy out of individual tiles.

- Scope reusable results to the active account, library, resource identity and relevant request parameters. Invalidate changed content, reject stale completions after a switch, and clear private state on loss of access. Share identical in-flight work while consumers remain.
- Reserve the final layout on a cold load. Show valid cached content immediately through refresh. Keep thumbnail work bounded and separate from original files, offline downloads and durable reading or playback positions. Preserve supplied book art and the PDF first-page fallback.
- For loading changes, compare request counts, bytes and visible layout on cold open, warm return and relaunch. Include cancellation, an unavailable server and account switching. Use deterministic fixtures and report measured results separately from targets.

## Edit and inspect

1. Prepare the demo media with `python3 -B -m tools.prepare`. Open the Jukebox scheme in Xcode and the canvas for [CatalogPreview.swift](App/Acceptance/CatalogPreview.swift). **Invented catalog — memory only** opens the app shell. The shared component previews cover both appearances and large right-to-left text.
2. Choose the smallest production view that shows the issue. Supply invented inputs through its existing owners. For a shell or scroll issue, keep the surrounding navigation, mini player and scroll position in the fixture. Give loading, populated and cached refresh independent, deterministic inputs. A sleep or a slow server makes a poor loading fixture.
3. Capture the starting state. Edit, render the same preview again, and inspect the image at the same size. Xcode's preview capture is available to agents with an Xcode connection. The live canvas also supports interaction. Check that the intended edit is visible. A successful compilation alone gives no pixel or interaction evidence.
4. Exercise the variants that affect the change. For a content reveal, compare the bounds of the same artwork, labels and row in the cold and populated states. Check a warm return, Reduce Motion, and a narrow or large-text layout. Compare the real Play hit target when its visible symbol gets smaller. If a preview draws example chrome or content, label it as a design study.
5. Rebuild and relaunch for type or initializer changes, stored state, launch logic, assets, or persistence. Use the normal app and the relevant UI or device checks for navigation restoration, keyboard and audio routes, physical scroll performance, and release verification. A queue restoration check starts in a fresh process.

On a shared Mac, use `python3 -B -m tools.ui_test` and `python3 -B -m tools.core` with `--jobs 1` for local checks. They share a native job slot across worktrees. For a direct command, prefix `xcodebuild` with `python3 -B -m tools.native_slot`. Coordinate any separate simulator sessions with other agents. Shut down only a simulator you created when you finish. If PosterBoard starts crashing, [match its report to your simulator](tools/local-validation.md#if-posterboard-quits-unexpectedly) before retrying. Keep Mac crash alerts enabled.

## Keep what you learn

In a UI pull request, name the fixture, the before-and-after observation, and the check that established it. When a finding applies to another screen, update the shared preview or add a regression assertion near its owner. For example, playlist skeletons can use the same row insets and cover slot as a real track, with a cold and populated capture proving the alignment. Check the trailing duration too. In the playlist study, the covers stayed in place while a leading-aligned duration moved as its text appeared. Giving the placeholder and time the same trailing alignment fixed that shift. Keep personal screenshots, media and account details out of fixtures.

Use Xcode Previews by default. If restoring an interactive position still dominates editing time, evaluate a simulator-only reload tool separately. Compare time from save to the visible edit across repeated changes, and count missed renders and lost positions before adopting it. [Working with the Xcode canvas](https://developer.apple.com/documentation/xcode/interacting-with-previews-in-the-canvas)
