import Foundation

// MARK: - Compatibility contract

public enum RiCCompatibility {
  public static let bundleIdentifier = "com.lexicontext.app"
  public static let dataDirectoryName = "LexiContext"
  public static let supportedLearningSchemaVersion = "1.0.0"
  public static let supportedLexiconSchemaVersion = 1
  public static let externalDataChangeNotification = "com.lexicontext.app.dataDidChange"
}

// MARK: - Errors

public enum RiCDataError: Error, LocalizedError, Sendable, Equatable {
  case databaseNotInitialized(path: String)
  case corruptDatabase(path: String, detail: String)
  case schemaIncompatible(path: String, detail: String)
  case databaseLocked(path: String, detail: String)
  case lexiconUnavailable(path: String, hint: String)
  case notFound(kind: String, reference: String)
  case invalidArgument(String)
  case writeFailed(String)
  case readOnlySession

  public var code: String {
    switch self {
    case .databaseNotInitialized: return "DATABASE_NOT_INITIALIZED"
    case .corruptDatabase: return "CORRUPT_DATABASE"
    case .schemaIncompatible: return "SCHEMA_INCOMPATIBLE"
    case .databaseLocked: return "DATABASE_LOCKED"
    case .lexiconUnavailable: return "LEXICON_UNAVAILABLE"
    case .notFound: return "NOT_FOUND"
    case .invalidArgument: return "INVALID_ARGUMENT"
    case .writeFailed: return "WRITE_FAILED"
    case .readOnlySession: return "READ_ONLY_SESSION"
    }
  }

  public var errorDescription: String? {
    switch self {
    case .databaseNotInitialized(let path):
      return "Database is not initialized: \(path)"
    case .corruptDatabase(let path, let detail):
      return "Database failed integrity validation (\(path)): \(detail)"
    case .schemaIncompatible(let path, let detail):
      return "Database schema is incompatible (\(path)): \(detail)"
    case .databaseLocked(let path, let detail):
      return "Database is busy or locked (\(path)): \(detail)"
    case .lexiconUnavailable(let path, let hint):
      return "Lexicon database is unavailable: \(path). \(hint)"
    case .notFound(let kind, let reference):
      return "\(kind) not found: \(reference)"
    case .invalidArgument(let message):
      return message
    case .writeFailed(let message):
      return "Write failed: \(message)"
    case .readOnlySession:
      return "This session was opened read-only."
    }
  }

  public var hint: String? {
    switch self {
    case .databaseNotInitialized:
      return "Run `ric init` to create local RiC stores, or launch the RiC app once."
    case .corruptDatabase:
      return "Do not delete the database automatically. Back up the files and recover from a verified backup or launch the app."
    case .schemaIncompatible:
      return "Update the RiC CLI/app to a version that supports this database schema. No automatic migration or rewrite was performed."
    case .databaseLocked:
      return "Retry after the other process finishes writing."
    case .lexiconUnavailable:
      return nil
    case .notFound:
      return "Use a search/list command to discover valid references."
    case .invalidArgument, .writeFailed, .readOnlySession:
      return nil
    }
  }
}

// MARK: - Preferences (read-only view of the app's UserDefaults domain)

public struct RiCPreferences: Sendable, Equatable {
  public var dailyNewWordLimit: Int
  public var dailyReviewLimit: Int
  public var reviewIntensity: ReviewIntensity
  public var learningSourceCapturedEnabled: Bool
  public var learningSourceWordbookEnabled: Bool
  public var learningSourceManualEnabled: Bool
  public var filterCodeTokens: Bool
  public var capturePolicyMode: CapturePolicyMode

