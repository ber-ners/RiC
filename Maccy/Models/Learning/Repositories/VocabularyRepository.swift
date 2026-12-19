import Foundation
import SwiftData

/// 匹配器抽象，便于测试注入可控的异步匹配时机（验证跨 await 的提交边界）。
protocol LexiconMatching: Sendable {
  func match(
    surfaceForm: String,
    lemma: String?,
    contextSentence: String?,
    sources: [LexiconSourceDescriptor]
  ) async throws -> LexiconMatchResult?
}

extension LexiconMatcher: LexiconMatching {}

/// 某一天有活动（捕获或新建）的词条计数，供日期选择器与 CLI 使用。
public struct ActiveVocabularyDay: Identifiable, Hashable, Sendable {
  public let date: Date
  public let count: Int
  public let unmatchedCount: Int

  public init(date: Date, count: Int, unmatchedCount: Int = 0) {
    self.date = date
    self.count = count
    self.unmatchedCount = unmatchedCount
  }

  public var id: Date { date }
}

/// 批量短语拆词的结果；App 层保留 `LearningRepository.BatchPhraseExtractionResult` 类型别名。
public struct PhraseExtractionResult: Sendable, Equatable {
  public let processedPhraseCount: Int
  public let extractedWordCount: Int
  public let matchedWordCount: Int
  public let deletedOriginalCount: Int
  public let firstExtractedVocabularyId: UUID?

  public init(
    processedPhraseCount: Int,
    extractedWordCount: Int,
    matchedWordCount: Int,
    deletedOriginalCount: Int,
    firstExtractedVocabularyId: UUID?
  ) {
    self.processedPhraseCount = processedPhraseCount
    self.extractedWordCount = extractedWordCount
    self.matchedWordCount = matchedWordCount
    self.deletedOriginalCount = deletedOriginalCount
    self.firstExtractedVocabularyId = firstExtractedVocabularyId
  }
}

private extension Array {
  func chunked(into size: Int) -> [[Element]] {
    guard size > 0 else { return [self] }
    return stride(from: 0, to: count, by: size).map {
      Array(self[$0..<Swift.min($0 + size, count)])
    }
  }
}

/// 词汇与语境捕获领域仓库：管理生词增删改、按日查询、捕获入库、批量短语拆词、重新匹配与去重合并。
@MainActor
final class VocabularyRepository {
  private static let commitChunkSize = 24

  private struct RematchOperation {
    let vocabularyID: UUID
    let surface: String
    let lemma: String
    let sentence: String?
    let result: LexiconMatchResult
  }

  private struct PhraseExtractionOperation {
    let targetID: UUID
    let pairs: [(candidate: FilteredCaptureCandidate, match: LexiconMatchResult?)]
  }

  private let context: ModelContext
  private let lexiconStore: LexiconStore
  private let enabledLexiconDescriptorsProvider: () -> [LexiconSourceDescriptor]
  private let makeMatcher: (LexiconStore) -> any LexiconMatching
  private let save: () -> Bool
  private let filterCodeTokensProvider: () -> Bool
  private let capturePolicyProvider: () -> CapturePolicyMode
  private var pendingCaptureRollbacks: [() -> Void] = []
  var onAutoAIEnrichmentNeeded: ((Vocabulary) -> Void)?

  init(
    context: ModelContext,
    lexiconStore: LexiconStore,
    enabledLexiconDescriptorsProvider: @escaping () -> [LexiconSourceDescriptor],
    save: @escaping () -> Bool,
    filterCodeTokensProvider: @escaping () -> Bool = { true },
    capturePolicyProvider: @escaping () -> CapturePolicyMode = { .allEnglishWords },
    makeMatcher: @escaping (LexiconStore) -> any LexiconMatching = { LexiconMatcher(store: $0) }
  ) {
    self.context = context
    self.lexiconStore = lexiconStore
    self.enabledLexiconDescriptorsProvider = enabledLexiconDescriptorsProvider
    self.makeMatcher = makeMatcher
    self.save = save
    self.filterCodeTokensProvider = filterCodeTokensProvider
    self.capturePolicyProvider = capturePolicyProvider
  }

  /// 写入与保存之间不跨 await，因此失败的批次只会回滚本批次，不会带上其他任务的改动。
  private func commitChunk() -> Bool {
    guard save() else {
      settleCaptureChanges(saved: false)
      context.rollback()
      return false
    }
    settleCaptureChanges(saved: true)
    return true
  }

  private func reFetchVocabulary(id: UUID) -> Vocabulary? {
    var descriptor = FetchDescriptor<Vocabulary>(predicate: #Predicate { $0.id == id })
    descriptor.fetchLimit = 1
    return try? context.fetch(descriptor).first
  }

  func fetchAllVocabularies() -> [Vocabulary] {
    let descriptor = FetchDescriptor<Vocabulary>(
      sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]
    )
    return (try? context.fetch(descriptor)) ?? []
  }

