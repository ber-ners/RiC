import Defaults
import SwiftUI

extension ReviewSessionView {
  // MARK: - Fixed-Height Bottom Action Bar

  func bottomActionBar(
    for item: ReviewQueueItem,
    previews: [FSRSRating: FSRSSchedulingResult]
  ) -> some View {
    VStack(spacing: 10) {
      if !isRevealed {
        HStack(spacing: 10) {
          Button {
            skipCurrentCard()
          } label: {
            HStack(spacing: 6) {
              Text("Skip")
              KeycapBadge("Tab")
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 3)
          }
          .buttonStyle(LearningGlassPillButtonStyle())
          .keyboardShortcut(isNoteFocused ? nil : KeyboardShortcut(.tab, modifiers: []))

          Button {
            revealCard()
          } label: {
            HStack(spacing: 8) {
              Text(scope == .wordbook ? "View Wordbook Definition" : "Show Answer")
                .font(.subheadline.weight(.semibold))
              Text("Space")
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(LearningTheme.nestedOverlay(for: visualStyle, alpha: 0.16), in: Capsule())
            }
            .frame(minWidth: 196)
          }
          .buttonStyle(LearningPrimaryCTAButtonStyle(cornerRadius: 12))
          .keyboardShortcut(isNoteFocused ? nil : KeyboardShortcut(.space, modifiers: []))

          Button {
            markCurrentCardMastered(item: item)
          } label: {
            HStack(spacing: 6) {
              Image(systemName: "checkmark.seal")
              Text("Mastered")
              KeycapBadge("M")
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 3)
          }
          .buttonStyle(LearningGlassPillButtonStyle(tint: LearningTheme.primaryAccent(for: visualStyle)))
          .keyboardShortcut(isNoteFocused ? nil : KeyboardShortcut("m", modifiers: []))
        }
        .frame(height: 54, alignment: .center)
      } else {
        HStack(spacing: 10) {
          ForEach(FSRSRating.allCases, id: \.self) { rating in
            let intervalText = previews[rating].map { String(format: "Review in %@", String(describing: $0.intervalDescription)) } ?? ""
            ReviewRatingGlassButton(
              rating: rating,
              intervalText: intervalText,
              tint: LearningTheme.fsrsRatingColor(rating)
            ) {
              rateCurrentCard(item: item, rating: rating)
            }
            .keyboardShortcut(
              isNoteFocused
                ? nil
                : KeyboardShortcut(KeyEquivalent(Character("\(rating.rawValue)")), modifiers: [])
            )
          }
        }
        .frame(height: 56, alignment: .center)

        HStack(spacing: 12) {
          Button {
            skipCurrentCard()
          } label: {
            HStack(spacing: 4) {
              Text("Skip")
                .font(.caption)
              KeycapBadge("Tab")
            }
          }
          .buttonStyle(.plain)
          .foregroundStyle(.secondary)
          .keyboardShortcut(isNoteFocused ? nil : KeyboardShortcut(.tab, modifiers: []))

          Text("·")
            .foregroundStyle(.tertiary)

          Button {
            markCurrentCardMastered(item: item)
          } label: {
            HStack(spacing: 4) {
              Image(systemName: "checkmark.seal")
                .font(.caption)
              Text("Mark as Mastered")
                .font(.caption)
              KeycapBadge("M")
            }
          }
          .buttonStyle(.plain)
          .foregroundStyle(.secondary)
          .keyboardShortcut(isNoteFocused ? nil : KeyboardShortcut("m", modifiers: []))
        }
      }
    }
  }

  // MARK: - Completion State