  public init(
    dailyNewWordLimit: Int = 30,
    dailyReviewLimit: Int = 150,
    reviewIntensity: ReviewIntensity = .standard,
    learningSourceCapturedEnabled: Bool = true,
    learningSourceWordbookEnabled: Bool = true,
    learningSourceManualEnabled: Bool = true,
    filterCodeTokens: Bool = true,
    capturePolicyMode: CapturePolicyMode = .allEnglishWords
  ) {
    self.dailyNewWordLimit = max(0, dailyNewWordLimit)
    self.dailyReviewLimit = max(0, dailyReviewLimit)
    self.reviewIntensity = reviewIntensity
    self.learningSourceCapturedEnabled = learningSourceCapturedEnabled
    self.learningSourceWordbookEnabled = learningSourceWordbookEnabled
    self.learningSourceManualEnabled = learningSourceManualEnabled
    self.filterCodeTokens = filterCodeTokens
    self.capturePolicyMode = capturePolicyMode
  }

  /// Reads the same preference domain the app uses (`com.lexicontext.app`) without writing anything.
  public static func load(suiteName: String = "com.lexicontext.app") -> RiCPreferences {
    let defaults = UserDefaults(suiteName: suiteName) ?? .standard
    func bool(_ key: String, default fallback: Bool) -> Bool {
      guard defaults.object(forKey: key) != nil else { return fallback }
      return defaults.bool(forKey: key)
    }
    func int(_ key: String, default fallback: Int) -> Int {
      guard defaults.object(forKey: key) != nil else { return fallback }
      return defaults.integer(forKey: key)
    }
    func string(_ key: String) -> String? {
      defaults.object(forKey: key) as? String
    }
    let intensity = string("reviewIntensity").flatMap(ReviewIntensity.init(rawValue:)) ?? .standard
    let policy = string("capturePolicyMode").flatMap(CapturePolicyMode.init(rawValue:)) ?? .allEnglishWords
    return RiCPreferences(
      dailyNewWordLimit: int("dailyNewWordLimit", default: 30),
      dailyReviewLimit: int("dailyReviewLimit", default: 150),
      reviewIntensity: intensity,
      learningSourceCapturedEnabled: bool("learningSourceCapturedEnabled", default: true),
      learningSourceWordbookEnabled: bool("learningSourceWordbookEnabled", default: true),
      learningSourceManualEnabled: bool("learningSourceManualEnabled", default: true),
      filterCodeTokens: bool("filterCodeTokens", default: true),
      capturePolicyMode: policy
    )
  }
}

// MARK: - Store Inspection / Init

public struct RiCStoreInspection: Encodable, Sendable, Equatable {
  public let dataDirectory: String
  public let learningDatabasePath: String
  public let lexiconDatabasePath: String
  public let learningExists: Bool
  public let lexiconExists: Bool
  public let initialized: Bool
  public let valid: Bool
  public let learningValid: Bool
  public let lexiconValid: Bool
  public let learningSchemaVersion: String?
  public let lexiconSchemaVersion: Int?
  public let learningProblem: String?
  public let lexiconProblem: String?
  public let learningProblemCode: String?
  public let lexiconProblemCode: String?
  public let vocabularyCount: Int?
  public let captureCount: Int?
  public let reviewLogCount: Int?
  public let lexiconSourceCount: Int?
  public let studySessionCount: Int?
  public let lexiconEntryCount: Int?
  public let dataDirectoryExists: Bool
  public let dataDirectoryWritable: Bool
  public let writeLockPath: String
  public let writeLockExists: Bool
  public let writeLockHeld: Bool
  public let pendingLexiconTransitions: Int?
  public let warnings: [String]
}

public struct RiCInitResult: Encodable, Sendable, Equatable {
  public let dataDirectory: String
  public let createdLearningDatabase: Bool
  public let createdLexiconDatabase: Bool
  public let inspection: RiCStoreInspection
}

// MARK: - Lexicon DTOs

public struct LexiconSourceDTO: Encodable, Sendable, Equatable {
  public let id: String
  public let name: String
  public let format: String
  public let priority: Int
  public let isEnabled: Bool
  public let entryCount: Int
  public let importedAt: Date
  public let isBuiltin: Bool
  public let slug: String?
  public let builtinTag: String?
}

public struct BuiltinLexiconDTO: Encodable, Sendable, Equatable {
  public let id: String
  public let slug: String
  public let tag: String
  public let name: String
  public let shortBadge: String
  public let approximateWordCount: Int
  public let licenseNote: String
  public let installed: Bool
  public let enabled: Bool
  public let importedAt: Date?
}