  /// 按日读取有界的捕获 → 词条映射，供 Today 视图只加载当天相关词条。
  func activityIDs(on day: Date, calendar: Calendar = .current, limit: Int = 500) -> [UUID: Date] {
    let start = calendar.startOfDay(for: day)
    guard let end = calendar.date(byAdding: .day, value: 1, to: start) else { return [:] }
    var descriptor = FetchDescriptor<Capture>(
      predicate: #Predicate { $0.capturedAt >= start && $0.capturedAt < end },
      sortBy: [SortDescriptor(\.capturedAt, order: .reverse)]
    )
    descriptor.fetchLimit = max(1, limit)
    let captures = (try? context.fetch(descriptor)) ?? []
    var result: [UUID: Date] = [:]
    for capture in captures {
      guard let id = capture.vocabulary?.id else { continue }
      if result[id] == nil { result[id] = capture.capturedAt }
    }
    // 兼容无 Capture 记录的词条：与 captureDays(for:) / isVocabulary(_:activeOn:) 一致，按 createdAt 归属当天。
    var vocabDescriptor = FetchDescriptor<Vocabulary>(
      predicate: #Predicate { $0.createdAt >= start && $0.createdAt < end },
      sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
    )
    vocabDescriptor.fetchLimit = max(1, limit)
    let createdVocabs = (try? context.fetch(vocabDescriptor)) ?? []
    for vocabulary in createdVocabs {
      if vocabulary.captures.isEmpty && result[vocabulary.id] == nil {
        result[vocabulary.id] = vocabulary.createdAt
      }
    }
    return result
  }

