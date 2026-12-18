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
  @FocusState var isNoteFocused: Bool

  var scheduler: FSRSScheduler {
    FSRSScheduler(parameters: FSRSParameters(intensity: reviewIntensity))
  }
  let cardMaxWidth: CGFloat = 700
  let bottomBarHeight: CGFloat = 96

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
      parts.append(String(format: "Word %@ / %@", String(describing: min(currentIndex + 1, queue.count)), String(describing: queue.count)))
    } else {
      parts.append(NSLocalizedString("End of Queue", comment: ""))
    }
    if let wb = wordbookState, wb.plannedTotal > 0 {
      let done = min(wb.plannedTotal, wb.completedToday + wordbookCompletedInSession)
      parts.append(String(format: "Wordbook %@/%@", String(describing: done), String(describing: wb.plannedTotal)))
    }
    parts.append(String(format: "%@ completed this session", String(describing: sessionReviewedCount)))
    return parts.joined(separator: " · ")
  }

  var queueLoadingLabel: String {
    scope == .dailyCapture ? NSLocalizedString("Loading Review Queue", comment: "") : NSLocalizedString("Preparing Today's Wordbook", comment: "")
  }

  var wordbookCompactProgressLabel: String {
    var parts: [String] = []
    if let progress = activeProgress {
      parts.append(String(format: "%@ / %@ collected", String(describing: progress.learned.formatted()), String(describing: progress.total.formatted())))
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
        // 以稳定的卡片身份 + 明确的过渡容器驱动切卡，避免内容闪烁或旧卡片残留。
        ZStack {
          reviewStage(for: item)
            .id(currentCardIdentity ?? "\(item.id)#\(currentIndex)")
            .transition(ReviewCardTransition(semantic: lastExitSemantic, reduceMotion: reduceMotion))
        }
      } else {
        completionStage
          .id("review-completion")
          .transition(
            reduceMotion
              ? AnyTransition.opacity
              : AnyTransition.opacity.combined(with: .scale(scale: 0.985))
          )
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

  // MARK: - Top Control Bar & Hairline Progress

  func topControlBar(activeBook: LexiconSource?) -> some View {
    VStack(spacing: 8) {
      if scope == .wordbook, let book = activeBook {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
          Label("Daily Wordbook", systemImage: "book.closed.fill")
            .font(.caption.weight(.semibold))
            .foregroundStyle(LearningTheme.primaryAccent(for: visualStyle))
          Text(book.name)
            .font(.headline)
          Spacer(minLength: 0)
          Button {
            customLimitText = "\(dailyWordbookWordLimit)"
            showWordbookSettings = true
          } label: {
            Label(NSLocalizedString("Wordbook Settings", comment: ""), systemImage: "gearshape")
          }
          .buttonStyle(LearningGlassPillButtonStyle())
          .popover(isPresented: $showWordbookSettings, arrowEdge: .bottom) {
            wordbookSettingsPanel
          }
        }
      }
      HStack(spacing: 10) {
        if scope == .dailyCapture {
          Text(progressLabel)
            .font(.caption.monospacedDigit())
            .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
            .lineLimit(1)
        } else if scope == .wordbook && activeBook != nil {
          Text(wordbookCompactProgressLabel)
            .font(.caption.monospacedDigit())
            .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
            .lineLimit(1)
        }

        Spacer(minLength: 8)

        Button {
          undoLastReview()
        } label: {
          HStack(spacing: 4) {
            Image(systemName: "arrow.uturn.backward")
              .font(.caption)
            Text("Undo")
            KeycapBadge("⌘Z")
          }
          .padding(.horizontal, 2)
          .padding(.vertical, 1)
        }
        .buttonStyle(LearningGlassPillButtonStyle())
        .keyboardShortcut(areReviewShortcutsEnabled ? KeyboardShortcut("z", modifiers: .command) : nil)
        .disabled(undoStack.isEmpty)
        .help(NSLocalizedString("Undo Last Rating", comment: ""))
        .accessibilityLabel(NSLocalizedString("Undo Last Rating", comment: ""))
        .opacity(undoStack.isEmpty ? 0.45 : 1)

        if scope == .dailyCapture {
          HStack(spacing: 8) {
            HStack(spacing: 6) {
              Text("Auto-Speak")
                .font(.caption.weight(.medium))
                .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
              Toggle("Auto-Speak", isOn: $autoSpeakOnCard)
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

            Button {
              loadQueue()
            } label: {
              Label("Refresh Queue", systemImage: "arrow.clockwise")
            }
            .buttonStyle(LearningGlassPillButtonStyle())
          }
        }
      }

      // 细线进度条：与下方主卡片同宽居中对齐，不再横穿整个窗口。
      HairlineProgressBar(
        progress: progressFraction,
        tint: LearningTheme.primaryAccent(for: visualStyle),
        height: 2
      )
      .frame(maxWidth: cardMaxWidth)

      if scope == .dailyCapture && queueLoadTask == nil {
        dailyReviewSummary
      }

      if let topicSummary = wordbookState?.yesterdayTopicSummary, !topicSummary.isEmpty {
        HStack(spacing: 6) {
          Image(systemName: "sparkles")
            .font(.caption2.weight(.semibold))
            .foregroundStyle(LearningTheme.indigo)
          Text(String(format: "Yesterday's copy topic: %@", String(describing: topicSummary)))
            .font(.caption)
            .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
            .lineLimit(1)
          Spacer(minLength: 0)
        }
      }
    }
    .padding(.horizontal, 24)
    .padding(.top, 18)
    .padding(.bottom, 10)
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
      Text(String(format: "%@ words due for review", String(describing: dueCount)))
      Text("·")
        .foregroundStyle(.tertiary)
      Text(String(format: "%@ words in first review", String(describing: firstReviewCount)))
      if retryCount > 0 {
        Text("·")
          .foregroundStyle(.tertiary)
        Text(String(format: "%@ words to practice again", String(describing: retryCount)))
      }
      Spacer(minLength: 0)
      if dailyLimitDeferredCount > 0 && !remaining.isEmpty {
        Text(String(format: "%@ more words are deferred by today’s limit", String(describing: dailyLimitDeferredCount)))
          .foregroundStyle(.tertiary)
      }
    }
    .font(.caption2.monospacedDigit())
    .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
    .lineLimit(1)
  }

  // MARK: - Focused Flashcard Stage

  func reviewStage(for item: ReviewQueueItem) -> some View {
    let sentenceText = item.sentenceText
    let hasSentence = !(sentenceText?.isEmpty ?? true)
    let previews = scheduler.previewAllRatings(for: item.cardState)

    return GeometryReader { proxy in
      let stagePaddingV: CGFloat = 14
      let cardBottomSpacing: CGFloat = 18
      let cardInnerPadding: CGFloat = 24
      let maxCardHeight = max(220, proxy.size.height - bottomBarHeight - cardBottomSpacing - stagePaddingV * 2)
      let maxInnerHeight = max(140, maxCardHeight - cardInnerPadding * 2)

      VStack(spacing: 0) {
        Spacer(minLength: stagePaddingV)

        VStack(spacing: cardBottomSpacing) {
          flashcardSurface(
            for: item,
            sentenceText: sentenceText,
            hasSentence: hasSentence,
            innerPadding: cardInnerPadding,
            maxInnerHeight: maxInnerHeight
          )
          .frame(maxWidth: cardMaxWidth)

          bottomActionBar(
            for: item,
            previews: previews
          )
          .frame(maxWidth: cardMaxWidth)
          .frame(height: bottomBarHeight, alignment: .top)
        }
        .padding(.horizontal, 24)

        Spacer(minLength: stagePaddingV)
      }
      .frame(width: proxy.size.width, height: proxy.size.height)
    }
    .onAppear {
      syncNoteDraft(for: item)
      autoSpeakWordIfEnabled(for: item)
    }
    // 卡片身份变化时驱动自动朗读。
    .onChange(of: item.id) { _, _ in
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
    // 单一滚动容器：短内容按自然高度收缩（不可滚动、无回弹），超长内容自动封顶到可视高度并可滚动。
    // 不再依赖首帧测高后切换 ScrollView 分支，避免测高回传触发二次重排与整卡跳变。
    return ScrollView(.vertical) {
      content
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .fixedSize(horizontal: false, vertical: true)
        .frame(minHeight: min(196, maxInnerHeight), alignment: .topLeading)
    }
    .scrollIndicators(.never)
    .scrollBounceBehavior(.basedOnSize)
    .frame(maxWidth: maxInnerHeight, alignment: .topLeading)
    .fixedSize(horizontal: false, vertical: true)
    .frame(maxWidth: .infinity, alignment: .leading)
    .arcGlassCard(cornerRadius: LearningTheme.bookCornerRadius, padding: innerPadding)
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
        switch item {
        case .vocabulary(let vocab):
          SubtleTagPill(reviewCardStatus(vocab), tint: LearningTheme.amber)
          if let app = vocab.primaryCapture?.sourceAppName, !app.isEmpty {
            SubtleTagPill(app, tint: LearningTheme.softBlue, systemImage: "app.badge")
          }
        case .wordbook(let planned):
          SubtleTagPill(String(format: "Words from %@", String(describing: planned.sourceName)), tint: LearningTheme.accent, systemImage: "book.pages")
        }

        Spacer(minLength: 8)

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
            Text(isPlayingWord ? "Stop" : "Speak Word")
          }
        }
        .buttonStyle(LearningGlassPillButtonStyle(tint: isPlayingWord ? LearningTheme.accent : nil))
        .keyboardShortcut("r", modifiers: .command)
        .accessibilityLabel(isPlayingWord ? "Stop Speaking Word" : "Speak Word")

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
            Text(isPlayingSentence ? "Stop" : "Read Sentence")
            }
          }
          .buttonStyle(LearningGlassPillButtonStyle(tint: isPlayingSentence ? LearningTheme.accent : nil))
          .keyboardShortcut("r", modifiers: [.command, .shift])
          .accessibilityLabel(isPlayingSentence ? "Stop Speaking Sentence" : String(format: "Speak %@", String(describing: item.sentenceLabel)))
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
          }
          .buttonStyle(LearningGlassPillButtonStyle())
          .accessibilityLabel("View Entry in Vocabulary")
        }
      }

      // 目标单词/整句 + 词性（正反面位置完全固定，不发生跳跃）
      let isSentenceCard = item.displayWord.split(whereSeparator: \.isWhitespace).count >= 5
      let isDuplicateSentence = isSentenceCard && sentenceText.map {
        $0.trimmingCharacters(in: .whitespacesAndNewlines)
          .caseInsensitiveCompare(item.displayWord.trimmingCharacters(in: .whitespacesAndNewlines)) == .orderedSame
      } == true

      HStack(alignment: .firstTextBaseline, spacing: 10) {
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
          Text(String(format: "Collected in %@", String(describing: collected)))
          if isRetry {
            Text("You just chose “Again”")
          } else if vocab.resolvedFSRSState == .new {
            Text("Not reviewed yet")
          } else {
            Text(String(format: "Originally due %@", String(describing: reviewDateLabel(vocab.dueAt))))
          }
        }
        .font(.caption)
        .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
      }

      if case .wordbook(let planned) = item, let anchor = wordbookAnchor(for: planned.reason) {
        Text(anchor)
          .font(.callout.weight(.semibold))
          .foregroundStyle(LearningTheme.indigo)
          .accessibilityLabel(String(format: "Yesterday's Related Word %@", String(describing: anchor)))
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
          ReviewStaggeredReveal(delay: 0, animation: ReviewSessionMotion.answerReveal, reduceMotion: reduceMotion) {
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
            ReviewStaggeredReveal(delay: 0.03, animation: ReviewSessionMotion.answerReveal, reduceMotion: reduceMotion) {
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
            ReviewStaggeredReveal(delay: 0.06, animation: ReviewSessionMotion.answerReveal, reduceMotion: reduceMotion) {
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
          ReviewStaggeredReveal(delay: 0.09, animation: ReviewSessionMotion.answerReveal, reduceMotion: reduceMotion) {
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
    if calendar.isDateInToday(date) { return String(format: "Today %@", String(describing: time)) }
    if calendar.isDateInYesterday(date) { return String(format: "Yesterday %@", String(describing: time)) }
    if calendar.isDateInTomorrow(date) { return String(format: "Tomorrow %@", String(describing: time)) }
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
          .transition(.opacity.combined(with: .offset(y: -3)))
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
