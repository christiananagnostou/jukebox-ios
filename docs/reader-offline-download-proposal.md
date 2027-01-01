# Keep an open book available offline

**Status:** proposal for review; no runtime behavior changes in this draft.

## Goal and interaction

Reading a book should be a convenient opportunity to keep it for offline use. Today the reader fetches the original document to a temporary file even when the person has not explicitly downloaded it. After that file is opened successfully, offer to keep it rather than silently increasing persistent storage or requiring a trip back to the library.

Use the same native SwiftUI alert for PDF, supported EPUB, and CBZ/ZIP comics:

> **Keep this book offline?**  
> Save a copy on this device so you can read without a connection.  
> Size: 24 MB (when known).
>
> **Keep Offline** · **Not Now**

- Offer only after the first successful entry into the reader in a session for an eligible, not-yet-saved book. Show the first readable page and restore its position first. Don't show during loading, handoff to an external reader, a failed render, preview/sample content, or while another reader panel is presented.
- Use a standard alert, with a cancel-role Not Now action. Decline/dismiss leaves the existing temporary read untouched. No repeat on page changes, rotation, redraw, settings, background/foreground, bookmark taps within the reader or retries of the same session. A new deliberate open can offer it again; a manual Download remains available from details. Avoid a permanent second preference store or silent opt-in for future titles in this first version.
- Keep Offline queues exactly this document, once, under the existing account. Continue reading immediately; saving is a background-in-app operation. Don't dismiss/rebuild the current PDF/EPUB reader, reset its page, history, or mark it finished just because the file was saved.
- No prompt for saved books, queued/active/failed downloads (existing controls handle retry/cancel), unavailable or denied accounts, known oversize files, unsupported formats, or anonymous/sample browsing. If a saved entry proves missing or invalid, follow existing inventory recovery and only offer after a fresh authorized read.
- Reuse the existing download status and removal/retry UI in Books → Downloads and the detail view. A lightweight reader acknowledgement may report success/failure through the existing notice mechanism, without a second modal. Only show “Available offline” after installation succeeds, not at queue submission. If the user chooses Remove download, don't recreate it automatically; a later deliberate open can offer again.
- Scope v1 to the document reader (not audiobook playback, music, movie, or photo downloading). No new server endpoint, background URLSession, bulk download, permanent global auto-save setting, or changes to the server's access rules.

## Current ownership

