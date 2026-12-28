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

## Cover reveal · 26 December 2026

In [CollectionDetailPreviews](../App/Acceptance/CollectionDetailPreviews.swift), use **Movies — waiting for artwork, double-tap to reveal**. Double-tap empty space to release the held request. Compare **Movies — long title and resume** and **Movies — return with cached artwork** on the same device. A memory hit displays immediately. A missing thumbnail can fade into its reserved space. Reduce Motion skips the fade. [MediaArtwork](../App/Features/Media/MediaArtwork.swift) still owns loading and reuse.

On the iPhone 17e simulator, at default text size, the final cover (128 × 192 pt), title and Resume frames each moved 0 pt between held, populated and memory-cached states. Both revisions kept these frames stable. A recorded patch inside the cover showed 12 brightness changes over one luma unit during the reveal and one with Reduce Motion enabled.

An instrumented fixture service supplied one 2,242-byte image on cold open. A warm lookup and a fresh process reading the same disk cache each made zero service calls. These counts were unchanged from the baseline. A different account with an offline service attempted one call, received zero bytes and displayed no cached image. Retiring a library during a held request also left no image. These are simulator fixture measurements. Measure live network latency and time to first useful content separately.