public struct LexiconSearchResultDTO: Encodable, Sendable, Equatable {
  public let query: String
  public let sourceId: String?
  public let sourceName: String?
  public let total: Int?
  public let offset: Int
  public let limit: Int
  public let count: Int
  public let hasMore: Bool
  public let entries: [LexiconEntryDTO]
}

public struct LexiconEntryDTO: Encodable, Sendable, Equatable {
  public let id: Int64
  public let sourceId: String
  public let sourceName: String?
  public let word: String
  public let normalizedWord: String
  public let lemma: String?
  public let phonetic: String?
  public let pos: String?
  public let meaning: String?
  public let tags: [String]
  public let example: String?
  public let matchedStrategy: String?
}

public struct LexiconLookupDTO: Encodable, Sendable, Equatable {
  public let query: String
  public let normalizedQuery: String
  public let matched: LexiconEntryDTO?
  public let matchStrategy: String?
  public let sourceName: String?
  public let suggestions: [LexiconEntryDTO]
}

public struct LexiconSourceMutationDTO: Encodable, Sendable, Equatable {
  public let source: LexiconSourceDTO
  public let changed: Bool
  public let action: String?

  public init(source: LexiconSourceDTO, changed: Bool, action: String? = nil) {
    self.source = source
    self.changed = changed
    self.action = action
  }
}

public struct LexiconImportResultDTO: Encodable, Sendable, Equatable {
  public let source: LexiconSourceDTO
  public let importedCount: Int
  public let skippedCount: Int
  public let detectedFormat: String
  public let rematchedCount: Int?
}

// MARK: - Vocabulary / Capture DTOs

public struct CaptureDTO: Encodable, Sendable, Equatable {
  public let id: String
  public let surfaceForm: String
  public let rawText: String
  public let contextSentence: String?
  public let contextStatus: String
  public let captureMode: String
  public let sourceAppBundleId: String?
  public let sourceAppName: String?
  public let sourceWindowTitle: String?
  public let capturedAt: Date
  public let isPrimary: Bool
}

public struct ReviewLogDTO: Encodable, Sendable, Equatable {
  public let id: String
  public let vocabularyId: String?
  public let word: String?
  public let reviewedAt: Date
  public let rating: String
  public let ratingValue: Int
  public let reviewMode: String
  public let contextCaptureId: String?
  public let stabilityBefore: Double
  public let stabilityAfter: Double
  public let difficultyBefore: Double
  public let difficultyAfter: Double
  public let scheduledDays: Int
  public let durationMs: Int
}

public struct VocabularyDTO: Encodable, Sendable, Equatable {
  public let id: String
  public let word: String
  public let displayWord: String
  public let phonetic: String?
  public let partOfSpeech: String?
  public let meaning: String?
  public let customNote: String?
  public let lexiconTags: [String]
  public let matchStatus: String
  public let matchedLexiconName: String?
  public let encounterCount: Int
  public let createdAt: Date
  public let updatedAt: Date
  public let fsrsState: String
  public let isMastered: Bool
  public let stability: Double
  public let difficulty: Double
  public let elapsedDays: Int
  public let scheduledDays: Int
  public let reps: Int
  public let lapses: Int
  public let lastReviewAt: Date?
  public let dueAt: Date
  public let primaryCaptureId: String?
  public let primaryContextSentence: String?
  public let primarySourceAppName: String?
  public let captures: [CaptureDTO]?
  public let reviewLogs: [ReviewLogDTO]?
}

public struct VocabularyListDTO: Encodable, Sendable, Equatable {
  public let total: Int
  public let matched: Int
  public let offset: Int
  public let limit: Int
  public let hasMore: Bool
  public let records: [VocabularyDTO]
}

public enum RiCVocabularySort: String, Sendable, CaseIterable {
  case updatedAt
  case createdAt
  case dueAt
  case word
  case stability
  case reps
}

