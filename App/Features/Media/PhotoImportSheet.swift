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

struct PhotoImportSheet: View {
  let space: MediaSpace
  @Environment(\.dismiss) private var dismiss
  @State private var destination: PickedFolder?
  @State private var subfolder: String?
  @State private var pickingFolder = false
  @State private var naming = false
  @State private var folderName = ""
  @State private var selected: [PhotosPickerItem] = []
  @State private var operation: Task<Void, Never>?
  @State private var summary: Summary?
  @State private var warning: String?

  private struct Summary {
    let total: Int
    var copied = 0
    var duplicates = 0
    var failed = 0
    var processed: Int { copied + duplicates + failed }
    var stopped: Bool { processed < total }
  }

  var body: some View {
    NavigationStack {
      Form {
        Section {
          Button { pickingFolder = true } label: {
            HStack {
              Label(destination?.url.lastPathComponent ?? "Choose folder", systemImage: "folder")
                .lineLimit(2)
              Spacer()
              Image(systemName: "chevron.forward").font(.caption.bold()).foregroundStyle(.tertiary)
            }.contentShape(.rect)
          }.accessibilityIdentifier("photo-choose-folder")
          if let subfolder {
            LabeledContent("New folder", value: subfolder)
          } else if destination != nil {
            Button("New folder", systemImage: "folder.badge.plus") {
              folderName = ""
              naming = true
            }
          }
          if destination != nil {
            Button("Forget destination", systemImage: "xmark.circle") {
              changeDestination(nil)
            }.foregroundStyle(.secondary)
          }
        } header: {
          Text("Copy to")
        } footer: {
          if destination == nil {
            Text("Choose a folder Jellyfin watches. To connect a shared drive, open Files → Browse → … → Connect to Server.")
          } else {
            Text("Files copies here. Jellyfin shows new items after it scans this folder.")
          }
        }.disabled(operation != nil)

        Section {
          PhotosPicker(selection: $selected, selectionBehavior: .ordered,
            matching: .any(of: [.images, .videos]), preferredItemEncoding: .current) {
            Label(selected.isEmpty ? "Choose photos and videos" : "\(selected.count) selected",
              systemImage: "photo.on.rectangle.angled")
          }.accessibilityIdentifier("photo-choose-items")
            .disabled(operation != nil)
        } footer: {
          Text("Only the items you select are copied. They may include location data. Live Photos are saved as still images.")
        }

        if let summary {
          Section {
            if operation != nil {
              ProgressView(value: Double(summary.processed), total: Double(summary.total)) {
                Text("Copying \(min(summary.processed + 1, summary.total)) of \(summary.total)")
              }
              Button("Stop copying", role: .cancel) { operation?.cancel() }
            } else {
              Label(summary.stopped ? "Copying stopped" : "\(summary.copied) copied",
                systemImage: summary.stopped ? "pause.circle" : "checkmark.circle")
              if summary.duplicates > 0 { Text("\(summary.duplicates) already in this folder") }
              if summary.failed > 0 {
                Text("\(summary.failed) couldn’t be copied. Check iCloud, available space and folder access, then try again.")
              }
              if summary.copied > 0 {
                Text("Pull down to refresh Photos after Jellyfin scans the folder.")
                  .font(.footnote).foregroundStyle(.secondary)
              }
            }
          }
        }
        if let warning {
          Label(warning, systemImage: "exclamationmark.triangle")
            .font(.subheadline).accessibilityIdentifier("photo-import-error")
        }
      }
      .navigationTitle("Add photos").navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Close", systemImage: "xmark") { dismiss() }.disabled(operation != nil)
            .accessibilityIdentifier("photo-close")
        }
        ToolbarItem(placement: .confirmationAction) {
          Button("Copy") { copySelection() }
            .disabled(destination == nil || selected.isEmpty || operation != nil)
            .accessibilityIdentifier("photo-copy")
        }
      }
      .alert("New folder", isPresented: $naming) {
        TextField("Folder name", text: $folderName).autocorrectionDisabled()
        Button("Create") { createFolder() }.disabled(!PickedFolder.validName(folderName))
        Button("Cancel", role: .cancel) {}
      } message: {
        Text("Create a folder inside \(destination?.url.lastPathComponent ?? "the selected folder").")
      }
      .fileImporter(isPresented: $pickingFolder, allowedContentTypes: [.folder]) { result in
        do { changeDestination(PickedFolder(try result.get())) }
        catch { warning = "Couldn’t open this folder. Check its connection in Files." }
      }
    }
    .task { await restoreDestination() }
    .interactiveDismissDisabled(operation != nil)
    .onDisappear { operation?.cancel() }
  }

  private func restoreDestination() async {
    guard let access = space.access else { return }
    do {
      guard let saved = try await access.storage.photoDestination(access) else { return }
      let folder = try await PickedFolder.restore(saved)
      if destination == nil, !Task.isCancelled { destination = folder }
    } catch {
      warning = "Choose the destination folder again to restore access."
    }
  }

  private func changeDestination(_ folder: PickedFolder?) {
    destination = folder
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
    guard let destination else { return }
    warning = nil
    operation = Task {
      defer { operation = nil }
      do {
        subfolder = try await destination.makeFolder(named: folderName).lastPathComponent
      } catch {
        warning = "Couldn’t create this folder. Check write access or try a different name."
      }
    }
  }

  private func copySelection() {
    guard let destination, !selected.isEmpty, operation == nil else { return }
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
          let result = try await destination.importFile(file.url, subfolder: subfolder)
          withExtendedLifetime(file) {}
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
        }
      }
      selected = remaining
      if (summary?.copied ?? 0) > 0 { await space.open(refresh: true) }
    }
  }
}
