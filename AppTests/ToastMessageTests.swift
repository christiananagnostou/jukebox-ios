import SwiftUI
import XCTest
@testable import Jukebox

final class ToastMessageTests: XCTestCase {
  @MainActor func testToastSwipeRejectsBackScrollShortAndReversedDrags() {
    for direction in [LayoutDirection.leftToRight, .rightToLeft] {
      let swipe = ToastSwipe.leading(direction)
      let leading: CGFloat = direction == .leftToRight ? -1 : 1
      let drag = CGSize(width: leading * 100, height: 10)
      XCTAssertTrue(swipe.dismisses(drag, velocity: .zero))
      let flick = CGSize(width: leading * 500, height: 0)
      XCTAssertTrue(swipe.dismisses(CGSize(width: leading * 48, height: 2), velocity: flick))
      XCTAssertFalse(swipe.follows(CGSize(width: -drag.width, height: 0)))
      XCTAssertFalse(swipe.follows(CGSize(width: drag.width, height: 100)))
      XCTAssertFalse(swipe.dismisses(CGSize(width: leading * 20, height: 0), velocity: flick))
      XCTAssertFalse(swipe.dismisses(drag, velocity: CGSize(width: -leading * 200, height: 0)))
    }
  }

  @MainActor func testPlaybackSwipeOnlyDismissesUpAndRejectsShortOrReversedDrags() {
    let swipe = ToastSwipe.up
    let drag = CGSize(width: 5, height: -56)
    let flick = CGSize(width: 0, height: -500)
    XCTAssertTrue(swipe.dismisses(drag, velocity: .zero))
    XCTAssertTrue(swipe.dismisses(CGSize(width: 0, height: -36), velocity: flick))
    XCTAssertFalse(swipe.dismisses(CGSize(width: 0, height: -18), velocity: flick))
    XCTAssertFalse(swipe.dismisses(drag, velocity: CGSize(width: 0, height: 200)))
    XCTAssertFalse(swipe.follows(CGSize(width: 0, height: 90)))
    XCTAssertFalse(swipe.follows(CGSize(width: 90, height: -80)))
    XCTAssertFalse(swipe.follows(CGSize(width: -90, height: -20)))
  }

  @MainActor private func failedPlayer(desktop: LinkedDesktop? = nil) async throws -> PlayerStore {
    let store = PlayerStore.preview()
    var fixture = FixtureCatalog.preview()
    fixture.playbackRetry = .init()
    await store.enterFixture(service: fixture, desktop: desktop)
    await store.browser?.loadLibraries()
    store.playItems(CatalogFixtures.tracks(CatalogFixtures.album(0)), library: "fixture-music")
    try await DevelopmentAcceptance.waitForFixture("failed-playback") { store.phase == .failed }
    return store
  }

  @MainActor func testMacOutputHidesPhoneFailureAndUndoButKeepsOtherNoticesActionable() async throws {
    let desktop = LinkedDesktop(account: "preview", vault: MemoryVault(), transport: DesktopFixture())
    let store = try await failedPlayer(desktop: desktop)
    let song = try XCTUnwrap(store.current).track
    let failure = try XCTUnwrap(ToastMessage.current(in: store))
    store.enqueue(song, next: true)
    let addition = try XCTUnwrap(store.lastAddition)
    let now = ContinuousClock.now
    let pending = ToastMessage.Pending(.queue(addition), voiceOver: false, now: now)
    await desktop.restore()
    await desktop.pair(try XCTUnwrap(DesktopInvitation(DesktopFixture.invitation)), catalog: store.transferCatalog)
    await desktop.refresh(player: store)
    XCTAssertTrue(store.macSelected)
    XCTAssertNil(ToastMessage.current(in: store, pending: pending, now: now))
    XCTAssertNil(store.playbackBannerFailure)
    failure.dismissError(in: store)
    desktop.remote.clear()
    XCTAssertEqual(ToastMessage.current(in: store), failure)
    failure.dismissError(in: store)
    XCTAssertEqual(ToastMessage.current(in: store, pending: pending, now: now), .confirmation(.queue(addition)))
    await desktop.refresh(player: store)
    XCTAssertTrue(store.macSelected)
    XCTAssertNil(ToastMessage.current(in: store, pending: pending, now: now))

    let downloads = try XCTUnwrap(store.downloads)
    downloads.add(.init(id: .init(library: "fixture-music", kind: .song, item: song.id),
      title: song.title, tracks: [song], saved: .now))
    try await DevelopmentAcceptance.waitForFixture("failed-download") { downloads.failure != nil }
    let download = ToastMessage.download(try XCTUnwrap(downloads.failure), id: downloads.failureID)
    XCTAssertEqual(ToastMessage.current(in: store), download)
    store.showError("Couldn’t save your account.")
    let account = try XCTUnwrap(ToastMessage.current(in: store))
    XCTAssertEqual(account.title, "Couldn’t save your account.")
    account.dismissError(in: store)
    XCTAssertEqual(ToastMessage.current(in: store), download)
    download.dismissError(in: store)
    XCTAssertNil(ToastMessage.current(in: store))
    await store.logout()
  }

