# Visual language

Let the collection identify the app. Preserve a photo’s subject, an album’s artwork and a book’s proportions. The same heading baseline, spacing and action hierarchy can hold these different shapes together.

| Layer | Treatment | Stress case |
| --- | --- | --- |
| Content | Keep reading surfaces, rows and shelves stable. Use space before adding borders or panels. | A black cover next to a white cover and an item with no art |
| Selection | Combine emphasis with shape, a mark or a label. Reserve the strongest emphasis for the next action. | Favorites and a year filter are both active |
| Floating controls | Use the system material and grouping. Keep one legible surface between content and controls. | Scroll small text and a bright poster behind the controls |
| Immersive media | Let art and lyrics take priority. Make it easy to recover controls. | Controls reappear over the brightest part of a photo |

Use [AppTheme](../App/DesignSystem/AppTheme.swift) for semantic colors, radii and spacing. Group a title and credit more closely than two neighboring items. Check that nested rounded edges look concentric.

Pair every surface role with its foreground in AppTheme. Use the canvas for the page, panel and onPanel for inset surfaces, tint and onTint for primary actions, and the artwork foreground with its scrim over imagery. A panel inside another rounded shape follows its inset. For the corner menus the inner radius is the outer radius less the row padding. Leave grouped toolbar items and sheet materials under system control. For single icons, use `PageIconItem`. It applies native glass to the whole 44-point target. The default toolbar inset can reduce the exposed height to 36 points. For custom floating controls, apply `controlGlass(in:)` once around a related group. Use the interactive variant on individual buttons. The player and menus keep their own continuous gestures. With Reduce Transparency, check the solid raised surface and its foreground over both bright and dark content.

Keep icon weight proportional to the neighboring type. Use `AppSymbol.navigation` for the bottom bar, `toolbar` for body-sized utilities, `primaryAction` for the main action and `disclosure` for a small trailing cue. Preserve the full touch area when changing a glyph. Compare **Navigation — glass toolbar, dark artwork and docked player** and **Navigation — Bold Text and larger controls** in [CatalogPreview](../App/Acceptance/CatalogPreview.swift).

Compare **Shared components — light**, **Shared components — dark** and **Home — pull to refresh below the glass header** in [CatalogPreview](../App/Acceptance/CatalogPreview.swift). Repeat with Increase Contrast and Reduce Transparency. Check the boundaries while scrolling.

## Appearance

Settings → Theme applies immediately. Palette, System/Light/Dark, Gradient and intensity are independent. The mixer stores color points per palette. New installs open with Jukebox and a subtle 10% gradient. Restoring System must follow the current native appearance, including after switching to the opposite appearance and back while the sheet is open.

Use `.themeCanvas()` once at the page boundary or `.themeListCanvas()` on a list. [ThemeSurface](../App/DesignSystem/ThemeSurface.swift) resolves AppColor roles in the current environment. Forward `appTheme` into UIKit-hosted SwiftUI cells and resolve native tints in the representable’s environment. Keep the document’s page colors independent of the surrounding app. Protect labels at the size of the control itself. Leave the gaps between floating controls clear so the full scroll view remains visible behind them. The Books scroll test samples the two different covers at toolbar height to catch an accidental solid backdrop.

Increase Contrast and Reduce Transparency suppress the gradient. Floating controls use system glass or a solid raised surface when transparency is reduced. Start with **Theme — compact Collection with the first corner selected** in [ThemeCollection](../App/Features/Connection/ThemeCollection.swift). Compare **Theme surfaces — Arcade and Listening at full intensity** and **Listening — Gruvbox Tuesday across two devices**.

### Palette controls

- Use the Settings form type scale on the Theme page. The adaptive collection fits four small prints on a typical phone, with more room for labels as text grows. Each preset keeps its three Mixer points. Appearance, intensity, the Gradient switch and Album colors remain independent of the preset.
- Use the full 0–100 range for gradient strength. Keep raw swatches in the Mixer. In the app, bound brightness in dark mode and lift dark colors in light mode before applying the selected intensity. Test black, white and saturated colors against all text roles. During a drag, preview changes locally and write the final value once.
- Use the optional album colors on album and playlist headers and in Now Playing. Keep album covers, photos, videos, status colors and document paper faithful to their source or purpose. A dark scrim and light ink protect text on top of artwork.
- Use `themePanel(radius:)` for inset panels and `themeRow()` for grouped list sections. Outlined palettes such as Gruvbox and Arcade add a fine edge. Tinted palettes such as Mochi add a small amount of accent to the fill. The default keeps plain surfaces. Chart series use the first two palette colors with contrast for their device glyphs.
- Reset restores Jukebox, System, Gradient at 10%, Album colors and all original color mixes. The Mixer can separately restore just one preset. Neither action changes playback or reading preferences.