public struct RiCVocabularyQuery: Sendable {
  public var search: String?
  public var state: FSRSState?
  public var matchStatus: MatchStatus?
  public var mastered: Bool?
  public var tag: String?
  public var sourceApp: String?
  public var dueBefore: Date?
  public var dueAfter: Date?
  public var createdAfter: Date?
  public var createdBefore: Date?
  public var hasNote: Bool?
  public var hasContext: Bool?
  public var sort: RiCVocabularySort = .updatedAt
  public var ascending: Bool = false
  public var limit: Int? = 50
  public var offset: Int = 0
  public var includeCaptures: Bool = false
  public var includeReviewLogs: Bool = false

  public init() {}
}

public struct RiCCaptureInput: Sendable {
  public var word: String
  public var contextSentence: String?
  public var meaning: String?
  public var note: String?
  public var sourceAppName: String?
  public var sourceAppBundleId: String?
  public var sourceWindowTitle: String?
  public var capturedAt: Date
  public var captureMode: CaptureMode
  public var autoMatch: Bool
  public var ifAbsent: Bool

  public init(
    word: String,
    contextSentence: String? = nil,
    meaning: String? = nil,
    note: String? = nil,
    sourceAppName: String? = nil,
    sourceAppBundleId: String? = nil,
    sourceWindowTitle: String? = nil,
    capturedAt: Date = .now,
    captureMode: CaptureMode = .manualInput,
    autoMatch: Bool = true,
    ifAbsent: Bool = false
  ) {
    self.word = word
    self.contextSentence = contextSentence
    self.meaning = meaning
    self.note = note
    self.sourceAppName = sourceAppName
    self.sourceAppBundleId = sourceAppBundleId
    self.sourceWindowTitle = sourceWindowTitle
    self.capturedAt = capturedAt
    self.captureMode = captureMode
    self.autoMatch = autoMatch
    self.ifAbsent = ifAbsent
  }
}

public struct CaptureResultDTO: Encodable, Sendable, Equatable {
  public let action: String
  public let word: String
  public let vocabularyId: String?
  public let matchedLexicon: String?
  public let matchStrategy: String?
  public let meaning: String?
  public let reason: String?
  public let vocabulary: VocabularyDTO?
}

public struct RiCVocabularyChanges: Sendable {
  public var displayWord: String?
  public var phonetic: String?
  public var partOfSpeech: String?
  public var meaning: String?
  public var customNote: String?
  public var lexiconTags: [String]?
  public var appendContextSentence: String?
  public var clearPhonetic: Bool
  public var clearPartOfSpeech: Bool
  public var clearMeaning: Bool
  public var clearNote: Bool

  public init(
    displayWord: String? = nil,
    phonetic: String? = nil,
    partOfSpeech: String? = nil,
    meaning: String? = nil,
    customNote: String? = nil,
    lexiconTags: [String]? = nil,
    appendContextSentence: String? = nil,
    clearPhonetic: Bool = false,
    clearPartOfSpeech: Bool = false,
    clearMeaning: Bool = false,
    clearNote: Bool = false
  ) {
    self.displayWord = displayWord
    self.phonetic = phonetic
    self.partOfSpeech = partOfSpeech
    self.meaning = meaning
    self.customNote = customNote
    self.lexiconTags = lexiconTags
    self.appendContextSentence = appendContextSentence
    self.clearPhonetic = clearPhonetic
    self.clearPartOfSpeech = clearPartOfSpeech
    self.clearMeaning = clearMeaning
    self.clearNote = clearNote
  }

  var hasChanges: Bool {
    displayWord != nil || phonetic != nil || partOfSpeech != nil || meaning != nil
      || customNote != nil || lexiconTags != nil || appendContextSentence != nil
      || clearPhonetic || clearPartOfSpeech || clearMeaning || clearNote
  }
}

public struct VocabularyUpdateResultDTO: Encodable, Sendable, Equatable {
  public let action: String
  public let changed: Bool
  public let vocabulary: VocabularyDTO?
}

