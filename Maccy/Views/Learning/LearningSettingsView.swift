import AppKit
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

/// 独立设置窗口的导航项：左侧固定宽度图标导航。
enum StandaloneSettingsSection: String, CaseIterable, Identifiable {
  case appearance
  case shortcuts
  case capture
  case lexicons
  case reviewPlan
  case integrations
  case about

  var id: String { rawValue }

  var localizedTitle: String {
    switch self {
    case .appearance: return NSLocalizedString("Appearance", comment: "")
    case .shortcuts: return NSLocalizedString("Shortcuts", comment: "")
    case .capture: return NSLocalizedString("Capture", comment: "")
    case .lexicons: return NSLocalizedString("Lexicons", comment: "")
    case .reviewPlan: return NSLocalizedString("Review Plan", comment: "")
    case .integrations: return NSLocalizedString("Integrations", comment: "")
    case .about: return NSLocalizedString("About", comment: "")
    }
  }

  var systemImage: String {
    switch self {
    case .appearance: return "paintpalette"
    case .shortcuts: return "keyboard"
    case .capture: return "record.circle"
    case .lexicons: return "graduationcap"
    case .reviewPlan: return "calendar.badge.clock"
    case .integrations: return "puzzlepiece.extension"
    case .about: return "info.circle"
    }
  }

  var isAnchoredToBottom: Bool { self == .about }
}

/// 设置系统 V2 主容器：支持嵌入主窗口与独立双栏设置窗口两种布局。
/// 独立窗口：左侧固定宽度图标导航栏（底部锚定关于）+ 右侧大标题与分组卡片滚动区。
struct LearningSettingsView: View {
  var onStartWordbook: (() -> Void)? = nil
  var onStartReview: (() -> Void)? = nil
  var dailyReviewPlan: DailyReviewPlan? = nil
  var onRefreshDailyReview: (() -> Void)? = nil
  var useStandaloneLayout: Bool = true
  @Binding var standaloneSelection: StandaloneSettingsSection

  @Environment(\.learningVisualStyle) private var visualStyle
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Default(.learningWindowSurface) private var windowSurface
  @Default(.learningGlassUsesLightAppearance) private var glassUsesLightAppearance
  @State private var selectedTab: SettingsV2Tab = .general
  @State private var embeddedPageSelection: StandaloneSettingsSection = .appearance

  init(
    onStartWordbook: (() -> Void)? = nil,
    onStartReview: (() -> Void)? = nil,
    dailyReviewPlan: DailyReviewPlan? = nil,
    onRefreshDailyReview: (() -> Void)? = nil,
    useStandaloneLayout: Bool = true,
    standaloneSelection: Binding<StandaloneSettingsSection>? = nil
  ) {
    self.onStartWordbook = onStartWordbook
    self.onStartReview = onStartReview
    self.dailyReviewPlan = dailyReviewPlan
    self.onRefreshDailyReview = onRefreshDailyReview
    self.useStandaloneLayout = useStandaloneLayout
    self._standaloneSelection = standaloneSelection ?? .constant(.appearance)
  }

  private var backdrop: Color {
    _ = (windowSurface, glassUsesLightAppearance)
    return LearningTheme.detailCanvasBackground(for: visualStyle)
  }

  private var usesWindowGlass: Bool {
    windowSurface == .glass
  }

  private var activeSelection: StandaloneSettingsSection {
    useStandaloneLayout ? standaloneSelection : embeddedPageSelection
  }

  private var activeSelectionBinding: Binding<StandaloneSettingsSection> {
    useStandaloneLayout
      ? $standaloneSelection
      : Binding(get: { embeddedPageSelection }, set: { embeddedPageSelection = $0 })
  }

  var body: some View {
    if useStandaloneLayout {
      standaloneLayout
    } else {
      embeddedLayout
    }
  }

  // MARK: - Standalone Two-Column Layout

