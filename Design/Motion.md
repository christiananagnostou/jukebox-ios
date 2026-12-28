# Motion and feedback

Use motion to show what changed and where a person can return. Choose an existing duration from AppMotion in [AppTheme](../App/DesignSystem/AppTheme.swift) and use [InteractionMotion](../App/DesignSystem/InteractionMotion.swift) for press feedback.

| Interaction | Expected behavior | Interruption check |
| --- | --- | --- |
| Press or select | Highlight immediately. Commit the intended action on activation. | Drag off a button before releasing. |
| Move a player | Follow the finger. The tabs slide horizontally on a fixed baseline. | Reverse midway. Check the song and pause state. Tap the cover in each size and dismiss Now Playing to confirm the original size. |
| Hold a corner control | Both panels open from the source corner and close toward it. Direction mirrors in right-to-left layouts. | Lift without moving, slide onto a row, cancel outside and test with feedback disabled. |
| Replace placeholder content | Keep the final geometry and reveal the resolved value. | Refresh while scrolling. The original hit target stays usable. |
| Scrub a timeline | Keep position and feedback tied to the selection. | Move quickly across a decade with haptics disabled. |

Reduce Motion should preserve the outcome, focus and sense of location. Check that an ongoing task still has visible feedback without movement. Keep optional haptics subordinate to visual and spoken state.

Compare **Now playing — compact actions and pull to return** and **Now playing — drag down over the cover** with **Now playing — Sleeve, paused** in [CatalogPreview](../App/Acceptance/CatalogPreview.swift). Use the app for a canceled drag, a rapid second action and a lost remote connection. Verify physical scrolling and audio routes on hardware. [Designing Fluid Interfaces](https://developer.apple.com/videos/play/wwdc2018/803/) explains tracking and interruptibility.
