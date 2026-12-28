# Accessibility review

Choose a task with a clear outcome. Can someone find a live recording, pause it on the correct device and return to the same row?

- **VoiceOver** — Check the name, value, selected state and action of the relevant control. Follow focus through a sheet, a dismissal and an error. Skip decorative artwork and placeholder shapes.
- **Touch** — Use the target sizes in [AppTheme](../App/DesignSystem/AppTheme.swift). Inspect actual hittable bounds and neighboring taps. The general [Apple button guideline](https://developer.apple.com/design/human-interface-guidelines/buttons) is 44 × 44 pt. A smaller glyph can sit inside that area.
- **Other input** — Try the same task without a swipe, pinch or long press. Check the menu alternative, VoiceOver actions and iPad keyboard navigation.
- **Type and language** — Check default and largest Dynamic Type, long names and right-to-left text. A user should be able to distinguish similar items without waiting for a marquee.
- **Visibility** — Compare light and dark appearances over bright, dark and busy artwork. Repeat with Increase Contrast, Reduce Transparency, Differentiate Without Color and Reduce Motion.

## Study · Listening chart

In [AppTheme](../App/DesignSystem/AppTheme.swift), the Mac and phone fills contrast with each other at approximately 1.61:1 in light appearance and 1.93:1 in dark appearance. These are calculations on the solid sRGB values using [relative luminance](https://www.w3.org/TR/WCAG22/relative-luminance.html). Actual opacity, background and selection change the rendered result.

[Apple](https://developer.apple.com/help/app-store-connect/manage-app-accessibility/sufficient-contrast-evaluation-criteria/) gives common references of 4.5:1 for most text and 3:1 for meaningful non-text cues. [W3C’s chart examples](https://www.w3.org/WAI/WCAG22/Understanding/non-text-contrast) explain why alternative presentations of the same information matter. The calculations alone cannot establish whether a task is accessible.

Open **Listening — week at a glance, paired devices and artists** in [ListeningDashboard](../App/Features/Dashboard/ListeningDashboard.swift). Swipe the overview for an adjacent period or use the arrows. Tap a bar to enter inspection, slide to compare dates and tap Overview to exit. Rankings stay scoped to the period. Confirm that a selected device and the source chooser have distinct spoken names.

Open **Listening — Mac and iPhone this week** in [DiscoveryView](../App/Features/Dashboard/DiscoveryView.swift). Compare Tuesday’s listening on both devices using the [chart’s labels, filters and readout](../App/Features/Dashboard/ListeningChart.swift). Can someone get the exact difference without relying on hue or dragging precisely? Record the outcome alongside any [automated audit](https://developer.apple.com/videos/play/wwdc2023/10035/).

## Listening comparison · 26 December 2026

Open **Listening — compare Tuesday across devices** in [ListeningChart](../App/Features/Dashboard/ListeningChart.swift). The fixed week starts on 7 December 2026. Tuesday has 42 minutes on Studio and 26 minutes on iPhone, a 16-minute difference. The week total should stay at 4 hours 24 minutes while exploring.

- **Without dragging** — From Overview, choose Peak. Use Previous day and Next day. The first and last available dates disable the arrow that would leave the period. The annual view steps by month. Period navigation is separate.
- **Without hue** — Check the device symbols inside selected segments where space allows. With Differentiate Without Color, show symbols on every segment that fits. Small segments and densely packed dates always have a text alternative in the two device cards for the selected date.
- **With larger type** — Open **Listening — Tuesday at large type and RTL**. Check the date between the arrows, Overview below it and the two separate device rows.
- **With VoiceOver** — Check each step’s destination and time, the date and durations on the selected device cards, and the return to Overview. Listen for stale or duplicate values after selecting one device. Test this on hardware in addition to inspecting the accessibility tree.

[HomeTests](../UITests/HomeTests.swift) exercises drags, taps, the start of the period and the return to Overview. [MediaTests](../UITests/MediaTests.swift) checks the size of media actions, credits and the combined book progress label.
