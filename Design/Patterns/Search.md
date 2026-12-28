# Music Search

**Intent** — Find a recording, check something elsewhere and return to the same results without interrupting playback.

A regular Search tab supports both browsing recent items and typing a known title. [Apple describes these two intentions](https://developer.apple.com/videos/play/wwdc2026/292/?time=172). The meaning of “All” is categories in the selected music library. Photos can search across libraries, so avoid promising a universal search scope across collections.

| Situation | Expectation |
| --- | --- |
| Only one music source | Keep the corner label. Omit the source menu. |
| Several sources | Keep the current library identifiable while a query occupies the field. Use the existing music library menu to switch. |
| Select a song category | Preserve query and source. Keep the selected category clear when the keyboard closes. |
| No results in a category | Offer **Search all categories**. Keep the query and music source. |
| No results across categories or in Photos | Offer **New search**. Clear the query and focus its field. Keep errors and filtered lists on their own recovery paths. |
| Return from another tab | Restore query, filter and result anchor without stealing keyboard focus. |
| Clear or retire a source | Hide the previous private library name as soon as it becomes invalid. |

[BrowserShell](../../App/Features/Shell/BrowserShell.swift) provides the current browser to the [media picker](../../App/Features/Shell/SplitBar.swift). The [search page](../../App/Features/Search/MusicSearchPage.swift) uses a scoped [MusicBrowser](../../Sources/JukeboxCore/Catalog/MusicBrowser.swift). Read the selected library from that owner. An additional remembered name could disagree with the results.

Open **Music Search — Live recordings with a paused song** and **Music Search — Live recordings, large text and RTL** in [CatalogPreview](../../App/Acceptance/CatalogPreview.swift). Compare with the single-source **Wide rail — Music Search — North Window across categories** in [MusicSearchPage](../../App/Features/Search/MusicSearchPage.swift). Run the center-tab scenario in [SearchTests](../../UITests/SearchTests.swift) to cover typing, source selection, a tab change and Back.

## Decision · 26 December 2026

Keep the corner at a constant width even when the source has a long name. The selected library appears in the long-press menu and in the button’s accessibility value. Switching the search source preserves the query and does not switch the Home or Library source. The earlier header study exposed the source name at a glance. Check whether people still find the source menu when several libraries are available.

**Study** — Compare visible one-word tab labels with symbols in a separate test. Keep the order and meaning of the tabs constant so a change in source awareness can be evaluated independently.
