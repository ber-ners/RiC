import Defaults
import SwiftUI

/// 菜单栏的查词、捕获概览和学习入口。
struct MenuBarPopoverView: View {
  private static let panelWidth: CGFloat = 332
  private static let horizontalInset: CGFloat = 12
  private static let footerButtonHeight: CGFloat = 30
  /// 列表视口高度区间：内容少时按实际高度贴合，只有超过上限才滚动。
  /// 视口约露出 5 条最近捕获；加载更多历史记录后可继续滚动浏览。
  private static let scrollViewportMaxHeight: CGFloat = 266
  private static let scrollSpaceName = "menuBarPopoverScroll"

  let onOpenMainWindow: () -> Void
  let onOpenReview: () -> Void
  let onOpenLexicons: () -> Void
  let onOpenPreferences: () -> Void
  let onSelectVocabulary: (UUID) -> Void
  let onQuit: () -> Void

  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  @State private var coordinator = CaptureCoordinator.shared
  @State private var repository = LearningRepository.shared
  @Default(.ignoreEvents) private var capturePaused
  @Default(.learningVisualStyle) private var visualStyle
  @Default(.dailyNewWordLimit) private var dailyNewLimit
  @Default(.dailyReviewLimit) private var dailyReviewLimit
  @Default(.learningSourceCapturedEnabled) private var learningSourceCapturedEnabled
  @Default(.learningSourceWordbookEnabled) private var learningSourceWordbookEnabled
  @Default(.learningSourceManualEnabled) private var learningSourceManualEnabled

  @State private var lookupQuery: String = ""
  @State private var lookupResults: [(entry: LexiconEntry, sourceName: String)] = []
  @State private var optionalSentence: String = ""
  @State private var showSentenceField: Bool = false
  @State private var statusMessage: String?
  @State private var lookupTask: Task<Void, Never>?
  @State private var isLookingUp = false
  @State private var statusClearTask: Task<Void, Never>?
  @State private var reloadTask: Task<Void, Never>?

  init(
    onOpenMainWindow: @escaping () -> Void,
    onOpenReview: @escaping () -> Void,
    onOpenLexicons: @escaping () -> Void,
    onOpenPreferences: @escaping () -> Void,
    onSelectVocabulary: @escaping (UUID) -> Void = { _ in },
    onQuit: @escaping () -> Void
  ) {
    self.onOpenMainWindow = onOpenMainWindow
    self.onOpenReview = onOpenReview
    self.onOpenLexicons = onOpenLexicons
    self.onOpenPreferences = onOpenPreferences
    self.onSelectVocabulary = onSelectVocabulary
    self.onQuit = onQuit
  }

  @State private var stats = StatisticsService.MenuCounts(captures: 0, due: 0, vocabulary: 0)
  /// 今日待复习卡片/按钮口径：与主窗口侧栏角标共用 `DailyReviewPlan`（受每日额度限制）。
  @State private var reviewPlan: DailyReviewPlan?
  /// 是否已加载过概览快照；避免首次渲染时短暂显示 0。
  @State private var hasLoadedOverview = false
  @State private var recentCaptures: [Capture] = []
  @State private var hasEnabledLexicons: Bool = true
  @State private var scrollContentHeight: CGFloat = 0
  @State private var scrollViewportHeight: CGFloat = 0
  @State private var scrollContentOffset: CGFloat = 0

  /// 合并短窗口内的多次失效通知，避免连续提交时重复执行有界读取。
  private func schedulePopoverReload() {
    reloadTask?.cancel()
    reloadTask = Task { @MainActor in
      try? await Task.sleep(for: .milliseconds(50))
      guard !Task.isCancelled else { return }
      stats = repository.statisticsService.menuCounts()
      reviewPlan = repository.reviewService.dailyReviewPlan(
        dailyNewLimit: dailyNewLimit,
        dailyReviewLimit: dailyReviewLimit
      )
      recentCaptures = repository.vocabularyRepository.fetchRecentCaptures(limit: 25)
      hasEnabledLexicons = repository.lexiconSourceRepository.fetchLexiconSources().contains(where: \.isEnabled)
      hasLoadedOverview = true
      reloadTask = nil
    }
  }

  /// 弹窗展示的今日待复习数（与主窗口侧栏角标同一口径）；概览尚未加载时返回 nil。
  private var todayDueCount: Int? {
    guard hasLoadedOverview else { return nil }
    return reviewPlan?.cards.count ?? 0
  }

  /// 只有启用中的学习来源产生的到期词才计入今日待复习；全库到期数仅供提示。
  private var libraryDueCount: Int {
    stats.due
  }

