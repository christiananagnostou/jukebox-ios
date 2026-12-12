import Foundation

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

  struct User: Decodable {
    let position: Int64?
    enum CodingKeys: String, CodingKey { case position = "PlaybackPositionTicks" }
  }
  struct Source: Decodable {
    let container: String?
    let id: String?
    enum CodingKeys: String, CodingKey {
      case container = "Container"
      case id = "Id"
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
  }

  func item(in allowed: [LibraryMedia.Kind]) throws -> LibraryMedia {
    guard JellyfinID.valid(id), let kind = LibraryMedia.Kind(rawValue: type), allowed.contains(kind)
    else { throw ClientError.invalidResponse }
    let title = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let duration = ticks.flatMap { $0 > 0 ? Double($0) / 10_000_000 : nil }
    let position = Double(max(0, user?.position ?? 0)) / 10_000_000
    return LibraryMedia(
      id: id, title: title.isEmpty ? "Untitled" : title, kind: kind, year: year,
      duration: duration, overview: overview, imageTag: images?["Primary"],
      format: sources?.first?.container?.lowercased(), authors: artists ?? [],
      resume: position < (duration ?? .infinity) ? position : 0, sourceID: sources?.first?.id)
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

  func mediaPage(_ query: MediaQuery, offset: Int) async throws -> MediaPage {
    let kinds = query.library.section.kinds
    guard !kinds.isEmpty, JellyfinID.valid(query.library.id), (0...Int(Int32.max)).contains(offset)
    else { throw ClientError.invalidResponse }
    let sort: String =
      switch query.sort {
      case .title: "SortName"
      case .newest: "DateCreated,SortName"
      case .released: "PremiereDate,SortName"
      }
    var params = [
      URLQueryItem(name: "UserId", value: connection.userID),
      .init(name: "ParentId", value: query.library.id),
      .init(name: "Recursive", value: "true"),
      .init(name: "IncludeItemTypes", value: kinds.map(\.rawValue).joined(separator: ",")),
      .init(name: "Fields", value: "Overview,MediaSources"),
      .init(name: "EnableUserData", value: "true"),
      .init(name: "EnableImageTypes", value: "Primary"),
      .init(name: "StartIndex", value: String(offset)),
      .init(name: "Limit", value: String(MediaPage.size)),
      .init(name: "SortBy", value: sort),
      .init(name: "SortOrder", value: query.sort == .title ? "Ascending" : "Descending,Ascending"),
    ]
    let text = query.text.trimmingCharacters(in: .whitespacesAndNewlines)
    if !text.isEmpty { params.append(.init(name: "SearchTerm", value: text)) }
    if query.favorites { params.append(.init(name: "IsFavorite", value: "true")) }
    let data = try await request("Items", query: params)
    let page = try JSONDecoder().decode(MediaResults<MediaDTO>.self, from: data)
    guard page.start ?? offset == offset, page.items.count <= MediaPage.size else {
      throw ClientError.invalidResponse
    }
    let end = offset + page.items.count
    let hasMore = page.count.map { end < $0 } ?? (page.items.count == MediaPage.size)
    return MediaPage(
      items: try page.items.map { try $0.item(in: kinds) }, next: hasMore ? end : nil)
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
    return try await BookDownload.fetch(request)
  }
}
