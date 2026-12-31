import SwiftUI

struct LibraryGenreGrid<Content: View>: View {
  var layout: CatalogLayout = .grid
  @ViewBuilder let content: () -> Content
  @Environment(\.dynamicTypeSize) private var type

  var body: some View {
    let minimum: CGFloat = type.isAccessibilitySize ? 194 : 144
    let column = GridItem(layout == .list ? .flexible() : .adaptive(minimum: minimum))
    LazyVGrid(columns: [column], content: content)
  }
}

struct LibraryGenreLabel: View {
  let title: String
  var search = false

  var body: some View {
    HStack {
      Text(title).font(AppType.control).multilineTextAlignment(.leading)
      Spacer()
      Image(systemName: search ? AppSymbol.search : AppSymbol.forward).font(AppSymbol.disclosure)
        .foregroundStyle(AppColor.supporting)
    }
    .padding(.horizontal, AppSpacing.group).frame(minHeight: AppSize.sheetTarget)
    .themePanel().contentShape(.rect)
  }
}

struct BrowseIdentity<Settings: View>: ToolbarContent {
  let title: String?
  @ViewBuilder let settings: Settings

  var body: some ToolbarContent {
    ToolbarItem(placement: .topBarLeading) {
      HStack(spacing: AppSpacing.group) {
        settings.pageIcon()
        if let title {
          Text(title).font(AppType.primary.weight(.semibold))
            .foregroundStyle(AppColor.foreground).lineLimit(1).fixedSize()
            .accessibilityAddTraits(.isHeader).accessibilityIdentifier("home-collection-title")
        }
      }
    }.sharedBackgroundVisibility(.hidden)
  }
}

struct LibraryControlRow<Content: View>: View {
  @ViewBuilder let content: Content

  var body: some View {
    HStack(spacing: AppSpacing.compact) { content }
      .pagePadding().padding(.top, AppSpacing.detail)
  }
}

struct LibraryCategoryTabs<Choice: Hashable>: View {
  let choices: [Choice]
  let selection: Choice
  let idPrefix: String
  var idSuffix: ((Choice) -> String)? = nil
  let title: (Choice) -> String
  let select: (Choice) -> Void
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var fullyVisible = Set<Choice>()
  @State private var activation = false

  var body: some View {
    ViewThatFits(in: .horizontal) {
      tabs.padding(.horizontal, AppSpacing.detail)
      scrolling
    }
    .fixedSize(horizontal: false, vertical: true)
    .frame(maxWidth: .infinity)
    .clipShape(.capsule)
    .controlGlass(in: .capsule)
    .selectionHaptic(trigger: activation)
  }

  private var scrolling: some View {
    ScrollViewReader { proxy in
      ScrollView(.horizontal) { tabs.scrollTargetLayout() }
        .contentMargins(.horizontal, AppSpacing.detail, for: .scrollContent)
        .scrollBounceBehavior(.basedOnSize, axes: [.horizontal, .vertical])
        .scrollIndicators(.hidden)
        .contentShape(.rect)
        .onScrollTargetVisibilityChange(idType: Choice.self, threshold: 0.99) {
          fullyVisible = Set($0)
        }
        .onChange(of: selection, initial: true) { prior, choice in
          guard !fullyVisible.contains(choice) else { return }
          withAnimation(reduceMotion || prior == choice ? nil : AppMotion.selection) {
            proxy.scrollTo(choice, anchor: .center)
          }
        }
    }
  }

  private var tabs: some View {
    HStack(spacing: 0) {
      ForEach(choices, id: \.self) { choice in tab(choice) }
    }
  }

  private func tab(_ choice: Choice) -> some View {
    let title = self.title(choice)
    let selected = choice == selection
    return Button {
      guard !selected else { return }
      activation.toggle()
      select(choice)
    } label: {
      MusicChoiceLabel(title: title, selected: selected)
    }.buttonStyle(SelectionButtonStyle())
      .accessibilityAddTraits(selected ? [.isSelected] : [])
      .accessibilityIdentifier(idPrefix + (idSuffix?(choice) ?? title)).id(choice)
  }
}

struct LibraryControlGroup<Content: View>: View {
  @ViewBuilder let content: Content

  var body: some View {
    HStack(spacing: 0) { content }
      .buttonStyle(MusicButtonStyle(radius: AppRadius.pill))
      .fixedSize(horizontal: true, vertical: false)
      .controlGlass(in: .capsule)
  }
}

struct LibraryFavoriteToggle: View {
  let selected: Bool
  let identifier: String
  let action: () -> Void
  @State private var activation = false