  /// 按 ID 读取词条，避免 Today 视图为了少量词条载入整张表。
  func fetchVocabularies(ids: Set<UUID>) -> [Vocabulary] {
    guard !ids.isEmpty else { return [] }
    var result: [Vocabulary] = []
    for id in ids {
      var descriptor = FetchDescriptor<Vocabulary>(predicate: #Predicate { $0.id == id })
      descriptor.fetchLimit = 1
      if let vocabulary = try? context.fetch(descriptor).first { result.append(vocabulary) }
    }
    return result
  }

  /// 只检查给定词条键是否已收录，用于词书缓存命中时避免读取整张词汇表。
  func existingWordKeys(among keys: [String]) -> Set<String> {
    let normalized = Set(keys.map { $0.lowercased() })
    guard !normalized.isEmpty else { return [] }
    var result: Set<String> = []
    for key in normalized {
      let descriptor = FetchDescriptor<Vocabulary>(predicate: #Predicate { $0.word == key })
      if (try? context.fetchCount(descriptor)) ?? 0 > 0 { result.insert(key) }
    }
    return result
  }

  func countUnmatchedVocabulary() -> Int {
    let matched = MatchStatus.matched.rawValue
    let manual = MatchStatus.manualMatched.rawValue
    let descriptor = FetchDescriptor<Vocabulary>(
      predicate: #Predicate { $0.matchStatus != matched && $0.matchStatus != manual }
    )
    return (try? context.fetchCount(descriptor)) ?? 0
  }

  func fetchRecentCaptures(limit: Int = 15) -> [Capture] {
    var descriptor = FetchDescriptor<Capture>(
      sortBy: [SortDescriptor(\.capturedAt, order: .reverse)]
    )
    descriptor.fetchLimit = limit
    return (try? context.fetch(descriptor)) ?? []
  }

  func findVocabulary(byKey key: String) -> Vocabulary? {
    let normalized = key.lowercased()
    let descriptor = FetchDescriptor<Vocabulary>(
      predicate: #Predicate { $0.word == normalized }
    )
    return try? context.fetch(descriptor).first
  }

  func captureDays(for vocabulary: Vocabulary, calendar: Calendar = .current) -> [Date] {
    if vocabulary.captures.isEmpty {
      return [calendar.startOfDay(for: vocabulary.createdAt)]
    }
    var seen = Set<Date>()
    var days: [Date] = []
    for capture in vocabulary.captures {
      let day = calendar.startOfDay(for: capture.capturedAt)
      if seen.insert(day).inserted {
        days.append(day)
      }
    }
    return days.sorted(by: >)
  }

  func isVocabulary(_ vocabulary: Vocabulary, activeOn day: Date, calendar: Calendar = .current) -> Bool {
    if vocabulary.captures.isEmpty {
      return calendar.isDate(vocabulary.createdAt, inSameDayAs: day)
    }
    return vocabulary.captures.contains { calendar.isDate($0.capturedAt, inSameDayAs: day) }
  }

  func latestActivityDate(for vocabulary: Vocabulary, on day: Date? = nil, calendar: Calendar = .current) -> Date {
    var latest: Date?
    for capture in vocabulary.captures {
      let date = capture.capturedAt
      if let day, !calendar.isDate(date, inSameDayAs: day) { continue }
      if latest == nil || date > latest! { latest = date }
    }
    return latest ?? (day == nil ? vocabulary.updatedAt : vocabulary.createdAt)
  }

  func activeVocabularyDays(from vocabs: [Vocabulary]? = nil, calendar: Calendar = .current) -> [ActiveVocabularyDay] {
    let source = vocabs ?? fetchAllVocabularies()
    var vocabIdsByDay: [Date: Set<UUID>] = [:]
    var unmatchedIdsByDay: [Date: Set<UUID>] = [:]
    for vocab in source {
      let isUnmatched = vocab.resolvedMatchStatus == .unmatched
      for day in captureDays(for: vocab, calendar: calendar) {
        vocabIdsByDay[day, default: []].insert(vocab.id)
        if isUnmatched {
          unmatchedIdsByDay[day, default: []].insert(vocab.id)
        }
      }
    }
    return vocabIdsByDay
      .map {
        ActiveVocabularyDay(
          date: $0.key,
          count: $0.value.count,
          unmatchedCount: unmatchedIdsByDay[$0.key]?.count ?? 0
        )
      }
      .sorted { $0.date > $1.date }
  }

  func mostRecentActiveDay(
    excluding excludedDay: Date? = nil,
    from vocabs: [Vocabulary]? = nil,
    calendar: Calendar = .current
  ) -> ActiveVocabularyDay? {
    let days = activeVocabularyDays(from: vocabs, calendar: calendar)
    guard let excludedDay else { return days.first }
    return days.first { !calendar.isDate($0.date, inSameDayAs: excludedDay) }
  }

  private func rememberBeforeCapture(_ vocabulary: Vocabulary) {
    let encounterCount = vocabulary.encounterCount
    let updatedAt = vocabulary.updatedAt
    let phonetic = vocabulary.phonetic
    let partOfSpeech = vocabulary.partOfSpeech
    let meaning = vocabulary.meaning
    let note = vocabulary.customNote
    let tags = vocabulary.lexiconTags
    let source = vocabulary.matchedLexiconName
    let matchStatus = vocabulary.matchStatus
    let captures = vocabulary.captures
    let primaryID = vocabulary.primaryCaptureId
    pendingCaptureRollbacks.append {
      guard vocabulary.modelContext != nil else { return }
      vocabulary.encounterCount = encounterCount
      vocabulary.updatedAt = updatedAt
      vocabulary.phonetic = phonetic
      vocabulary.partOfSpeech = partOfSpeech
      vocabulary.meaning = meaning
      vocabulary.customNote = note
      vocabulary.lexiconTags = tags
      vocabulary.matchedLexiconName = source
      vocabulary.matchStatus = matchStatus
      vocabulary.captures = captures
      vocabulary.primaryCaptureId = primaryID
    }
  }

  func settleCaptureChanges(saved: Bool) {
    let rollbacks = pendingCaptureRollbacks
    pendingCaptureRollbacks.removeAll(keepingCapacity: true)
    if !saved && !rollbacks.isEmpty {
      for restore in rollbacks.reversed() { restore() }
      context.rollback()
    }
  }

  // 不能直接简化为 `save()`：仅 LearningRepository 的 persistContext 会 settle/rollback；
  // RiCDatabase（CLI）的 save 闭包与测试注入的 save 不负责 settleCaptureChanges，
  // 因此这里仍需在保存后统一 settle，并在失败时回滚本批次捕获。
  private func saveCaptureChanges() -> Bool {
    let saved = save()
    settleCaptureChanges(saved: saved)
    if !saved { context.rollback() }
    return saved
  }

  func recordCapturedCandidate(
    _ candidate: FilteredCaptureCandidate,
    matchResult: LexiconMatchResult?,
    deferSave: Bool = false
  ) -> CaptureOutcome {
    let canonicalKey = (matchResult?.entry.normalizedWord ?? candidate.lemma ?? candidate.normalizedWord).lowercased()

    if let existing = findVocabulary(byKey: canonicalKey) {
      rememberBeforeCapture(existing)
      let normalizedSentence = candidate.contextSentence?.trimmingCharacters(in: .whitespacesAndNewlines)
      let duplicateSentence: Bool
      if let normalizedSentence {
        duplicateSentence = existing.captures.contains {
          $0.contextSentence?.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare(normalizedSentence) == .orderedSame
        }
      } else {
        duplicateSentence = false
      }

      existing.encounterCount += 1
      existing.updatedAt = candidate.capturedAt

      if existing.resolvedMatchStatus == .unmatched, let matchResult {
        applyLexiconMatch(matchResult, to: existing, status: .matched)
      }

      if !duplicateSentence {
        let capture = Capture(
          surfaceForm: candidate.surfaceForm,
          rawText: candidate.surfaceForm,
          contextSentence: candidate.contextSentence,
          contextStatus: candidate.contextStatus,
          captureMode: candidate.captureMode,
          sourceAppBundleId: candidate.sourceAppBundleId,
          sourceAppName: candidate.sourceAppName,
          sourceWindowTitle: candidate.sourceWindowTitle,
          capturedAt: candidate.capturedAt,
          vocabulary: existing
        )
        context.insert(capture)
        existing.captures.append(capture)
        if candidate.contextSentence != nil {
          let currentPrimaryIsPlan = existing.primaryCapture?.resolvedCaptureMode == .lexiconPlan
          if existing.primaryCaptureId == nil || currentPrimaryIsPlan {
            existing.primaryCaptureId = capture.id
          }
        }
      }

      if !deferSave && !saveCaptureChanges() { return .skipped(.persistenceFailed) }
      return .appendedContext(word: existing.displayWord, matchedLexicon: existing.matchedLexiconName)
    }

    let displayWord = matchResult?.entry.word ?? candidate.lemma ?? candidate.surfaceForm
    let vocab = Vocabulary(
      word: canonicalKey,
      displayWord: displayWord,
      phonetic: matchResult?.entry.phonetic,
      partOfSpeech: matchResult?.entry.pos ?? candidate.inferredPartOfSpeech,
      meaning: matchResult?.entry.meaning,
      lexiconTags: matchResult?.entry.tags ?? [],
      matchStatus: matchResult != nil ? .matched : .unmatched,
      matchedLexiconName: matchResult?.sourceName,
      encounterCount: 1,
      createdAt: candidate.capturedAt,
      updatedAt: candidate.capturedAt,
      dueAt: candidate.capturedAt
    )

    let capture = Capture(
      surfaceForm: candidate.surfaceForm,
      rawText: candidate.surfaceForm,
      contextSentence: candidate.contextSentence,
      contextStatus: candidate.contextStatus,
      captureMode: candidate.captureMode,
      sourceAppBundleId: candidate.sourceAppBundleId,
      sourceAppName: candidate.sourceAppName,
      sourceWindowTitle: candidate.sourceWindowTitle,
      capturedAt: candidate.capturedAt,
      vocabulary: vocab
    )

    vocab.primaryCaptureId = candidate.contextSentence != nil ? capture.id : nil
    context.insert(vocab)
    context.insert(capture)
    vocab.captures.append(capture)
    if !deferSave && !saveCaptureChanges() { return .skipped(.persistenceFailed) }

    if !deferSave && matchResult == nil {
      onAutoAIEnrichmentNeeded?(vocab)
    }

    return .created(word: vocab.displayWord, matchedLexicon: vocab.matchedLexiconName)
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
    let cleanedWord = LexiconImporter.normalizeKey(word)
    let canonicalKey = (matchResult?.entry.normalizedWord ?? cleanedWord).lowercased()
    let sentenceTrimmed = contextSentence?.trimmingCharacters(in: .whitespacesAndNewlines)
    let validSentence = sentenceTrimmed?.isEmpty == false ? sentenceTrimmed : nil
    let resolvedAppName: String
    if let sourceAppName, !sourceAppName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      resolvedAppName = sourceAppName
    } else {
      resolvedAppName = NSLocalizedString("Add Manually", comment: "")
    }

    if let existing = findVocabulary(byKey: canonicalKey) {
      rememberBeforeCapture(existing)
      existing.encounterCount += 1
      existing.updatedAt = .now
      if let customMeaning, !customMeaning.isEmpty { existing.meaning = customMeaning }
      if let customNote, !customNote.isEmpty { existing.customNote = customNote }
      if let matchResult {
        applyLexiconMatch(matchResult, to: existing, status: .manualMatched)
      }
      if let validSentence {
        let capture = Capture(
          surfaceForm: surfaceForm ?? word,
          rawText: word,
          contextSentence: validSentence,
          contextStatus: .manualAdded,
          captureMode: .manualInput,
          sourceAppBundleId: sourceAppBundleId,
          sourceAppName: resolvedAppName,
          capturedAt: .now,
          vocabulary: existing
        )
        context.insert(capture)
        existing.captures.append(capture)
        existing.primaryCaptureId = capture.id
      }
      if !deferSave { _ = saveCaptureChanges() }
      return existing
    }

    let vocab = Vocabulary(
      word: canonicalKey,
      displayWord: matchResult?.entry.word ?? word.trimmingCharacters(in: .whitespacesAndNewlines),
      phonetic: matchResult?.entry.phonetic,
      partOfSpeech: matchResult?.entry.pos,
      meaning: customMeaning?.isEmpty == false ? customMeaning : matchResult?.entry.meaning,
      customNote: customNote?.isEmpty == false ? customNote : nil,
      lexiconTags: matchResult?.entry.tags ?? [],
      matchStatus: matchResult != nil ? .matched : .unmatched,
      matchedLexiconName: matchResult?.sourceName,
      encounterCount: 1,
      createdAt: .now,
      updatedAt: .now,
      dueAt: .now
    )

    let capture = Capture(
      surfaceForm: surfaceForm ?? word,
      rawText: word,
      contextSentence: validSentence ?? matchResult?.entry.example,
      contextStatus: validSentence != nil ? .manualAdded : (matchResult?.entry.example != nil ? .fullSentence : .wordOnly),
      captureMode: .manualInput,
      sourceAppBundleId: sourceAppBundleId,
      sourceAppName: resolvedAppName,
      capturedAt: .now,
      vocabulary: vocab
    )
    vocab.primaryCaptureId = capture.contextSentence != nil ? capture.id : nil

    context.insert(vocab)
    context.insert(capture)
    vocab.captures.append(capture)
    if !deferSave { _ = saveCaptureChanges() }
    return vocab
  }

  func bindLexiconEntry(_ entry: LexiconEntry, sourceName: String, to vocabulary: Vocabulary) {
    vocabulary.phonetic = entry.phonetic ?? vocabulary.phonetic
    vocabulary.partOfSpeech = entry.pos ?? vocabulary.partOfSpeech
    vocabulary.meaning = entry.meaning ?? vocabulary.meaning
    vocabulary.lexiconTags = entry.tags
    vocabulary.matchedLexiconName = sourceName
    vocabulary.resolvedMatchStatus = .manualMatched
    vocabulary.updatedAt = .now
    _ = save()
  }

  func applyFallbackMeaning(_ meaning: String, sourceName: String, to vocabulary: Vocabulary) {
    let trimmed = meaning.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return }
    vocabulary.meaning = trimmed
    if vocabulary.resolvedMatchStatus == .unmatched {
      vocabulary.matchedLexiconName = sourceName
    }
    vocabulary.updatedAt = .now
    _ = save()
  }