  var completionStage: some View {
    let unfinishedWordbookItems = max(0, (wordbookState?.remainingItems.count ?? 0) - wordbookCompletedInSession)
    let plan = scope == .dailyCapture ? (dailyReviewPlan ?? repository.reviewService.dailyReviewPlan(
      dailyNewLimit: dailyNewLimit, dailyReviewLimit: dailyReviewLimit
    )) : nil
    let availableCount = plan?.cards.count ?? 0
    let deferredCount = plan?.deferredCount ?? 0
    let completionTitle: String
    if scope == .wordbook {
      completionTitle = unfinishedWordbookItems > 0 ? String(format: "%@ new words left to learn", String(describing: unfinishedWordbookItems)) : NSLocalizedString("All new words for today learned", comment: "")
    } else if availableCount > 0 {
      completionTitle = String(format: "%@ more words available to review", String(describing: availableCount))
    } else if deferredCount > 0 {
      completionTitle = NSLocalizedString("Today's review limit reached", comment: "")
    } else {
      completionTitle = NSLocalizedString("No words due for review right now", comment: "")
    }

    return VStack(spacing: 14) {
      Spacer()

      Image(systemName: "checkmark.seal.fill")
        .font(.system(size: 22, weight: .semibold))
        .foregroundStyle(LearningTheme.primaryAccent(for: visualStyle))
        .frame(width: 56, height: 56)
        .background(
          Circle().fill(LearningTheme.accentBadgeFill(for: visualStyle))
        )
        .overlay(
          Circle().strokeBorder(
            LearningTheme.accentBadgeBorder(for: visualStyle),
            lineWidth: LearningTheme.thinBorderWidth
          )
        )

      Text(completionTitle)
        .font(.title3.weight(.semibold))

      VStack(spacing: 4) {
        Text(String(format: "%@ ratings this session", String(describing: sessionReviewedCount)))
          .font(.callout)
          .foregroundStyle(.secondary)

        if scope == .dailyCapture {
          if deferredCount > 0 && availableCount == 0 {
            Text(String(format: "%@ words still due. Continue after tomorrow's quota resets.", String(describing: deferredCount)))
              .font(.caption)
              .foregroundStyle(.secondary)
          } else if availableCount == 0, let nextDue = plan?.nextDueDate {
            Text(String(format: "Next word review · %@", String(describing: reviewDateLabel(nextDue))))
              .font(.caption)
              .foregroundStyle(.secondary)
          }
        }
      }
      .multilineTextAlignment(.center)

      HStack(spacing: 10) {
        if scope == .dailyCapture || unfinishedWordbookItems > 0 {
          Button {
            loadQueue()
          } label: {
            Label(scope == .wordbook || availableCount > 0 ? "Continue" : "Refresh Queue", systemImage: "arrow.clockwise")
              .font(.subheadline.weight(.semibold))
          }
          .buttonStyle(LearningPrimaryCTAButtonStyle())
        }

        if let onNavigateToVocabulary {
          Button("Back to Vocabulary") {
            onNavigateToVocabulary(nil)
          }
          .buttonStyle(LearningGlassPillButtonStyle())
        }
      }
      .padding(.top, 6)

      Spacer()
    }
    .padding(.horizontal, 24)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }

  // MARK: - Actions & State Transitions

  func revealCard() {
    isNoteFocused = false
    withAnimation(LearningMotion.resolve(LearningMotion.morph, reduceMotion: reduceMotion)) {
      isRevealed = true
    }
  }

  func skipCurrentCard() {
    // 笔记草稿先在内存中同步到模型对象，但不在动画前触发 SwiftData 落盘。
    flushNoteImmediately(deferSave: true)
    speech.stop()
    isNoteFocused = false
    advanceCard()
    repository.scheduleDeferredReviewSave()
  }

  func markCurrentCardMastered(item: ReviewQueueItem) {
    flushNoteImmediately(deferSave: true)
    speech.stop()
    isNoteFocused = false

    let targetVocab = resolveTargetVocabulary(for: item)

    // 内存中的 FSRS 状态更新是廉价的；真正的 save 交给动画结束后的合并任务。
    let didMaster = repository.markAsMastered(targetVocab, deferSave: true)
    if didMaster {
      if case .wordbook = item { wordbookCompletedInSession += 1 }
      sessionReviewedCount += 1
    }

    advanceCard()
    if didMaster { repository.scheduleDeferredReviewSave() }
  }