  var body: some View {
    Button {
      activation.toggle()
      action()
    } label: {
      PageActionLabel(title: "Favorites", symbol: selected ? "heart.fill" : "heart")
    }
    .selectionHaptic(trigger: activation)
    .accessibilityIdentifier(identifier)
    .accessibilityAddTraits(selected ? .isSelected : [])
    .accessibilityHint(selected ? "Turn off the favorites filter" : "Show favorites only")
  }
}

struct LibraryFilterButton: View {
  let active: Bool
  let title: String
  let value: String
  let identifier: String
  let action: () -> Void

  var body: some View {
    Button(action: action) { PageActionLabel.filter(title, active: active) }
      .accessibilityIdentifier(identifier).accessibilityValue(value)
  }
}

#if DEBUG
  #Preview("Library view — choice directly below the layout control") {
    @Previewable @State var layout = "List"
    LibraryLayoutPicker(selection: layout, choices: ["List", "Grid", "Timeline"],
      title: { $0 }, symbol: { ["List": "list.bullet", "Grid": "square.grid.2x2"][$0] ?? "chart.xyaxis.line" },
      select: { layout = $0 }).padding()
  }
#endif

struct LibraryLayoutPicker<Choice: Hashable>: View {
  let selection: Choice
  let choices: [Choice]
  let title: (Choice) -> String
  let symbol: (Choice) -> String
  let select: (Choice) -> Void

  @State private var showing = false

  var body: some View {
    Button { showing = true } label: {
      PageActionLabel(title: "Library view", symbol: symbol(selection))
    }
    .accessibilityLabel("Library view").accessibilityValue(title(selection))
    .popover(isPresented: $showing, attachmentAnchor: .rect(.bounds), arrowEdge: .top) {
      VStack(alignment: .leading, spacing: AppSpacing.detail) {
        ForEach(choices, id: \.self) { option in
          Button {
            showing = false
            if option != selection { select(option) }
          } label: {
            HStack(spacing: AppSpacing.compact) {
              Image(systemName: symbol(option)).frame(width: AppSize.accessory)
              Text(title(option)).font(AppType.control)
              Spacer(minLength: AppSpacing.group)
              Image(systemName: "checkmark").opacity(selection == option ? 1 : 0)
            }
            .padding(.horizontal, AppSpacing.compact)
            .frame(minHeight: AppSize.target)
            .contentShape(.rect)
          }
          .buttonStyle(.plain)
          .accessibilityLabel(title(option))
          .accessibilityAddTraits(option == selection ? .isSelected : [])
        }
      }
      .fixedSize(horizontal: true, vertical: true)
      .foregroundStyle(AppColor.foreground)
      .padding(AppSpacing.compact)
      .accessibilityElement(children: .contain)
      .accessibilityIdentifier("library-layout-options")
      .presentationCompactAdaptation(.popover)
    }
  }
}

#if DEBUG
  struct TabPreview: View {
    @State private var category = "Albums"
    @State private var panel = PlayerPanel.queue

    var body: some View {
      VStack(spacing: AppSpacing.section) {
        LibraryCategoryTabs(
          choices: ["Albums", "Artists", "Songs", "Playlists", "Recents", "Genres"],
          selection: category, idPrefix: "preview-", title: { $0 }, select: { category = $0 })
        PlayerPanelPicker(selection: $panel, appearance: .sleeve, hasLyrics: false)
        PlayerPanelPicker(selection: $panel, appearance: .immersive, hasLyrics: true)
      }
      .padding(AppSpacing.block)
    }
  }

  #Preview("Wide rail — Nord with a short search filter and scrolling categories") {
    @Previewable @State var filter = "All"
    VStack(spacing: AppSpacing.group) {
      LibraryCategoryTabs(choices: ["All", "Songs", "Artists", "Albums"], selection: filter,
        idPrefix: "search-filter-", title: { $0 }, select: { filter = $0 }).pagePadding()
      TabPreview()
    }
    .themeCanvas()
    .environment(\.appTheme, ThemeChoice(preset: .nord))
    .preferredColorScheme(.dark)
  }

  #Preview("Wide rail — scrolling categories and player panels") {
    TabPreview().preferredColorScheme(.dark)
  }
#endif

struct SearchRecovery: View {
  let title: String
  let message: String
  var actionTitle = "New search"
  let action: () -> Void

  var body: some View {
    VStack(spacing: AppSpacing.compact) {
      Image(systemName: AppSymbol.search).font(.largeTitle)
        .foregroundStyle(AppColor.supporting).accessibilityHidden(true)
      Text(title).font(AppType.section).accessibilityAddTraits(.isHeader)
      Text(message).font(AppType.primary).foregroundStyle(AppColor.supporting)
      Button(actionTitle, action: action)
        .buttonStyle(.bordered).controlSize(.large)
        .accessibilityIdentifier("search-recovery")
    }
    .multilineTextAlignment(.center)
    .frame(maxWidth: .infinity)
    .padding(.vertical, AppSpacing.section)
  }
}
