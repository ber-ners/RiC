import Foundation

// MARK: - Heatmap Types

nonisolated public enum HeatmapMetricKind: String, CaseIterable, Identifiable, Sendable, Codable {
  case totalActivity
  case reviews
  case newWords
  case studyMinutes

  public var id: String { rawValue }

  public var displayName: String {
    switch self {
    case .totalActivity: return NSLocalizedString("Overall Activity", comment: "")
    case .reviews: return NSLocalizedString("Review Only", comment: "")
    case .newWords: return NSLocalizedString("New Words Only", comment: "")
    case .studyMinutes: return NSLocalizedString("Study Duration", comment: "")
    }
  }
}

nonisolated public enum HeatmapSpan: Int, CaseIterable, Identifiable, Sendable, Codable {
  case halfYear = 26
  case fullYear = 52

  public var id: Int { rawValue }
  public var weeks: Int { rawValue }

  public var displayName: String {
    switch self {
    case .halfYear: return NSLocalizedString("Past 6 Months", comment: "")
    case .fullYear: return NSLocalizedString("Past Year", comment: "")
    }
  }
}

nonisolated public struct HeatmapDayMetric: Sendable, Identifiable, Equatable {
  public let date: Date
  public let capturesCount: Int
  public let newWordsCount: Int
  public let reviewsCount: Int
  public let studyDurationSeconds: Int
  public let retentionRate: Double?
  public let intensityLevel: Int

  public var id: Date { date }

  public var totalActivityCount: Int {
    newWordsCount + reviewsCount
  }

  public func metricValue(for kind: HeatmapMetricKind) -> Double {
    switch kind {
    case .totalActivity: return Double(totalActivityCount)
    case .reviews: return Double(reviewsCount)
    case .newWords: return Double(newWordsCount)
    case .studyMinutes: return Double(studyDurationSeconds) / 60.0
    }
  }

  public init(
    date: Date,
    capturesCount: Int,
    newWordsCount: Int,
    reviewsCount: Int,
    studyDurationSeconds: Int,
    retentionRate: Double?,
    intensityLevel: Int
  ) {
    self.date = date
    self.capturesCount = capturesCount
    self.newWordsCount = newWordsCount
    self.reviewsCount = reviewsCount
    self.studyDurationSeconds = studyDurationSeconds
    self.retentionRate = retentionRate
    self.intensityLevel = intensityLevel
  }
}

nonisolated public struct HeatmapWeekColumn: Sendable, Identifiable, Equatable {
  public let weekIndex: Int
  public let weekStartDate: Date
  public let days: [HeatmapDayMetric?] // 固定 7 个槽位（周日..周六 或 本地周首日对齐，未来日期为 nil）
  public let monthLabel: String?

  public var id: Int { weekIndex }

  public init(weekIndex: Int, weekStartDate: Date, days: [HeatmapDayMetric?], monthLabel: String?) {
    self.weekIndex = weekIndex
    self.weekStartDate = weekStartDate
    self.days = days
    self.monthLabel = monthLabel
  }
}

nonisolated public struct HeatmapPeriodSummary: Sendable, Equatable {
  public let activeDays: Int
  public let totalDays: Int
  public let totalReviews: Int
  public let totalNewWords: Int
  public let totalCaptures: Int
  public let totalStudySeconds: Int

  public init(
    activeDays: Int,
    totalDays: Int,
    totalReviews: Int,
    totalNewWords: Int,
    totalCaptures: Int,
    totalStudySeconds: Int
  ) {
    self.activeDays = activeDays
    self.totalDays = totalDays
    self.totalReviews = totalReviews
    self.totalNewWords = totalNewWords
    self.totalCaptures = totalCaptures
    self.totalStudySeconds = totalStudySeconds
  }
}

// MARK: - Streaks & Focus

nonisolated public struct StreakAndFocusMetrics: Sendable, Equatable, Encodable {
  public let currentStreakDays: Int
  public let isActiveToday: Bool
  public let longestStreakDays: Int
  public let activeDaysLast30: Int
  public let todayStudySeconds: Int
  public let weekStudySeconds: Int
  public let monthStudySeconds: Int
  public let averageReviewMs: Int

  public init(
    currentStreakDays: Int,
    isActiveToday: Bool,
    longestStreakDays: Int,
    activeDaysLast30: Int,
    todayStudySeconds: Int,
    weekStudySeconds: Int,
    averageReviewMs: Int,
    monthStudySeconds: Int = 0
  ) {
    self.currentStreakDays = currentStreakDays
    self.isActiveToday = isActiveToday
    self.longestStreakDays = longestStreakDays
    self.activeDaysLast30 = activeDaysLast30
    self.todayStudySeconds = todayStudySeconds
    self.weekStudySeconds = weekStudySeconds
    self.monthStudySeconds = monthStudySeconds
    self.averageReviewMs = averageReviewMs
  }
}

// MARK: - Daily Trend & Growth

