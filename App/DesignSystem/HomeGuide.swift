import SwiftUI

#if DEBUG
  #Preview("Home — empty library and navigation hints") {
    HomeGuide(.empty, mode: .collection(.photos)) {}
      .frame(maxHeight: .infinity).themeCanvas()
  }
  #Preview("Offline — no downloads, large text and RTL") {
    ScrollView { HomeGuide(.offline, mode: .music) }.themeCanvas()
      .environment(\.dynamicTypeSize, .accessibility2).environment(\.layoutDirection, .rightToLeft)
  }
#endif

struct HomeGuide: View {
  enum Reason: Equatable {
    case empty, hidden, sparse, unavailable, offline
    case libraryChanged(String?)

    func title(_ mode: MediaMode) -> String {
      switch self {
      case .empty: "Your \(mode.title.lowercased()) will appear here"
      case .hidden: "Your shelves are hidden"
      case .sparse: "Choose a starting point"
      case .unavailable: "No \(mode.title.lowercased()) library"
      case .libraryChanged: "Library changed"
      case .offline: "You’re still signed in"
      }
    }

    func detail(_ mode: MediaMode) -> String {
      switch self {
      case .empty:
        if mode == .collection(.photos) {
          "Add pictures to a folder Jellyfin scans. Once the scan finishes, come back and refresh."
        } else {
          "Add \(mode.title.lowercased()) to this library in Jellyfin, then refresh."
        }
      case .hidden: "Your library is still here. Use Customize Home to bring a shelf back whenever you like."
      case .sparse: "Your visible shelves have no matches. Explore your library or change what appears here."
      case .unavailable: "This account has no matching library on Jellyfin. Switch collections or check access with your server administrator."
      case .libraryChanged(let selected):
        if let selected { "Go back to browse \(selected)." }
        else { "This library is no longer available. Go back to choose another collection." }
      case .offline: "There’s nothing saved on this device. When the server is back, download music, books or audiobooks for next time."
      }
    }

    var label: (title: String, symbol: String) {
      switch self {
      case .empty: ("Refresh", "arrow.clockwise")
      case .hidden: ("Choose shelves", "slider.horizontal.3")
      case .sparse: ("Browse library", "square.grid.2x2")
      case .unavailable, .libraryChanged: ("Choose a collection", "square.stack")
      case .offline: ("Reconnect", "arrow.clockwise")
      }
    }
  }

  let reason: Reason
  let mode: MediaMode
  let action: (() -> Void)?
  @Environment(\.dynamicTypeSize) private var type
  @Environment(\.horizontalSizeClass) private var size
  @Environment(\.layoutDirection) private var direction

  init(_ reason: Reason, mode: MediaMode, action: (() -> Void)? = nil) {
    self.reason = reason
    self.mode = mode
    self.action = action
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      if reason == .hidden || reason == .empty {
        let add = reason == .empty && mode == .collection(.photos)
        let trailing = reason == .hidden || add
        HStack(spacing: 0) {
          if trailing { Spacer() }
          let label = add ? "Add photos" : trailing ? "Choose shelves" : "Settings"
          hint(label, trailing: trailing).padding(.trailing, add ? AppSize.target + AppSpacing.compact : 0)
        }
        .accessibilityHidden(true)
      }
      VStack(alignment: .leading, spacing: AppSpacing.group) {
        Label(reason == .offline ? "On this device" : mode.title,
          systemImage: reason == .offline ? AppSymbol.downloads : mode.symbol)
          .font(AppType.control).foregroundStyle(AppColor.tint)
        Text(reason.title(mode)).font(.largeTitle.weight(.semibold)).tracking(-1.1)
          .accessibilityAddTraits(.isHeader)
        Text(reason.detail(mode)).font(AppType.primary)
          .foregroundStyle(AppColor.supporting).lineSpacing(2)
        if let action {
          let label = reason.label
          Button(action: action) {
            Label(label.title, systemImage: label.symbol)
              .font(AppType.section).frame(minHeight: AppSize.target)
              .padding(.horizontal, AppSpacing.edge)
              .background(AppColor.highlight, in: .capsule).contentShape(.capsule)
          }.accessibilityLabel(label.title)
        }
      }
      .fixedSize(horizontal: false, vertical: true)
      .frame(maxWidth: 330, alignment: .leading)
      .padding(.horizontal, AppSpacing.block)
      .frame(minHeight: reason == .offline ? 420 : 468, alignment: .leading)
      if reason == .empty && size == .compact && !type.isAccessibilitySize {
        HStack(spacing: 0) {
          ForEach(["Home", "Search", "Browse", "Switch media"], id: \.self) { title in
            VStack(spacing: AppSpacing.inset) {
              Text(title).font(.caption.weight(.medium))
              Image(systemName: "arrow.down").font(.body)
            }
            .frame(maxWidth: .infinity)
          }
        }.foregroundStyle(AppColor.supporting).accessibilityHidden(true)
      }
    }.frame(maxWidth: .infinity, alignment: .leading).pagePadding()
  }

  private func hint(_ label: String, trailing: Bool) -> some View {
    HStack(spacing: AppSpacing.detail) {
      if trailing { Text(label) }
      Path { path in
        path.move(to: CGPoint(x: 56, y: 42))
        path.addQuadCurve(to: CGPoint(x: 16, y: 4), control: CGPoint(x: 16, y: 38))
        path.move(to: CGPoint(x: 10, y: 13))
        path.addLine(to: CGPoint(x: 16, y: 4))
        path.addLine(to: CGPoint(x: 23, y: 12))
      }
      .stroke(style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
      .frame(width: 56, height: AppSize.target)
      .scaleEffect(x: trailing != (direction == .rightToLeft) ? -1 : 1)
      if !trailing { Text(label) }
    }
    .font(AppType.notice.weight(.medium))
    .foregroundStyle(AppColor.supporting)
    .frame(minHeight: 74)
  }
}
