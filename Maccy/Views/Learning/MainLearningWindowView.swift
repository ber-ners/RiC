import AppKit
import Defaults
import SwiftUI

enum MainNavigationSection: String, CaseIterable, Identifiable {
  case vocabulary = "vocabulary"
  case wordbook = "newWords"
  case review = "dailyReview"
  case lexicons = "lexicons"
  case statistics = "statistics"
  case settings = "settings"

  enum SidebarGroup: String, CaseIterable, Identifiable {
    case learningFlow = "learningFlow"
    case resources = "resources"

    var id: String { rawValue }

    var localizedTitle: String {
      switch self {
      case .learningFlow: return NSLocalizedString("Learning Flow", comment: "")
      case .resources: return NSLocalizedString("Resources", comment: "")
      }
    }

    var sections: [MainNavigationSection] {
      switch self {
      case .learningFlow: return [.vocabulary, .wordbook, .review]
      case .resources: return [.lexicons, .statistics]
      }
    }
  }

  var id: String { rawValue }

  var localizedTitle: String {
    switch self {
    case .vocabulary: return NSLocalizedString("Vocabulary", comment: "")
    case .wordbook: return NSLocalizedString("New Words Today", comment: "")
    case .review: return NSLocalizedString("Daily Review", comment: "")
    case .lexicons: return NSLocalizedString("Lexicon Management", comment: "")
    case .statistics: return NSLocalizedString("Study Statistics", comment: "")
    case .settings: return NSLocalizedString("Preferences", comment: "")
    }
  }

  var shortcutNumber: Int {
    (Self.allCases.firstIndex(of: self) ?? 0) + 1
  }

  /// 学习时长记录（`StudySession.sourceSection`）的历史值使用旧版中文导航名；
  /// 保留该映射，避免已有统计记录与新记录断裂。
  var studyTrackingIdentifier: String {
    switch self {
    case .vocabulary: return "词汇库"
    case .wordbook: return "今日新词"
    case .review: return "日常复习"
    case .lexicons: return "词库管理"
    case .statistics: return "学习统计"
    case .settings: return "偏好设置"
    }
  }

  var systemImage: String {
    switch self {
    case .vocabulary: return "book.closed"
    case .wordbook: return "book.pages"
    case .review: return "rectangle.stack.badge.play"
    case .lexicons: return "books.vertical"
    case .statistics: return "chart.bar.xaxis"
    case .settings: return "gearshape"
    }
  }
}

/// 独立主学习窗口（Margin 三皮肤：曜石深色 / 磨砂玻璃 / 纸感浅色）：
/// 左侧锚定导航栏（Margin 嵌套层选中胶囊 + 底部风格切换与捕获状态条）+ 右侧低噪工作区。
struct MainLearningWindowView: View {
  @Binding var selectedSection: MainNavigationSection
  @Binding var selectedVocabularyId: UUID?

  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  @State private var repository = LearningRepository.shared
  @State private var requestedVocabularyDay: Date? = nil
  @State private var reviewPlan: DailyReviewPlan?
  /// 数据版本变化（评分落盘等）合并延迟刷新，避免与切卡动画争抢主线程。
  @State private var dueCountRefreshTask: Task<Void, Never>?
  @Default(.ignoreEvents) private var capturePaused
  @Default(.dailyNewWordLimit) private var dailyNewLimit
  @Default(.dailyReviewLimit) private var dailyReviewLimit
  @Default(.learningSourceCapturedEnabled) private var learningSourceCapturedEnabled
  @Default(.learningSourceWordbookEnabled) private var learningSourceWordbookEnabled
  @Default(.learningSourceManualEnabled) private var learningSourceManualEnabled
  @Default(.isMainSidebarVisible) private var isSidebarVisible
  @Default(.learningVisualStyle) private var visualStyle
  @Default(.learningWindowSurface) private var windowSurface
  @Default(.learningBackgroundBlur) private var backgroundBlur
  @Default(.learningBackgroundOpacity) private var backgroundOpacity
  @Default(.learningGlassUsesLightAppearance) private var glassUsesLightAppearance

  @Namespace private var sidebarSelectionNamespace
  @State private var isSidebarToggleHovered = false