  private var hasLookupQuery: Bool {
    !lookupQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  var body: some View {
    VStack(spacing: 0) {
      // 1. 固定 Header：不参与滚动，避免捕获状态/统计数字在列表滚动时被裁剪。
      header
        .padding(.horizontal, Self.horizontalInset)
        .padding(.top, 11)
        .padding(.bottom, 9)

      Rectangle()
        .fill(LearningTheme.hairline(for: visualStyle).opacity(0.7))
        .frame(height: 0.5)

      // 2. 中间滚动区：仅列表滚动，内容少时按实际高度贴合，超过上限才滚动。
      ScrollView {
        Group {
          if hasLookupQuery {
            lookupSection
          } else {
            recentSection
          }
        }
        .frame(width: Self.panelWidth - Self.horizontalInset * 2, alignment: .leading)
        .padding(.horizontal, Self.horizontalInset)
        .padding(.top, 6)
        .padding(.bottom, 9)
        .background {
          GeometryReader { proxy in
            Color.clear.preference(
              key: PopoverScrollContentMetricsKey.self,
              value: PopoverScrollContentMetrics(
                height: proxy.size.height,
                offset: proxy.frame(in: .named(Self.scrollSpaceName)).minY
              )
            )
          }
        }
      }
      .coordinateSpace(name: Self.scrollSpaceName)
      .background {
        GeometryReader { proxy in
          Color.clear.preference(key: PopoverScrollViewportHeightKey.self, value: proxy.size.height)
        }
      }
      .onPreferenceChange(PopoverScrollContentMetricsKey.self) { metrics in
        scrollContentHeight = metrics.height
        scrollContentOffset = metrics.offset
      }
      .onPreferenceChange(PopoverScrollViewportHeightKey.self) { height in
        scrollViewportHeight = height
      }
      .scrollIndicators(.hidden)
      .frame(width: Self.panelWidth, alignment: .leading)
      .frame(maxHeight: Self.scrollViewportMaxHeight)
      // 竖向固定后 ScrollView 按内容天然高度贴合，只有超过上限才固定视口高度并滚动。
      .fixedSize(horizontal: false, vertical: true)
      .clipped()
      // 列表可滚动时在上下边缘轻淡出，避免滚动内容硬切；默认态内容完整时无遮罩。
      .overlay(alignment: .top) {
        if showsScrollFade(edge: .top) {
          scrollEdgeFade(edge: .top)
        }
      }
      .overlay(alignment: .bottom) {
        if showsScrollFade(edge: .bottom) {
          scrollEdgeFade(edge: .bottom)
        }
      }

      // 3. 固定 Footer：顶部极淡分隔线 + 打开学习窗口/设置/退出透明图标按钮。
      Rectangle()
        .fill(LearningTheme.hairline(for: visualStyle).opacity(0.7))
        .frame(height: 0.5)

      footer
        .padding(.horizontal, Self.horizontalInset)
        .padding(.top, 7)
        .padding(.bottom, 10)
    }
    .frame(width: Self.panelWidth)
    .background {
      MarginLayeredGlassBackground(layer: .popover)
    }
    .environment(\.learningVisualStyle, visualStyle)
    .tint(LearningTheme.primaryAccent(for: visualStyle))
    .accentColor(LearningTheme.primaryAccent(for: visualStyle))
    .preferredColorScheme(LearningTheme.prefersLightBackdropText(for: visualStyle) ? .light : .dark)
    .onAppear {
      statusMessage = nil
      schedulePopoverReload()
      performLookup(lookupQuery)
      StudyTimeTracker.shared.setPopoverVisible(true)
    }
    .onChange(of: repository.vocabularyVersion) {
      schedulePopoverReload()
    }
    .onChange(of: repository.reviewVersion) {
      schedulePopoverReload()
    }
    .onChange(of: dailyNewLimit) { _, _ in
      schedulePopoverReload()
    }
    .onChange(of: dailyReviewLimit) { _, _ in
      schedulePopoverReload()
    }
    .onChange(of: learningSourceCapturedEnabled) { _, _ in
      schedulePopoverReload()
    }
    .onChange(of: learningSourceWordbookEnabled) { _, _ in
      schedulePopoverReload()
    }
    .onChange(of: learningSourceManualEnabled) { _, _ in
      schedulePopoverReload()
    }
    .onDisappear {
      lookupTask?.cancel()
      lookupTask = nil
      statusClearTask?.cancel()
      statusClearTask = nil
      reloadTask?.cancel()
      reloadTask = nil
      // 面板关闭时丢弃一次性的查词与概览快照，避免隐藏期间继续占用常驻内存。
      lookupResults = []
      recentCaptures = []
      stats = StatisticsService.MenuCounts(captures: 0, due: 0, vocabulary: 0)
      reviewPlan = nil
      hasLoadedOverview = false
      statusMessage = nil
      optionalSentence = ""
      showSentenceField = false
      StudyTimeTracker.shared.setPopoverVisible(false)
    }
    .onChange(of: lookupQuery) { _, newValue in
      performLookup(newValue)
    }
  }

  /// 仅在内容确实超出视口且未滚动到对应边缘时显示淡出。
  private func showsScrollFade(edge: VerticalEdge) -> Bool {
    let overflow = scrollContentHeight - scrollViewportHeight
    guard overflow > 0.5 else { return false }
    switch edge {
    case .top:
      return scrollContentOffset < -0.5
    case .bottom:
      return scrollContentOffset > -overflow + 0.5
    }
  }

  /// 滚动容器边缘的极轻遮罩淡出：仅覆盖 ScrollView 自身的窄边，不遮挡内容卡片。
  private func scrollEdgeFade(edge: VerticalEdge) -> some View {
    let fill = LearningTheme.prefersLightBackdropText(for: visualStyle)
      ? Color(red: 24.0 / 255, green: 28.0 / 255, blue: 36.0 / 255)
      : Color.black
    return LinearGradient(
      colors: [fill.opacity(0.14), fill.opacity(0)],
      startPoint: edge == .top ? .top : .bottom,
      endPoint: edge == .top ? .bottom : .top
    )
    .frame(height: 12)
    .allowsHitTesting(false)
  }

  /// 固定 Header：搜索框 + 警告/瞬态反馈横幅 + 状态与概览（以及未启用词库入口），不随列表滚动。
  private var header: some View {
    VStack(alignment: .leading, spacing: 8) {
      lookupField

      VStack(alignment: .leading, spacing: 6) {
        if let error = repository.persistenceError ?? StudyTimeTracker.shared.persistenceError {
          LearningBanner(kind: .warning, message: error)
        }
        if let warning = Storage.shared.databaseRecoveryWarning {
          LearningBanner(kind: .warning, message: warning)
        }
        if let feedback = statusMessage
          ?? (coordinator.isShowingTransientFeedback ? coordinator.lastCaptureBanner : nil) {
          LearningBanner(kind: .success, message: feedback)
            .transition(.opacity)
        }
      }
      .animation(LearningMotion.resolve(LearningMotion.reveal, reduceMotion: reduceMotion), value: statusMessage)
      .animation(
        LearningMotion.resolve(LearningMotion.reveal, reduceMotion: reduceMotion),
        value: coordinator.isShowingTransientFeedback
      )

      statusAndOverviewSection

      if !hasEnabledLexicons {
        lexiconLink
      }
    }
  }

  /// 合并的顶部信息条：左侧捕获状态点 + 开关，右侧三栏紧凑概览（无卡片外框）。
  private var statusAndOverviewSection: some View {
    let primaryText = LearningTheme.primaryText(for: visualStyle)
    let accent = LearningTheme.primaryAccent(for: visualStyle)
    let dueCount = todayDueCount
    let dueValue = dueCount ?? 0
    let dueHelp = dueCount.map { dueTodayHelp(todayDue: $0) } ?? ""
    let statusTint = capturePaused ? LearningTheme.amber : LearningTheme.pomodoroGreen
    let statusText = capturePaused
      ? NSLocalizedString("Paused", comment: "")
      : NSLocalizedString("Capturing", comment: "")
    let statusDetail = capturePaused
      ? NSLocalizedString("Selections stay untouched until you resume.", comment: "")
      : NSLocalizedString("Selected text is collected quietly.", comment: "")
    let switchLabel = capturePaused
      ? NSLocalizedString("Resume Quiet Capture", comment: "")
      : NSLocalizedString("Pause Quiet Capture", comment: "")

    return HStack(alignment: .center, spacing: 5) {
      HStack(alignment: .center, spacing: 5) {
        Circle()
          .fill(statusTint.opacity(capturePaused ? 0.85 : 0.8))
          .frame(width: 6, height: 6)

        Text(statusText)
          .font(LearningFont.pt10p5Medium)
          .foregroundStyle(primaryText.opacity(0.85))
          .lineLimit(1)
          .fixedSize(horizontal: true, vertical: false)

        Toggle("", isOn: Binding(
          get: { !capturePaused },
          set: { capturePaused = !$0 }
        ))
        .labelsHidden()
        .toggleStyle(.switch)
        .controlSize(.mini)
        .tint(statusTint.opacity(0.78))
        .accessibilityLabel(switchLabel)
        .accessibilityValue(statusText)
        .accessibilityHint(statusDetail)
        .accessibilityIdentifier("capture-pause-switch")
      }
      .help(statusDetail)

      Spacer(minLength: 2)

      HStack(alignment: .center, spacing: 0) {
        overviewMetric(
          title: NSLocalizedString("Captured", comment: ""),
          value: stats.captures,
          tint: primaryText,
          isPlaceholder: false
        )
        .accessibilityLabel(NSLocalizedString("Captured Today", comment: ""))
        .accessibilityValue(String(describing: stats.captures))
        overviewDivider
        if dueValue > 0 {
          Button {
            onOpenReview()
          } label: {
            overviewMetric(
              title: NSLocalizedString("Due", comment: ""),
              value: dueValue,
              tint: accent,
              isPlaceholder: false
            )
          }
          .buttonStyle(MarginPressButtonStyle(scale: 0.97, opacity: 0.85))
          .help(dueHelp)
          .accessibilityLabel(NSLocalizedString("Due for Review Today", comment: ""))
          .accessibilityValue(String(describing: dueValue))
          .accessibilityHint(dueHelp)
        } else {
          overviewMetric(
            title: NSLocalizedString("Due", comment: ""),
            value: dueValue,
            tint: primaryText,
            isPlaceholder: dueCount == nil
          )
          .help(dueHelp)
          .accessibilityLabel(NSLocalizedString("Due for Review Today", comment: ""))
          .accessibilityValue(dueCount == nil ? "—" : String(describing: dueValue))
          .accessibilityHint(dueHelp)
        }
        overviewDivider
        overviewMetric(
          title: NSLocalizedString("Words", comment: ""),
          value: stats.vocabulary,
          tint: primaryText,
          isPlaceholder: false
        )
        .accessibilityLabel(NSLocalizedString("Total Words", comment: ""))
        .accessibilityValue(String(describing: stats.vocabulary))
      }
    }
    .frame(minHeight: 34)
  }

  private var overviewDivider: some View {
    Rectangle()
      .fill(LearningTheme.hairline(for: visualStyle))
      .frame(width: 0.5, height: 18)
      .padding(.horizontal, 1)
  }

  private func overviewMetric(
    title: String,
    value: Int,
    tint: Color,
    isPlaceholder: Bool
  ) -> some View {
    VStack(spacing: 1) {
      Text(verbatim: isPlaceholder ? "—" : "\(value)")
        .font(LearningFont.pt12p5Medium.monospacedDigit())
        .foregroundStyle(isPlaceholder ? LearningTheme.secondaryText(for: visualStyle) : tint)
        .lineLimit(1)
        .fixedSize(horizontal: true, vertical: false)
        .contentTransition(.numericText())
      Text(title)
        .font(LearningFont.pt9)
        .foregroundStyle(LearningTheme.secondaryText(for: visualStyle).opacity(0.85))
        .lineLimit(1)
        .fixedSize(horizontal: true, vertical: false)
    }
    .padding(.horizontal, 1)
    .padding(.vertical, 2)
    .animation(
      LearningMotion.resolve(LearningMotion.digitFlip, reduceMotion: reduceMotion),
      value: MiniStatValue(value: value, isPlaceholder: isPlaceholder)
    )
  }

  private var lookupField: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 8) {
        LearningSearchField(
          placeholder: NSLocalizedString("Look up or collect an English word…", comment: ""),
          text: $lookupQuery,
          onSubmit: { quickAddCurrentQuery() },
          accessibilityIdentifier: "quick-add-word-field",
          appearance: .popover
        )

        if hasLookupQuery {
          Button {
            withAnimation(LearningMotion.resolve(LearningMotion.disclosure, reduceMotion: reduceMotion)) {
              showSentenceField.toggle()
            }
          } label: {
            Image(systemName: showSentenceField ? "text.quote" : "plus.bubble")
              .font(.caption)
          }
          .buttonStyle(LearningGlassPillButtonStyle())
          .accessibilityLabel(NSLocalizedString(showSentenceField ? "Hide Sentence Input" : "Add Original Sentence", comment: ""))

          let isMultiWord = lookupQuery.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: \.isWhitespace).count >= 2
          let autoSplitEnabled = Defaults[.autoExtractWordsFromPhrases]
          let collectTitle = NSLocalizedString(
            isMultiWord
              ? (autoSplitEnabled ? "Extract & Collect" : "Collect Full Sentence")
              : "Collect",
            comment: ""
          )
          Button(collectTitle) {
            quickAddCurrentQuery()
          }
          .buttonStyle(LearningPrimaryCTAButtonStyle(cornerRadius: 8))
          .accessibilityIdentifier("quick-add-word-button")
        }
      }

      if showSentenceField && hasLookupQuery {
        let sentenceShape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        TextField("Add a sentence…", text: $optionalSentence)
          .textFieldStyle(.plain)
          .font(.caption)
          .padding(.horizontal, 10)
          .padding(.vertical, 6)
          .background {
            sentenceShape.fill(LearningTheme.controlSurfaceFill(for: visualStyle))
          }
          .overlay(
            sentenceShape.strokeBorder(
              LearningTheme.primaryText(for: visualStyle).opacity(0.08),
              lineWidth: 0.5
            )
          )
          .transition(.opacity)
      }
    }
    .animation(LearningMotion.resolve(LearningMotion.disclosure, reduceMotion: reduceMotion), value: showSentenceField)
  }

  private var lexiconLink: some View {
    Button {
      onOpenLexicons()
    } label: {
      HStack(spacing: 6) {
        Image(systemName: "books.vertical")
          .font(.caption)
          .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
        Text(NSLocalizedString("Enable Local Lexicon", comment: ""))
          .font(.caption)
          .foregroundStyle(LearningTheme.primaryText(for: visualStyle))
        Spacer()
        Image(systemName: "chevron.right")
          .font(LearningFont.pt9Semibold)
          .foregroundStyle(LearningTheme.secondaryText(for: visualStyle).opacity(0.8))
      }
      .padding(.horizontal, 10)
      .padding(.vertical, 7)
      .contentShape(RoundedRectangle(cornerRadius: LearningTheme.itemCornerRadius, style: .continuous))
    }
    .buttonStyle(MarginPressButtonStyle(scale: 0.985, opacity: 0.92))
    .marginHoverHighlight(hoverOpacity: 0.055)
    .accessibilityLabel(NSLocalizedString("Enable Local Lexicon", comment: ""))
  }

  private var lookupSection: some View {
    VStack(alignment: .leading, spacing: 4) {
      sectionTitle(NSLocalizedString("Lexicon Match", comment: ""))

      if isLookingUp {
        Text(NSLocalizedString("Looking up…", comment: ""))
          .font(.caption)
          .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
      } else if lookupResults.isEmpty {
        Text(NSLocalizedString("No match — collect directly", comment: ""))
          .font(.caption)
          .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
      } else {
        ForEach(lookupResults.prefix(5), id: \.entry.id) { item in
          LookupResultPopoverRow(
            entry: item.entry,
            sourceName: item.sourceName
          ) {
            addFromLookup(item.entry, sourceName: item.sourceName)
          }
        }
      }
    }
  }

  private var recentSection: some View {
    VStack(alignment: .leading, spacing: 4) {
      if recentCaptures.isEmpty {
        Text(verbatim: capturePaused
          ? NSLocalizedString("Capture paused", comment: "")
          : NSLocalizedString("Nothing captured yet", comment: ""))
          .font(.caption)
          .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.vertical, 10)
      } else {
        ForEach(Array(recentCaptures.enumerated()), id: \.element.id) { index, capture in
          RecentCapturePopoverRow(capture: capture) {
            if let vocabId = capture.vocabulary?.id {
              onSelectVocabulary(vocabId)
            } else {
              onOpenMainWindow()
            }
          }
          if index < recentCaptures.count - 1 {
            Rectangle()
              .fill(LearningTheme.hairline(for: visualStyle).opacity(0.7))
              .frame(height: 0.5)
              .padding(.horizontal, 9)
          }
        }
      }
    }
  }

  private var footer: some View {
    let buttonHeight = Self.footerButtonHeight
    let iconShape = AnyShape(RoundedRectangle(cornerRadius: 7, style: .continuous))

    return HStack(spacing: 3) {
      Button {
        onOpenMainWindow()
      } label: {
        Image(systemName: "book")
          .font(.caption)
          .frame(width: 28, height: buttonHeight)
          .contentShape(iconShape)
      }
      .buttonStyle(MarginPressButtonStyle(scale: 0.94, opacity: 0.85))
      .marginHoverHighlight(shape: iconShape, hoverOpacity: 0.07)
      .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
      .accessibilityIdentifier("open-learning-window")
      .accessibilityLabel(NSLocalizedString("Open Learning Window", comment: ""))
      .help(NSLocalizedString("Open Learning Window", comment: ""))

      Spacer(minLength: 2)

      Button {
        onOpenPreferences()
      } label: {
        Image(systemName: "gearshape")
          .font(.caption)
          .frame(width: 28, height: buttonHeight)
          .contentShape(iconShape)
      }
      .buttonStyle(MarginPressButtonStyle(scale: 0.94, opacity: 0.85))
      .marginHoverHighlight(shape: iconShape, hoverOpacity: 0.07)
      .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
      .accessibilityLabel(NSLocalizedString("Preferences", comment: ""))

      Button {
        onQuit()
      } label: {
        Image(systemName: "power")
          .font(.caption)
          .frame(width: 28, height: buttonHeight)
          .contentShape(iconShape)
      }
      .buttonStyle(MarginPressButtonStyle(scale: 0.94, opacity: 0.85))
      .marginHoverHighlight(shape: iconShape, hoverOpacity: 0.07)
      .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
      .accessibilityLabel(NSLocalizedString("Quit RiC", comment: ""))
    }
  }

  /// 今日待复习提示：明确今日额度口径，并补充全库到期总数（不参与按钮/卡片计数）。
  private func dueTodayHelp(todayDue: Int) -> String {
    let base = String(
      format: NSLocalizedString("Today's review plan: %@ due today", comment: ""),
      String(describing: todayDue)
    )
    guard libraryDueCount > todayDue else { return base }
    let total = String(
      format: NSLocalizedString("Library total: %@ due", comment: ""),
      String(describing: libraryDueCount)
    )
    return base + " · " + total
  }

  private func sectionTitle(_ title: String) -> some View {
    Text(title)
      .font(LearningFont.pt10p5Semibold)
      .foregroundStyle(LearningTheme.secondaryText(for: visualStyle).opacity(0.9))
      .accessibilityAddTraits(.isHeader)
  }

  private struct MiniStatValue: Hashable {
    let value: Int
    let isPlaceholder: Bool
  }

  private func showTransientStatus(_ message: String) {
    statusMessage = message
    statusClearTask?.cancel()
    statusClearTask = Task { @MainActor in
      try? await Task.sleep(for: .seconds(2.5))
      if !Task.isCancelled {
        statusMessage = nil
      }
    }
  }

  private func performLookup(_ query: String) {
    lookupTask?.cancel()
    let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
    lookupResults = []
    isLookingUp = !trimmed.isEmpty
    guard !trimmed.isEmpty else { return }

    let sources = repository.lexiconSourceRepository.enabledLexiconDescriptors()
    lookupTask = Task {
      try? await Task.sleep(for: .milliseconds(180))
      guard !Task.isCancelled else { return }
      let matcher = LexiconMatcher(store: Storage.shared.lexiconStore)
      let results = (try? await matcher.search(query: trimmed, sources: sources, limit: 8)) ?? []
      guard !Task.isCancelled else { return }
      await MainActor.run {
        if lookupQuery.trimmingCharacters(in: .whitespacesAndNewlines) == trimmed {
          lookupResults = results
          isLookingUp = false
        }
      }
    }
  }

  private func addFromLookup(_ entry: LexiconEntry, sourceName: String) {
    let match = LexiconMatchResult(entry: entry, sourceName: sourceName, strategy: .exactSurface)
    _ = repository.vocabularyRepository.addManualVocabulary(
      word: entry.word,
      surfaceForm: lookupQuery.trimmingCharacters(in: .whitespacesAndNewlines),
      contextSentence: optionalSentence,
      matchResult: match
    )
    guard repository.persistenceError == nil else { return }
    showTransientStatus(String(format: NSLocalizedString("Collected: %@ [%@]", comment: ""), String(describing: entry.word), String(describing: sourceName)))
    lookupQuery = ""
    optionalSentence = ""
    lookupResults = []
    showSentenceField = false
  }

  private func quickAddCurrentQuery() {
    let trimmed = lookupQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return }

    if let first = lookupResults.first, first.entry.normalizedWord == trimmed.lowercased() {
      addFromLookup(first.entry, sourceName: first.sourceName)
      return
    }

    let sources = repository.lexiconSourceRepository.enabledLexiconDescriptors()
    let sentence = optionalSentence

    let extractWords = Defaults[.autoExtractWordsFromPhrases]
      && trimmed.split(whereSeparator: \.isWhitespace).count >= 2
    let filterCodeTokens = Defaults[.filterCodeTokens]

    Task {
      let matcher = LexiconMatcher(store: Storage.shared.lexiconStore)
      if extractWords {
        let extracted = await Self.extractWords(from: trimmed, filterCodeTokens: filterCodeTokens)
        if !extracted.isEmpty {
          var matches: [LexiconMatchResult?] = []
          for candidate in extracted {
            let match = try? await matcher.match(
              surfaceForm: candidate.surfaceForm,
              lemma: candidate.lemma,
              contextSentence: candidate.contextSentence,
              sources: sources
            )
            matches.append(match)
          }
          let saved = zip(extracted, matches).map { candidate, match in
            repository.vocabularyRepository.addManualVocabulary(
              word: match?.entry.word ?? candidate.lemma ?? candidate.surfaceForm,
              surfaceForm: candidate.surfaceForm,
              contextSentence: sentence.isEmpty ? candidate.contextSentence : sentence,
              matchResult: match,
              sourceAppName: NSLocalizedString("Dialogue Word Extraction", comment: ""),
              deferSave: true
            )
          }
          guard repository.saveContext() else { return }
          for (vocabulary, match) in zip(saved, matches) where match == nil {
            repository.aiEnrichmentService.scheduleAutoAIEnrichmentIfEnabled(for: vocabulary)
          }
          let preview = saved.prefix(3).map(\.displayWord).joined(separator: ", ")
          let more = saved.count > 3 ? NSLocalizedString(" etc.", comment: "") : ""
          showTransientStatus(String(format: NSLocalizedString("%@ words extracted and collected: %@%@", comment: ""), String(describing: saved.count), String(describing: preview), String(describing: more)))
          clearQuickAddInput(ifMatching: trimmed)
          return
        }
      }

      let match = try? await matcher.match(
        surfaceForm: trimmed,
        contextSentence: sentence.isEmpty ? nil : sentence,
        sources: sources
      )
      let vocabulary = repository.vocabularyRepository.addManualVocabulary(
        word: trimmed,
        surfaceForm: trimmed,
        contextSentence: sentence,
        matchResult: match
      )
      guard repository.persistenceError == nil else { return }
      let tag = match.map { " [\($0.sourceName)]" } ?? NSLocalizedString("[No lexicon match]", comment: "")
      showTransientStatus(String(format: NSLocalizedString("Collected: %@%@", comment: ""), String(describing: vocabulary.displayWord), String(describing: tag)))
      clearQuickAddInput(ifMatching: trimmed)
    }
  }

  @concurrent private static func extractWords(from text: String, filterCodeTokens: Bool) async -> [FilteredCaptureCandidate] {
    CaptureFilterPipeline.extractDialogueWords(from: text, filterCodeTokens: filterCodeTokens)
  }

  private func clearQuickAddInput(ifMatching query: String) {
    guard lookupQuery.trimmingCharacters(in: .whitespacesAndNewlines) == query else { return }
    lookupQuery = ""
    optionalSentence = ""
    lookupResults = []
    showSentenceField = false
  }

}

