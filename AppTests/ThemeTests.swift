import SwiftUI
import XCTest
@testable import Jukebox

final class ThemeTests: XCTestCase {
  @MainActor private final class IconApplication: ThemeIconApplication {
    var supportsAlternateIcons = true
    var alternateIconName: String?
    var requests: [String?] = []
    var whileApplying: (() async throws -> Void)?

    func setAlternateIconName(_ name: String?) async throws {
      requests.append(name)
      let hook = whileApplying
      whileApplying = nil
      try await hook?()
      alternateIconName = name
    }
  }

  @MainActor func testCompiledIconsMatchAllPresetsOnPhoneAndPad() throws {
    let expected = Set(ThemePreset.allCases.compactMap(\.iconName))
    XCTAssertNil(ThemePreset.jukebox.iconName)
    XCTAssertEqual(expected.count, ThemePreset.allCases.count - 1)
    let data = try Data(contentsOf: Bundle.main.bundleURL.appending(path: "Info.plist"))
    let plist = try PropertyListSerialization.propertyList(from: data, format: nil)
    let info = try XCTUnwrap(plist as? [String: Any])
    for key in ["CFBundleIcons", "CFBundleIcons~ipad"] {
      let icons = try XCTUnwrap(info[key] as? [String: Any], key)
      let primary = try XCTUnwrap(icons["CFBundlePrimaryIcon"] as? [String: Any])
      XCTAssertEqual(primary["CFBundleIconName"] as? String, "AppIcon")
      let alternates = try XCTUnwrap(icons["CFBundleAlternateIcons"] as? [String: Any])
      XCTAssertEqual(Set(alternates.keys), expected)
    }
    for preset in ThemePreset.allCases {
      let image = try XCTUnwrap(UIImage(named: preset.iconPreview), preset.rawValue)
      XCTAssertEqual(image.size.width, image.size.height)
      XCTAssertGreaterThanOrEqual(image.size.width * image.scale, AppSize.largeControl * 3)
    }
  }

  @MainActor func testIconChangesOnlyWhenNeededAndRestoresPrimary() async {
    let app = IconApplication()
    let icon = ThemeIcon(application: app)
    XCTAssertEqual(icon.status(for: .mochi), .unmatched)
    await icon.match(.jukebox)
    XCTAssertTrue(app.requests.isEmpty)
    await icon.match(.mochi)
    await icon.match(.mochi)
    XCTAssertEqual(icon.status(for: .mochi), .matched)
    await icon.match(.jukebox)
    XCTAssertEqual(app.requests, ["IconMochi", nil])
    XCTAssertEqual(icon.status(for: .jukebox), .matched)
  }

  @MainActor func testUnavailableAndRejectedIconsCanBeRetried() async {
    let app = IconApplication()
    app.alternateIconName = "IconMochi"
    app.supportsAlternateIcons = false
    let icon = ThemeIcon(application: app)
    await icon.match(.nord)
    XCTAssertTrue(app.requests.isEmpty)
    XCTAssertEqual(icon.status(for: .nord), .unavailable)
    app.supportsAlternateIcons = true
    app.whileApplying = { throw CocoaError(.userCancelled) }
    await icon.match(.nord)
    XCTAssertEqual(app.alternateIconName, "IconMochi")
    XCTAssertEqual(icon.status(for: .nord), .unmatched)
    await icon.match(.nord)
    XCTAssertEqual(app.requests, ["IconNord", "IconNord"])
    XCTAssertEqual(icon.status(for: .nord), .matched)
  }

  @MainActor func testLatestPresetWinsWhileIconChangeIsInFlight() async {
    let app = IconApplication()
    let icon = ThemeIcon(application: app)
    app.whileApplying = {
      XCTAssertEqual(icon.status(for: .mochi), .updating)
      await icon.match(.nord)
      await icon.match(.jukebox)
      XCTAssertEqual(app.requests, ["IconMochi"])
    }
    await icon.match(.mochi)
    XCTAssertEqual(app.requests, ["IconMochi", nil])
    XCTAssertEqual(icon.status(for: .jukebox), .matched)
  }

