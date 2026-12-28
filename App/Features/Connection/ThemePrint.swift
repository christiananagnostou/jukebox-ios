import SwiftUI

#if DEBUG
  #Preview("Collection — twenty new sleeves") {
    ScrollView {
      LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: AppSpacing.block) {
        ForEach(ThemePreset.allCases.dropFirst(6)) { preset in
          ThemePrint(preset: preset).aspectRatio(1.64, contentMode: .fit)
        }
      }
      .padding(AppSpacing.block)
    }
  }

  #Preview("Collection — six prints and both Mochi expressions") {
    VStack(spacing: AppSpacing.block) {
      LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: AppSpacing.block) {
        ForEach(ThemePreset.allCases.prefix(6)) { preset in
          ThemePrint(preset: preset).aspectRatio(1.64, contentMode: .fit)
        }
      }
      HStack {
        MochiCat(sleeping: false)
        MochiCat(sleeping: true)
      }
      .frame(height: AppSize.target)
    }
    .padding(AppSpacing.block)
  }
#endif

struct ThemePrint: View, Equatable {
  let preset: ThemePreset

  var body: some View {
    Canvas(opaque: true) { context, size in
      let scale = max(size.width / 200, size.height / 124)
      context.clip(to: Path(CGRect(origin: .zero, size: size)))
      context.translateBy(x: size.width / 2, y: size.height / 2)
      context.scaleBy(x: scale, y: scale)
      context.translateBy(x: -100, y: -62)
      switch preset {
      case .jukebox: context.jukebox()
      case .gruvbox: context.gruvbox()
      case .nord: context.nord()
      case .nocturne: context.nocturne()
      case .lagoon: context.lagoon()
      case .mochi: context.mochi()
      case .espresso: context.espresso()
      case .matcha: context.matcha()
      case .indigo: context.indigo()
      case .ember: context.ember()
      case .rosewater: context.rosewater()
      case .alpine: context.alpine()
      case .aurora: context.aurora()
      case .cove: context.cove()
      case .solstice: context.solstice()
      case .plum: context.plum()
      case .graphite: context.graphite()
      case .arcade: context.arcade()
      case .orchard: context.orchard()
      case .twilight: context.twilight()
      case .haze: context.haze()
      case .terrazzo: context.terrazzo()
      case .tide: context.tide()
      case .meadow: context.meadow()
      case .cherry: context.cherry()
      case .eclipse: context.eclipse()
      }
    }
    .accessibilityHidden(true)
  }
}

struct MochiCat: View {
  let sleeping: Bool

  var body: some View {
    Canvas { context, size in
      let scale = min(size.width / 110, size.height / 100)
      context.translateBy(x: size.width / 2, y: size.height / 2)
      context.scaleBy(x: scale, y: scale)
      context.cat(sleeping: sleeping)
    }
    .accessibilityHidden(true)
  }
}

private func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
  CGPoint(x: x, y: y)
}

private extension GraphicsContext {
  func paint(_ rgb: UInt32, _ path: Path) {
    fill(path, with: .color(Color(rgb: rgb)))
  }

  func sky(_ rgb: UInt32) {
    paint(rgb, Path(CGRect(x: 0, y: 0, width: 200, height: 124)))
  }

  func disc(_ rgb: UInt32, at center: CGPoint, radius: CGFloat) {
    let bounds = CGRect(origin: center, size: .zero).insetBy(dx: -radius, dy: -radius)
    paint(rgb, Path(ellipseIn: bounds))
  }

  func star(_ rgb: UInt32, at center: CGPoint, radius: CGFloat) {
    let x = center.x, y = center.y
    paint(rgb, Path { path in
      path.move(to: point(x, y - radius))
      path.addQuadCurve(to: point(x + radius, y), control: center)
      path.addQuadCurve(to: point(x, y + radius), control: center)
      path.addQuadCurve(to: point(x - radius, y), control: center)
      path.addQuadCurve(to: point(x, y - radius), control: center)
    })
  }

  func ridge(_ rgb: UInt32, _ points: (CGFloat, CGFloat)...) {
    paint(rgb, Path { path in
      path.addLines(points.map { point($0.0, $0.1) })
      path.addLine(to: point(204, 130))
      path.addLine(to: point(-4, 130))
    })
  }

