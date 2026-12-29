import SwiftUI

#if DEBUG
  #Preview("Loading — rows reserve their space with one announcement") {
    VStack {
      Skeleton.rows("Loading filters", count: 4)
      LoadingText(label: "Loading description")
    }.pagePadding()
  }

  #Preview("Loading status — one accessible row") {
    VStack {
      Skeleton.status("Searching subfolders")
      Skeleton.status("Checking destination")
    }.pagePadding()
  }
#endif

struct Skeleton: View {
  var radius: CGFloat = 4
  var body: some View {
    RoundedRectangle(cornerRadius: radius).fill(AppColor.placeholder)
      .accessibilityHidden(true)
  }

  static func status(_ label: LocalizedStringKey) -> some View {
    rows(label, count: 1)
  }

  static func rows(_ label: LocalizedStringKey, count: Int, height: CGFloat = AppSize.target,
    spacing: CGFloat = AppSpacing.block
  ) -> some View {
    VStack(spacing: spacing) {
      ForEach(0..<count, id: \.self) { _ in Skeleton().frame(height: height) }
    }.loadingPlaceholder(label)
  }
}

extension View {
  func loadingPlaceholder(_ label: LocalizedStringKey) -> some View {
    allowsHitTesting(false)
      .accessibilityElement(children: .ignore).accessibilityLabel(label)
  }
}

struct LoadingText: View {
  let label: LocalizedStringKey
  var lines = 3
  @ScaledMetric(relativeTo: .body) private var height = 11
  var body: some View {
    VStack(alignment: .leading, spacing: AppSpacing.compact) {
      ForEach(0..<lines, id: \.self) { index in
        Skeleton().frame(height: height)
          .padding(.trailing, index == lines - 1 ? 82 : AppSpacing.block)
      }
    }.padding(.vertical, AppSpacing.compact)
      .loadingPlaceholder(label)
  }
}
