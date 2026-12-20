import Defaults
import SwiftUI

struct ReviewSessionView: View {
  var onNavigateToVocabulary: ((UUID?) -> Void)? = nil
  var onChooseWordbook: (() -> Void)? = nil
  var dailyReviewPlan: DailyReviewPlan? = nil
  var onRefreshDailyReview: (() -> DailyReviewPlan)? = nil

  @Environment(\.accessibilityReduceMotion) var reduceMotion
  @Environment(\.learningVisualStyle) var visualStyle

  @State var repository = LearningRepository.shared
  @State var speech = SpeechSynthesizerService.shared
  @Default(.dailyNewWordLimit) var dailyNewLimit
  @Default(.dailyReviewLimit) var dailyReviewLimit
  @Default(.activeWordbookId) var activeWordbookId
  @Default(.dailyWordbookWordLimit) var dailyWordbookWordLimit
  @Default(.wordbookSelectionMode) var wordbookSelectionMode
  @Default(.wordSelectionPriorities) var wordSelectionPriorities
  @Default(.autoSpeakOnReviewCard) var autoSpeakOnCard
  @Default(.reviewIntensity) var reviewIntensity

  var scope: ReviewQueueScope = .dailyCapture
  @State var queue: [ReviewQueueItem] = []
  @State var queueLoadTask: Task<Void, Never>?
  @State var currentIndex: Int = 0
  @State var retriedVocabularyIDs: Set<UUID> = []
  @State var dailyLimitDeferredCount = 0
  @State var isRevealed: Bool = false
  @State var sessionReviewedCount: Int = 0
  @State var sessionMasteredCount: Int = 0
  /// 评分/掌握操作的撤销栈（LIFO），支持连续 ⌘Z。
  @State var undoStack: [ReviewUndoEntry] = []
  /// 最近一次切卡的退场语义，驱动卡片过渡与补位方向。
  @State var lastExitSemantic: ReviewCardExitSemantic = .advance
  /// 非渲染运行时状态（切卡过渡标记、撤销保护身份、计时起点、笔记防抖任务），
  /// 放入普通引用类型避免高频写入触发整页 body 重算。
  @State var runtime = ReviewSessionRuntime()
  /// 评分反馈胶囊隔离控制器：仅反馈胶囊自身观察显示/隐藏。
  @State var feedbackController = ReviewFeedbackController()
  @State var wordbookState: LearningRepository.TodayWordbookQueueState? = nil
  @State var activeProgress: LearningRepository.WordbookProgress? = nil
  @State var wordbookCompletedInSession: Int = 0
  @State var showWordbookSettings = false
  @State var customLimitText = ""

  // 内联个人笔记编辑与防抖落盘
  @State var showNoteEditor: Bool = false
  @State var isNoteSectionHovered: Bool = false
  @State var noteDraft: String = ""
  @State var measuredCardContentHeight: CGFloat = 0
  @FocusState var isNoteFocused: Bool

  var scheduler: FSRSScheduler {
    FSRSScheduler(parameters: FSRSParameters(intensity: reviewIntensity))
  }
  let cardMaxWidth: CGFloat = 760
  let bottomBarHeight: CGFloat = 88

  init(
    scope: ReviewQueueScope = .dailyCapture,
    onNavigateToVocabulary: ((UUID?) -> Void)? = nil,
    onChooseWordbook: (() -> Void)? = nil,
    dailyReviewPlan: DailyReviewPlan? = nil,
    onRefreshDailyReview: (() -> DailyReviewPlan)? = nil
  ) {
    self.scope = scope
    self.onNavigateToVocabulary = onNavigateToVocabulary
    self.onChooseWordbook = onChooseWordbook
    self.dailyReviewPlan = dailyReviewPlan
    self.onRefreshDailyReview = onRefreshDailyReview
  }

  /// 笔记输入框或词书设置浮层打开时，禁用复习评分/撤销快捷键，避免输入被当作操作。
  var areReviewShortcutsEnabled: Bool {
    !isNoteFocused && !showWordbookSettings
  }

  var currentItem: ReviewQueueItem? {
    guard currentIndex >= 0, currentIndex < queue.count else { return nil }
    return queue[currentIndex]
  }

  /// 卡片视图身份：同一词条被 Again 重新入队后也拥有独立出现身份，确保切卡过渡不残留旧内容。
  var currentCardIdentity: String? {
    guard let item = currentItem else { return nil }
    return "\(item.id)#\(currentIndex)"
  }

  var progressFraction: Double {
    guard !queue.isEmpty else { return 0 }
    return min(1.0, Double(currentIndex) / Double(queue.count))
  }

