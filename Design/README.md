# Designing Jukebox

Someone can leave an album playing on a Mac, look up a book on an iPhone and come back to the same song. Every screen should help them tell where they are, what their next action will affect and how to get back.

Start a design review with [the principles](Principles.md). For a specific task, open the corresponding named SwiftUI preview with invented media. [Preparing and comparing previews](../AGENTS.md) explains the workflow.

| Decision | Guide | Starting preview |
| --- | --- | --- |
| How do the app icon, wordmark and controls fit together? | [Iconography](Iconography.md) | Navigation — glass toolbar, dark artwork and docked player |
| How prominent should a control be? | [Visual language](VisualLanguage.md) | Shared components — light / dark |
| What happens when the title grows? | [Typography](Typography.md) | Typography study — large text and RTL |
| Where does Back take me? | [Navigation](Navigation.md) | Album artwork — open and return with a paused song |
| What if I interrupt a gesture? | [Motion](Motion.md) | Now playing — drag down over the cover |
| How can I do this without dragging? | [Accessibility](Accessibility.md) | Library Timeline — horizontal year scrubber |
| What is usable while I wait? | [Loading states](LoadingStates.md) | Playlist songs arriving |

## Patterns

- [Media cards](Patterns/MediaCards.md) cover artwork, identity, progress and primary actions.
- [Detail screens](Patterns/DetailScreens.md) cover the shared header and the decisions that belong to each medium.
- [Search](Patterns/Search.md) separates the collection, selected library, query and category.
- [Mini player](Patterns/MiniPlayer.md) distinguishes the controlled player from its audio route.
- [Reader](Patterns/Reader.md) distinguishes saved progress, temporary detours and document appearance.

The guides describe design intent and checks. Items marked **Study** are open questions. The implementation and tests are linked so a future change can update both together. Use [this brief](PatternBrief.md) to record a new decision when a pattern spans screens or has a meaningful tradeoff.