  func wave(_ rgb: UInt32, from start: CGPoint, control: CGPoint, through middle: CGPoint, to end: CGPoint) {
    let reflected = point(2 * middle.x - control.x, 2 * middle.y - control.y)
    paint(rgb, Path { path in
      path.move(to: start)
      path.addQuadCurve(to: middle, control: control)
      path.addQuadCurve(to: end, control: reflected)
      path.addLine(to: point(end.x, 130))
      path.addLine(to: point(start.x, 130))
    })
  }

  func jukebox() {
    sky(0x1E2944)
    var bars = self
    bars.translateBy(x: 100, y: 65)
    bars.rotate(by: .degrees(-29))
    let colors: [UInt32] = [0xA8C6EE, 0x89A5C8, 0xF5E1B5, 0xFA8053, 0xF2B682, 0x7D91BC, 0x9496BC]
    for (index, color) in colors.enumerated() {
      let height = 56 + 52 * sin(CGFloat(index) * 0.58)
      let rect = CGRect(x: CGFloat(index) * 20 - 69, y: -height / 2, width: 15, height: height)
      bars.paint(color, Path(roundedRect: rect, cornerRadius: 7.5))
    }
    star(0xF5E1B5, at: point(151, 22), radius: 8)
  }

  func gruvbox() {
    sky(0xD68B48)
    disc(0xFFE290, at: point(125, 53), radius: 33)
    ridge(0xB95434, (0, 59), (27, 51), (39, 54), (66, 43), (107, 72), (158, 51), (200, 55))
    ridge(0x733E2B, (0, 71), (37, 61), (88, 79), (145, 65), (159, 72), (200, 56))
    ridge(0x343F35, (-4, 68), (35, 78), (65, 89), (99, 86), (203, 104))
    paint(0x1F2B26, Path { path in
      path.move(to: point(-4, 123))
      path.addQuadCurve(to: point(89, 102), control: point(44, 105))
      path.addQuadCurve(to: point(166, 83), control: point(134, 99))
      path.addLine(to: point(200, 77))
      path.addLine(to: point(200, 129))
    })
    paint(0xFABD2F, Path { path in
      path.move(to: point(136, 84))
      path.addQuadCurve(to: point(108, 107), control: point(50, 94))
      path.addQuadCurve(to: point(73, 142), control: point(166, 120))
      path.addLine(to: point(44, 142))
      path.addQuadCurve(to: point(94, 109), control: point(144, 119))
      path.addQuadCurve(to: point(136, 84), control: point(44, 99))
    })
  }

  func nord() {
    sky(0x6489AC)
    disc(0xEFF4F2, at: point(62, 38), radius: 19)
    ridge(0xD7E5EC, (0, 77), (38, 56), (49, 61), (60, 56), (82, 66), (125, 20), (147, 44),
      (156, 38), (200, 76))
    ridge(0x739EAE, (0, 85), (43, 59), (62, 66), (95, 58), (125, 20), (122, 53), (134, 41),
      (143, 54), (152, 44), (200, 92))
    ridge(0x365771, (0, 70), (69, 96), (131, 78), (164, 49), (200, 59))
    ridge(0x1B3349, (0, 77), (70, 88), (128, 110), (200, 75))
  }

  func nocturne() {
    sky(0x35275E)
    disc(0xCABBFF, at: point(107, 57), radius: 39)
    disc(0x35275E, at: point(122, 41), radius: 37)
    for index in 0..<20 {
      let x = CGFloat((index * 27 + 15) % 200)
      let y = CGFloat(9 + (index * 451) % 89)
      star(0xFFE4DA, at: point(x, y), radius: index.isMultiple(of: 3) ? 5.6 : 2)
    }
    wave(0xB98ADC, from: point(-5, 80), control: point(24, 49), through: point(82, 81), to: point(204, 62))
    wave(0x7753AD, from: point(-5, 104), control: point(33, 76), through: point(92, 89), to: point(205, 58))
    wave(0x472D71, from: point(-3, 103), control: point(48, 122), through: point(135, 93), to: point(201, 90))
  }

