import Foundation
import SwiftData

struct DailyReviewUsage: Equatable {
  let firstReviews: Int
  let repeatReviews: Int
}

struct DailyReviewPlan: Equatable {
  let usage: DailyReviewUsage
  let cards: [Vocabulary]
  let deferredCount: Int
  let remainingRepeatQuota: Int
  let nextDueDate: Date?
  let nextRefreshAt: Date

  func pendingCards(visitedIDs: Set<UUID>, retries: [Vocabulary]) -> [Vocabulary] {
    let scheduledIDs = Set(cards.map(\.id))
    let retryIDs = Set(retries.map(\.id))
    let scheduledRepeats = cards.count(where: { $0.resolvedFSRSState != .new })
    let retrySlots = max(0, remainingRepeatQuota - scheduledRepeats)
    return cards.filter { !visitedIDs.contains($0.id) || retryIDs.contains($0.id) }
      + retries.filter { !scheduledIDs.contains($0.id) }.prefix(retrySlots)
  }
}

/// FSRS 复习队列与评分提交领域服务。
@MainActor
final class ReviewService {
  /// 过滤学习来源时按页读取，避免一次把整张 due 表读进 Swift 再过滤。
  private static let queryPageSize = 200

  private let context: ModelContext
  private let schedulerProvider: () -> FSRSScheduler
  private let save: () -> Bool
  private let onReviewDurationCredited: (Int) -> Void
  private let reviewIntensityProvider: () -> ReviewIntensity
  private let sourceCapturedEnabledProvider: () -> Bool
  private let sourceWordbookEnabledProvider: () -> Bool
  private let sourceManualEnabledProvider: () -> Bool

  init(
    context: ModelContext,
    scheduler: FSRSScheduler? = nil,
    save: @escaping () -> Bool,
    onReviewDurationCredited: @escaping (Int) -> Void = { _ in },
    reviewIntensityProvider: @escaping () -> ReviewIntensity = { .standard },
    sourceCapturedEnabledProvider: @escaping () -> Bool = { true },
    sourceWordbookEnabledProvider: @escaping () -> Bool = { true },
    sourceManualEnabledProvider: @escaping () -> Bool = { true }
  ) {
    self.context = context
    self.reviewIntensityProvider = reviewIntensityProvider
    self.sourceCapturedEnabledProvider = sourceCapturedEnabledProvider
    self.sourceWordbookEnabledProvider = sourceWordbookEnabledProvider
    self.sourceManualEnabledProvider = sourceManualEnabledProvider
    if let scheduler {
      self.schedulerProvider = { scheduler }
    } else {
      self.schedulerProvider = {
        FSRSScheduler(parameters: FSRSParameters(intensity: reviewIntensityProvider()))
      }
    }
    self.save = save
    self.onReviewDurationCredited = onReviewDurationCredited
  }

  private var needsSourceFilter: Bool {
    !sourceCapturedEnabledProvider()
      || !sourceWordbookEnabledProvider()
      || !sourceManualEnabledProvider()
  }

  func fetchDueVocabularyCount(now: Date = .now) -> Int {
    let descriptor = FetchDescriptor<Vocabulary>(
      predicate: #Predicate { $0.dueAt <= now }
    )
    guard needsSourceFilter else {
      return (try? context.fetchCount(descriptor)) ?? 0
    }
    var total = 0
    var offset = 0
    while true {
      var paged = descriptor
      paged.fetchLimit = Self.queryPageSize
      paged.fetchOffset = offset
      let page = (try? context.fetch(paged)) ?? []
      guard !page.isEmpty else { break }
      total += page.count(where: { matchesEnabledLearningSources($0) })
      offset += page.count
      if page.count < Self.queryPageSize { break }
    }
    return total
  }

  func nextDueDate(after now: Date) -> Date? {
    var descriptor = FetchDescriptor<Vocabulary>(
      predicate: #Predicate { $0.dueAt > now },
      sortBy: [SortDescriptor(\.dueAt)]
    )
    descriptor.fetchLimit = 1
    return try? context.fetch(descriptor).first?.dueAt
  }

  func dailyReviewUsage(now: Date = .now) -> DailyReviewUsage {
    let todayStart = Calendar.current.startOfDay(for: now)
    let todayNewLogs = FetchDescriptor<ReviewLog>(
      predicate: #Predicate { $0.reviewedAt >= todayStart && $0.reviewedAt <= now && $0.stabilityBefore == 0 }
    )
    let todayReviewLogs = FetchDescriptor<ReviewLog>(
      predicate: #Predicate { $0.reviewedAt >= todayStart && $0.reviewedAt <= now && $0.stabilityBefore > 0 }
    )
    let newLogs = (try? context.fetch(todayNewLogs)) ?? []
    let completedNewVocabIds = Set(newLogs.compactMap { $0.vocabulary?.id })
    let completedReviewCount = (try? context.fetchCount(todayReviewLogs)) ?? 0
    return DailyReviewUsage(firstReviews: completedNewVocabIds.count, repeatReviews: completedReviewCount)
  }