  private var standaloneLayout: some View {
    HStack(spacing: 0) {
      standaloneSidebar
        .frame(width: 196)

      Rectangle()
        .fill(LearningTheme.columnSeparatorColor(for: visualStyle))
        .frame(width: 0.5)

      standaloneContent
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    .background(LearningCanvasBackdrop(style: visualStyle).ignoresSafeArea())
    .environment(\.learningVisualStyle, visualStyle)
    .tint(LearningTheme.primaryAccent(for: visualStyle))
    .accentColor(LearningTheme.primaryAccent(for: visualStyle))
    .preferredColorScheme(LearningTheme.prefersLightBackdropText(for: visualStyle) ? .light : .dark)
    .onAppear {
      SettingsMigrationV2.migrateIfNeeded()
      onRefreshDailyReview?()
    }
    .onChange(of: activeSelection) { _, newValue in
      if newValue == .lexicons || newValue == .reviewPlan {
        onRefreshDailyReview?()
      }
    }
  }

  private var standaloneSidebar: some View {
    let topSections = StandaloneSettingsSection.allCases.filter { !$0.isAnchoredToBottom }
    let bottomSections = StandaloneSettingsSection.allCases.filter(\.isAnchoredToBottom)

    return VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 8) {
        Image(systemName: "gearshape.fill")
          .font(LearningFont.pt13Semibold)
          .foregroundStyle(LearningTheme.sectionAccent(for: visualStyle))
        Text(NSLocalizedString("Settings", comment: ""))
          .font(LearningFont.sectionTitle)
          .foregroundStyle(LearningTheme.primaryText(for: visualStyle))
      }
      .padding(.horizontal, 14)
      .padding(.top, 14)
      .padding(.bottom, 10)

      VStack(alignment: .leading, spacing: 3) {
        ForEach(topSections) { section in
          standaloneSidebarRow(section)
        }
      }
      .padding(.horizontal, 8)
      .padding(.top, 4)

      Spacer(minLength: 16)

      VStack(alignment: .leading, spacing: 3) {
        Rectangle()
          .fill(LearningTheme.columnSeparatorColor(for: visualStyle))
          .frame(height: 0.5)
          .padding(.horizontal, 8)
          .padding(.bottom, 5)

        ForEach(bottomSections) { section in
          standaloneSidebarRow(section)
        }
      }
      .padding(.horizontal, 8)
      .padding(.bottom, 10)
    }
    .background(LearningTheme.sidebarBackground(for: visualStyle))
  }

  private func standaloneSidebarRow(_ section: StandaloneSettingsSection) -> some View {
    let isSelected = activeSelection == section
    let accent = LearningTheme.sectionAccent(for: visualStyle)
    let rowShape = RoundedRectangle(cornerRadius: 7, style: .continuous)
    let foreground = isSelected
      ? accent
      : LearningTheme.primaryText(for: visualStyle).opacity(0.76)

    return Button {
      withAnimation(LearningMotion.resolve(LearningMotion.navigation, reduceMotion: reduceMotion)) {
        activeSelectionBinding.wrappedValue = section
      }
    } label: {
      HStack(spacing: 9) {
        Image(systemName: section.systemImage)
          .font(isSelected ? LearningFont.pt12p5Semibold : LearningFont.pt12p5)
          .foregroundStyle(isSelected ? accent : LearningTheme.secondaryText(for: visualStyle))
          .frame(width: 18)
        Text(section.localizedTitle)
          .font(isSelected ? LearningFont.pt13Semibold : LearningFont.pt13Medium)
          .foregroundStyle(foreground)
          .lineLimit(1)
        Spacer(minLength: 0)
      }
      .padding(.horizontal, 9)
      .padding(.vertical, 7)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background {
        if isSelected {
          rowShape
            .fill(LearningTheme.sidebarSelectedFill(for: visualStyle))
            .overlay(
              rowShape.strokeBorder(
                LearningTheme.sidebarSelectedBorder(for: visualStyle),
                lineWidth: LearningTheme.thinBorderWidth
              )
            )
        }
      }
      .contentShape(rowShape)
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(isSelected ? .isSelected : [])
  }

  private var standaloneContent: some View {
    ScrollView(.vertical) {
      VStack(alignment: .leading, spacing: 16) {
        HStack(alignment: .center, spacing: 10) {
          VStack(alignment: .leading, spacing: 3) {
            Text(activeSelection.localizedTitle)
              .font(LearningFont.pageTitle)
              .foregroundStyle(LearningTheme.primaryText(for: visualStyle))
            Text(activeSelectionSubtitle)
              .font(LearningFont.pt12p5Medium)
              .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
          }
          Spacer(minLength: 12)
        }
        .padding(.top, 8)
        .padding(.bottom, 2)

        standaloneContentBody
      }
      .frame(maxWidth: 760, alignment: .leading)
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, 24)
      .padding(.bottom, 28)
    }
    .scrollIndicators(.never)
    .tint(LearningTheme.primaryAccent(for: visualStyle))
    .environment(\.settingsEmbeddedScroll, true)
  }

  private var activeSelectionSubtitle: String {
    switch activeSelection {
    case .appearance: return NSLocalizedString("Tone, window material, background and accent color", comment: "")
    case .shortcuts: return NSLocalizedString("Global capture and learning window shortcuts", comment: "")
    case .capture: return NSLocalizedString("Capture methods, intake rules, app scope and filters", comment: "")
    case .lexicons: return NSLocalizedString("Study sources, daily plan, priorities and AI definitions", comment: "")
    case .reviewPlan: return NSLocalizedString("Review plan, study timer, backup and export", comment: "")
    case .integrations:
      return NSLocalizedString(
        "System permissions, launch options, CLI tool and notifications",
        comment: ""
      )
    case .about: return NSLocalizedString("Version, updates and product information", comment: "")
    }
  }

  @ViewBuilder
  private var standaloneContentBody: some View {
    switch activeSelection {
    case .appearance:
      GeneralSettingsPage(scope: .appearance)
    case .shortcuts:
      GeneralSettingsPage(scope: .shortcuts)
    case .capture:
      CaptureSettingsPage()
    case .lexicons:
      LearningSettingsPage(
        onStartWordbook: onStartWordbook,
        dailyReviewPlan: dailyReviewPlan
      )
    case .reviewPlan:
      ReviewDataSettingsPage(
        onStartReview: onStartReview,
        dailyReviewPlan: dailyReviewPlan,
        onRefreshDailyReview: onRefreshDailyReview
      )
    case .integrations:
      GeneralSettingsPage(scope: .integrations)
    case .about:
      GeneralSettingsPage(scope: .about)
    }
  }

  // MARK: - Embedded Fallback Layout

  private var embeddedLayout: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 10) {
        Text(NSLocalizedString("Settings", comment: ""))
          .font(LearningFont.pageTitle)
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

      // 用 ZStack 叠放新旧页面，避免 Group + switch 交叉淡入时两页同时占位造成高度跳动。
      ZStack(alignment: .topLeading) {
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
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      .animation(LearningMotion.resolve(LearningMotion.selection, reduceMotion: reduceMotion), value: selectedTab)
    }
    .background {
      if !usesWindowGlass {
        backdrop
      }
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
}

/// 独立设置窗口根视图：持有导航选择并刷新每日复习计划。
struct StandaloneSettingsWindowView: View {
  var onOpenMainWindow: (MainNavigationSection) -> Void = { _ in }
  @State private var selection: StandaloneSettingsSection = .appearance
  @State private var repository = LearningRepository.shared
  @State private var reviewPlan: DailyReviewPlan?
  @Default(.dailyNewWordLimit) private var dailyNewLimit
  @Default(.dailyReviewLimit) private var dailyReviewLimit

  init(onOpenMainWindow: @escaping (MainNavigationSection) -> Void = { _ in }) {
    self.onOpenMainWindow = onOpenMainWindow
  }

  var body: some View {
    LearningSettingsView(
      onStartWordbook: {
        onOpenMainWindow(.wordbook)
      },
      onStartReview: {
        onOpenMainWindow(.review)
      },
      dailyReviewPlan: reviewPlan,
      onRefreshDailyReview: refreshPlan,
      useStandaloneLayout: true,
      standaloneSelection: $selection
    )
  }

  private func refreshPlan() {
    reviewPlan = repository.reviewService.dailyReviewPlan(
      dailyNewLimit: dailyNewLimit,
      dailyReviewLimit: dailyReviewLimit
    )
  }
}

#Preview(NSLocalizedString("Settings System V2", comment: "")) {
  LearningSettingsView(useStandaloneLayout: false)
    .frame(width: 820, height: 640)
}
