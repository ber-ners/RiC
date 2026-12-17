import Defaults
import SwiftUI

struct ReviewSessionView: View {
  var onNavigateToVocabulary: ((UUID?) -> Void)? = nil
  var onChooseWordbook: (() -> Void)? = nil
  var dailyReviewPlan: DailyReviewPlan? = nil
  var onRefreshDailyReview: (() -> DailyReviewPlan)? = nil

  @Environment(\.colorScheme) var colorScheme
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
  @State var cardStartTime: Date = .now
  @State var sessionReviewedCount: Int = 0
  /// 切卡动画期间暂缓重排队列，避免评分落盘引发的 plan 更新打断动画。
  @State var isCardTransitioning: Bool = false
  @State var pendingDailyPlan: DailyReviewPlan?
  @State var cardTransitionTask: Task<Void, Never>?
  @State var wordbookState: LearningRepository.TodayWordbookQueueState? = nil
  @State var activeProgress: LearningRepository.WordbookProgress? = nil
  @State var wordbookCompletedInSession: Int = 0
  @State var showWordbookSettings = false
  @State var customLimitText = ""

  // 内联个人笔记编辑与防抖落盘
  @State var showNoteEditor: Bool = false
  @State var isNoteSectionHovered: Bool = false
  @State var noteDraft: String = ""
  @State var syncedNoteItemId: String?
  @State var noteSaveTask: Task<Void, Never>?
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

  var hasActiveWordbook: Bool {
    activeWordbookId != nil && repository.wordbookService.activeWordbookSource() != nil
  }

  var currentItem: ReviewQueueItem? {
    guard currentIndex >= 0, currentIndex < queue.count else { return nil }
    return queue[currentIndex]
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
    VStack(spacing: 0) {
      topControlBar

      if scope == .wordbook && !hasActiveWordbook {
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
        // 保持卡片子树身份稳定，避免每张卡都重建 ViewThatFits / 玻璃材质层。
        // 卡片切换改用 withAnimation 驱动的原地更新与轻量不透明度过渡。
        reviewStage(for: item)
          .transition(.opacity)
      } else {
        completionStage
          .transition(.opacity)
      }
    }
    .onAppear {
      loadQueue()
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
      cardTransitionTask?.cancel()
      cardTransitionTask = nil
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

  var topControlBar: some View {
    VStack(spacing: 8) {
      if scope == .wordbook, let book = repository.wordbookService.activeWordbookSource() {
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
            .foregroundStyle(.secondary)
            .lineLimit(1)
        } else if hasActiveWordbook {
          Text(wordbookCompactProgressLabel)
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }

        Spacer(minLength: 8)

        if scope == .dailyCapture {
          HStack(spacing: 8) {
            HStack(spacing: 6) {
              Text("Auto-Speak")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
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
                  LearningTheme.hairline(for: visualStyle),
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

      // 细线进度条：进度推进统一走 LearningMotion.progress（HairlineProgressBar 内置）。
      HairlineProgressBar(
        progress: progressFraction,
        tint: LearningTheme.primaryAccent(for: visualStyle),
        height: 3
      )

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
            .foregroundStyle(.secondary)
            .lineLimit(1)
          Spacer(minLength: 0)
        }
      }

      Rectangle()
        .fill(LearningTheme.hairline(for: visualStyle))
        .frame(height: LearningTheme.thinBorderWidth)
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
          .foregroundStyle(.secondary)
      }

      Rectangle()
        .fill(LearningTheme.hairline(for: visualStyle))
        .frame(height: LearningTheme.thinBorderWidth)

      VStack(alignment: .leading, spacing: 8) {
        Text("Daily Limit")
          .font(.caption.weight(.semibold))
          .foregroundStyle(.secondary)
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
    let firstReviewCount = remaining.count(where: { item in
      guard case .vocabulary(let vocabulary) = item else { return false }
      return vocabulary.resolvedFSRSState == .new && !retriedVocabularyIDs.contains(vocabulary.id)
    })
    let retryCount = remaining.count(where: { item in
      guard case .vocabulary(let vocabulary) = item else { return false }
      return retriedVocabularyIDs.contains(vocabulary.id)
    })
    let dueCount = remaining.count - firstReviewCount - retryCount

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
    .foregroundStyle(.secondary)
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
    // 卡片子树不再按索引重建，改用 id 变化驱动自动朗读。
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

    // ViewThatFits 会为每个候选分支各构建一次整张卡片（含按钮与富文本），切卡时重复开销明显。
    // 这里用轻量估算直接选定布局，卡片内容只构建一次。
    let sentenceLines = max(1, (sentenceText?.count ?? 0) / 64)
    let estimatedHeight: CGFloat = 150
      + (hasSentence ? CGFloat(42 + sentenceLines * 20) : 0)
      + (isRevealed ? 210 : 0)
    let needsScroll = estimatedHeight > maxInnerHeight

    return Group {
      if needsScroll {
        ScrollView(.vertical, showsIndicators: false) {
          content
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .scrollIndicators(.hidden)
        .frame(height: maxInnerHeight)
      } else {
        content
          .frame(minHeight: min(196, maxInnerHeight), alignment: .topLeading)
          .fixedSize(horizontal: false, vertical: true)
          .frame(maxHeight: maxInnerHeight)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .frame(maxHeight: maxInnerHeight)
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
                .font(.system(size: 9.5, weight: .semibold))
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
        .foregroundStyle(.secondary)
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
        VStack(alignment: .leading, spacing: 12) {
          Rectangle()
            .fill(LearningTheme.hairline(for: visualStyle))
            .frame(height: LearningTheme.thinBorderWidth)
            .padding(.top, 2)

          // 音标 + 词库来源
          if (item.phonetic?.isEmpty == false) || item.lexiconName != nil {
            HStack(spacing: 8) {
              if let phonetic = item.phonetic, !phonetic.isEmpty {
                Text("/\(phonetic)/")
                  .font(.subheadline)
                  .foregroundStyle(.secondary)
                  .textSelection(.enabled)
              }
              if let lexicon = item.lexiconName {
                SubtleTagPill(lexicon, tint: LearningTheme.accent)
              }
            }
          }

          // 中文释义
          if let meaning = item.meaning?.trimmingCharacters(in: .whitespacesAndNewlines), !meaning.isEmpty {
            if case .wordbook = item {
              Text("Wordbook Definition")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            }
            FormattedMeaningText(meaning: meaning, font: .body, lineSpacing: 4)
          } else {
            Text("No definition yet.")
              .font(.callout)
              .foregroundStyle(.secondary)
          }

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

          // 可选展开「个人笔记」区域
          personalNoteSection(for: item)
        }
        .transition(.opacity.combined(with: .offset(y: -4)))
      }
    }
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
        .foregroundStyle(.secondary)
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
              .font(.system(size: 9.5, weight: .semibold))
            Text("Personal Notes")
              .font(.caption.weight(.semibold))
            if !trimmedNote.isEmpty && !showNoteEditor {
              Text("· \(trimmedNote)")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
          }
          .foregroundStyle(showNoteEditor ? LearningTheme.primaryAccent(for: visualStyle) : .secondary)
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
        LearningTheme.hairline(for: visualStyle, elevated: isActive),
        lineWidth: LearningTheme.thinBorderWidth
      )
    )
    .animation(LearningMotion.resolve(LearningMotion.hover, reduceMotion: reduceMotion), value: isNoteSectionHovered)
    .animation(LearningMotion.resolve(LearningMotion.focus, reduceMotion: reduceMotion), value: isNoteFocused)
    .onHover { hovering in
      isNoteSectionHovered = hovering
    }
  }

}
