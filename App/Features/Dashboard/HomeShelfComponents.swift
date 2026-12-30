import SwiftUI

#if DEBUG
  #Preview("Home — first album and empty history") {
    @Previewable @State var played = false
    NavigationStack {
      ScrollView {
        HomeShelfStack {
          VStack(alignment: .leading, spacing: 0) {
            HomeShelfHeading(section: .recent, loading: false, enabled: false, action: {})
            if played {
              HomeRecentGrid {
                RecentAlbumTileLabel(title: "The quiet hours") { AppColor.tint }
              }
            } else {
              EmptyRecentAlbums()
            }
          }
          HomeShelfHeading(section: .favorites, loading: false, enabled: false, action: {})
        }
      }
      .safeAreaInset(edge: .bottom) {
        Toggle("First album played", isOn: $played).tint(AppColor.switchOn).pagePadding()
      }
    }
  }
#endif

@MainActor final class HomeScrollPositions {
  var verticalOffset: CGFloat = 0
  var offsets: [HomeSection: CGFloat] = [:]
  var permitsColdReveal = true
  var lastFavoriteAddition: UUID?
  private var arrivalGroup: ContinuousClock.Instant?
  private var groupIndex = 0

  func delayForArrival() -> Double {
    let now = ContinuousClock.now
    if let arrivalGroup, now - arrivalGroup <= .milliseconds(45) {
      groupIndex = min(2, groupIndex + 1)
    } else {
      arrivalGroup = now
      groupIndex = 0
    }
    return Double(groupIndex) * 0.045
  }
}

extension EnvironmentValues {
  @Entry var homeReselection = 0
}

struct HomeScroll: ViewModifier {
  var positions: HomeScrollPositions?
  var isCurrent: () -> Bool = { true }
  @Environment(\.homeReselection) private var reselection
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var position = ScrollPosition()

  func body(content: Content) -> some View {
    content.scrollPosition($position)
      .onAppear {
        if let offset = positions?.verticalOffset, offset > 0 { position.scrollTo(y: offset) }
      }
      .onChange(of: reselection) {
        positions?.verticalOffset = 0
        withAnimation(reduceMotion ? nil : AppMotion.reveal) { position.scrollTo(edge: .top) }
      }
      .onScrollPhaseChange { old, new, change in
        guard let positions else { return }
        if new == .interacting { positions.permitsColdReveal = false }
        guard new == .idle, old != .tracking, isCurrent() else { return }
        let offset = change.geometry.contentOffset.y + change.geometry.contentInsets.top
        if offset.isFinite { positions.verticalOffset = max(0, offset) }
      }
  }
}

struct HomeShelfScroll: ViewModifier {
  let positions: HomeScrollPositions
  let section: HomeSection
  let isCurrent: () -> Bool
  var favoriteAddition: UUID?
  let refresh: () async -> Bool
  @State private var position = ScrollPosition()
  @State private var pull = ShelfPull.idle
  @Environment(\.layoutDirection) private var direction
  @Environment(\.selectionHapticsEnabled) private var haptics

  private func distance(_ bounds: ScrollGeometry) -> ShelfPull.Distance {
    let leading = bounds.contentOffset.x + bounds.contentInsets.leading
    let extent = max(0, bounds.contentSize.width + bounds.contentInsets.leading
      + bounds.contentInsets.trailing - bounds.containerSize.width)
    return .init(direction == .rightToLeft ? -leading : leading - extent)
  }

  func body(content: Content) -> some View {
    content.scrollPosition($position)
      .onChange(of: favoriteAddition, initial: true) {
        if let favoriteAddition, positions.lastFavoriteAddition != favoriteAddition {
          positions.lastFavoriteAddition = favoriteAddition
          positions.offsets[.favorites] = 0
          position.scrollTo(x: 0)
        }
      }
      .onAppear {
        if let distance = positions.offsets[section], distance > 0,
          favoriteAddition == nil || positions.lastFavoriteAddition == favoriteAddition
        {
          position.scrollTo(x: distance)
        }
      }
      .onScrollPhaseChange { old, new, change in
        if new == .interacting {
          positions.permitsColdReveal = false
          pull.begin()
          pull.drag(distance(change.geometry))
        } else if old == .interacting {
          pull.drag(distance(change.geometry))
          pull.release()
        }
        if new == .idle { pull.settle() }
        guard new == .idle, old != .tracking, isCurrent() else { return }
        let distance = change.geometry.contentOffset.x + change.geometry.contentInsets.leading
        if distance.isFinite { positions.offsets[section] = max(0, distance) }
      }
      .onScrollGeometryChange(for: ShelfPull.Distance.self) { geometry in
        distance(geometry)
      } action: { _, value in
        pull.drag(value)
      }
      .overlay(alignment: .trailing) { ShelfPullHint(state: pull) }
      .sensoryFeedback(.selection, trigger: pull) { old, next in
        haptics && next == .armed && old != .armed
      }
      .accessibilityValue(pullHint)
      .task(id: pull == .refreshing) {
        guard pull == .refreshing else { return }
        let completed = await refresh()
        guard !Task.isCancelled else { return }
        pull = completed ? .refreshed : .idle
      }
      .onDisappear { pull = .idle }
  }