  private let sidebarWidth: CGFloat = 204

  init(
    selectedSection: Binding<MainNavigationSection>,
    selectedVocabularyId: Binding<UUID?> = .constant(nil)
  ) {
    self._selectedSection = selectedSection
    self._selectedVocabularyId = selectedVocabularyId
  }

  var body: some View {
    HStack(spacing: 0) {
      // 侧栏内部始终保持固定宽度，仅外层容器宽度裁切/展开，避免折叠动画每帧触发文字换行重排。
      Color.clear
        .frame(width: isSidebarVisible ? sidebarWidth : 0)
        .frame(maxHeight: .infinity)
        .overlay(alignment: .leading) {
          workbenchSidebar
            .frame(width: sidebarWidth, alignment: .leading)
            .frame(maxHeight: .infinity)
            .background {
              if windowSurface == .glass {
                MarginLayeredGlassBackground(layer: .sidebar)
                  .ignoresSafeArea()
              } else {
                resolvedSidebarBackground
                  .ignoresSafeArea()
              }
            }
        }
        .clipped()
        .allowsHitTesting(isSidebarVisible)
        .accessibilityHidden(!isSidebarVisible)

      workbenchContentCanvas
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .safeAreaInset(edge: .top, spacing: 0) {
          if let error = repository.persistenceError ?? StudyTimeTracker.shared.persistenceError {
            LearningBanner(kind: .warning, message: error)
          }
          if let warning = Storage.shared.databaseRecoveryWarning {
            Label(warning, systemImage: "exclamationmark.triangle")
              .font(.callout)
              .frame(maxWidth: .infinity, alignment: .leading)
              .padding(12)
              .background(LearningTheme.amber.opacity(0.14))
          }
        }
    }
    .background(LearningCanvasBackdrop(style: visualStyle).ignoresSafeArea())
    .background {
      navigationShortcutButtons
    }
    // 侧栏与风格切换都由调用点的 withAnimation 显式驱动，这里不再叠加 value 动画。
    .environment(\.learningVisualStyle, visualStyle)
    .tint(LearningTheme.primaryAccent(for: visualStyle))
    .accentColor(LearningTheme.primaryAccent(for: visualStyle))
    .preferredColorScheme(LearningTheme.prefersLightBackdropText(for: visualStyle) ? .light : .dark)
    .scrollIndicators(.hidden)
    .frame(minWidth: 980, minHeight: 640)
    .toolbar {
      ToolbarItem(placement: .navigation) {
        Button {
          toggleSidebar()
        } label: {
          let shape = RoundedRectangle(cornerRadius: LearningTheme.smallCornerRadius, style: .continuous)
          Image(systemName: "sidebar.left")
            .padding(.horizontal, 5)
            .padding(.vertical, 3)
            .background(
              shape.fill(
                LearningTheme.nestedOverlay(
                  for: visualStyle,
                  alpha: isSidebarToggleHovered ? 0.08 : 0
                )
              )
            )
            .contentShape(shape)
        }
        .buttonStyle(MarginPressButtonStyle(scale: 0.94, opacity: 0.85))
        .keyboardShortcut("s", modifiers: [.command, .control])
        .accessibilityLabel(isSidebarVisible ? "Hide Sidebar" : "Show Sidebar")
        .onHover { hovering in
          withAnimation(LearningMotion.resolve(LearningMotion.hover, reduceMotion: reduceMotion)) {
            isSidebarToggleHovered = hovering
          }
        }
      }
    }
    .onAppear {
      refreshDueCount()
      StudyTimeTracker.shared.setMainWindowActiveSection(selectedSection.studyTrackingIdentifier)
    }
    .onDisappear {
      dueCountRefreshTask?.cancel()
      dueCountRefreshTask = nil
      StudyTimeTracker.shared.setMainWindowActiveSection(nil)
    }
    .onChange(of: repository.dataVersion) { _, _ in
      scheduleDeferredDueCountRefresh()
    }
    .onChange(of: dailyNewLimit) { _, _ in refreshDueCount() }
    .onChange(of: dailyReviewLimit) { _, _ in refreshDueCount() }
    .onChange(of: learningSourceCapturedEnabled) { _, _ in refreshDueCount() }
    .onChange(of: learningSourceWordbookEnabled) { _, _ in refreshDueCount() }
    .onChange(of: learningSourceManualEnabled) { _, _ in refreshDueCount() }
    .onChange(of: selectedSection) { _, newSection in
      if newSection == .review || newSection == .settings {
        refreshDueCount()
      }
      SpeechSynthesizerService.shared.stop()
      StudyTimeTracker.shared.setMainWindowActiveSection(newSection.studyTrackingIdentifier)
    }
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
      refreshDueCount()
    }
    .task(id: reviewPlan?.nextRefreshAt) {
      guard let date = reviewPlan?.nextRefreshAt else { return }
      do {
        try await Task.sleep(for: .seconds(max(0, date.timeIntervalSinceNow)))
        guard !Task.isCancelled else { return }
        refreshDueCount()
      } catch {
        return
      }
    }
  }

  private func toggleSidebar() {
    withAnimation(LearningMotion.resolve(LearningMotion.reflow, reduceMotion: reduceMotion)) {
      isSidebarVisible.toggle()
    }
  }

  private func scheduleDeferredDueCountRefresh() {
    dueCountRefreshTask?.cancel()
    dueCountRefreshTask = Task { @MainActor in
      try? await Task.sleep(for: .milliseconds(260))
      guard !Task.isCancelled else { return }
      dueCountRefreshTask = nil
      _ = refreshDueCount()
    }
  }

  @discardableResult
  private func refreshDueCount() -> DailyReviewPlan {
    let plan = repository.reviewService.dailyReviewPlan(
      dailyNewLimit: dailyNewLimit,
      dailyReviewLimit: dailyReviewLimit
    )
    reviewPlan = plan
    return plan
  }

  private func selectSection(_ section: MainNavigationSection) {
    guard selectedSection != section else { return }
    withAnimation(LearningMotion.resolve(LearningMotion.selection, reduceMotion: reduceMotion)) {
      selectedSection = section
    }
  }

  /// ⌘1~⌘6 直达导航分区；仅注册带 Command 的组合键，不会截获文本输入。
  private var navigationShortcutButtons: some View {
    HStack(spacing: 0) {
      ForEach(MainNavigationSection.allCases) { section in
        Button {
          selectSection(section)
        } label: {
          Color.clear
            .frame(width: 1, height: 1)
        }
        .buttonStyle(.plain)
        .keyboardShortcut(
          KeyEquivalent(Character(String(section.shortcutNumber))),
          modifiers: .command
        )
        .accessibilityHidden(true)
      }
    }
    .frame(width: 0, height: 0)
    .opacity(0)
    .allowsHitTesting(false)
  }

  // MARK: - Left Anchored Sidebar

  private var workbenchSidebar: some View {
    VStack(alignment: .leading, spacing: 0) {
      // 分组导航：学习流 / 资源库，偏好设置锚定在底部
      VStack(alignment: .leading, spacing: 14) {
        ForEach(MainNavigationSection.SidebarGroup.allCases) { group in
          sidebarGroup(group)
        }
      }
      .padding(.horizontal, 10)
      .padding(.top, 12)

      Spacer(minLength: 24)

      sidebarFooter
        .padding(.horizontal, 10)
        .padding(.top, 14)
        .padding(.bottom, 12)
    }
  }

  private func sidebarGroup(_ group: MainNavigationSection.SidebarGroup) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(group.localizedTitle)
        .font(.system(size: 10.5, weight: .semibold))
        .foregroundStyle(LearningTheme.secondaryText(for: visualStyle).opacity(0.82))
        .tracking(0.4)
        .padding(.leading, 12)
        .padding(.bottom, 2)
        .accessibilityAddTraits(.isHeader)

      ForEach(group.sections) { section in
        sidebarNavigationRow(for: section)
      }
    }
  }

  private func sidebarNavigationRow(for section: MainNavigationSection) -> some View {
    SidebarNavigationRow(
      section: section,
      isSelected: selectedSection == section,
      reviewCount: section == .review ? reviewPlan?.cards.count : nil,
      selectionNamespace: sidebarSelectionNamespace
    ) {
      selectSection(section)
    }
  }

  private var sidebarFooter: some View {
    VStack(spacing: 8) {
      sidebarNavigationRow(for: .settings)

      HStack(spacing: 8) {
        SidebarStudyTimerStatus()
        Spacer(minLength: 0)
        SidebarCaptureControl(capturePaused: $capturePaused)
      }
    }
  }

  // MARK: - Right Main Content Canvas

  private var workbenchContentCanvas: some View {
    ZStack {
      // 切 Tab 时直接替换内容树，不做整页交叉淡入，避免复杂页面首帧过渡卡顿。
      switch selectedSection {
      case .vocabulary:
        VocabularyLibraryView(
          selectedVocabularyId: $selectedVocabularyId,
          requestedDate: $requestedVocabularyDay
        )
        .transition(.identity)
      case .review, .wordbook:
        ReviewSessionView(
          scope: selectedSection == .wordbook ? .wordbook : .dailyCapture,
          onNavigateToVocabulary: { vocabId in
            withAnimation(LearningMotion.resolve(LearningMotion.navigation, reduceMotion: reduceMotion)) {
              selectedVocabularyId = vocabId
              selectedSection = .vocabulary
            }
          },
          onChooseWordbook: {
            withAnimation(LearningMotion.resolve(LearningMotion.navigation, reduceMotion: reduceMotion)) {
              selectedSection = .lexicons
            }
          },
          dailyReviewPlan: reviewPlan,
          onRefreshDailyReview: refreshDueCount
        )
        .id(selectedSection)
        .transition(.identity)
      case .lexicons:
        LexiconManagementView(onStartWordbook: {
          withAnimation(LearningMotion.resolve(LearningMotion.navigation, reduceMotion: reduceMotion)) {
            selectedSection = .wordbook
          }
        })
        .transition(.identity)
      case .statistics:
        StatisticsDashboardView(
          onNavigateToVocabularyDay: { date in
            withAnimation(LearningMotion.resolve(LearningMotion.navigation, reduceMotion: reduceMotion)) {
              selectedVocabularyId = nil
              requestedVocabularyDay = Calendar.current.startOfDay(for: date)
              selectedSection = .vocabulary
            }
          }
        )
        .transition(.identity)
      case .settings:
        LearningSettingsView(
          onStartWordbook: {
            withAnimation(LearningMotion.resolve(LearningMotion.navigation, reduceMotion: reduceMotion)) {
              selectedSection = .wordbook
            }
          },
          onStartReview: {
            withAnimation(LearningMotion.resolve(LearningMotion.navigation, reduceMotion: reduceMotion)) {
              selectedSection = .review
            }
          },
          dailyReviewPlan: reviewPlan,
          onRefreshDailyReview: { _ = refreshDueCount() }
        )
        .transition(.identity)
      }
    }
    .background(windowSurface == .glass ? Color.clear : resolvedContentBackground)
  }

  /// 显式读取背景偏好，使纯色材质在偏好变化时刷新表面。
  private var resolvedSidebarBackground: Color {
    _ = (backgroundBlur, backgroundOpacity, glassUsesLightAppearance)
    return LearningTheme.sidebarBackground(for: visualStyle)
  }

  private var resolvedContentBackground: Color {
    _ = (backgroundBlur, backgroundOpacity, glassUsesLightAppearance)
    return LearningTheme.detailCanvasBackground(for: visualStyle)
  }
}

