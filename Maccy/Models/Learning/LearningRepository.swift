import Defaults
import Foundation
import OSLog
import SwiftData

private let repoLogger = Logger(
  subsystem: Bundle.main.bundleIdentifier ?? "com.lexicontext.app",
  category: "LearningRepository"
)

struct ActiveVocabularyDay: Identifiable, Hashable {
  let date: Date
  let count: Int
  let unmatchedCount: Int

  init(date: Date, count: Int, unmatchedCount: Int = 0) {
    self.date = date
    self.count = count
    self.unmatchedCount = unmatchedCount
  }

  var id: Date { date }
}

/// 学习数据层轻量门面：将调用转发至各独立领域仓库与服务，保持现有调用方零改动。
@MainActor
@Observable
final class LearningRepository {
  static let shared = LearningRepository(
    context: Storage.shared.context,
    lexiconStore: Storage.shared.lexiconStore,
    apiKeyStore: DeepSeekAPIKeyStore.shared,
    allowsLearningWrites: { !Storage.shared.isUsingInMemoryFallback },
    allowsLexiconWrites: { !Storage.shared.isUsingInMemoryFallback && !Storage.shared.isUsingTemporaryLexicon }
  )

  struct BatchAIEnrichmentResult: Sendable, Equatable {
    let attemptedCount: Int
    let succeededCount: Int
    let failedCount: Int
    let errorMessage: String?
  }

  struct BatchPhraseExtractionResult: Sendable, Equatable {
    let processedPhraseCount: Int
    let extractedWordCount: Int
    let matchedWordCount: Int
    let deletedOriginalCount: Int
    let firstExtractedVocabularyId: UUID?
  }

  struct WordbookProgress: Sendable, Hashable {
    let learned: Int
    let mastered: Int
    let total: Int
  }

  struct TodayWordbookQueueState: Sendable {
    let sourceName: String
    let plannedTotal: Int
    let completedToday: Int
    let remainingItems: [PlannedWordbookItem]
    let yesterdayAnchorCount: Int
    let yesterdayTopicSummary: String?

    init(
      sourceName: String,
      plannedTotal: Int,
      completedToday: Int,
      remainingItems: [PlannedWordbookItem],
      yesterdayAnchorCount: Int,
      yesterdayTopicSummary: String? = nil
    ) {
      self.sourceName = sourceName
      self.plannedTotal = plannedTotal
      self.completedToday = completedToday
      self.remainingItems = remainingItems
      self.yesterdayAnchorCount = yesterdayAnchorCount
      self.yesterdayTopicSummary = yesterdayTopicSummary
    }
  }

  /// 保存涉及的领域：词汇/捕获、复习、词库、统计相关写入各自计数，
  /// 避免一次评分或词库改动让词汇工作台与全部分析投影一起重建。
  enum DataDomain: Hashable {
    case vocabulary
    case review
    case lexicon
  }

  var dataVersion: Int = 0
  private(set) var vocabularyVersion = 0
  private(set) var reviewVersion = 0
  private(set) var lexiconVersion = 0
  /// 统计看板的失效信号：词汇/复习/词库任一提交都会让其重算，但与其他视图解耦。
  private(set) var statisticsVersion = 0
  private(set) var persistenceError: String?

  private var transactionDepth = 0
  private var transactionSuccessfulSave = false
  private var pendingDomains: Set<DataDomain> = []
  /// 复习评分的落盘任务：多次快速评分合并为一次，且在切卡动画开始后才执行。
  private var deferredReviewSaveTask: Task<Void, Never>?

  private func markChanged(_ domain: DataDomain) {
    pendingDomains.insert(domain)
  }

  private func applyDomainBumps() {
    guard !pendingDomains.isEmpty else { return }
    for domain in pendingDomains {
      switch domain {
      case .vocabulary:
        vocabularyVersion += 1
        statisticsVersion += 1
      case .review:
        reviewVersion += 1
        statisticsVersion += 1
      case .lexicon:
        lexiconVersion += 1
        statisticsVersion += 1
      }
    }
    pendingDomains.removeAll()
  }

