# Review a Jukebox build

Keep one folder per owner across builds. The shared board brings current tasks and release notes together on one local page. Each person or agent edits only their own `review.json`. For a combined build, send the integration owner your comparison, fixture name, test result and commit. They publish the review of the tested tree.

## Share one board

From any Jukebox checkout, run the following command to see all owners. Open the printed `index.html` link.

```sh
python3 -B -m tools.design_review --board
```

To contribute, pick a stable lowercase owner name. Run this command to start or resume your list. It also refreshes the shared board, so you can skip the previous step.

```sh
python3 -B -m tools.design_review --owner design
```

Edit `.reviews/design/review.json`, replacing `design` with your name. Give every task a stable lowercase ID, title, note and state (`next`, `doing` or `done`). Save in one edit and rerun the same owner command. Share the first link, the board. Your individual list and any current build review follow.

Both commands create a Git-ignored `.reviews` shortcut to `~/Jukebox Reviews`. It works across checkouts under the same user account. Removing a worktree leaves your files intact. If the shortcut disappears, rerun either command. If a file, directory or different link already occupies that name, the command stops and preserves it.

Updates take turns under a short lock. The tool reads each immediate owner folder and replaces `Board.js` atomically. If a record is incomplete or invalid, the previous board remains usable. Correct the named file and rerun your command. Other owners’ lists stay untouched.

Open a task to read the next step or the evidence. Filter by owner to narrow both columns. Long Done lists start collapsed. Clear completed and Show cleared apply to the current selection in this browser. They leave the release history and individual pages intact. The open board refreshes on focus and every 20 seconds while visible. On a phone, tap Release notes to skip the tasks. Share `index.html#notes` to open that section directly.

## Keep one address per study

Check the study links at the top of the shared board first. Reuse the same owner, folder and link for the topic across worktrees and builds. Update the study’s `index.html` and local assets in place. If someone else owns it, coordinate edits with them. Never create numbered, dated or versioned study copies.

For a new topic, use `.reviews/<owner>/<topic>-study/index.html` with letters and single hyphens between words. Rerun your owner command and share the direct study link from the board. That address survives worktree removal. For example, the Home study stays at `~/Jukebox Reviews/lead/Home-study/index.html`.

The board lists nonempty local pages automatically, skips symlinks and filters links by owner. No extra JSON entry is needed. Keep numbered `Build-N.html` reviews and their captures for release history.

## Record a release

Keep the history in the owner's `releases` list. Add one entry per build with a positive integer `build`, a short `title` and a `note` describing the outcome. Add `source`, `changes`, `choices` and `checks` where useful. This example imports an older release with no media. An archive-only owner can omit `tasks` when using `--board` alone.

```json
{
  "owner": "design",
  "tasks": [
    {"id": "title", "title": "Album title", "note": "Check long names on a small phone.", "state": "doing"}
  ],
  "releases": [
    {
      "build": 182,
      "title": "Queue controls",
      "note": "Undo stays clear of the play button.",
      "source": "Simulator · Invented catalog",
      "changes": [["Queue", "Removing a song keeps the next track in view."]],
      "choices": [["Placement", "Keeping Undo above the queue leaves the player reachable."]],
      "checks": [["Undo", "Remove a track and restore its original position."]]
    }
  ]
}
```

Run `--board` to import the text. Different owners can record the same build and use the same task IDs. The newest build opens first. A matching local `Build-182.html` adds a review link automatically. Keep only working reviews and their fixtures in the folder. The board skips linked folders and never reads old captures.

While a current visual review has `pages`, the board can use its titles, notes, checks and choices. Save a summary in `releases` before replacing those pages to preserve the text. Your explicit entry takes precedence. Earlier build files without a summary still appear as links.

## Keep a review separate

For an isolated fixture or an older review, pass a folder explicitly. Run `python3 -B -m tools.design_review "$folder" --init design` once to start a new list. Omit `--init design` to refresh it. Run `python3 -B -m tools.design_review "$root" --board` to combine owners in that separate root. Explicit paths leave the default shortcut alone.

## Add the comparison

Start with a named SwiftUI preview and capture it before editing. Use the same invented inputs, size, position and appearance afterward. For interactions, reuse the [local validation run](local-validation.md) and its attachments first. Copy only the intended fixture PNG, JPEG or silent MP4 files beside the JSON. Use unique filenames with the build number so an earlier review stays intact.

A task list works with empty pages and no build number. For a review, add the exact build number, source and one or two files per page. Here is an example for a simulator comparison. Supply the two actual captures first.

```json
{
  "owner": "design",
  "tasks": [
    {"id": "queue", "title": "Queue notice", "note": "Undo restored the original order on the fixture.", "state": "done"}
  ],
  "build": 182,
  "source": "Simulator · Invented catalog · Queue · Light",
  "pages": [
    {
      "id": "queue", "title": "Undo",
      "note": "The notice follows the appearance you chose.",
      "media": [["181-queue.png", "181 · Before"], ["182-queue.png", "182 · After"]]
    }
  ],
  "checks": [["Queue", "Remove a track and tap Undo. Check its position."]],
  "choices": [["Placement", "The notice sits above the queue so the playback controls stay reachable."]]
}
```

Run the same command again. Share the newest build link, with a fragment like `#queue` for a specific page. Put the most useful change first. Use brief, concrete captions. Include alternatives where a taste decision needs review. Label studies and simulator evidence accurately. Only call a build installed after verifying its version on the phone. Record the tested revision, tree and checks in the handoff.

Check every page at phone and desktop widths. Verify actual media loads, links, labels, keyboard focus and large text. Open the previous build under Earlier builds. When moving on, keep the folder, old media and generated build HTML, and replace the current pages. Missing or empty media stops regeneration before replacing the last good review.

## Shared presentation and privacy

Use the approved [app icon](../App/Assets.xcassets/AppIcon.appiconset/AppIcon.png) from the app catalog, system type, restrained color and the shared [templates and styles](review/). Refine those files once for the team when visual guidelines change. Keep project imagery and marketing copy under their respective owners. Avoid separate per-build artwork, remote fonts or analytics.

Open the files locally. A file link works on the Mac holding the review. For another Mac, share only approved fixture material through the team's agreed channel. Keep generated pages, personal media, account data, server addresses, device identifiers, logs and signing details out of the repository. Never include private captures in a review. A review supports the PR evidence and the [normal validation and release process](../CONTRIBUTING.md).
