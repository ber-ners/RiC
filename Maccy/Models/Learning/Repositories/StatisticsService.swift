import Foundation
import SwiftData

nonisolated private let analyticsWindowDays = 730

@MainActor
final class StatisticsService {
  nonisolated struct MenuCounts {
    let captures: Int
    let due: Int
    let vocabulary: Int
  }

  private nonisolated struct AnalyticsInput: Sendable {
    let vocabulary: [VocabularyAnalyticsRecord]
    let captures: [CaptureAnalyticsRecord]
    let reviews: [ReviewLogAnalyticsRecord]
  }

  private let context: ModelContext
  /// 三份投影各自按领域版本失效，互不牵连。
  private var cachedVocabulary: (version: Int, records: [VocabularyAnalyticsRecord])?
  private var cachedCaptures: (version: Int, records: [CaptureAnalyticsRecord])?
  private var cachedReviews: (version: Int, records: [ReviewLogAnalyticsRecord])?

  init(context: ModelContext) {
    self.context = context
  }

  func menuCounts(now: Date = .now) -> MenuCounts {
    let today = Calendar.current.startOfDay(for: now)
    let captures = FetchDescriptor<Capture>(predicate: #Predicate { $0.capturedAt >= today })
    let due = FetchDescriptor<Vocabulary>(predicate: #Predicate { $0.dueAt <= now })
    return MenuCounts(
      captures: (try? context.fetchCount(captures)) ?? 0,
      due: (try? context.fetchCount(due)) ?? 0,
      vocabulary: (try? context.fetchCount(FetchDescriptor<Vocabulary>())) ?? 0
    )
  }

  func computeAnalytics(
    dataVersion: Int,
    vocabularyVersion: Int? = nil,
    reviewVersion: Int? = nil,
    sessions: [StudySessionAnalyticsRecord],
    liveFocusIntervals: [DateInterval],
    trendDays: Int,
    heatmapSpan: HeatmapSpan,
    heatmapMetric: HeatmapMetricKind,
    now: Date
  ) async throws -> LearningAnalyticsSnapshot {
    // 未显式传入领域版本时退化为共享版本，保持旧调用方与单测行为不变。
    let vocabVersion = vocabularyVersion ?? dataVersion
    let reviewsVersion = reviewVersion ?? dataVersion

    let vocabulary: [VocabularyAnalyticsRecord]
    if let cachedVocabulary, cachedVocabulary.version == vocabVersion {
      vocabulary = cachedVocabulary.records
    } else {
      vocabulary = try await Self.readVocabularyRecords(from: context.container)
      try Task.checkCancellation()
      cachedVocabulary = (vocabVersion, vocabulary)
    }

    let captures: [CaptureAnalyticsRecord]
    if let cachedCaptures, cachedCaptures.version == vocabVersion {
      captures = cachedCaptures.records
    } else {
      captures = try await Self.readCaptureRecords(from: context.container)
      try Task.checkCancellation()
      cachedCaptures = (vocabVersion, captures)
    }

    let reviews: [ReviewLogAnalyticsRecord]
    if let cachedReviews, cachedReviews.version == reviewsVersion {
      reviews = cachedReviews.records
    } else {
      reviews = try await Self.readReviewRecords(from: context.container)
      try Task.checkCancellation()
      cachedReviews = (reviewsVersion, reviews)
    }

    let input = AnalyticsInput(vocabulary: vocabulary, captures: captures, reviews: reviews)
    return try await Self.aggregate(
      input,
      sessions: sessions,
      liveFocusIntervals: liveFocusIntervals,
      trendDays: trendDays,
      heatmapSpan: heatmapSpan,
      heatmapMetric: heatmapMetric,
      now: now
    )
  }

  @concurrent private static func readVocabularyRecords(
    from container: ModelContainer
  ) async throws -> [VocabularyAnalyticsRecord] {
    let context = ModelContext(container)
    return try context.fetch(FetchDescriptor<Vocabulary>()).map(vocabularyRecord)
  }

  @concurrent private static func readCaptureRecords(
    from container: ModelContainer
  ) async throws -> [CaptureAnalyticsRecord] {
    let context = ModelContext(container)
    let cutoff = Date().addingTimeInterval(-Double(analyticsWindowDays) * 86_400)
    var descriptor = FetchDescriptor<Capture>(
      predicate: #Predicate { $0.capturedAt >= cutoff },
      sortBy: [SortDescriptor(\.capturedAt, order: .reverse)]
    )
    descriptor.fetchLimit = 50_000
    return try context.fetch(descriptor).map(captureRecord)
  }

  @concurrent private static func readReviewRecords(
    from container: ModelContainer
  ) async throws -> [ReviewLogAnalyticsRecord] {
    let context = ModelContext(container)
    let cutoff = Date().addingTimeInterval(-Double(analyticsWindowDays) * 86_400)
    var descriptor = FetchDescriptor<ReviewLog>(
      predicate: #Predicate { $0.reviewedAt >= cutoff },
      sortBy: [SortDescriptor(\.reviewedAt, order: .reverse)]
    )
    descriptor.fetchLimit = 50_000
    return try context.fetch(descriptor).map {
      ReviewLogAnalyticsRecord(reviewedAt: $0.reviewedAt, rating: $0.resolvedRating, durationMs: $0.durationMs)
    }
  }

  @concurrent private static func aggregate(
    _ input: AnalyticsInput,
    sessions: [StudySessionAnalyticsRecord],
    liveFocusIntervals: [DateInterval],
    trendDays: Int,
    heatmapSpan: HeatmapSpan,
    heatmapMetric: HeatmapMetricKind,
    now: Date
  ) async throws -> LearningAnalyticsSnapshot {
    try Task.checkCancellation()
    return LearningAnalyticsEngine.compute(
      vocabularies: input.vocabulary,
      captures: input.captures,
      reviewLogs: input.reviews,
      studySessions: sessions,
      liveFocusIntervals: liveFocusIntervals,
      trendDays: trendDays,
      heatmapSpan: heatmapSpan,
      heatmapMetric: heatmapMetric,
      now: now
    )
  }

  func computeSourceAndTagInsights(for day: Date, calendar: Calendar) async throws -> SourceAndTagInsights {
    try await computeSourceAndTagInsights(from: day, through: day, calendar: calendar)
  }

  /// 按自然日闭区间聚合来源应用与词库标签洞察（用于全局日/周/月周期）。
  func computeSourceAndTagInsights(
    from startDay: Date,
    through endDay: Date,
    calendar: Calendar
  ) async throws -> SourceAndTagInsights {
    let start = calendar.startOfDay(for: startDay)
    let endStart = calendar.startOfDay(for: max(startDay, endDay))
    guard let end = calendar.date(byAdding: .day, value: 1, to: endStart) else {
      return SourceAndTagInsights(topSourceApps: [], fullSentenceCaptureRate: 0, topLexiconTags: [])
    }
    return try await Self.readInsights(from: context.container, start: start, end: end)
  }

  @concurrent private static func readInsights(
    from container: ModelContainer,
    start: Date,
    end: Date
  ) async throws -> SourceAndTagInsights {
    let context = ModelContext(container)
    let captures = try context.fetch(FetchDescriptor<Capture>(
      predicate: #Predicate { $0.capturedAt >= start && $0.capturedAt < end }
    ))
    let created = try context.fetch(FetchDescriptor<Vocabulary>(
      predicate: #Predicate { $0.createdAt >= start && $0.createdAt < end }
    ))
    try Task.checkCancellation()
    var active: [UUID: VocabularyAnalyticsRecord] = [:]
    for capture in captures {
      if let vocabulary = capture.vocabulary, active[vocabulary.id] == nil {
        active[vocabulary.id] = vocabularyRecord(vocabulary)
      }
    }
    for vocabulary in created where vocabulary.captures.isEmpty {
      active[vocabulary.id] = vocabularyRecord(vocabulary)
    }
    return LearningAnalyticsEngine.computeSourceAndTagInsights(
      vocabularies: Array(active.values),
      captures: captures.map(captureRecord)
    )
  }

  private nonisolated static func vocabularyRecord(_ value: Vocabulary) -> VocabularyAnalyticsRecord {
    VocabularyAnalyticsRecord(
      createdAt: value.createdAt,
      updatedAt: value.updatedAt,
      dueAt: value.dueAt,
      fsrsState: value.resolvedFSRSState,
      stability: value.stability,
      matchStatus: value.resolvedMatchStatus,
      lexiconTags: value.lexiconTags
    )
  }

  private nonisolated static func captureRecord(_ value: Capture) -> CaptureAnalyticsRecord {
    CaptureAnalyticsRecord(
      capturedAt: value.capturedAt,
      contextStatus: value.resolvedContextStatus,
      sourceAppName: value.sourceAppName,
      sourceAppBundleId: value.sourceAppBundleId
    )
  }
}