  /// 显式事务边界：成批写入内部的多次 save 只在最外层成功后发布一次版本变更。
  /// 调用方因此无法在批量操作过程中意外混入并各自发布一次刷新。
  func runLearningTransaction<T>(notify: Bool = true, _ body: () async -> T) async -> T {
    let isOutermost = transactionDepth == 0
    if isOutermost { transactionSuccessfulSave = false }
    transactionDepth += 1
    let value = await body()
    transactionDepth -= 1
    if isOutermost, transactionSuccessfulSave {
      if notify { dataVersion += 1 }
      applyDomainBumps()
    }
    return value
  }

  private let context: ModelContext
  private let allowsLearningWrites: () -> Bool
  private let allowsLexiconWrites: () -> Bool
  var canWriteLexicon: Bool { allowsLexiconWrites() }
  let lexiconSourceRepository: LexiconSourceRepository
  let vocabularyRepository: VocabularyRepository
  let aiEnrichmentService: AIEnrichmentService
  let wordbookService: WordbookService
  let reviewService: ReviewService
  let statisticsService: StatisticsService

  init(
    context: ModelContext,
    lexiconStore: LexiconStore,
    apiKeyStore: DeepSeekAPIKeyStore = .shared,
    allowsLearningWrites: @escaping () -> Bool = { true },
    allowsLexiconWrites: @escaping () -> Bool = { true },
    aiProviderFactory: (@MainActor () -> any VocabularyEnrichmentProvider)? = nil
  ) {
    self.context = context
    self.allowsLearningWrites = allowsLearningWrites
    self.allowsLexiconWrites = allowsLexiconWrites

    var saveBox: (() -> Bool)?
    var saveSilentlyBox: (() -> Void)?
    var dataVersionBox: (() -> Int)?
    var bumpDataVersionBox: (() -> Void)?
    var markDomainBox: ((DataDomain) -> Void)?

    let lexRepo = LexiconSourceRepository(
      context: context,
      lexiconStore: lexiconStore,
      save: {
        markDomainBox?(.lexicon)
        return saveBox?() ?? false
      },
      saveSilently: {
        markDomainBox?(.lexicon)
        saveSilentlyBox?()
      }
    )
    let vocabRepo = VocabularyRepository(
      context: context,
      lexiconStore: lexiconStore,
      enabledLexiconDescriptorsProvider: { lexRepo.enabledLexiconDescriptors() },
      save: {
        markDomainBox?(.vocabulary)
        return saveBox?() ?? false
      }
    )
    let aiService = AIEnrichmentService(
      context: context,
      apiKeyStore: apiKeyStore,
      vocabularyRepository: vocabRepo,
      save: {
        markDomainBox?(.vocabulary)
        return saveBox?() ?? false
      },
      providerFactory: aiProviderFactory
    )
    let wbService = WordbookService(
      context: context,
      lexiconStore: lexiconStore,
      lexiconSourceRepository: lexRepo,
      vocabularyRepository: vocabRepo,
      dataVersionProvider: { dataVersionBox?() ?? 0 },
      bumpDataVersion: { bumpDataVersionBox?() },
      save: {
        markDomainBox?(.vocabulary)
        _ = saveBox?()
      },
      aiPlannerProviderFactory: {
        guard apiKeyStore.hasConfiguredKey else { return nil }
        let config = DeepSeekEnrichmentConfiguration(
          apiKey: apiKeyStore.apiKey,
          baseURL: Defaults[.deepSeekBaseURL],
          model: Defaults[.deepSeekModel]
        )
        return DeepSeekEnrichmentProvider(configuration: config)
      }
    )
    let revService = ReviewService(
      context: context,
      save: {
        markDomainBox?(.review)
        return saveBox?() ?? false
      }
    )
    let statService = StatisticsService(context: context)

    self.lexiconSourceRepository = lexRepo
    self.vocabularyRepository = vocabRepo
    self.aiEnrichmentService = aiService
    self.wordbookService = wbService
    self.reviewService = revService
    self.statisticsService = statService

    // 领域仓库会在自己的 save 闭包里标记领域，saveBox 不再重复标记。
    saveBox = { [weak self] in self?.saveContext(marking: nil) ?? false }
    saveSilentlyBox = { [weak self] in _ = self?.saveContextSilently(marking: nil) }
    dataVersionBox = { [weak self] in self?.dataVersion ?? 0 }
    bumpDataVersionBox = { [weak self] in self?.dataVersion += 1 }
    markDomainBox = { [weak self] domain in self?.markChanged(domain) }
    vocabRepo.onAutoAIEnrichmentNeeded = { [weak aiService] vocab in
      aiService?.scheduleAutoAIEnrichmentIfEnabled(for: vocab)
    }
  }