  private var pullHint: LocalizedStringKey {
    switch pull {
    case .armed: "Release to refresh"
    case .settling, .refreshing: "Refreshing"
    case .refreshed: "Refreshed"
    default: ""
    }
  }
}

struct ShelfPullHint: View {
  let state: ShelfPull
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    let visible = state != .idle && state != .tracking
    let complete = state == .refreshed
    Image(systemName: complete ? "checkmark" : "arrow.clockwise")
      .font(AppType.section)
      .contentTransition(.identity)
      .rotationEffect(.degrees(!reduceMotion && state == .pulling ? -75 : 0))
      .frame(width: AppSize.control, height: AppSize.control)
      .background(.regularMaterial, in: .circle)
      .opacity(visible && !complete ? (state == .pulling ? 0.55 : 1) : 0)
      .padding(.trailing, AppSpacing.compact)
      .animation(complete ? AppMotion.feedback.delay(AppMotion.refreshDelay) : AppMotion.feedback, value: state)
      .allowsHitTesting(false).accessibilityHidden(true)
  }
}

private struct HomeTileStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .environment(\.homeTilePressed, configuration.isPressed)
      .hoverEffect(.highlight)
  }
}

struct HomeTile<Artwork: View>: View {
  let title: String
  let subtitle: String?
  let actionLabel: String
  let action: () -> Void
  @ViewBuilder let artwork: () -> Artwork

  var body: some View {
    Button(action: action) {
      HomeTileLabel(title: title, subtitle: subtitle, artwork: artwork)
    }.buttonStyle(HomeTileStyle()).accessibilityLabel(actionLabel)
      .accessibilityValue(subtitle ?? "")
  }
}

struct HomeTileLabel<Artwork: View>: View {
  let title: String
  let subtitle: String?
  var context: MusicTextContext = .browsing
  @ViewBuilder let artwork: () -> Artwork

  var body: some View {
    VStack(alignment: .leading, spacing: AppSpacing.compact) {
      artwork().fixedSize(horizontal: false, vertical: true).accessibilityHidden(true)
      if let subtitle {
        AlbumCardLabels(title: title, artist: subtitle, context: context)
      } else {
        Text(title).font(AppType.control).lineLimit(1, reservesSpace: true)
          .frame(maxWidth: .infinity, alignment: .leading)
      }
    }.contentShape(.rect)
  }
}

struct HomeShelfStack<Content: View>: View {
  @ViewBuilder let content: () -> Content

  var body: some View {
    VStack(alignment: .leading, spacing: AppSpacing.compact, content: content)
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.top, AppSpacing.detail)
      .padding(.bottom, AppSpacing.block)
  }
}

struct HomeRecentGrid<Tiles: View>: View {
  @Environment(\.dynamicTypeSize) private var typeSize
  @ViewBuilder let tiles: () -> Tiles
  var body: some View {
    LazyVGrid(
      columns: Array(
        repeating: GridItem(.flexible(), spacing: AppSpacing.compact), count: typeSize.isAccessibilitySize ? 1 : 2),
      alignment: .leading, spacing: AppSpacing.compact, content: tiles
    )
    .pagePadding()
  }
}

struct HomeSectionTitle: View {
  let title: String
  var hasSubtitle = false

  var body: some View {
    Text(title).font(AppType.identity)
      .multilineTextAlignment(.leading)
      .fixedSize(horizontal: false, vertical: true)
      .padding(.top, hasSubtitle ? AppSpacing.group : AppSpacing.compact)
      .padding(.bottom, hasSubtitle ? 0 : AppSpacing.compact)
      .frame(minWidth: AppSize.target, minHeight: AppSize.target, alignment: .bottomLeading)
      .contentShape(.rect)
      .accessibilityAddTraits(.isHeader)
  }
}

struct HomeSectionSubtitle: View {
  let text: String

  var body: some View {
    Text(text).font(AppType.notice).foregroundStyle(AppColor.supporting)
      .contentShape(.rect)
      .gesture(TapGesture())
      .padding(.top, AppSpacing.detail)
  }
}

struct HomeShelfHeading: View {
  let section: HomeSection
  let loading: Bool
  let enabled: Bool
  var refreshError: String?
  var refresh: (() -> Void)?
  let action: () -> Void