  func lagoon() {
    sky(0xF6D793)
    disc(0xE87556, at: point(81, 56), radius: 34)
    let colors: [UInt32] = [0x3CAAA9, 0x8DDBC5, 0x218D86, 0x23696F, 0x13424B]
    for (index, color) in colors.enumerated() {
      let y = CGFloat(58 + 12 * index)
      let crest = y + (index.isMultiple(of: 2) ? 16 : -4)
      wave(color, from: point(-4, y), control: point(43, y - 22 + CGFloat(index * 9)),
        through: point(100, crest), to: point(203, crest - 14))
    }
  }

  mutating func mochi() {
    sky(0xE8839C)
    for index in 0..<14 {
      let x = CGFloat((index * 47 + 10) % 200)
      let y = CGFloat(3 + (index * 171) % 117)
      star(0xFFD2D2, at: point(x, y), radius: CGFloat(4 + (index % 4) * 2))
    }
    wave(0xAB4B70, from: point(0, 97), control: point(46, 66), through: point(100, 91), to: point(201, 83))
    translateBy(x: 100, y: 63)
    scaleBy(x: 1.08, y: 1.08)
    cat(sleeping: false)
  }

  func cat(sleeping: Bool) {
    let outline = Shading.color(Color(rgb: 0x59263D))
    let pen = StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round)
    let head = Path { path in
      path.addLines([point(-42, -7), point(-35, -42), point(-13, -26)])
      path.addQuadCurve(to: point(13, -26), control: point(0, -30))
      path.addLine(to: point(35, -42))
      path.addLine(to: point(42, -6))
      path.addQuadCurve(to: point(0, 32), control: point(54, 32))
      path.addQuadCurve(to: point(-42, -7), control: point(-54, 32))
      path.closeSubpath()
    }
    paint(0xFFE6BB, head)
    stroke(head, with: outline, style: pen)
    let face = Path { path in
      for x in [CGFloat(-22), 14] {
        path.move(to: point(x, 2))
        if sleeping {
          path.addQuadCurve(to: point(x + 10, 2), control: point(x + 5, 9))
        } else {
          path.addLine(to: point(x, 8))
        }
      }
      path.move(to: point(-6, 10))
      path.addQuadCurve(to: point(0, 10), control: point(-3, 16))
      path.addQuadCurve(to: point(6, 10), control: point(3, 16))
      for (start, end) in [
        (point(-15, -23), point(-11, -15)),
        (point(-2, -24), point(0, -15)),
        (point(11, -23), point(8, -15)),
        (point(-32, 11), point(-45, 9)),
        (point(-31, 16), point(-43, 19)),
        (point(31, 11), point(45, 9)),
        (point(31, 16), point(43, 19)),
      ] {
        path.move(to: start)
        path.addLine(to: end)
      }
    }
    stroke(face, with: outline, style: pen)
    for x in [CGFloat(-22), 22] {
      paint(0xEF8BA0, Path(ellipseIn: CGRect(x: x - 6, y: 10, width: 12, height: 6)))
    }
  }
}

private extension GraphicsContext {
  func turned(_ x: CGFloat, _ y: CGFloat, _ degrees: Double) -> Self {
    var copy = self
    copy.translateBy(x: x, y: y)
    copy.rotate(by: .degrees(degrees))
    return copy
  }

  func oval(_ rgb: UInt32, _ x: CGFloat, _ y: CGFloat, _ rx: CGFloat, _ ry: CGFloat) {
    paint(rgb, Path(ellipseIn: CGRect(x: x - rx, y: y - ry, width: rx * 2, height: ry * 2)))
  }

  func block(_ rgb: UInt32, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) {
    paint(rgb, Path(CGRect(x: x, y: y, width: width, height: height)))
  }

  func cutout(_ rgb: UInt32, _ corners: (CGFloat, CGFloat)...) {
    paint(rgb, Path { $0.addLines(corners.map { point($0.0, $0.1) }) })
  }

  func trace(_ rgb: UInt32, _ width: CGFloat, _ path: Path) {
    stroke(path, with: .color(Color(rgb: rgb)), style: StrokeStyle(lineWidth: width, lineCap: .round))
  }