  var progressLabel: String {
    var parts: [String] = []
    if queueLoadTask != nil {
      return queueLoadingLabel
    }
    if currentItem != nil {
      parts.append(
        String(
          format: NSLocalizedString("Word %@ / %@", comment: ""),
          String(describing: min(currentIndex + 1, queue.count)),
          String(describing: queue.count)
        )
      )
    } else {
      parts.append(NSLocalizedString("End of Queue", comment: ""))
    }
    if let wb = wordbookState, wb.plannedTotal > 0 {
      let done = min(wb.plannedTotal, wb.completedToday + wordbookCompletedInSession)
      parts.append(
        String(
          format: NSLocalizedString("Wordbook %@/%@", comment: ""),
          String(describing: done),
          String(describing: wb.plannedTotal)
        )
      )
    }
    parts.append(
      String(
        format: NSLocalizedString("%@ completed this session", comment: ""),
        String(describing: sessionReviewedCount)
      )
    )
    return parts.joined(separator: " · ")
  }

  var queueLoadingLabel: String {
    scope == .dailyCapture ? NSLocalizedString("Loading Review Queue", comment: "") : NSLocalizedString("Preparing Today's Wordbook", comment: "")
  }

  var wordbookCompactProgressLabel: String {
    var parts: [String] = []
    if let progress = activeProgress {
      // 本地化文件中不存在 "%@ / %@ collected" 键；直接以数字比例展示，避免新增本地化条目。
      parts.append("\(progress.learned.formatted()) / \(progress.total.formatted())")
    }
    if let wb = wordbookState, wb.plannedTotal > 0 {
      let done = min(wb.plannedTotal, wb.completedToday + wordbookCompletedInSession)
      parts.append(String(format: NSLocalizedString("Today %@", comment: ""), "\(done) / \(wb.plannedTotal)"))
    }
    return parts.joined(separator: " · ")
  }

  var customLimitValue: Int? {
    guard let value = Int(customLimitText.trimmingCharacters(in: .whitespaces)), (5...200).contains(value) else { return nil }
    return value
  }

  func commitCustomLimit() {
    guard let value = customLimitValue else { return }
    repository.wordbookService.updateDailyWordbookLimit(value)
  }

