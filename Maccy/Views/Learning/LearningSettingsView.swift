import Defaults
import SwiftUI

enum SettingsV2Tab: String, CaseIterable, Identifiable {
  case general = "general"
  case capture = "capture"
  case learning = "learning"
  case reviewAndData = "reviewAndData"

  var id: String { rawValue }

  var localizedTitle: String {
    switch self {
    case .general: return NSLocalizedString("Settings", comment: "")
    case .capture: return NSLocalizedString("Capture", comment: "")
    case .learning: return NSLocalizedString("Lexicons", comment: "")
    case .reviewAndData: return NSLocalizedString("Review Plan", comment: "")
    }
  }

  var systemImage: String {
    switch self {
    case .general: return "slider.horizontal.3"
    case .capture: return "record.circle"
    case .learning: return "graduationcap"
    case .reviewAndData: return "chart.bar.xaxis"
    }
  }
}

/// 设置系统 V2 主容器：带标签的顶部胶囊分段栏 + 独立滚动内容区。
struct LearningSettingsView: View {
  var onStartWordbook: (() -> Void)? = nil
  var onStartReview: (() -> Void)? = nil
  var dailyReviewPlan: DailyReviewPlan? = nil
  var onRefreshDailyReview: (() -> Void)? = nil

  @Environment(\.learningVisualStyle) private var visualStyle
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Default(.learningWindowSurface) private var windowSurface
  @Default(.learningGlassUsesLightAppearance) private var glassUsesLightAppearance
  @State private var selectedTab: SettingsV2Tab = .general

  private var backdrop: Color {
    _ = (windowSurface, glassUsesLightAppearance)
    return LearningTheme.detailCanvasBackground(for: visualStyle)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 10) {
        Text(NSLocalizedString("Settings", comment: ""))
          .font(.system(size: 16, weight: .semibold))
          .foregroundStyle(LearningTheme.primaryText(for: visualStyle))
        Spacer(minLength: 12)
        LearningSegmentedControl(
          options: SettingsV2Tab.allCases,
          selection: $selectedTab,
          title: \.localizedTitle,
          image: { $0.systemImage }
        )
      }
      .padding(.horizontal, 24)
      .padding(.top, 16)
      .padding(.bottom, 14)

      Group {
        switch selectedTab {
        case .general:
          GeneralSettingsPage()
            .transition(.opacity)
        case .capture:
          CaptureSettingsPage()
            .transition(.opacity)
        case .learning:
          LearningSettingsPage(
            onStartWordbook: onStartWordbook,
            dailyReviewPlan: dailyReviewPlan
          )
          .transition(.opacity)
        case .reviewAndData:
          ReviewDataSettingsPage(
            onStartReview: onStartReview,
            dailyReviewPlan: dailyReviewPlan,
            onRefreshDailyReview: onRefreshDailyReview
          )
          .transition(.opacity)
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .animation(LearningMotion.resolve(LearningMotion.navigation, reduceMotion: reduceMotion), value: selectedTab)
    }
    .background(backdrop)
    .onAppear {
      SettingsMigrationV2.migrateIfNeeded()
      onRefreshDailyReview?()
    }
    .onChange(of: selectedTab) { _, newTab in
      if newTab == .learning || newTab == .reviewAndData {
        onRefreshDailyReview?()
      }
    }
  }
}

#Preview(NSLocalizedString("Settings System V2", comment: "")) {
  LearningSettingsView()
    .frame(width: 820, height: 640)
}
