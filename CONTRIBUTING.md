# Contributing to Jukebox

Start with the [app map](docs/app-map.md) to find a screen or the [Jellyfin feature list](docs/features.md) to pick a gap. Describe the behavior you want, how to reproduce it with invented media and which check will show it works. Use the [design guides](Design/README.md) for UI changes and [data loading](docs/data-loading.md) for requests or storage.

## First run

Follow [Build the app](README.md#build-the-app) and choose **Try invented music**. Use Git with `merge-tree --write-tree` for work across branches. Never commit credentials, device IDs, signing details, server addresses, private media or generated products.

```sh
git fetch origin main
python3 -B -m tools.verify
python3 -B -m tools.ui_test --list
```

Xcode tracks `App`, `Sources/JukeboxCore` and `UITests` as folders. Add or move Swift files there. For a visual change, follow the [preview workflow](AGENTS.md#compose-and-verify-ui). Compare the same state before and after. Update the relevant feature record or app map when behavior changes.

## One change or one branch

Use a separate worktree per contributor. For example, run `git worktree add -b fix/filters ../jukebox-filters origin/main`. Keep your own tasks on the [local review board](tools/design-review.md). Each owner writes a separate file. One link shows the team’s progress and release notes.

Keep related fixes together. Run the [focused checks](tools/local-validation.md#before-publishing) on the clean commit. One command can cover several Core classes and UI journeys. Use a dedicated simulator you own. Omit native selections for documentation alone.

```sh
python3 -B -m tools.verify --ready --core BookGuideTests MediaCatalogTests \
  --ui testListeningDashboard testMovieStartsAndReturnsToMusic \
  --simulator "$SIMULATOR_UDID"
```

## Combining independent branches

Choose one integration owner. Agree on shared files before editing. For each change record its owner, reproduction, commit and focused check. Keep unrelated or risky work separate. Plan with the tips of two or more trusted branches in dependency order.

```sh
python3 -B -m tools.local_batch fix/filters fix/playback fix/books
```

The plan prints the base, ordered commit IDs and combined tree without changing a checkout. Resolve conflicts on the owning branch and replan. Set `BATCH_TREE` to the reviewed tree. Use a new directory outside the checkout and run the union of the checks once.

```sh
python3 -B -m tools.local_batch fix/filters fix/playback fix/books \
  --expect-tree "$BATCH_TREE" --checkout ../jukebox-candidate --run \
  --core BookGuideTests MediaCatalogTests \
  --ui testListeningDashboard testMovieStartsAndReturnsToMusic \
  --simulator "$SIMULATOR_UDID"
```

Omit `--run` and test flags to inspect the candidate before executing it. Run only trusted code. To split checks across Macs, fetch the same commits and share the base, ordered full IDs and expected tree. Repeat a failing case on the combined tree, then bisect the heads if needed. Keep the candidate blocked if the combination alone fails. A new base or head requires a new plan.

## Review and release

- Compare `git rev-parse 'HEAD^{tree}'` with the tested tree. To submit a combined change when agreed, run `git switch -c integration/reviewed-fixes` in the candidate and inspect the diff and history against `origin/main`. Follow the [PR checks](tools/local-validation.md#on-github). Give reviewers the tested revision, observed change, checks and remaining gaps. A batch grants no merge or release approval.
- For a release, run applicable [full suites](tools/local-validation.md#full-and-specialized-checks). One owner manages version, signing and installation. Test routes, interruptions, background transfers, camera and performance on the same revision on a dedicated device or isolated app identity. Record build, device model, OS and results privately.
- After authorized merges compare the resulting tree again. Repeat affected checks if it differs. Keep distribution approval separate. Preserve evidence before removing a clean candidate with `git worktree remove ../jukebox-candidate`.
