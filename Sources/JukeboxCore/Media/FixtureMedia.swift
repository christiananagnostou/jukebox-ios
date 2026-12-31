import Foundation
import PDFKit

extension FixtureCatalog: MediaCatalogServing {
  func mediaLibraries(for section: MediaSection) async throws -> [MediaLibrary] {
    if section == .photos && longAlbum {
      return [
        MediaLibrary(id: "demo", title: "Camera roll", section: section),
        MediaLibrary(id: "scans", title: "Scans", section: section),
      ]
    }
    return [MediaLibrary(id: "demo", title: "Sample \(section.rawValue)", section: section)]
  }

  func mediaFolders(_ library: MediaLibrary) async throws -> [MediaFolder] {
    guard library.section == .photos else { return [] }
    if library.id == "scans" {
      return [
        MediaFolder(id: "paper", name: "Paper prints", parentID: library.id, library: library),
        MediaFolder(id: "scan-coast", name: "Coast", parentID: "paper", library: library),
      ] + (1...12).map {
        MediaFolder(id: "roll-\($0)", name: "Roll \($0)", parentID: "paper", library: library)
      }
    }
    return [
      MediaFolder(id: "trips", name: "Trips", parentID: library.id, library: library, imageTag: "wide"),
      MediaFolder(id: "shore", name: "Coast", parentID: "trips", library: library, imageTag: "square"),
    ]
  }

  func photoYears(in library: MediaLibrary) async throws -> [Int] {
    samples(library).compactMap { $0.kind == .photo ? $0.year : nil }
  }

  func mediaIndex(_ library: MediaLibrary) async throws -> MediaIndex {
    let items = samples(library)
    return MediaIndex(
      years: items.compactMap(\.year),
      genres: items.flatMap(\.genres).map { .init(id: $0, name: $0) })
  }

  func setMediaMark(_ mark: MediaMark, item: LibraryMedia, in library: MediaLibrary, value: Bool)
    async throws
  {
    guard mark.allows(item.kind), samples(library).contains(where: { $0.id == item.id }) else {
      throw ClientError.forbidden
    }
    await (mark == .favorite ? favorites : played).set(item.id, value)
  }

  func setBookFinished(id: String, kind: LibraryMedia.Kind?, in library: MediaLibrary, value: Bool, at time: Date?)
    async throws -> Date?
  {
    guard library.section == .books, let item = samples(library).first(where: { $0.id == id }),
      item.isBook, kind == nil || kind == item.kind
    else { throw ClientError.forbidden }
    if !value {
      await played.set(item.id, false)
      return nil
    }
    let previous = await played.dates[id] ?? item.lastPlayed
    if await played.snapshot()[id] ?? item.played { return previous }
    let date = item.kind == .book ? time ?? previous : previous
    await played.finish(item.id, on: date)
    return date
  }

  func mediaPage(_ query: MediaQuery, offset: Int) async throws -> MediaPage {
    #if DEBUG
      if query.library.section == .books { try await listingGate?.wait(for: .home) }
    #endif
    let marked = await favorites.snapshot()
    let watched = await played.snapshot()
    let dates = await played.dates
    let text = query.text.trimmingCharacters(in: .whitespacesAndNewlines)
    let folders: [MediaFolder] = query.folder == nil ? [] : try await mediaFolders(query.library)
    var items = samples(query.library).compactMap { sample -> LibraryMedia? in
      var item = sample
      if let folder = query.folder {
        var parent = item.photoInfo?.parentID
        while let id = parent, id != folder.id {
          parent = folders.first(where: { $0.id == id })?.parentID
        }
        guard parent == folder.id else { return nil }
      }
      item.libraryID = query.library.id
      item.favorite = marked[item.id] ?? item.favorite
      item.played = watched[item.id] ?? item.played
      item.lastPlayed = dates[item.id] ?? item.lastPlayed
      guard query.kinds.contains(item.kind),
        query.ids.isEmpty || query.ids.contains(item.id),
        !query.favorites || item.favorite, query.year == nil || query.year == item.year,
        query.genre.map({ item.genres.contains($0.name) }) ?? true,
        text.isEmpty || item.title.localizedStandardContains(text)
      else { return nil }
      switch query.playback {
      case .any: break
      case .played: if !item.played { return nil }
      case .unplayed: if item.played { return nil }
      case .resume: if item.resume == 0 { return nil }
      }
      return item
    }
    switch query.sort {
    case .title: items.sort { $0.title < $1.title }
    case .released: items.sort { ($0.year ?? 0) > ($1.year ?? 0) }
    case .rating: items.sort { ($0.rating ?? 0) > ($1.rating ?? 0) }
    case .time: items.sort { ($0.duration ?? 0) < ($1.duration ?? 0) }
    case .recent, .newest: break
    case .random: items.reverse()
    }
    let page = Array(items.dropFirst(offset).prefix(query.limit))
    let end = offset + page.count
    return MediaPage(items: page, next: end < items.count ? end : nil, total: items.count)
  }

