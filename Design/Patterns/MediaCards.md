# Media cards

**Intent** — Recognize an item, distinguish it from similar items and predict what tapping it will do.

| Collection | Preserve | Verify |
| --- | --- | --- |
| Music | Square art, title and artist | A cover tap and a separate Play action have distinct outcomes where both appear. |
| Books | Portrait covers, square audiobooks and reading progress | A supplied cover takes priority. Check the first-page PDF fallback separately. |
| Movies | Poster proportions and resume information | A missing image still leaves an identifiable title. |
| Photos | The image and its position in the set | A user can leave zoom and return to the correct thumbnail. |

## Music recommendations

Use **For You — two square covers on Music Home** in [DiscoveryHero](../../App/Features/Dashboard/DiscoveryHero.swift). Tap each cover to open its album. **Play both** starts the pair in display order. Switch topics below the covers and verify that browsing leaves the queue alone. Open **For You** and check **View artist** on an artist feature. When replacing one album, keep the other cover in place. A neighboring topic can legitimately recommend the same album.

Compare **Next album — Cover Flow, related** and **Next album — pair, large text and RTL** in [NextAlbumCard](../../App/Features/Dashboard/NextAlbumCard.swift). Browsing changes the centered cover. Only confirmation changes the queue. Keep a fixed second album distinct from browsing recommendations.

## Reuse and verification

Follow the existing [music cards](../../App/Features/Catalog/AlbumCards.swift) and [media tiles](../../App/Features/Media/MediaTiles.swift) into their artwork owners before adding work to a cell. Reuse the owner’s bounded thumbnail request. Keep original files, offline copies and durable positions independent of cover lifetimes.

Check **Home — shared artwork columns and heading baselines**, **Books — PDF first page and supplied cover** and **Movies — title and poster**. Compare a long title, a missing credit and a missing cover. Confirm progress and captions remain readable when artwork changes.
