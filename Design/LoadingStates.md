# Loading, empty and offline states

Use the same layout for a placeholder and its resolved content. A valid cached item can stay visible while it refreshes. Account and library authorization take priority over reuse.

| State | What to show | Recovery |
| --- | --- | --- |
| First request | Final cover, text and time slots with a meaningful loading status | Keep unrelated controls usable. |
| Cached refresh | Valid content and the current anchor | Retry a failed shelf independently. |
| Empty source | What belongs in this collection | Offer an applicable next step, such as choosing a source. |
| No matches | Current query, scope and active filters | Clear a filter, edit the query or switch source. |
| Server unavailable | Which items are downloaded and usable | Offer reconnect. Keep a manually paused transfer paused. |
| Access revoked | A safe connection or access state | Retire private art, results and pending work for the old scope. |

Start with [Loading](../App/DesignSystem/Loading.swift), [music loading layouts](../App/DesignSystem/MusicLoadingLayouts.swift) and **Playlist songs arriving** in [CatalogPreview](../App/Acceptance/CatalogPreview.swift). Compare actual row bounds, including the trailing duration. Decorative skeletons should stay out of the accessibility order.

For a loading change, record cold open, warm return and fresh-process relaunch separately. For the same fixture and viewport, note request count, bytes, time to first useful content and any displacement of the same visible item. Repeat with cancellation, an unavailable server and an account change. Label measurements separately from targets. [Apple’s loading guidance](https://developer.apple.com/design/human-interface-guidelines/loading) and [responsiveness guidance](https://developer.apple.com/documentation/xcode/improving-app-responsiveness) distinguish continued interaction from waiting for a resource.

Music downloads can run in the background. For book downloads, keep Jukebox open until the transfer finishes. Use the status and recovery options for the actual transfer owner. Removing a download, editing a queue and deleting a server item have different consequences.

## One layout per collection

Use [HomeViewport](../App/Features/Dashboard/HomeShelfComponents.swift) for both sides of the Home reveal. Its scroll margins reserve the pinned bar and player. A short page can still bounce. Use [BrowseRefreshScroll](../App/DesignSystem/PageChrome.swift) and SwiftUI’s native refresh control. iOS owns the pull distance, resistance, feedback and indicator. Use the **Home — native pull below the pinned controls** preview. An accepted pull waits for the scoped read even if SwiftUI cancels the callback while rebuilding the view. Stay with the same in-flight requests as the shelves, including discovery and folders, and release the wait when the owner changes. Keep retries scoped to the visible collection.

Horizontal shelves scroll and page. Reaching either end must never trigger a refresh. On Music Home, long-press a shelf heading or use its accessibility action to refresh just that shelf. Pull down anywhere on the page to refresh the visible collection. Check **Home — scroll to the end and refresh from a shelf heading** with both a short and a paged shelf.

Check **Photos Home — returning account before folders load**, **Movies Home — returning account before playback history** and **Books Home — returning account before reading history** beside Music. Reserve one movie layout in saved order. Keep the same column widths when a recommendation row has fewer albums. Show only the eligible shelves once the history arrives.

On Library and Search, reserve the real control rows while waiting for access. On Search, apply the keyboard inset inside the content and set the top scroll margin explicitly. Check the first row with the keyboard open and closed. Inspect the indicator and content insets independently in [MediaScrollTests](../AppTests/MediaScrollTests.swift).

[HomeLayout](../Sources/JukeboxCore/Catalog/HomeLayout.swift) supplies ordered visible IDs for both cold and populated content. Missing settings use current defaults. Preserve existing Music order and visibility on migration. A hidden shelf cannot consume another shelf’s only item. Use the same request list to load and assemble the visible rows. Keep a valid warm page on a failed refresh and drop it on loss of access.

Use [Home queries](../Sources/JukeboxCore/Media/MediaHomeQueries.swift) for Movies, Books and Photos. Each shelf has a stable identity. The query and refresh token determine whether its task needs to restart. Restoring a saved position must not cancel reads for unchanged shelves. Retry only failed requests for the current query. On Books, keep unfinished local pages ahead of server rows. An interrupted server continuation restarts from the first page.

[HomeGuide](../App/DesignSystem/HomeGuide.swift) distinguishes deliberate hiding, no matches, an empty source, no access and a disconnected account without downloads. An unknown total or a failed filtered page cannot establish an empty collection. Omit Recently played when the listener has no history.

Compare **Home — empty library and navigation hints** with **Offline — no downloads, large text and RTL**. Show hints only for available controls. Keep the bottom cues off when a player changes the tab positions or when text no longer fits. Preserve a single reconnect action in the offline status row.

Use **Welcome — first visit, invented covers** to inspect the [sample entry](../App/Features/Connection/WelcomePage.swift). The sample runs in a separate session with in-memory storage and a silent clock. It cannot open downloads or contact a server. Never insert samples into a connected, empty or offline library.

On a saved session, the first library request can fail after Jellyfin has accepted the identity. Music and the active media collection share a single startup decision. A transport failure can open Downloads even with an empty queue and no files. If a queue is already checking Music libraries, let it finish that decision. An access denial must never unlock offline files. After a successful discovery, keep later refresh failures on the current page.

On Books Home, use the same visible shelf selection for entry and pull to refresh. A hidden Finished section should only sync when visible content depends on the result. Keep an available series during refresh and retire the directory on a change of library. Do not read the full directory just to construct a cold Home page. Only current unfiltered zero counts establish an empty library.

## Choose a loading layout

Find the closest populated screen first. The [query owner](../docs/data-loading.md) supplies the state. A view draws the same layout on either side of the request. A placeholder must never start its own request or hide a valid value during refresh.

| Surface | Reuse | What stays in place |
| --- | --- | --- |
| One status, a short list, settings or a filter | `Skeleton.status` or `Skeleton.rows` in [Loading.swift](../App/DesignSystem/Loading.swift) | Row height, spacing and one accessibility label |
| Variable text such as lyrics or detail notes | `LoadingText` | Scaled line height and the final text column |
| Release years, genres and other grids | Real grid with `Skeleton` cells and one `.loadingPlaceholder` on the grid | Selected value, column width, radius and control height |
| Music Home, For You and Listening | `OpeningLibrary`, `HomeShelfSkeleton` and `DiscoveryLoading` | Shelf heading, cover slots and the active tab |
| Album, song, playlist, artist and search | `AlbumTrackSkeleton`, `MusicLoadingRows`, `MusicBrowseSkeleton` or `CatalogLoadingRows` | Identity column, artwork, trailing duration and scroll anchor |
| Books, Movies and Photos | `MediaPlaceholders`, `MediaGridPlaceholder` or `MediaCardPlaceholder` | Actual aspect ratio and caption height |
| Player and background operations | `PlayerToggle` for a delayed playback wait, native progress for a transfer | The available action and its hit area, with counts when known |

Use the smallest matching part. For a new composition put `.loadingPlaceholder("Loading …")` on its outer group. It makes the entire region passive and replaces decorative children with one status. Keep available actions outside the group. Use the existing SwiftUI Preview **Release year — cold open, active selection** with the fitted filter preview. The recorded test `testReleaseYearsKeepSelectionAboveLoadingGrid` holds only the years response and releases it explicitly. A quick response should never incur a display delay.

## Cover reveal · 26 December 2026

In [CollectionDetailPreviews](../App/Acceptance/CollectionDetailPreviews.swift), use **Movies — waiting for artwork, double-tap to reveal**. Double-tap empty space to release the held request. Compare **Movies — long title and resume** and **Movies — return with cached artwork** on the same device. A memory hit displays immediately. A missing thumbnail can fade into its reserved space. Reduce Motion skips the fade. [MediaArtwork](../App/Features/Media/MediaArtwork.swift) still owns loading and reuse.

On the iPhone 17e simulator, at default text size, the final cover (128 × 192 pt), title and Resume frames each moved 0 pt between held, populated and memory-cached states. Both revisions kept these frames stable. A recorded patch inside the cover showed 12 brightness changes over one luma unit during the reveal and one with Reduce Motion enabled.

An instrumented fixture service supplied one 2,242-byte image on cold open. A warm lookup and a fresh process reading the same disk cache each made zero service calls. These counts were unchanged from the baseline. A different account with an offline service attempted one call, received zero bytes and displayed no cached image. Retiring a library during a held request also left no image. These are simulator fixture measurements. Measure live network latency and time to first useful content separately.
