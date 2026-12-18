import Foundation

private extension MediaQuery.Sort {
  enum Direction: String {
    case ascending = "Ascending"
    case descending = "Descending"
  }

  var fields: [(name: String, direction: Direction)] {
    let title = ("SortName", Direction.ascending)
    switch self {
    case .title: return [title]
    case .newest: return [("DateCreated", .descending), title]
    case .released: return [("PremiereDate", .descending), title]
    case .time: return [("Runtime", .ascending), title]
    case .recent: return [("DatePlayed", .descending), title]
    case .rating: return [("CommunityRating", .descending), title]
    case .random: return [("Random", .ascending)]
    }
  }
}

private struct MediaResults<Row: Decodable>: Decodable {
  let items: [Row]
  let count: Int?
  let start: Int?

  enum CodingKeys: String, CodingKey {
    case items = "Items"
    case count = "TotalRecordCount"
    case start = "StartIndex"
  }
}

private struct LibraryView: Decodable {
  let id: String
  let name: String
  let collection: String?
  let type: String
  enum CodingKeys: String, CodingKey {
    case id = "Id"
    case name = "Name"
    case collection = "CollectionType"
    case type = "Type"
  }
  var library: MediaLibrary? {
    guard type == "UserView" || type == "CollectionFolder",
      JellyfinID.valid(id), !name.isEmpty
    else { return nil }
    let section: MediaSection
    switch collection?.lowercased() {
    case "movies": section = .movies
    case "homevideos", "photos": section = .photos
    case "books": section = .books
    default: return nil
    }
    return MediaLibrary(id: id, title: name, section: section)
  }
}

private func mediaDate(_ text: String?) -> Date? {
  guard let text else { return nil }
  return try? Date.ISO8601FormatStyle(includingFractionalSeconds: text.contains(".")).parse(text)
}

private struct MediaRow: Decodable {
  let media: MediaDTO
  var photoInfo: PhotoInfo?

  init(from decoder: Decoder) throws {
    media = try MediaDTO(from: decoder)
    guard media.type == LibraryMedia.Kind.photo.rawValue else { return }
    enum Field: String, CodingKey {
      case Width, Height, CameraMake, CameraModel, IsoSpeedRating, Aperture, ExposureTime, FocalLength
    }
    let fields = try decoder.container(keyedBy: Field.self)
    func positive<T: Decodable & Numeric & Comparable>(_ key: Field) -> T? {
      guard let value = try? fields.decodeIfPresent(T.self, forKey: key), value > 0 else { return nil }
      return value
    }
    func text(_ key: Field) -> String? {
      guard let raw = try? fields.decodeIfPresent(String.self, forKey: key) else { return nil }
      let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
      return value.isEmpty ? nil : value
    }
    let make = text(.CameraMake)
    let model = text(.CameraModel)
    var camera = model ?? make
    if let make, let model, !model.lowercased().hasPrefix(make.lowercased()) {
      camera = "\(make) \(model)"
    }
    let info = PhotoInfo(
      date: mediaDate(media.released), width: positive(.Width), height: positive(.Height),
      byteCount: media.sources?.first?.size.flatMap { $0 > 0 ? $0 : nil }, camera: camera,
      iso: positive(.IsoSpeedRating), aperture: positive(.Aperture),
      exposureTime: positive(.ExposureTime), focalLength: positive(.FocalLength))
    if info != PhotoInfo() { photoInfo = info }
  }
}

private struct MediaDTO: Decodable {
  let id: String
  let type: String
  let name: String?
  let images: [String: String]?
  let year: Int?
  let ticks: Int64?
  let overview: String?
  let artists: [String]?
  let user: User?
  let sources: [Source]?
  let container: String?
  let genres: [String]?
  let rating: Double?
  let sortName: String?
  let created: String?
  let released: String?

  struct User: Decodable {
    let position: Int64?
    let lastPlayed: String?
    let favorite: Bool?
    let played: Bool?
    enum CodingKeys: String, CodingKey {
      case position = "PlaybackPositionTicks"
      case lastPlayed = "LastPlayedDate"
      case favorite = "IsFavorite"
      case played = "Played"
    }
  }
  struct Source: Decodable {
    let container: String?
    let id: String?
    let size: Int64?
    init(from decoder: Decoder) throws {
      enum Field: String, CodingKey { case Container, Id, Size }
      let fields = try decoder.container(keyedBy: Field.self)
      container = try fields.decodeIfPresent(String.self, forKey: .Container)
      id = try fields.decodeIfPresent(String.self, forKey: .Id)
      size = try? fields.decodeIfPresent(Int64.self, forKey: .Size)
    }
  }
  enum CodingKeys: String, CodingKey {
    case id = "Id"
    case type = "Type"
    case name = "Name"
    case images = "ImageTags"
    case year = "ProductionYear"
    case ticks = "RunTimeTicks"
    case overview = "Overview"
    case artists = "Artists"
    case user = "UserData"
    case sources = "MediaSources"
    case container = "Container"
    case genres = "Genres"
    case rating = "CommunityRating"
    case sortName = "SortName"
    case created = "DateCreated"
    case released = "PremiereDate"
  }

