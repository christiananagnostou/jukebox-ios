import Foundation

struct PhotoInbox: Sendable {
  let folder: MediaFolder
  let upload: @Sendable (URL) async throws -> PickedFolder.CopyResult

  enum Failure: Error, LocalizedError {
    case permission, changed, tooLarge, format, full, unavailable

    var errorDescription: String? {
      switch self {
      case .permission: "This account can’t upload to this folder."
      case .changed: "This folder is no longer available. Reopen it from Photos."
      case .tooLarge: "This file exceeds the server’s size limit."
      case .format: "The server couldn’t read this format. Try a JPEG, PNG or video."
      case .full: "The server has too little free space."
      case .unavailable: "Couldn’t reach the photo uploader. Check your connection and try again."
      }
    }
  }
}

protocol PhotoInboxServing: Sendable {
  func photoInbox(in libraries: [MediaLibrary], folder: MediaFolder?) async throws -> PhotoInbox?
}

extension JellyfinClient: PhotoInboxServing {
  func photoInbox(in libraries: [MediaLibrary], folder: MediaFolder?) async throws -> PhotoInbox? {
    let base = "jukebox-photos/v1"
    var path = base + "/target"
    if let folder {
      guard libraries.contains(folder.library), folder.library.section == .photos,
        JellyfinID.valid(folder.id), JellyfinID.valid(folder.library.id)
      else { throw PhotoInbox.Failure.changed }
      path += "/\(folder.library.id)/\(folder.id)"
    }
    struct Target: Decodable {
      let version: Int
      let library: String
      let folder: String
      let maxBytes: Int
    }
    let data: Data
    do {
      data = try await request(path, allowMissing: true)
    } catch ClientError.forbidden {
      throw PhotoInbox.Failure.permission
    }
    if data.isEmpty { return nil }
    guard let target = try? JSONDecoder().decode(Target.self, from: data), target.version == 1,
      target.maxBytes > 0, JellyfinID.valid(target.library), JellyfinID.valid(target.folder),
      let root = libraries.first(where: { $0.section == .photos && $0.id == target.library })
    else { throw PhotoInbox.Failure.unavailable }
    let destination = folder ?? .root(root)
    guard destination.library == root, destination.id == target.folder else {
      throw PhotoInbox.Failure.changed
    }
    let request = try authorizedRequest(base + "/items/\(target.library)/\(target.folder)")
    guard let uploader = photoTransport else { throw PhotoInbox.Failure.unavailable }
    return PhotoInbox(folder: destination) { file in
      try Task.checkCancellation()
      guard file.isFileURL, PickedFolder.validName(file.lastPathComponent) else {
        throw PhotoInbox.Failure.format
      }
      let info = try FileManager.default.attributesOfItem(atPath: file.path)
      guard info[.type] as? FileAttributeType == .typeRegular,
        let size = info[.size] as? Int, size > 0
      else { throw PhotoInbox.Failure.format }
      guard size <= target.maxBytes else { throw PhotoInbox.Failure.tooLarge }
      var post = request
      post.httpMethod = "POST"
      post.timeoutInterval = 60
      post.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
      post.setValue(Data(file.lastPathComponent.utf8).base64EncodedString(),
        forHTTPHeaderField: "X-Jukebox-Filename")
      let reply = try await uploader.send(post, file: file)
      try Task.checkCancellation()
      switch reply.status {
      case 201 where reply.data == Data("stored".utf8): return .copied
      case 200 where reply.data == Data("duplicate".utf8): return .duplicate
      case 401, 403: throw PhotoInbox.Failure.permission
      case 404, 409: throw PhotoInbox.Failure.changed
      case 413: throw PhotoInbox.Failure.tooLarge
      case 415: throw PhotoInbox.Failure.format
      case 507: throw PhotoInbox.Failure.full
      default: throw PhotoInbox.Failure.unavailable
      }
    }
  }
}

extension FixtureCatalog: PhotoInboxServing {
  func photoInbox(in libraries: [MediaLibrary], folder: MediaFolder?) async throws -> PhotoInbox? {
    guard let first = libraries.first(where: { $0.section == .photos }) else { return nil }
    return PhotoInbox(folder: folder ?? .root(first)) { _ in
      try Task.checkCancellation()
      return .copied
    }
  }
}