  var body: some View {
    // 词书来源只查询一次，避免 body 与顶栏多次触发 SwiftData 全量词库抓取。
    let activeBook = scope == .wordbook ? repository.wordbookService.activeWordbookSource() : nil
    VStack(spacing: 0) {
      topControlBar(activeBook: activeBook)

      if scope == .wordbook && activeBook == nil {
        ContentUnavailableView {
          Label("Choose a Wordbook", systemImage: "book.pages")
        } actions: {
          if let onChooseWordbook {
            Button("Go to Lexicon Management", action: onChooseWordbook)
              .buttonStyle(LearningPrimaryCTAButtonStyle())
          }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      } else if queueLoadTask != nil {
        ProgressView(queueLoadingLabel)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      } else if let item = currentItem {
        reviewWorkspace(for: item)
      } else {
        completionStage
          .id("review-completion")
          .transition(LearningMotion.scaleFadeTransition(scale: 0.985, reduceMotion: reduceMotion))
      }
    }
    .overlay(alignment: .bottom) {
      ReviewRatingFeedbackOverlay(controller: feedbackController)
    }
    .onAppear {
      // 初次挂载不进入父级可能存在的动画事务，避免队列赋值触发切卡过渡。
      var transaction = Transaction()
      transaction.animation = nil
      withTransaction(transaction) {
        loadQueue()
      }
    }
    .task(id: "\(activeWordbookId ?? "")-\(repository.lexiconVersion)") {
      guard let activeWordbookId, let uuid = UUID(uuidString: activeWordbookId) else {
        activeProgress = nil
        return
      }
      // 词库版本可能在切卡期间连续变化；延后全表聚合，避免与卡片动画争抢主线程。
      try? await Task.sleep(for: .milliseconds(180))
      guard !Task.isCancelled else { return }
      let progress = await repository.wordbookService.wordbookProgress(for: uuid)
      guard !Task.isCancelled else { return }
      activeProgress = progress
    }
    .onDisappear {
      queueLoadTask?.cancel()
      queueLoadTask = nil
      runtime.cardTransitionToken &+= 1
      runtime.isCardTransitioning = false
      runtime.pendingDailyPlan = nil
      feedbackController.cancel()
      flushNoteImmediately()
      repository.flushDeferredReviewSave()
      speech.stop()
    }
    .onChange(of: activeWordbookId) { _, _ in
      if scope == .wordbook { loadQueue() }
    }
    .onChange(of: dailyWordbookWordLimit) { _, _ in
      if scope == .wordbook { loadQueue() }
    }
    .onChange(of: wordbookSelectionMode) { _, _ in
      if scope == .wordbook { loadQueue() }
    }
    .onChange(of: wordSelectionPriorities) { _, _ in
      if scope == .wordbook { loadQueue() }
    }
    .onChange(of: dailyNewLimit) { _, _ in
      if scope == .dailyCapture && dailyReviewPlan == nil { loadQueue() }
    }
    .onChange(of: dailyReviewLimit) { _, _ in
      if scope == .dailyCapture && dailyReviewPlan == nil { loadQueue() }
    }
    .onChange(of: dailyReviewPlan) { _, plan in
      if scope == .dailyCapture, let plan { updateDailyQueue(from: plan) }
    }
    .onChange(of: isNoteFocused) { oldValue, newValue in
      if oldValue && !newValue {
        flushNoteImmediately()
      }
    }
  }

  // MARK: - Top Control Bar & Stage Progress Header

  func topControlBar(activeBook: LexiconSource?) -> some View {
    HStack(alignment: .center, spacing: 12) {
      if scope == .wordbook, let book = activeBook {
        VStack(alignment: .leading, spacing: 3) {
          HStack(alignment: .firstTextBaseline, spacing: 8) {
            Label(NSLocalizedString("Daily Wordbook", comment: ""), systemImage: "book.closed.fill")
              .font(.caption.weight(.semibold))
              .foregroundStyle(LearningTheme.primaryAccent(for: visualStyle))
            Text(book.name)
              .font(.headline)
              .lineLimit(1)
              .truncationMode(.tail)
          }
          if !wordbookCompactProgressLabel.isEmpty {
            Text(wordbookCompactProgressLabel)
              .font(.caption.monospacedDigit())
              .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
              .lineLimit(1)
              .truncationMode(.tail)
          }
        }
      } else if scope == .dailyCapture {
        Text(progressLabel)
          .font(.caption.monospacedDigit())
          .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
          .lineLimit(1)
          .truncationMode(.tail)
      }

      Spacer(minLength: 8)

      Button {
        undoLastReview()
      } label: {
        HStack(spacing: 4) {
          Image(systemName: "arrow.uturn.backward")
            .font(.caption)
          Text(NSLocalizedString("Undo", comment: ""))
          KeycapBadge("⌘Z")
        }
        .padding(.horizontal, 2)
        .padding(.vertical, 1)
        .fixedSize(horizontal: true, vertical: false)
      }
      .buttonStyle(LearningGlassPillButtonStyle())
      .keyboardShortcut(areReviewShortcutsEnabled ? KeyboardShortcut("z", modifiers: .command) : nil)
      .disabled(undoStack.isEmpty)
      .help(NSLocalizedString("Undo Last Rating", comment: ""))
      .accessibilityLabel(NSLocalizedString("Undo Last Rating", comment: ""))
      .opacity(undoStack.isEmpty ? 0.45 : 1)

      if scope == .wordbook, activeBook != nil {
        Button {
          customLimitText = "\(dailyWordbookWordLimit)"
          showWordbookSettings = true
        } label: {
          Label(NSLocalizedString("Wordbook Settings", comment: ""), systemImage: "gearshape")
            .fixedSize(horizontal: true, vertical: false)
        }
        .buttonStyle(LearningGlassPillButtonStyle())
        .popover(isPresented: $showWordbookSettings, arrowEdge: .bottom) {
          wordbookSettingsPanel
        }
      }

      if scope == .dailyCapture {
        HStack(spacing: 8) {
          HStack(spacing: 6) {
            Text(NSLocalizedString("Auto-Speak", comment: ""))
              .font(.caption.weight(.medium))
              .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
            Toggle(NSLocalizedString("Auto-Speak", comment: ""), isOn: $autoSpeakOnCard)
              .labelsHidden()
              .toggleStyle(.switch)
              .controlSize(.mini)
          }
          .padding(.horizontal, 10)
          .padding(.vertical, 4)
          .background(
            Capsule()
              .fill(LearningTheme.controlSurfaceFill(for: visualStyle))
          )
          .overlay(
            Capsule()
              .strokeBorder(
                LearningTheme.nestedOverlay(for: visualStyle, alpha: 0.07),
                lineWidth: LearningTheme.thinBorderWidth
              )
          )
          .fixedSize(horizontal: true, vertical: false)

          Button {
            loadQueue()
          } label: {
            Label(NSLocalizedString("Refresh Queue", comment: ""), systemImage: "arrow.clockwise")
              .fixedSize(horizontal: true, vertical: false)
          }
          .buttonStyle(LearningGlassPillButtonStyle())
        }
      }
    }
    .padding(.horizontal, 24)
    .padding(.top, 16)
    .padding(.bottom, 10)
  }

  /// 居中舞台顶部信息与进度条：与下方主卡片严格同宽对齐，切卡时不随卡片退场。
  private var stageProgressHeader: some View {
    VStack(alignment: .leading, spacing: 8) {
      if scope == .dailyCapture && queueLoadTask == nil {
        dailyReviewSummary
      }

      if let topicSummary = wordbookState?.yesterdayTopicSummary, !topicSummary.isEmpty {
        HStack(spacing: 6) {
          Image(systemName: "sparkles")
            .font(.caption2.weight(.semibold))
            .foregroundStyle(LearningTheme.indigo)
          Text(
            String(
              format: NSLocalizedString("Yesterday's copy topic: %@", comment: ""),
              String(describing: topicSummary)
            )
          )
          .font(.caption)
          .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
          .lineLimit(1)
          Spacer(minLength: 0)
        }
      }

      HairlineProgressBar(
        progress: progressFraction,
        tint: LearningTheme.primaryAccent(for: visualStyle),
        height: 2.5
      )
    }
  }

  private var wordbookSettingsPanel: some View {
    VStack(alignment: .leading, spacing: 14) {
      VStack(alignment: .leading, spacing: 4) {
        Text("Daily Wordbook")
          .font(.headline)
        Text(wordbookSelectionMode.planDescription)
          .font(.caption)
          .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
      }

      Rectangle()
        .fill(LearningTheme.hairline(for: visualStyle))
        .frame(height: LearningTheme.thinBorderWidth)

      VStack(alignment: .leading, spacing: 8) {
        Text("Daily Limit")
          .font(.caption.weight(.semibold))
          .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
        HStack(spacing: 8) {
          ForEach([20, 35, 50, 100], id: \.self) { limit in
            Button("\(limit)") {
              repository.wordbookService.updateDailyWordbookLimit(limit)
            }
            .buttonStyle(LearningGlassPillButtonStyle(tint: limit == dailyWordbookWordLimit ? LearningTheme.accent : nil))
          }
        }
        HStack(spacing: 8) {
          TextField(NSLocalizedString("Custom", comment: ""), text: $customLimitText)
            .textFieldStyle(.roundedBorder)
            .frame(width: 88)
          Spacer(minLength: 4)
          Button(NSLocalizedString("Done", comment: "")) {
            commitCustomLimit()
          }
          .buttonStyle(LearningGlassPillButtonStyle())
          .disabled(customLimitValue == nil)
        }
      }

      Rectangle()
        .fill(LearningTheme.hairline(for: visualStyle))
        .frame(height: LearningTheme.thinBorderWidth)

      Toggle("Auto-Speak", isOn: $autoSpeakOnCard)
        .font(.callout)

      if let onChooseWordbook {
        Button("Change Wordbook") {
          showWordbookSettings = false
          onChooseWordbook()
        }
        .buttonStyle(LearningGlassPillButtonStyle())
      }

      Rectangle()
        .fill(LearningTheme.hairline(for: visualStyle))
        .frame(height: LearningTheme.thinBorderWidth)

      Button(role: .destructive) {
        showWordbookSettings = false
        repository.wordbookService.setActiveWordbook(nil)
      } label: {
        Text("Cancel Daily Wordbook")
          .frame(maxWidth: .infinity)
      }
      .buttonStyle(.borderless)
    }
    .padding(16)
    .frame(width: 300)
  }

  private var dailyReviewSummary: some View {
    let remaining = queue.dropFirst(currentIndex)
    var firstReviewCount = 0
    var retryCount = 0
    var dueCount = 0
    // 单次遍历统计三类数量，避免每次 body 对剩余队列扫描三遍。
    for item in remaining {
      guard case .vocabulary(let vocabulary) = item else {
        dueCount += 1
        continue
      }
      if retriedVocabularyIDs.contains(vocabulary.id) {
        retryCount += 1
      } else if vocabulary.resolvedFSRSState == .new {
        firstReviewCount += 1
      } else {
        dueCount += 1
      }
    }

    return HStack(spacing: 10) {
      Text(String(format: NSLocalizedString("%@ words due for review", comment: ""), String(describing: dueCount)))
      Text("·")
        .foregroundStyle(.tertiary)
      Text(
        String(
          format: NSLocalizedString("%@ words in first review", comment: ""),
          String(describing: firstReviewCount)
        )
      )
      if retryCount > 0 {
        Text("·")
          .foregroundStyle(.tertiary)
        Text(
          String(
            format: NSLocalizedString("%@ words to practice again", comment: ""),
            String(describing: retryCount)
          )
        )
      }
      Spacer(minLength: 0)
      if dailyLimitDeferredCount > 0 && !remaining.isEmpty {
        Text(
          String(
            format: NSLocalizedString("%@ more words are deferred by today’s limit", comment: ""),
            String(describing: dailyLimitDeferredCount)
          )
        )
          .foregroundStyle(.tertiary)
      }
    }
    .font(.caption2.monospacedDigit())
    .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
    .lineLimit(1)
  }

  // MARK: - Focused Flashcard Stage

  func reviewWorkspace(for item: ReviewQueueItem) -> some View {
    let sentenceText = item.sentenceText
    let hasSentence = !(sentenceText?.isEmpty ?? true)
    let previews = scheduler.previewAllRatings(for: item.cardState)
    let activeBottomBarHeight: CGFloat = isRevealed ? bottomBarHeight : 58

    return GeometryReader { proxy in
      let stagePaddingV: CGFloat = 14
      let stageHeaderReserve: CGFloat = 34
      let stageHeaderSpacing: CGFloat = 12
      let cardBottomSpacing: CGFloat = 18
      let cardInnerPadding: CGFloat = 24
      let maxCardHeight = max(
        220,
        proxy.size.height - stageHeaderReserve - stageHeaderSpacing - bottomBarHeight - cardBottomSpacing - stagePaddingV * 2
      )
      let maxInnerHeight = max(140, maxCardHeight - cardInnerPadding * 2)

      VStack(spacing: 0) {
        // 上下 1:2 黄金重心留白，避免卡片被顶栏压低导致上方大片空洞。
        Spacer(minLength: stagePaddingV)

        VStack(spacing: stageHeaderSpacing) {
          stageProgressHeader

          // 以稳定的卡片身份 + 明确的过渡容器驱动切卡，进度条原地平滑推进不抖动。
          ZStack {
            VStack(spacing: cardBottomSpacing) {
              flashcardSurface(
                for: item,
                sentenceText: sentenceText,
                hasSentence: hasSentence,
                innerPadding: cardInnerPadding,
                maxInnerHeight: maxInnerHeight
              )

              bottomActionBar(
                for: item,
                previews: previews
              )
              .frame(height: activeBottomBarHeight, alignment: .top)
            }
            .id(currentCardIdentity ?? "\(item.id)#\(currentIndex)")
            .transition(ReviewCardTransition(semantic: lastExitSemantic, reduceMotion: reduceMotion))
          }
        }
        .frame(maxWidth: cardMaxWidth)
        .padding(.horizontal, 24)

        Spacer(minLength: stagePaddingV)
        Spacer(minLength: 0)
      }
      .frame(width: proxy.size.width, height: proxy.size.height)
    }
    .onAppear {
      syncNoteDraft(for: item)
      autoSpeakWordIfEnabled(for: item)
    }
    // 卡片身份变化时同步笔记草稿并驱动自动朗读。
    .onChange(of: item.id) { _, _ in
      syncNoteDraft(for: item)
      autoSpeakWordIfEnabled(for: item)
    }
  }

  func flashcardSurface(
    for item: ReviewQueueItem,
    sentenceText: String?,
    hasSentence: Bool,
    innerPadding: CGFloat,
    maxInnerHeight: CGFloat
  ) -> some View {
    let content = cardBodyContent(
      for: item,
      sentenceText: sentenceText,
      hasSentence: hasSentence
    )
    // 测量未约束内容高度：内容较短时贴合自然高度居中展示（避免正面底部大面积空白），
    // 仅在真正超出 maxInnerHeight 时启用 ScrollView 滚动。
    let body = content
      .frame(maxWidth: .infinity, alignment: .topLeading)
      .fixedSize(horizontal: false, vertical: true)
      .background(
        GeometryReader { contentProxy in
          Color.clear.preference(key: ReviewCardContentHeightKey.self, value: contentProxy.size.height)
        }
      )
    let needsScroll = measuredCardContentHeight > maxInnerHeight + 1
    let minBodyHeight = min(isRevealed ? 184 : (hasSentence ? 124 : 96), maxInnerHeight)
    return Group {
      if needsScroll {
        ScrollView(.vertical) {
          body
        }
        .scrollIndicators(.never)
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: maxInnerHeight, alignment: .topLeading)
      } else {
        body
          .frame(minHeight: minBodyHeight, alignment: .topLeading)
      }
    }
    .frame(maxWidth: .infinity, alignment: .topLeading)
    .onPreferenceChange(ReviewCardContentHeightKey.self) { height in
      if abs(height - measuredCardContentHeight) > 0.5 {
        measuredCardContentHeight = height
      }
    }
    .arcGlassCard(cornerRadius: LearningTheme.bookCornerRadius, padding: innerPadding)
    .marginHoverTiltLight(
      maxTiltDegrees: 2.6,
      cornerRadius: LearningTheme.bookCornerRadius
    )
  }