  func rateCurrentCard(item: ReviewQueueItem, rating: FSRSRating) {
    flushNoteImmediately(deferSave: true)
    speech.stop()
    isNoteFocused = false
    let durationMs = max(100, Int(Date.now.timeIntervalSince(cardStartTime) * 1000))

    let targetVocab = resolveTargetVocabulary(for: item)

    let didSubmit = repository.submitReview(
      vocabulary: targetVocab,
      rating: rating,
      reviewMode: .contextRecall,
      contextCaptureId: targetVocab.primaryCapture?.id,
      durationMs: durationMs,
      deferSave: true
    )
    if didSubmit {
      if case .wordbook = item { wordbookCompletedInSession += 1 }
      sessionReviewedCount += 1

      // 若评为「忘记」，本次会话末尾重插一次巩固
      if rating == .again, retriedVocabularyIDs.insert(targetVocab.id).inserted {
        queue.append(.vocabulary(targetVocab))
      }
    }

    advanceCard()
    if didSubmit { repository.scheduleDeferredReviewSave() }
  }

  func loadQueue() {
    queueLoadTask?.cancel()
    flushNoteImmediately()
    speech.stop()

    if scope == .dailyCapture {
      let plan = onRefreshDailyReview?() ?? repository.reviewService.dailyReviewPlan(
        dailyNewLimit: dailyNewLimit, dailyReviewLimit: dailyReviewLimit
      )
      queueLoadTask = nil
      currentIndex = 0
      queue = plan.cards.map(ReviewQueueItem.vocabulary)
      dailyLimitDeferredCount = plan.deferredCount
      retriedVocabularyIDs.removeAll(keepingCapacity: true)
      resetCardState()
      return
    }

    let wordbookID = activeWordbookId
    let wordbookLimit = dailyWordbookWordLimit
    let selectionMode = wordbookSelectionMode
    let prioritiesSignature = WordSelectionPriority.signature(
      for: WordSelectionPriority.normalized(wordSelectionPriorities)
    )

    queueLoadTask = Task { @MainActor in
      let wbState = await repository.wordbookService.loadTodayWordbookQueue()
      guard !Task.isCancelled, activeWordbookId == wordbookID, dailyWordbookWordLimit == wordbookLimit,
            wordbookSelectionMode == selectionMode,
            WordSelectionPriority.signature(
              for: WordSelectionPriority.normalized(wordSelectionPriorities)
            ) == prioritiesSignature else { return }

      withAnimation(LearningMotion.resolve(LearningMotion.reveal, reduceMotion: reduceMotion)) {
        queueLoadTask = nil
        wordbookState = wbState
        wordbookCompletedInSession = 0
        queue = (wbState?.remainingItems ?? []).map(ReviewQueueItem.wordbook)
        retriedVocabularyIDs.removeAll(keepingCapacity: true)
        currentIndex = 0
        resetCardState()
      }
    }
  }

  /// 词书条目在评分/掌握时懒实例化为正式词条，并带上当前笔记草稿。
  private func resolveTargetVocabulary(for item: ReviewQueueItem) -> Vocabulary {
    switch item {
    case .vocabulary(let vocab):
      return vocab
    case .wordbook(let planned):
      let vocab = repository.wordbookService.materializeWordbookItem(planned, deferSave: true)
      applyDraftNoteIfNeeded(to: vocab, deferSave: true)
      return vocab
    }
  }

  /// 统一切卡动画与过渡态标记。
  private func advanceCard() {
    withAnimation(LearningMotion.resolve(LearningMotion.morph, reduceMotion: reduceMotion)) {
      currentIndex += 1
      resetCardState()
    }
    markCardTransitioning()
  }