  func fetchDueReviewQueue(dailyNewLimit: Int, dailyReviewLimit: Int, now: Date = .now) -> [Vocabulary] {
    let usage = dailyReviewUsage(now: now)
    return dueCards(
      remainingNewQuota: max(0, dailyNewLimit - usage.firstReviews),
      remainingReviewQuota: max(0, dailyReviewLimit - usage.repeatReviews),
      now: now
    )
  }

  func dailyReviewPlan(dailyNewLimit: Int, dailyReviewLimit: Int, now: Date = .now) -> DailyReviewPlan {
    let usage = dailyReviewUsage(now: now)
    let remainingReviewQuota = max(0, dailyReviewLimit - usage.repeatReviews)
    let cards = dueCards(
      remainingNewQuota: max(0, dailyNewLimit - usage.firstReviews),
      remainingReviewQuota: remainingReviewQuota,
      now: now
    )
    let nextDue = nextDueDate(after: now)
    let nextMidnight = Calendar.current.dateInterval(of: .day, for: now)?.end ?? now.addingTimeInterval(86_400)
    return DailyReviewPlan(
      usage: usage, cards: cards,
      deferredCount: max(0, fetchDueVocabularyCount(now: now) - cards.count),
      remainingRepeatQuota: remainingReviewQuota, nextDueDate: nextDue,
      nextRefreshAt: min(nextDue ?? nextMidnight, nextMidnight)
    )
  }

  /// 按 dueAt 顺序分页读取，只保留启用的学习来源，凑够配额即停止，不再整表载入内存。
  private func pagedMatches(_ descriptor: FetchDescriptor<Vocabulary>, limit: Int) -> [Vocabulary] {
    guard limit > 0 else { return [] }
    var result: [Vocabulary] = []
    var offset = 0
    while result.count < limit {
      var pageDescriptor = descriptor
      pageDescriptor.fetchLimit = Self.queryPageSize
      pageDescriptor.fetchOffset = offset
      let page = (try? context.fetch(pageDescriptor)) ?? []
      guard !page.isEmpty else { break }
      for card in page where matchesEnabledLearningSources(card) {
        result.append(card)
        if result.count >= limit { break }
      }
      offset += page.count
      if page.count < Self.queryPageSize { break }
    }
    return result
  }

  private func matchesEnabledLearningSources(_ vocabulary: Vocabulary) -> Bool {
    let includeCaptured = sourceCapturedEnabledProvider()
    let includeWordbook = sourceWordbookEnabledProvider()
    let includeManual = sourceManualEnabledProvider()
    if includeCaptured && includeWordbook && includeManual {
      return true
    }
    guard !vocabulary.captures.isEmpty else {
      return includeManual
    }
    return vocabulary.captures.contains { capture in
      switch capture.resolvedCaptureMode {
      case .passiveClipboard, .hotkeyAX, .hotkeyFallbackCopy:
        return includeCaptured
      case .lexiconPlan:
        return includeWordbook
      case .manualInput:
        return includeManual
      }
    }
  }

  private func dueCards(remainingNewQuota: Int, remainingReviewQuota: Int, now: Date) -> [Vocabulary] {
    let learning = FSRSState.learning.rawValue
    let review = FSRSState.review.rawValue
    let relearning = FSRSState.relearning.rawValue

    var reviewCards: [Vocabulary] = []
    if remainingReviewQuota > 0 {
      var descriptor = FetchDescriptor<Vocabulary>(
        predicate: #Predicate {
          $0.dueAt <= now && ($0.fsrsState == learning || $0.fsrsState == review || $0.fsrsState == relearning)
        },
        sortBy: [SortDescriptor(\.dueAt)]
      )
      if needsSourceFilter {
        reviewCards = pagedMatches(descriptor, limit: remainingReviewQuota)
      } else {
        descriptor.fetchLimit = remainingReviewQuota
        reviewCards = (try? context.fetch(descriptor)) ?? []
      }
    }

