<picture>
  <source media="(prefers-reduced-motion: no-preference)" srcset="docs/jukebox.webp">
  <img alt="Jukebox for iPhone showing Music Home, monthly listening history and an illustrated EPUB" src="docs/jukebox.jpg" width="100%">
</picture>

# Jukebox for iOS

**Jukebox is a native Jellyfin client for iPhone and iPad.** Stream music and movies from your server, browse photos and download books and audiobooks for offline use.

[Build from source](#build-the-app) · [User guide](#user-guide) · [Contribute](CONTRIBUTING.md)

<details>
<summary><strong>Preview six themes</strong></summary>

Choose a theme in Settings to change the app colors and Home Screen icon together. Open any two previews to compare them.

<details>
<summary>Jukebox</summary>
<img src="docs/jukebox.jpg" alt="Music Home and Listening in the Jukebox theme" width="100%">
</details>

<details>
<summary>Mochi</summary>
<img src="docs/themes/mochi.webp" alt="Music Home and Listening in the Mochi theme" width="100%">
</details>

<details>
<summary>Nord</summary>
<img src="docs/themes/nord.webp" alt="Music Home and Listening in the Nord theme" width="100%">
</details>

<details>
<summary>Nocturne</summary>
<img src="docs/themes/nocturne.webp" alt="Music Home and Listening in the Nocturne theme" width="100%">
</details>

<details>
<summary>Lagoon</summary>
<img src="docs/themes/lagoon.webp" alt="Music Home and Listening in the Lagoon theme" width="100%">
</details>

<details>
<summary>Gruvbox</summary>
<img src="docs/themes/gruvbox.webp" alt="Music Home and Listening in the Gruvbox theme" width="100%">
</details>

</details>

[Watch the 12-second film](docs/jukebox.mp4) · [Explore the icons and artwork studio](Design/Iconography.md#artwork-studio)

**Try it without a server.** Build on a Mac and choose **Try invented music**. Play an album, tap the mini player and open **Queue**.

**Waiting for TestFlight or the App Store?** There’s no public install link yet. Choose **Watch → Custom → Releases** for [release notifications](https://github.com/christiananagnostou/jukebox-ios/releases).

## Using your Jellyfin library

<img src="docs/inside-jukebox.webp" alt="Music recommendations and the mini player, top artists in Listening, and the first page of Ten Minutes, Tops in Reader" width="100%">

**How do I connect?** Enter your server’s HTTPS address, including any base path. Use your password or Quick Connect. Jukebox supports stock Jellyfin 12.1, 12.2 and 12.4 servers.

**What works offline?** With download permission, save songs, albums, playlists, books and audiobooks. Find them in **Library → Downloads** or **Books → Downloads**. Signing out removes that account’s downloads.

| In your library | Try this |
| --- | --- |
| Music | Browse albums by release year in Timeline. Tap a synced lyric to jump to that line. |
| Books | Resume a PDF or EPUB in Reader. [Read *Ten Minutes, Tops* (sample EPUB)](docs/ten-minutes-tops.epub). |
| Audiobooks | Jump between chapters, adjust playback speed or set a sleep timer. |
| Movies | Resume a video or mark it watched on your Jellyfin server. |
| Photos | Pin a folder to Home or browse your photos by year. |

**What works across devices?** Jellyfin syncs your Finished list for books and audiobooks. Page positions and bookmarks stay on this device. Now Playing can control a paired Mac. See the [feature roadmap](docs/features.md) for gaps such as TV control and proposals like offline movies.

## User guide

<details>
<summary><strong>Navigation, playback and offline music</strong></summary>

Tap the round button at the bottom right, then choose Music, Movies, Photos or Books. For a one-handed shortcut, hold until the menu opens, slide to a row and release. With haptics on, you’ll feel a tap as the menu opens. Tap the corner again or tap outside to cancel. If you have multiple music libraries, tap or slide onto the checked Music row to switch sources. Each account remembers its last collection, and each collection keeps its own search and layout during the session.

Touch and hold a song or tap **…** for playback, queue and playlist actions. Touch and hold a photo and choose **Photo information** to go directly to its details.

Swipe down on the mini player to tuck it into the navigation bar. Swipe up on the tucked artwork to expand it. Tap the artwork in either size to open Now Playing. You can also tap the track title or swipe up on the expanded player. Play and Pause work in either size. Touch and hold either size to open Now Playing, skip to the next track or choose **Hide player**. Hiding leaves playback running or paused as it was. Open the media menu and choose **Show player** to bring it back.

Choose **… → Download for offline**, **Download album** or **Download playlist**. In Music, open **Library → Downloads** (the down arrow) to see progress, pause, resume or listen. Jukebox uses the saved audio first, even when you have a connection. When your server is unreachable at launch, Downloads opens for your saved account. Tap **Reconnect** when your server is back.

You can lock your phone or switch apps while music downloads. iOS schedules background transfers and may delay them to save power or wait for a connection. Force-quitting Jukebox cancels iOS transfers. Reopen the app to continue and check **Library → Downloads** for any songs that need **Resume**. Manually paused downloads stay paused.

Downloads use your Jellyfin download permission and the original audio, up to 512 MB per song, in formats your device can play. A playlist keeps the order and repeats it had when you downloaded it. Swipe left to remove a download. Shared songs stay until their last download is removed. Signing out or removing a connection clears its downloads from this device.

For a separate copy of a song outside Jukebox, choose **… → Export to Files** in Now Playing.

</details>

<details>
<summary><strong>Listening history and playback on a Mac</strong></summary>

### Listening history

Open **Music → Home → Listening** for this week’s breakdown. Use **Customize Home** to move or hide the shortcut. Tap the period for Week, Month or Year, and use the arrows to move through the calendar. Drag across the chart for a breakdown or tap Peak. The headline keeps the period total. Tap a device card to filter, then tap it again to show all devices. Open the recap for streaks and your busiest days.

Paired devices share daily Jellyfin time. Local files stay on Desktop. A play counts after 30 seconds or half of a shorter song. On iPhone, the rankings use the selected music library. New artists are those first heard in the available history. Back in rotation shows albums you played again after at least 30 days.

After a sync, your iPhone keeps the last totals and any shared rankings available when Jukebox on your Mac is closed. Unpairing the Mac clears that copy. Turning off song sharing clears the saved song records and keeps the daily totals.

When you pair, review **Include song history** on iPhone. Leave it on for combined rankings or turn it off for daily totals only. Change it later in **Settings → Music → Playback devices** or tap the sync status beside your total. Existing pairings keep their choices. For an older pairing, you may also need to turn on **Share rankings** on Desktop.

Participating devices on the same account exchange up to 10,000 daily song records per device from the last 365 days. Each record contains a Jellyfin item ID, day, listening time and play count. Turning sharing off removes the phone’s shared records on the next successful connection. Daily totals continue to sync.

### Listening on another device

1. Sign in to the same Jellyfin account on both devices. In Jukebox on your Mac, open **Settings → Playback devices → Pair iPhone**.
2. On iPhone, tap your profile to open **Settings → Music → Playback devices → Scan QR code**. If you copied the invitation instead, tap **Paste**. Check the address against the one beside the code on your Mac, review **Include song history** and tap **Pair**. The invitation lasts two minutes.
3. Choose an output in **Now Playing → Playback devices** on either device. While the Mac is selected, the iPhone shows the Mac’s song, progress and queue. Choosing a song, skipping, pausing or seeking controls the Mac.

Keep Jukebox open on your Mac and in the foreground on iPhone for remote control. Both devices need access to the Mac’s private HTTPS address and the same Jellyfin server. Pairing verifies your account through Jellyfin’s WebSocket endpoint. Each device keeps its own Jellyfin credentials. Use **Playback devices → … → Unpair Mac** on iPhone to disconnect.

A move preserves the playhead, pause state and up to 99 following songs in order, including repeats. Jukebox asks before moving a partial queue. Mac-only files stay on the Mac. If the connection drops during a move, check both players before resuming.

Jellyfin receives online playback progress and decides which items qualify for resume. A newer server position can replace an older movie or audiobook bookmark.

</details>

<details>
<summary><strong>Movies, books and audiobooks</strong></summary>

### Movies and home videos

In Movies and Books, Home brings together in-progress items, recent additions and favorites. Search by title, or browse the available genres. In Library, switch between Grid, List and a dense poster wall, contact sheet or bookshelf. Use **Years** in Books or the overview in Movies to jump from a decade to an individual year. Pinch the grid to fit more covers on screen, or spread two fingers for larger artwork. Available years and genres depend on the metadata on your server. Touch and hold an item or tap the heart in its detail view to change your Jellyfin favorites. Choose **Mark watched** or **Watched** on a movie or video to update its watched status on the server.

Movies and home videos use the original stream when possible and Jellyfin’s H.264/AAC HLS output when conversion is needed. Movies and audiobooks offer **Resume** and **Start over**. Use **… → Clear progress** to remove a local resume point without changing your watched status.

### Books

On Books Home, swipe through **Continue reading** to find an unfinished book. Tap its cover for details or **Resume** to go straight to your page. Tap **Continue reading** to see the full list in Library. Audiobooks have their own row and play button.

Choose **Reading**, **Want to read**, **Finished** or **Audiobooks** in Library. The heart filters Jellyfin favorites in any of these views. Reaching the last page of a multi-page PDF or EPUB saves your place and automatically marks the book Finished. You can also use **Mark finished** in a book or audiobook’s menu. **Undo finished** keeps your saved place. The **Bookmarks** tab groups saved pages by book across your accessible Books libraries and opens the chosen page. Downloads also offers bookmarks for books on this device. Bookmarks remain private to this account on this device.

Open **Finished** from Home or Library. Timeline groups titles by year, with **Date Unknown** at the end. Switch to Grid for a cover view. Both show one entry per item, newest first, and Jukebox remembers your view on this device.

Finished uses your Jellyfin account’s played status. When you first open a Books library online after upgrading, Jukebox also sends any older finishes saved only on this device to that account. They become visible to other clients. Jukebox keeps Jellyfin’s existing activity dates for those titles. Titles without a date appear under **Date Unknown**.

Timeline dates can change. Marking a document finished records the completion time as its Jellyfin activity date. Undo clears the played flag and leaves that date in place. Audiobooks keep their last playback date. Listening again or using another client can change the date, and Jellyfin can automatically mark an audiobook played near the end.

Pull down to refresh after a change on another device. Changes made in offline Downloads sync when you next open the same Books library online. An offline change can replace a change made on another device in the meantime. **Want to read**, bookmarks and page positions stay private to this account on this device.

Scroll the category bar sideways to **Years** or **Genres** and choose a value to filter All. Pull down on the titles to refresh. Grid, List and Bookshelf change how those results appear.

Tap an author, series or narrator on a book to see their titles in Library. Search also offers these groups when Jellyfin supplies the credits. A book without cover art can use its first PDF page. Open **Settings → Books** to choose a default reading appearance.

- Tap the sliders icon for **Reading settings**. On iPhone, preview changes above the sheet or drag it up for more room. Under **Layout**, switch a PDF between **Original** and **Reader**. In **Original**, choose **Fit Page**, **Fit Width** or **Trim Margins**. Swipe sideways to turn pages and scroll vertically on tall pages. After pinching in, drag to pan and use the arrows to turn pages. Choose a fit option to resume swiping. Jukebox remembers the fit across PDFs.
- PDF **Reader** and EPUB share text size and margins. **Advanced layout** controls paragraph spacing, justification and hyphenation. **Advanced appearance** controls typeface and line spacing. These text settings leave the printed layout intact.
- Drag the page slider to preview pages in place. Slide up for finer control. The ticks under the page number spread apart as you lift. Move sideways to choose a nearby page, or slide down to cover more pages again. A bookmark icon marks saved pages in this label and in the Pages grid. Release to jump. Only the page you land on counts toward reading progress.
- Tap the list icon to open **Book navigation**. In PDF and EPUB, choose **Pages**, **Contents**, **Search** or **Bookmarks**. Pages opens at your current row. Swipe down from the handle to keep reading where you were.
- After a jump, tap **Back to page** in Book navigation to return, or touch and hold it to choose an earlier location. Ordinary page turns leave this history alone. History clears when you close the book.
- Tap the bookmark ribbon to save or remove the current page. Touch and hold it to jump to a saved page without changing your bookmarks.
- Swipe across **Page color** to choose a preset. **System** follows the device appearance. **Original** restores printed PDF colors, including photographs and diagrams. EPUB illustrations keep their colors. Open **Advanced appearance** to fine-tune page, ink, warmth, contrast and dimming. Changes apply immediately when contrast reaches 4.5:1. **Reset adjustments** restores the preset’s sliders. For a custom color pair it clears the adjustments and keeps both colors.
- Reader reflows embedded text, preserves code indentation and keeps figures and recognized equations as images. On supported two-column index pages it reads down the left column first, then the right, keeping subentries indented. **Printed layout** preserves pages such as scans or illustrated chapter openers. Reader stays selected and resumes adjustable text on the next suitable page. Use Original to check exact formatting. The page grid offers thumbnails in your reading colors, text search and bookmarks. Reader settings are shared across books for the current account; PDF and EPUB-specific layout controls are saved in the same preferences. Reading positions and bookmarks remain individual to each book. This pre-alpha settings schema starts from defaults if older stored preferences cannot be read.
- Tap the center of the page to hide or restore the controls and their shading without losing your place. In Reader or a text EPUB, touch and hold a word, then drag to extend the selection. Clear the selection to swipe sideways between pages.
- In EPUB **Reading settings**, **Illustrated** shows supported local pictures and inline emphasis. **Simple** removes inline emphasis and substitutes available image descriptions on text pages. Image-only pages keep their pictures. Both modes keep your location and use only local content. For CBZ comics, swipe between pages and pinch to zoom. The built-in readers support unencrypted text EPUB and standard ZIP-based comics.
- Audiobooks support speed changes, 15-second rewind and 30-second skip. With chapters supplied by Jellyfin, pick a chapter or pause at the end of the current chapter.
- Tap the download arrow on a book or audiobook and keep Jukebox open while it saves. Jellyfin must allow the download. Files can be up to 512 MiB each. Look under **Books → Downloads** or open Books from the offline Downloads screen. Retry interrupted downloads from there. Removing a copy keeps your progress. Signing out removes the account’s downloads.

</details>

<details>
<summary><strong>Photos, local files and server connections</strong></summary>

### Photos

Home mixes photos from all libraries in **Rediscover**. Shuffle for another selection or jump to favorites, videos and folders. In Library, use **All**, **Folders** or **Years**. Touch and hold a folder or tap its pin to put it on Home. Search finds photos and folders across libraries. In a photo, tap to hide controls, double-tap to zoom, swipe sideways to change photos, or swipe down to return. Drag and hold on the thumbnail strip to skim. Drag farther to increase speed.

From Photos Home, Library, Favorites or Search, touch and hold a photo and choose **Show in folder**, or choose it in **Photo information**. It appears once the photo’s library has loaded the folder Jellyfin identifies. Swipe back to return to your place on the same tab.

Tap **+** on Home, in Library, or inside a photo folder. Select items in the iOS photo picker. Live Photos transfer as stills, and copies can include location metadata.

- **Stock Jellyfin** can scan photos copied to a writable shared folder in its library. In [Files → Browse → … → Connect to Server](https://support.apple.com/guide/iphone/iphe9aff429a/ios), enter the file server address and sign in. The Jellyfin web address alone won’t work. Return to Jukebox, tap **Choose a folder in Files**, select the shared folder and tap **Copy**. You can create a subfolder there. Jukebox remembers the Files destination for Home and Library on this account. An open Jellyfin folder or a retry after an inbox failure requires a fresh choice.
- **Direct uploads** require the optional [private photo inbox](tools/photo-inbox.md). Check the destination before tapping **Upload**. An open folder is the destination. Home and Library use the server’s default photo library.

After Jellyfin scans the folder, pull down in Photos to refresh.

### Sign-in and saved accounts

Tap your profile to open **Settings**. Choose **Connection details** for the current username, server address, Jellyfin version when available, and selected Music library. Under **Switch account**, accounts with the same username show a server label to distinguish them. Tap a saved account to inspect it, then choose **Switch to this account** or **Remove from this iPhone** (or iPad). Removal clears that connection’s saved sign-in, queue and preferences on this device. The Jellyfin user and server library stay intact. On the Connect screen, the information button opens these details offline.

For your first device, choose **Use username and password** and enter your Jellyfin credentials. Jukebox takes you directly to the password screen when the server has sign-in codes turned off.

If you’re already signed in elsewhere, choose **Show a sign-in code** on the new device. On a signed-in Jellyfin browser, open **Settings → Quick Connect**. In a signed-in Jukebox app, open **Settings → Quick Connect**. Enter the code there and tap the approval button. The new device signs in to the account shown.

Keep personal server addresses, signing settings and library data local. Use invented accounts and media in contributions and tests.

When you reopen Jukebox, it checks your saved sign-in and opens Home. If the server is unreachable, **Try again** reconnects with the same account. An expired sign-in takes you back to your saved server address.

Home opens while Jellyfin checks the saved queue. Your saved song stays paused at your last position. For large queues, Play and Next become available as soon as Jellyfin confirms the nearby songs. The Queue fills in as Jukebox checks the remaining tracks. If that check is interrupted, you can retry it from Queue.

</details>

<details>
<summary><strong>Library views, the queue, lyrics and playlists</strong></summary>

### Library views

In Library, tap the heart to show favorites. The three lines open **Sort & filter**. Tap a filter to change it, × to remove it, or the reset arrow to clear filters and restore the default order. Your layout stays in place. If only the heart is active, tap it again.

On Music’s Albums and Artists tabs, the **Library view** menu offers Grid, List and Timeline. **Settings → Haptic feedback** controls the app’s subtle taps for this account on this device. It starts on. System controls follow iOS settings.

**Timeline** places every album on one horizontal release calendar. Drag across the overview to jump to a year with releases. Taller bars mean more albums. Swipe through the years and pinch to change the scale. Each year gives a light haptic tick as it crosses the center, with a stronger beat at decades. Open **Timeline controls (…)** to jump between release years or zoom. Tap a stack to fan its covers above and below the ruler. A larger year has horizontal pages of covers. Swipe the covers to browse albums, or swipe the center line to continue through time. **Undated** holds albums with no release year. In Albums, open **Release year** to choose a decade, a specific year or a custom range. Tap a cover to open its album. Back restores that album’s page, your year and your zoom.

### Playing next

Shuffle spaces songs by the same lead artist apart when the selection allows it. Within a single artist, it separates repeated songs. Your listening history and current song stay put. Switch Shuffle off to put the remaining songs back in order.

In Now Playing, swipe down on the artwork to close the player. Choose **… → Player appearance** to switch between Sleeve and Immersive. Tap **Quality** for streaming options and the original file’s bitrate when available.

Open **Queue** to see what plays next. Tap the clock to include earlier songs. Use the magnifying glass to search by title, artist or album. Selecting a result returns you to its position in the queue. The crosshair returns to the current song. Touch and hold an entry to move it next or remove it. Each repeat has its own position. Editing the queue leaves the source playlist unchanged. Tap the small cover to return to Now Playing.

Scroll below the playback controls to explore related albums or choose what plays next. Once you add an album, it appears in the queue. Tap its chevron to see the tracks.

When a song has lyrics, tap **Lyrics** in Now Playing. Timed lyrics follow the music. Tap a line to seek, scroll to read ahead, or tap **Follow** to return to the current line. Untimed lyrics remain selectable text.

For eligible High and Data saver streams, Jukebox keeps a temporary protected copy of up to 16 MiB while the song plays. If the player stalls after the full stream arrives, Jukebox can use the verified copy to resume once at the same position. The copy is excluded from backups and removed when the player releases it.

If a song unexpectedly repeats or stalls, open **Settings → Connection details → Copy playback report**. The report includes the local player clock, buffering state, up to 24 recent events and the latest error for this account and library, if any. It excludes song names, server addresses and account details. The copy expires after ten minutes on this device. Nothing is sent automatically.

### Playlists

Jukebox uses your signed-in account’s playlist permissions. It can create private playlists, edit songs and their order, change covers, and manage sharing on playlists you own. A shared editor can make the changes Jellyfin permits.

To copy a playlist, open **Playlist actions (…) → Make an editable copy**, choose a name, and tap **Create copy**. Jukebox can copy read-only playlists when Jellyfin lists their songs in the selected Music library. It creates a separate private playlist, checks its editing access, and compares every song position and repeat with the original. If Jellyfin can’t confirm the result, check the new playlist before making another copy.

On Jellyfin 12.4.0, check that an imported M3U shows the expected tracks in Jellyfin before copying it. In compatibility testing, Jellyfin returned zero tracks for an M3U containing three entries. The server also returned HTTP 500 when adding an individual playlist collaborator. [12.4 test results](https://github.com/christiananagnostou/jukebox-ios/pull/3)

</details>

## Build the app

On a Mac, install Xcode with the iOS 27 SDK, an iOS 27 simulator and Python 3. Run these commands in Terminal.

```sh
git clone https://github.com/christiananagnostou/jukebox-ios.git
cd jukebox-ios
python3 -B -m tools.prepare
open Jukebox.xcodeproj
```

Select the **Jukebox** scheme, choose an iPhone or iPad simulator and press **⌘R**. You only need FFmpeg to regenerate missing encoded audio fixtures.

To use your own device, choose your team and a bundle identifier you can sign under **Signing & Capabilities** in the Jukebox target. Select the connected device and press **⌘R**. Keep those signing changes local.

## Contributing

Looking for a first change? Find a screen and its tests in the [app map](docs/app-map.md), then follow the [contributor guide](CONTRIBUTING.md). The [design guides](Design/README.md) explain the controls and the [validation guide](tools/local-validation.md) covers local tests, Jellyfin compatibility and CI.

When [reporting a bug](https://github.com/christiananagnostou/jukebox-ios/issues), include your iOS and Jellyfin versions, what you did and what you expected. Leave out server addresses, credentials and personal media.