  // MARK: - LexiconSource Management

  func fetchLexiconSources() -> [LexiconSource] { lexiconSourceRepository.fetchLexiconSources() }
  func enabledLexiconDescriptors() -> [LexiconSourceDescriptor] { lexiconSourceRepository.enabledLexiconDescriptors() }

  func registerLexiconSource(id: UUID, name: String, format: LexiconFormat, entryCount: Int) -> LexiconSource? {
    guard canWriteLexicon else { return nil }
    return lexiconSourceRepository.registerLexiconSource(id: id, name: name, format: format, entryCount: entryCount)
  }

  func toggleLexiconSource(_ source: LexiconSource) { lexiconSourceRepository.toggleLexiconSource(source) }
  func moveLexiconPriority(_ source: LexiconSource, delta: Int) { lexiconSourceRepository.moveLexiconPriority(source, delta: delta) }
  func reorderLexiconSources(_ orderedSources: [LexiconSource], notify: Bool = true) { lexiconSourceRepository.reorderLexiconSources(orderedSources, notify: notify) }
  func deleteLexiconSource(_ source: LexiconSource) async throws {
    guard canWriteLexicon else { throw CocoaError(.fileWriteNoPermission) }
    try await lexiconSourceRepository.deleteLexiconSource(source)
  }
  func installedBuiltinLexiconSource(_ info: BuiltinLexiconInfo) -> LexiconSource? { lexiconSourceRepository.installedBuiltinLexiconSource(info) }

  func reconcilePendingLexiconOperations() async { await lexiconSourceRepository.reconcilePendingLexiconOperations() }

  func builtinLexiconCoverage(for info: BuiltinLexiconInfo) -> (collected: Int, mastered: Int) {
    lexiconSourceRepository.builtinLexiconCoverage(for: info, vocabularies: vocabularyRepository.fetchAllVocabularies())
  }

  func enableBuiltinLexicon(
    _ info: BuiltinLexiconInfo,
    in bundle: Bundle = .main,
    forceReindex: Bool = false,
    onProgress: (@Sendable (LexiconImportProgress) -> Void)? = nil
  ) async throws -> (importedCount: Int, rematchedCount: Int) {
    guard canWriteLexicon else { throw CocoaError(.fileWriteNoPermission) }
    return try await lexiconSourceRepository.enableBuiltinLexicon(
      info,
      in: bundle,
      forceReindex: forceReindex,
      rematchUnmatched: { await self.rematchAllUnmatchedVocabularies() },
      onProgress: onProgress
    )
  }

  func removeBuiltinLexicon(_ info: BuiltinLexiconInfo) async throws {
    guard canWriteLexicon else { throw CocoaError(.fileWriteNoPermission) }
    try await lexiconSourceRepository.removeBuiltinLexicon(info)
  }

  // MARK: - Vocabulary & Capture Persistence

  func fetchAllVocabularies() -> [Vocabulary] { vocabularyRepository.fetchAllVocabularies() }
  func activityIDs(on day: Date, calendar: Calendar = .current) -> [UUID: Date] {
    vocabularyRepository.activityIDs(on: day, calendar: calendar)
  }
  func fetchVocabularies(ids: Set<UUID>) -> [Vocabulary] { vocabularyRepository.fetchVocabularies(ids: ids) }
  func fetchRecentCaptures(limit: Int = 15) -> [Capture] { vocabularyRepository.fetchRecentCaptures(limit: limit) }
  func findVocabulary(byKey key: String) -> Vocabulary? { vocabularyRepository.findVocabulary(byKey: key) }
  func captureDays(for vocabulary: Vocabulary, calendar: Calendar = .current) -> [Date] { vocabularyRepository.captureDays(for: vocabulary, calendar: calendar) }
  func isVocabulary(_ vocabulary: Vocabulary, activeOn day: Date, calendar: Calendar = .current) -> Bool { vocabularyRepository.isVocabulary(vocabulary, activeOn: day, calendar: calendar) }
  func latestActivityDate(for vocabulary: Vocabulary, on day: Date? = nil, calendar: Calendar = .current) -> Date { vocabularyRepository.latestActivityDate(for: vocabulary, on: day, calendar: calendar) }
  func activeVocabularyDays(from vocabs: [Vocabulary]? = nil, calendar: Calendar = .current) -> [ActiveVocabularyDay] { vocabularyRepository.activeVocabularyDays(from: vocabs, calendar: calendar) }

