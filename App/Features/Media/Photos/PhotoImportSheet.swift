import CoreTransferable
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

private final class PhotoFile: Transferable, Sendable {
  let url: URL

  private init(_ source: URL) throws {
    guard PickedFolder.validName(source.lastPathComponent),
      let type = UTType(filenameExtension: source.pathExtension),
      type.conforms(to: .image) || type.conforms(to: .movie)
    else { throw CocoaError(.fileReadUnknown) }
    let temporary = FileManager.default.temporaryDirectory
      .appending(component: UUID().uuidString, directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: false)
    url = temporary.appending(component: source.lastPathComponent)
    do {
      try FileManager.default.copyItem(at: source, to: url)
    } catch {
      try? FileManager.default.removeItem(at: temporary)
      throw error
    }
  }

  deinit { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }

  static var transferRepresentation: some TransferRepresentation {
    FileRepresentation(importedContentType: .image) { try PhotoFile($0.file) }
    FileRepresentation(importedContentType: .movie) { try PhotoFile($0.file) }
  }
}

struct PhotoImportButton: View {
  let space: MediaSpace
  var folder: MediaFolder?
  @State private var items: [PhotosPickerItem] = []
  @State private var picking = false
  @State private var reviewing = false

  var body: some View {
    Button { picking = true } label: {
      PageActionLabel.addPhotos
    }
      .accessibilityIdentifier("photo-add")
      .accessibilityValue(folder?.name ?? "Default photo library")
      .photosPicker(isPresented: $picking, selection: $items, selectionBehavior: .ordered,
        matching: .any(of: [.images, .videos]), preferredItemEncoding: .compatible)
      .onChange(of: !picking && !items.isEmpty) { _, ready in
        if ready { reviewing = true }
      }
      .sheet(isPresented: $reviewing, onDismiss: { items = [] }) {
        PhotoImportSheet(space: space, folder: folder, items: items)
      }
  }
}

struct PhotoImportSheet: View {
  let space: MediaSpace
  let folder: MediaFolder?
  @Environment(\.dismiss) private var dismiss
  @Environment(\.dynamicTypeSize) private var size
  @State private var destination = Destination.checking
  @State private var subfolder: String?
  @State private var pickingFolder = false
  @State private var naming = false
  @State private var folderName = ""
  @State private var selected: [PhotosPickerItem]
  @State private var operation: Task<Void, Never>?
  @State private var summary: Summary?
  @State private var warning: String?

  init(space: MediaSpace, folder: MediaFolder?, items: [PhotosPickerItem]) {
    self.space = space
    self.folder = folder
    _selected = State(initialValue: items)
  }

  private enum Destination {
    case checking
    case server(PhotoInbox)
    case files(PickedFolder?)
    case failed(String)

    var enabled: Bool {
      switch self {
      case .server, .files(.some): true
      default: false
      }
    }
  }

  private struct Summary {
    let total: Int
    var copied = 0
    var duplicates = 0
    var failed = 0
    var processed: Int { copied + duplicates + failed }
    var title: String {
      if processed < total { return "Stopped" }
      if failed == total { return "Couldn’t add selection" }
      return "\(copied) added"
    }

    var symbol: String {
      if failed > 0 { return "exclamationmark.circle" }
      return processed < total ? "pause.circle" : "checkmark.circle"
    }
  }

  private var uploading: Bool {
    if case .server = destination { return true }
    return false
  }

  var body: some View {
    NavigationStack {
      Form {
        if summary == nil || !selected.isEmpty {
          Section {
            destinationRow
          } footer: {
            if space.service is FixtureCatalog {
              Text("Demo only. Nothing will be sent or saved.")
            } else if destination.enabled {
              Text("Only your selection is shared. Files can include locations. Live Photos are saved as stills.")
            }
          }.disabled(operation != nil).themeRow()
        }
        if let summary {
          Section {
            if operation != nil {
              let current = min(summary.processed + 1, summary.total)
              ProgressView(value: Double(summary.processed), total: Double(summary.total)) {
                Text("Sending \(current) of \(summary.total)").changingCount(current)
              }
              Button("Stop", role: .cancel) { operation?.cancel() }
            } else {
              Label(summary.title, systemImage: summary.symbol)
                .accessibilityIdentifier("photo-finished")
              if summary.duplicates > 0 { Text("\(summary.duplicates) already in this folder") }
              if !selected.isEmpty { Text("\(selected.count) still to add") }
              if summary.copied > 0 {
                Text(space.service is FixtureCatalog ? "Demo complete. Nothing was saved."
                  : "Refresh Photos after Jellyfin scans the folder.")
                  .font(AppType.notice).foregroundStyle(AppColor.supporting)
              }
            }
          }.themeRow()
        }
        if let warning {
          Label(warning, systemImage: "exclamationmark.triangle")
            .font(AppType.primary).accessibilityIdentifier("photo-import-error")
            .themeRow()
        }
      }
      .themeListCanvas()
      .navigationTitle(selected.isEmpty ? "Photos" : "\(selected.count) selected")
      .pageHeader()
      .toolbar {
        if !selected.isEmpty {
          ToolbarItem(placement: .cancellationAction) {
            Button("Close", systemImage: AppSymbol.close) { dismiss() }.labelStyle(.iconOnly)
              .disabled(operation != nil).accessibilityIdentifier("photo-close")
          }
        }
        ToolbarItem(placement: .confirmationAction) {
          if selected.isEmpty {
            Button("Done", systemImage: "checkmark") { dismiss() }.labelStyle(.iconOnly)
          } else if destination.enabled {
            Button(uploading ? "Upload" : "Copy") { copySelection() }
              .disabled(operation != nil).accessibilityIdentifier("photo-copy")
          }
        }
      }
      .alert("New folder", isPresented: $naming) {
        TextField("Folder name", text: $folderName).font(AppType.body).autocorrectionDisabled()
        Button("Create") { createFolder() }.disabled(!PickedFolder.validName(folderName))
        Button("Cancel", role: .cancel) {}
      }
      .fileImporter(isPresented: $pickingFolder, allowedContentTypes: [.folder]) { result in
        do { changeDestination(PickedFolder(try result.get())) }
        catch { warning = "Couldn’t open this folder. Check its connection in Files." }
      }
    }
    .presentationDetents(size.isAccessibilitySize ? [.large] : [.height(288), .large])
    .task { await resolve() }
    .interactiveDismissDisabled(operation != nil)
    .onDisappear { operation?.cancel() }
  }

