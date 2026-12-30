# Working on Jukebox

Give each agent its own worktree and stable owner name. Start from current `origin/main`. Agree on who owns each shared file and who will integrate the batch. Keep experiments local.

## Start every batch with a visible list

Use the [shared local board](tools/design-review.md). From each worktree, run one command with your own stable lowercase name in place of `design`. It starts or resumes your list and refreshes the board.

```sh
python3 -B -m tools.design_review --owner design
```

Edit only your own `.reviews/design/review.json`, replacing `design` with your name. List every requested outcome, open question and handoff. Rerun the same command and share the first link, the **shared board**. Keep task IDs stable. Update the list and rerun as work changes, including later requests and evidence. The ignored `.reviews` shortcut leads to the same private folder for this Mac user. Never commit its contents.

Keep one stable address per design study. Check the board first, update `~/Jukebox Reviews/<owner>/<topic>-study/index.html` in place and share the same board link to the study every time. Never create numbered, dated or versioned study copies.

Preserve release notes across builds. Use text for historical entries and a few matching fixture comparisons for new UI changes. Distinguish a study, a simulator result and a verified installation.

## Find the owner before editing

| Question | Start here |
| --- | --- |
| Which screen or test covers the behavior? | [App map](docs/app-map.md) |
| What works today and what still needs evaluation? | [Jellyfin features](docs/features.md) and [structured records](docs/features.json) |
| Which shared view, gesture or visual role applies? | [Design guides and previews](Design/README.md) |
| Where does the request, cache or write belong? | [Data loading](docs/data-loading.md) |
| Which local and hosted checks apply? | [Validation](tools/local-validation.md) and [batch integration](CONTRIBUTING.md) |

When behavior changes, update the route or feature record and run `python3 -B -m tools.features` after editing the JSON. Keep studio exports and local review captures separate.

Keep one owner for each selection, navigation path and query. Use the existing MusicBrowser or MediaSpace with a typed request. Keep policy in MusicQueries or MediaPageReader and share in-flight reads through QueryCache. Credentials, permissions, writes and streams follow their dedicated paths. Keep I/O and cache decisions out of tiles.

Scope reuse to account, library, resource and request parameters. Reject stale completions, invalidate changes and clear private state on access loss. Reserve the final layout on cold load. Keep valid content visible during refresh. Bound thumbnail work separately from originals, downloads and saved positions. Preserve book art and the PDF first-page fallback. For loading changes compare requests, bytes and layout on cold open, warm return and relaunch. Cover cancellation, an unavailable server and account switching. Separate measurements from targets.

## Compose and verify UI

Start visual changes with a **named SwiftUI preview**. Run `python3 -B -m tools.prepare`, open the Jukebox scheme and choose [Invented catalog — memory only](App/Acceptance/CatalogPreview.swift) or a smaller production view. Supply deterministic invented data through existing owners. Preserve navigation, scroll position and the mini player where relevant. Give cold, populated and refreshing states separate inputs.

Use atomic design. Trace a similar screen in another collection. Start with [AppTheme](App/DesignSystem/AppTheme.swift) for semantic type, color, spacing, radii and hit areas. Use Dynamic Type for controls and captions. Reader preferences style the document only. Compose [existing parts](App/DesignSystem) with a small view builder. Keep feature behavior beside its screen. Promote a repeated arrangement when multiple features need it, sharing accessibility, motion and hit testing. Exercise representative callers together.

- Use [PageChrome](App/DesignSystem/PageChrome.swift) for pinned controls. Supply content to `.pageBar(.top)` or `.pageBar(.bottom)`. Put Library choices in [LibraryControlRow](App/DesignSystem/LibraryControls.swift). Apply `.pageScrollEdges()` to standalone scroll views. BrowseScrollViewport already does this. PagedViewport keeps the document fixed. Check both edges with the player, then hide controls and check for residual tint.
- Follow [drawers](Design/Navigation.md#drawers) for Settings rows, PageDrawer and LibrarySortSheet. Check fitted and expanded heights, nested choices and large text. Test [Music actions](Design/Navigation.md#music-actions) by tapping, holding, sliding, releasing, cancelling and scrolling.
- Capture the same state at the same size before and after. Inspect the rendered image. Check [loading geometry](Design/LoadingStates.md#choose-a-loading-layout), including artwork, labels and trailing durations. Announce one loading status. Check light and dark appearance, narrow widths, large text, RTL, VoiceOver, Reduce Motion and actual hit targets where relevant.
- Rebuild and relaunch after type, initializer, storage, launch or asset changes. Verify navigation restoration, keyboard, audio routes, physical performance and releases with the appropriate app or device checks. Test queue restoration in a fresh process. Use `appears(within:)` for positive fixture checks and wait for observable readiness. Preserve absence windows, gestures and navigation assertions. Avoid sleeps and extra taps.

## Validate and publish

1. Reproduce the issue. Run the smallest meaningful check, then `python3 -B -m tools.verify`. Commit related edits together. For several trusted heads, have one owner plan `tools.local_batch` and run the union of selected checks once. Share base, ordered commit IDs and tree ID.
2. Use `--jobs 1` with `tools.core` and `tools.ui_test`. For direct builds run `python3 -B -m tools.native_slot xcodebuild` with `-jobs 1`. Coordinate separate simulators. Shut down only your own. [Identify PosterBoard crashes](tools/local-validation.md#if-posterboard-quits-unexpectedly) before retrying. Keep alerts enabled.
3. Run `python3 -B -m tools.ci_plan` and `python3 -B -m tools.verify --ready` on the clean commit with applicable Core and UI selections. Review unexpected jobs. Publish one tested revision when authorized. Keep unfinished PRs in draft. Record the fixture, before and after, checks, gaps and tested commit. Add reusable findings to the shared preview or regression test. Keep personal data out of fixtures.
4. Follow the [PR checks](tools/local-validation.md#on-github) after each push, rerun or draft change. Use one watch and reuse the run. Before an authorized merge confirm the current head and every expected result. A local pass or skipped draft job cannot authorize a merge.
