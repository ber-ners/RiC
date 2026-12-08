import Defaults
import SwiftUI

enum MainNavigationSection: String, CaseIterable, Identifiable {
  case vocabulary = "词汇库"
  case wordbook = "今日新词"
  case review = "日常复习"
  case lexicons = "词库管理"
  case statistics = "学习统计"
  case settings = "偏好设置"

  var id: String { rawValue }
  var localizedTitle: String { NSLocalizedString(rawValue, comment: "") }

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

/// 独立主学习窗口（双风格切换：黑粉工作台 / 精读一体工作台）：
/// 左侧深色锚定导航栏（带强调色竖条选中指示 + 底部一键风格切换与捕获状态条）+ 右侧纯净高对比工作区。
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

  @Namespace private var sidebarSelectionNamespace

  private let sidebarWidth: CGFloat = 192

  init(
    selectedSection: Binding<MainNavigationSection>,
    selectedVocabularyId: Binding<UUID?> = .constant(nil)
  ) {
    self._selectedSection = selectedSection
    self._selectedVocabularyId = selectedVocabularyId
  }

  var body: some View {
    HStack(spacing: 0) {
      if isSidebarVisible {
        workbenchSidebar
          .frame(width: sidebarWidth)
          .frame(maxHeight: .infinity)
          .background(LearningTheme.sidebarBackground(for: visualStyle).ignoresSafeArea())
          .clipped()
          .transition(.move(edge: .leading).combined(with: .opacity))

        Rectangle()
          .fill(LearningTheme.sidebarSeparator(for: visualStyle))
          .frame(width: 1)
          .ignoresSafeArea()
      }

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
              .background(.orange.opacity(0.14))
          }
        }
    }
    .background(LearningCanvasBackdrop(style: visualStyle).ignoresSafeArea())
    // 侧栏与风格切换都由调用点的 withAnimation 显式驱动，这里不再叠加 value 动画。
    .environment(\.learningVisualStyle, visualStyle)
    .tint(visualStyle.isDarkCanvas ? LearningTheme.darkAccent : nil)
    .accentColor(visualStyle.isDarkCanvas ? LearningTheme.darkAccent : nil)
    .preferredColorScheme(visualStyle.preferredColorScheme)
    .scrollIndicators(.hidden)
    .frame(minWidth: 980, minHeight: 640)
    .toolbar {
      ToolbarItem(placement: .navigation) {
        Button {
          toggleSidebar()
        } label: {
          Image(systemName: "sidebar.left")
        }
        .keyboardShortcut("s", modifiers: [.command, .control])
        .accessibilityLabel(isSidebarVisible ? "Hide Sidebar" : "Show Sidebar")
      }
    }
    .onAppear {
      refreshDueCount()
      StudyTimeTracker.shared.setMainWindowActiveSection(selectedSection.rawValue)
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
      StudyTimeTracker.shared.setMainWindowActiveSection(newSection.rawValue)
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
    withAnimation(LearningMotion.resolve(LearningMotion.snappy, reduceMotion: reduceMotion)) {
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

  // MARK: - Left Anchored Sidebar

  private var workbenchSidebar: some View {
    VStack(alignment: .leading, spacing: 0) {
      // 导航项列表（选中背景 + 左侧强调色竖条）
      VStack(spacing: 4) {
        ForEach(MainNavigationSection.allCases) { section in
          sidebarNavigationRow(for: section)
        }
      }
      .padding(.horizontal, 10)
      .padding(.top, 10)

      Spacer(minLength: 12)

      sidebarFooter
        .padding(.horizontal, 10)
        .padding(.bottom, 12)
    }
  }

  private func sidebarNavigationRow(for section: MainNavigationSection) -> some View {
    SidebarNavigationRow(
      section: section,
      isSelected: selectedSection == section,
      reviewCount: section == .review ? reviewPlan?.cards.count : nil,
      visualStyle: visualStyle,
      selectionNamespace: sidebarSelectionNamespace
    ) {
      withAnimation(LearningMotion.resolve(LearningMotion.snappy, reduceMotion: reduceMotion)) {
        selectedSection = section
      }
    }
  }

  private var sidebarFooter: some View {
    VStack(spacing: 7) {
      if !visualStyle.isGlassAmbient {
        Divider()
      }

      SidebarStyleSwitcher(selection: $visualStyle)
        .frame(maxWidth: .infinity, alignment: .leading)

      HStack(spacing: 8) {
        SidebarStudyTimerStatus(visualStyle: visualStyle)
        Spacer(minLength: 0)
        SidebarCaptureControl(capturePaused: $capturePaused, visualStyle: visualStyle)
      }
    }
  }

  // MARK: - Right Main Content Canvas

  private var workbenchContentCanvas: some View {
    ZStack {
      switch selectedSection {
      case .vocabulary:
        VocabularyLibraryView(
          selectedVocabularyId: $selectedVocabularyId,
          requestedDate: $requestedVocabularyDay
        )
        .transition(.opacity)
      case .review, .wordbook:
        ReviewSessionView(
          scope: selectedSection == .wordbook ? .wordbook : .dailyCapture,
          onNavigateToVocabulary: { vocabId in
            withAnimation(LearningMotion.resolve(LearningMotion.snappy, reduceMotion: reduceMotion)) {
              selectedVocabularyId = vocabId
              selectedSection = .vocabulary
            }
          },
          onChooseWordbook: {
            selectedSection = .lexicons
          },
          dailyReviewPlan: reviewPlan,
          onRefreshDailyReview: refreshDueCount
        )
        .id(selectedSection)
        .transition(.opacity)
      case .lexicons:
        LexiconManagementView(onStartWordbook: {
          withAnimation(LearningMotion.resolve(LearningMotion.snappy, reduceMotion: reduceMotion)) {
            selectedSection = .wordbook
          }
        })
        .transition(.opacity)
      case .statistics:
        StatisticsDashboardView(
          onNavigateToVocabularyDay: { date in
            withAnimation(LearningMotion.resolve(LearningMotion.snappy, reduceMotion: reduceMotion)) {
              selectedVocabularyId = nil
              requestedVocabularyDay = Calendar.current.startOfDay(for: date)
              selectedSection = .vocabulary
            }
          }
        )
        .transition(.opacity)
      case .settings:
        LearningSettingsView(
          onStartWordbook: {
            withAnimation(LearningMotion.resolve(LearningMotion.snappy, reduceMotion: reduceMotion)) {
              selectedSection = .wordbook
            }
          },
          onStartReview: {
            withAnimation(LearningMotion.resolve(LearningMotion.snappy, reduceMotion: reduceMotion)) {
              selectedSection = .review
            }
          },
          dailyReviewPlan: reviewPlan,
          onRefreshDailyReview: { _ = refreshDueCount() }
        )
        .transition(.opacity)
      }
    }
    .background(visualStyle.isGlassAmbient ? Color.clear : LearningTheme.detailCanvasBackground(for: visualStyle))
  }
}

/// 侧栏行级悬停状态：每行独立持有，避免单桨 hover 状态变化重算整个侧栏。
private struct SidebarNavigationRow: View {
  let section: MainNavigationSection
  let isSelected: Bool
  let reviewCount: Int?
  let visualStyle: LearningVisualStyle
  let selectionNamespace: Namespace.ID
  let onSelect: () -> Void

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var isHovered = false

  var body: some View {
    let isDark = visualStyle.isDarkCanvas
    let rowShape = RoundedRectangle(cornerRadius: 8, style: .continuous)
    let activeForeground = LearningTheme.sidebarSelectedForeground(for: visualStyle)
    let inactiveForeground = isDark
      ? Color.white.opacity(isHovered ? 0.88 : 0.64)
      : Color(red: 0.059, green: 0.098, blue: 0.149).opacity(isHovered ? 0.90 : 0.66)

    Button(action: onSelect) {
      HStack(spacing: 9) {
        Image(systemName: section.systemImage)
          .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
          .foregroundStyle(isSelected ? activeForeground : inactiveForeground.opacity(0.88))
          .frame(width: 18, alignment: .center)

        Text(section.localizedTitle)
          .font(.system(size: 13.5, weight: isSelected ? .semibold : .medium))
          .foregroundStyle(isSelected ? activeForeground : inactiveForeground)

        Spacer(minLength: 4)

        if section == .review, let count = reviewCount, count > 0 {
          Text("\(count)")
            .font(.system(size: 11, weight: .semibold).monospacedDigit())
            .foregroundStyle(
              isSelected
                ? activeForeground
                : (isDark ? Color.white.opacity(0.62) : Color.black.opacity(0.56))
            )
            .padding(.horizontal, 6)
            .padding(.vertical, 1.5)
            .background(
              Capsule()
                .fill(
                  isDark
                    ? Color.white.opacity(isSelected ? 0.14 : 0.08)
                    : (isSelected ? LearningTheme.deepJade.opacity(0.14) : Color.black.opacity(0.06))
                )
            )
        }
      }
      .padding(.leading, 12)
      .padding(.trailing, 10)
      .padding(.vertical, 8.5)
      .background {
        if isSelected {
          ZStack(alignment: .leading) {
            rowShape.fill(LearningTheme.sidebarSelectedFill(for: visualStyle))
            rowShape.strokeBorder(
              isDark ? Color.white.opacity(0.07) : LearningTheme.deepJade.opacity(0.16),
              lineWidth: 0.5
            )
            RoundedRectangle(cornerRadius: 2, style: .continuous)
              .fill(LearningTheme.sidebarAccentBar(for: visualStyle))
              .frame(width: 3, height: 18)
              .padding(.leading, 1)
          }
          .matchedGeometryEffect(id: "WorkbenchSidebarSelectionPill", in: selectionNamespace)
        } else if isHovered {
          rowShape.fill(isDark ? Color.white.opacity(0.06) : Color.black.opacity(0.045))
        }
      }
      .contentShape(rowShape)
    }
    .buttonStyle(.plain)
    .onHover { hovering in
      withAnimation(LearningMotion.resolve(LearningMotion.hover, reduceMotion: reduceMotion)) {
        isHovered = hovering
      }
    }
  }
}

// MARK: - Sidebar Footer Controls

private struct SidebarStyleSwitcher: View {
  @Binding var selection: LearningVisualStyle

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Namespace private var styleThumbNamespace
  @State private var hoveredStyle: LearningVisualStyle? = nil

  var body: some View {
    let thumbShape = RoundedRectangle(cornerRadius: LearningTheme.smallCornerRadius)

    HStack(spacing: 2) {
      ForEach(LearningVisualStyle.allCases) { style in
        let isSelected = selection == style
        let isHovered = hoveredStyle == style

        Button {
          withAnimation(LearningMotion.resolve(LearningMotion.snappy, reduceMotion: reduceMotion)) {
            selection = style
          }
        } label: {
          Image(systemName: style.isDarkCanvas ? style.systemImage : "sun.max")
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(
              isSelected ? LearningTheme.sectionAccent(for: selection) : Color.primary.opacity(isHovered ? 0.85 : 0.48)
            )
            .frame(width: 28, height: 24)
            .background {
              if isSelected {
                thumbShape
                  .fill(LearningTheme.accentBadgeFill(for: selection))
                  .matchedGeometryEffect(id: "SidebarStyleThumb", in: styleThumbNamespace)
              }
            }
            .contentShape(thumbShape)
        }
        .buttonStyle(.plain)
        .help(style.displayName)
        .accessibilityLabel(style.displayName)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .onHover { hovering in
          withAnimation(LearningMotion.resolve(LearningMotion.hover, reduceMotion: reduceMotion)) {
            hoveredStyle = hovering ? style : (hoveredStyle == style ? nil : hoveredStyle)
          }
        }
      }
    }
    .padding(3)
    .background(
      LearningTheme.sidebarFooterPillFill(for: selection),
      in: RoundedRectangle(cornerRadius: LearningTheme.itemCornerRadius)
    )
  }
}

private struct SidebarStudyTimerStatus: View {
  let visualStyle: LearningVisualStyle

  @State private var studyTracker = StudyTimeTracker.shared

  var body: some View {
    if studyTracker.isRunning {
      Button {
        _ = studyTracker.stopAndSaveFocusTimer()
      } label: {
        HStack(spacing: 5) {
          Image(systemName: "stop.circle")
            .font(.system(size: 13))
          duration(studyTracker.formattedElapsed)
        }
        .foregroundStyle(
          studyTracker.isFocusPaused ? LearningTheme.amber : LearningTheme.sectionAccent(for: visualStyle)
        )
        .padding(.horizontal, 6)
        .frame(height: 28)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .help("Stop Timer and Save This Study Session")
      .accessibilityLabel("Stop Timer and Save This Study Session")
      .accessibilityValue(studyTracker.autoStatusLabel)
    } else if studyTracker.isAutoTrackingActive || studyTracker.isAutoPausedForIdle {
      HStack(spacing: 5) {
        Image(systemName: studyTracker.isAutoPausedForIdle ? "pause.circle" : "clock")
          .font(.system(size: 13))
        duration(studyTracker.formattedLiveSession)
      }
      .padding(.horizontal, 6)
      .foregroundStyle(studyTracker.isAutoPausedForIdle ? LearningTheme.amber : .secondary)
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
  let visualStyle: LearningVisualStyle

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var isHovered = false

  var body: some View {
    let tint = capturePaused ? LearningTheme.amber : LearningTheme.sectionAccent(for: visualStyle)
    let status = capturePaused ? NSLocalizedString("Paused", comment: "") : NSLocalizedString("Capturing", comment: "")
    let action = capturePaused ? NSLocalizedString("Resume Quiet Capture", comment: "") : NSLocalizedString("Pause Quiet Capture", comment: "")
    let shape = RoundedRectangle(cornerRadius: LearningTheme.smallCornerRadius)

    Button {
      withAnimation(LearningMotion.resolve(LearningMotion.snappy, reduceMotion: reduceMotion)) {
        capturePaused.toggle()
      }
    } label: {
      Image(systemName: capturePaused ? "play.fill" : "record.circle")
        .font(.system(size: 14, weight: .medium))
        .foregroundStyle(tint)
        .frame(width: 28, height: 28)
        .background(tint.opacity(isHovered ? 0.20 : 0.10), in: shape)
        .contentShape(shape)
    }
    .buttonStyle(.plain)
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