  func mostRecentActiveDay(excluding excludedDay: Date? = nil, from vocabs: [Vocabulary]? = nil, calendar: Calendar = .current) -> ActiveVocabularyDay? {
    vocabularyRepository.mostRecentActiveDay(excluding: excludedDay, from: vocabs, calendar: calendar)
  }

  func recordCapturedCandidate(_ candidate: FilteredCaptureCandidate, matchResult: LexiconMatchResult?, deferSave: Bool = false) -> CaptureOutcome {
    vocabularyRepository.recordCapturedCandidate(candidate, matchResult: matchResult, deferSave: deferSave)
  }

  @discardableResult
  func addManualVocabulary(
    word: String,
    surfaceForm: String? = nil,
    contextSentence: String? = nil,
    matchResult: LexiconMatchResult? = nil,
    customMeaning: String? = nil,
    customNote: String? = nil,
    sourceAppName: String? = nil,
    sourceAppBundleId: String? = nil,
    deferSave: Bool = false
  ) -> Vocabulary {
    vocabularyRepository.addManualVocabulary(
      word: word,
      surfaceForm: surfaceForm,
      contextSentence: contextSentence,
      matchResult: matchResult,
      customMeaning: customMeaning,
      customNote: customNote,
      sourceAppName: sourceAppName,
      sourceAppBundleId: sourceAppBundleId,
      deferSave: deferSave
    )
  }

  func bindLexiconEntry(_ entry: LexiconEntry, sourceName: String, to vocabulary: Vocabulary) { vocabularyRepository.bindLexiconEntry(entry, sourceName: sourceName, to: vocabulary) }
  func applyFallbackMeaning(_ meaning: String, sourceName: String, to vocabulary: Vocabulary) { vocabularyRepository.applyFallbackMeaning(meaning, sourceName: sourceName, to: vocabulary) }
  func rematchAllUnmatchedVocabularies() async -> Int {
    await runLearningTransaction { await vocabularyRepository.rematchAllUnmatchedVocabularies() }
  }
  func fetchUnmatchedMultiWordVocabularies(from source: [Vocabulary]? = nil) -> [Vocabulary] { vocabularyRepository.fetchUnmatchedMultiWordVocabularies(from: source) }

  @discardableResult
  func batchExtractUnmatchedPhrases(
    vocabularies: [Vocabulary]? = nil,
    deleteOriginals: Bool = true,
    filterCodeTokens: Bool = Defaults[.filterCodeTokens]
  ) async -> BatchPhraseExtractionResult {
    await runLearningTransaction {
      await vocabularyRepository.batchExtractUnmatchedPhrases(
        vocabularies: vocabularies,
        deleteOriginals: deleteOriginals,
        filterCodeTokens: filterCodeTokens
      )
    }
  }

  func mergeVocabulary(source: Vocabulary, into target: Vocabulary, matchResult: LexiconMatchResult? = nil) { vocabularyRepository.mergeVocabulary(source: source, into: target, matchResult: matchResult) }
  func addContextSentence(_ sentence: String, to vocabulary: Vocabulary) { vocabularyRepository.addContextSentence(sentence, to: vocabulary) }
  func deleteVocabulary(_ vocabulary: Vocabulary, deferSave: Bool = false) {
    vocabularyRepository.deleteVocabulary(vocabulary, deferSave: deferSave)
  }
  func deleteCapture(_ capture: Capture, from vocabulary: Vocabulary) { vocabularyRepository.deleteCapture(capture, from: vocabulary) }

  // MARK: - AI Enrichment

  func applyAIEnrichment(_ result: EnrichedVocabularyResult, to vocabulary: Vocabulary) { aiEnrichmentService.applyAIEnrichment(result, to: vocabulary) }
  func batchEnrichVocabulariesWithAI(_ vocabularies: [Vocabulary]) async -> BatchAIEnrichmentResult { await aiEnrichmentService.batchEnrichVocabulariesWithAI(vocabularies) }

  @discardableResult
  func enrichVocabularyWithAI(_ vocabulary: Vocabulary) async throws -> EnrichedVocabularyResult {
    try await aiEnrichmentService.enrichVocabularyWithAI(vocabulary)
  }