/// 侧栏行级悬停状态：每行独立持有，避免单桨 hover 状态变化重算整个侧栏。
private struct SidebarNavigationRow: View {
  let section: MainNavigationSection
  let isSelected: Bool
  let reviewCount: Int?
  let selectionNamespace: Namespace.ID
  let onSelect: () -> Void

  @Environment(\.learningVisualStyle) private var visualStyle
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var isHovered = false

  var body: some View {
    let rowShape = RoundedRectangle(cornerRadius: 8, style: .continuous)
    let activeForeground = LearningTheme.sidebarSelectedForeground(for: visualStyle)
    let inactiveForeground = LearningTheme.primaryText(for: visualStyle).opacity(isHovered ? 0.92 : 0.68)

    Button(action: onSelect) {
      HStack(spacing: 9) {
        Image(systemName: section.systemImage)
          .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
          .foregroundStyle(isSelected ? activeForeground : inactiveForeground.opacity(0.86))
          .frame(width: 18, alignment: .center)

        Text(section.localizedTitle)
          .font(.system(size: 13.5, weight: isSelected ? .semibold : .medium))
          .foregroundStyle(isSelected ? activeForeground : inactiveForeground)

        Spacer(minLength: 4)

        if section == .review, let count = reviewCount, count > 0 {
          Text(verbatim: "\(count)")
            .font(.system(size: 11, weight: .semibold).monospacedDigit())
            .foregroundStyle(isSelected ? activeForeground : inactiveForeground.opacity(0.78))
            .padding(.horizontal, 6)
            .padding(.vertical, 1.5)
            .background(
              Capsule()
                .fill(LearningTheme.nestedOverlay(for: visualStyle, alpha: isSelected ? 0.14 : 0.08))
            )
        } else if isHovered && !isSelected {
          Text(verbatim: "⌘\(section.shortcutNumber)")
            .font(.system(size: 10, weight: .medium, design: .monospaced))
            .foregroundStyle(LearningTheme.secondaryText(for: visualStyle).opacity(0.75))
        }
      }
      .padding(.leading, 12)
      .padding(.trailing, 10)
      .padding(.vertical, 8.5)
      .background {
        ZStack(alignment: .leading) {
          if isHovered && !isSelected {
            rowShape
              .fill(LearningTheme.nestedOverlay(for: visualStyle, alpha: 0.05))
          }
          if isSelected {
            ZStack(alignment: .leading) {
              rowShape.fill(LearningTheme.sidebarSelectedFill(for: visualStyle))
              RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(LearningTheme.sidebarAccentBar(for: visualStyle))
                .frame(width: 3, height: 18)
                .padding(.leading, 1)
            }
            .matchedGeometryEffect(id: "WorkbenchSidebarSelectionPill", in: selectionNamespace)
          }
        }
      }
      .contentShape(rowShape)
    }
    .buttonStyle(.plain)
    .help(shortcutTooltip)
    .accessibilityLabel(section.localizedTitle)
    .accessibilityHint(String(format: NSLocalizedString("Shortcut: ⌘%d", comment: ""), section.shortcutNumber))
    .accessibilityAddTraits(isSelected ? .isSelected : [])
    .onHover { hovering in
      withAnimation(LearningMotion.resolve(LearningMotion.hover, reduceMotion: reduceMotion)) {
        isHovered = hovering
      }
    }
  }

