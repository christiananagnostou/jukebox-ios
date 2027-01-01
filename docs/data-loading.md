# Loading data in Jukebox

A view describes what is on screen. The current account owns the service, the library owns its queries, and each screen owns its scroll position. For a book, call `space.resolveBookmark` to check a saved page and `space.readingFile(for:)` to open a document. A cross-library bookmark gets its own destination without changing the source library.

The same album opened from Home and Library can share a verified page while the two screens keep independent anchors.

## Choose an existing path

| Need | Entry point | Reuse and lifetime |
| --- | --- | --- |
| Music lists, artist pages, genres, timelines and Home | [MusicBrowser](../Sources/JukeboxCore/Catalog/MusicBrowser.swift) and [MusicQueries](../Sources/JukeboxCore/Catalog/MusicQueries.swift) | Reuse stable first pages. Keep search text, favorite filters, history, rankings and subsequent pages out of the shared result cache. A window owns the pages it is showing. |
| Open an album | `browser.detail(album)` and [AlbumPageCache](../Sources/JukeboxCore/Catalog/AlbumPageCache.swift) | Eight albums, at most 2,048 tracks each. Check artwork version and track count. Keep the favorite write revision and artist portrait tied to the album. |
| Playlists | `playlistContents` and [PlaylistDetailCache](../Sources/JukeboxCore/Catalog/MusicPlaylist.swift) | One ongoing index read per scope and one verification per playlist. The browser can finish it across Back. At most eight lists and 16,384 total occurrences. Keep saved order, repetitions and offline data. |
| Books, Photos and Movies | [MediaSpace](../Sources/JukeboxCore/Media/MediaSpace.swift) creates a library, search, shelf or group browser. Use `prepare`, `more`, `reload` and `retry`. | [MediaPageReader](../Sources/JukeboxCore/Media/MediaPageReader.swift) validates the raw page before sharing it. Each browser owns its selection and multi-library merge cursors. Each space keeps at most eight first pages of at most 60 rows each. |
| Photos Home timeline | [PhotoYearIndex](../Sources/JukeboxCore/Media/PhotoHome.swift) gathers Jellyfin’s photo-only years per library. `MediaSpace` owns the selection. | Use the existing shelf reader to request at most four random photos per matching library on selection. Retain recent year pages in the shared limit. Refresh the year index with the roots. Never infer capture dates from import times or folder names. |
| Discovery of libraries | `musicLibraries` and `mediaLibraries` on the current client | Overlapping passive UserViews reads can share the response in flight. Each section validates its own projection. Explicit refresh obtains new proof. A denied Music refresh discards the old roots. |
| Bookmarks, Finished, reading position and Listening | Call the owning space or browser. Use `bookmarks(in:)` for the saved pages across current roots. | Share reads where scope permits. Reconcile marks, progress and rankings with live local state. Rebuild recommendations against the current day, history and visible shelves. |
| Music discovery, similar artists, recent searches and rankings | `MusicBrowser`, `catalog(_:sharing:)` and `catalogWindow` | Identical display lookups can share only the active request. Keep ID order, filters and the current root generation. Check each caller’s ownership before and after the shared work. Repeat visits recompute personal results. |
| Lyrics and track information | `AlbumContent` and the current client | Verify the track independently before requesting metadata. Concurrent metadata payloads can share in flight. Never keep a song’s lyrics in the shared result cache. |
| Covers and photos | [PlayerStore](../Sources/JukeboxCore/Playback/PlayerStore.swift) or [MediaArtwork](../App/Features/Media/MediaArtwork.swift) | Share work by account owner, collection, root, image and version. Keep originals separate from thumbnails. Retain the image cost limits, PDF first-page budget, and disk lease checks. Bookmark lists may use an existing document cover without fetching a book. |
| Reader files, thumbnails and text recognition | [ReadingFiles](../Sources/JukeboxCore/Media/ReadingFiles.swift), the publication and scan cache | A temporary reading file expires after 90 seconds. A decoder that must finish before another can start uses `SharedMediaRead`. Preserve file cleanup and the active storage lease. |
| Open a bookmarked book or start a download | `verifiedItem(_:kind:in:)` then the existing guide, file or download owner | Request one exact item again. Check permission, identity, kind and scope. A warm display result cannot authorize a file. |
| Sign-in, pairing, favorites, playlist edits, uploads, playback commands and progress writes | The existing client or store action | Always use a fresh operation. Preserve operation identity, order, conflict detection and acknowledgment. |
| Streaming, byte ranges and transfers | The playback bridge, queued transcode, download or transfer owner | Preserve transport cancellation, redirects, byte limits, resumability, timeouts and background handoff. Keep media bytes out of the query cache. |

## Adding a screen

For a different presentation of an existing list, create the browser once through the current space. Build a typed request from the selected library. Call `await browser.prepare(request)` from the task keyed by the request and its refresh token. Pull to refresh calls `await browser.reload(request)`. Let the browser publish rows and drive paging. Keep usable rows onscreen while refreshing. Never copy the cursor from a different browser.

For Music, reuse `MusicBrowser` or its scoped children. A genre page can take `cachedGenreAlbums` before awaiting `genreAlbums`. An album detail receives its initial page when the model is constructed. Validate the owner again after suspension and before changing visible state. A cancelled view has no error to present.

## Adding a new read