  func arc(_ rgb: UInt32, _ width: CGFloat, _ a: CGPoint, _ bend: CGPoint, _ b: CGPoint) {
    trace(rgb, width, Path { path in
      path.move(to: a)
      path.addQuadCurve(to: b, control: bend)
    })
  }

  func bloom(_ rgb: UInt32, center: UInt32, at origin: CGPoint, radius: CGFloat, petals: Int) {
    for index in 0..<petals {
      let petal = turned(origin.x, origin.y, Double(index) * 360 / Double(petals))
      petal.oval(rgb, 0, -radius * 0.52, radius * 0.29, radius * 0.48)
    }
    disc(center, at: origin, radius: radius * 0.31)
  }

  func espresso() {
    sky(0x744033)
    ridge(0xC98A52, (0, 91), (200, 64))
    oval(0x532B23, 105, 96, 68, 15)
    oval(0xF2D2A6, 94, 91, 61, 15)
    oval(0xC98A52, 94, 90, 45, 9)
    trace(0xF2D2A6, 8, Path(ellipseIn: CGRect(x: 119, y: 53, width: 31, height: 26)))
    paint(0xFFEACC, Path { path in
      path.move(to: point(54, 51))
      path.addCurve(to: point(134, 51), control1: point(55, 110), control2: point(133, 110))
    })
    oval(0xF2D2A6, 94, 51, 40, 12)
    oval(0x401D1C, 94, 52, 34, 8)
    arc(0xC98A52, 2, point(72, 52), point(81, 46), point(101, 50))
    for x in [CGFloat(81), 100] {
      trace(0xEFBF91, 3, Path { path in
        path.move(to: point(x, 35))
        path.addCurve(to: point(x, 10), control1: point(x + 13, 26), control2: point(x - 12, 19))
      })
    }
    star(0xFFEACC, at: point(147, 27), radius: 9)
  }

  func matcha() {
    sky(0xF6E9AC)
    disc(0xE4C450, at: point(145, 39), radius: 27)
    wave(0xA1BF50, from: point(0, 58), control: point(58, 26), through: point(106, 66), to: point(200, 61))
    wave(0x75A358, from: point(0, 89), control: point(48, 98), through: point(93, 77), to: point(200, 48))
    wave(0x487D59, from: point(0, 76), control: point(65, 65), through: point(118, 94), to: point(200, 91))
    arc(0x1E513F, 4, point(27, 129), point(71, 100), point(92, 39))
    turned(48, 86, 30).oval(0x1E513F, 0, 0, 27, 12)
    turned(87, 84, -15).oval(0x1E513F, 0, 0, 25, 11)
    turned(63, 55, 53).oval(0x1E513F, 0, 0, 19, 9)
    turned(95, 38, -55).oval(0x1E513F, 0, 0, 23, 10)
  }

  func indigo() {
    sky(0x263C83)
    for row in 0..<3 {
      let y = CGFloat(105 + row * 17)
      for radius in [CGFloat(21), 18, 13, 10] {
        let scales = Path { path in
          for column in 0..<6 {
            let x = CGFloat(column * 42 + (row % 2) * 21 - 21)
            let center = CGRect(origin: point(x, y), size: .zero)
            path.addEllipse(in: center.insetBy(dx: -radius, dy: -radius))
          }
        }
        paint(radius == 21 || radius == 13 ? 0x6575E6 : 0x31529E, scales)
      }
    }
    cutout(0x9D9DED, (78, 67), (42, 18), (111, 59), (174, 40), (106, 82))
    cutout(0xF2EFFF, (36, 52), (55, 33), (82, 57), (106, 82), (55, 43))
    cutout(0xB9B1FF, (55, 43), (82, 57), (106, 82))
    cutout(0xF2EFFF, (79, 56), (131, 9), (106, 82))
    cutout(0xB9B1FF, (131, 9), (116, 64), (106, 82))
    star(0xD5DCFF, at: point(162, 22), radius: 6)
  }