  @ViewBuilder private var refreshButton: some View {
    if let refresh, !loading, enabled {
      Button("Refresh " + section.title, systemImage: "arrow.clockwise", action: refresh)
    }
  }

  var body: some View {
    HStack(spacing: AppSpacing.compact) {
      Button(action: action) {
        HomeSectionTitle(title: section.title)
      }
      .buttonStyle(.plain).disabled(!enabled)
      .contextMenu { refreshButton }
      .accessibilityLabel(section == .favorites ? "View all favorites" : section.title)
      .accessibilityHint("Opens Library")
      .accessibilityIdentifier("home-heading-" + section.rawValue)
      .accessibilityValue(loading ? "Loading" : "")
      .accessibilityActions { refreshButton }
      Spacer(minLength: 0)
      if let refreshError, let refresh, enabled {
        Button(action: refresh) {
          Label("Retry", systemImage: "arrow.clockwise")
            .font(AppType.notice).frame(minWidth: AppSize.target, minHeight: AppSize.target)
        }
        .fixedSize().accessibilityHint(Text(refreshError))
      }
    }
    .pagePadding()
  }
}

struct HomeShelfNote: View {
  let text: String

  var body: some View {
    Text(text).font(AppType.notice).foregroundStyle(AppColor.supporting)
      .fixedSize(horizontal: false, vertical: true).pagePadding()
  }
}

struct EmptyRecentAlbums: View {
  static let message = "Albums you play on this \(LocalPlaybackDevice.model) appear here."
  @ScaledMetric(relativeTo: .subheadline) private var height = AppSize.recentAlbumCover

  var body: some View {
    HomeShelfNote(text: Self.message)
      .frame(minHeight: height, alignment: .topLeading)
  }
}

struct HomeShelfSkeleton: View {
  let section: HomeSection
  var recentCount = RecentAlbumPhase.homeLimit

  var body: some View {
    if section == .recent && recentCount == 0 {
      EmptyRecentAlbums().redacted(reason: .placeholder)
    } else if section == .recent {
      HomeRecentGrid {
        ForEach(0..<recentCount, id: \.self) { _ in
          RecentAlbumTileLabel(title: "", placeholder: true) { Skeleton(radius: 0) }
        }
      }.accessibilityHidden(true)
    } else if section == .favorites || section == .discover {
      AlbumShelfSkeleton().accessibilityHidden(true)
    } else {
      CardShelf {
        ForEach(0..<3) { _ in
          HomeTileLabel(
            title: "Collection", subtitle: section == .playlists ? "Songs" : nil, context: .inactive
          ) {
            if section == .artists {
              Skeleton(radius: 100).aspectRatio(1, contentMode: .fit)
            } else {
              CollectionSleeves(count: 3) { _ in Skeleton(radius: AppRadius.artwork) }
            }
          }
          .redacted(reason: .placeholder)
          .frame(width: AppSize.musicShelfItem, alignment: .leading)
        }
      }.accessibilityHidden(true)
    }
  }
}

struct HomeShelfArrival<Placeholder: View, Contents: View>: View {
  let waiting: Bool
  let populated: Bool
  let positions: HomeScrollPositions
  @ViewBuilder let placeholder: () -> Placeholder
  @ViewBuilder let contents: () -> Contents
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var revealed: Bool

  init(
    waiting: Bool, populated: Bool, positions: HomeScrollPositions,
    @ViewBuilder placeholder: @escaping () -> Placeholder,
    @ViewBuilder contents: @escaping () -> Contents
  ) {
    self.waiting = waiting
    self.populated = populated
    self.positions = positions
    self.placeholder = placeholder
    self.contents = contents
    _revealed = State(initialValue: !waiting)
  }

  var body: some View {
    let blend = !reduceMotion && populated && positions.permitsColdReveal && !revealed
    ZStack(alignment: .topLeading) {
      if !waiting {
        contents().opacity(blend ? 0.16 : 1)
      }
      if waiting || blend {
        placeholder().allowsHitTesting(false).accessibilityHidden(true).transition(.opacity)
      }
    }.onChange(of: waiting) { wasWaiting, isWaiting in
      guard wasWaiting, !isWaiting, !revealed else { return }
      if blend {
        withAnimation(AppMotion.reveal.delay(positions.delayForArrival())) {
          revealed = true
        }
      } else {
        revealed = true
      }
    }
  }
}

struct HomeCollectionArt: View {
  let store: PlayerStore
  let origin: PlaybackOrigin?
  let covers: [MusicItem]
  let fallbackTitle: String

  private struct Request: Equatable {
    let origin: PlaybackOrigin?
    let covers: [MusicItem]
  }
  @State private var displayed: [ArtworkCache.Display] = []

