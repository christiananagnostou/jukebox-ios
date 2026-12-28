import SwiftUI

struct ThemeMixer: View {
  @Binding var choice: ThemeChoice
  @State private var selected = 0

  var body: some View {
    Form {
      Section {
        GradientPad(points: $choice.mix.points, selected: $selected)
          .aspectRatio(1.72, contentMode: .fit)
          .frame(minHeight: AppSize.target * 3)
          .listRowInsets(EdgeInsets())
          .listRowBackground(Color.clear)
      } header: {
        Text(choice.preset.title).foregroundStyle(AppColor.supporting)
      } footer: {
        Text("Tap a point to choose it. Drag to move it.").foregroundStyle(AppColor.supporting)
      }
      Section {
        ColorPicker("Selected color", selection: color, supportsOpacity: false)
          .foregroundStyle(AppColor.foreground)
          .accessibilityLabel("Custom color for point \(selected + 1)")
          .accessibilityIdentifier("theme-point-color")
        Button("Restore \(choice.preset.title) mix") {
          choice.mix = ThemeMix(choice.preset)
          selected = 0
        }
        .disabled(choice.mix == ThemeMix(choice.preset))
        .accessibilityIdentifier("theme-restore-mix")
      }
      .themeRow()
    }
    .modifier(MusicFormSurface())
    .navigationTitle("Mixer").pageHeader()
  }

  private var color: Binding<Color> {
    Binding(
      get: { Color(rgb: choice.mix.points[selected].color) },
      set: { color in
        let rgb = color.resolve(in: EnvironmentValues())
        func byte(_ value: Float) -> UInt32 { UInt32((min(1, max(0, value)) * 255).rounded()) }
        choice.mix.points[selected].color = byte(rgb.red) << 16 | byte(rgb.green) << 8 | byte(rgb.blue)
      })
  }
}

private struct GradientPad: View {
  @Binding var points: [ThemeMix.Point]
  @Binding var selected: Int
  @GestureState private var drag: Drag?
  @Namespace private var field

  private struct Drag {
    let index: Int
    let translation: CGSize
  }

  var body: some View {
    GeometryReader { bounds in
      let size = bounds.size
      let locations = moved(drag, in: size)
      ZStack {
        ThemeWash(points: locations)
          .background(AppColor.canvas)
          .clipShape(.rect(cornerRadius: AppRadius.feature))
          .allowsHitTesting(false)
        ForEach(0..<3) { index in
          let point = locations[index]
          Button { selected = index } label: {
            Circle().fill(Color(rgb: point.color))
              .overlay { Circle().strokeBorder(AppColor.onArtwork, lineWidth: 2) }
              .frame(width: AppSpacing.section, height: AppSpacing.section)
              .overlay {
                if selected == index {
                  Circle().strokeBorder(AppColor.onArtwork, lineWidth: 1.5).padding(-AppSpacing.inset)
                }
              }
              .appShadow(.cover)
              .frame(width: AppSize.target, height: AppSize.target)
              .contentShape(.rect)
          }
          .buttonStyle(.plain)
          .accessibilityLabel("Color point \(index + 1)")
          .accessibilityValue("\(Int(point.x * 100)) percent across, \(Int(point.y * 100)) percent down")
          .accessibilityAddTraits(selected == index ? .isSelected : [])
          .accessibilityIdentifier("theme-point-\(index)")
          .accessibilityAction(named: "Move left") { move(index, x: -16, in: size) }
          .accessibilityAction(named: "Move right") { move(index, x: 16, in: size) }
          .accessibilityAction(named: "Move up") { move(index, y: -16, in: size) }
          .accessibilityAction(named: "Move down") { move(index, y: 16, in: size) }
          .highPriorityGesture(DragGesture(minimumDistance: 2, coordinateSpace: .named(field))
            .updating($drag) { value, current, _ in
              current = Drag(index: index, translation: value.translation)
            }
            .onEnded { value in
              selected = index
              points = moved(Drag(index: index, translation: value.translation), in: size)
            })
          .position(x: center(point.x, in: size.width), y: center(point.y, in: size.height))
          .zIndex((drag?.index ?? selected) == index ? 1 : 0)
        }
      }
      .coordinateSpace(name: field)
    }
  }

  private func move(_ index: Int, x: CGFloat = 0, y: CGFloat = 0, in size: CGSize) {
    selected = index
    points = moved(Drag(index: index, translation: CGSize(width: x, height: y)), in: size)
  }

  private func center(_ fraction: Double, in length: CGFloat) -> CGFloat {
    let inset = min(length, AppSize.target) / 2
    return min(length - inset, max(inset, fraction * length))
  }

  private func moved(_ drag: Drag?, in size: CGSize) -> [ThemeMix.Point] {
    guard let drag, size.width >= AppSize.target, size.height >= AppSize.target else { return points }
    func coordinate(_ value: Double, by delta: CGFloat, space: CGFloat) -> Double {
      let next = (center(value, in: space) + delta) / space
      return center(next, in: space) / space
    }
    var result = points
    result[drag.index].x = coordinate(points[drag.index].x, by: drag.translation.width, space: size.width)
    result[drag.index].y = coordinate(points[drag.index].y, by: drag.translation.height, space: size.height)
    return result
  }
}
