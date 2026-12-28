import SwiftUI

enum ThemePreset: String, CaseIterable, Codable, Identifiable, Sendable {
  case jukebox, gruvbox, nord, nocturne, lagoon, mochi
  case espresso, matcha, indigo, ember, rosewater, alpine, aurora, cove, solstice, plum
  case graphite, arcade, orchard, twilight, haze, terrazzo, tide, meadow, cherry, eclipse

  var id: Self { self }
  var title: String { rawValue.capitalized }

  enum Finish { case soft, outlined, tinted }

  var finish: Finish {
    switch self {
    case .gruvbox, .nord, .graphite, .arcade, .indigo, .eclipse: .outlined
    case .mochi, .cherry, .aurora, .solstice, .lagoon, .rosewater, .ember: .tinted
    default: .soft
    }
  }

  var colors: [UInt32] {
    switch self {
    case .jukebox: [0x93BEF7, 0xD7B799, 0x6575B2]
    case .gruvbox: [0xFE8019, 0xB8BB26, 0xFB4934]
    case .nord: [0x88C0D0, 0xA3BE8C, 0x5E81AC]
    case .nocturne: [0xB399FF, 0xFF84B8, 0x6359DA]
    case .lagoon: [0x49DBBD, 0xFFE988, 0xF58070]
    case .mochi: [0xFF86B6, 0xF6CC82, 0xE88DAD]
    case .espresso: [0xC98A52, 0xF2D2A6, 0x744033]
    case .matcha: [0xA1BF50, 0xE4D87B, 0x487D59]
    case .indigo: [0x6575E6, 0xB9B1FF, 0x31529E]
    case .ember: [0xFF632F, 0xFCB946, 0xB33139]
    case .rosewater: [0xE896A8, 0xAEC7B4, 0xF3BCA0]
    case .alpine: [0x5DA19D, 0xC3DBE3, 0x2D645A]
    case .aurora: [0x37E4AB, 0x6FB9FF, 0xA272EA]
    case .cove: [0x49BDCF, 0xE7BD82, 0x326896]
    case .solstice: [0xF9BE33, 0xFF8753, 0xE7697A]
    case .plum: [0xA657A1, 0xE19DCE, 0x67386B]
    case .graphite: [0x818C98, 0xC1C6C6, 0x50535F]
    case .arcade: [0xFA55B5, 0x28D9F2, 0x7967FF]
    case .orchard: [0xEF9351, 0xA4B746, 0xB55736]
    case .twilight: [0x777AC7, 0xF39C7E, 0xB26CAD]
    case .haze: [0xA8B5C8, 0xD5B8CB, 0x908DB7]
    case .terrazzo: [0xD67758, 0x53A49B, 0xE7B955]
    case .tide: [0x408BDD, 0x63D0C9, 0x1C4E99]
    case .meadow: [0x61B575, 0xF2D85D, 0x88B3DF]
    case .cherry: [0xE6415B, 0xFF9B8D, 0x8F2142]
    case .eclipse: [0xF29847, 0xB8AD9E, 0x454259]
    }
  }