  func rematchAllUnmatchedVocabularies() async -> Int {
    let sources = enabledLexiconDescriptorsProvider()
    guard !sources.isEmpty else { return 0 }

    let matcher = makeMatcher(lexiconStore)

    // 先把所有异步查词收敛成值类型计划；写库阶段不再 await，
    // 避免共享 context 在写入与保存之间被其他操作插入提交。
    var operations: [RematchOperation] = []
    for vocab in fetchAllVocabularies().filter({ $0.resolvedMatchStatus == .unmatched }) {
      let sentence = vocab.primaryCapture?.contextSentence
      let surface = vocab.primaryCapture?.surfaceForm ?? vocab.displayWord
      guard let result = try? await matcher.match(
        surfaceForm: surface,
        lemma: vocab.word,
        contextSentence: sentence,
        sources: sources
      ) else { continue }
      operations.append(RematchOperation(
        vocabularyID: vocab.id,
        surface: surface,
        lemma: vocab.word,
        sentence: sentence,
        result: result
      ))
    }
    guard !operations.isEmpty else { return 0 }

    var matchedCount = 0
    for chunk in operations.chunked(into: Self.commitChunkSize) {
      var appliedInChunk = 0
      for operation in chunk {
        // 提交时按 ID 重新取回记录：await 期间记录可能已被删除、合并或改名。
        guard let vocab = reFetchVocabulary(id: operation.vocabularyID),
              vocab.resolvedMatchStatus == .unmatched else { continue }
        let targetKey = operation.result.entry.normalizedWord.lowercased()
        if targetKey != vocab.word,
           let existingTarget = findVocabulary(byKey: targetKey),
           existingTarget.id != vocab.id {
          mergeVocabulary(source: vocab, into: existingTarget, matchResult: operation.result)
        } else {
          if targetKey != vocab.word {
            vocab.word = targetKey
            vocab.displayWord = operation.result.entry.word
          }
          applyLexiconMatch(operation.result, to: vocab, status: .matched)
        }
        appliedInChunk += 1
      }
      guard appliedInChunk > 0 else { continue }
      guard commitChunk() else { return matchedCount }
      matchedCount += appliedInChunk
    }
    return matchedCount
  }

