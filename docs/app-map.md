# Jukebox app map

Start with **Invented catalog — memory only** in [CatalogPreview](../App/Acceptance/CatalogPreview.swift). Open the collection menu to choose Music, Movies, Photos or Books. Each has Home, Search and Library. At the root, selecting Home again scrolls to the top and selecting Search again focuses its field. Selecting the active tab from a detail view returns to its root.

Choose a row for the behavior you want to change. Follow the links from the view to the owner of its state. The last column links to a related test or suite. Run app-hosted checks in JukeboxAppTests and use `tools.ui_test --list` to find iPhone simulator journeys. For shared reads, see [data loading](data-loading.md). For previews, in-process checks and simulator journeys, see [local validation](../tools/local-validation.md).

## Launch, navigation and settings

| Start here | Follow the state | Check |
| --- | --- | --- |
| Launch or retry a saved connection | [AppRoot](../App/Features/Shell/AppRoot.swift) → [PlayerStore](../Sources/JukeboxCore/Playback/PlayerStore.swift). A reconnect can finish before the saved queue is ready. | [AccountStartupTests](../Tests/JukeboxCoreTests/Connection/AccountStartupTests.swift) |
| Settings → Sign out or saved connection → Remove | [SettingsView](../App/Features/Connection/SettingsView.swift) and [ConnectionViews](../App/Features/Connection/ConnectionViews.swift) use the same local data warning. Verify the server, account and Cancel path without downloads. | [testInspectCancelAndRemoveOneOfThreeSameNameConnections](../UITests/AccountTests.swift) |
| Change collection while playing | [SplitBar](../App/Features/Shell/SplitBar.swift) → [BrowserShell](../App/Features/Shell/BrowserShell.swift). Check the active collection, tab, search focus and current song after selection or cancellation. | [testSplitBarKeepsPlaybackAndMediaGesturesIndependent](../UITests/MediaTests.swift) |
| Settings → Theme | [ThemeCollection](../App/Features/Connection/ThemeCollection.swift) → [ThemeIcon](../App/Features/Connection/ThemeIcon.swift). Check the active preset after an icon request fails or a second selection arrives. | [ThemeTests](../AppTests/ThemeTests.swift) |
| Settings → Music → Refresh album covers | [SettingsView](../App/Features/Connection/SettingsView.swift) → [PlayerStore](../Sources/JukeboxCore/Playback/PlayerStore.swift). Changing the library or account retires a pending refresh. | [testRefreshAlbumCoversRejectsLateLibrarySwitchCancellationAndSignOut](../Tests/JukeboxCoreTests/Playback/StoreArtworkTests.swift) |

## Music, Listening and Library

| Start here | Follow the state | Check |
| --- | --- | --- |
| Home → Favorites | [DashboardView](../App/Features/Dashboard/DashboardView.swift) → [MusicBrowser](../Sources/JukeboxCore/Catalog/MusicBrowser.swift). Mixed Favorites remembers Albums or Songs per account and library, starting with Albums. Shelves containing one kind open that category and preserve the saved choice. | [testHomeFavoritesRememberExplicitChoicesPerLibraryAcrossReturns](../Tests/JukeboxCoreTests/Catalog/CatalogTests.swift) |
| Home → For You | [DiscoverySections](../App/Features/Dashboard/DiscoverySections.swift) → [NextAlbumCard](../App/Features/Dashboard/NextAlbumCard.swift). Keep cover order, playing order and queued order aligned. | [testFeaturedPairMenuQueuesBothAlbumsInOrder](../UITests/HomeTests.swift) |
| Home → Listening | [ListeningDashboard](../App/Features/Dashboard/ListeningDashboard.swift) → [ListeningHighlights](../Sources/JukeboxCore/Catalog/ListeningHighlights.swift). Compare the same period with warm and missing metadata. Back in rotation uses the full period totals. | [ListeningRecapTests](../Tests/JukeboxCoreTests/Playback/ListeningRecapTests.swift) |
| Search → narrow results | [MusicSearchPage](../App/Features/Search/MusicSearchPage.swift) → [MusicBrowser](../Sources/JukeboxCore/Catalog/MusicBrowser.swift). Retain an old action, change category or query, then try selecting or removing that row. | [testDelayedSearchActionsCannotSelectOrRemoveHiddenRows](../Tests/JukeboxCoreTests/Catalog/SearchRecentTests.swift) |
| Library → Songs → rotate → open album → Back | [MusicListView](../App/Features/Library/MusicListView.swift) → [CatalogCollection](../App/Features/Library/CatalogCollection.swift). Follow the same visible song through inset and layout changes. | [testSongWindowEvictionAndDetailBackAnchor](../UITests/LibraryScrollingTests.swift) |
| Library → Timeline → album | [MusicTimelineView](../App/Features/Library/Timeline/MusicTimelineView.swift) → [MusicTimelineCatalog](../Sources/JukeboxCore/Catalog/Timeline/MusicTimelineCatalog.swift). Keep the active year and list offset on return. | [testTimelineReturnsToTheSameScrolledAlbumList](../UITests/TimelineTests.swift) |
| Music Home → album → Back | [AlbumDetailView](../App/Features/Album/AlbumDetailView.swift) → [AlbumPageCache](../Sources/JukeboxCore/Catalog/AlbumPageCache.swift). Keep cached tracks scoped to the album and library. | [testAlbumBrowseReopensWithTracksDetailsAndPortraitBeforeMount](../Tests/JukeboxCoreTests/Catalog/CatalogTests.swift) |
| Playlists → Create or make an editable copy | [PlaylistActions](../App/Features/Playlists/PlaylistActions.swift) → [JellyfinClient](../Sources/JukeboxCore/Catalog/JellyfinClient.swift). A lost reply can mean the playlist exists. Block immediate resubmission. | [testNewPlaylistTreatsLostAndInvalidCreationRepliesLikeACopy](../Tests/JukeboxCoreTests/Catalog/PlaylistEditingTests.swift) |
| Edit a playlist with repeats | [PlaylistEditor](../App/Features/Playlists/PlaylistEditor.swift) → [PlaylistEditing](../Sources/JukeboxCore/Catalog/PlaylistEditing.swift). Remove one entry by its occurrence identity. | [testMoveAndRemoveOnlyTheSelectedCopyAndRejectOldEditor](../Tests/JukeboxCoreTests/Catalog/PlaylistEditingTests.swift) |

