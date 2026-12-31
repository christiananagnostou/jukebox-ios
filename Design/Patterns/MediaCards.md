# Media cards

**Intent** — Recognize an item, distinguish it from similar items and predict what tapping it will do.

| Collection | Preserve | Verify |
| --- | --- | --- |
| Music | Square art, title and artist | A cover tap and a separate Play action have distinct outcomes where both appear. |
| Books | Portrait covers, square audiobooks and reading progress | A supplied cover takes priority. Check the first-page PDF fallback separately. |
| Movies | Poster proportions and resume information | A missing image still leaves an identifiable title. |
| Photos | The image and its position in the set | A user can leave zoom and return to the correct thumbnail. |

## Music recommendations

Open **Music Home — numbered pair above Hidden gems** and **For You — ordered albums and recommendations** in [DiscoveryHero](../../App/Features/Dashboard/DiscoveryHero.swift). Follow the [shared album layout and actions](../Navigation.md#music-actions). Tap the greeting, the runtime and the combined cover area separately. Only the greeting opens For You. The caption stays put. The pair opens Next Album without changing playback. A single suggested album opens its detail.

Compare **Music Home — both album credits before playback** with **Music Home — loading the compact pair**. Check the number, cover and credit bounds at the same width in both reading directions. Verify playback order against the two visible titles. Hold the pair to queue both albums or add them to a playlist. Cancelling the picker must leave playback unchanged. Where replacements are available, choose an album by name and check that the other album stays put. Switch topics without changing the queue.

In [NextAlbumCard](../../App/Features/Dashboard/NextAlbumCard.swift), try **Next album — Cover Flow, related album queued**. Browsing changes the centered cover. Only confirmation changes the queue. Check that the queued album’s caption ends with the current album name unless a sleep timer is active.

Open **Next album — current and queued on a compact phone**. Check that **Current album** and **Queued next** show both album names and that each cover opens its own album. **View queue** opens Up next without restarting playback. Keep details about later tracks in the queue. In **Next album — pair with sleep timer, large text and RTL**, check that the active timer notice appears below the albums. With repeat off and no timer, playback ends after the pair unless more music is queued.

Use the same native [album menu](../../App/Features/Catalog/AlbumCards.swift) for individual albums on Home and in Library. Keep Play, Play next, queue and playlist actions together. A row naming a single song must use the [song menu](../../App/Features/Catalog/CatalogSong.swift), even if tapping it opens an album. Check a continuous press and slide, cancellation and the accessible actions. Allow iOS to position the menu around the selection.

Only feature illustrated pairs. A missing cover must leave the album browsable on ordinary shelves. Use **Settings → Music → Refresh album covers** to check every album in the active library. Page through Jellyfin’s primary image tags and fetch thumbnails only for known covers that changed or failed to load. Keep the last good image until its replacement succeeds. Leave untouched artwork to load on demand and avoid triggering a server scan. Check a successful repair, an unreachable server, an interrupted page and a library switch.

## Collection Home

Resume shelves follow the newest item until the person swipes or chooses a dot. A missing selection means “follow the first item”. Rendering that item must never record an explicit selection. Preserve a chosen title through reordering and prefer its nearest surviving neighbor after removal. Check the full EPUB → comic → Home journey with `testReadEPUBAndComicInLibrary`.

Use the shared section title and subtitle spacing, `HomePageDots` and one action per target. Align the last visible marker to the trailing card edge with 6 pt between markers. Test both reading directions and the adjustable VoiceOver action. Make the title tappable only when it has a destination. Keep the remaining row available for controls. Keep data and route ownership outside the card.

| Preview | Interaction and visual check |
| --- | --- |
| [Movies — Continue watching, backdrop and poster](../../App/Features/Media/MovieHomeView.swift) | Use an available wide backdrop or thumbnail. Fit a portrait poster intact over a quiet surface. Tap the picture for details, the 44 pt Play control to resume. A swipe keeps the 178 pt default card height. |
| [Books — Home, numbered volumes and reading targets](../../App/Features/Media/Books/BookHomeCards.swift) | The cover opens details. The reading area resumes the saved page. Keep the spine outside the art at the semantic leading edge. Only verified series relationships may produce a next volume. |
| [Photos — a year of four pictures and a pinned folder](../../App/Features/Media/Photos/PhotoTimeline.swift) | Selecting a year changes the collage. Each photo opens in the displayed order. Compare the 3 pt gutters, lower leading year and folded pocket edges at 3×. Drag pinned folders on Home. Library uses the same order. Verify that a stationary hold still offers Unpin and that unpinned suggestions cannot move. |

## Reuse and verification

Follow the existing [music cards](../../App/Features/Catalog/AlbumCards.swift) and [media tiles](../../App/Features/Media/MediaTiles.swift) into their artwork owners before adding work to a cell. Reuse the owner’s bounded thumbnail request. Keep original files, offline copies and durable positions independent of cover lifetimes.

Check **Home — shared artwork columns and heading baselines**, **Books — PDF first page and supplied cover** and **Movies — title and poster**. Compare a long title, a missing credit and a missing cover. Confirm progress and captions remain readable when artwork changes.