  @ViewBuilder private var destinationRow: some View {
    switch destination {
    case .checking:
      Skeleton.status("Checking destination")
    case .server(let inbox):
      Label {
        VStack(alignment: .leading, spacing: AppSpacing.detail) {
          Text("Upload to").font(AppType.primary).foregroundStyle(AppColor.supporting)
          Text(inbox.folder.name).font(AppType.section).accessibilityIdentifier("photo-destination")
          if inbox.folder.id != inbox.folder.library.id {
            Text(space.folders?.path(to: inbox.folder) ?? inbox.folder.library.title)
              .font(AppType.notice).foregroundStyle(AppColor.supporting)
          }
        }
      } icon: { Image(systemName: "folder") }
    case .failed(let message):
      Label(message, systemImage: "exclamationmark.triangle")
      Button("Try again") { Task { await resolve() } }
    case .files(let chosen):
      Text("This server doesn’t offer direct uploads. You can save a copy with Files.")
        .font(AppType.primary).foregroundStyle(AppColor.supporting)
      Button { pickingFolder = true } label: {
        Label(chosen?.url.lastPathComponent ?? "Choose a folder in Files", systemImage: "folder")
      }.accessibilityIdentifier("photo-choose-folder")
      if let subfolder {
        LabeledContent("New folder", value: subfolder)
      } else if chosen != nil {
        Button("New folder", systemImage: "folder.badge.plus") {
          folderName = ""
          naming = true
        }
      }
      if chosen != nil {
        Button("Forget destination", systemImage: "xmark.circle") {
          changeDestination(nil)
        }.foregroundStyle(AppColor.supporting)
      }
    }
  }

  private func resolve() async {
    destination = .checking
    do {
      if let uploader = space.service as? any PhotoInboxServing,
        let inbox = try await uploader.photoInbox(in: space.libraries, folder: folder) {
        destination = .server(inbox)
        return
      }
    } catch {
      destination = .failed((error as? PhotoInbox.Failure ?? .unavailable).localizedDescription)
      return
    }
    var saved: PickedFolder?
    do {
      if let access = space.access, let data = try await access.storage.photoDestination(access) {
        saved = try await PickedFolder.restore(data)
      }
    } catch {
      warning = "Choose the destination folder again to restore access."
    }
    destination = .files(saved)
  }

  private func changeDestination(_ folder: PickedFolder?) {
    destination = .files(folder)
    subfolder = nil
    warning = nil
    summary = nil
    guard let access = space.access else { return }
    operation = Task {
      defer { operation = nil }
      do {
        let data = try await folder?.bookmark()
        try await access.storage.savePhotoDestination(data, access: access)
      } catch {
        warning = "This change couldn’t be saved. Check the destination next time."
      }
    }
  }

  private func createFolder() {
    guard case .files(let selected?) = destination else { return }
    warning = nil
    operation = Task {
      defer { operation = nil }
      do {
        subfolder = try await selected.makeFolder(named: folderName).lastPathComponent
      } catch {
        warning = "Couldn’t create this folder. Check write access or try a different name."
      }
    }
  }

  private func copySelection() {
    guard destination.enabled, !selected.isEmpty, operation == nil else { return }
    warning = nil
    let items = selected
    summary = Summary(total: items.count)
    operation = Task {
      defer { operation = nil }
      var remaining: [PhotosPickerItem] = []
      for (index, item) in items.enumerated() {
        do {
          try Task.checkCancellation()
          guard let file = try await item.loadTransferable(type: PhotoFile.self) else {
            throw CocoaError(.fileReadUnknown)
          }
          defer { withExtendedLifetime(file) {} }
          try Task.checkCancellation()
          let result: PickedFolder.CopyResult
          switch destination {
          case .server(let inbox): result = try await inbox.upload(file.url)
          case .files(let chosen?): result = try await chosen.importFile(file.url, subfolder: subfolder)
          default: throw PhotoInbox.Failure.changed
          }
          switch result {
          case .copied: summary?.copied += 1
          case .duplicate: summary?.duplicates += 1
          }
        } catch {
          if Task.isCancelled {
            remaining.append(contentsOf: items[index...])
            break
          }
          remaining.append(item)
          summary?.failed += 1
          warning = (error as? PhotoInbox.Failure)?.localizedDescription
            ?? "Couldn’t add the selection. Check iCloud, your connection and folder access."
          if let failure = error as? PhotoInbox.Failure, failure == .format || failure == .tooLarge {
            continue
          }
          remaining.append(contentsOf: items.dropFirst(index + 1))
          break
        }
      }
      selected = remaining
      if (summary?.copied ?? 0) > 0 { await space.open(refresh: true) }
    }
  }
}