  @MainActor func testPlaybackErrorOutranksConfirmationsAndRetriesTheSameOccurrence() async throws {
    let store = try await failedPlayer()
    let song = try XCTUnwrap(store.current)
    let failure = try XCTUnwrap(store.playbackBannerFailure)
    let notice = try XCTUnwrap(ToastMessage.current(in: store))
    XCTAssertEqual(notice, .playback(id: failure.id))
    XCTAssertEqual(notice.title, "Couldn’t play this track")
    XCTAssertEqual(notice.style, .recovery)
    XCTAssertEqual(notice.id, failure.id)
    XCTAssertNotNil(store.playbackFailureReport(id: failure.id, appVersion: "1(1)"))
    store.enqueue(song.track, next: true)
    let addition = try XCTUnwrap(store.lastAddition)
    let pending = ToastMessage.Pending(.queue(addition), voiceOver: false)
    XCTAssertEqual(ToastMessage.current(in: store, pending: pending), notice)
    XCTAssertEqual(ToastMessage.current(in: store, pending: .init(.playlist(UUID()), voiceOver: false)), notice)
    notice.retry(in: store)
    XCTAssertEqual(store.current?.id, song.id)
    XCTAssertTrue(store.playbackRequested)
    store.pause()
    XCTAssertNil(ToastMessage.current(in: store))
    XCTAssertEqual(ToastMessage.current(in: store, pending: pending), .confirmation(.queue(addition)))
    store.undoAddition(addition)
    XCTAssertNil(ToastMessage.current(in: store, pending: pending))
    await store.logout()
  }

  @MainActor func testPlaybackNoticeOnlyAppearsWhileTheTrackCanRetry() async throws {
    let store = try await failedPlayer()
    XCTAssertFalse(store.playbackRequested)
    let notice = try XCTUnwrap(ToastMessage.current(in: store))
    XCTAssertEqual(notice.style, .recovery)
    store.yieldToMedia()
    XCTAssertFalse(store.canRetryPlaybackError)
    XCTAssertNil(ToastMessage.current(in: store))
    notice.retry(in: store)
    XCTAssertFalse(store.playbackRequested)
    XCTAssertEqual(store.lastPlaybackFailure?.id, notice.id)
    store.showError("Download unavailable")
    XCTAssertEqual(ToastMessage.current(in: store)?.style, .error)
    await store.logout()
  }

  @MainActor func testHeaderUsesOnlyShortNoticesAndLeavesBothActionsFree() async throws {
    let store = try await failedPlayer()
    let message = try XCTUnwrap(ToastMessage.current(in: store))
    XCTAssertTrue(message.fitsHeader(.xLarge))
    XCTAssertTrue(ToastMessage.confirmation(.playlist(UUID())).fitsHeader(.large))
    XCTAssertFalse(message.fitsHeader(.accessibility1))
    XCTAssertFalse(ToastMessage.download("Please try it again", id: UUID()).fitsHeader(.large))
    XCTAssertFalse(ToastMessage.error("Failed", id: UUID()).fitsHeader(.large))
    let slot = ToastOverlay(store: store, pending: .constant(nil), inHeader: true)
      .environment(\.dynamicTypeSize, .xLarge)
    let host = UIHostingController(rootView: slot)
    host.safeAreaRegions = []
    let size = host.sizeThatFits(in: CGSize(width: 220, height: 100))
    XCTAssertEqual(size.height, AppSize.target, accuracy: 1)
    XCTAssertLessThanOrEqual(size.width, 220)
    store.dismissError()
    let song = try XCTUnwrap(store.current).track
    store.enqueue(song, next: false)
    let addition = try XCTUnwrap(store.lastAddition)
    let pending = ToastMessage.Pending(.queue(addition), voiceOver: false)
    let queue = ToastOverlay(store: store, pending: .constant(pending), inHeader: true)
      .environment(\.dynamicTypeSize, .xLarge)
      .environment(\.layoutDirection, .rightToLeft)
    let narrow = UIHostingController(rootView: queue)
    narrow.safeAreaRegions = []
    let compact = narrow.sizeThatFits(in: CGSize(width: 155, height: 100))
    XCTAssertEqual(compact.height, AppSize.target, accuracy: 1)
    XCTAssertLessThanOrEqual(compact.width, 155)
    await store.logout()
  }

