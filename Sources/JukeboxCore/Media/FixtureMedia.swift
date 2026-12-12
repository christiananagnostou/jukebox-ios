import Foundation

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

  func mediaPage(_ query: MediaQuery, offset: Int) async throws -> MediaPage {
    guard offset == 0 else { return MediaPage(items: [], next: nil) }
    var items: [LibraryMedia]
    switch query.library.section {
    case .movies:
      items = [
        LibraryMedia(
          id: "tide", title: "The Turning Tide", kind: .movie, year: 2026,
          duration: 6, overview: "A short study of light moving over water.",
          imageTag: "square", format: "mp4")
      ]
    case .books:
      items = [
        LibraryMedia(
          id: "coast", title: "On distant shores", kind: .book,
          imageTag: "square", format: "pdf", authors: ["A. Rowan"]),
        LibraryMedia(
          id: "sound", title: "A field recording", kind: .audioBook,
          duration: 18, imageTag: "portrait", format: "wav", resume: 6),
      ]
    case .photos:
      items = [
        LibraryMedia(id: "light", title: "Last light", kind: .photo, imageTag: "square"),
        LibraryMedia(id: "sunrise", title: "Morning", kind: .photo, imageTag: "portrait"),
        LibraryMedia(id: "sea", title: "Breakwater", kind: .photo, imageTag: "wide"),
      ]
      if query.library.id == "scans" {
        items = [LibraryMedia(id: "print", title: "Print study", kind: .photo, imageTag: "portrait")]
      }
    case .games:
      items = []
    }
    if query.favorites { items = Array(items.prefix(1)) }
    if !query.text.isEmpty {
      items = items.filter { $0.title.localizedStandardContains(query.text) }
    }
    if query.sort == .title { items.sort { $0.title < $1.title } }
    return MediaPage(items: items, next: nil)
  }

  func mediaImage(_ item: LibraryMedia, fullSize: Bool) async throws -> Data {
    guard let tag = item.imageTag, ["square", "portrait", "wide"].contains(tag) else {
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
    let book = source.deletingLastPathComponent().appendingPathComponent("shores.pdf")
    let copy = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString).appendingPathExtension("pdf")
    try FileManager.default.copyItem(at: book, to: copy)
    return copy
  }
}
