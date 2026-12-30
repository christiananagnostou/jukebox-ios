# Jukebox iconography

![The Jukebox signature and app icon](Iconography/Signature.jpg)

The cabinet and its rounded arch give Jukebox its name in silhouette. The two discs at the top suggest a record and a CD. The window below is both a movie screen and a frame for a photograph. Lift its corner and it becomes a page in a book.

[App icon · SVG](Iconography/Jukebox.svg) · [Transparent mark · SVG](Iconography/Mark.svg) · [All 24 colors](Iconography/Themes.jpg)

## App icon

![A 1,024 square grid showing the arch, frame, folded corner and three rendered sizes](Iconography/Construction.png)

Use the full square for the app icon. iOS supplies the corner mask. On a 1,024-unit canvas the arch starts 144 units from the top, with 176 units of space on either side. The window sits 27 units below the canvas center, leaving room for the records.

### The name beside the mark

Use the transparent mark to the left of **Jukebox**. Set the name in Inter Tight Bold with −0.044 em tracking. Let *H* be the visible height of the letters, from the highest to the lowest point of the word. Make the arch and base together exactly *H* tall, center the two shapes vertically and leave 0.24 × *H* between them. For lettering 100 pixels tall, the mark is 100 pixels tall with a 24-pixel gap.

The SVG includes space above and below the arch. Draw its full square at 1,024 ÷ 736 × *H* to compensate. The [banner renderer](Studio/banner.js) measures the lettering after the font loads.

The proportions are specific to Jukebox. For the reasoning behind measuring visible letters and balancing a symbol against a name, see the [Colgate identity guide](https://www.colgate.edu/about/offices-centers-institutes/university-communications/identity-guidelines/university-identity) and [International’s logotype guide](https://brand.international.com/visual-identity/core-elements/logotype).

## Color

![The default mark with samples of the two records, shell and lower glow](Iconography/Color.jpg)

The upper record picks up the middle of the window gradient. The next record and the underside of the page share the window’s lightest stop. This keeps the fold visible at small sizes.

| Detail | Default color |
| --- | --- |
| Upper record and middle of window | `#5E5F98` |
| Second record, curl and foot of window | `#9D9AEB` |
| Shell highlight | `#A3C9FF` |
| Lower glow | `#E4CECC` |

## Theme icons

![Twenty-four Jukebox theme icons, from Jukebox and Mochi through Cherry and Eclipse](Iconography/Themes.jpg)

Selecting a theme asks iOS to use its matching Home Screen icon. Jukebox is the primary icon. The other 23 presets have alternate icons. A custom color mix keeps the icon of its underlying preset. Reset returns to Jukebox.

Each palette keeps the same outline, window and fold. To check a themed export, compare it with the default at 60, 32 and 20 points on a light and a dark background. The two records should stay distinct and the curl should still read as a turned corner.

## Artwork studio

From the repository root, run `python3 -B Design/Studio/build.py` and open the file URL it prints. The studio builds offline with Python’s standard library. It writes to `.build/studio.html`. Commit the sources and selected exports, and keep the generated page local.

- **Showcase** pairs music and listening captures from the same theme. Change the scene and choose Paper or Slate for Reader. Use **Save banner** for a 1,600 × 800 JPEG.
- **Cover art** has the full sleeves, artist portraits, book jacket and story. Edit [catalog.json](Studio/catalog.json) for album titles, artist credits and the book. Add `featuredArtist` to credit a guest on one album. Each artist needs one image in `portraits`, including guests. The EPUB download uses the same chapters and illustrations as the gallery. Update the book’s modification date and the matching WebP files in [art](Studio/art), then check the export with `python3 -B -m unittest discover -s Design/Studio`. The story, artwork and listening history are fictional.
- **Icon guide** exports the plates and all 24 icons. PNGs come directly from the [app asset catalog](../App/Assets.xcassets). Keep the [default SVG](Iconography/Jukebox.svg), [alternate vectors](Studio/vectors), app icons and their preview images in sync.

### Refresh the screenshots

Use an isolated simulator and invented data. Capture Music Home and Listening together, preserving the device size, status bar and date. Check that recent albums are populated, covers are distinct, every visible artist has a photo and the listening total matches the day-by-day data. Keep the app in focus in each banner. Show the media in its place on the screen and reserve the full artwork for **Cover art**. Capture the same passage on Paper and Slate, with the matching reading controls. Keep accounts, server addresses and personal content out of the images.

Replace the corresponding [screens](Studio/screens) using the existing names and portrait proportions. For a new showcase theme, add its name to `themes` in the catalog, a matching [background](Studio/fields), and both `Name.webp` and `Name-Listening.webp`. Rebuild, inspect the exported JPEG and update the [README](../README.md) images separately. Changes to the catalog alone cannot change text already inside a screenshot.

For the README, select Jukebox and Paper. Under **Inside Jukebox**, open **View details** and save the transparent image to [inside-jukebox.webp](../docs/inside-jukebox.webp). Check the crops on light and dark backgrounds. If a screen moves, adjust the capture coordinates in [detailStrip](Studio/banner.js). Save the matching EPUB from **Cover art** as [ten-minutes-tops.epub](../docs/ten-minutes-tops.epub).

## Controls inside the app

Choose an action from [AppSymbol](../App/DesignSystem/AppTheme.swift) before introducing a new symbol. Use directional chevrons for navigation so Back and Forward follow the reading direction. A 19-point navigation glyph sits inside a touch target of at least 44 by 44 points. Give an icon-only control an accessibility label that names the action.

Check the result in [Navigation — glass toolbar, dark artwork and docked player](../App/Acceptance/CatalogPreview.swift) and the Bold Text preview beside it. Look at the symbol over the lightest and darkest parts of the cover. Check its contrast, then tap near the edge of the control.

[Design guides](README.md) · [Visual language](VisualLanguage.md) · [Accessibility](Accessibility.md)