nonisolated public struct DailyLearningMetric: Sendable, Identifiable, Equatable {
  public let date: Date
  public let capturesCount: Int
  public let newWordsCount: Int
  public let reviewsCount: Int
  public let studyDurationSeconds: Int
  public let cumulativeVocabulary: Int
  public let cumulativeMastered: Int

  public var id: Date { date }

  public var studyMinutes: Double {
    Double(studyDurationSeconds) / 60.0
  }

  public init(
    date: Date,
    capturesCount: Int,
    newWordsCount: Int = 0,
    reviewsCount: Int,
    studyDurationSeconds: Int = 0,
    cumulativeVocabulary: Int = 0,
    cumulativeMastered: Int = 0
  ) {
    self.date = date
    self.capturesCount = capturesCount
    self.newWordsCount = newWordsCount
    self.reviewsCount = reviewsCount
    self.studyDurationSeconds = studyDurationSeconds
    self.cumulativeVocabulary = cumulativeVocabulary
    self.cumulativeMastered = cumulativeMastered
  }
}

// MARK: - Upcoming 14-Day Due Forecast

nonisolated public struct UpcomingDueMetric: Sendable, Identifiable, Equatable, Encodable {
  public let date: Date
  public let newCount: Int
  public let reviewCount: Int

  public var id: Date { date }
  public var totalCount: Int { newCount + reviewCount }

  public init(date: Date, newCount: Int, reviewCount: Int) {
    self.date = date
    self.newCount = newCount
    self.reviewCount = reviewCount
  }
}

nonisolated public struct UpcomingDueForecast: Sendable, Equatable, Encodable {
  public let overdueCount: Int
  public let days: [UpcomingDueMetric]

  public init(overdueCount: Int, days: [UpcomingDueMetric]) {
    self.overdueCount = overdueCount
    self.days = days
  }
}

// MARK: - FSRS Memory Health & Ratings

nonisolated public struct MemoryHealthMetrics: Sendable, Equatable, Encodable {
  public let newCount: Int
  public let learningCount: Int
  public let reviewingCount: Int
  public let masteredCount: Int
  public let againCount30d: Int
  public let hardCount30d: Int
  public let goodCount30d: Int
  public let easyCount30d: Int
  public let retentionRate30d: Double

  public init(
    newCount: Int,
    learningCount: Int,
    reviewingCount: Int,
    masteredCount: Int,
    againCount30d: Int,
    hardCount30d: Int,
    goodCount30d: Int,
    easyCount30d: Int,
    retentionRate30d: Double
  ) {
    self.newCount = newCount
    self.learningCount = learningCount
    self.reviewingCount = reviewingCount
    self.masteredCount = masteredCount
    self.againCount30d = againCount30d
    self.hardCount30d = hardCount30d
    self.goodCount30d = goodCount30d
    self.easyCount30d = easyCount30d
    self.retentionRate30d = retentionRate30d
  }
}

// MARK: - Source Apps & Lexicon Tags

nonisolated public struct NamedCountInsight: Sendable, Identifiable, Equatable, Encodable {
  public let name: String
  public let count: Int
  public let ratio: Double
  public let bundleId: String?

  public var id: String {
    if let bundleId, !bundleId.isEmpty {
      return bundleId
    }
    return name
  }

  public init(name: String, count: Int, ratio: Double, bundleId: String? = nil) {
    self.name = name
    self.count = count
    self.ratio = ratio
    self.bundleId = bundleId
  }
}

nonisolated public struct SourceAndTagInsights: Sendable, Equatable, Encodable {
  public let topSourceApps: [NamedCountInsight]
  public let fullSentenceCaptureRate: Double
  public let topLexiconTags: [NamedCountInsight]
  public let matchRate: Double

  public init(
    topSourceApps: [NamedCountInsight],
    fullSentenceCaptureRate: Double,
    topLexiconTags: [NamedCountInsight],
    matchRate: Double = 0
  ) {
    self.topSourceApps = topSourceApps
    self.fullSentenceCaptureRate = fullSentenceCaptureRate
    self.topLexiconTags = topLexiconTags
    self.matchRate = matchRate
  }
}

// MARK: - Pure Analytics Inputs & Full Snapshot

nonisolated public struct VocabularyAnalyticsRecord: Sendable {
  public let createdAt: Date
  public let updatedAt: Date
  public let dueAt: Date
  public let fsrsState: FSRSState
  public let stability: Double
  public let matchStatus: MatchStatus
  public let lexiconTags: [String]

  public init(
    createdAt: Date,
    updatedAt: Date,
    dueAt: Date,
    fsrsState: FSRSState,
    stability: Double,
    matchStatus: MatchStatus,
    lexiconTags: [String]
  ) {
    self.createdAt = createdAt
    self.updatedAt = updatedAt
    self.dueAt = dueAt
    self.fsrsState = fsrsState
    self.stability = stability
    self.matchStatus = matchStatus
    self.lexiconTags = lexiconTags
  }
}