1. Extend the relevant typed request and service. Include every input that changes the response, including the library, projection, sort, filters, ordered IDs, offset and size. Use a separate owner per account session. Keep credentials out of keys, snapshots and diagnostics.
2. Pick the policy in the domain adapter. The view should never need to choose a TTL, allocate its own cache or construct a URL. Check `CatalogQuery.displayPolicy` and `MediaQuery.displayPolicy` first.
3. Return a validated, Sendable value through [QueryCache](../Sources/JukeboxCore/Networking/QueryCache.swift). Perform transport, parsing and image decoding off the main actor. Publish only if the request still belongs to this screen.
4. On a confirmed mutation, update visible data and invalidate every affected query family. Root removal, revocation and sign-out also clear private state and retire active work. Persistent data must pass through the current [LibraryStorage](../Sources/JukeboxCore/Persistence/LibraryStorage.swift) lease.

| Policy | Behavior |
| --- | --- |
| `.browse` | A verified entry is fresh for 60 seconds. `cached(key)` can seed the display for up to five minutes while `read` revalidates. The clock starts at successful verification. |
| `.reload` | Force a new read, discard the reusable entry and deliver the replacement to still-interested readers. The old response cannot win. |
| `.concurrent` | Join identical work only while it runs. A final cancellation stops it. Use capacity zero for owners that never retain results. |
| `.finishInBackground` | The playlist owner can complete active verification after the view leaves. Explicit retirement still cancels it. |
| `.direct` | Skip both reuse and coalescing. Use this for volatile or independent results. The caller owns cancellation. |

`invalidate()` separates the next generation of reads and prevents old work from seeding it. `clear()` also cancels shared work. Keep owner checks around independent operations. Errors are never cached as successes. The cache uses a bounded LRU. Expired values become unavailable on lookup. A network failure may leave previously displayed content available, while loss of access must remove it.

A cancelled query observer can leave immediately. Use [MediaRead](../Sources/JukeboxCore/Media/MediaRead.swift) for a media operation that must finish cleanup before it returns. Reads inside it still use the scoped reader. For example, Books hides a revoked library immediately and waits for its offline files to be removed even if the user leaves the screen.

Ordinary requests use [LiveHTTP](../Sources/JukeboxCore/Networking/HTTPTransport.swift) with bounded bodies and an ephemeral session. The six reviewed session construction sites cover ordinary HTTP, pairing, media bridge, queued transcoding, file downloads and background music transfers. Protocol-specific owners handle streaming, authentication and writes. There is no blanket GET replay, credential cache or automatic retry of writes.

## Keep related requests small

Use `CatalogReads.map` for independent reads inside one catalog operation. It admits at most four calls per batch and returns values in input order. A child that follows a cursor must validate each continuation in sequence. Keep the account and permission generation checks around the result. The limit applies per batch. It does not replace the transport’s connection limits or override a server throttle.

- An accepted Music Home pull belongs to the current library. A redraw can cancel the SwiftUI gesture task before Recent and Playlists finish. Concurrent pulls join that work. A library change cancels it. No completed pull is cached.
- Music years use one in-flight metadata read per client, library, filter and **year permission generation**. Refresh boundaries separate requests even if the library IDs stay identical. Genre previews only need primary artwork. Discovery waits for play counts before starting an optional history read.
- Home requests six favorite tiles or three video tiles per photo library. The viewer still pages and the full Library uses normal page sizes. The timeline requests photo-only years. Library includes videos. Each requests the stock year filter first, with the other filter endpoint as the empty or unsupported fallback.
- Only the Books credit index can request 240 rows instead of 60. It excludes images and playback state. A response above the transport byte limit retries the same offset with 60 rows. Sorted selections fetch independent batches of at most 60 IDs, reduce them to keys and keep all continuation and identity checks. Playback-sensitive filters retain user data.
- For unfiltered Books searches, keep Jellyfin’s results and paging. Only a successful, empty first page can use the title and author keys already built with the credit index. Match phrases before reordered words and allow one typo in a word of four or more letters. Load ranked IDs through the scoped page reader in batches of up to 60. Offline searches use saved books alone.
- When a fresh, verified first page is already in memory, a single-library browser can adopt the rows and cursor together. A stale page may seed visible rows, but its cursor stays unavailable until validation finishes. Explicit reload still goes to the service.

## Prove the behavior

Use invented data, a held response and an injected clock. Count transport requests and bytes across cold, warm, explicit refresh, expired and new-owner reads. Include two observers, one cancellation, last cancellation, a late old result, a failed refresh and a removed library. Test the final visible rows and cursor as well as the call count. Keep terminal authorization failures distinct from a transient outage.

Run the [local validation workflow](../tools/local-validation.md). Start with `QueryCacheTests`, `UserViewsTests`, `CatalogTests/testMusicQueries`, `MediaCatalogTests`, `PlaylistTests` and `StoreArtworkTests`. Include the affected simulator journeys for a visible change. [Query path checks](../tools/tests/test_query_paths.py) run during ordinary verification and flag common direct service calls, a new query cache in a view, and new session constructors. These checks use source patterns. Also review delegation through aliases and helpers when adding a service method.

The design adapts TanStack Query’s [query keys](https://tanstack.com/query/latest/docs/framework/react/guides/query-keys), [freshness](https://tanstack.com/query/latest/docs/framework/react/guides/important-defaults), [invalidation](https://tanstack.com/query/latest/docs/framework/react/guides/query-invalidation) and [cancellation](https://tanstack.com/query/latest/docs/framework/react/guides/query-cancellation) to Swift concurrency. The time limits and permission boundaries are Jukebox decisions.