  func cardBodyContent(
    for item: ReviewQueueItem,
    sentenceText: String?,
    hasSentence: Bool
  ) -> some View {
    let wordToken = wordSpeechToken(for: item)
    let sentenceToken = sentenceSpeechToken(for: item)
    let isPlayingWord = speech.isPlaying(token: wordToken)
    let isPlayingSentence = speech.isPlaying(token: sentenceToken)

    return VStack(alignment: .leading, spacing: 14) {
      // 卡片顶栏：来源徽章 + 朗读胶囊 + 词汇库跳转
      HStack(spacing: 8) {
        HStack(spacing: 8) {
          switch item {
          case .vocabulary(let vocab):
            SubtleTagPill(reviewCardStatus(vocab), tint: LearningTheme.amber)
            if let app = vocab.primaryCapture?.sourceAppName, !app.isEmpty {
              SubtleTagPill(app, tint: .secondary, systemImage: "app.badge")
            }
          case .wordbook(let planned):
            SubtleTagPill(
              String(
                format: NSLocalizedString("Words from %@", comment: ""),
                String(describing: planned.sourceName)
              ),
              tint: LearningTheme.primaryAccent(for: visualStyle),
              systemImage: "book.pages"
            )
          }
        }
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .clipped()
        .layoutPriority(0)

        Button {
          speech.toggleSpeak(
            item.displayWord,
            accent: speech.preferredAccent,
            rate: SpeechSynthesizerService.normalRate,
            token: wordToken
          )
        } label: {
          HStack(spacing: 4) {
            Image(systemName: isPlayingWord ? "stop.fill" : "speaker.wave.2")
              .font(.caption)
              .symbolEffect(.variableColor.iterative, isActive: isPlayingWord)
              .symbolEffectsRemoved(reduceMotion)
            Text(NSLocalizedString(isPlayingWord ? "Stop Audio" : "Speak Word", comment: ""))
          }
          .fixedSize(horizontal: true, vertical: false)
        }
        .buttonStyle(LearningGlassPillButtonStyle(tint: isPlayingWord ? LearningTheme.primaryAccent(for: visualStyle) : nil))
        .keyboardShortcut("r", modifiers: .command)
        .accessibilityLabel(isPlayingWord ? "Stop Speaking Word" : "Speak Word")
        .layoutPriority(1)

        if hasSentence, let sentenceText {
          Button {
            speech.toggleSpeak(
              sentenceText,
              accent: speech.preferredAccent,
              rate: SpeechSynthesizerService.normalRate,
              token: sentenceToken
            )
          } label: {
            HStack(spacing: 4) {
              Image(systemName: isPlayingSentence ? "stop.fill" : "text.bubble")
                .font(.caption)
                .symbolEffect(.variableColor.iterative, isActive: isPlayingSentence)
                .symbolEffectsRemoved(reduceMotion)
              Text(NSLocalizedString(isPlayingSentence ? "Stop Audio" : "Read Sentence", comment: ""))
            }
            .fixedSize(horizontal: true, vertical: false)
          }
          .buttonStyle(LearningGlassPillButtonStyle(tint: isPlayingSentence ? LearningTheme.primaryAccent(for: visualStyle) : nil))
          .keyboardShortcut("r", modifiers: [.command, .shift])
          .accessibilityLabel(
            isPlayingSentence
              ? "Stop Speaking Sentence"
              : String(
                format: NSLocalizedString("Speak %@", comment: ""),
                String(describing: item.sentenceLabel)
              )
          )
          .layoutPriority(1)
        }

        if case .vocabulary(let vocab) = item, let onNavigateToVocabulary {
          Button {
            flushNoteImmediately()
            speech.stop()
            onNavigateToVocabulary(vocab.id)
          } label: {
            HStack(spacing: 3) {
              Text("Vocabulary")
              Image(systemName: "arrow.up.right")
                .font(LearningFont.pt9p5Semibold)
            }
            .fixedSize(horizontal: true, vertical: false)
          }
          .buttonStyle(LearningGlassPillButtonStyle())
          .accessibilityLabel("View Entry in Vocabulary")
          .layoutPriority(1)
        }
      }

      // 目标单词/整句 + 词性（正反面位置完全固定，不发生跳跃）
      let isSentenceCard = item.displayWord.split(whereSeparator: \.isWhitespace).count >= 5
      let isDuplicateSentence = isSentenceCard && sentenceText.map {
        $0.trimmingCharacters(in: .whitespacesAndNewlines)
          .caseInsensitiveCompare(item.displayWord.trimmingCharacters(in: .whitespacesAndNewlines)) == .orderedSame
      } == true

      HStack(alignment: isSentenceCard ? .firstTextBaseline : .center, spacing: 10) {
        Text(item.displayWord)
          .font(isSentenceCard ? .title2.weight(.bold) : LearningFont.wordDisplay)
          .fixedSize(horizontal: false, vertical: true)
          .textSelection(.enabled)

        if let pos = item.partOfSpeech, !pos.isEmpty {
          SubtleTagPill(pos, tint: .secondary)
        }
      }

      if case .vocabulary(let vocab) = item {
        let collected = reviewDateLabel(vocab.createdAt)
        let isRetry = retriedVocabularyIDs.contains(vocab.id)
        HStack(spacing: 12) {
          Text(String(format: NSLocalizedString("Collected in %@", comment: ""), String(describing: collected)))
            .lineLimit(1)
          Spacer(minLength: 8)
          if isRetry {
            Text("You just chose “Again”")
              .lineLimit(1)
              .truncationMode(.tail)
          } else if vocab.resolvedFSRSState == .new {
            Text("Not reviewed yet")
              .lineLimit(1)
              .truncationMode(.tail)
          } else if isRevealed {
            Text(
              String(
                format: NSLocalizedString("Originally due %@", comment: ""),
                String(describing: reviewDateLabel(vocab.dueAt))
              )
            )
              .lineLimit(1)
              .truncationMode(.tail)
          }
        }
        .font(.caption)
        .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
      }

      if case .wordbook(let planned) = item, let anchor = wordbookAnchor(for: planned.reason) {
        Text(anchor)
          .font(.callout.weight(.semibold))
          .foregroundStyle(LearningTheme.indigo)
          .accessibilityLabel(
            String(
              format: NSLocalizedString("Yesterday's Related Word %@", comment: ""),
              String(describing: anchor)
            )
          )
      }

      if !isDuplicateSentence, hasSentence, let sentenceText {
        labeledSentence(item.sentenceLabel, text: sentenceText, item: item, font: .title3)
      }

      if isRevealed {
        VStack(alignment: .leading, spacing: 14) {
          Rectangle()
            .fill(LearningTheme.nestedOverlay(for: visualStyle, alpha: 0.07))
            .frame(height: LearningTheme.thinBorderWidth)
            .padding(.top, 2)

          // 第一层：核心释义（Margin 语义分段标题 + 真实释义）
          ReviewStaggeredReveal(delay: 0, animation: ReviewSessionMotion.answerReveal, identity: currentCardIdentity, reduceMotion: reduceMotion) {
            VStack(alignment: .leading, spacing: 7) {
              revealSectionLabel(
                NSLocalizedString("Core Meaning", comment: ""),
                systemImage: "text.book.closed",
                tint: LearningTheme.sectionAccent(for: visualStyle)
              )

              if let meaning = item.meaning?.trimmingCharacters(in: .whitespacesAndNewlines), !meaning.isEmpty {
                if case .wordbook = item {
                  Text("Wordbook Definition")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
                }
                FormattedMeaningText(meaning: meaning, font: .body, lineSpacing: 4)
              } else {
                Text("No definition yet.")
                  .font(.callout)
                  .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
              }
            }
          }

          // 第二层：音标与词库来源
          if (item.phonetic?.isEmpty == false) || item.lexiconName != nil {
            ReviewStaggeredReveal(delay: ReviewSessionMotion.answerRevealStaggerStep, animation: ReviewSessionMotion.answerReveal, identity: currentCardIdentity, reduceMotion: reduceMotion) {
              VStack(alignment: .leading, spacing: 6) {
                revealSectionLabel(
                  NSLocalizedString("Pronunciation & Source", comment: ""),
                  systemImage: "waveform",
                  tint: LearningTheme.secondaryText(for: visualStyle)
                )
                HStack(spacing: 8) {
                  if let phonetic = item.phonetic, !phonetic.isEmpty {
                    Text("/\(phonetic)/")
                      .font(.subheadline)
                      .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
                      .textSelection(.enabled)
                  }
                  if let lexicon = item.lexiconName {
                    SubtleTagPill(lexicon, tint: LearningTheme.accent)
                  }
                }
              }
            }
          }

          // 第三层：例句与上下文
          let hasWordbookContext = {
            if case .wordbook(let planned) = item {
              if let copied = planned.copiedSentence, copied != sentenceText { return true }
              if planned.hasOriginalEntry,
                 let original = planned.entry.example?.trimmingCharacters(in: .whitespacesAndNewlines),
                 !original.isEmpty, original != sentenceText, original != planned.copiedSentence { return true }
            }
            return false
          }()
          let aiContext = {
            if case .vocabulary(let vocab) = item {
              let trimmed = vocab.aiContextExplanation?.trimmingCharacters(in: .whitespacesAndNewlines)
              return (trimmed?.isEmpty == false) ? trimmed : nil
            }
            return nil
          }()

          if hasWordbookContext || aiContext != nil {
            ReviewStaggeredReveal(delay: ReviewSessionMotion.answerRevealStaggerStep * 2, animation: ReviewSessionMotion.answerReveal, identity: currentCardIdentity, reduceMotion: reduceMotion) {
              VStack(alignment: .leading, spacing: 10) {
                revealSectionLabel(
                  NSLocalizedString("Examples & Context", comment: ""),
                  systemImage: "text.quote",
                  tint: LearningTheme.indigo
                )
                if case .wordbook(let planned) = item {
                  if let copied = planned.copiedSentence, copied != sentenceText {
                    labeledSentence(NSLocalizedString("Original Sentences Captured Yesterday", comment: ""), text: copied, item: item, font: .body)
                  }
                  if planned.hasOriginalEntry,
                     let original = planned.entry.example?.trimmingCharacters(in: .whitespacesAndNewlines),
                     !original.isEmpty, original != sentenceText, original != planned.copiedSentence {
                    labeledSentence(NSLocalizedString("Wordbook Original Example", comment: ""), text: original, item: item, font: .body)
                  }
                }
                if let aiContext {
                  Text(aiContext)
                    .font(.callout)
                    .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                }
              }
            }
          }

          // 第四层：可选展开「个人笔记」区域
          ReviewStaggeredReveal(delay: ReviewSessionMotion.answerRevealStaggerStep * 3, animation: ReviewSessionMotion.answerReveal, identity: currentCardIdentity, reduceMotion: reduceMotion) {
            personalNoteSection(for: item)
          }
        }
      }
    }
  }