  func item(in query: MediaQuery, photoInfo: PhotoInfo?) throws -> LibraryMedia {
    guard JellyfinID.valid(id), let kind = LibraryMedia.Kind(rawValue: type),
      query.kinds.contains(kind), query.ids.isEmpty || query.ids.contains(id)
    else { throw ClientError.invalidResponse }
    let title = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let duration = ticks.flatMap { $0 > 0 ? Double($0) / 10_000_000 : nil }
    let position = Double(max(0, user?.position ?? 0)) / 10_000_000
    let date: Date? = switch query.sort {
    case .newest: mediaDate(created)
    case .released: photoInfo?.date ?? mediaDate(released)
    default: nil
    }
    return LibraryMedia(
      id: id, title: title.isEmpty ? "Untitled" : title, kind: kind, year: year,
      duration: duration, overview: overview, imageTag: images?["Primary"],
      format: (sources?.first?.container ?? container)?.lowercased(), authors: artists ?? [],
      resume: position < (duration ?? .infinity) ? position : 0,
      lastPlayed: mediaDate(user?.lastPlayed), sourceID: sources?.first?.id,
      libraryID: query.library.id, favorite: user?.favorite == true, played: user?.played == true,
      genres: genres ?? [], rating: rating.flatMap { (0...10).contains($0) ? $0 : nil },
      sortName: sortName, sortDate: date, photoInfo: photoInfo)
  }
}

extension MediaSection {
  var kinds: [LibraryMedia.Kind] {
    switch self {
    case .movies: [.movie]
    case .photos: [.photo, .video]
    case .books: [.book, .audioBook]
    case .games: []
    }
  }
}

extension JellyfinClient: MediaCatalogServing {
  func mediaLibraries(for section: MediaSection) async throws -> [MediaLibrary] {
    guard section != .games else { return [] }
    let data = try await request(
      "UserViews",
      query: [
        .init(name: "UserId", value: connection.userID),
        .init(name: "IncludeExternalContent", value: "false"),
      ])
    let views = try JSONDecoder().decode(MediaResults<LibraryView>.self, from: data).items
    let result = views.compactMap(\.library).filter { $0.section == section }
    guard views.count <= 128, Set(result.map(\.id)).count == result.count else {
      throw ClientError.invalidResponse
    }
    return result
  }

  func mediaIndex(_ library: MediaLibrary) async throws -> MediaIndex {
    guard !library.section.kinds.isEmpty, JellyfinID.valid(library.id) else {
      throw ClientError.invalidResponse
    }
    struct Filters: Decodable {
      let Years: [Int]?
      let Genres: [MediaIndex.Genre]?
    }
    let query = [
      URLQueryItem(name: "UserId", value: connection.userID),
      .init(name: "ParentId", value: library.id),
      .init(name: "IncludeItemTypes", value: library.section.kinds.map(\.rawValue).joined(separator: ",")),
    ]
    let data = try await request("Items/Filters2", query: query)
    let response = try JSONDecoder().decode(Filters.self, from: data)
    var years = response.Years ?? []
    if years.isEmpty {
      struct Dates: Decodable { let Years: [Int]? }
      do {
        let dates = try await request("Items/Filters", query: query)
        years = try JSONDecoder().decode(Dates.self, from: dates).Years ?? []
      } catch {
        guard error as? ClientError != .unauthorized, error as? ClientError != .forbidden,
          response.Genres?.isEmpty == false else { throw error }
        try Task.checkCancellation()
      }
    }
    return MediaIndex(years: years, genres: response.Genres ?? [])
  }