public struct DeleteItemResultDTO: Encodable, Sendable, Equatable {
  public let target: String
  public let id: String?
  public let word: String?
  public let action: String
  public let reason: String?
}

public struct DeleteBatchResultDTO: Encodable, Sendable, Equatable {
  public let dryRun: Bool
  public let deletedCount: Int
  public let skippedCount: Int
  public let results: [DeleteItemResultDTO]
}

public struct RematchResultDTO: Encodable, Sendable, Equatable {
  public let dryRun: Bool
  public let unmatchedChecked: Int
  public let matchedCount: Int
  public let matches: [RematchMatchDTO]?
}

public struct RematchMatchDTO: Encodable, Sendable, Equatable {
  public let word: String
  public let targetWord: String
  public let lexicon: String
}

public struct PhraseExtractionResultDTO: Encodable, Sendable, Equatable {
  public let dryRun: Bool
  public let processedPhraseCount: Int
  public let extractedWordCount: Int
  public let matchedWordCount: Int
  public let deletedOriginalCount: Int
  public let firstExtractedVocabularyId: String?
}

// MARK: - Review DTOs

public struct ReviewCardDTO: Encodable, Sendable, Equatable {
  public let id: String
  public let word: String
  public let displayWord: String
  public let phonetic: String?
  public let meaning: String?
  public let fsrsState: String
  public let stability: Double
  public let difficulty: Double
  public let reps: Int
  public let lapses: Int
  public let dueAt: Date
  public let lastReviewAt: Date?
  public let primaryContextSentence: String?
  public let primarySourceAppName: String?
  public let primaryCaptureId: String?
}

public struct ReviewQueueDTO: Encodable, Sendable, Equatable {
  public let now: Date
  public let dailyNewLimit: Int
  public let dailyReviewLimit: Int
  public let usedFirstReviews: Int
  public let usedRepeatReviews: Int
  public let remainingNewQuota: Int
  public let remainingRepeatQuota: Int
  public let dueTotal: Int
  public let deferredCount: Int
  public let cardCount: Int
  public let nextDueDate: Date?
  public let nextRefreshAt: Date
  public let cards: [ReviewCardDTO]?
}

public struct RiCReviewQueueOptions: Sendable {
  public var dailyNewLimit: Int?
  public var dailyReviewLimit: Int?
  public var now: Date = .now
  public var cardLimit: Int?
  public var includeCards: Bool = true

  public init(
    dailyNewLimit: Int? = nil,
    dailyReviewLimit: Int? = nil,
    now: Date = .now,
    cardLimit: Int? = nil,
    includeCards: Bool = true
  ) {
    self.dailyNewLimit = dailyNewLimit
    self.dailyReviewLimit = dailyReviewLimit
    self.now = now
    self.cardLimit = cardLimit
    self.includeCards = includeCards
  }
}

public struct RiCReviewSubmitInput: Sendable {
  public var word: String
  public var rating: FSRSRating
  public var reviewMode: ReviewMode
  public var durationMs: Int
  public var at: Date
  public var contextCaptureId: String?
  public var dryRun: Bool

  public init(
    word: String,
    rating: FSRSRating,
    reviewMode: ReviewMode = .contextRecall,
    durationMs: Int = 0,
    at: Date = .now,
    contextCaptureId: String? = nil,
    dryRun: Bool = false
  ) {
    self.word = word
    self.rating = rating
    self.reviewMode = reviewMode
    self.durationMs = durationMs
    self.at = at
    self.contextCaptureId = contextCaptureId
    self.dryRun = dryRun
  }
}

public struct ReviewSubmitResultDTO: Encodable, Sendable, Equatable {
  public let dryRun: Bool
  public let submitted: Bool
  public let word: String
  public let vocabularyId: String
  public let rating: String
  public let reviewMode: String
  public let reviewedAt: Date
  public let reviewLogId: String?
  public let previousState: String
  public let newState: String
  public let stabilityBefore: Double
  public let stabilityAfter: Double
  public let difficultyBefore: Double
  public let difficultyAfter: Double
  public let scheduledDays: Int
  public let dueAt: Date
  public let intervalDescription: String
  public let card: VocabularyDTO?
}

