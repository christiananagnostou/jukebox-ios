import SwiftUI

#if DEBUG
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
    VStack { Skeleton().frame(height: AppSize.target) }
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
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(Text(label))
      .allowsHitTesting(false)
  }
}