## Playback, desktop and offline access

| Start here | Follow the state | Check |
| --- | --- | --- |
| Mini player → Now Playing | [MiniPlayer](../App/Features/Player/MiniPlayer.swift) → [PlayerViews](../App/Features/Player/PlayerViews.swift). Exercise a partial drag, an interruption and dismissal with the same song paused. | [testPlayerSheetWidthAndInterruptedDrag](../UITests/PlayerTests.swift) |
| Now Playing → album scrubber | [PlayerProgress](../App/Features/Player/PlayerProgress.swift) → [AlbumTimeline](../Sources/JukeboxCore/Playback/AlbumTimeline.swift). Check the exact start of a song and the adjacent slider values. | [testAlbumScrubberChoosesTheNextSongAtFractionalMarkers](../Tests/JukeboxCoreTests/Playback/AlbumContinuationTests.swift) |
| Queue → Up next, All songs or search | [PlayerQueuePanel](../App/Features/Player/PlayerQueuePanel.swift) and [QueueRows](../App/Features/Player/QueueRows.swift) → [PlayerStore](../Sources/JukeboxCore/Playback/PlayerStore.swift). Undo restores the exact occurrence in its original place while the next song keeps its position and play state. Removing the final song stops playback. Undo remains available in the empty player. | [UpcomingQueueTests](../Tests/JukeboxCoreTests/Playback/UpcomingQueueTests.swift) |
| Settings → Music → Playback devices | [DesktopConnectionView](../App/Features/Connection/DesktopConnectionView.swift) → [RankingSync](../Sources/JukeboxCore/Connection/RankingSync.swift). Keep daily totals distinct from shared song history when a grant changes. | [testTotalsOnlyPairingAndListeningUseOneSetting](../UITests/AccountTests.swift) |
| Now Playing → change output | [OutputPlayback](../Sources/JukeboxCore/Playback/OutputPlayback.swift) → [DesktopHandoff](../Sources/JukeboxCore/Connection/DesktopHandoff.swift). Preserve pause and song position across a transfer. | [testPlayHereMovesTheSameSongInBothDirections](../UITests/AccountTests.swift) |
| Music → Library → Downloads | [DownloadsView](../App/Features/Library/DownloadsView.swift) → [MusicDownloads](../Sources/JukeboxCore/Playback/MusicDownloads.swift). Relaunch offline and check repeated songs and shared files. | [testOfflineDownloadsSurviveRelaunchAndPlayRepeatedSongs](../UITests/PlaylistTests.swift) |

## Books and Reading

