import SwiftUI

enum SettingsV2Tab: String, CaseIterable, Identifiable {
  case general = "设置"
  case capture = "捕获"
  case learning = "词库"
  case reviewAndData = "复习计划"

  var id: String { rawValue }
  var localizedTitle: String { NSLocalizedString(rawValue, comment: "") }

  var systemImage: String {
    switch self {
    case .general: return "slider.horizontal.3"
    case .capture: return "record.circle"
    case .learning: return "graduationcap"
    case .reviewAndData: return "chart.bar.xaxis"
    }
  }
}

/// 设置系统 V2 主容器：四页独立 Tab 改为左侧固定纵向图标导航，主内容区独立滚动。
struct LearningSettingsView: View {
  var onStartWordbook: (() -> Void)? = nil
  var onStartReview: (() -> Void)? = nil
  var dailyReviewPlan: DailyReviewPlan? = nil
  var onRefreshDailyReview: (() -> Void)? = nil

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var selectedTab: SettingsV2Tab = .general

  private let railLeading: CGFloat = 16
  private let railWidth: CGFloat = 42
  private var contentLeadingInset: CGFloat { railLeading + railWidth + 4 }

  var body: some View {
    ZStack(alignment: .leading) {
      settingsContent

      verticalTabRail
        // 填充可视区域后按 leading（垂直居中）对齐，等价于固定定位的 top: 50% + translateY(-50%)。
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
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

  private var settingsContent: some View {
    VStack(alignment: .leading, spacing: 0) {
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
      // 页面切换过渡统一使用 navigation token。
    }
    // 为悬浮导航预留横向空间，避免遮挡正文、卡片与左侧 Sidebar。
    .padding(.leading, contentLeadingInset)
  }

  private var verticalTabRail: some View {
    LearningSegmentedControl(
      options: SettingsV2Tab.allCases,
      selection: $selectedTab,
      title: \.localizedTitle,
      image: { $0.systemImage },
      vertical: true
    )
    .padding(.leading, railLeading)
  }
}

#Preview(NSLocalizedString("Settings System V2", comment: "")) {
  LearningSettingsView()
    .frame(width: 820, height: 640)
}