private struct PopoverScrollContentMetrics: Equatable {
  let height: CGFloat
  let offset: CGFloat
}

private struct PopoverScrollContentMetricsKey: PreferenceKey {
  static let defaultValue = PopoverScrollContentMetrics(height: 0, offset: 0)
  static func reduce(value: inout PopoverScrollContentMetrics, nextValue: () -> PopoverScrollContentMetrics) {
    value = nextValue()
  }
}

private struct PopoverScrollViewportHeightKey: PreferenceKey {
  static let defaultValue: CGFloat = 0
  static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
    value = nextValue()
  }
}

/// 最近捕获行的可测试展示模型：来源去重、副标题优先级与徽章文案。
nonisolated struct RecentCapturePresentation: Equatable, Sendable {
  let word: String
  /// 词库徽章：命中词库时显示；与应用来源同名（忽略大小写/首尾空白）时去重只显示这一处。
  let lexiconName: String?
  /// 来源应用名：仅在与词库徽章不同名、且没有其它可替代徽章时单独显示。
  let sourceAppName: String?
  /// 副标题：优先释义（清理换行）；其次原句；都没有时为占位文案。
  let subtitle: String
  let isPlaceholderSubtitle: Bool

  init(
    word: String,
    sourceAppName: String?,
    matchedLexiconName: String?,
    meaning: String?,
    contextSentence: String?,
    noDefinitionPlaceholder: String = NSLocalizedString("No definition yet", comment: "")
  ) {
    self.word = word
    let sources = Self.deduplicatedSources(
      sourceAppName: sourceAppName,
      matchedLexiconName: matchedLexiconName
    )
    self.lexiconName = sources.lexiconName
    self.sourceAppName = sources.sourceAppName
    let normalizedMeaning = Self.singleLine(meaning)
    let normalizedSentence = Self.singleLine(contextSentence)
    if let normalizedMeaning {
      self.subtitle = normalizedMeaning
      self.isPlaceholderSubtitle = false
    } else if let normalizedSentence {
      self.subtitle = normalizedSentence
      self.isPlaceholderSubtitle = false
    } else {
      self.subtitle = noDefinitionPlaceholder
      self.isPlaceholderSubtitle = true
    }
  }

  /// 来源应用与命中词库同名（忽略大小写与首尾空白）时只保留词库规范写法一处徽章，避免重复。
  static func deduplicatedSources(
    sourceAppName: String?,
    matchedLexiconName: String?
  ) -> (lexiconName: String?, sourceAppName: String?) {
    let app = cleaned(sourceAppName)
    let lexicon = cleaned(matchedLexiconName)
    switch (app, lexicon) {
    case let (app?, lexicon?):
      if lexicon.caseInsensitiveCompare(app) == .orderedSame {
        return (lexicon, nil)
      }
      return (lexicon, app)
    case let (_, lexicon?):
      return (lexicon, nil)
    case let (app?, nil):
      return (nil, app)
    case (nil, nil):
      return (nil, nil)
    }
  }

  /// 展示层短词库徽章：内置词库映射为 `shortBadge`（如 `CET-6`），其余保留清理后的名称。
  /// 仅用于展示，不改变 `lexiconName` 的既有语义。
  var lexiconBadge: String? {
    guard let lexiconName else { return nil }
    return Self.shortLexiconBadge(for: lexiconName)
  }

  /// 将词库全名（如本地化的「大学英语六级 (CET-6)」或英文全名）折叠为短徽章；无法匹配时原样返回。
  nonisolated static func shortLexiconBadge(for lexiconName: String) -> String {
    let trimmed = lexiconName.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return lexiconName }
    let prefixBeforeParen: String? = {
      guard let open = trimmed.firstIndex(of: "(") else { return nil }
      let prefix = trimmed[..<open].trimmingCharacters(in: .whitespacesAndNewlines)
      return prefix.isEmpty ? nil : prefix
    }()
    if let builtin = BuiltinLexiconCatalog.all.first(where: { info in
      let candidates = [info.name, info.shortBadge, info.tag]
      if candidates.contains(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) {
        return true
      }
      if let prefixBeforeParen,
         [info.shortBadge, info.tag].contains(where: { $0.caseInsensitiveCompare(prefixBeforeParen) == .orderedSame }) {
        return true
      }
      return false
    }) {
      return builtin.shortBadge
    }
    if let open = trimmed.firstIndex(of: "("),
       let close = trimmed.lastIndex(of: ")"),
       open < close {
      let inner = trimmed[trimmed.index(after: open)..<close]
        .trimmingCharacters(in: .whitespacesAndNewlines)
      if !inner.isEmpty, inner.count <= 16 {
        return inner
      }
    }
    return trimmed
  }

  private static func cleaned(_ value: String?) -> String? {
    guard let value else { return nil }
    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? nil : trimmed
  }

  private static func singleLine(_ value: String?) -> String? {
    guard let value else { return nil }
    let normalized = value
      .replacingOccurrences(of: "\r\n", with: " ")
      .replacingOccurrences(of: "\n", with: " ")
      .replacingOccurrences(of: "\r", with: " ")
      .split(whereSeparator: \.isWhitespace)
      .joined(separator: " ")
    return normalized.isEmpty ? nil : normalized
  }
}