  func palette(dark: Bool) -> ThemePalette {
    switch self {
    case .jukebox:
      dark ? ThemePalette(0x121212, 0x222222, 0x36383E, 0xFFFFFF, 0xBDBDBD, 0xF7F7F7)
        : ThemePalette(0xFAFAFA, 0xEFEFEF, 0xFFFFFF, 0x000000, 0x464646, 0x181818)
    case .gruvbox:
      dark ? ThemePalette(0x282828, 0x3C3836, 0x514943, 0xFBF1C7, 0xD5C4A1, 0xFABD2F)
        : ThemePalette(0xFBF1C7, 0xEBDBB2, 0xFFF8DD, 0x282828, 0x665C54, 0x9D350C)
    case .nord:
      dark ? ThemePalette(0x242D3A, 0x344051, 0x465468, 0xECEFF4, 0xC3CFE2, 0x8FDBEC)
        : ThemePalette(0xEEF3FA, 0xD8E2EE, 0xFFFFFF, 0x242D3A, 0x4C6079, 0x116488)
    case .nocturne:
      dark ? ThemePalette(0x201A31, 0x312844, 0x45365D, 0xF6F0FF, 0xC9BDDC, 0xD0ADFF)
        : ThemePalette(0xF6F0FF, 0xE8DEF7, 0xFFFAFF, 0x302242, 0x68527B, 0x6835AF)
    case .lagoon:
      dark ? ThemePalette(0x082E30, 0x103E40, 0x225554, 0xEEF8F2, 0xACD4CF, 0x80EFCD)
        : ThemePalette(0xF1F9F2, 0xD9EEE6, 0xFFFFFF, 0x123530, 0x48645D, 0x09695B)
    case .mochi:
      dark ? ThemePalette(0x37212F, 0x4B2D40, 0x623953, 0xFFF0EE, 0xEFBDCD, 0xFFADC4)
        : ThemePalette(0xFFF2F1, 0xF9DFE4, 0xFFFAFA, 0x432330, 0x7C4A59, 0xAC295B)
    case .espresso:
      dark ? ThemePalette(0x271B17, 0x3A2A22, 0x51392D, 0xFFF1DF, 0xE2C4AC, 0xFFC389)
        : ThemePalette(0xF9F1E7, 0xEEE0CF, 0xFFFAF2, 0x342017, 0x644C3E, 0x853B16)
    case .matcha:
      dark ? ThemePalette(0x1A2314, 0x29341F, 0x39492A, 0xF5F8DE, 0xCADBA4, 0xC3E773)
        : ThemePalette(0xF3F7E6, 0xE3EBCD, 0xFCFFF1, 0x222D14, 0x505F37, 0x3D640F)
    case .indigo:
      dark ? ThemePalette(0x151C39, 0x242E51, 0x34416A, 0xF1F2FF, 0xBFCBFA, 0xA8BBFF)
        : ThemePalette(0xF0F2FF, 0xDFE4FA, 0xFCFCFF, 0x172145, 0x485579, 0x3244A4)
    case .ember:
      dark ? ThemePalette(0x2B1716, 0x402423, 0x59312D, 0xFFF2E4, 0xE7BAB0, 0xFFAB78)
        : ThemePalette(0xFFF3E9, 0xF9DFCE, 0xFFFAF6, 0x3F1F1B, 0x72473D, 0xA0320F)
    case .rosewater:
      dark ? ThemePalette(0x2B1F24, 0x402F35, 0x543F48, 0xFFF3F2, 0xE2C7CE, 0xFFAAB6)
        : ThemePalette(0xFCF3F1, 0xF3E2DF, 0xFFFBFB, 0x3B262E, 0x6C4B56, 0x953B53)
    case .alpine:
      dark ? ThemePalette(0x0E2521, 0x193832, 0x294C44, 0xECFBF6, 0xB9D8D0, 0x80E2BD)
        : ThemePalette(0xEFF7F4, 0xDAEAE4, 0xFBFFFE, 0x102C27, 0x405E59, 0x085F4D)
    case .aurora:
      dark ? ThemePalette(0x0D1A2B, 0x182B42, 0x25405C, 0xEDF9FF, 0xB0D3EA, 0x5FF3CB)
        : ThemePalette(0xEBF7FE, 0xD8E9F5, 0xF8FCFF, 0x10253F, 0x3D5671, 0x066451)
    case .cove:
      dark ? ThemePalette(0x102531, 0x1D3744, 0x2C4C5A, 0xF2F9FC, 0xB9D4DE, 0x7BDBFA)
        : ThemePalette(0xEBF7F9, 0xD5EBF1, 0xF8FEFF, 0x0F2A35, 0x385C68, 0x005E7B)
    case .solstice:
      dark ? ThemePalette(0x281E0E, 0x3D2E15, 0x543E1B, 0xFFF6D7, 0xE4CA98, 0xFFDA63)
        : ThemePalette(0xFFF7DD, 0xF6E8C0, 0xFFFDF1, 0x332509, 0x604E27, 0x804608)
    case .plum:
      dark ? ThemePalette(0x29192E, 0x3B2742, 0x523659, 0xFDF0FF, 0xE0BDDE, 0xF3A9F6)
        : ThemePalette(0xFAF0FA, 0xEFDFF2, 0xFFFBFF, 0x3A1D3D, 0x66486D, 0x832586)
    case .graphite:
      dark ? ThemePalette(0x1B1D20, 0x292D32, 0x3B4046, 0xF3F5F8, 0xC9CED6, 0xD5DEE9)
        : ThemePalette(0xF1F3F5, 0xE0E4E8, 0xFDFEFF, 0x1A2027, 0x4C5560, 0x3A4A5D)
    case .arcade:
      dark ? ThemePalette(0x150F2C, 0x271D46, 0x3B2965, 0xFCF1FF, 0xCBC1F8, 0xFF97DC)
        : ThemePalette(0xF6F0FF, 0xE7DEFB, 0xFFFAFF, 0x22163E, 0x554877, 0x971276)
    case .orchard:
      dark ? ThemePalette(0x252114, 0x37301C, 0x4D442B, 0xFFF5E2, 0xDACA9D, 0xFFA964)
        : ThemePalette(0xFCF5E6, 0xF2E6CB, 0xFFFDF6, 0x312709, 0x5F512D, 0x96400D)
    case .twilight:
      dark ? ThemePalette(0x1F1C37, 0x302B4A, 0x433B62, 0xFBF0FF, 0xD7C3E7, 0xFFAF97)
        : ThemePalette(0xF6F1FC, 0xE9E0F4, 0xFFFBFF, 0x2F2343, 0x594F72, 0x8A3B5A)
    case .haze:
      dark ? ThemePalette(0x232332, 0x343447, 0x46465B, 0xF6F4FF, 0xCBCBDD, 0xC2BFFF)
        : ThemePalette(0xF3F3F9, 0xE4E3EF, 0xFDFDFF, 0x28293D, 0x54556C, 0x574983)
    case .terrazzo:
      dark ? ThemePalette(0x27201E, 0x3A312C, 0x50433D, 0xFFF2E9, 0xE0C7B9, 0x80DDCC)
        : ThemePalette(0xFBF2EA, 0xEFE1D6, 0xFFFBF6, 0x33231D, 0x644F44, 0x086453)
    case .tide:
      dark ? ThemePalette(0x081D34, 0x102F4D, 0x1F4469, 0xEDF8FF, 0xB4D2F9, 0x87BCFF)
        : ThemePalette(0xEBF4FF, 0xD6E7FA, 0xF8FCFF, 0x122742, 0x385577, 0x0F56A0)
    case .meadow:
      dark ? ThemePalette(0x112617, 0x1D3926, 0x2B4D36, 0xEFFDEB, 0xBDDCBF, 0x82EB9E)
        : ThemePalette(0xEFF9EA, 0xDDEFD8, 0xFAFFF6, 0x14301C, 0x3D5F43, 0x0D642F)
    case .cherry:
      dark ? ThemePalette(0x2E111D, 0x451C2B, 0x5D273C, 0xFFF0F3, 0xF1BBCA, 0xFF94AD)
        : ThemePalette(0xFFF1F3, 0xFADDE3, 0xFFFAFB, 0x420F23, 0x734052, 0xA21440)
    case .eclipse:
      dark ? ThemePalette(0x0E0E15, 0x1D1D28, 0x2E2E3B, 0xFDF5F0, 0xCFC9CF, 0xFFD08D)
        : ThemePalette(0xF5F3F1, 0xE8E3E1, 0xFFFEFC, 0x1F1B24, 0x58515E, 0x82450D)
    }
  }
}

