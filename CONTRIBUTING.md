# Developing Jukebox with people and coding agents

One person can work on ten fixes in one branch. Several developers can work on independent branches and test the combined app once. Give each change a named owner, a reproduction, a small commit and a focused check. Keep a list of those four items in the PR so reviewers can trace a regression to the right change.

For UI work, start a [personal task list and build review](tools/design-review.md). The same command and templates work for contributors and agents. Share a review alongside the local results. One integration owner collects the comparisons for the build.

## Set up each Mac

Install Xcode with the iOS 27 SDK and an iOS 27 iPhone simulator, Python 3, Git with `merge-tree --write-tree`, and FFmpeg for generating missing encoded fixtures. From the checkout root, run the following.

```sh
git fetch origin main
python3 -B -m tools.prepare
python3 -B -m tools.verify
python3 -B -m tools.ui_test --list
xcrun simctl list devices available
```

Open `Jukebox.xcodeproj`, select **Jukebox**, and choose **Try invented music**. For UI work start with the [catalog previews](App/Acceptance/CatalogPreview.swift). Keep personal media, credentials, device IDs, signing changes and server addresses out of the repository.

Give each agent its own checkout. For example, run `git worktree add -b fix/filters ../jukebox-filters origin/main`. Agree on one owner for each shared view, state store or project file before editing. Keep work local while iterating. When sharing a branch between Macs, fetch it and use its full commit ID. Draft PRs let collaborators review without starting a hosted Mac on updated branches.

## A 30–60 minute development cycle

These are planning targets. A release still depends on what changed and which tests passed.

| Time | Work to do in parallel | Evidence to collect |
| --- | --- | --- |
| 0–5 min | Group related tasks, assign owners and reserve one integration owner. | One failing check, preview state or observed defect per task. |
| 5–25 min | Edit in separate worktrees. Use focused tests, the SwiftUI canvas and `tools.verify --syntax-only`. | Small commits and the tests each needs. |
| 25–45 min | Combine ready changes, run one Core selection and one simulator batch. Keep unrelated edits moving separately. | Base, ordered heads, tree ID, selected tests and results. |
| 45–60 min | Review the combined app, do any device-only checks, publish the reviewed revision once. | Before/after evidence, device observations and outstanding checks. |

Split high-risk or conflicting work into a separate candidate. A short cycle can finish ten small fixes. It cannot guarantee ten merges or a store release. A busy Mac can run the batch while people continue coding and reviewing elsewhere.

## Build once and run many checks

For one branch with multiple commits, use the clean branch directly. Set `SIMULATOR_UDID` locally to the UUID of a dedicated simulator you own. Replace the test names with those that cover your changes. This runs one Core build and one simulator invocation for the whole selection.

```sh
python3 -B -m tools.verify --ready --core BookGuideTests MediaCatalogTests \
  --ui testListeningDashboard testMovieStartsAndReturnsToMusic \
  --simulator "$SIMULATOR_UDID"
```

Repeated `--ui` and `--core` groups combine in request order. Use one simulator for the whole batch. Ready checks follow GitHub's timing by skipping optional screenshot attachments. When you need images, use [the local capture workflow](tools/local-validation.md#before-publishing).

For independent branches, the batch owner first plans the integration. Supply two or more trusted branch tips in merge order. Ten or more are supported. For stacked commits on one branch, supply just its tip. Only committed changes enter the batch.

```sh
python3 -B -m tools.local_batch fix/filters fix/playback fix/books
```

The plan prints the base, resolved commit IDs and combined Git tree. A conflict stops the plan. Resolve it on the owning branch and plan again. No checkout is changed. Share the IDs and tree with the second developer. Once the same commits are available on that Mac, use the full IDs in the same order and set `BATCH_TREE` to the reviewed tree. Each Mac can run a different selection on the same tree.

