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
      Image(systemName: search ? "magnifyingglass" : "chevron.forward").font(AppType.secondary)
        .foregroundStyle(.secondary)
    }.padding(.horizontal, AppSpacing.group).frame(minHeight: 48).background(
      AppColor.panel, in: .rect(cornerRadius: AppRadius.panel))
  }
}

struct LibraryCategoryTabs<Choice: Hashable>: View {
  let choices: [Choice]
  let selection: Choice
  let idPrefix: String
  let title: (Choice) -> String
  let select: (Choice) -> Void
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Namespace private var indicator
  @State private var fullyVisible = Set<Choice>()
  @State private var activation = false
  @ScaledMetric(relativeTo: .subheadline) private var tabSize = 14.0

  var body: some View {
    ViewThatFits(in: .horizontal) {
      tabs.fixedSize(horizontal: true, vertical: false)
      ScrollViewReader { proxy in
        ScrollView(.horizontal) { tabs.scrollTargetLayout() }
          .scrollIndicators(.hidden)
          .contentShape(.rect)
          .onScrollTargetVisibilityChange(idType: Choice.self, threshold: 0.99) {
            fullyVisible = Set($0)
          }
          .mask {
            HStack(spacing: 0) {
              LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing)
                .frame(width: AppSpacing.compact)
              Color.black
              LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                .frame(width: AppSpacing.compact)
            }
          }
          .onChange(of: selection, initial: true) { prior, choice in
            withAnimation(reduceMotion || prior == choice ? nil : AppMotion.feedback) {
              proxy.scrollTo(choice, anchor: fullyVisible.contains(choice) ? nil : .center)
            }
          }
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .selectionHaptic(trigger: activation)
  }

  private var tabs: some View {
    HStack(spacing: 0) {
      ForEach(choices, id: \.self) { choice in tab(choice) }
    }
    .animation(reduceMotion ? nil : AppMotion.feedback, value: selection)
  }

  private func tab(_ choice: Choice) -> some View {
    let title = self.title(choice)
    let selected = choice == selection
    return Button {
      guard !selected else { return }
      activation.toggle()
      select(choice)
    } label: {
      Text(title)
        .font(.system(size: tabSize, weight: .semibold))
        .foregroundStyle(selected ? .primary : .secondary)
        .fixedSize()
        .padding(AppSpacing.compact)
        .frame(minWidth: AppSize.target, minHeight: AppSize.target)
        .overlay(alignment: .bottom) {
          if selected {
            Capsule().frame(height: 2).padding(.horizontal, AppSpacing.compact).padding(.bottom, AppSpacing.detail)
              .matchedGeometryEffect(id: "selected", in: indicator)
          }
        }
        .contentShape(.rect)
    }.buttonStyle(CategoryPress())
      .accessibilityAddTraits(selected ? [.isSelected] : [])
      .accessibilityIdentifier(idPrefix + title).id(choice)
  }
}

private struct CategoryPress: ButtonStyle {
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .background(Color.primary.opacity(configuration.isPressed ? 0.08 : 0), in: .capsule)
      .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
      .animation(reduceMotion ? nil : AppMotion.feedback, value: configuration.isPressed)
  }
}

struct LibraryControlGroup<Content: View>: View {
  @ViewBuilder let content: Content

  var body: some View {
    HStack(spacing: 0) { content }
      .buttonStyle(MusicButtonStyle(radius: 22))
      .fixedSize(horizontal: true, vertical: false)
      .modifier(BrowseControlGlass())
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
      MusicUtilityLabel(title: "Favorites", symbol: selected ? "heart.fill" : "heart")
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
    Button(action: action) { MusicUtilityLabel.filter(title, active: active) }
      .accessibilityIdentifier(identifier).accessibilityValue(value)
  }
}

struct LibraryLayoutPicker<Choice: Hashable>: View {
  let selection: Choice
  let choices: [Choice]
  let title: (Choice) -> String
  let symbol: (Choice) -> String
  let select: (Choice) -> Void

  var body: some View {
    Menu {
      Section("Library view") {
        ForEach(choices, id: \.self) { option in
          Button(title(option), systemImage: option == selection ? "checkmark" : symbol(option)) {
            select(option)
          }
        }
      }
    } label: {
      MusicUtilityLabel(title: "Library view", symbol: symbol(selection))
    }.accessibilityLabel("Library view").accessibilityValue(title(selection))
  }
}