  func testFreshCollectionStartsAtTenPercentForEveryPreset() {
    var choice = ThemeChoice.read(Data())
    XCTAssertEqual(choice.preset, .jukebox)
    XCTAssertEqual(choice.mode, .system)
    XCTAssertEqual(ThemePreset.allCases.count, 24)
    for preset in ThemePreset.allCases {
      choice.preset = preset
      XCTAssertTrue(choice.gradient)
      XCTAssertEqual(choice.intensity, 10)
      XCTAssertEqual(Set(preset.colors).count, 3)
      XCTAssertEqual(choice.mix.points.map(\.color), preset.colors)
      XCTAssertTrue(choice.mix.valid)
    }
  }

  func testPresetChangesKeepAppearanceAndGradientButRestoreTheirOwnPoints() throws {
    var choice = ThemeChoice(preset: .lagoon)
    choice.mode = .dark
    choice.mix.points[1].color = 0x42BCDB
    choice.mix.points[1].x = 0.37
    choice.strength = 21
    choice.gradient = false
    for preset in ThemePreset.allCases {
      choice.preset = preset
      XCTAssertEqual(choice.mode, .dark)
      XCTAssertFalse(choice.gradient)
      XCTAssertEqual(choice.strength, 21)
      XCTAssertEqual(choice.intensity, 0)
    }
    choice.preset = .eclipse
    XCTAssertEqual(choice.mix, ThemeMix(.eclipse))
    var restored = ThemeChoice.read(try JSONEncoder().encode(choice))
    XCTAssertEqual(restored, choice)
    restored.gradient = true
    restored.preset = .lagoon
    XCTAssertEqual(restored.intensity, 21)
    XCTAssertEqual(restored.mix.points[1].color, 0x42BCDB)
    XCTAssertEqual(restored.mix.points[1].x, 0.37)
    restored.mix = ThemeMix(.lagoon)
    XCTAssertEqual(restored.intensity, 21)
  }