  private func samples(_ library: MediaLibrary) -> [LibraryMedia] {
    var items: [LibraryMedia]
    switch library.section {
    case .movies:
      items = [
        LibraryMedia(
          id: "tide", title: "The Turning Tide", kind: .movie, year: 2026,
          duration: 6, overview: "A short study of light moving over water.",
          imageTag: "wide", movieStills: [.init(source: .backdrop, tag: "wide")],
          format: "mp4", resume: singleLibrary ? 2 : 0, genres: ["Documentary"], rating: 8.3),
        LibraryMedia(
          id: "alps", title: "Out of the Blue", kind: .movie, year: 1996,
          duration: 6, imageTag: "portrait", format: "mp4", favorite: true, played: true,
          genres: ["Drama"]),
        LibraryMedia(
          id: "sand", title: "Sand and Sky", kind: .movie, year: 2008,
          duration: 6, imageTag: singleLibrary ? "portrait" : "square", format: "mp4",
          resume: singleLibrary ? 1 : 0, genres: ["Drama"]),
        LibraryMedia(
          id: "island", title: "The Island", kind: .movie, year: 1998,
          duration: 6, imageTag: "wide", format: "mp4", favorite: true, genres: ["Documentary"]),
      ]
    case .books:
      items = [
        LibraryMedia(
          id: "coast", title: "On distant shores", kind: .book,
          format: "pdf", authors: ["A. Rowan"], genres: ["Travel"],
          series: singleLibrary ? "Coastlines" : nil, volume: singleLibrary ? 1 : nil),
        LibraryMedia(
          id: "sound", title: "A field recording", kind: .audioBook,
          duration: 18, imageTag: "portrait", format: "wav", resume: 6,
          narrators: ["K. Avery"], chapters: [
            .init(start: 0, title: "The jetty"), .init(start: 6, title: "Open water"),
            .init(start: 12, title: "The crossing"),
          ]),
      ]
      if singleLibrary {
        items += [
          LibraryMedia(
            id: "fieldwork", title: "Fieldwork", kind: .book, year: 2024,
            overview: "A spring notebook from the meadows above the harbour.",
            imageTag: "print", format: "epub", authors: ["A. Rowan"], genres: ["Nature"]),
          LibraryMedia(
            id: "signal", title: "Signal 29", kind: .book, year: 2025,
            imageTag: "square", format: "cbz", authors: ["R. Park"], genres: ["Comics"]),
          LibraryMedia(
            id: "crossings", title: "Long crossings", kind: .audioBook, year: 2025,
            duration: 18, imageTag: "wide", format: "wav", authors: ["M. Reed"], genres: ["Travel"],
            narrators: ["K. Avery"], series: "Coastlines", volume: 2),
        ]
      }
    case .photos:
      items = [
        LibraryMedia(
          id: "sea", title: "Breakwater", kind: .photo, year: 2025, imageTag: "wide", format: "png",
          photoInfo: PhotoInfo(
            parentID: "shore", date: Date(timeIntervalSince1970: 1_750_707_000), width: 800, height: 120,
            byteCount: 84_100, camera: "Meridian X2", iso: 100, aperture: 2.8,
            exposureTime: 1.0 / 250, focalLength: 24)),
        LibraryMedia(
          id: "light", title: "Last light", kind: .photo, year: 2024, imageTag: "square",
          format: "png", favorite: true,
          photoInfo: PhotoInfo(
            parentID: "shore", date: Date(timeIntervalSince1970: 1_726_173_000), width: 400, height: 400,
            byteCount: 125_900, camera: "Northstar 5", iso: 400, aperture: 1.8,
            exposureTime: 1.0 / 60, focalLength: 50)),
        LibraryMedia(
          id: "sunrise", title: "Morning", kind: .photo, year: 2023, imageTag: "portrait",
          photoInfo: PhotoInfo(parentID: "trips")),
      ]
      if library.id == "scans" {
        items = [
          LibraryMedia(
            id: "print", title: "Print study", kind: .photo, year: 1998, imageTag: "print",
            photoInfo: PhotoInfo(parentID: "scan-coast"))
        ]
      }
    }
    return items
  }

  func mediaImage(_ item: LibraryMedia, still: MovieStill) async throws -> Data {
    guard item.movieStills?.contains(still) == true else { throw ClientError.unavailable }
    var image = item
    image.imageTag = still.tag
    return try await mediaImage(image, fullSize: false)
  }

  func mediaImage(_ item: LibraryMedia, fullSize: Bool) async throws -> Data {
    #if DEBUG
      if !fullSize { try await listingGate?.wait(for: .artwork) }
    #endif
    guard let tag = item.imageTag, ["square", "portrait", "wide", "print"].contains(tag) else {
      throw ClientError.unavailable
    }
    return try Data(
      contentsOf: source.deletingLastPathComponent().appendingPathComponent(tag + ".png"))
  }

  func stream(_ item: LibraryMedia, transcode: Bool) async throws -> MediaSource {
    let movie = source.deletingLastPathComponent().appendingPathComponent("tide.mp4")
    return MediaSource(url: item.kind == .movie ? movie : source, quality: .original)
  }

  func document(_ item: LibraryMedia) async throws -> URL {
    let name = switch item.id {
    case "fieldwork" where singleLibrary: "fieldwork.epub"
    case "signal" where singleLibrary: "signal.cbz"
    default: "shores.pdf"
    }
    let book = source.deletingLastPathComponent().appendingPathComponent(name)
    let copy = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString).appendingPathExtension(book.pathExtension)
    if singleLibrary, item.id == "coast", let pdf = PDFDocument(url: book), let page = pdf.page(at: 0),
      let cover = PDFPage(image: page.thumbnail(of: CGSize(width: 900, height: 1300), for: .cropBox))
    {
      pdf.removePage(at: 0)
      pdf.insert(cover, at: 0)
      if let second = pdf.page(at: 1), let last = pdf.page(at: 2) {
        let link = PDFAnnotation(bounds: CGRect(x: 275, y: 250, width: 95, height: 100),
          forType: .link, withProperties: nil)
        link.action = PDFActionGoTo(destination: PDFDestination(page: last, at: CGPoint(x: 0, y: 600)))
        link.border = PDFBorder()
        link.border?.lineWidth = 0
        second.addAnnotation(link)
      }
      guard pdf.write(to: copy) else { throw ClientError.unavailable }
    } else {
      try FileManager.default.copyItem(at: book, to: copy)
    }
    return copy
  }
}
