import SwiftUI

extension EnvironmentValues {
  @Entry var movieHomeLayout = ShelfLayout<MovieHome.Shelf>()
  @Entry var photoHomeLayout = ShelfLayout<PhotoHomeSection>()
  @Entry var bookHomeLayout = ShelfLayout<BookHome.Shelf.ID>()
}

extension View {
  @ViewBuilder func homeOrder(_ mode: MediaMode, preferences: CatalogBrowsePreferences) -> some View {
    switch mode {
    case .music: self
    case .collection(.movies): environment(\.movieHomeLayout, preferences.movies ?? .init())
    case .collection(.photos): environment(\.photoHomeLayout, preferences.photos ?? .init())
    case .collection(.books): environment(\.bookHomeLayout, preferences.books ?? .init())
    }
  }
}

struct HomeLayoutEditor: View {
  let browser: MusicBrowser
  let scope: UUID
  var mode: MediaMode = .music

  var body: some View {
    switch mode {
    case .music: editor(HomeSection.self)
    case .collection(.movies): editor(MovieHome.Shelf.self)
    case .collection(.photos): editor(PhotoHomeSection.self)
    case .collection(.books): editor(BookHome.Shelf.ID.self)
    }
  }

  private func editor<Item: HomeShelfID>(_ type: Item.Type) -> some View {
    ShelfEditor(layout: browser.browsePreferences[keyPath: type.preference] ?? .init()) {
      browser.setHomeLayout($0, scope: scope)
    }
  }
}

private struct ShelfEditor<Item: HomeShelfID>: View {
  let layout: ShelfLayout<Item>
  let save: (ShelfLayout<Item>) -> Void

  var body: some View {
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
      Button("Restore default layout") { save(ShelfLayout()) }
        .disabled(layout == ShelfLayout()).themeRow()
    }
    .modifier(MusicFormSurface())
    .environment(\.editMode, .constant(.active))
    .navigationTitle("Customize Home").pageHeader()
  }

  private func move(_ section: Item, by delta: Int) {
    guard let index = layout.order.firstIndex(of: section),
      layout.order.indices.contains(index + delta)
    else { return }
    change { $0.move(from: IndexSet(integer: index), to: delta < 0 ? index - 1 : index + 2) }
  }
  private func change(_ update: (inout ShelfLayout<Item>) -> Void) {
    var next = layout
    update(&next)
    save(next)
  }
}