private struct RecentCapturePopoverRow: View {
  let capture: Capture
  let onTap: () -> Void

  @Environment(\.learningVisualStyle) private var visualStyle
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var isHovered = false

  var body: some View {
    let presentation = RecentCapturePresentation(
      word: capture.vocabulary?.displayWord ?? capture.surfaceForm,
      sourceAppName: capture.sourceAppName,
      matchedLexiconName: capture.vocabulary?.matchedLexiconName,
      meaning: capture.vocabulary?.meaning,
      contextSentence: capture.contextSentence
    )
    let shape = RoundedRectangle(cornerRadius: LearningTheme.itemCornerRadius, style: .continuous)

    Button(action: onTap) {
      VStack(alignment: .leading, spacing: 1) {
        HStack(spacing: 6) {
          Text(presentation.word)
            .font(.subheadline.weight(.medium))
            .foregroundStyle(LearningTheme.primaryText(for: visualStyle))
            .lineLimit(1)
            .layoutPriority(1)
          Spacer(minLength: 4)
          if let lexicon = presentation.lexiconBadge {
            Text(lexicon)
              .font(LearningFont.pt9)
              .foregroundStyle(LearningTheme.secondaryText(for: visualStyle).opacity(0.75))
              .lineLimit(1)
              .truncationMode(.tail)
              .frame(maxWidth: 84, alignment: .trailing)
              .layoutPriority(-1)
          }
          if let sourceApp = presentation.sourceAppName {
            Text(sourceApp)
              .font(LearningFont.pt9)
              .foregroundStyle(LearningTheme.secondaryText(for: visualStyle).opacity(0.6))
              .lineLimit(1)
              .truncationMode(.tail)
              .frame(maxWidth: 76, alignment: .trailing)
              .layoutPriority(-1)
          }
          Image(systemName: "chevron.right")
            .font(LearningFont.pt9Semibold)
            .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
            .opacity(isHovered ? 0.85 : 0)
            .layoutPriority(0)
        }
        Text(presentation.subtitle)
          .font(.caption)
          .foregroundStyle(
            LearningTheme.secondaryText(for: visualStyle)
              .opacity(presentation.isPlaceholderSubtitle ? 0.6 : 0.95)
          )
          .lineLimit(1)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.vertical, 5)
      .padding(.horizontal, 9)
      .background(
        shape.fill(LearningTheme.nestedOverlay(for: visualStyle, alpha: isHovered ? 0.065 : 0))
      )
      .contentShape(shape)
    }
    .buttonStyle(MarginPressButtonStyle(scale: 0.985, opacity: 0.92))
    .onHover { hovering in
      withAnimation(LearningMotion.resolve(LearningMotion.hover, reduceMotion: reduceMotion)) {
        isHovered = hovering
      }
    }
  }
}