  func ember() {
    sky(0x3B1824)
    oval(0x812431, 100, 107, 63, 8)
    paint(0xEE4829, Path { p in
      p.move(to: point(97, 110))
      p.addCurve(to: point(64, 39), control1: point(52, 111), control2: point(48, 66))
      p.addQuadCurve(to: point(76, 60), control: point(65, 51))
      p.addCurve(to: point(104, 8), control1: point(74, 34), control2: point(101, 35))
      p.addQuadCurve(to: point(123, 60), control: point(129, 28))
      p.addQuadCurve(to: point(139, 42), control: point(137, 55))
      p.addCurve(to: point(97, 110), control1: point(159, 82), control2: point(143, 110))
    })
    paint(0xFCB946, Path { p in
      p.move(to: point(103, 42))
      p.addCurve(to: point(93, 110), control1: point(103, 65), control2: point(51, 87))
      p.addCurve(to: point(103, 42), control1: point(139, 114), control2: point(117, 63))
    })
    oval(0xFFF0A8, 98, 96, 11, 14)
    for spark in [point(36, 65), point(76, 23), point(160, 39), point(152, 87)] {
      star(0xFF9F49, at: spark, radius: 6)
    }
  }

  func rosewater() {
    sky(0xF9D5C8)
    block(0xAEC7B4, 0, 76, 200, 48)
    oval(0x699F90, 125, 94, 59, 11)
    oval(0x86B29C, 57, 85, 42, 9)
    for index in -2...2 {
      let petal = turned(102, 86, Double(index) * 29)
      petal.oval(index.isMultiple(of: 2) ? 0xE896A8 : 0xD06885, 0, -31, 16, 34)
    }
    for angle in [-60.0, 0, 60] {
      turned(102, 88, angle).oval(0xFEF1DF, 0, -23, 13, 23)
    }
    oval(0xF3B158, 102, 80, 12, 8)
    oval(0xFEECDD, 96, 103, 36, 2)
    oval(0xFEECDD, 125, 112, 14, 2)
  }

  func alpine() {
    sky(0xC3DBE3)
    disc(0xFFF5DA, at: point(70, 34), radius: 20)
    ridge(0x7AB0B3, (0, 54), (57, 72), (137, 15), (200, 66))
    cutout(0xF7FCFB, (103, 39), (137, 15), (168, 40), (139, 30), (133, 40), (127, 33))
    wave(0xF3F8F4, from: point(0, 71), control: point(73, 73), through: point(119, 87), to: point(200, 75))
    for tree in [point(19, 67), point(47, 80), point(154, 88), point(179, 72)] {
      let x = tree.x, y = tree.y
      cutout(0x2D645A, (x, y - 51), (x + 15, y - 14), (x + 9, y - 16),
        (x + 21, y + 14), (x - 21, y + 14), (x - 9, y - 16), (x - 15, y - 14))
    }
    cutout(0xA64432, (76, 95), (76, 69), (102, 47), (128, 69), (128, 95))
    cutout(0x173F3D, (67, 72), (102, 40), (137, 72), (125, 72), (102, 53), (79, 72))
    block(0xFFE19D, 95, 70, 14, 14)
    wave(0x99C7CC, from: point(0, 113), control: point(70, 110), through: point(123, 94), to: point(200, 92))
  }

  func aurora() {
    sky(0x162445)
    let lights: [UInt32] = [0x463787, 0x9665CC, 0x6FB9FF, 0x2BC9B5, 0x68F3C0]
    for (index, color) in lights.enumerated() {
      let y = CGFloat(index) * 8
      trace(color, 9, Path { path in
        path.move(to: point(-8, 10 + y))
        path.addCurve(to: point(211, 11 + y), control1: point(68, 95 + y),
          control2: point(96, -61 + y * 0.5))
      })
    }
    for pin in [point(26, 17), point(61, 86), point(107, 57), point(159, 68), point(181, 38)] {
      star(0xC6FFF3, at: pin, radius: 5)
    }
    ridge(0x405985, (0, 106), (45, 82), (64, 96), (116, 67), (159, 97), (200, 79))
    ridge(0x101B38, (0, 77), (32, 100), (101, 112), (146, 90), (170, 97), (200, 86))
  }

