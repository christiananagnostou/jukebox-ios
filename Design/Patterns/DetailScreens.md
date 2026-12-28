# Detail screens

**Intent** — Confirm the right item and show what can be done next, while preserving a clear route back to the results.

Begin with artwork and identity. Place the most likely next action near the information that justifies it. Use the creator or series as a link only when a working destination exists. Explain why an unavailable action cannot proceed when the reason matters.

| Screen | First decision | Keep distinct |
| --- | --- | --- |
| Album | Play the album or choose a track | Play next, add to queue and edit a playlist |
| Book | Read or resume at a known point | Bookmark, finish and remove a local copy |
| Film | Resume or start over | Clear progress and change watched status |

[MediaDetailHero](../../App/Features/Media/MediaDetailHero.swift) shares art and identity between [Books](../../App/Features/Media/Books/BookDetail.swift) and [Movies](../../App/Features/Media/MediaPlayerView.swift). The feature owns the transport and navigation. Compare [Album details](../../App/Features/Album/AlbumDetailView.swift) before extending the shared layout.

Check **Books — detail at page 42** and **Movies — partway through a film**. Inspect author and series hit areas with long credits, a narrow window and large text. Confirm Back restores the result that opened the detail.

## Shared header review · 26 December 2026

Open [CollectionDetailPreviews](../../App/Acceptance/CollectionDetailPreviews.swift) and compare **Movies — long title and resume** with **Books — series and multiple authors**. Both use the same reading column, cover slot, title, progress, primary action and About heading. Keep the square audiobook cover, the book’s page count and the film’s watched state. Each caller supplies its own actions. The overflow menu in the toolbar keeps Clear progress separate from Start over.

In **Movies — resume at large type**, the previous Resume button wrapped beside two symbols. On an iPhone 17e at Accessibility 2, its width went from 215 to 358 pt. The time fits on one line and Start over has its own text label below. Check **Audiobooks — resume, large text and RTL** for mirrored alignment and the same action order. Do a second pass with the longest title and largest text size you support. Wrapping is preferable to shrinking or clipping text.

Book credits with a destination use the 48 pt target. A 44 pt frame on the PDF detail produced a 43⅔ pt accessibility frame after pixel alignment on the 3× simulator. Check the actual frame against the 44 pt minimum. With no destination the credit is text. When a saved page is available, announce the existing book progress description once, including the page count and percentage when known.
