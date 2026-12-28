import SwiftUI
import UIKit

struct CoverArt: View {
  @State private var current = CurrentImage()
  let data: Data?
  let demo: Bool
  let fallbackTitle: String?
  let cornerRadius: CGFloat
  init(
    data: Data?, demo: Bool, fallbackTitle: String? = nil,
    cornerRadius: CGFloat = AppRadius.artwork
  ) {
    self.data = data
    self.demo = demo
    self.fallbackTitle = fallbackTitle
    self.cornerRadius = cornerRadius
  }
  #if DEBUG
    struct RenderMeasurement {
      let runID: UUID
      var bodies = 0
      var images = 0
      var constructorMilliseconds = 0.0
    }
    private var measuresPlayerSurface = false
    func measuredPlayerArtwork() -> Self {
      var copy = self
      copy.measuresPlayerSurface = true
      return copy
    }
    @MainActor private static var renderMeasurement: RenderMeasurement?
    @MainActor static func beginMeasurement(_ runID: UUID) {
      renderMeasurement = RenderMeasurement(runID: runID)
    }
    @MainActor static func measurement(_ runID: UUID) -> RenderMeasurement? {
      renderMeasurement.flatMap { $0.runID == runID ? $0 : nil }
    }
    @MainActor static func endMeasurement(_ runID: UUID) {
      if renderMeasurement?.runID == runID { renderMeasurement = nil }
    }
    @MainActor private static func countBody(measured: Bool) {
      guard measured else { return }
      if let count = renderMeasurement?.bodies, count < 10_000 {
        renderMeasurement?.bodies = count + 1
      }
    }
  #endif

  @MainActor private final class CurrentImage {
    private var source: Data?
    private var image: UIImage?

    func clear() {
      image = nil
      source = nil
    }

    func resolve(_ data: Data?, make: (Data) -> UIImage?) -> UIImage? {
      if data == source, let image { return image }
      let result = data.flatMap(make)
      source = data
      image = result
      return result
    }
  }

  @MainActor private func image(_ data: Data) -> UIImage? {
    #if DEBUG
      let run = measuresPlayerSurface ? Self.renderMeasurement?.runID : nil
      let start = run == nil ? 0 : ProcessInfo.processInfo.systemUptime
    #endif
    let image = UIImage(data: data)
    #if DEBUG
      if let run, Self.renderMeasurement?.runID == run,
        let count = Self.renderMeasurement?.images, count < 10_000
      {
        Self.renderMeasurement?.images = count + 1
        let elapsed = max(0, (ProcessInfo.processInfo.systemUptime - start) * 1_000)
        let prior = Self.renderMeasurement?.constructorMilliseconds ?? 0
        Self.renderMeasurement?.constructorMilliseconds = min(60_000, prior + elapsed)
      }
    #endif
    return image
  }
  var body: some View {
    #if DEBUG
      let _ = Self.countBody(measured: measuresPlayerSurface)
    #endif
    let resolved = current.resolve(data, make: image)
    Rectangle().fill(.quaternary).aspectRatio(1, contentMode: .fit).overlay {
      ZStack {
        if let resolved {
          Image(uiImage: resolved).resizable().scaledToFill()
        } else if demo {
          GeometryReader { proxy in
            ZStack {
              Color(red: 0.14, green: 0.23, blue: 0.34)
              Circle().fill(Color(red: 0.88, green: 0.82, blue: 0.68)).frame(
                width: proxy.size.width * 0.27
              ).offset(x: proxy.size.width * 0.15, y: -proxy.size.height * 0.16)
              Ellipse().fill(Color(red: 0.32, green: 0.46, blue: 0.53)).frame(
                width: proxy.size.width * 1.8, height: proxy.size.height * 0.8
              ).offset(x: -proxy.size.width * 0.2, y: proxy.size.height * 0.3)
              Ellipse().fill(Color(red: 0.19, green: 0.33, blue: 0.40)).frame(
                width: proxy.size.width * 1.8, height: proxy.size.height * 0.7
              ).offset(x: proxy.size.width * 0.3, y: proxy.size.height * 0.52)
            }
          }
        } else {
          Rectangle().fill(AppColor.placeholder)
          if let initial = fallbackTitle?.trimmingCharacters(in: .whitespacesAndNewlines).first {
            Text(String(initial)).font(.title.weight(.medium)).foregroundStyle(.secondary)
          } else {
            Image(systemName: "music.note").font(.largeTitle).foregroundStyle(.secondary)
          }
        }
      }
    }.clipShape(.rect(cornerRadius: cornerRadius)).contentShape(.rect)
      .accessibilityElement(children: .ignore)
      .accessibilityLabel("Album artwork")
      .accessibilityValue(data == nil ? "placeholder" : "loaded")
      .accessibilityIdentifier("cover-art")
      .accessibilityHidden(!exposeFixtureGeometry)
      .onDisappear(perform: current.clear)
  }
  private var exposeFixtureGeometry: Bool {
    #if DEBUG
      ProcessInfo.processInfo.arguments.contains("--art-layout")
    #else
      false
    #endif
  }
}

struct ArtworkToneGradient: View {
  let tone: ArtworkTone?
  var startPoint: UnitPoint = .top
  var strength: Double = 1
  @Environment(\.colorScheme) private var scheme
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
  var body: some View {
    let color = tone.map { Color(red: $0.red, green: $0.green, blue: $0.blue) } ?? AppColor.canvas
    Group {
      if reduceTransparency {
        AppColor.canvas
      } else {
        LinearGradient(
          colors: [color.opacity((scheme == .dark ? 0.38 : 0.18) * strength), .clear],
          startPoint: startPoint, endPoint: .bottom)
      }
    }.allowsHitTesting(false).accessibilityHidden(true)
  }
}