struct ThemePalette {
  let canvas, panel, raised, foreground, supporting, accent: UInt32

  init(_ canvas: UInt32, _ panel: UInt32, _ raised: UInt32, _ foreground: UInt32, _ supporting: UInt32, _ accent: UInt32) {
    self.canvas = canvas
    self.panel = panel
    self.raised = raised
    self.foreground = foreground
    self.supporting = supporting
    self.accent = accent
  }
}

enum ThemeMode: String, CaseIterable, Codable, Sendable {
  case system, light, dark
  var scheme: ColorScheme? {
    switch self {
    case .system: nil
    case .light: .light
    case .dark: .dark
    }
  }
}

struct ThemeMix: Equatable, Codable, Sendable {
  struct Point: Equatable, Codable, Sendable {
    var x, y: Double
    var color: UInt32

    var valid: Bool { (0...1).contains(x) && (0...1).contains(y) && color <= 0xFFFFFF }
  }
  static let maximum = 100.0
  static let defaultStrength = 10.0
  var points: [Point]

  init(points: [Point]) {
    self.points = points
  }

  init(_ preset: ThemePreset) {
    let colors = preset.colors
    points = [
      Point(x: 0.16, y: 0.27, color: colors[0]),
      Point(x: 0.82, y: 0.43, color: colors[1]),
      Point(x: 0.39, y: 0.83, color: colors[2]),
    ]
  }

