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
          .keyboardShortcut(areReviewShortcutsEnabled ? KeyboardShortcut(.tab, modifiers: []) : nil)

          Button {
            revealCard()
          } label: {
            HStack(spacing: 8) {
              Text(scope == .wordbook ? "View Wordbook Definition" : "Show Answer")
                .font(.subheadline.weight(.semibold))
              Text("Space")
                .font(LearningFont.pt10SemiboldMonospaced)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(LearningTheme.nestedOverlay(for: visualStyle, alpha: 0.16), in: Capsule())
            }
            .frame(minWidth: 196)
          }
          .buttonStyle(LearningPrimaryCTAButtonStyle(cornerRadius: 12))
          .keyboardShortcut(areReviewShortcutsEnabled ? KeyboardShortcut(.space, modifiers: []) : nil)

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
          .keyboardShortcut(areReviewShortcutsEnabled ? KeyboardShortcut("m", modifiers: []) : nil)
        }
        .frame(height: 54, alignment: .center)
      } else {
        HStack(spacing: 10) {
          ForEach(FSRSRating.allCases, id: \.self) { rating in
            let intervalText = previews[rating].map {
              String(
                format: NSLocalizedString("Review in %@", comment: ""),
                String(describing: $0.intervalDescription)
              )
            } ?? ""
            ReviewRatingGlassButton(
              rating: rating,
              intervalText: intervalText,
              tint: LearningTheme.fsrsRatingColor(rating)
            ) {
              rateCurrentCard(item: item, rating: rating)
            }
            .keyboardShortcut(
              areReviewShortcutsEnabled
                ? KeyboardShortcut(KeyEquivalent(Character("\(rating.rawValue)")), modifiers: [])
                : nil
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
          .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
          .keyboardShortcut(areReviewShortcutsEnabled ? KeyboardShortcut(.tab, modifiers: []) : nil)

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
          .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
          .keyboardShortcut(areReviewShortcutsEnabled ? KeyboardShortcut("m", modifiers: []) : nil)
        }
      }
    }
  }

  /// 评分语义反馈：状态由独立控制器持有，仅反馈胶囊自身刷新，避免带动整张复习卡片重算。
  func showRatingFeedback(_ feedback: ReviewRatingFeedback?) {
    feedbackController.show(feedback, reduceMotion: reduceMotion)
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
    let completionSubtitle: String
    if scope == .wordbook {
      if unfinishedWordbookItems > 0 {
        completionTitle = String(
          format: NSLocalizedString("%@ new words left to learn", comment: ""),
          String(describing: unfinishedWordbookItems)
        )
        completionSubtitle = NSLocalizedString("Continue when you are ready to learn the next batch.", comment: "")
      } else {
        completionTitle = NSLocalizedString("All new words for today learned", comment: "")
        completionSubtitle = NSLocalizedString("Today's wordbook is complete.", comment: "")
      }
    } else if availableCount > 0 {
      completionTitle = String(
        format: NSLocalizedString("%@ more words available to review", comment: ""),
        String(describing: availableCount)
      )
      completionSubtitle = NSLocalizedString("Keep going to clear the remaining due words.", comment: "")
    } else if deferredCount > 0 {
      completionTitle = NSLocalizedString("Today's review limit reached", comment: "")
      completionSubtitle = NSLocalizedString("Your remaining due words will return after tomorrow's quota resets.", comment: "")
    } else {
      completionTitle = NSLocalizedString("No words due for review right now", comment: "")
      completionSubtitle = NSLocalizedString("You're all caught up. Come back when the next review is due.", comment: "")
    }
    let remainingWordbookCount = scope == .wordbook ? unfinishedWordbookItems : availableCount

    return ScrollView(.vertical, showsIndicators: false) {
      VStack(spacing: 18) {
        Spacer(minLength: 28)

        ReviewCompletionBadge()

        VStack(spacing: 6) {
          Text(completionTitle)
            .font(.title3.weight(.semibold))
            .foregroundStyle(LearningTheme.primaryText(for: visualStyle))
            .multilineTextAlignment(.center)
          Text(completionSubtitle)
            .font(.callout)
            .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
            .multilineTextAlignment(.center)
        }

        // 完成统计摘要：本轮评分、已掌握、剩余待复习
        HStack(spacing: 10) {
          ReviewCompletionStatTile(
            label: NSLocalizedString("Reviewed", comment: ""),
            value: sessionReviewedCount,
            tint: LearningTheme.primaryAccent(for: visualStyle)
          )
          ReviewCompletionStatTile(
            label: NSLocalizedString("Mastered", comment: ""),
            value: sessionMasteredCount,
            tint: LearningTheme.pomodoroGreen
          )
          ReviewCompletionStatTile(
            label: NSLocalizedString("Remaining", comment: ""),
            value: max(0, remainingWordbookCount),
            tint: remainingWordbookCount > 0 ? LearningTheme.amber : LearningTheme.softBlue
          )
        }
        .frame(maxWidth: 420)

        VStack(spacing: 4) {
          if scope == .dailyCapture {
            if deferredCount > 0 && availableCount == 0 {
              Text(
                String(
                  format: NSLocalizedString(
                    "%@ words still due. Continue after tomorrow's quota resets.",
                    comment: ""
                  ),
                  String(describing: deferredCount)
                )
              )
                .font(.caption)
                .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
            } else if availableCount == 0, let nextDue = plan?.nextDueDate {
              Text(
                String(
                  format: NSLocalizedString("Next word review · %@", comment: ""),
                  String(describing: reviewDateLabel(nextDue))
                )
              )
                .font(.caption)
                .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
            }
          }
          if !undoStack.isEmpty {
            Button {
              undoLastReview()
            } label: {
              HStack(spacing: 4) {
                Image(systemName: "arrow.uturn.backward")
                  .font(.caption)
                Text("Undo")
                KeycapBadge("⌘Z")
              }
            }
            .buttonStyle(LearningGlassPillButtonStyle())
            .accessibilityLabel(NSLocalizedString("Undo Last Rating", comment: ""))
            .padding(.top, 2)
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
        .padding(.top, 4)

        Spacer(minLength: 28)
      }
      .padding(.horizontal, 24)
      .frame(maxWidth: .infinity)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }

  // MARK: - Actions & State Transitions

  func revealCard() {
    isNoteFocused = false
    withAnimation(LearningMotion.resolve(ReviewSessionMotion.answerReveal, reduceMotion: reduceMotion)) {
      isRevealed = true
    }
  }

  func skipCurrentCard() {
    // 笔记草稿先在内存中同步到模型对象，但不在动画前触发 SwiftData 落盘。
    flushNoteImmediately(deferSave: true)
    speech.stop()
    isNoteFocused = false
    lastExitSemantic = .skipped
    advanceCard(semantic: .skipped)
    repository.scheduleDeferredReviewSave()
  }

  func markCurrentCardMastered(item: ReviewQueueItem) {
    flushNoteImmediately(deferSave: true)
    speech.stop()
    isNoteFocused = false

    let cardIndex = currentIndex
    let wasRevealed = isRevealed
    let target = resolveTargetVocabulary(for: item)
    let targetVocab = target.vocabulary

    // 内存中的 FSRS 状态更新是廉价的；真正的 save 交给动画结束后的合并任务。
    let snapshot = repository.markAsMasteredRecordingUndo(targetVocab, deferSave: true)
    if let snapshot {
      if case .wordbook = item { wordbookCompletedInSession += 1 }
      sessionReviewedCount += 1
      sessionMasteredCount += 1
      undoStack.append(ReviewUndoEntry(
        snapshot: snapshot,
        item: item,
        cardIndex: cardIndex,
        wasRevealed: wasRevealed,
        didInsertRetry: false,
        wasWordbook: item.isWordbook,
        wasMastered: true,
        didMaterializeVocabulary: target.didMaterialize
      ))
      showRatingFeedback(ReviewCardExitSemantic.mastered.feedback(for: visualStyle))
    }

    lastExitSemantic = .mastered
    advanceCard(semantic: .mastered)
    if snapshot != nil { repository.scheduleDeferredReviewSave() }
  }

  func rateCurrentCard(item: ReviewQueueItem, rating: FSRSRating) {
    flushNoteImmediately(deferSave: true)
    speech.stop()
    isNoteFocused = false
    let durationMs = max(100, Int(Date.now.timeIntervalSince(runtime.cardStartTime) * 1000))

    let cardIndex = currentIndex
    let wasRevealed = isRevealed
    let target = resolveTargetVocabulary(for: item)
    let targetVocab = target.vocabulary

    let snapshot = repository.submitReviewRecordingUndo(
      vocabulary: targetVocab,
      rating: rating,
      reviewMode: .contextRecall,
      contextCaptureId: targetVocab.primaryCapture?.id,
      durationMs: durationMs,
      deferSave: true
    )
    let semantic = ReviewCardExitSemantic.semantic(for: rating)
    if let snapshot {
      if case .wordbook = item { wordbookCompletedInSession += 1 }
      sessionReviewedCount += 1

      // 若评为「忘记」，本次会话末尾重插一次巩固
      var didInsertRetry = false
      if rating == .again, retriedVocabularyIDs.insert(targetVocab.id).inserted {
        queue.append(.vocabulary(targetVocab))
        didInsertRetry = true
      }
      undoStack.append(ReviewUndoEntry(
        snapshot: snapshot,
        item: item,
        cardIndex: cardIndex,
        wasRevealed: wasRevealed,
        didInsertRetry: didInsertRetry,
        wasWordbook: item.isWordbook,
        wasMastered: false,
        didMaterializeVocabulary: target.didMaterialize
      ))
      showRatingFeedback(semantic.feedback(for: visualStyle))
    }

    lastExitSemantic = semantic
    advanceCard(semantic: semantic)
    if snapshot != nil { repository.scheduleDeferredReviewSave() }
  }

  /// ⌘Z：真实撤销最近一次评分/掌握——恢复 FSRS 状态、删除 ReviewLog、回退队列/计数并回到该卡片。
  func undoLastReview() {
    guard let entry = undoStack.last else { return }
    guard repository.undoReview(entry.snapshot, deferSave: true) else {
      // 对应词条或日志已不存在时弹出失效栈顶，避免阻塞更早的撤销记录。
      undoStack.removeLast()
      return
    }
    undoStack.removeLast()

    if entry.wasWordbook { wordbookCompletedInSession = max(0, wordbookCompletedInSession - 1) }
    sessionReviewedCount = max(0, sessionReviewedCount - 1)
    if entry.wasMastered { sessionMasteredCount = max(0, sessionMasteredCount - 1) }

    if entry.didInsertRetry {
      retriedVocabularyIDs.remove(entry.snapshot.vocabularyID)
    }
    // 仅首次评分新建的词条才回滚；若撤销的是已有词条的 Again 重试，保留词条本身。
    if entry.didMaterializeVocabulary {
      repository.discardNewlyMaterializedWordbookVocabulary(id: entry.snapshot.vocabularyID)
    }

    let plan = ReviewQueueUndoPlanner.plan(queue: queue, entry: entry)
    let restoredQueue = plan.queue
    let targetIndex = plan.targetIndex
    let restoredIdentity = restoredQueue.indices.contains(targetIndex)
      ? "\(restoredQueue[targetIndex].id)#\(targetIndex)"
      : nil
    lastExitSemantic = .requeue
    runtime.pendingDailyPlan = nil
    runtime.protectedCardIdentity = restoredIdentity
    runCardTransition(animation: ReviewSessionMotion.undo) {
      queue = restoredQueue
      currentIndex = targetIndex
      resetCardState()
      if !restoredQueue.isEmpty, targetIndex < restoredQueue.count {
        isRevealed = entry.wasRevealed
        if !isRevealed { showNoteEditor = false }
      }
    }

    showRatingFeedback(ReviewRatingFeedback(
      text: NSLocalizedString("Last rating undone", comment: ""),
      tint: LearningTheme.secondaryText(for: visualStyle),
      systemImage: "arrow.uturn.backward"
    ))
    repository.scheduleDeferredReviewSave()
  }

  func loadQueue() {
    queueLoadTask?.cancel()
    flushNoteImmediately()
    speech.stop()
    undoStack.removeAll()
    runtime.protectedCardIdentity = nil
    runtime.pendingDailyPlan = nil
    showRatingFeedback(nil)

    if scope == .dailyCapture {
      let plan = onRefreshDailyReview?() ?? repository.reviewService.dailyReviewPlan(
        dailyNewLimit: dailyNewLimit, dailyReviewLimit: dailyReviewLimit
      )
      queueLoadTask = nil
      currentIndex = 0
      lastExitSemantic = .advance
      queue = plan.cards.map(ReviewQueueItem.vocabulary)
      dailyLimitDeferredCount = plan.deferredCount
      retriedVocabularyIDs.removeAll(keepingCapacity: true)
      runtime.protectedCardIdentity = nil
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

      // 直接提交加载结果，不再用 reveal 动画包裹整批队列 / 词书状态赋值，避免大面积重排。
      queueLoadTask = nil
      lastExitSemantic = .advance
      wordbookState = wbState
      wordbookCompletedInSession = 0
      queue = (wbState?.remainingItems ?? []).map(ReviewQueueItem.wordbook)
      retriedVocabularyIDs.removeAll(keepingCapacity: true)
      currentIndex = 0
      runtime.protectedCardIdentity = nil
      resetCardState()
    }
  }

  /// 词书条目在评分/掌握时懒实例化为正式词条，并带上当前笔记草稿。
  private func resolveTargetVocabulary(for item: ReviewQueueItem) -> (vocabulary: Vocabulary, didMaterialize: Bool) {
    switch item {
    case .vocabulary(let vocab):
      return (vocab, false)
    case .wordbook(let planned):
      let existed = repository.vocabularyRepository.findVocabulary(
        byKey: planned.entry.normalizedWord.lowercased()
      ) != nil
      let vocab = repository.wordbookService.materializeWordbookItem(planned, deferSave: true)
      applyDraftNoteIfNeeded(to: vocab, deferSave: true)
      return (vocab, !existed)
    }
  }

  /// 统一切卡动画与过渡态标记：动画语义由评分结果决定（Again 回队列 / Hard 侧移 / Good·Easy 推进 / 掌握 / 跳过）。
  private func advanceCard(semantic: ReviewCardExitSemantic) {
    lastExitSemantic = semantic
    runtime.protectedCardIdentity = nil
    runCardTransition(animation: semantic.animation) {
      currentIndex += 1
      resetCardState()
    }
  }

  /// 用动画 completion 精确标记切卡过渡窗口：不额外创建延时 Task，
  /// 并在动画结束后再应用期间到达的 plan 更新，避免打断切卡动画。
  func runCardTransition(animation: Animation, _ changes: () -> Void) {
    runtime.cardTransitionToken &+= 1
    let token = runtime.cardTransitionToken
    guard let resolved = LearningMotion.resolve(animation, reduceMotion: reduceMotion) else {
      runtime.isCardTransitioning = false
      changes()
      applyPendingDailyPlanIfNeeded()
      return
    }
    runtime.isCardTransitioning = true
    withAnimation(resolved) {
      changes()
    } completion: {
      guard runtime.cardTransitionToken == token else { return }
      runtime.isCardTransitioning = false
      applyPendingDailyPlanIfNeeded()
    }
  }

  private func applyPendingDailyPlanIfNeeded() {
    guard let pending = runtime.pendingDailyPlan else { return }
    runtime.pendingDailyPlan = nil
    updateDailyQueue(from: pending)
  }

  func updateDailyQueue(from plan: DailyReviewPlan) {
    guard !runtime.isCardTransitioning else {
      runtime.pendingDailyPlan = plan
      return
    }
    let previousCardID = currentItem?.id
    let previousCardIdentity = currentCardIdentity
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
    // 撤销恢复的卡片可能早于本次计划刷新；即使计划已把它视作完成，也必须保留当前卡片。
    if let current = currentItem,
       previousCardIdentity != nil,
       previousCardIdentity == runtime.protectedCardIdentity,
       !pending.contains(where: { $0.id == current.id }) {
      pending.insert(current, at: 0)
    }
    if let current = pending.firstIndex(where: { $0.id == previousCardID }), current != 0 {
      pending.insert(pending.remove(at: current), at: 0)
    }
    let nextIdentity = pending.first.map { "\($0.id)#\(currentIndex)" }
    let currentCardChanged = nextIdentity != previousCardIdentity
    if currentCardChanged && previousCardID != nil {
      flushNoteImmediately()
      speech.stop()
    }
    queue = Array(visited) + pending
    dailyLimitDeferredCount = plan.deferredCount
    if currentCardChanged {
      runtime.protectedCardIdentity = nil
      resetCardState()
    }
  }

  func resetCardState() {
    isRevealed = false
    runtime.cardStartTime = .now
    isNoteFocused = false
    if let item = currentItem {
      syncNoteDraft(for: item)
    } else {
      noteDraft = ""
      runtime.syncedNoteItemId = nil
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
    runtime.noteSaveTask?.cancel()
    runtime.noteSaveTask = nil
    runtime.syncedNoteItemId = item.id
    switch item {
    case .vocabulary(let vocab):
      noteDraft = vocab.customNote ?? ""
    case .wordbook:
      noteDraft = ""
    }
    showNoteEditor = false
  }

  func scheduleNoteDebouncedSave(for item: ReviewQueueItem) {
    guard runtime.syncedNoteItemId == item.id, case .vocabulary(let vocab) = item else { return }
    runtime.noteSaveTask?.cancel()
    runtime.noteSaveTask = Task { @MainActor in
      try? await Task.sleep(for: .milliseconds(400))
      guard !Task.isCancelled else { return }
      applyDraftNoteIfNeeded(to: vocab)
      runtime.noteSaveTask = nil
    }
  }

  func flushNoteImmediately(deferSave: Bool = false) {
    runtime.noteSaveTask?.cancel()
    runtime.noteSaveTask = nil
    guard let item = currentItem, runtime.syncedNoteItemId == item.id, case .vocabulary(let vocab) = item else { return }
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