  func cove() {
    sky(0x72CCDA)
    cutout(0xFFE4A2, (0, 24), (118, 42), (118, 49), (0, 65))
    block(0x326896, 0, 79, 200, 45)
    cutout(0xFFF8D8, (100, 93), (110, 49), (129, 49), (139, 93))
    cutout(0xCD5036, (105, 72), (108, 59), (131, 59), (134, 72))
    block(0x1C405F, 107, 36, 25, 15)
    block(0xFFEE99, 112, 39, 15, 9)
    cutout(0xCD5036, (101, 36), (119, 21), (138, 36))
    ridge(0xE7BD82, (0, 130), (68, 102), (88, 86), (142, 83), (173, 65), (200, 60))
    wave(0x49BDCF, from: point(0, 88), control: point(50, 107), through: point(98, 103), to: point(200, 119))
    arc(0xEEFFFB, 3, point(25, 104), point(47, 113), point(88, 112))
  }

  func solstice() {
    sky(0xE76965)
    for index in 0..<22 {
      let ray = turned(100, 62, Double(index) * 360 / 22)
      ray.cutout(index.isMultiple(of: 2) ? 0xFF9750 : 0xFFBF46, (-3, 30), (17, 125), (-12, 125))
    }
    disc(0xFFF0AB, at: point(100, 62), radius: 41)
    disc(0xF9BE33, at: point(100, 62), radius: 36)
    for x in [CGFloat(83), 117] {
      arc(0x823628, 3, point(x - 6, 56), point(x, 64), point(x + 6, 56))
      oval(0xFA8156, x, 69, 7, 4)
    }
    arc(0x823628, 3, point(93, 76), point(100, 82), point(107, 76))
  }

  func plum() {
    sky(0x542654)
    disc(0xA657A1, at: point(100, 65), radius: 40)
    cutout(0xA657A1, (60, 15), (100, 39), (140, 15), (139, 64), (61, 64))
    oval(0xE19DCE, 100, 82, 25, 23)
    for x in [CGFloat(82), 118] {
      disc(0xFFE4C5, at: point(x, 55), radius: 18)
      disc(0x321D3F, at: point(x, 55), radius: 11)
      disc(0xFFF7CF, at: point(x - 3, 51), radius: 3)
      star(0xE19DCE, at: point(100 + (x - 100) * 3.6, x - 48), radius: 9)
    }
    cutout(0xF08A46, (93, 68), (107, 68), (100, 78))
    arc(0x321D3F, 8, point(-4, 108), point(82, 115), point(208, 88))
    oval(0xF6AD61, 88, 103, 7, 4)
    oval(0xF6AD61, 112, 102, 7, 4)
  }

  func graphite() {
    sky(0x818C98)
    ridge(0xC1C6C6, (0, 95), (200, 12))
    let center = point(83, 70)
    disc(0x191A22, at: center, radius: 61)
    for index in 0..<6 {
      let r = CGFloat(29 + index * 5)
      let bounds = CGRect(origin: center, size: .zero).insetBy(dx: -r, dy: -r)
      trace(0x50535F, 1.5, Path(ellipseIn: bounds))
    }
    disc(0xE9EBE6, at: center, radius: 21)
    disc(0x191A22, at: center, radius: 4)
    disc(0x363944, at: point(171, 24), radius: 13)
    trace(0xF8F9F7, 5, Path { $0.addLines([point(171, 24), point(158, 74), point(132, 94)]) })
    turned(130, 96, -38).block(0xA0AAB3, -11, -6, 22, 12)
    star(0xFFFFFF, at: point(34, 42), radius: 9)
  }

  func arcade() {
    sky(0x28194C)
    for x in stride(from: -100, through: 300, by: 50) {
      trace(0x7967FF, 1.5, Path { $0.addLines([point(100, 67), point(CGFloat(x), 124)]) })
    }
    for y in [CGFloat(84), 91, 102, 118] {
      block(0x7967FF, 2, y, 196, 2)
    }
    let widths = [3, 4, 4, 4, 3, 2, 1]
    for (row, width) in widths.enumerated() {
      let w = CGFloat(width * 10), y = CGFloat(row * 10 + 18)
      block(0xBC398A, 100 - w, y + 7, w * 2, 10)
      block(0xFA55B5, 100 - w, y, w * 2, 10)
    }
    block(0x28194C, 90, 18, 20, 10)
    block(0xFFE1EA, 70, 28, 10, 10)
    for spark in [point(33, 55), point(156, 29), point(173, 70)] {
      block(0x28D9F2, spark.x - 9, spark.y - 2, 18, 4)
      block(0x28D9F2, spark.x - 2, spark.y - 9, 4, 18)
    }
  }