  private var shortcutTooltip: String {
    "\(section.localizedTitle) (⌘\(section.shortcutNumber))"
  }
}

// MARK: - Sidebar Footer Controls

private struct SidebarStudyTimerStatus: View {
  @Environment(\.learningVisualStyle) private var visualStyle
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var studyTracker = StudyTimeTracker.shared
  @State private var isStopHovered = false

  var body: some View {
    if studyTracker.isRunning {
      let runningTint = studyTracker.isFocusPaused ? LearningTheme.amber : LearningTheme.sectionAccent(for: visualStyle)
      Button {
        _ = studyTracker.stopAndSaveFocusTimer()
      } label: {
        HStack(spacing: 5) {
          Image(systemName: "stop.circle")
            .font(.system(size: 12.5))
          duration(studyTracker.formattedElapsed)
        }
        .foregroundStyle(runningTint.opacity(isStopHovered ? 1 : 0.86))
        .padding(.horizontal, 7)
        .frame(height: 28)
        .background(
          LearningTheme.nestedOverlay(for: visualStyle, alpha: isStopHovered ? 0.08 : 0),
          in: RoundedRectangle(cornerRadius: LearningTheme.smallCornerRadius, style: .continuous)
        )
        .contentShape(RoundedRectangle(cornerRadius: LearningTheme.smallCornerRadius, style: .continuous))
      }
      .buttonStyle(MarginPressButtonStyle(scale: 0.95, opacity: 0.88))
      .help(NSLocalizedString("Stop Timer and Save This Study Session", comment: ""))
      .accessibilityLabel(NSLocalizedString("Stop Timer and Save This Study Session", comment: ""))
      .accessibilityValue(studyTracker.autoStatusLabel)
      .onHover { hovering in
        withAnimation(LearningMotion.resolve(LearningMotion.hover, reduceMotion: reduceMotion)) {
          isStopHovered = hovering
        }
      }
    } else if studyTracker.isAutoTrackingActive || studyTracker.isAutoPausedForIdle {
      HStack(spacing: 5) {
        Image(systemName: studyTracker.isAutoPausedForIdle ? "pause.circle" : "clock")
          .font(.system(size: 12.5))
        duration(studyTracker.formattedLiveSession)
      }
      .padding(.horizontal, 7)
      .foregroundStyle(
        studyTracker.isAutoPausedForIdle
          ? LearningTheme.amber.opacity(0.9)
          : LearningTheme.secondaryText(for: visualStyle)
      )
      .help(studyTracker.autoStatusLabel)
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(studyTracker.autoStatusLabel)
      .accessibilityValue(studyTracker.formattedLiveSession)
    }
  }

