# Typography

Use the semantic roles in [AppType](../App/DesignSystem/AppTheme.swift). Use weight and space to express relationships before adding a new style.

| Content | Starting role | When space is tight |
| --- | --- | --- |
| Item identity and shelf heading | identity, section | Keep the distinguishing part of the name visible. Let the heading wrap where practical. |
| Title, action or selection | primary, control | Move neighboring actions to another line before shrinking the target. |
| Creator, edition or status | secondary, notice | Keep information needed to distinguish similar items. Defer decorative metadata. |
| Long-form interface text | body | Constrain the line length on wide screens. Keep the document’s font independent. |
| Time and progress | A role appropriate to its importance | Use stable digit widths and align the trailing edge across loading and real values. |

**Typography study — large text and RTL** and **Home — short and long names on the same shelf** exercise text under pressure. Compare the same edition names at default and largest Dynamic Type. Include actual right-to-left content and mixed-direction artist names. Check what VoiceOver reads when a label truncates.

[MediaDetailHero](../App/Features/Media/MediaDetailHero.swift) switches from a side-by-side arrangement to a vertical one at accessibility sizes. [Apple’s Dynamic Type session](https://developer.apple.com/videos/play/wwdc2024/10074/) explains why reflow can preserve more useful text. [MusicOverflowText](../App/DesignSystem/MusicOverflowText.swift) owns animated overflow in eligible contexts. Never depend on motion to convey an essential distinction.