private struct LookupResultPopoverRow: View {
  let entry: LexiconEntry
  let sourceName: String
  let onCollect: () -> Void

  @Environment(\.learningVisualStyle) private var visualStyle
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var isHovered = false

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: LearningTheme.itemCornerRadius, style: .continuous)
    HStack(alignment: .top, spacing: 6) {
      VStack(alignment: .leading, spacing: 1) {
        HStack(spacing: 5) {
          Text(entry.word)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(LearningTheme.primaryText(for: visualStyle))
            .lineLimit(1)
            .layoutPriority(1)
          if let phonetic = entry.phonetic, !phonetic.isEmpty {
            Text(verbatim: "/\(phonetic)/")
              .font(.caption2)
              .foregroundStyle(LearningTheme.secondaryText(for: visualStyle).opacity(0.8))
              .lineLimit(1)
          }
          let shortSource = RecentCapturePresentation.shortLexiconBadge(for: sourceName)
          Text(shortSource)
            .font(LearningFont.pt9)
            .foregroundStyle(LearningTheme.secondaryText(for: visualStyle).opacity(0.68))
            .lineLimit(1)
            .layoutPriority(-1)
        }
        if let meaning = entry.meaning {
          Text(meaning.replacingOccurrences(of: "\n", with: " "))
            .font(.caption)
            .foregroundStyle(LearningTheme.secondaryText(for: visualStyle).opacity(0.92))
            .lineLimit(2)
        }
      }
      Spacer(minLength: 4)
      Button(action: onCollect) {
        Image(systemName: "plus.circle")
          .font(.body)
          .foregroundStyle(
            isHovered
              ? LearningTheme.primaryText(for: visualStyle).opacity(0.9)
              : LearningTheme.secondaryText(for: visualStyle)
          )
          .frame(width: 22, height: 22)
          .contentShape(Rectangle())
      }
      .buttonStyle(MarginPressButtonStyle(scale: 0.9, opacity: 0.85))
      .accessibilityLabel(String(format: NSLocalizedString("Collect %@", comment: ""), String(describing: entry.word)))
    }
    .padding(.vertical, 6)
    .padding(.horizontal, 8)
    .background(
      shape.fill(LearningTheme.nestedOverlay(for: visualStyle, alpha: isHovered ? 0.065 : 0))
    )
    .contentShape(shape)
    .onHover { hovering in
      withAnimation(LearningMotion.resolve(LearningMotion.hover, reduceMotion: reduceMotion)) {
        isHovered = hovering
      }
    }
  }
}

#if DEBUG
#Preview(NSLocalizedString("Menu Bar Popover", comment: "")) {
  LearningRepository.shared.seedPreviewDataIfNeeded()
  return MenuBarPopoverView(
    onOpenMainWindow: {},
    onOpenReview: {},
    onOpenLexicons: {},
    onOpenPreferences: {},
    onSelectVocabulary: { _ in },
    onQuit: {}
  )
}
#endif
