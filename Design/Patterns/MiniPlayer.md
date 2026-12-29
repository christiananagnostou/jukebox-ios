# Mini player and playback destination

**Intent** — Pause music in the study while looking at photos on the phone. Return to the same photo afterward.

Separate the player that owns the queue from the sound output. A Mac can own playback while the phone controls it. An AirPlay choice can change where local audio is heard. Moving a queue can leave some items behind. Show the consequence of a partial move before committing.

| State | Information and actions to preserve |
| --- | --- |
| Expanded | Track, artist, active remote destination, Play or Pause, Next and access to Now Playing |
| Docked locally | Artwork with progress and a separate Play or Pause control inside the bar |
| Docked remotely | The controlled device and action, even when the track metadata is hidden |
| Switching or disconnected | Avoid acting on stale playback. Confirm the destination before repeating a command. |
| Hidden | Keep playback running or paused as it was. Restore the player with Show player in the media menu. Dismissing Now Playing also preserves playback. |

[BrowserShell](../../App/Features/Shell/BrowserShell.swift) owns presentation. [OutputPlayback](../../Sources/JukeboxCore/Playback/OutputPlayback.swift) owns the active transport. [MiniPlayer](../../App/Features/Player/MiniPlayer.swift) should read that state wherever it appears. Check both [Now Playing](../../App/Features/Player/PlayerViews.swift) and [Playback devices](../../App/Features/Connection/DesktopConnectionView.swift) for consistent local device wording.

Open **Photos — compact Mac player**, its large right-to-left variant and **Split bar — Photos, docked** in [CatalogPreview](../../App/Acceptance/CatalogPreview.swift). Measure the Play hit area. Verify with [the transfer scenario](../../UITests/AccountTests.swift) and [docking and media switching](../../UITests/MediaTests.swift). Check physical routes separately.

## Collection navigation

The first tab shows an overview of the active collection. Use the three-panel symbol and name the collection in its VoiceOver label. Library keeps the stacked rectangles and the layout selector keeps the four-square grid. Change collections with the separate media button. Verify the icon and label in **Collection overview and Library · navigation** in [SplitBar](../../App/Features/Shell/SplitBar.swift) and switch from Music to Books in [MediaTests](../../UITests/MediaTests.swift).

## Decision · 26 December 2026

Swipe down anywhere on the expanded player to dock it. Swipe up on the docked cover to expand. A tap on either cover or the track title opens Now Playing. Dismiss it to return to the same bar size. Dragging on the docked transport cannot expand it. A short drag settles back. Follow the finger exactly between sizes. Beyond either end, move only the player with [progressively increasing resistance](https://developer.apple.com/videos/play/wwdc2018/803/). Limit overpull to the air above the bar or the inset below the dock. Keep the tabs level with the media button throughout a drag and reversal. The left edge slides horizontally as the player changes size. Keep the explicit hide action in the context menu separate from resizing. Show progress around the artwork in both sizes.

The compact remote player shows a laptop badge. Keep the device name in the accessible playback actions and expanded subtitle. Check with two similarly named Macs before relying on a badge alone to identify a destination.

**Study** — Compare deliberate manual docking with [Pocket Casts’ system tab accessory](https://blog.pocketcasts.com/2026/06/11/liquid-glass/). Test last-row reachability and unexpected player movement with a keyboard present. [Remote Now Playing sessions](https://developer.apple.com/documentation/NowPlaying/publishing-remote-media-sessions) would need an extension and server push support. That is a separate architecture and privacy decision.

## Waiting and recovery

Keep Play and Pause in place during brief waits. For a continuous wait longer than half a second, change only the glyph inside the existing hit target. Compare **Playback wait — Next track and Reduce Motion** in [PlayerToggle](../../App/Features/Player/PlayerToggle.swift). Three flat intersecting rings turn as a single mark, contained within the skip symbol’s size. Announce Buffering and use the static hourglass with Reduce Motion.

Use the center toolbar slot for short notices on Home, on album details and in Now Playing. Keep the audio destination available as an icon until the notice clears. Leave Search, filters and navigation accessible by floating notices immediately below an occupied header. Use that extra room for longer messages and larger Dynamic Type too. Preserve the original deadline and the identity of a notice that moves between surfaces.

Present a playback error over the active screen. Keep the warning short, offer Retry and support an upward dismissal and the accessibility escape action. Check the artwork and transport frames before, during and after the notice. Close the player during a failure and confirm the action remains available in the browser. Dismissing it once should dismiss it in both places.

## Queue

Compare **Queue — three albums on a short phone** in [PlayerQueuePanel](../../App/Features/Player/PlayerQueuePanel.swift) with **Queue — large type** in [CatalogPreview](../../App/Acceptance/CatalogPreview.swift). Up next groups consecutive tracks from the same album and library. It keeps mixed songs in order. The second album starts expanded. Its chevron hides or reveals tracks without changing playback.

Open the Up next menu for all songs including earlier tracks, search, reorder handles and Save to playlist. The All songs menu can also jump to the current track on a long queue. Swipe a song left and check the trash symbol and its accessible name. Undo an edit to a paused queue and check the same occurrence, song position and order, including repeated songs. Removing the current track changes playback, so All songs requires a tap on the trash action. Switch back to the cover and check the full-size controls.