  func testBuild172MigrationUsesActiveGradientAndPreservesOtherPointEdits() throws {
    let legacy = """
      {"preset":"nord","mode":"light","mixes":{
        "nord":{"enabled":false,"strength":22,"points":[
          {"x":0.1,"y":0.2,"color":1},{"x":0.4,"y":0.5,"color":2},{"x":0.7,"y":0.8,"color":3}]},
        "jukebox":{"enabled":true,"strength":17,"points":[
          {"x":0.3,"y":0.1,"color":4},{"x":0.9,"y":0.3,"color":5},{"x":0.1,"y":0.6,"color":6}]}
      }}
      """
    var choice = ThemeChoice.read(Data(legacy.utf8))
    XCTAssertEqual(choice.preset, .nord)
    XCTAssertEqual(choice.mode, .light)
    XCTAssertEqual(choice.mix.points[0].x, 0.1)
    XCTAssertEqual(choice.mix.points.map(\.color), [1, 2, 3])
    choice.preset = .jukebox
    XCTAssertEqual(choice.intensity, 0)
    XCTAssertEqual(choice.strength, 22)
    XCTAssertEqual(choice.mix.points[2].y, 0.6)
    XCTAssertEqual(choice.mix.points.map(\.color), [4, 5, 6])
    choice.gradient = true
    choice.preset = .eclipse
    XCTAssertEqual(choice.intensity, 22)
    XCTAssertEqual(choice.mix, ThemeMix(.eclipse))
    let data = try JSONEncoder().encode(choice)
    XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("enabled"))
    XCTAssertEqual(ThemeChoice.read(data), choice)
  }

  func testBuild174PreservesCustomMixWhenOpeningNewSettings() {
    let old = """
      {"preset":"arcade","mode":"light","gradient":false,"strength":26,
      "mixes":{"arcade":{"points":[
        {"x":0.3,"y":0.1,"color":4},{"x":0.9,"y":0.3,"color":5},{"x":0.1,"y":0.6,"color":6}]}}}
      """
    let choice = ThemeChoice.read(Data(old.utf8))
    XCTAssertEqual(choice.preset, .arcade)
    XCTAssertEqual(choice.strength, 26)
    XCTAssertEqual(choice.mode, .light)
    XCTAssertFalse(choice.gradient)
    XCTAssertTrue(choice.albumColors)
    XCTAssertEqual(choice.mix.points.map(\.color), [4, 5, 6])
  }

  func testRetiredBluePalettesCarryTheActiveMixAndGlobalPreferencesForward() throws {
    var choice = ThemeChoice(preset: .mochi)
    choice.mix.points[0].color = 123
    choice.preset = .nord
    choice.mix.points[0].color = 456
    choice.preset = .espresso
    choice.mix.points[0].color = 789
    choice.preset = .mochi
    choice.albumColors = false
    choice.mode = .dark
    choice.strength = 67
    let encoded = String(decoding: try JSONEncoder().encode(choice), as: UTF8.self)
    for (old, target) in [("cove", ThemePreset.nord), ("tide", .indigo)] {
      let data = Data(encoded.replacingOccurrences(of: "mochi", with: old).utf8)
      var restored = try JSONDecoder().decode(ThemeChoice.self, from: data)
      XCTAssertEqual(restored.preset, target)
      XCTAssertEqual(restored.mix.points[0].color, 123)
      if target == .nord {
        let saved = try JSONEncoder().encode(restored)
        let values = try XCTUnwrap(try JSONSerialization.jsonObject(with: saved) as? [String: Any])
        let mixes = try XCTUnwrap(values["mixes"] as? [String: Any])
        let retired = try JSONDecoder().decode(ThemeMix.self, from: JSONSerialization.data(
          withJSONObject: XCTUnwrap(mixes[old])))
        XCTAssertEqual(retired.points[0].color, 456)
      }
      XCTAssertEqual(restored.mode, .dark)
      XCTAssertEqual(restored.strength, 67)
      XCTAssertFalse(restored.albumColors)
      restored.preset = .espresso
      XCTAssertEqual(restored.mix.points[0].color, 789)
      XCTAssertEqual(try JSONDecoder().decode(ThemeChoice.self, from: JSONEncoder().encode(restored)), restored)
    }
  }

  func testInactiveRetiredMixLeavesSelectedDefaultPaletteUnchanged() throws {
    for (retired, selected) in [("cove", ThemePreset.nord), ("tide", .indigo)] {
      var choice = ThemeChoice(preset: .mochi)
      choice.mix.points[0].color = 123
      choice.preset = selected
      let json = String(decoding: try JSONEncoder().encode(choice), as: UTF8.self)
      let data = Data(json.replacingOccurrences(of: "mochi", with: retired).utf8)
      let restored = try JSONDecoder().decode(ThemeChoice.self, from: data)
      XCTAssertEqual(restored.preset, selected)
      XCTAssertEqual(restored.mix, ThemeMix(selected))
      XCTAssertEqual(try JSONDecoder().decode(ThemeChoice.self, from: JSONEncoder().encode(restored)), restored)
    }
  }

  func testFullRangeAlbumOverrideAndResetAreIndependent() throws {
    var choice = ThemeChoice(preset: .aurora)
    choice.mix.points[1].color = 0
    choice.mode = .dark
    choice.albumColors = false
    for strength in [0.0, 26, 75, 100] {
      choice.strength = strength
      for enabled in [false, true] {
        choice.gradient = enabled
        let decoded = ThemeChoice.read(try JSONEncoder().encode(choice))
        XCTAssertEqual(decoded, choice)
        XCTAssertEqual(decoded.intensity, enabled ? strength : 0)
      }
    }
    choice = ThemeChoice()
    XCTAssertTrue(choice.albumColors)
    XCTAssertEqual(choice.strength, 10)
    XCTAssertTrue(choice.gradient)
    XCTAssertEqual(choice.mode, .system)
    XCTAssertEqual(choice.preset, .jukebox)
    choice.preset = .aurora
    XCTAssertEqual(choice.mix, ThemeMix(.aurora))
  }

  func testBuild172WithoutEditsPreservesItsOldDefaults() {
    for preset in ["jukebox", "gruvbox", "nord", "nocturne", "lagoon", "mochi"] {
      let legacy = #"{"preset":"\#(preset)","mode":"system","mixes":{}}"#
      var choice = ThemeChoice.read(Data(legacy.utf8))
      XCTAssertEqual(choice.preset.rawValue, preset)
      XCTAssertEqual(choice.gradient, preset != "jukebox")
      choice.preset = .cherry
      XCTAssertEqual(choice.gradient, preset != "jukebox")
      XCTAssertEqual(choice.strength, 14)
    }
  }

  func testInvalidMixFallsBackToDefaultEvenWhenAnotherThemeIsActive() throws {
    XCTAssertEqual(ThemeChoice.read(Data("broken".utf8)), ThemeChoice())
    let edits: [(inout ThemeMix) -> Void] = [
      { $0.points.removeLast() }, { $0.points[0].x = -0.01 },
      { $0.points[2].color = 0x1000000 }
    ]
    let incomplete = #"{"preset":"tide","mode":"dark","gradient":false,"mixes":{}}"#
    XCTAssertEqual(ThemeChoice.read(Data(incomplete.utf8)), ThemeChoice())
    for strength in [-1.0, ThemeMix.maximum + 1] {
      var choice = ThemeChoice(preset: .espresso)
      choice.strength = strength
      XCTAssertEqual(ThemeChoice.read(try JSONEncoder().encode(choice)), ThemeChoice())
    }
    for change in edits {
      var choice = ThemeChoice(preset: .gruvbox)
      change(&choice.mix)
      choice.preset = .nord
      XCTAssertEqual(ThemeChoice.read(try JSONEncoder().encode(choice)), ThemeChoice())
    }
  }

  @MainActor func testAllThemesKeepReadableTextOnSurfacesAndStrongestGradient() {
    func luminance(_ color: Color, _ environment: EnvironmentValues) -> Double {
      let c = color.resolve(in: environment)
      return Double(c.linearRed) * 0.2126 + Double(c.linearGreen) * 0.7152 + Double(c.linearBlue) * 0.0722
    }
    var environment = EnvironmentValues()
    for preset in ThemePreset.allCases {
      for scheme in [ColorScheme.dark, .light] {
        environment.colorScheme = scheme
        var choice = ThemeChoice(preset: preset)
        let samples = (preset.colors + [0xFFFFFF, 0, 0xFF0000, 0x00FF00, 0x0000FF]).map {
          Color(ThemeWash.readable(Color(rgb: $0).resolve(in: environment), on: scheme))
        }
        for amount in [0.0, ThemeMix.defaultStrength, 14, 26, 50, 75, ThemeMix.maximum] {
          choice.gradient = amount > 0
          if amount > 0 { choice.strength = amount }
          environment.appTheme = choice
          let gradients = samples.map { AppColor.canvas.mix(with: $0, by: amount / 100, in: .device) }
          for series in [AppColor.phoneTime, AppColor.desktopTime] {
            for surface in [AppColor.canvas, AppColor.panel] + gradients {
              let ink = luminance(series, environment)
              let base = luminance(surface, environment)
              XCTAssertGreaterThanOrEqual((max(ink, base) + 0.05) / (min(ink, base) + 0.05), 3,
                "Chart \(preset) \(scheme) \(series)")
            }
          }
          for surface in [AppColor.panel, AppColor.raised, AppColor.canvas] + gradients {
            let base = luminance(surface, environment)
            for text in [AppColor.foreground, AppColor.supporting, AppColor.tint] {
              let ink = luminance(text, environment)
              let contrast = (max(ink, base) + 0.05) / (min(ink, base) + 0.05)
              XCTAssertGreaterThanOrEqual(contrast, 4.5, "\(preset) \(scheme) \(amount) \(surface) \(text)")
            }
          }
        }
      }
    }
  }
}