  /// 答案分段标题：统一小字重 + 语义色图标，保持 Margin 低噪层次。
  private func revealSectionLabel(_ title: String, systemImage: String, tint: Color) -> some View {
    HStack(spacing: 5) {
      Image(systemName: systemImage)
        .font(LearningFont.pt10Semibold)
      Text(title)
        .font(.caption.weight(.semibold))
    }
    .foregroundStyle(tint)
    .accessibilityAddTraits(.isHeader)
  }

  private func reviewCardStatus(_ vocabulary: Vocabulary) -> String {
    if retriedVocabularyIDs.contains(vocabulary.id) { return NSLocalizedString("Practice Again", comment: "") }
    return vocabulary.resolvedFSRSState == .new ? NSLocalizedString("First Review", comment: "") : NSLocalizedString("Due Reviews", comment: "")
  }

  func reviewDateLabel(_ date: Date, calendar: Calendar = .current) -> String {
    let time = date.formatted(date: .omitted, time: .shortened)
    if calendar.isDateInToday(date) {
      return String(format: NSLocalizedString("Today %@", comment: ""), String(describing: time))
    }
    if calendar.isDateInYesterday(date) {
      return String(format: NSLocalizedString("Yesterday %@", comment: ""), String(describing: time))
    }
    if calendar.isDateInTomorrow(date) {
      return String(format: NSLocalizedString("Tomorrow %@", comment: ""), String(describing: time))
    }
    return date.formatted(date: .abbreviated, time: .shortened)
  }