  func mediaFolders(_ library: MediaLibrary) async throws -> [MediaFolder] {
    guard library.section == .photos, JellyfinID.valid(library.id) else {
      throw ClientError.invalidResponse
    }
    struct Folder: Decodable {
      let Id: String
      let Name: String
      let ParentId: String?
      let ImageTags: [String: String]?
      let `Type`: String
    }
    var folders: [MediaFolder] = []
    var seen = Set<String>()
    let limit = 200
    while folders.count < 10_000 {
      try Task.checkCancellation()
      let data = try await request("Items", query: [
        .init(name: "UserId", value: connection.userID),
        .init(name: "ParentId", value: library.id),
        .init(name: "Recursive", value: "true"),
        .init(name: "IncludeItemTypes", value: "PhotoAlbum,Folder"),
        .init(name: "Fields", value: "ParentId"),
        .init(name: "EnableImageTypes", value: "Primary"),
        .init(name: "ImageTypeLimit", value: "1"),
        .init(name: "EnableUserData", value: "false"),
        .init(name: "StartIndex", value: String(folders.count)),
        .init(name: "Limit", value: String(limit)),
      ])
      let page = try JSONDecoder().decode(MediaResults<Folder>.self, from: data)
      guard (page.start ?? folders.count) == folders.count, page.items.count <= limit else {
        throw ClientError.invalidResponse
      }
      for item in page.items {
        guard ["Folder", "PhotoAlbum"].contains(item.Type), JellyfinID.valid(item.Id),
          item.Id != library.id, seen.insert(item.Id).inserted else { throw ClientError.invalidResponse }
        folders.append(MediaFolder(
          id: item.Id, name: item.Name, parentID: item.ParentId, library: library,
          imageTag: item.ImageTags?["Primary"]))
      }
      if page.items.isEmpty || (page.count.map { folders.count >= $0 } ?? (page.items.count < limit)) {
        return folders
      }
    }
    throw ClientError.invalidResponse
  }

  func setMediaMark(_ mark: MediaMark, item: LibraryMedia, in library: MediaLibrary, value: Bool)
    async throws
  {
    guard mark.allows(item.kind), library.id == item.libraryID,
      library.section.kinds.contains(item.kind),
      JellyfinID.valid(item.id), JellyfinID.valid(library.id)
    else { throw ClientError.forbidden }
    let query = MediaQuery(library: library, kind: item.kind, ids: [item.id], limit: 1)
    guard try await mediaPage(query, offset: 0).items.first?.id == item.id else {
      throw ClientError.forbidden
    }
    try Task.checkCancellation()
    let path = mark == .favorite ? "UserFavoriteItems/" : "UserPlayedItems/"
    let data = try await request(
      path + item.id,
      query: [.init(name: "UserId", value: connection.userID)], method: value ? "POST" : "DELETE")
    let saved = try JSONDecoder().decode(MediaDTO.User.self, from: data)
    guard (mark == .favorite ? saved.favorite : saved.played) == value else {
      throw ClientError.invalidResponse
    }
  }

  func mediaPage(_ query: MediaQuery, offset: Int) async throws -> MediaPage {
    if let folder = query.folder {
      guard folder.library == query.library, query.library.section == .photos, JellyfinID.valid(folder.id)
      else { throw ClientError.invalidResponse }
    }
    let kinds = query.kinds
    guard (1...MediaPage.size).contains(query.limit), query.ids.count <= MediaPage.size,
      query.ids.allSatisfy(JellyfinID.valid), query.genre.map({ JellyfinID.valid($0.id) }) ?? true
    else { throw ClientError.invalidResponse }
    guard !kinds.isEmpty, JellyfinID.valid(query.library.id), (0...Int(Int32.max)).contains(offset)
    else { throw ClientError.invalidResponse }
    let sort = query.sort.fields
    var params = [
      URLQueryItem(name: "UserId", value: connection.userID),
      .init(name: "ParentId", value: query.folder?.id ?? query.library.id),
      .init(name: "Recursive", value: "true"),
      .init(name: "IncludeItemTypes", value: kinds.map(\.rawValue).joined(separator: ",")),
      .init(name: "Fields", value: query.library.section == .photos
        ? "Overview,MediaSources,Genres,DateCreated,SortName,Width,Height" : "Overview,MediaSources,Genres"),
      .init(name: "EnableUserData", value: "true"),
      .init(name: "EnableImageTypes", value: "Primary"),
      .init(name: "StartIndex", value: String(offset)),
      .init(name: "Limit", value: String(query.limit)),
      .init(name: "SortBy", value: sort.map(\.name).joined(separator: ",")),
      .init(name: "SortOrder", value: sort.map(\.direction.rawValue).joined(separator: ",")),
    ]
    let text = query.text.trimmingCharacters(in: .whitespacesAndNewlines)
    if !text.isEmpty { params.append(.init(name: "SearchTerm", value: text)) }
    if let year = query.year { params.append(.init(name: "Years", value: String(year))) }
    if let genre = query.genre { params.append(.init(name: "GenreIds", value: genre.id)) }
    if !query.ids.isEmpty {
      params.append(.init(name: "Ids", value: query.ids.joined(separator: ",")))
    }
    switch query.playback {
    case .any: break
    case .unplayed, .played:
      params.append(.init(name: "IsPlayed", value: query.playback == .played ? "true" : "false"))
    case .resume: params.append(.init(name: "Filters", value: "IsResumable"))
    }
    if query.favorites { params.append(.init(name: "IsFavorite", value: "true")) }
    let data = try await request("Items", query: params)
    let page = try JSONDecoder().decode(MediaResults<MediaRow>.self, from: data)
    guard page.start ?? offset == offset, page.items.count <= query.limit else {
      throw ClientError.invalidResponse
    }
    let end = offset + page.items.count
    let hasMore = page.count.map { end < $0 } ?? (page.items.count == query.limit)
    return MediaPage(
      items: try page.items.map { try $0.media.item(in: query, photoInfo: $0.photoInfo) },
      next: hasMore ? end : nil,
      total: page.count)
  }