  func fetchUnmatchedMultiWordVocabularies(from source: [Vocabulary]? = nil) -> [Vocabulary] {
    let all = source ?? fetchAllVocabularies()
    return all.filter { vocab in
      vocab.resolvedMatchStatus == .unmatched &&
        CaptureFilterPipeline.extractContentEnglishWords(from: vocab.displayWord).count >= 2
    }
  }

  @discardableResult
  func batchExtractUnmatchedPhrases(
    vocabularies: [Vocabulary]? = nil,
    deleteOriginals: Bool = true,
    filterCodeTokens: Bool? = nil,
    dryRun: Bool = false
  ) async -> PhraseExtractionResult {
    let shouldFilterCodeTokens = filterCodeTokens ?? filterCodeTokensProvider()
    let capturePolicy = capturePolicyProvider()
    func emptyResult() -> PhraseExtractionResult {
      PhraseExtractionResult(
        processedPhraseCount: 0, extractedWordCount: 0, matchedWordCount: 0,
        deletedOriginalCount: 0, firstExtractedVocabularyId: nil
      )
    }

    let targets = vocabularies ?? fetchUnmatchedMultiWordVocabularies()
    guard !targets.isEmpty else { return emptyResult() }

    let sources = enabledLexiconDescriptorsProvider()
    let matcher = makeMatcher(lexiconStore)

    // 阶段一：所有 await 的查词/匹配先完成，得到纯值计划。
    var operations: [PhraseExtractionOperation] = []
    for vocab in targets {
      let primaryCap = vocab.primaryCapture ?? vocab.captures.first
      let rawSentence = primaryCap?.contextSentence?.trimmingCharacters(in: .whitespacesAndNewlines)
      let resolvedSentence = (rawSentence?.isEmpty == false) ? rawSentence! : vocab.displayWord

      let syntheticCandidate = FilteredCaptureCandidate(
        surfaceForm: vocab.displayWord,
        normalizedWord: vocab.word,
        lemma: nil,
        inferredPartOfSpeech: vocab.partOfSpeech,
        textKind: .sentence,
        contextSentence: resolvedSentence,
        contextStatus: .fullSentence,
        captureMode: primaryCap?.resolvedCaptureMode ?? .passiveClipboard,
        sourceAppBundleId: primaryCap?.sourceAppBundleId,
        sourceAppName: primaryCap?.sourceAppName,
        sourceWindowTitle: primaryCap?.sourceWindowTitle,
        capturedAt: primaryCap?.capturedAt ?? vocab.createdAt
      )

      let extractedCandidates = CaptureFilterPipeline.extractVocabularyCandidates(
        from: syntheticCandidate,
        filterCodeTokens: shouldFilterCodeTokens
      )
      guard !extractedCandidates.isEmpty else { continue }

      var pairs: [(candidate: FilteredCaptureCandidate, match: LexiconMatchResult?)] = []
      for wordCandidate in extractedCandidates {
        let wordMatch = try? await matcher.match(
          surfaceForm: wordCandidate.surfaceForm,
          lemma: wordCandidate.lemma,
          contextSentence: wordCandidate.contextSentence,
          sources: sources
        )
        if capturePolicy == .lexiconOnly && wordMatch == nil { continue }
        pairs.append((wordCandidate, wordMatch))
      }
      guard !pairs.isEmpty else { continue }
      operations.append(PhraseExtractionOperation(targetID: vocab.id, pairs: pairs))
    }
    guard !operations.isEmpty else { return emptyResult() }

    if dryRun {
      var extractedKeys = Set<String>()
      var matchedKeys = Set<String>()
      for operation in operations {
        for pair in operation.pairs {
          let canonicalKey = (pair.match?.entry.normalizedWord ?? pair.candidate.lemma ?? pair.candidate.normalizedWord).lowercased()
          extractedKeys.insert(canonicalKey)
          if pair.match != nil { matchedKeys.insert(canonicalKey) }
        }
      }
      return PhraseExtractionResult(
        processedPhraseCount: operations.count,
        extractedWordCount: extractedKeys.count,
        matchedWordCount: matchedKeys.count,
        deletedOriginalCount: deleteOriginals ? operations.count : 0,
        firstExtractedVocabularyId: nil
      )
    }

    // 阶段二：按有界批次写入；每批在 mutation→save 窗口内不挂起，写入/删除同批提交。
    var processedPhraseCount = 0
    var extractedKeys = Set<String>()
    var matchedKeys = Set<String>()
    var deletedOriginalCount = 0
    var firstExtractedId: UUID?
    var enrichmentIDs: [UUID] = []

    for chunk in operations.chunked(into: Self.commitChunkSize) {
      var chunkProcessed = 0
      var chunkDeleted = 0
      var chunkExtractedKeys = Set<String>()
      var chunkMatchedKeys = Set<String>()
      var chunkFirstID: UUID?
      var chunkEnrichmentIDs: [UUID] = []

      for operation in chunk {
        guard let target = reFetchVocabulary(id: operation.targetID) else { continue }
        var recordedInThisPhrase = 0
        for pair in operation.pairs {
          let canonicalKey = (pair.match?.entry.normalizedWord ?? pair.candidate.lemma ?? pair.candidate.normalizedWord).lowercased()
          let outcome = recordCapturedCandidate(pair.candidate, matchResult: pair.match, deferSave: true)
          switch outcome {
          case .created, .appendedContext:
            recordedInThisPhrase += 1
            chunkExtractedKeys.insert(canonicalKey)
            if pair.match != nil { chunkMatchedKeys.insert(canonicalKey) }
            if chunkFirstID == nil, let created = findVocabulary(byKey: canonicalKey) {
              chunkFirstID = created.id
              if case .created = outcome, pair.match == nil {
                chunkEnrichmentIDs.append(created.id)
              }
            }
          case .deduplicated, .queued, .skipped:
            break
          }
        }
        guard recordedInThisPhrase > 0 else { continue }
        chunkProcessed += 1
        if deleteOriginals {
          context.delete(target)
          chunkDeleted += 1
        }
      }

      guard chunkProcessed > 0 || chunkDeleted > 0 else { continue }
      guard commitChunk() else {
        // 本批已回滚；只返回此前确实提交成功的批次数据。
        return PhraseExtractionResult(
          processedPhraseCount: processedPhraseCount,
          extractedWordCount: extractedKeys.count,
          matchedWordCount: matchedKeys.count,
          deletedOriginalCount: deletedOriginalCount,
          firstExtractedVocabularyId: firstExtractedId
        )
      }
      processedPhraseCount += chunkProcessed
      extractedKeys.formUnion(chunkExtractedKeys)
      matchedKeys.formUnion(chunkMatchedKeys)
      deletedOriginalCount += chunkDeleted
      if firstExtractedId == nil { firstExtractedId = chunkFirstID }
      enrichmentIDs.append(contentsOf: chunkEnrichmentIDs)
    }

    // 只对成功提交、当前仍存在的词条触发 AI 增强，避免为已回滚的数据发请求。
    for id in enrichmentIDs {
      guard let vocab = reFetchVocabulary(id: id) else { continue }
      onAutoAIEnrichmentNeeded?(vocab)
    }

    return PhraseExtractionResult(
      processedPhraseCount: processedPhraseCount,
      extractedWordCount: extractedKeys.count,
      matchedWordCount: matchedKeys.count,
      deletedOriginalCount: deletedOriginalCount,
      firstExtractedVocabularyId: firstExtractedId
    )
  }