  private func wordbookAnchor(for reason: WordbookPickReason) -> String? {
    switch reason {
    case .sentenceCooccurrence(let anchor), .wordFamily(let anchor), .semanticRelated(let anchor):
      let word = anchor.trimmingCharacters(in: .whitespacesAndNewlines)
      return ["", NSLocalizedString("Yesterday's Original Sentence", comment: ""), NSLocalizedString("Yesterday's Words", comment: ""), NSLocalizedString("Yesterday's Topic", comment: "")].contains(word) ? nil : word
    case .sequentialFill:
      return nil
    }
  }

  func labeledSentence(_ label: String, text: String, item: ReviewQueueItem, font: Font) -> some View {
    VStack(alignment: .leading, spacing: 3) {
      Text(label)
        .font(.caption.weight(.semibold))
        .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
      HighlightedSentenceText(
        sentence: text,
        targetWord: item.displayWord,
        surfaceForm: item.surfaceForm,
        font: font,
        lineSpacing: 6
      )
    }
  }

  func personalNoteSection(for item: ReviewQueueItem) -> some View {
    let trimmedNote = noteDraft.trimmingCharacters(in: .whitespacesAndNewlines)
    let boxShape = RoundedRectangle(cornerRadius: LearningTheme.itemCornerRadius, style: .continuous)
    let isActive = showNoteEditor || isNoteSectionHovered

    return VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 6) {
        Button {
          withAnimation(LearningMotion.resolve(LearningMotion.disclosure, reduceMotion: reduceMotion)) {
            showNoteEditor.toggle()
            if !showNoteEditor {
              flushNoteImmediately()
              isNoteFocused = false
            }
          }
        } label: {
          HStack(spacing: 5) {
            Image(systemName: showNoteEditor ? "chevron.down" : "chevron.right")
              .font(LearningFont.pt9p5Semibold)
            Text("Personal Notes")
              .font(.caption.weight(.semibold))
            if !trimmedNote.isEmpty && !showNoteEditor {
              Text("· \(trimmedNote)")
                .font(.caption)
                .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
                .lineLimit(1)
            }
          }
          .foregroundStyle(showNoteEditor ? LearningTheme.primaryAccent(for: visualStyle) : LearningTheme.secondaryText(for: visualStyle))
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)

        Spacer()

        if isNoteFocused {
          Text("Esc to Exit Editing")
            .font(.caption2)
            .foregroundStyle(.tertiary)
        }
      }

