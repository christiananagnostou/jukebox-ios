# Reader

**Intent** — Let someone read comfortably and return to a meaningful place after an interruption.

| State | Expected behavior |
| --- | --- |
| Page controls | Use system type for controls. Scope font, spacing and page appearance preferences to the publication. |
| Printed or ambiguous layout | Preserve page geometry and access to the original. Verify what happens on the next page that supports adjusted text. |
| Selection | Keep selecting and extending a passage distinct from turning a page. |
| Bookmark and progress | Keep an explicit bookmark distinct from the current reading position and finished status. |
| Offline removal | Removing a saved copy should preserve the account’s reading position. |

Open **Books — restored PDF, page two** in [BookReader](../../App/Features/Media/Books/BookReader.swift) and **Reader — search results, large text** in [CatalogPreview](../../App/Acceptance/CatalogPreview.swift). Check relaunch with the same account, then switch accounts. Confirm that a position or bookmark from one account never appears in the other.

## Reader controls and book navigation

Compare **Books — white paper behind the title and page count** and **Books — light Reader controls over black paper** in BookReader. The floating controls follow the app appearance. Check that the title and page count stay legible while the paper keeps its selected color.

Open **Books — Pages drawer centered on page 126** in [ReadingPage](../../App/Features/Media/Books/ReadingPage.swift). Scroll the grid, switch to Bookmarks and return to Pages. The selected row should center below the pinned tabs. Pages, Contents, Bookmarks and Search share the same soft edge as rows pass under the tabs. Check **Books — last grid row above recent locations** at large text. Page 1,000 should remain visible and tappable above the floating return button. Touch and hold the button to see recent locations.

## Study · Returning from a detour

Start on page 42 of an invented document, follow a search result to page 9 and ask the reader to return to their original passage. Repeat after changing type size. Ask where they expect to reopen if they continue reading on page 9 instead. Record the chosen passage separately from any on-screen page number.

[Libby’s recent places](https://help.libbyapp.com/en-us/6285.htm) demonstrates a reversible jump. [Readium locators](https://readium.org/architecture/models/locators/) distinguish publication resource, progression and optional text context. Use this vocabulary to decide what to preserve before changing persistence.