  func mediaImage(_ item: LibraryMedia, fullSize: Bool) async throws -> Data {
    guard JellyfinID.valid(item.id) else { throw ClientError.invalidResponse }
    let edge = fullSize ? "3072" : "480"
    var params = [
      URLQueryItem(name: "MaxWidth", value: edge), .init(name: "MaxHeight", value: edge),
      .init(name: "Quality", value: fullSize ? "90" : "82"),
      .init(name: "Format", value: "Jpg"),
    ]
    if let tag = item.imageTag { params.append(.init(name: "Tag", value: tag)) }
    return try await request(
      "Items/\(item.id)/Images/Primary", query: params,
      transportOverride: fullSize ? largeMediaTransport : nil)
  }

  func stream(_ item: LibraryMedia, transcode: Bool) async throws -> MediaSource {
    guard [.movie, .video, .audioBook].contains(item.kind), JellyfinID.valid(item.id)
    else { throw ClientError.invalidResponse }
    let audio = item.kind == .audioBook
    let path = (audio ? "Audio/" : "Videos/") + item.id + "/stream"
    var params = [URLQueryItem(name: "Static", value: transcode ? "false" : "true")]
    if transcode {
      params += [
        .init(name: "AudioCodec", value: audio ? "mp3" : "aac"),
        .init(name: "AudioBitRate", value: "192000"), .init(name: "MaxAudioChannels", value: "2"),
        .init(name: "AllowAudioStreamCopy", value: "false"),
        .init(
          name: "PlaySessionId", value: UUID().uuidString.replacingOccurrences(of: "-", with: "")),
      ]
      if !audio {
        let source = item.sourceID ?? item.id
        guard JellyfinID.valid(source) else { throw ClientError.invalidResponse }
        let endpoint = "Videos/\(item.id)/main.m3u8"
        params += [
          .init(name: "DeviceId", value: deviceID), .init(name: "MediaSourceId", value: source),
          .init(name: "SegmentContainer", value: "ts"), .init(name: "SegmentLength", value: "4"),
          .init(name: "MinSegments", value: "1"),
          .init(name: "VideoCodec", value: "h264"), .init(name: "VideoBitRate", value: "8000000"),
          .init(name: "MaxWidth", value: "1920"),
          .init(name: "AllowVideoStreamCopy", value: "false"),
        ]
        let data = try await request(
          endpoint, query: params, transportOverride: largeMediaTransport)
        return MediaSource(
          url: try connection.server.endpoint(endpoint, query: params),
          quality: .original, serverDuration: item.duration, authorization: authenticatedHeader,
          playlist: try VideoPlaylist(data))
      }
    }
    let suffix = transcode ? ".mp3" : ""
    return MediaSource(
      url: try connection.server.endpoint(path + suffix, query: params),
      quality: .original, serverDuration: item.duration, authorization: authenticatedHeader)
  }

  func document(_ item: LibraryMedia) async throws -> URL {
    guard item.kind == .book, JellyfinID.valid(item.id) else { throw ClientError.invalidResponse }
    let request = try authorizedRequest("Items/\(item.id)/Download")
    return try await MediaDownload.book(request)
  }
}