public struct RiCReviewHistoryQuery: Sendable {
  public var word: String?
  public var from: Date?
  public var to: Date?
  public var rating: FSRSRating?
  public var limit: Int = 50
  public var offset: Int = 0

  public init() {}
}

public struct ReviewHistoryDTO: Encodable, Sendable, Equatable {
  public let total: Int
  public let matched: Int
  public let offset: Int
  public let limit: Int
  public let hasMore: Bool
  public let records: [ReviewLogDTO]
}

public struct MasterySummaryDTO: Encodable, Sendable, Equatable {
  public let totalVocabulary: Int
  public let masteredCount: Int
  public let masteryRate: Double
  public let byFSRSState: [String: Int]
  public let byMatchStatus: [String: Int]
  public let dueNow: Int
  public let overdue: Int
}

// MARK: - Statistics DTOs

public struct RiCStatisticsOptions: Sendable {
  public var trendDays: Int = 30
  public var heatmapSpan: HeatmapSpan = .halfYear
  public var heatmapMetric: HeatmapMetricKind = .totalActivity
  public var now: Date = .now
  public var includeTrend: Bool = false
  public var includeHeatmap: Bool = false
  public var includeInsights: Bool = true

  public init(
    trendDays: Int = 30,
    heatmapSpan: HeatmapSpan = .halfYear,
    heatmapMetric: HeatmapMetricKind = .totalActivity,
    now: Date = .now,
    includeTrend: Bool = false,
    includeHeatmap: Bool = false,
    includeInsights: Bool = true
  ) {
    self.trendDays = trendDays
    self.heatmapSpan = heatmapSpan
    self.heatmapMetric = heatmapMetric
    self.now = now
    self.includeTrend = includeTrend
    self.includeHeatmap = includeHeatmap
    self.includeInsights = includeInsights
  }
}

public struct DailyTrendDTO: Encodable, Sendable, Equatable {
  public let date: Date
  public let capturesCount: Int
  public let newWordsCount: Int
  public let reviewsCount: Int
  public let studyDurationSeconds: Int
  public let cumulativeVocabulary: Int
  public let cumulativeMastered: Int
}

public struct HeatmapDayDTO: Encodable, Sendable, Equatable {
  public let date: Date
  public let capturesCount: Int
  public let newWordsCount: Int
  public let reviewsCount: Int
  public let studyDurationSeconds: Int
  public let retentionRate: Double?
  public let intensityLevel: Int
}

public struct NamedCountDTO: Encodable, Sendable, Equatable {
  public let name: String
  public let count: Int
  public let ratio: Double
  public let bundleId: String?
}

public struct StatsDTO: Encodable, Sendable, Equatable {
  public let generatedAt: Date
  public let todayCaptures: Int
  public let todayNewWords: Int
  public let todayReviews: Int
  public let dueCount: Int
  public let totalVocabulary: Int
  public let matchedCount: Int
  public let masteredCount: Int
  public let matchRate: Double
  public let masteryRate: Double
  public let streakAndFocus: StreakAndFocusMetrics
  public let memoryHealth: MemoryHealthMetrics
  public let upcomingDue: UpcomingDueForecast
  public let sourceAndTagInsights: SourceAndTagInsights?
  public let dailyTrend: [DailyTrendDTO]?
  public let heatmapDays: [HeatmapDayDTO]?
}

// MARK: - Export / Backup DTOs

public enum RiCExportFormat: String, Sendable, CaseIterable {
  case json
  case csv
  case ankiTSV
  case markdown
}

public struct RiCExportPayload: Sendable {
  public let format: String
  public let entryCount: Int
  public let content: Data
}

public struct BackupDTO: Encodable, Sendable, Equatable {
  public let fileName: String
  public let path: String
  public let kind: String
  public let createdAt: Date
  public let sizeBytes: Int64
}

public struct BackupListDTO: Encodable, Sendable, Equatable {
  public let dataDirectory: String
  public let backups: [BackupDTO]
}