  func extractAndExplainDialogueWithAI(text: String, targetWords: [String] = []) async throws -> DialogueWordExtractionResult {
    try await aiEnrichmentService.extractAndExplainDialogueWithAI(text: text, targetWords: targetWords)
  }

  @discardableResult
  func saveExtractedWordWithExplanation(
    word: String,
    surfaceForm: String? = nil,
    contextSentence: String? = nil,
    matchResult: LexiconMatchResult? = nil,
    fallbackMeaning: String? = nil,
    fallbackPhonetic: String? = nil,
    fallbackPOS: String? = nil,
    fallbackNote: String? = nil,
    fallbackSourceName: String? = nil,
    sourceAppName: String? = nil,
    sourceAppBundleId: String? = nil,
    isAIExplanation: Bool = false,
    deferSave: Bool = false
  ) -> Vocabulary {
    aiEnrichmentService.saveExtractedWordWithExplanation(
      word: word,
      surfaceForm: surfaceForm,
      contextSentence: contextSentence,
      matchResult: matchResult,
      fallbackMeaning: fallbackMeaning,
      fallbackPhonetic: fallbackPhonetic,
      fallbackPOS: fallbackPOS,
      fallbackNote: fallbackNote,
      fallbackSourceName: fallbackSourceName,
      sourceAppName: sourceAppName,
      sourceAppBundleId: sourceAppBundleId,
      isAIExplanation: isAIExplanation,
      deferSave: deferSave
    )
  }

  func scheduleAutoAIEnrichmentIfEnabled(for vocabulary: Vocabulary) { aiEnrichmentService.scheduleAutoAIEnrichmentIfEnabled(for: vocabulary) }

  // MARK: - Daily Wordbook Plan

  func activeWordbookSource() -> LexiconSource? { wordbookService.activeWordbookSource() }
  func setActiveWordbook(_ source: LexiconSource?) { wordbookService.setActiveWordbook(source) }
  func updateDailyWordbookLimit(_ limit: Int) { wordbookService.updateDailyWordbookLimit(limit) }
  func fetchYesterdayAnchors(now: Date = .now, calendar: Calendar = .current) -> [WordbookAnchor] { wordbookService.fetchYesterdayAnchors(now: now, calendar: calendar) }
  func loadTodayWordbookQueue(
    forceRefresh: Bool = false,
    now: Date = .now,
    calendar: Calendar = .current
  ) async -> TodayWordbookQueueState? {
    await wordbookService.loadTodayWordbookQueue(forceRefresh: forceRefresh, now: now, calendar: calendar)
  }

  @discardableResult
  func materializeWordbookItem(_ item: PlannedWordbookItem, at now: Date = .now, deferSave: Bool = false) -> Vocabulary {
    wordbookService.materializeWordbookItem(item, at: now, deferSave: deferSave)
  }

  func wordbookProgress(for sourceId: UUID) async -> WordbookProgress { await wordbookService.wordbookProgress(for: sourceId) }

  // MARK: - FSRS Review Queue & Submission

  func fetchDueVocabularyCount(now: Date = .now) -> Int { reviewService.fetchDueVocabularyCount(now: now) }
  func fetchDueReviewQueue(dailyNewLimit: Int, dailyReviewLimit: Int, now: Date = .now) -> [Vocabulary] { reviewService.fetchDueReviewQueue(dailyNewLimit: dailyNewLimit, dailyReviewLimit: dailyReviewLimit, now: now) }
  func dailyReviewUsage() -> DailyReviewUsage {
    _ = reviewVersion
    return reviewService.dailyReviewUsage()
  }

  func dailyReviewPlan(dailyNewLimit: Int, dailyReviewLimit: Int) -> DailyReviewPlan {
    reviewService.dailyReviewPlan(dailyNewLimit: dailyNewLimit, dailyReviewLimit: dailyReviewLimit)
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
    if deferSave { markChanged(.review) }
    return reviewService.submitReview(
      vocabulary: vocabulary, rating: rating, reviewMode: reviewMode,
      contextCaptureId: contextCaptureId, durationMs: durationMs, at: now, deferSave: deferSave
    )
  }

  @discardableResult
  func markAsMastered(_ vocabulary: Vocabulary, at now: Date = .now, deferSave: Bool = false) -> Bool {
    if deferSave { markChanged(.review) }
    return reviewService.markAsMastered(vocabulary, at: now, deferSave: deferSave)
  }