  func mergeVocabulary(source: Vocabulary, into target: Vocabulary, matchResult: LexiconMatchResult? = nil) {
    target.encounterCount += source.encounterCount
    target.updatedAt = max(target.updatedAt, source.updatedAt)

    if let srcNote = source.customNote?.trimmingCharacters(in: .whitespacesAndNewlines), !srcNote.isEmpty {
      if let dstNote = target.customNote?.trimmingCharacters(in: .whitespacesAndNewlines), !dstNote.isEmpty {
        if !dstNote.contains(srcNote) {
          target.customNote = "\(dstNote)\n\(srcNote)"
        }
      } else {
        target.customNote = srcNote
      }
    }

    if let reviewedAt = source.lastReviewAt, target.lastReviewAt.map({ reviewedAt > $0 }) ?? true {
      target.resolvedFSRSState = source.resolvedFSRSState
      target.stability = source.stability
      target.difficulty = source.difficulty
      target.elapsedDays = source.elapsedDays
      target.scheduledDays = source.scheduledDays
      target.reps = source.reps
      target.lapses = source.lapses
      target.lastReviewAt = reviewedAt
      target.dueAt = source.dueAt
    }

    var captureIDsBySentence: [String: UUID] = [:]
    for capture in target.captures {
      if let sentence = capture.contextSentence?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
         !sentence.isEmpty {
        captureIDsBySentence[sentence] = capture.id
      }
    }

    var replacementCaptureIDs: [UUID: UUID] = [:]
    for capture in source.captures {
      if let sentence = capture.contextSentence?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
         !sentence.isEmpty {
        if let existingID = captureIDsBySentence[sentence] {
          replacementCaptureIDs[capture.id] = existingID
          context.delete(capture)
          continue
        }
        captureIDsBySentence[sentence] = capture.id
      }
      capture.vocabulary = target
      target.captures.append(capture)
      if target.primaryCaptureId == nil && capture.contextSentence != nil {
        target.primaryCaptureId = capture.id
      }
    }
    source.captures.removeAll()

    for log in source.reviewLogs {
      if let captureID = log.contextCaptureId, let replacementID = replacementCaptureIDs[captureID] {
        log.contextCaptureId = replacementID
      }
      log.vocabulary = target
      target.reviewLogs.append(log)
    }
    source.reviewLogs.removeAll()

    if target.resolvedMatchStatus == .unmatched, let matchResult {
      applyLexiconMatch(matchResult, to: target, status: .matched)
    }

    context.delete(source)
  }