nonisolated public struct CaptureAnalyticsRecord: Sendable {
  public let capturedAt: Date
  public let contextStatus: ContextStatus
  public let sourceAppName: String?
  public let sourceAppBundleId: String?

  public init(
    capturedAt: Date,
    contextStatus: ContextStatus,
    sourceAppName: String?,
    sourceAppBundleId: String? = nil
  ) {
    self.capturedAt = capturedAt
    self.contextStatus = contextStatus
    self.sourceAppName = sourceAppName
    self.sourceAppBundleId = sourceAppBundleId
  }
}

nonisolated public struct ReviewLogAnalyticsRecord: Sendable {
  public let reviewedAt: Date
  public let rating: FSRSRating
  public let durationMs: Int

  public init(reviewedAt: Date, rating: FSRSRating, durationMs: Int) {
    self.reviewedAt = reviewedAt
    self.rating = rating
    self.durationMs = durationMs
  }
}

nonisolated public struct StudySessionAnalyticsRecord: Sendable, Codable, Identifiable, Equatable {
  public let id: UUID
  public let date: Date
  public let durationSeconds: Int
  public let kind: String
  public let startedAt: Date?
  public let sourceSection: String?
  public let sourceAppName: String?

  public init(
    id: UUID = UUID(),
    date: Date,
    durationSeconds: Int,
    kind: String = "timer",
    startedAt: Date? = nil,
    sourceSection: String? = nil,
    sourceAppName: String? = nil
  ) {
    self.id = id
    self.date = date
    self.durationSeconds = durationSeconds
    self.kind = kind
    self.startedAt = startedAt
    self.sourceSection = sourceSection
    self.sourceAppName = sourceAppName
  }
}

nonisolated public struct LearningAnalyticsSnapshot: Sendable, Equatable {
  public let todayCaptures: Int
  public let todayNewWords: Int
  public let todayReviews: Int
  public let dueCount: Int
  public let totalVocabulary: Int
  public let matchedCount: Int
  public let masteredCount: Int

  public let heatmapWeeks: [HeatmapWeekColumn]
  public let heatmapDays: [HeatmapDayMetric]
  public let streakAndFocus: StreakAndFocusMetrics
  public let dailyTrend: [DailyLearningMetric]
  public let upcomingDue: UpcomingDueForecast
  public let memoryHealth: MemoryHealthMetrics
  public let sourceAndTagInsights: SourceAndTagInsights

  public var matchRate: Double {
    guard totalVocabulary > 0 else { return 0 }
    return Double(matchedCount) / Double(totalVocabulary)
  }

  public var masteryRate: Double {
    guard totalVocabulary > 0 else { return 0 }
    return Double(masteredCount) / Double(totalVocabulary)
  }

  /// 当前热力图跨度内的活动汇总（活跃天数、累计复习、累计新词、累计捕获与专注时长）。
  public var heatmapPeriodSummary: HeatmapPeriodSummary {
    Self.summarizeHeatmapDays(heatmapDays)
  }

  public func heatmapPeriodSummary(in dates: ClosedRange<Date>) -> HeatmapPeriodSummary {
    Self.summarizeHeatmapDays(heatmapDays.filter { dates.contains($0.date) })
  }

  private static func summarizeHeatmapDays(_ days: [HeatmapDayMetric]) -> HeatmapPeriodSummary {
    var activeDays = 0
    var totalReviews = 0
    var totalNewWords = 0
    var totalCaptures = 0
    var totalStudySeconds = 0
    for day in days {
      if day.totalActivityCount > 0 || day.capturesCount > 0 || day.studyDurationSeconds >= 60 {
        activeDays += 1
      }
      totalReviews += day.reviewsCount
      totalNewWords += day.newWordsCount
      totalCaptures += day.capturesCount
      totalStudySeconds += day.studyDurationSeconds
    }
    return HeatmapPeriodSummary(
      activeDays: activeDays,
      totalDays: days.count,
      totalReviews: totalReviews,
      totalNewWords: totalNewWords,
      totalCaptures: totalCaptures,
      totalStudySeconds: totalStudySeconds
    )
  }

  public init(
    todayCaptures: Int,
    todayNewWords: Int,
    todayReviews: Int,
    dueCount: Int,
    totalVocabulary: Int,
    matchedCount: Int,
    masteredCount: Int,
    heatmapWeeks: [HeatmapWeekColumn],
    heatmapDays: [HeatmapDayMetric],
    streakAndFocus: StreakAndFocusMetrics,
    dailyTrend: [DailyLearningMetric],
    upcomingDue: UpcomingDueForecast,
    memoryHealth: MemoryHealthMetrics,
    sourceAndTagInsights: SourceAndTagInsights
  ) {
    self.todayCaptures = todayCaptures
    self.todayNewWords = todayNewWords
    self.todayReviews = todayReviews
    self.dueCount = dueCount
    self.totalVocabulary = totalVocabulary
    self.matchedCount = matchedCount
    self.masteredCount = masteredCount
    self.heatmapWeeks = heatmapWeeks
    self.heatmapDays = heatmapDays
    self.streakAndFocus = streakAndFocus
    self.dailyTrend = dailyTrend
    self.upcomingDue = upcomingDue
    self.memoryHealth = memoryHealth
    self.sourceAndTagInsights = sourceAndTagInsights
  }
}