  /// 把复习写入延迟到切卡动画之后，并合并短时间内的连续评分。
  func scheduleDeferredReviewSave(delayMilliseconds: Int = 220) {
    deferredReviewSaveTask?.cancel()
    deferredReviewSaveTask = Task { @MainActor in
      try? await Task.sleep(for: .milliseconds(delayMilliseconds))
      guard !Task.isCancelled else { return }
      deferredReviewSaveTask = nil
      saveContext(marking: .review)
    }
  }

  /// 离开复习页或应用即将退出时立即落盘，避免延迟任务被丢弃。
  func flushDeferredReviewSave() {
    guard deferredReviewSaveTask != nil else { return }
    deferredReviewSaveTask?.cancel()
    deferredReviewSaveTask = nil
    saveContext(marking: .review)
  }

  func nextDueDate(after now: Date) -> Date? { reviewService.nextDueDate(after: now) }

  func countUnmatchedVocabulary() -> Int { vocabularyRepository.countUnmatchedVocabulary() }

  // MARK: - Statistics & Analytics

  func menuCounts() -> StatisticsService.MenuCounts { statisticsService.menuCounts() }

  func computeAnalytics(
    trendDays: Int,
    heatmapSpan: HeatmapSpan,
    heatmapMetric: HeatmapMetricKind,
    now: Date = .now
  ) async throws -> LearningAnalyticsSnapshot {
    try await statisticsService.computeAnalytics(
      dataVersion: statisticsVersion,
      vocabularyVersion: vocabularyVersion,
      reviewVersion: reviewVersion,
      sessions: StudyTimeTracker.shared.sessions,
      liveFocusIntervals: StudyTimeTracker.shared.focusIntervals(now: now),
      trendDays: trendDays,
      heatmapSpan: heatmapSpan,
      heatmapMetric: heatmapMetric,
      now: now
    )
  }

  func computeSourceAndTagInsights(for day: Date, calendar: Calendar) async throws -> SourceAndTagInsights {
    try await statisticsService.computeSourceAndTagInsights(for: day, calendar: calendar)
  }

  // MARK: - Persistence & Preview

  /// 直接保存默认按词汇域失效；领域仓库的 save 闭包传入 nil，避免重复标记。
  @discardableResult
  func saveContext(marking domain: DataDomain? = .vocabulary) -> Bool {
    if let domain { markChanged(domain) }
    return persistContext(notify: true)
  }

  @discardableResult
  func saveContextSilently(marking domain: DataDomain? = .vocabulary) -> Bool {
    if let domain { markChanged(domain) }
    return persistContext(notify: false)
  }

  private func persistContext(notify: Bool) -> Bool {
    guard allowsLearningWrites() else {
      context.rollback()
      vocabularyRepository.settleCaptureChanges(saved: false)
      pendingDomains.removeAll()
      persistenceError = NSLocalizedString("The study database is temporarily unavailable; changes were not saved.", comment: "")
      return false
    }
    context.processPendingChanges()
    do {
      try context.save()
      vocabularyRepository.settleCaptureChanges(saved: true)
      persistenceError = nil
      if transactionDepth == 0 {
        // 静默保存不发布聚合版本，但领域失效仍必须生效。
        if notify { dataVersion += 1 }
        applyDomainBumps()
      } else {
        transactionSuccessfulSave = true
      }
      return true
    } catch {
      context.rollback()
      vocabularyRepository.settleCaptureChanges(saved: false)
      pendingDomains.removeAll()
      persistenceError = NSLocalizedString("Could not save study data. Check disk space or reopen the app and try again.", comment: "")
      repoLogger.error("Failed to save Learning context: \(error.localizedDescription, privacy: .public)")
      return false
    }
  }