  /// 动画期间暂缓队列重排；动画结束后再应用期间到达的 plan 更新。
  func markCardTransitioning() {
    isCardTransitioning = true
    cardTransitionTask?.cancel()
    cardTransitionTask = Task { @MainActor in
      try? await Task.sleep(for: .milliseconds(300))
      guard !Task.isCancelled else { return }
      isCardTransitioning = false
      cardTransitionTask = nil
      if let pending = pendingDailyPlan {
        pendingDailyPlan = nil
        updateDailyQueue(from: pending)
      }
    }
  }

  func updateDailyQueue(from plan: DailyReviewPlan) {
    guard !isCardTransitioning else {
      pendingDailyPlan = plan
      return
    }
    let previousCardID = currentItem?.id
    let visited = queue.prefix(currentIndex)
    let visitedIDs = Set(visited.compactMap { item -> UUID? in
      guard case .vocabulary(let vocab) = item else { return nil }
      return vocab.id
    })
    let pendingRetries = queue.dropFirst(currentIndex).compactMap { item -> Vocabulary? in
      guard case .vocabulary(let vocab) = item, retriedVocabularyIDs.contains(vocab.id) else { return nil }
      return vocab
    }
    var pending = plan.pendingCards(visitedIDs: visitedIDs, retries: pendingRetries).map(ReviewQueueItem.vocabulary)
    if let current = pending.firstIndex(where: { $0.id == previousCardID }), current != 0 {
      pending.insert(pending.remove(at: current), at: 0)
    }
    let currentCardChanged = pending.first?.id != previousCardID
    if currentCardChanged && previousCardID != nil {
      flushNoteImmediately()
      speech.stop()
    }
    queue = Array(visited) + pending
    dailyLimitDeferredCount = plan.deferredCount
    if currentCardChanged {
      resetCardState()
    }
  }

  func resetCardState() {
    isRevealed = false
    cardStartTime = .now
    isNoteFocused = false
    if let item = currentItem {
      syncNoteDraft(for: item)
    } else {
      noteDraft = ""
      syncedNoteItemId = nil
      showNoteEditor = false
    }
  }

  func autoSpeakWordIfEnabled(for item: ReviewQueueItem) {
    guard autoSpeakOnCard else { return }
    let token = wordSpeechToken(for: item)
    speech.speak(
      item.displayWord,
      language: speech.preferredAccent.rawValue,
      rate: SpeechSynthesizerService.normalRate,
      token: token
    )
  }

  func wordSpeechToken(for item: ReviewQueueItem) -> String {
    "review:word:\(item.id)"
  }

  func sentenceSpeechToken(for item: ReviewQueueItem) -> String {
    "review:sentence:\(item.id)"
  }

  // MARK: - Inline Note Debounced Save

  func syncNoteDraft(for item: ReviewQueueItem) {
    noteSaveTask?.cancel()
    noteSaveTask = nil
    syncedNoteItemId = item.id
    switch item {
    case .vocabulary(let vocab):
      noteDraft = vocab.customNote ?? ""
    case .wordbook:
      noteDraft = ""
    }
    showNoteEditor = false
  }

  func scheduleNoteDebouncedSave(for item: ReviewQueueItem) {
    guard syncedNoteItemId == item.id, case .vocabulary(let vocab) = item else { return }
    noteSaveTask?.cancel()
    noteSaveTask = Task { @MainActor in
      try? await Task.sleep(for: .milliseconds(400))
      guard !Task.isCancelled else { return }
      applyDraftNoteIfNeeded(to: vocab)
      noteSaveTask = nil
    }
  }

  func flushNoteImmediately(deferSave: Bool = false) {
    noteSaveTask?.cancel()
    noteSaveTask = nil
    guard let item = currentItem, syncedNoteItemId == item.id, case .vocabulary(let vocab) = item else { return }
    applyDraftNoteIfNeeded(to: vocab, deferSave: deferSave)
  }

  func applyDraftNoteIfNeeded(to vocab: Vocabulary, deferSave: Bool = false) {
    let normalized = noteDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : noteDraft
    guard vocab.customNote != normalized else { return }
    vocab.customNote = normalized
    vocab.updatedAt = .now
    if !deferSave { repository.saveContextSilently() }
  }
}