```sh
python3 -B -m tools.local_batch fix/filters fix/playback fix/books \
  --expect-tree "$BATCH_TREE" --checkout ../jukebox-candidate --run \
  --core BookGuideTests MediaCatalogTests \
  --ui testListeningDashboard testMovieStartsAndReturnsToMusic \
  --simulator "$SIMULATOR_UDID"
```

Use a new directory outside your checkout. Omit `--run` and all test flags to inspect the result before executing its code. Only run trusted, reviewed code on a personal Mac. The command does not push, change an existing branch, install on a phone or start GitHub Actions. It leaves the candidate for inspection. Missing native flags mean those checks were not run. Overlapping UI names are deduplicated. Bare `--core` selects the quick suite and lists deferred tests.

Each Mac has its own [native slot](tools/local-validation.md). Use `python3 -B -m tools.native_slot status` and one worker per shared Mac. Build and test tools take the lock automatically. Keep Xcode and any manually booted simulator coordinated with the other people on that machine. Shut down only your own device.

If a batch fails, run the failing case on the candidate. If needed, bisect the list of heads in new worktrees. Repeat affected checks after a fix. Keep unrelated work moving. Remove a finished clean candidate with `git worktree remove ../jukebox-candidate` after retaining needed evidence.

## Product and software conventions

- **Reproduce before changing UI.** Name the smallest deterministic SwiftUI preview. Show the same state before and after at the same size. Exercise light and dark appearance, narrow widths, Dynamic Type, right-to-left layout, VoiceOver and Reduce Motion where relevant. Test the actual hit target and back navigation.
- **Reuse the design system.** Start with [AppTheme](App/DesignSystem/AppTheme.swift) for type, color, spacing and control size. Compare a similar screen in another collection. Compose shared controls from existing parts. Keep feature-only logic in its feature and promote a pattern when multiple features use it.
- **Keep one owner for state.** Follow the [data-loading guide](docs/data-loading.md) for shared reads and cache policy. Put reusable behavior in the Core model or existing store. Keep I/O out of view bodies. Scope caches by account, library and resource. Test switching, cancellation, stale responses and offline restoration. Reserve artwork and text geometry while loading.
- **Test at the narrowest meaningful level.** Cover model rules with deterministic Core tests. Use the JukeboxAppTests scheme for in-process layout assertions. Use UI journeys for interaction, navigation and relaunch. For regressions show what failed before and why it passes now. Preserve assertions and use observable readiness instead of fixed sleeps.
- **Review the diff.** Keep refactors separate from behavior changes. Never commit secrets, generated build products or personal screenshots. Follow the [agent instructions](AGENTS.md) and [local validation guide](tools/local-validation.md).

## From candidate to release

1. Choose one integration owner. Compare `git rev-parse 'HEAD^{tree}'` on the proposed revision with the tested tree. A changed base or head requires replanning. To publish a combined change when agreed, create a normal branch in the candidate with `git switch -c integration/reviewed-fixes` and review its history and diff against `origin/main`. Keep separate PRs for unrelated changes. A local batch never grants merge approval.
2. Run applicable complete suites for release. Use `python3 -B -m tools.core --jobs 1` and `python3 -B -m tools.ui_test launch catalog now-playing media --jobs 1 --simulator "$SIMULATOR_UDID"` for the full PR simulator selection in one build. This local run does not cover the separate hosted native audio check, physical hardware or special live-account journeys.
3. For changes involving audio routes, interruptions, background transfer, camera, signing or device performance, prepare the **same revision** in Xcode. One owner selects a personal development team, their own phone and the Jukebox scheme. Install once and walk the combined checklist. Record the device model, OS, build and observations. Keep signing settings local. Use a test device or an isolated app identity to protect personal state.
4. Publish a tested revision for review. Check every expected ready-for-review job on the current PR head. A local pass, a different revision or a skipped draft job does not replace required CI. After authorized merges, compare the release tree again and repeat affected checks if it differs. Keep the release version and build number under one owner's control. Distribution requires its own approval.