  var valid: Bool {
    points.count == 3 && points.allSatisfy(\.valid)
  }
}

struct ThemeChoice: Equatable, Codable, Sendable {
  static let key = "appearance.collection.v1"
  var preset: ThemePreset
  var mode: ThemeMode = .system
  var albumColors = true
  var gradient = true
  var strength = ThemeMix.defaultStrength
  private var mixes: [String: ThemeMix] = [:]

  init(preset: ThemePreset = .jukebox) {
    self.preset = preset
  }

  var intensity: Double { gradient ? strength : 0 }

  var mix: ThemeMix {
    get { mixes[preset.rawValue] ?? ThemeMix(preset) }
    set { mixes[preset.rawValue] = newValue }
  }

  private enum CodingKeys: String, CodingKey {
    case preset, mode, gradient, strength, mixes, albumColors
  }

  private struct LegacyMix: Decodable, Sendable {
    let points: [ThemeMix.Point]
    let enabled: Bool
    let strength: Double
  }

  init(from decoder: Decoder) throws {
    let values = try decoder.container(keyedBy: CodingKeys.self)
    preset = try values.decode(ThemePreset.self, forKey: .preset)
    mode = try values.decode(ThemeMode.self, forKey: .mode)
    albumColors = try values.decodeIfPresent(Bool.self, forKey: .albumColors) ?? true
    let range = 0.0...ThemeMix.maximum
    if values.contains(.gradient) || values.contains(.strength) {
      gradient = try values.decode(Bool.self, forKey: .gradient)
      strength = try values.decode(Double.self, forKey: .strength)
      mixes = try values.decode([String: ThemeMix].self, forKey: .mixes)
    } else {
      let legacy = try values.decode([String: LegacyMix].self, forKey: .mixes)
      guard legacy.values.allSatisfy({ (1.0...26.0).contains($0.strength) }) else {
        throw DecodingError.dataCorruptedError(
          forKey: .mixes, in: values, debugDescription: "Invalid gradient strength")
      }
      let active = legacy[preset.rawValue]
      gradient = active?.enabled ?? (preset != .jukebox)
      strength = active?.strength ?? 14
      mixes = legacy.mapValues { ThemeMix(points: $0.points) }
    }
    guard range.contains(strength), mixes.count <= ThemePreset.allCases.count,
      mixes.allSatisfy({ ThemePreset(rawValue: $0.key) != nil && $0.value.valid })
    else {
      throw DecodingError.dataCorruptedError(forKey: .mixes, in: values, debugDescription: "Invalid theme mix")
    }
  }

  static func read(_ bytes: Data) -> ThemeChoice {
    guard !bytes.isEmpty, let choice = try? JSONDecoder().decode(Self.self, from: bytes)
    else { return Self() }
    return choice
  }
}

extension EnvironmentValues {
  @Entry var appTheme = ThemeChoice()
}