  func orchard() {
    sky(0x435D35)
    turned(54, 24, 26).oval(0xA4B746, 0, 0, 34, 14)
    turned(107, 22, -21).oval(0x86A342, 0, 0, 27, 11)
    turned(157, 97, -31).oval(0xA4B746, 0, 0, 34, 13)
    disc(0xB55736, at: point(84, 71), radius: 41)
    disc(0xEF9351, at: point(80, 68), radius: 39)
    arc(0xFFE1A2, 4, point(54, 60), point(57, 49), point(67, 46))
    disc(0xE07833, at: point(139, 59), radius: 27)
    turned(152, 32, -28).oval(0xBAD051, 0, 0, 22, 10)
    bloom(0xFDF2CF, center: 0xE7B542, at: point(107, 99), radius: 22, petals: 5)
    bloom(0xFDF2CF, center: 0xE7B542, at: point(28, 75), radius: 13, petals: 5)
  }

  func twilight() {
    sky(0x777AC7)
    block(0xB26CAD, 0, 36, 200, 88)
    block(0xF39C7E, 0, 59, 200, 65)
    disc(0xFFE8BB, at: point(80, 37), radius: 22)
    star(0xFFEDC9, at: point(47, 19), radius: 5)
    star(0xFFEDC9, at: point(140, 27), radius: 7)
    for (index, top) in [58, 47, 82, 77, 58, 37, 68, 56].enumerated() {
      let x = CGFloat(index * 26)
      let y = CGFloat(top)
      block(0x393563, x, y, 27, 124 - y)
      block(0x393563, x + 5, y - 6, 13, 7)
      for row in 0..<3 where (row + index) % 3 != 0 {
        block(0xFED5A1, x + 6, y + 7 + CGFloat(row * 9), 4, 5)
        block(0xF08D87, x + 15, y + 7 + CGFloat(row * 9), 5, 5)
      }
    }
    ridge(0x271D43, (0, 100), (30, 94), (65, 109), (109, 87), (145, 103), (200, 81))
  }

  func haze() {
    sky(0xA8B5C8)
    disc(0xF8E4DC, at: point(65, 47), radius: 27)
    wave(0xD5B8CB, from: point(0, 48), control: point(48, 90), through: point(119, 67), to: point(200, 55))
    wave(0x908DB7, from: point(0, 80), control: point(63, 61), through: point(111, 84), to: point(200, 76))
    wave(0x626689, from: point(0, 107), control: point(50, 120), through: point(130, 98), to: point(200, 90))
    cutout(0x9C5973, (99, 47), (151, 47), (132, 74), (118, 74))
    disc(0xB76F86, at: point(125, 40), radius: 27)
    oval(0xF6D1BC, 125, 42, 17, 28)
    oval(0xC58291, 125, 43, 6, 29)
    block(0x624763, 120, 74, 1.5, 5)
    block(0x624763, 128.5, 74, 1.5, 5)
    block(0x624763, 120, 78, 10, 7)
    oval(0xF8E4DC, 37, 55, 25, 3)
    oval(0xF8E4DC, 170, 66, 18, 3)
  }

  func terrazzo() {
    sky(0xF4DEC1)
    cutout(0xD67758, (-8, 23), (30, 1), (60, 30), (39, 59), (-4, 45))
    cutout(0x53A49B, (74, -4), (137, -4), (138, 23), (112, 36), (84, 24))
    cutout(0x293E47, (61, 54), (86, 36), (111, 57), (102, 92), (73, 96))
    cutout(0xE7B955, (148, 35), (171, 13), (205, 35), (199, 56), (158, 65))
    cutout(0x53A49B, (11, 83), (45, 70), (61, 112), (32, 134), (0, 119))
    cutout(0xD67758, (125, 93), (135, 59), (160, 77), (152, 109))
    cutout(0xE7B955, (75, 131), (82, 109), (112, 103), (124, 131))
    cutout(0x293E47, (174, 92), (200, 76), (200, 124), (163, 124))
    for chip in [point(63, 12), point(31, 66), point(120, 48), point(60, 101), point(143, 120)] {
      disc(0xA74E40, at: chip, radius: 4)
    }
  }