  #if DEBUG
  func seedPreviewDataIfNeeded() {
    guard Storage.isPreview, fetchAllVocabularies().isEmpty else { return }
    let now = Date.now
    let cal = Calendar.current
    let daysAgo: (Int) -> Date = { offset in cal.date(byAdding: .day, value: -offset, to: now) ?? now }

    let cet6 = LexiconSource(id: BuiltinLexiconCatalog.cet6.id, name: BuiltinLexiconCatalog.cet6.name, format: .ecdictCSV, priority: 0, isEnabled: true, entryCount: BuiltinLexiconCatalog.cet6.approximateWordCount, importedAt: daysAgo(14))
    let ielts = LexiconSource(id: BuiltinLexiconCatalog.ielts.id, name: BuiltinLexiconCatalog.ielts.name, format: .ecdictCSV, priority: 1, isEnabled: true, entryCount: BuiltinLexiconCatalog.ielts.approximateWordCount, importedAt: daysAgo(14))
    context.insert(cet6)
    context.insert(ielts)

    let samples: [(word: String, phonetic: String?, pos: String?, meaning: String?, tags: [String], lexicon: String?, matchStatus: MatchStatus, state: FSRSState, stability: Double, dueOffsetDays: Int, sentence: String, app: String, bundleId: String?, createdDaysAgo: Int)] = [
      ("serendipity", "ˌserənˈdɪpəti", "n.", "n. 意外发现珍奇事物的运气；机缘巧合", ["IELTS"], ielts.name, .matched, .review, 34.0, 9, "Finding that out-of-print edition in a tiny alley shop was pure serendipity.", "Safari", "com.apple.Safari", 0),
      ("ambiguous", "æmˈbɪɡjuəs", "adj.", "adj. 模棱两可的；含糊不清的\nadj. 有歧义的，不明确的", ["CET6"], cet6.name, .matched, .new, 0, 0, "The contract clause remained ambiguous until both legal teams revised it.", "VS Code", "com.microsoft.VSCode", 0),
      ("ephemeral", "ɪˈfemərəl", "adj.", "adj. 短暂的，转瞬即逝的", ["IELTS", "GRE"], ielts.name, .matched, .review, 12.4, 0, "The beauty of cherry blossoms is notoriously ephemeral in spring.", "Safari", "com.apple.Safari", 1),
      ("ubiquitous", "juːˈbɪkwɪtəs", "adj.", "adj. 无处不在的，普遍存在的", ["IELTS"], ielts.name, .matched, .learning, 2.5, 0, "Smartphones have become ubiquitous in modern daily communication.", "Google Chrome", "com.google.Chrome", 1),
      ("resilient", "rɪˈzɪliənt", "adj.", "adj. 有韧性的；能迅速恢复的", ["CET6", "IELTS"], cet6.name, .matched, .review, 26.0, 4, "Local ecosystems proved remarkably resilient after the coastal storm.", "Reader", nil, 3),
      ("verisimilitude", nil, nil, nil, [], nil, .unmatched, .new, 0, 0, "The novel's historical verisimilitude made nineteenth-century London feel vividly real.", NSLocalizedString("Add Manually", comment: ""), nil, 0)
    ]

    for item in samples {
      let created = daysAgo(item.createdDaysAgo)
      let vocab = Vocabulary(
        word: item.word, displayWord: item.word, phonetic: item.phonetic, partOfSpeech: item.pos,
        meaning: item.meaning, lexiconTags: item.tags, matchStatus: item.matchStatus,
        matchedLexiconName: item.lexicon, encounterCount: item.createdDaysAgo == 0 ? 1 : 2,
        createdAt: created, updatedAt: created, fsrsState: item.state, stability: item.stability,
        difficulty: 4.8, reps: item.state == .new ? 0 : 3, lastReviewAt: item.state == .new ? nil : daysAgo(2),
        dueAt: daysAgo(-item.dueOffsetDays)
      )
      let cap = Capture(
        surfaceForm: item.word, rawText: item.word, contextSentence: item.sentence,
        contextStatus: .fullSentence, captureMode: .hotkeyAX, sourceAppBundleId: item.bundleId,
        sourceAppName: item.app, capturedAt: created, vocabulary: vocab
      )
      vocab.primaryCaptureId = cap.id
      context.insert(vocab)
      context.insert(cap)
      vocab.captures.append(cap)

      if item.state != .new {
        for d in [0, 1, 2, 4, 6, 9, 12] {
          let log = ReviewLog(
            reviewedAt: daysAgo(d), rating: d == 6 ? .again : .good, reviewMode: .contextRecall,
            contextCaptureId: cap.id, stabilityBefore: max(1.0, item.stability - 2.0),
            stabilityAfter: item.stability, difficultyBefore: 5.0, difficultyAfter: 4.8,
            scheduledDays: 4, durationMs: 4_200, vocabulary: vocab
          )
          context.insert(log)
          vocab.reviewLogs.append(log)
        }
      }
    }

    StudyTimeTracker.shared.seedPreviewSessionsIfNeeded(now: now)
    saveContext()
  }
  #endif
}
