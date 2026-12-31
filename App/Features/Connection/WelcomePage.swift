import SwiftUI

#if DEBUG
  #Preview("Welcome — first visit, invented covers") {
    NavigationStack {
      WelcomePage(firstVisit: true) { Text("Server address") }
    }
  }
#endif

struct SignInBrand: View {
  var size: CGFloat = 26

  var body: some View {
    HStack(spacing: 0) {
      Image(decorative: "JukeboxMark").resizable().scaledToFit()
        .frame(width: size * 1.04, height: size * 1.04)
      Text("Jukebox").font(.system(size: size, weight: .bold)).tracking(-size * 0.037)
    }
    .foregroundStyle(AppColor.foreground)
    .fixedSize().accessibilityElement(children: .combine)
  }
}

struct WelcomePage<Content: View>: View {
  let firstVisit: Bool
  @ViewBuilder let content: () -> Content

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: AppSpacing.group) {
        if firstVisit {
          VStack(spacing: 40) {
            SignInBrand(size: 52).frame(height: 55).padding(.trailing, AppSpacing.inset)
            Image(decorative: "WelcomeCollection").resizable().scaledToFit()
              .padding(-30).frame(maxWidth: 330)
          }.frame(maxWidth: .infinity).padding(.bottom, AppSpacing.detail)
        }
        Text("Connect to Jellyfin").font(.largeTitle.weight(.semibold)).tracking(-1.25)
          .accessibilityAddTraits(.isHeader)
        Text("One place for your music, movies, photos and books.")
          .font(.callout).foregroundStyle(AppColor.supporting)
          .frame(maxWidth: 325, alignment: .leading).padding(.bottom, AppSpacing.group)
        content()
      }
      .padding(.horizontal, AppSpacing.wide - AppSpacing.detail)
      .padding(.vertical, AppSpacing.wide - AppSpacing.hair)
      .frame(maxWidth: AppSize.formWidth, alignment: .leading).frame(maxWidth: .infinity)
    }
    .scrollDismissesKeyboard(.interactively).themeCanvas()
    .toolbarVisibility(.hidden, for: .navigationBar)
  }
}

extension EnvironmentValues {
  @Entry var leaveSample: DismissAction? = nil
}

struct SampleLibrary: View {
  let source: URL
  @State private var sample: PlayerStore?
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    Group {
      if let sample, let browser = sample.browser {
        BrowserShell(store: sample, browser: browser)
          .environment(\.musicTextStore, sample)
          .environment(\.leaveSample, dismiss)
      } else if let message = sample?.error {
        ContentUnavailableView {
          Text("Sample unavailable")
        } description: {
          Text(message)
        } actions: {
          Button("Back to sign-in", action: close)
        }
      } else {
        ProgressView("Opening sample library")
      }
    }
    .interactiveDismissDisabled()
    .task {
      guard sample == nil else { return }
      let owner = PlayerStore.sample()
      sample = owner
      await owner.enterFixture(service: FixtureCatalog(source: source, singleLibrary: true, longAlbum: true))
    }
  }

  private func close() {
    sample?.addConnection()
    dismiss()
  }
}
