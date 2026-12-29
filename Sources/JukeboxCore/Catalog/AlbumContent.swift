import Foundation
import Observation

@MainActor @Observable final class AlbumContent {
  private var item: MusicItem
  var album: MusicItem {
    var result = item
    result.favorite = favorite.confirmed
    return result
  }
  private(set) var tracks: [MusicItem] = []
  private(set) var loading = false
  @ObservationIgnored private var loadID: UUID?
  var fetching: Bool { loadID != nil }
  private let query: AlbumQuery?
  private let queries: MusicQueries?
  private(set) var error: String?
  private let library: String
  var authorizedLibrary: String? { isCurrent() ? library : nil }
  private let service: any MusicCatalogServing
  private let isCurrent: @MainActor () -> Bool
  private let rejected: @MainActor (ClientError) -> Void
  private let favorite: MusicFavorite
  var favoritePending: Bool { favorite.pending }
  var favoriteError: String? { favorite.error }
  var favoriteValue: Bool? { isCurrent() ? favorite.value : nil }
  func toggleFavorite() {
    guard isCurrent() else { return }
    favorite.toggle(album, library: library, service: service)
  }
  private var acceptedLyrics: MusicLyrics?
  private var lyricAvailability: Bool?
  private var lyricsRequest = UUID()
  private(set) var lyricsLoading = false
  private(set) var lyricsError: String?
  var lyricsAvailable: Bool { isCurrent() && lyricAvailability == true }
  var offersLyrics: Bool { isCurrent() && (lyricAvailability == true || lyricsLoading || lyricsError != nil) }
  var lyrics: MusicLyrics? { isCurrent() ? acceptedLyrics : nil }
  private var acceptedRelatedAlbums: [MusicItem] = []
  private var acceptedRelatedArtist: MusicCredit?
  private var relatedRequest = UUID()
  private var similarRequest = UUID()
  private var acceptedSimilarArtists: [MusicItem]?
  var similarArtists: [MusicItem] { isCurrent() ? (acceptedSimilarArtists ?? []) : [] }
  var creditedArtist: MusicCredit? {
    isCurrent() ? item.artistCredits?.first(where: { musicIdentifier($0.id) }) : nil
  }
  var relatedAlbums: [MusicItem] { isCurrent() ? acceptedRelatedAlbums : [] }
  var relatedArtist: MusicCredit? { isCurrent() ? acceptedRelatedArtist : nil }
  func loadLyrics() async {
    guard !Task.isCancelled, isCurrent(), album.kind == "Audio", album.hasLyrics == true,
      !lyricsLoading, acceptedLyrics == nil
    else { return }
    let token = UUID()
    lyricsRequest = token
    lyricsLoading = true
    lyricsError = nil
    defer { if lyricsRequest == token { lyricsLoading = false } }
    do {
      let value = try await service.lyrics(
        library: library, track: album,
        isCurrent: { [weak self] in
          self?.isCurrent() == true && self?.lyricsRequest == token
        })
      guard isCurrent(), lyricsRequest == token, !Task.isCancelled else { return }
      acceptedLyrics = value
      lyricAvailability = value != nil
    } catch {
      guard isCurrent(), lyricsRequest == token, !Task.isCancelled else { return }
      lyricAvailability = nil
      lyricsError = "Lyrics couldn’t load. Try again."
      if let reason = error as? ClientError, reason == .unauthorized { rejected(reason) }
    }
  }
  func loadRelatedAlbums() async {
    guard !Task.isCancelled, isCurrent(), acceptedRelatedArtist == nil,
      let artist = creditedArtist
    else { return }
    let token = UUID()
    relatedRequest = token
    do {
      let request = CatalogQuery(library: library, category: .albums, artist: artist.id)
      let items = try await service.catalog(request, sharing: queries)
      guard isCurrent(), relatedRequest == token, !Task.isCancelled else { return }
      var seen = Set<String>()
      let currentAlbum = album.kind == "MusicAlbum" ? album.id : album.albumID
      acceptedRelatedAlbums = Array(
        items.filter {
          $0.kind == "MusicAlbum" && !$0.id.isEmpty && $0.id != currentAlbum
            && seen.insert($0.id).inserted
        }.prefix(8))
      acceptedRelatedArtist = artist
    } catch {
      guard isCurrent(), relatedRequest == token, !Task.isCancelled else { return }
      if error as? ClientError == .unauthorized { rejected(.unauthorized) }
    }
  }
  func loadSimilarArtists() async {
    guard !Task.isCancelled, !loading, error == nil, acceptedSimilarArtists == nil,
      let artist = creditedArtist, let source = service as? any SimilarArtistServing else { return }
    let token = UUID()
    similarRequest = token
    let current: @MainActor @Sendable () -> Bool = { [weak self] in
      self?.similarRequest == token && self?.creditedArtist?.id == artist.id
    }
    do {
      let matches = try await source.similarArtists(library: library, artist: artist.item, isCurrent: current)
      guard !Task.isCancelled, current() else { return }
      acceptedSimilarArtists = Array(SimilarArtists.candidates(matches, excluding: artist.id).prefix(SimilarArtists.limit))
    } catch {
      guard !Task.isCancelled, current() else { return }
      if error as? ClientError == .unauthorized { rejected(.unauthorized) }
    }
  }
  private var acceptedArtistPortrait: MusicItem?
  @ObservationIgnored private var portraitRequest: UUID?
  var artistPortrait: MusicItem? { isCurrent() ? acceptedArtistPortrait : nil }
  func loadArtistPortrait() async {
    guard !Task.isCancelled, isCurrent(), !fetching, !loading, query != nil || portraitRequest == nil,
      let credit = album.artistCredits?.first,
      acceptedArtistPortrait?.id != credit.id || query?.portraitVerified == false
    else { return }
    let ticket = UUID()
    portraitRequest = ticket
    defer { if portraitRequest == ticket { portraitRequest = nil } }
    do {
      let fresh: MusicItem
      if let query {
        fresh = try await query.artist(credit, service: service)
      } else {
        fresh = try await service.artistDetail(library: library, artist: credit.item)
      }
      guard isCurrent(), portraitRequest == ticket, !Task.isCancelled,
        fresh.id == credit.id, fresh.kind == "MusicArtist"
      else { return }
      let portrait = MusicItem(
        id: fresh.id, title: fresh.title, artist: fresh.artist,
        album: "", duration: 0, number: 0, kind: "MusicArtist", imageID: fresh.imageID,
        imageTag: fresh.imageTag)
      acceptedArtistPortrait = portrait
      query?.acceptPortrait(portrait)
    } catch {
      guard isCurrent(), portraitRequest == ticket, !Task.isCancelled else { return }
      if error as? ClientError == .unauthorized { rejected(.unauthorized) }
    }
  }
  private(set) var trackInformation: MusicTechnicalInfo?
  private(set) var trackInformationLoading = false
  private(set) var trackInformationError: String?
  private var informationRequest = UUID()
  func loadTrackInformation(id: String) async {
    guard isCurrent(), let track = tracks.first(where: { $0.id == id }) else { return }
    let token = UUID()
    informationRequest = token
    trackInformation = nil
    trackInformationLoading = true
    trackInformationError = nil
    defer { if informationRequest == token { trackInformationLoading = false } }
    do {
      let value = try await service.trackInformation(library: library, track: track)
      guard isCurrent(), informationRequest == token, !Task.isCancelled else { return }
      trackInformation = value
    } catch {
      guard isCurrent(), informationRequest == token, !Task.isCancelled else { return }
      trackInformationError = "Track information couldn’t load. Try again."
      if error as? ClientError == .unauthorized { rejected(.unauthorized) }
    }
  }
  init(
    album: MusicItem, library: String, service: any MusicCatalogServing,
    isCurrent: @escaping @MainActor () -> Bool,
    rejected: @escaping @MainActor (ClientError) -> Void = { _ in },
    favorite: MusicFavorite? = nil, query: AlbumQuery? = nil, queries: MusicQueries? = nil
  ) {
    self.favorite = favorite ?? MusicFavorite(album.favorite, isCurrent: isCurrent, rejected: rejected)
    self.query = query
    self.queries = queries
    self.item = album
    self.library = library
    self.service = service
    self.isCurrent = isCurrent
    self.rejected = rejected
    if let page = query?.page {
      display(page)
    } else if query != nil {
      loading = true
    }
  }
  private func display(_ page: MusicAlbumPage) {
    item = page.album
    lyricAvailability = page.album.hasLyrics
    tracks = page.tracks
    if let portrait = query?.portrait {
      acceptedArtistPortrait = portrait
    } else if acceptedArtistPortrait?.id != item.artistCredits?.first?.id {
      acceptedArtistPortrait = nil
    }
  }
  func loadWithArtistPortrait() async {
    guard !Task.isCancelled, isCurrent() else { return }
    if !fetching, let query, query.fresh(), let page = query.page, error == nil {
      display(page)
      loading = false
    } else {
      await load()
    }
    if error == nil { await loadArtistPortrait() }
  }
  func load() async {
    guard !Task.isCancelled, isCurrent(), query != nil || !fetching else { return }
    let ticket = UUID()
    loadID = ticket
    let favoriteVersion = favorite.revision
    informationRequest = UUID()
    trackInformation = nil
    trackInformationLoading = false
    trackInformationError = nil
    lyricsRequest = UUID()
    acceptedLyrics = nil
    lyricAvailability = nil
    lyricsLoading = false
    lyricsError = nil
    relatedRequest = UUID()
    acceptedRelatedAlbums = []
    acceptedRelatedArtist = nil
    similarRequest = UUID()
    acceptedSimilarArtists = nil
    portraitRequest = nil
    loading = query?.page == nil
    error = nil
    defer {
      if loadID == ticket {
        loadID = nil
        if isCurrent() { loading = false }
      }
    }
    do {
      let page: MusicAlbumPage
      if album.kind == "Audio" {
        let request = CatalogQuery(library: library, category: .songs, ids: [album.id], includeDetails: true)
        let items = try await service.catalog(request, sharing: queries)
        guard isCurrent(), !Task.isCancelled else { return }
        guard let track = items.first(where: { $0.id == album.id && $0.kind == "Audio" }) else {
          throw ClientError.forbidden
        }
        page = MusicAlbumPage(album: track, tracks: [track])
      } else if let query {
        page = try await query.read(album, service: service, isCurrent: isCurrent)
      } else {
        page = try await service.albumDetail(library: library, album: album).withAlbumArtwork()
      }
      guard loadID == ticket, isCurrent(), !Task.isCancelled else { return }
      if query == nil { favorite.accept(page.album.favorite, readAt: favoriteVersion) }
      display(page)
    } catch {
      guard loadID == ticket, isCurrent(), !Task.isCancelled else { return }
      if let reason = error as? ClientError, [.unauthorized, .forbidden].contains(reason) {
        tracks = []
        acceptedArtistPortrait = nil
        rejected(reason)
      }
      self.error =
        album.kind == "Audio"
        ? "Track details couldn’t load. Try again." : "This album couldn’t load. Try again."
    }
  }
}
