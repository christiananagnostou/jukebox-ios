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
          "Add \(mode.title.lowercased()) to this library in Jellyfin, then refresh here."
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
      case .empty: ("Refresh library", "arrow.clockwise")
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
  @ScaledMetric(relativeTo: .largeTitle) private var heading: CGFloat = 36
  @Environment(\.browseHeader) private var header
  @Environment(\.dynamicTypeSize) private var type
  @Environment(\.horizontalSizeClass) private var size
  @Environment(\.layoutDirection) private var direction
  @Environment(\.accessibilityReduceTransparency) private var opaque
  @Environment(\.colorSchemeContrast) private var contrast

  init(_ reason: Reason, mode: MediaMode, action: (() -> Void)? = nil) {
    self.reason = reason
    self.mode = mode
    self.action = action
  }

  private var messageInset: CGFloat {
    if type.isAccessibilitySize { return 0 }
    return reason == .empty ? AppSpacing.compact : AppSpacing.roomy
  }

  private var hasImport: Bool {
    if case .photos? = header?.trailing { return true }
    return header == nil && mode == .collection(.photos)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      if reason == .hidden || reason == .empty {
        let add = reason == .empty && hasImport
        let trailing = reason == .hidden || add
        HStack(spacing: 0) {
          if trailing { Spacer() }
          let label = if add { "Add photos" } else if trailing { "Choose shelves" } else { "Settings" }
          hint(label, trailing: trailing).padding(.trailing, add ? AppSize.target + AppSpacing.compact : 0)
        }
        .accessibilityHidden(true)
      }
      VStack(alignment: .leading, spacing: AppSpacing.edge) {
        Label(reason == .offline ? "On this device" : mode.title,
          systemImage: reason == .offline ? AppSymbol.downloads : mode.symbol)
          .font(.callout.weight(.semibold)).foregroundStyle(AppColor.tint)
        Text(reason.title(mode)).font(.system(size: heading, weight: .bold).leading(.tight)).tracking(-1.5)
          .accessibilityAddTraits(.isHeader)
        Text(reason.detail(mode)).font(.callout).frame(maxWidth: 294, alignment: .leading)
          .foregroundStyle(AppColor.supporting).lineSpacing(3)
        if let action {
          let label = reason.label
          Button(action: action) {
            Label(label.title, systemImage: label.symbol)
              .font(AppType.primary.weight(.semibold)).foregroundStyle(AppColor.onTint)
              .padding(.horizontal, AppSpacing.roomy)
              .frame(minHeight: AppSize.target + AppSpacing.detail)
              .background(AppColor.tint, in: .capsule).contentShape(.capsule)
          }.buttonStyle(.plain).accessibilityLabel(label.title)
            .padding(.top, AppSpacing.compact)
        }
      }
      .fixedSize(horizontal: false, vertical: true)
      .frame(maxWidth: 333, alignment: .leading)
      .padding(.horizontal, AppSpacing.block)
      .padding(.bottom, messageInset)
      .frame(minHeight: reason == .offline ? 420 : 524, alignment: .leading)
      if reason == .empty, size == .compact, !type.isAccessibilitySize, header?.showsTabHints != false {
        ViewThatFits(in: .horizontal) {
          tabHints
          Color.clear.frame(height: 0)
        }
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading).pagePadding()
    .background {
      if !opaque, contrast == .standard, reason == .empty || reason == .hidden {
        let empty = reason == .empty
        EllipticalGradient(
          colors: [empty ? AppColor.homeGuideWash : AppColor.highlight, .clear],
          center: empty ? UnitPoint(x: 0.8, y: 0.42) : UnitPoint(x: 0, y: 0.34),
          startRadiusFraction: 0, endRadiusFraction: 0.55)
          .allowsHitTesting(false)
      }
    }
  }

  private var tabHints: some View {
    let targets: [(String, CGFloat)] = [("Home", 0), ("Search", 0), ("Browse", 16), ("Switch media", 30)]
    return HStack(spacing: 0) {
      ForEach(targets, id: \.0) { title, bend in
        VStack(spacing: AppSpacing.inset) {
          Text(title).font(AppType.notice.weight(.medium)).fixedSize()
          guideLine(bend: bend)
        }
        .frame(maxWidth: .infinity)
      }
    }.foregroundStyle(AppColor.supporting).accessibilityHidden(true)
  }

  private func guideLine(bend: CGFloat) -> some View {
    Path { path in
      path.move(to: .zero)
      path.addQuadCurve(to: CGPoint(x: bend, y: 45), control: CGPoint(x: bend, y: 9))
      path.move(to: CGPoint(x: bend - 5, y: 38))
      path.addLine(to: CGPoint(x: bend, y: 45))
      path.addLine(to: CGPoint(x: bend + 5, y: 38))
    }
    .stroke(style: StrokeStyle(lineWidth: 1.45, lineCap: .round, lineJoin: .round))
    .frame(width: 1, height: 46)
    .scaleEffect(x: direction == .rightToLeft ? -1 : 1)
  }

  private func hint(_ label: String, trailing: Bool) -> some View {
    HStack(alignment: .bottom, spacing: AppSpacing.group) {
      if trailing { Text(label) }
      Path { path in
        path.move(to: CGPoint(x: 64, y: 42))
        path.addQuadCurve(to: CGPoint(x: 24, y: 4), control: CGPoint(x: 24, y: 40))
        path.move(to: CGPoint(x: 18, y: 13))
        path.addLine(to: CGPoint(x: 24, y: 4))
        path.addLine(to: CGPoint(x: 31, y: 12))
      }
      .stroke(style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
      .frame(width: 64, height: AppSize.target)
      .scaleEffect(x: trailing != (direction == .rightToLeft) ? -1 : 1)
      if !trailing { Text(label) }
    }
    .font(AppType.notice.weight(.medium))
    .foregroundStyle(AppColor.supporting)
    .padding(.bottom, AppSpacing.block)
    .offset(y: -AppSpacing.compact)
  }
}