  @MainActor func testPlayerToastFitsNarrowWidthsAndCollapsesOnDismiss() async throws {
    let store = try await failedPlayer()
    func measure(_ size: DynamicTypeSize, width: CGFloat) -> CGSize {
      let overlay = ToastOverlay(store: store, pending: .constant(nil))
        .environment(\.dynamicTypeSize, size)
        .environment(\.layoutDirection, .rightToLeft)
      let host = UIHostingController(rootView: overlay)
      host.safeAreaRegions = []
      return host.sizeThatFits(in: CGSize(width: width, height: 640))
    }
    let normal = measure(.large, width: 375)
    XCTAssertLessThanOrEqual(normal.width, 375)
    XCTAssertGreaterThanOrEqual(normal.height, AppSize.target)
    XCTAssertLessThanOrEqual(normal.height, 2 * AppSize.target)
    let large = measure(.accessibility2, width: 320)
    XCTAssertLessThanOrEqual(large.width, 320)
    XCTAssertGreaterThan(large.height, normal.height)
    let notice = try XCTUnwrap(ToastMessage.current(in: store))
    store.showPlayer = true
    notice.dismissError(in: store)
    XCTAssertEqual(measure(.large, width: 375).height, 0)
    store.showPlayer = false
    XCTAssertNil(ToastMessage.current(in: store))
    notice.retry(in: store)
    XCTAssertFalse(store.playbackRequested)
    XCTAssertNotNil(store.playbackFailureReport(id: notice.id, appVersion: "1(1)"))
    await store.logout()
  }

  @MainActor func testRemovingFailedSongReleasesItsNoticeAndKeepsUnrelatedErrors() async throws {
    for unrelated in [false, true] {
      let store = try await failedPlayer()
      let failed = try XCTUnwrap(store.current)
      let next = try XCTUnwrap(store.queue.successor)
      let original = try XCTUnwrap(ToastMessage.current(in: store))
      if unrelated { store.showError("Couldn’t save your changes.") }
      let expected = unrelated ? ToastMessage.current(in: store) : nil
      store.remove([failed.id])
      XCTAssertEqual(store.current?.id, next.id)
      XCTAssertEqual(store.phase, .paused)
      XCTAssertEqual(ToastMessage.current(in: store), expected)
      original.retry(in: store)
      XCTAssertFalse(store.playbackRequested)
      let pending = ToastMessage.Pending(.playlist(UUID()), voiceOver: false)
      XCTAssertEqual(ToastMessage.current(in: store, pending: pending), expected ?? .confirmation(pending.confirmation))
      await store.logout()
    }
  }

  @MainActor func testSwitchingPlayerAndCoveringUndoWithAnErrorDoesNotRestartItsDeadline() async throws {
    let store = try await failedPlayer()
    store.dismissError()
    store.enqueue(try XCTUnwrap(store.current).track, next: true)
    let addition = try XCTUnwrap(store.lastAddition)
    let start = ContinuousClock.now
    for (voiceOver, seconds) in [(false, 4), (true, 10)] {
      let pending = ToastMessage.Pending(.queue(addition), voiceOver: voiceOver, now: start)
      let end = start.advanced(by: .seconds(seconds))
      XCTAssertEqual(pending.deadline, end)
      let undo = ToastMessage.confirmation(.queue(addition))
      XCTAssertEqual(ToastMessage.current(in: store, pending: pending, now: start), undo)
      store.showPlayer = true
      let during = start.advanced(by: .seconds(1))
      XCTAssertEqual(ToastMessage.current(in: store, pending: pending, now: during), undo)
      store.showError("Download unavailable")
      XCTAssertTrue(ToastMessage.current(in: store, pending: pending, now: during)?.isError == true)
      store.showPlayer = false
      store.dismissError()
      let lastMoment = end.advanced(by: .milliseconds(-1))
      XCTAssertEqual(ToastMessage.current(in: store, pending: pending, now: lastMoment), undo)
      store.showError("Download unavailable")
      let error = try XCTUnwrap(ToastMessage.current(in: store))
      XCTAssertEqual(ToastMessage.current(in: store, pending: pending, now: end), error)
      error.dismissError(in: store)
      XCTAssertNil(ToastMessage.current(in: store, pending: pending, now: end))
    }
    await store.logout()
  }

  @MainActor func testStaleActionsCannotAffectReplacementOrSignedOutNotices() async throws {
    let store = try await failedPlayer()
    let failure = try XCTUnwrap(ToastMessage.current(in: store))
    store.showError(failure.title)
    let first = try XCTUnwrap(ToastMessage.current(in: store))
    XCTAssertNil(store.playbackBannerFailure)
    XCTAssertEqual(first.style, .error)
    XCTAssertFalse(store.canRetryPlaybackError)
    store.showError(failure.title)
    let current = try XCTUnwrap(ToastMessage.current(in: store))
    XCTAssertNotEqual(first, current)
    first.dismissError(in: store)
    failure.retry(in: store)
    XCTAssertEqual(store.phase, .failed)
    XCTAssertEqual(ToastMessage.current(in: store), current)
    current.dismissError(in: store)
    XCTAssertNil(ToastMessage.current(in: store))
    await store.logout()
    XCTAssertNil(ToastMessage.current(in: store, pending: .init(.playlist(UUID()), voiceOver: false)))
    store.showError(failure.title)
    failure.dismissError(in: store)
    XCTAssertEqual(ToastMessage.current(in: store)?.title, failure.title)
  }
}