  func tide() {
    sky(0x96DEDE)
    disc(0xFFE1A2, at: point(140, 41), radius: 26)
    wave(0x408BDD, from: point(0, 64), control: point(55, 78), through: point(101, 81), to: point(200, 72))
    cutout(0xFCFCF0, (150, 40), (150, 79), (123, 79))
    cutout(0xF38453, (154, 48), (154, 79), (171, 79))
    cutout(0x123E71, (119, 83), (178, 83), (165, 94), (131, 94))
    paint(0x1C4E99, Path { p in
      p.move(to: point(-2, 69))
      p.addQuadCurve(to: point(109, 44), control: point(64, -16))
      p.addCurve(to: point(201, 86), control1: point(38, 48), control2: point(76, 140))
      p.addLine(to: point(201, 124))
      p.addLine(to: point(-2, 124))
    })
    arc(0x63D0C9, 6, point(0, 102), point(45, 45), point(52, 65))
    arc(0xEDFDF8, 6, point(1, 68), point(65, -15), point(108, 44))
    disc(0xEDFDF8, at: point(96, 36), radius: 10)
    disc(0xEDFDF8, at: point(111, 48), radius: 5)
    disc(0xEDFDF8, at: point(112, 23), radius: 4)
  }

  func meadow() {
    sky(0x88B3DF)
    wave(0x85C871, from: point(0, 46), control: point(49, 29), through: point(99, 59), to: point(200, 36))
    wave(0x399764, from: point(0, 74), control: point(63, 96), through: point(112, 75), to: point(200, 56))
    for flower in [point(22, 97), point(54, 56), point(101, 95), point(155, 74), point(194, 118)] {
      let size: CGFloat = flower.y < 90 ? 34 : 23
      bloom(0xFFFADE, center: 0xF2C534, at: flower, radius: size, petals: 9)
    }
    let bee = turned(109, 36, -22)
    bee.oval(0xF6F4EF, -6, -10, 6, 11)
    bee.oval(0xD3F0FD, 5, -10, 6, 11)
    bee.oval(0x412F26, 0, 0, 15, 10)
    bee.oval(0xF2D85D, -7, 0, 3, 8)
    bee.oval(0xF2D85D, 2, 0, 3, 10)
  }

  func cherry() {
    sky(0xFFE4D7)
    for row in 0..<4 {
      block(0xFFC6BF, 0, CGFloat(row * 36), 200, 18)
    }
    for i in 0..<6 {
      let offset = CGFloat(i * 36)
      block(0xFFC6BF, offset, 0, 18, 124)
      for j in 0..<4 {
        block(0xF3A4A3, offset, CGFloat(j * 36), 18, 18)
      }
    }
    arc(0x443C37, 4, point(72, 77), point(97, 52), point(107, 17))
    arc(0x443C37, 4, point(107, 17), point(131, 37), point(132, 83))
    turned(78, 26, 12).oval(0x43734D, 0, 0, 30, 12)
    for fruit in [point(70, 77), point(130, 85)] {
      disc(0x8F2142, at: fruit, radius: 28)
      disc(0xE6415B, at: point(fruit.x - 3, fruit.y - 4), radius: 24)
      turned(fruit.x - 13, fruit.y - 13, 40).oval(0xFFF0DE, 0, 0, 4, 8)
    }
  }

  func eclipse() {
    sky(0x222034)
    let center = point(100, 62)
    for i in 0..<32 {
      let beam = turned(100, 62, Double(i) * 360 / 32)
      let length: CGFloat = i.isMultiple(of: 4) ? 14 : 7
      beam.block(0xB8AD9E, -1, 47, 2, length)
    }
    disc(0x8A463A, at: center, radius: 43)
    disc(0xF29847, at: center, radius: 40)
    disc(0xFFF0B7, at: center, radius: 37)
    disc(0x10111B, at: point(101, 61), radius: 34)
    star(0xFFF8CB, at: point(74, 88), radius: 18)
    star(0xFFF8CB, at: point(171, 36), radius: 6)
    star(0xFFF8CB, at: point(39, 25), radius: 4)
  }
}