  private func duration(_ value: String) -> some View {
    Text(value)
      .font(.system(size: 11, weight: .medium).monospacedDigit())
      .fixedSize(horizontal: true, vertical: false)
  }
}

private struct SidebarCaptureControl: View {
  @Binding var capturePaused: Bool

  @Environment(\.learningVisualStyle) private var visualStyle
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var isHovered = false

  var body: some View {
    let tint = capturePaused ? LearningTheme.amber : LearningTheme.sectionAccent(for: visualStyle)
    let status = capturePaused
      ? NSLocalizedString("Paused", comment: "")
      : NSLocalizedString("Capturing", comment: "")
    let action = capturePaused
      ? NSLocalizedString("Resume Quiet Capture", comment: "")
      : NSLocalizedString("Pause Quiet Capture", comment: "")
    let shape = RoundedRectangle(cornerRadius: LearningTheme.smallCornerRadius, style: .continuous)

    Button {
      withAnimation(LearningMotion.resolve(LearningMotion.navigation, reduceMotion: reduceMotion)) {
        capturePaused.toggle()
      }
    } label: {
      HStack(spacing: 6) {
        ZStack {
          if !capturePaused {
            Circle()
              .stroke(tint.opacity(isHovered ? 0.36 : 0.24), lineWidth: 1.25)
              .frame(width: 18, height: 18)
          }
          Image(systemName: capturePaused ? "pause.fill" : "dot.radiowaves.left.and.right")
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(tint)
        }
        .frame(width: 18, height: 18)

        Text(status)
          .font(.system(size: 11, weight: .medium))
          .foregroundStyle(tint.opacity(isHovered ? 1 : 0.9))
          .lineLimit(1)
      }
      .padding(.horizontal, 8)
      .frame(height: 28)
      .background(
        tint.opacity(isHovered ? 0.18 : 0.10),
        in: shape
      )
      .overlay(
        shape.strokeBorder(
          tint.opacity(isHovered ? 0.12 : 0.07),
          lineWidth: 0.5
        )
      )
      .contentShape(shape)
    }
    .buttonStyle(MarginPressButtonStyle(scale: 0.96, opacity: 0.9))
    .help(action)
    .accessibilityLabel(action)
    .accessibilityValue(status)
    .onHover { hovering in
      withAnimation(LearningMotion.resolve(LearningMotion.hover, reduceMotion: reduceMotion)) {
        isHovered = hovering
      }
    }
  }
}

#if DEBUG
#Preview {
  LearningRepository.shared.seedPreviewDataIfNeeded()
  return MainLearningWindowPreviewWrapper()
}

private struct MainLearningWindowPreviewWrapper: View {
  @State private var section: MainNavigationSection = .vocabulary
  @State private var vocabId: UUID? = nil

  var body: some View {
    MainLearningWindowView(selectedSection: $section, selectedVocabularyId: $vocabId)
      .frame(width: 1080, height: 720)
  }
}
#endif