  func addContextSentence(_ sentence: String, to vocabulary: Vocabulary) {
    let trimmed = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return }
    let capture = Capture(
      surfaceForm: vocabulary.displayWord,
      rawText: vocabulary.displayWord,
      contextSentence: trimmed,
      contextStatus: .manualAdded,
      captureMode: .manualInput,
      sourceAppName: NSLocalizedString("Fill In Manually", comment: ""),
      capturedAt: .now,
      vocabulary: vocabulary
    )
    context.insert(capture)
    vocabulary.captures.append(capture)
    vocabulary.primaryCaptureId = capture.id
    vocabulary.updatedAt = .now
    _ = save()
  }

  /// 更新可编辑字段；nil 表示保持原值，`clear*` 用于显式清空可选字段。
  @discardableResult
  func updateVocabulary(
    _ vocabulary: Vocabulary,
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
  ) -> Bool {
    var changed = false
    if let displayWord {
      let trimmed = displayWord.trimmingCharacters(in: .whitespacesAndNewlines)
      if !trimmed.isEmpty, trimmed != vocabulary.displayWord {
        vocabulary.displayWord = trimmed
        changed = true
      }
    }
    if let phonetic {
      vocabulary.phonetic = phonetic
      changed = true
    } else if clearPhonetic {
      vocabulary.phonetic = nil
      changed = true
    }
    if let partOfSpeech {
      vocabulary.partOfSpeech = partOfSpeech
      changed = true
    } else if clearPartOfSpeech {
      vocabulary.partOfSpeech = nil
      changed = true
    }
    if let meaning {
      vocabulary.meaning = meaning
      changed = true
    } else if clearMeaning {
      vocabulary.meaning = nil
      changed = true
    }
    if let customNote {
      let trimmed = customNote.trimmingCharacters(in: .whitespacesAndNewlines)
      vocabulary.customNote = trimmed.isEmpty ? nil : trimmed
      changed = true
    } else if clearNote {
      vocabulary.customNote = nil
      changed = true
    }
    if let lexiconTags {
      let normalized = lexiconTags.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
      if normalized != vocabulary.lexiconTags {
        vocabulary.lexiconTags = normalized
        changed = true
      }
    }
    if let appendContextSentence {
      let trimmed = appendContextSentence.trimmingCharacters(in: .whitespacesAndNewlines)
      if !trimmed.isEmpty {
        let duplicate = vocabulary.captures.contains {
          $0.contextSentence?.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare(trimmed) == .orderedSame
        }
        if !duplicate {
          let capture = Capture(
            surfaceForm: vocabulary.displayWord,
            rawText: vocabulary.displayWord,
            contextSentence: trimmed,
            contextStatus: .manualAdded,
            captureMode: .manualInput,
            sourceAppName: NSLocalizedString("Fill In Manually", comment: ""),
            capturedAt: .now,
            vocabulary: vocabulary
          )
          context.insert(capture)
          vocabulary.captures.append(capture)
          if vocabulary.primaryCaptureId == nil {
            vocabulary.primaryCaptureId = capture.id
          }
          changed = true
        }
      }
    }
    guard changed else { return true }
    vocabulary.updatedAt = .now
    let saved = save()
    if !saved { context.rollback() }
    return saved
  }

  func deleteVocabulary(_ vocabulary: Vocabulary, deferSave: Bool = false) {
    context.delete(vocabulary)
    if !deferSave { _ = save() }
  }

  func deleteCapture(_ capture: Capture, from vocabulary: Vocabulary) {
    let removedId = capture.id
    vocabulary.captures.removeAll { $0.id == removedId }
    context.delete(capture)

    if vocabulary.primaryCaptureId == removedId {
      let fallback = vocabulary.captures
        .filter { !($0.contextSentence?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) }
        .sorted { $0.capturedAt > $1.capturedAt }
        .first
      vocabulary.primaryCaptureId = fallback?.id
    }

    vocabulary.updatedAt = .now
    _ = save()
  }

  private func applyLexiconMatch(_ result: LexiconMatchResult, to vocabulary: Vocabulary, status: MatchStatus) {
    vocabulary.phonetic = result.entry.phonetic ?? vocabulary.phonetic
    vocabulary.partOfSpeech = result.entry.pos ?? vocabulary.partOfSpeech
    vocabulary.meaning = result.entry.meaning ?? vocabulary.meaning
    vocabulary.lexiconTags = result.entry.tags
    vocabulary.matchedLexiconName = result.sourceName
    vocabulary.resolvedMatchStatus = status
    vocabulary.updatedAt = .now
  }
}