      if showNoteEditor {
        TextField("Record mnemonics, collocations or easily confused words (saved silently)…", text: $noteDraft, axis: .vertical)
          .textFieldStyle(.plain)
          .font(.callout)
          .lineLimit(1...4)
          .focused($isNoteFocused)
          .padding(9)
          .background(LearningTheme.controlSurfaceFill(for: visualStyle, isHovered: isNoteFocused), in: boxShape)
          .overlay(
            boxShape.strokeBorder(
              LearningTheme.controlSurfaceBorder(for: visualStyle, isFocused: isNoteFocused),
              lineWidth: isNoteFocused ? 1 : LearningTheme.thinBorderWidth
            )
          )
          .onExitCommand {
            flushNoteImmediately()
            isNoteFocused = false
          }
          .onKeyPress(.escape) {
            flushNoteImmediately()
            isNoteFocused = false
            return .handled
          }
          .onChange(of: noteDraft) { _, _ in
            scheduleNoteDebouncedSave(for: item)
          }
          .transition(LearningMotion.offsetFadeTransition(offsetY: -3, reduceMotion: reduceMotion))
      }
    }
    .padding(10)
    .background(
      LearningTheme.nestedOverlay(for: visualStyle, alpha: isActive ? 0.07 : 0.045),
      in: boxShape
    )
    .overlay(
      boxShape.strokeBorder(
        LearningTheme.nestedOverlay(for: visualStyle, alpha: isActive ? 0.08 : 0.05),
        lineWidth: LearningTheme.thinBorderWidth
      )
    )
    .animation(
      LearningMotion.resolve(isNoteFocused ? LearningMotion.focus : LearningMotion.hover, reduceMotion: reduceMotion),
      value: NoteSectionVisualState(isHovered: isNoteSectionHovered, isFocused: isNoteFocused)
    )
    .onHover { hovering in
      isNoteSectionHovered = hovering
    }
  }

}

private struct NoteSectionVisualState: Hashable {
  let isHovered: Bool
  let isFocused: Bool
}

private struct ReviewCardContentHeightKey: PreferenceKey {
  static var defaultValue: CGFloat = 0
  static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
    value = max(value, nextValue())
  }
}