    var newCards: [Vocabulary] = []
    if remainingNewQuota > 0 {
      var descriptor = FetchDescriptor<Vocabulary>(
        predicate: #Predicate {
          $0.dueAt <= now && $0.fsrsState != learning && $0.fsrsState != review && $0.fsrsState != relearning
        },
        sortBy: [SortDescriptor(\.dueAt)]
      )
      if needsSourceFilter {
        newCards = pagedMatches(descriptor, limit: remainingNewQuota)
      } else {
        descriptor.fetchLimit = remainingNewQuota
        newCards = (try? context.fetch(descriptor)) ?? []
      }
    }

    return reviewCards + newCards
  }

  @discardableResult
  func submitReview(
    vocabulary: Vocabulary,
    rating: FSRSRating,
    reviewMode: ReviewMode,
    contextCaptureId: UUID?,
    durationMs: Int,
    at now: Date = .now,
    deferSave: Bool = false
  ) -> Bool {
    let beforeState = cardState(for: vocabulary)
    let result = schedulerProvider().schedule(card: beforeState, rating: rating, at: now)
    let after = result.card

    let log = ReviewLog(
      reviewedAt: now,
      rating: rating,
      reviewMode: reviewMode,
      contextCaptureId: contextCaptureId,
      stabilityBefore: beforeState.stability,
      stabilityAfter: after.stability,
      difficultyBefore: beforeState.difficulty,
      difficultyAfter: after.difficulty,
      scheduledDays: after.scheduledDays,
      durationMs: durationMs
    )

    guard commit(log, to: vocabulary, before: beforeState, after: after, at: now, deferSave: deferSave) else { return false }
    creditDuration(durationMs, defer: deferSave)
    return true
  }

  @discardableResult
  func markAsMastered(_ vocabulary: Vocabulary, at now: Date = .now, deferSave: Bool = false) -> Bool {
    let before = cardState(for: vocabulary)
    var after = before
    after.state = .review
    after.stability = max(30.0, before.stability)
    after.scheduledDays = 30
    after.reps += 1
    after.lastReviewAt = now
    after.dueAt = Calendar.current.date(byAdding: .day, value: after.scheduledDays, to: now)
      ?? now.addingTimeInterval(Double(after.scheduledDays) * 86_400)

    let log = ReviewLog(
      reviewedAt: now,
      rating: .easy,
      reviewMode: .contextRecall,
      contextCaptureId: vocabulary.primaryCapture?.id,
      stabilityBefore: before.stability,
      stabilityAfter: after.stability,
      difficultyBefore: before.difficulty,
      difficultyAfter: after.difficulty,
      scheduledDays: after.scheduledDays,
      durationMs: 0
    )

    return commit(log, to: vocabulary, before: before, after: after, at: now, deferSave: deferSave)
  }

  /// 学习时长抵扣可能同步写 SwiftData；延迟评分时把它挪到动画之后，避免阻塞切卡。
  private func creditDuration(_ durationMs: Int, defer isDeferred: Bool) {
    guard isDeferred else {
      onReviewDurationCredited(durationMs)
      return
    }
    Task { @MainActor in
      try? await Task.sleep(for: .milliseconds(180))
      guard !Task.isCancelled else { return }
      onReviewDurationCredited(durationMs)
    }
  }

  private func cardState(for vocabulary: Vocabulary) -> FSRSCardState {
    FSRSCardState(
      state: vocabulary.resolvedFSRSState,
      stability: vocabulary.stability,
      difficulty: vocabulary.difficulty,
      elapsedDays: vocabulary.elapsedDays,
      scheduledDays: vocabulary.scheduledDays,
      reps: vocabulary.reps,
      lapses: vocabulary.lapses,
      lastReviewAt: vocabulary.lastReviewAt,
      dueAt: vocabulary.dueAt
    )
  }

  private func apply(_ state: FSRSCardState, to vocabulary: Vocabulary, at date: Date) {
    vocabulary.resolvedFSRSState = state.state
    vocabulary.stability = state.stability
    vocabulary.difficulty = state.difficulty
    vocabulary.elapsedDays = state.elapsedDays
    vocabulary.scheduledDays = state.scheduledDays
    vocabulary.reps = state.reps
    vocabulary.lapses = state.lapses
    vocabulary.lastReviewAt = state.lastReviewAt
    vocabulary.dueAt = state.dueAt
    vocabulary.updatedAt = date
  }

  private func commit(
    _ log: ReviewLog,
    to vocabulary: Vocabulary,
    before: FSRSCardState,
    after: FSRSCardState,
    at now: Date,
    deferSave: Bool
  ) -> Bool {
    let previousUpdatedAt = vocabulary.updatedAt
    let previousRawState = vocabulary.fsrsState
    let previousLogs = vocabulary.reviewLogs

    apply(after, to: vocabulary, at: now)
    context.insert(log)
    vocabulary.reviewLogs.append(log)
    // 延迟模式下对象图已在内存中更新，落盘交由调用方在动画结束后合并执行。
    if deferSave { return true }
    if save() { return true }

    // SwiftData can retain the previous object reference's failed values after rollback.
    context.rollback()
    if vocabulary.modelContext != nil {
      apply(before, to: vocabulary, at: previousUpdatedAt)
      vocabulary.fsrsState = previousRawState
      vocabulary.reviewLogs = previousLogs
      context.rollback()
    }
    return false
  }
}