| Start here | Follow the state | Check |
| --- | --- | --- |
| Books Home → Read or Resume | [BookHomeView](../App/Features/Media/Books/BookHomeView.swift) → [BookHome](../Sources/JukeboxCore/Media/BookHome.swift). Compare the audio row below the action during loading and after content arrives. | [testReadingActionWhileBooksLoadAtAccessibilitySize](../UITests/MediaTests.swift) |
| Books → Finished | [FinishedTimeline](../App/Features/Media/Books/FinishedTimeline.swift) → [MediaSpace](../Sources/JukeboxCore/Media/MediaSpace.swift). Undo completion and reopen the saved page. | [testFinishedBooksTimelineGridAndUndoPreserveResume](../UITests/BookReaderTests.swift) |
| Books → Library or Downloads → Bookmarks | [LibraryBookmarksView](../App/Features/Media/Books/LibraryBookmarksView.swift) → [LibraryBookmarks](../Sources/JukeboxCore/Media/LibraryBookmarks.swift). Check the saved library and page again before opening. | [testLibraryBookmarksCombineBooksAndOpenSavedPages](../UITests/BookReaderTests.swift) |
| PDF or EPUB → Reading settings | [ReaderSettings](../App/Features/Media/Books/ReaderSettings.swift) → [LibraryStorage](../Sources/JukeboxCore/Persistence/LibraryStorage.swift) → [BookGuide](../Sources/JukeboxCore/Media/BookGuide.swift). Keep older settings without zoom and flow. If settings can’t be read, edits stay temporary until you confirm **Restore reading defaults**. | [testPreLayoutReadingPreferencesSurviveUpgradeAndNextSave](../Tests/JukeboxCoreTests/Media/BookGuideTests.swift) and [testUnreadableReadingSettingsRequireConfirmedReset](../UITests/BookFormatTests.swift) |
| Reader → Pages, Contents, Search or Bookmarks | [BookReader](../App/Features/Media/Books/BookReader.swift) → [BookPages](../App/Features/Media/Books/BookPages.swift). Check the jump and return history in both PDF and EPUB. | [testBookNavigationUsesSameDestinationsAcrossFormats](../UITests/BookReaderTests.swift) |
| PDF → Scan and find text | [ScanAction](../App/Features/Media/Books/ScanAction.swift) → [BookPublication](../App/Features/Media/Books/BookPublication.swift). Revoke access during recognition and recheck warm results. | [ReaderScanTests](../AppTests/ReaderScanTests.swift) |
| Audiobook → Chapters or sleep timer | [AudiobookPlayer](../App/Features/Media/Books/AudiobookPlayer.swift) → [ViewingSession](../App/Features/Media/ViewingSession.swift). Verify chapter selection and timer state. | [testAudiobookChapterTimer](../UITests/BookDownloadTests.swift) |

## Movies and Photos

| Start here | Follow the state | Check |
| --- | --- | --- |
| Movies Home → Continue here or In progress | [MediaHome](../App/Features/Media/MediaHome.swift) → [MediaSpace](../Sources/JukeboxCore/Media/MediaSpace.swift). [MediaPlayerView](../App/Features/Media/MediaPlayerView.swift) clears local progress separately from Jellyfin watched status. | [testConfirmedMovieEditsInvalidateShortcutGroups](../Tests/JukeboxCoreTests/Media/MediaCatalogTests.swift) |
| Library → filters | [MediaBrowseControls](../App/Features/Media/MediaBrowseControls.swift) → [MediaResultsView](../App/Features/Media/MediaResultsView.swift). Exercise reset with the same layout across Movies, Photos and Books. | [testMediaFiltersAndSortResetWithoutChangingLayout](../UITests/MediaTests.swift) |
| Photos → folder → photo → Back | [PhotoGallery](../App/Features/Media/Photos/PhotoGallery.swift) → [PhotoFolders](../App/Features/Media/Photos/PhotoFolders.swift). Confirm the parent folder and import destination before the next gesture. | [testPhotoPagingAndFolderNavigation](../UITests/MediaTests.swift) |
| Photos → Add photos | [PhotoImportSheet](../App/Features/Media/Photos/PhotoImportSheet.swift) → [PhotoInbox](../Sources/JukeboxCore/Media/PhotoInbox.swift) or [PickedFolder](../Sources/JukeboxCore/Media/PickedFolder.swift). Check Upload versus Copy, duplicates, Stop and the remaining selection with generated files. | [PhotoInboxTests](../Tests/JukeboxCoreTests/Media/PhotoInboxTests.swift) |

## Gaps worth checking

- **iPad identity.** The output picker uses the local device name, while [ListeningTime](../Sources/JukeboxCore/Catalog/ListeningTime.swift), [ListeningChart](../App/Features/Dashboard/ListeningChart.swift) and [DiscoveryView](../App/Features/Dashboard/DiscoveryView.swift) still assume an iPhone. Compare the spoken and visible local names on an iPad and keep the Mac name untouched. The iPad-only [testTabletGlobalSearchAlbumPlayer](../UITests/SearchTests.swift) counts all elements named `media-picker`. Check for one tappable button with the correct label and a target of at least 44 × 44 pt.
- **Unreadable reading settings.** [LibraryStorage](../Sources/JukeboxCore/Persistence/LibraryStorage.swift) falls back to defaults on decode failure. Check that restore alone preserves malformed bytes and decide how to recover them before a later edit overwrites them.
- **Movie progress.** The [resume suppression test](../Tests/JukeboxCoreTests/Media/MediaCatalogTests.swift) uses an audiobook. Try a movie with different local and server positions, clear the local one, then check the saved positions and watched status separately from what Home displays.
- **Genre pagination.** [GenreAlbumsView](../App/Features/Dashboard/GenreAlbumsView.swift) offers More albums after a full raw page. Test exactly 40 and 80 albums alongside their neighbors and hidden rows. Check for a final empty page.