  private struct Photos {
    var images: [Data] = []
    mutating func add(_ data: Data?) -> Bool {
      if let data, !images.contains(data) { images.append(data) }
      return images.count == 3
    }
  }
  private var available: [Data] {
    guard let origin else { return [] }
    var photos = Photos()
    for item in covers {
      if photos.add(store.cover(item, origin: origin)) { break }
    }
    return photos.images
  }

  var body: some View {
    let images = available
    CollectionSleeves(count: images.count) { index in
      CoverArt(
        data: images.indices.contains(index) ? images[index] : nil,
        demo: false, fallbackTitle: fallbackTitle)
    }.task(id: Request(origin: origin, covers: covers)) {
      guard let origin else { displayed = []; return }
      var photos = Photos()
      var loaded: [ArtworkCache.Display] = []
      for item in covers {
        guard !Task.isCancelled else { return }
        guard let cover = await store.displayCover(item, origin: origin) else { continue }
        let count = photos.images.count
        let full = photos.add(cover.data)
        if cover.data == nil || count != photos.images.count { loaded.append(cover) }
        if full { break }
      }
      if !Task.isCancelled { displayed = loaded }
    }.onDisappear { displayed = [] }
  }
}

struct HomeLayoutEditor: View {
  let browser: MusicBrowser
  let scope: UUID
  var body: some View {
    let layout = browser.homeLayout
    List {
      Section {
        ForEach(layout.order) { section in
          let visible = !layout.hidden.contains(section)
          HStack(spacing: AppSpacing.detail) {
            Button {
              change { $0.setVisible(!visible, section: section) }
            } label: {
              Image(systemName: visible ? "eye" : "eye.slash")
                .foregroundStyle(visible ? AppColor.tint : AppColor.supporting)
                .frame(width: AppSize.target, height: AppSize.target).contentShape(.rect)
            }.buttonStyle(.borderless).accessibilityLabel(
              (visible ? "Hide " : "Show ") + section.title)
            ReorderMenu {
              Button("Move earlier", systemImage: "arrow.up") { move(section, by: -1) }
                .disabled(section == layout.order.first)
              Button("Move later", systemImage: "arrow.down") { move(section, by: 1) }
                .disabled(section == layout.order.last)
            } label: {
              Text(section.title).font(AppType.primary)
                .foregroundStyle(visible ? AppColor.foreground : AppColor.supporting)
            }.accessibilityLabel("Move " + section.title)
          }
          .listRowInsets(EdgeInsets(top: 0, leading: AppSpacing.detail, bottom: 0, trailing: AppSpacing.block))
          .accessibilityIdentifier("edit-home-" + section.rawValue)
        }
        .onMove { source, destination in change { $0.move(from: source, to: destination) } }
      }.themeRow()
      Button("Restore default layout") { browser.setHomeLayout(HomeLayout(), scope: scope) }
        .disabled(layout == HomeLayout()).themeRow()
    }
    .modifier(MusicFormSurface())
    .environment(\.editMode, .constant(.active))
    .navigationTitle("Customize Home").pageHeader()
  }

  private func move(_ section: HomeSection, by delta: Int) {
    guard let index = browser.homeLayout.order.firstIndex(of: section),
      browser.homeLayout.order.indices.contains(index + delta)
    else { return }
    change { $0.move(from: IndexSet(integer: index), to: delta < 0 ? index - 1 : index + 2) }
  }
  private func change(_ update: (inout HomeLayout) -> Void) {
    var layout = browser.homeLayout
    update(&layout)
    browser.setHomeLayout(layout, scope: scope)
  }
}

#if DEBUG
  #Preview("Customize Home — album pair without Hidden gems") {
    @Previewable @State var browser = MusicBrowser(
      service: FixtureCatalog(source: URL(fileURLWithPath: "/invented"), singleLibrary: true))
    SettingsDetailSheet { HomeLayoutEditor(browser: browser, scope: browser.scope) }
      .task {
        await browser.start()
        var layout = HomeLayout()
        layout.setVisible(false, section: .gems)
        browser.setHomeLayout(layout, scope: browser.scope)
      }
  }

  #Preview("Customize Home — large text and RTL") {
    @Previewable @State var browser = MusicBrowser(
      service: FixtureCatalog(
        source: Bundle.main.resourceURL!.appendingPathComponent("Fixtures/tone.wav"),
        singleLibrary: true))
    SettingsDetailSheet { HomeLayoutEditor(browser: browser, scope: browser.scope) }
      .environment(\.dynamicTypeSize, .accessibility2)
      .environment(\.layoutDirection, .rightToLeft)
      .task { await browser.start() }
  }
#endif
