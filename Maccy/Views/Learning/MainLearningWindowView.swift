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
      case .resources: return [.lexicons]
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
  @Binding var focusedLexiconSourceId: UUID?
  @Binding var lexiconFocusRequest: Int
  var onOpenSettings: (() -> Void)? = nil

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
  @Default(.activeWordbookId) private var activeWordbookId
  @Default(.isMainSidebarVisible) private var isSidebarVisible
  @Default(.learningVisualStyle) private var visualStyle
  @Default(.learningWindowSurface) private var windowSurface
  @Default(.learningBackgroundBlur) private var backgroundBlur
  @Default(.learningBackgroundTintOpacity) private var backgroundTintOpacity
  @Default(.learningGlassUsesLightAppearance) private var glassUsesLightAppearance

  @Namespace private var sidebarSelectionNamespace
  @State private var quickCaptureQuery = ""
  @State private var quickCaptureStatus: String?
  @State private var lexiconSources: [LexiconSource] = []
  @State private var vocabularySearchFocusRequest = 0

  private let sidebarWidth: CGFloat = 204

  init(
    selectedSection: Binding<MainNavigationSection>,
    selectedVocabularyId: Binding<UUID?> = .constant(nil),
    focusedLexiconSourceId: Binding<UUID?> = .constant(nil),
    lexiconFocusRequest: Binding<Int> = .constant(0),
    onOpenSettings: (() -> Void)? = nil
  ) {
    self._selectedSection = selectedSection
    self._selectedVocabularyId = selectedVocabularyId
    self._focusedLexiconSourceId = focusedLexiconSourceId
    self._lexiconFocusRequest = lexiconFocusRequest
    self.onOpenSettings = onOpenSettings
  }

  var body: some View {
    VStack(spacing: 0) {
      topToolbar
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
                resolvedSidebarBackground
                  .ignoresSafeArea()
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
    .onAppear {
      refreshDueCount()
      lexiconSources = repository.lexiconSourceRepository.fetchLexiconSources()
      StudyTimeTracker.shared.setMainWindowActiveSection(selectedSection.studyTrackingIdentifier)
    }
    .onDisappear {
      dueCountRefreshTask?.cancel()
      dueCountRefreshTask = nil
      StudyTimeTracker.shared.setMainWindowActiveSection(nil)
    }
    .onChange(of: repository.dataVersion) { _, _ in
      scheduleDeferredDueCountRefresh()
      lexiconSources = repository.lexiconSourceRepository.fetchLexiconSources()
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
    commitSectionChange(to: section)
  }

  /// 分区内容立即替换，不把内容树与工具栏布局卷入动画事务；
  /// 侧栏选中胶囊的滑动由 workbenchSidebar 上的局部 `.animation(value: selectedSection)` 驱动。
  private func commitSectionChange(
    to section: MainNavigationSection,
    alongside changes: () -> Void = {}
  ) {
    var transaction = Transaction()
    transaction.animation = nil
    withTransaction(transaction) {
      changes()
      selectedSection = section
    }
  }

  /// ⌘1~⌘6 直达导航分区、⌘⇧S 切换侧栏；仅注册带 Command 的组合键，不会截获文本输入。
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
      Button {
        toggleSidebar()
      } label: {
        Color.clear
          .frame(width: 1, height: 1)
      }
      .buttonStyle(.plain)
      .keyboardShortcut("s", modifiers: [.command, .shift])
      .accessibilityHidden(true)
    }
    .frame(width: 0, height: 0)
    .opacity(0)
    .allowsHitTesting(false)
  }

  // MARK: - Global Top Toolbar

  private var topToolbar: some View {
    let primaryText = LearningTheme.primaryText(for: visualStyle)
    let secondaryText = LearningTheme.secondaryText(for: visualStyle)
    let accent = LearningTheme.sectionAccent(for: visualStyle)

    return HStack(spacing: 10) {
      Button {
        toggleSidebar()
      } label: {
        Image(systemName: "sidebar.left")
          .font(LearningFont.pt13Medium)
          .foregroundStyle(isSidebarVisible ? primaryText : secondaryText)
          .frame(width: 28, height: 28)
          .contentShape(RoundedRectangle(cornerRadius: LearningTheme.smallCornerRadius, style: .continuous))
      }
      .buttonStyle(MarginPressButtonStyle(scale: 0.94, opacity: 0.85))
      .help(NSLocalizedString("Toggle Sidebar (⌘⇧S)", comment: ""))
      .accessibilityLabel(NSLocalizedString("Toggle Sidebar", comment: ""))

      Text(currentModuleTitle)
        .font(LearningFont.sectionTitle)
        .foregroundStyle(primaryText)
        .lineLimit(1)

      Spacer(minLength: 12)

      HStack(spacing: 4) {
        topToolbarIconButton(
          systemImage: "magnifyingglass",
          label: NSLocalizedString("Search", comment: ""),
          help: NSLocalizedString("Search Vocabulary (⌘F)", comment: "")
        ) {
          focusVocabularySearch()
        }
        .keyboardShortcut("f", modifiers: .command)

        topToolbarIconButton(
          systemImage: "chart.bar.xaxis",
          label: NSLocalizedString("Study Statistics", comment: ""),
          help: NSLocalizedString("Study Statistics (⌘5)", comment: ""),
          isActive: selectedSection == .statistics,
          tint: accent
        ) {
          selectSection(.statistics)
        }

        topToolbarIconButton(
          systemImage: "gearshape",
          label: NSLocalizedString("Preferences", comment: ""),
          help: NSLocalizedString("Preferences (⌘,)", comment: ""),
          isActive: selectedSection == .settings,
          tint: accent
        ) {
          openSettingsWindow()
        }
      }
    }
    .padding(.horizontal, 12)
    .frame(height: 42)
    .background {
      if visualStyle == .integratedReading {
        LearningTheme.sidebarBackground(for: visualStyle).opacity(0.92)
      } else {
        LearningTheme.nestedOverlay(for: visualStyle, alpha: 0.035)
      }
    }
    .overlay(alignment: .bottom) {
      Rectangle()
        .fill(LearningTheme.columnSeparatorColor(for: visualStyle))
        .frame(height: 0.5)
    }
  }

  private var currentModuleTitle: String {
    selectedSection.localizedTitle
  }

  private func topToolbarIconButton(
    systemImage: String,
    label: String,
    help: String,
    isActive: Bool = false,
    tint: Color? = nil,
    action: @escaping () -> Void
  ) -> some View {
    let foreground = isActive
      ? (tint ?? LearningTheme.sectionAccent(for: visualStyle))
      : LearningTheme.secondaryText(for: visualStyle)
    return Button(action: action) {
      Image(systemName: systemImage)
        .font(isActive ? LearningFont.pt13Semibold : LearningFont.pt13Medium)
        .foregroundStyle(foreground)
        .frame(width: 28, height: 28)
        .background(
          Circle().fill(
            isActive
              ? LearningTheme.accentBadgeFill(for: visualStyle)
              : LearningTheme.controlSurfaceFill(for: visualStyle)
          )
        )
        .overlay(
          Circle().strokeBorder(
            isActive
              ? LearningTheme.accentBadgeBorder(for: visualStyle)
              : LearningTheme.hairline(for: visualStyle),
            lineWidth: 0.75
          )
        )
        .contentShape(Circle())
    }
    .buttonStyle(MarginPressButtonStyle(scale: 0.94, opacity: 0.88))
    .help(help)
    .accessibilityLabel(label)
  }

  private func focusVocabularySearch() {
    if selectedSection != .vocabulary {
      selectSection(.vocabulary)
    }
    vocabularySearchFocusRequest &+= 1
  }

  private func openSettingsWindow() {
    if let onOpenSettings {
      onOpenSettings()
    } else {
      selectSection(.settings)
    }
  }

  // MARK: - Left Anchored Sidebar

  private var workbenchSidebar: some View {
    VStack(alignment: .leading, spacing: 0) {
      sidebarQuickCapture
        .padding(.horizontal, 10)
        .padding(.top, 10)
        .padding(.bottom, 10)

      Rectangle()
        .fill(LearningTheme.columnSeparatorColor(for: visualStyle))
        .frame(height: 0.5)
        .padding(.horizontal, 10)

      // 分组导航：学习流 / 资源库；统计与设置由顶部工具栏直达
      VStack(alignment: .leading, spacing: 14) {
        ForEach(MainNavigationSection.SidebarGroup.allCases) { group in
          sidebarGroup(group)
        }
      }
      .padding(.horizontal, 10)
      .padding(.top, 12)

      Spacer(minLength: 16)

      sidebarCurrentWordbook
        .padding(.horizontal, 10)
        .padding(.bottom, 8)

      sidebarFooter
        .padding(.horizontal, 10)
        .padding(.top, 10)
        .padding(.bottom, 12)
    }
    // 仅在侧栏局部响应分区变化：选中胶囊跨分组平滑滑动、设置行淡入淡出，内容区不参与该动画事务。
    .animation(
      LearningMotion.resolve(LearningMotion.selection, reduceMotion: reduceMotion),
      value: selectedSection
    )
  }

  private var sidebarQuickCapture: some View {
    VStack(alignment: .leading, spacing: 5) {
      LearningSearchField(
        placeholder: NSLocalizedString("Quick add or look up a word…", comment: ""),
        text: $quickCaptureQuery,
        onSubmit: { collectQuickCapture() },
        accessibilityIdentifier: "sidebar-quick-capture-field"
      )
      .font(LearningFont.callout)

      if let quickCaptureStatus, !quickCaptureStatus.isEmpty {
        Text(quickCaptureStatus)
          .font(LearningFont.pt10Medium)
          .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
          .lineLimit(1)
          .padding(.horizontal, 4)
          .transition(.opacity)
      }
    }
  }

  private var sidebarCurrentWordbook: some View {
    let activeBook = activeWordbookSource
    let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
    let title = activeBook?.name ?? NSLocalizedString("Choose a Wordbook", comment: "")
    let helpText = "\(title) · \(NSLocalizedString("Go to Lexicon Management", comment: ""))"

    return VStack(alignment: .leading, spacing: 3) {
      Text(NSLocalizedString("Current Wordbook", comment: ""))
        .font(LearningFont.pt10Semibold)
        .foregroundStyle(LearningTheme.secondaryText(for: visualStyle).opacity(0.8))
        .tracking(0.4)
        .padding(.leading, 8)
        .padding(.bottom, 2)
        .accessibilityAddTraits(.isHeader)

      Button {
        if let activeBook {
          focusLexiconSource(activeBook.id)
        } else {
          openLexiconManagement()
        }
      } label: {
        HStack(spacing: 7) {
          Image(systemName: activeBook == nil ? "book" : "book.closed.fill")
            .font(LearningFont.pt10p5Semibold)
            .foregroundStyle(
              activeBook == nil
                ? LearningTheme.secondaryText(for: visualStyle).opacity(0.8)
                : LearningTheme.sidebarSelectedForeground(for: visualStyle)
            )
            .frame(width: 14, alignment: .center)
          Text(title)
            .font(LearningFont.calloutMedium)
            .foregroundStyle(
              activeBook == nil
                ? LearningTheme.primaryText(for: visualStyle).opacity(0.64)
                : LearningTheme.primaryText(for: visualStyle).opacity(0.88)
            )
            .lineLimit(1)
          Spacer(minLength: 4)
          Image(systemName: "chevron.right")
            .font(LearningFont.pt9Semibold)
            .foregroundStyle(LearningTheme.secondaryText(for: visualStyle).opacity(0.55))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6.5)
        .contentShape(shape)
      }
      .buttonStyle(.plain)
      .background {
        shape.fill(LearningTheme.nestedOverlay(for: visualStyle, alpha: 0.035))
      }
      .overlay {
        shape.strokeBorder(
          LearningTheme.hairline(for: visualStyle),
          lineWidth: 0.5
        )
      }
      .help(helpText)
      .accessibilityLabel("\(NSLocalizedString("Current Wordbook", comment: "")), \(title)")
      .accessibilityHint(NSLocalizedString("Go to Lexicon Management", comment: ""))
    }
  }

  private var activeWordbookSource: LexiconSource? {
    guard let idString = activeWordbookId, let uuid = UUID(uuidString: idString) else {
      return nil
    }
    return lexiconSources.first { $0.id == uuid }
  }

  private func focusLexiconSource(_ sourceId: UUID) {
    commitSectionChange(to: .lexicons) {
      focusedLexiconSourceId = sourceId
    }
    lexiconFocusRequest &+= 1
  }

  private func openLexiconManagement() {
    guard selectedSection != .lexicons else { return }
    commitSectionChange(to: .lexicons)
  }

  private func collectQuickCapture() {
    let trimmed = quickCaptureQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return }
    quickCaptureStatus = String(format: NSLocalizedString("Collecting %@…", comment: ""), trimmed)
    let sources = repository.lexiconSourceRepository.enabledLexiconDescriptors()

    Task { @MainActor in
      let matcher = LexiconMatcher(store: Storage.shared.lexiconStore)
      let match = try? await matcher.match(
        surfaceForm: trimmed,
        contextSentence: nil,
        sources: sources
      )
      let vocabulary = repository.vocabularyRepository.addManualVocabulary(
        word: trimmed,
        surfaceForm: trimmed,
        contextSentence: nil,
        matchResult: match
      )
      guard repository.persistenceError == nil else {
        quickCaptureStatus = nil
        return
      }
      let tag = match.map { " [\($0.sourceName)]" } ?? ""
      quickCaptureStatus = String(format: NSLocalizedString("Collected: %@%@", comment: ""), vocabulary.displayWord, tag)
      quickCaptureQuery = ""
      // 回到词库并选中新收录词条，便于就地补全释义。
      selectedVocabularyId = vocabulary.id
      if selectedSection != .vocabulary {
        selectSection(.vocabulary)
      }
      let clearToken = quickCaptureStatus
      Task { @MainActor in
        try? await Task.sleep(for: .seconds(2.5))
        if quickCaptureStatus == clearToken {
          quickCaptureStatus = nil
        }
      }
    }
  }

  private func sidebarGroup(_ group: MainNavigationSection.SidebarGroup) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(group.localizedTitle)
        .font(LearningFont.pt10p5Semibold)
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
      // 设置入口常驻底部（非设置分区时不可见但保留槽位），避免进入设置时侧栏底部整体跳动。
      sidebarNavigationRow(for: .settings)
        .opacity(selectedSection == .settings ? 1 : 0)
        .allowsHitTesting(selectedSection == .settings)
        .accessibilityHidden(selectedSection != .settings)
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
          requestedDate: $requestedVocabularyDay,
          searchFocusRequest: $vocabularySearchFocusRequest
        )
        .transition(.identity)
      case .review, .wordbook:
        ReviewSessionView(
          scope: selectedSection == .wordbook ? .wordbook : .dailyCapture,
          onNavigateToVocabulary: { vocabId in
            commitSectionChange(to: .vocabulary) {
              selectedVocabularyId = vocabId
            }
          },
          onChooseWordbook: {
            commitSectionChange(to: .lexicons)
          },
          dailyReviewPlan: reviewPlan,
          onRefreshDailyReview: refreshDueCount
        )
        // 保留独立身份：日常复习与今日新词间切换时彻底重建会话状态，避免旧队列/翻转态残留。
        .id(selectedSection)
        .transition(.identity)
      case .lexicons:
        LexiconManagementView(
          onStartWordbook: {
            commitSectionChange(to: .wordbook)
          },
          focusedSourceId: $focusedLexiconSourceId,
          focusRequest: $lexiconFocusRequest
        )
        .transition(.identity)
      case .statistics:
        StatisticsDashboardView(
          onNavigateToVocabularyDay: { date in
            commitSectionChange(to: .vocabulary) {
              selectedVocabularyId = nil
              requestedVocabularyDay = Calendar.current.startOfDay(for: date)
            }
          }
        )
        .transition(.identity)
      case .settings:
        LearningSettingsView(
          onStartWordbook: {
            commitSectionChange(to: .wordbook)
          },
          onStartReview: {
            commitSectionChange(to: .review)
          },
          dailyReviewPlan: reviewPlan,
          onRefreshDailyReview: { _ = refreshDueCount() },
          useStandaloneLayout: false
        )
        .transition(.identity)
      }
    }
    .background(windowSurface == .glass ? Color.clear : resolvedContentBackground)
  }

  /// 显式读取背景偏好，使纯色材质在偏好变化时刷新表面。
  private var resolvedSidebarBackground: Color {
    _ = (backgroundBlur, backgroundTintOpacity, glassUsesLightAppearance)
    return windowSurface == .glass
      ? LearningTheme.sidebarBackground(for: visualStyle)
      : resolvedOpaqueSidebarBackground
  }

  private var resolvedOpaqueSidebarBackground: Color {
    LearningTheme.prefersLightBackdropText(for: visualStyle)
      ? LearningTheme.solidSidebarBackground(isDark: false)
      : LearningTheme.solidSidebarBackground(isDark: true)
  }

  private var resolvedContentBackground: Color {
    _ = (backgroundBlur, backgroundTintOpacity, glassUsesLightAppearance)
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
  @Default(.learningWindowSurface) private var surface
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var isHovered = false

  var body: some View {
    let rowShape = RoundedRectangle(cornerRadius: 8, style: .continuous)
    let activeForeground = LearningTheme.sidebarSelectedForeground(for: visualStyle)
    let inactiveForeground = LearningTheme.primaryText(for: visualStyle).opacity(isHovered ? 0.92 : 0.68)

    Button(action: onSelect) {
      HStack(spacing: 9) {
        Image(systemName: section.systemImage)
          .font(isSelected ? LearningFont.pt13Semibold : LearningFont.pt13)
          .foregroundStyle(isSelected ? activeForeground : inactiveForeground.opacity(0.86))
          .frame(width: 18, alignment: .center)

        Text(section.localizedTitle)
          .font(isSelected ? LearningFont.pt13p5Semibold : LearningFont.pt13Medium)
          .foregroundStyle(isSelected ? activeForeground : inactiveForeground)

        Spacer(minLength: 4)

        if section == .review, let count = reviewCount, count > 0 {
          Text(verbatim: "\(count)")
            .font(LearningFont.pt11Semibold.monospacedDigit())
            .foregroundStyle(isSelected ? activeForeground : inactiveForeground.opacity(0.78))
            .padding(.horizontal, 6)
            .padding(.vertical, 1.5)
            .background {
              Capsule()
                .fill(
                  isSelected
                    ? LearningTheme.accentBadgeFill(for: visualStyle)
                    : LearningTheme.nestedOverlay(for: visualStyle, alpha: 0.08)
                )
            }
        } else if isHovered && !isSelected {
          Text(verbatim: "⌘\(section.shortcutNumber)")
            .font(LearningFont.pt10MediumMonospaced)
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
              .fill(LearningTheme.nestedOverlay(for: visualStyle, alpha: 0.055))
          }
          if isSelected {
            ZStack(alignment: .leading) {
              rowShape
                .fill(LearningTheme.sidebarSelectedFill(for: visualStyle))
                .overlay(
                  rowShape.strokeBorder(
                    LearningTheme.sidebarSelectedBorder(for: visualStyle),
                    lineWidth: LearningTheme.thinBorderWidth
                  )
                )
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
  @Default(.learningWindowSurface) private var surface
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
            .font(LearningFont.pt12p5)
          duration(studyTracker.formattedElapsed)
        }
        .foregroundStyle(runningTint.opacity(isStopHovered ? 1 : 0.86))
        .padding(.horizontal, 7)
        .frame(height: 28)
        .background {
          RoundedRectangle(cornerRadius: LearningTheme.smallCornerRadius, style: .continuous)
            .fill(LearningTheme.nestedOverlay(for: visualStyle, alpha: isStopHovered ? 0.08 : 0.04))
        }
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
          .font(LearningFont.pt12p5)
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
      .font(LearningFont.pt11Medium.monospacedDigit())
      .fixedSize(horizontal: true, vertical: false)
  }
}

private struct SidebarCaptureControl: View {
  @Binding var capturePaused: Bool

  @Environment(\.learningVisualStyle) private var visualStyle
  @Default(.learningWindowSurface) private var surface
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
            .font(LearningFont.pt10p5Semibold)
            .foregroundStyle(tint)
        }
        .frame(width: 18, height: 18)

        Text(status)
          .font(LearningFont.pt11Medium)
          .foregroundStyle(tint.opacity(isHovered ? 1 : 0.9))
          .lineLimit(1)
      }
      .padding(.horizontal, 8)
      .frame(height: 28)
      .background {
        shape.fill(tint.opacity(isHovered ? 0.18 : 0.10))
      }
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
