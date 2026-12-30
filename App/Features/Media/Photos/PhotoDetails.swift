import SwiftUI

struct PhotoDetails: View {
  let item: LibraryMedia
  let session: PhotoSession
  let hide: () -> Void
  @State private var atTop = true

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: AppSpacing.block) {
        HStack {
          VStack(alignment: .leading, spacing: AppSpacing.detail) {
            Text(item.title).font(AppType.identity).accessibilityAddTraits(.isHeader)
            if let date = item.photoInfo?.date {
              Text(date.formatted(date: .long, time: .shortened)).foregroundStyle(.secondary)
            } else if let year = item.year {
              Text(String(year)).foregroundStyle(.secondary)
            }
          }
          Spacer()
          Button(action: hide) {
            Label("Hide information", systemImage: AppSymbol.close)
              .labelStyle(.iconOnly).frame(width: AppSize.target, height: AppSize.target).contentShape(.circle)
          }.buttonStyle(.plain).controlGlass(in: .circle, interactive: true)
        }
        PhotoFolderButton(item: item, space: session.space, source: session.browser)
          .buttonStyle(.bordered).controlSize(.large)
        let info = item.photoInfo
        VStack(alignment: .leading, spacing: AppSpacing.group) {
          if let camera = info?.camera {
            Label(camera, systemImage: "camera").font(AppType.section)
          }
          if let format = item.format {
            LabeledContent("Format", value: format.uppercased())
          }
          if let width = info?.width, let height = info?.height {
            let size = "\(width) × \(height)"
            LabeledContent("Dimensions", value: size)
              .accessibilityElement(children: .ignore)
              .accessibilityLabel("Dimensions")
              .accessibilityValue("\(size) pixels")
          }
          if let bytes = info?.byteCount {
            LabeledContent("File size", value: bytes.formatted(.byteCount(style: .file)))
          }
          if let library = session.space.libraries.first(where: { $0.id == item.libraryID }) {
            LabeledContent("Library", value: library.title)
          }
          let settings = cameraSettings
          if !settings.isEmpty {
            Divider()
            Text(settings.joined(separator: "   ·   ")).font(AppType.primary.monospacedDigit())
          }
        }
        .padding(AppSpacing.block).frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary, in: .rect(cornerRadius: AppRadius.feature))
      }
      .padding(AppSpacing.roomy).padding(.bottom, AppSize.target)
    }
    .scrollBounceBehavior(.basedOnSize)
    .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y <= -$0.contentInsets.top }
      action: { _, value in atTop = value }
    .simultaneousGesture(
      DragGesture().onEnded { gesture in
        if atTop, gesture.translation.height > 60,
          gesture.translation.height > abs(gesture.translation.width) { hide() }
      })
    .background(.black)
    .accessibilityIdentifier("photo-details")
  }

  private var cameraSettings: [String] {
    guard let info = item.photoInfo else { return [] }
    var values: [String] = []
    if let iso = info.iso { values.append("ISO \(iso)") }
    if let focal = info.focalLength { values.append("\(focal.formatted()) mm") }
    if let aperture = info.aperture { values.append("ƒ/\(aperture.formatted())") }
    if let exposure = info.exposureTime, exposure > 0 {
      values.append(exposure < 1
        ? "1/\((1 / exposure).rounded().formatted()) s" : "\(exposure.formatted()) s")
    }
    return values
  }
}