Reviewed against main at `be71b98d3ce3e47182739f8d86bbdabb38fa7488` (#142). #143 is an independent page-turn performance PR; preserve its changes, and integrate against current main before writing or testing the feature.

| Code | Existing behavior / planned seam |
| --- | --- |
| [BookReader](../App/Features/Media/Books/BookReader.swift) | The shared reader opens via `ReadingCopy.open`, builds a publication and guide, restores page, then enters `.ready(copy, book)`. Put presentation here, not in every card, bookmark destination, or file format. |
| [ReadingCopy](../App/Features/Media/Books/BookPublication.swift) | Retains a `ReadingFile` for the reader's lifetime. Expose a narrowly scoped save candidate rather than passing a free-floating URL or transferring its ownership. |
| [MediaSpace](../Sources/JukeboxCore/Media/MediaSpace.swift) | `readingFile(for:)` checks durable downloads first, otherwise uses `ReadingFiles.open`; it guards the current scope. Own eligibility for the offer and submission here or in the existing download owner, not in SwiftUI tiles. |
| [ReadingFiles](../Sources/JukeboxCore/Media/ReadingFiles.swift) | Holds one reusable temporary read for 90 seconds, keyed by library/item/source/revision/format/size. Temporary file is removed on final release. It is NOT durable just because the source bytes are present. |
| [BookDownloads](../Sources/JukeboxCore/Media/BookDownloads.swift) | Existing account-owned serial queue, `canSave`, `contains`, `phase`, cancellation, authorization/revocation, and `transfer` pipeline. Extend this owner, not a second downloader. |
| [BookDownloadStorage](../Sources/JukeboxCore/Media/BookDownloadStorage.swift) | `DownloadedBook.ID` covers library/item; storage is account/lease scoped. `installBook` validates size and commits a package with original + metadata/optional cover, backup exclusion and file protection. It consumes a staged file. |
| [BookDownloadsView](../App/Features/Media/Books/BookDownloadsView.swift) | `BookDownloadButton` offers add, remove, cancel and retry. Use the same observed saved/request state. |

See [data loading](data-loading.md), [Books routes](app-map.md#books-and-reading), [offline feature 26](features.md#item26), and [contribution guidance](../CONTRIBUTING.md).

## Implementation sequence

### 1. One consent boundary

Add a small reader-session offer state (not a per-page state). Decide eligibility from the actual successful `.ready` copy and the current scoped download service, not just the book's display metadata. For an online temporary document, check `DownloadedBook.supports`, `canSave`, existing phase/saved state, file size (existing maximum 512 MiB), active account/lease/library and sample state. Recheck after suspension and on confirmation. No request to persist bytes or create a saved record until Keep Offline is selected.

Route every reader launch (Home direct read, detail Read, library bookmark, including cross-library, and Downloads) through this same gate. A local durable download never offers. Don't tie the alert to a SwiftUI view body's reevaluation or the lifetime of the page-turn gesture. Keep the existing reading toolbar and native design, including VoiceOver and Dynamic Type.

### 2. Save the already-read original when safely possible

The reader already has bytes. An unconditional call to `BookDownloads.add(item)` would transfer the same file again. Prefer extending the existing serial queue with an optional, retained reading-file candidate. Regular Download continues to use the ordinary transfer path. Both entry points share identity, authorization, validation, installation, cancellation and observable completion.

- Capture the scoped identity and source metadata for the exact fetched original, including library, item, source, revision, format and declared size; the current `readingFile` returns the requested catalog item for a temporary copy, which is not proof of a fresh server revision. Do not let a view or cached display record authorize installation.
- Use `service.verifiedItem(_:kind:in:)` before the queue commits any copy. Re-evaluate current permissions, ID, revision/source/format/size and the account storage lease. Reuse only if the verified item and retained source can be matched safely. If provenance is ambiguous or the temporary file is missing but the verified metadata does not contradict the copy the person agreed to save, use the normal authorized original transfer (or fail cleanly if access was lost). If reliable identity cannot be established without unacceptable extra requests, keep the first implementation on the existing transfer path and document that it may fetch again. Never persist stale bytes as a new revision.
- A confirmed revision, source, format or size change is different: consent covers the copy being read, not a known replacement. Leave the reader and its page intact, skip the durable save, and explain that the server copy changed; reopen or use the existing manual download action to consent to the current version. Do not silently fetch the replacement or mark the original available offline.
- Hold the `ReadingFile` itself through the queue job, rather than only its URL. Off the main actor, copy to a separate staging file with the original suffix, validate regular file, size/limit, unlocked PDF or archive structure using the existing transfer validation, and pass that stage into `installBook`. Don't move/delete the live reader file, modify its protection flags, or rely on the 90-second cache remaining alive. Do not reopen the reader against a new URL mid-session.
- Check known size against the current 512 MiB cap before offering. Estimate required staging capacity, handle unknown size conservatively, and handle disk-full/copy/validation/install errors with existing failure/retry state. Clean staging on cancellation/error. Keep existing account scope, backup exclusion, file protection, revocation bookkeeping and all durable metadata. Reuse cached cover when available; never require art to show the saved file. A successful saved state is published only after package installation and post-await owner checks.
- Share all enqueues through a single `DownloadedBook.ID` admission path. A manual Download racing a Keep Offline confirmation must join the existing request or become a no-op; no second transfer, partial duplicate package, or overwrite of a saved copy. Revalidation wins over a stale alert. Account sign-out, library deletion, permission revocation, transport loss, cancellation and retirement continue to cancel/clear pending work. Don't let an old worker's late return publish or delete a new owner's file.
- Respect the existing foreground/in-app transfer lifecycle (one file at a time). Closing the reader may still allow a consented queue job to finish while the account remains active; it holds only its own file reference. Do not promise completion after iOS kills the app. No background download redesign in this PR.

### 3. Verification and documentation

- Add focused Core tests beside `BookDownloadTests` and `ReadingFilesTests` (and a pure eligibility/session check if extracted). Include saved/pending/failed/unsupported/oversize, denied or stale scope, one duplicate request, byte-for-byte reuse without a second original request when provably eligible, missing temporary file / ambiguous provenance fallback, known changed source/revision rejection, canceled or failed installs, revoked account/library, cleanup when the cache expires or the reader closes, and reading from the original file while the saved package is installed. Assert account isolation and original reading position/bookmarks survive removing the saved copy.
- Include a specific revision-race fixture: open PDF A (24 MB), confirm Keep Offline, then return a verified replacement B under the same item ID before the queue starts. Assert no B transfer, no package labeling A as B, no saved indicator, and A still readable at the same page. Control: a missing temporary file for known unchanged A can use the normal authorized transfer. Repeat when the account loses access during consent.
- Add a named invented-data SwiftUI preview for the prompt, following the existing design preview process; check native alert accessibility in light/dark and larger text. No change to page styling or settings.
- Extend `UITests/BookDownloadTests.swift` with a PDF and an EPUB flow using fixture data. Use existing fixture identifiers, navigation entries, and real observable readiness; no sleeps. Not Now must not create a Downloads entry. Keep Offline should add one completed copy, preserve page, and survive a disconnected fresh launch. Include direct Home and bookmark entry (or their equivalent shared gate) and an already-saved path. Existing manual-download tests must continue to work.
- Verify temporary original vs persist request counts when opening and accepting, and no extra original transfer on the safe reuse path. Validate cold-open latency and absence of alerts on warm saved/offline opens. Test account switch and access failure after the alert opens.
- Update the relevant [feature record](features.json) and app map only with the actual implemented behavior; regenerate the Markdown with `python3 -B -m tools.features`. Run the repo's local design board and verification workflow for implementation; use `tools.verify --ready`, focused Core tests and UI journeys at the clean revision, and review hosted CI. Simulators do not prove iPhone file protection, actual offline state, or performance.

## Short manual QA (after implementation)

1. Online, open a new PDF from Home, dismiss with Not Now, read and navigate; Downloads must remain unchanged. Reopen intentionally and accept. Scroll/page/rotate while saving, then ensure Download is complete and the page/history are unchanged.
2. Open a new EPUB from the library or a saved bookmark; accept the same prompt. Reopen the saved copy with no prompt. Check already-downloading and failed/retry states do not produce duplicate requests or extra alerts.
3. Bookmark a non-final page, fully quit the app, turn on Airplane Mode **and Wi-Fi off**, relaunch signed in, open Books → Downloads and jump to the bookmark. Confirm the last page still marks Finished. Reconnect and remove the copy; the reading position and bookmarks survive. Use an invented title or expendable test book, not someone's real travel downloads.
4. Use a test account/fixture for permission loss, account switching, large files or interrupted storage. Verify graceful failure without losing the live reader or accidentally marking an unsaved file as available.

**Acceptance:** the app never keeps a durable copy without affirmative consent, reads normally if declined, uses the existing offline inventory/queue, and cold-launches the completed save without a server. Native device QA remains a release gate.

## Design decision for review

Per-book explicit consent is the default here. A one-time global “Always keep books I open offline” preference could be explored separately if repeated per-title prompts become annoying; it would be an explicit mode with storage controls, not implicit consent inferred from reading or a previous book's choice.
