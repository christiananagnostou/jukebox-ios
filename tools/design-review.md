# Review a Jukebox build

Keep one folder per owner across builds. The shared board brings current tasks and release notes together on one local page. Each person or agent edits only their own `review.json`. For a combined build, send the integration owner your comparison, fixture name, test result and commit. They publish the review of the tested tree.

## Share one board

Agree on a dedicated local folder that everyone on this Mac can reach. Use the same absolute path from every worktree. Pick a stable lowercase name for each owner. In this example the owner is `design`.

```sh
root="$HOME/Jukebox Reviews"
python3 -B -m tools.design_review "$root/design" --init design
python3 -B -m tools.design_review "$root" --board
```

Share the printed `index.html` link at the start of the batch. After editing your own list, use the following commands to update your individual page and the board.

```sh
python3 -B -m tools.design_review "$root/design"
python3 -B -m tools.design_review "$root" --board
```

Board updates take turns under a short local lock. The tool reads each immediate owner folder and replaces `Board.js` atomically. Save your JSON in one edit. If a file is incomplete or invalid, the previous board remains usable. Correct the named file and run `--board` again. The board never rewrites an owner's files.

Open a task to read the next step or the evidence. Filter by owner to narrow both columns. Long Done lists start collapsed. Clear completed and Show cleared apply to the current selection in this browser. They leave the release history and individual pages intact. The open board refreshes on focus and every 20 seconds while visible. On a phone, tap Release notes to skip the tasks. Share `index.html#notes` to open that section directly.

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

## Use a single list

Run from the checkout root. Replace `design` in both places with a stable lowercase owner name. Pick a persistent local folder outside the checkout if the worktree is temporary.

```sh
folder=.build/reviews/design
python3 -B -m tools.design_review "$folder" --init design
```

Edit `review.json` in that folder. Add a task for each visible outcome. Mark it `doing`, `next` or `done`. Keep the same unique lowercase ID as it moves. Rebuild after changing the file.

```sh
python3 -B -m tools.design_review "$folder"
```

Share the printed tasks link immediately. The open list refreshes on focus and every 20 seconds while visible. Titles are the short version. Expand one for the next step or evidence. Clear completed hides finished rows on that browser. Show cleared restores them. The source stays intact.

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
