import Foundation
import SwiftData

public enum RiCAccess: Sendable {
  case readOnly
  case readWrite
}

public enum RiCStoreRequirement: Sendable {
  case learning
  case lexicon
  case both
}

/// Shared facade over RiC's existing SwiftData / SQLite business layer.
///
/// The CLI talks only to this facade. It never edits SQLite tables directly except for
/// read-only preflight validation and verified backups, and it reuses the same repositories
/// (dedupe, lexicon matching, FSRS scheduling, statistics) that the app uses.
@MainActor
public final class RiCDatabase {
  public let dataDirectory: URL
  public let learningDatabaseURL: URL
  public let lexiconDatabaseURL: URL
  public let access: RiCAccess
  public let preferences: RiCPreferences

  private let container: ModelContainer?
  private let context: ModelContext?
  private let lexiconStore: LexiconStore?
  private let lexiconSourceRepository: LexiconSourceRepository?
  private let vocabularyRepository: VocabularyRepository?
  private let reviewService: ReviewService?
  private var lastSaveError: Error?
  private var didReconcile = false

  public init(
    dataDirectory: URL,
    access: RiCAccess,
    stores: RiCStoreRequirement = .both,
    preferences: RiCPreferences? = nil
  ) throws {
    self.dataDirectory = dataDirectory
    self.learningDatabaseURL = dataDirectory.appending(path: "Learning.sqlite")
    self.lexiconDatabaseURL = dataDirectory.appending(path: "Lexicon.sqlite")
    self.access = access
    self.preferences = preferences ?? RiCPreferences.load()

    let needsLearning = stores == .learning || stores == .both
    let needsLexicon = stores == .lexicon || stores == .both

    if needsLearning {
      try RiCDatabaseValidator.validateLearningDatabase(at: learningDatabaseURL)
    }
    if needsLexicon {
      try RiCDatabaseValidator.validateLexiconDatabase(at: lexiconDatabaseURL)
    }

    var openedContainer: ModelContainer?
    var openedContext: ModelContext?
    if needsLearning {
      let schema = Schema(LearningSchemaV1.models)
      let configuration = ModelConfiguration(
        "RiC",
        schema: schema,
        url: learningDatabaseURL,
        allowsSave: access == .readWrite,
        cloudKitDatabase: .none
      )
      do {
        let container = try ModelContainer(
          for: schema,
          migrationPlan: LearningMigrationPlan.self,
          configurations: [configuration]
        )
        openedContainer = container
        openedContext = container.mainContext
      } catch {
        throw RiCDataError.corruptDatabase(
          path: learningDatabaseURL.path,
          detail: "SwiftData could not open the validated store: \(error.localizedDescription)"
        )
      }
    }

    var openedLexicon: LexiconStore?
    if needsLexicon {
      do {
        if access == .readOnly {
          openedLexicon = try LexiconStore(readOnlyDatabaseURL: lexiconDatabaseURL)
        } else {
          openedLexicon = try LexiconStore(databaseURL: lexiconDatabaseURL)
        }
      } catch {
        throw RiCDataError.corruptDatabase(
          path: lexiconDatabaseURL.path,
          detail: "Lexicon store could not open: \(error.localizedDescription)"
        )
      }
    }

    self.container = openedContainer
    self.context = openedContext
    self.lexiconStore = openedLexicon

    if let openedContext, let openedLexicon {
      var saveBox: (() -> Bool)?
      var saveSilentlyBox: (() -> Void)?
      let lexRepo = LexiconSourceRepository(
        context: openedContext,
        lexiconStore: openedLexicon,
        save: { saveBox?() ?? false },
        saveSilently: { saveSilentlyBox?() }
      )
      let prefs = self.preferences
      let vocabRepo = VocabularyRepository(
        context: openedContext,
        lexiconStore: openedLexicon,
        enabledLexiconDescriptorsProvider: { lexRepo.enabledLexiconDescriptors() },
        save: { saveBox?() ?? false },
        filterCodeTokensProvider: { prefs.filterCodeTokens },
        capturePolicyProvider: { prefs.capturePolicyMode }
      )
      let reviewService = ReviewService(
        context: openedContext,
        save: { saveBox?() ?? false },
        onReviewDurationCredited: { _ in },
        reviewIntensityProvider: { prefs.reviewIntensity },
        sourceCapturedEnabledProvider: { prefs.learningSourceCapturedEnabled },
        sourceWordbookEnabledProvider: { prefs.learningSourceWordbookEnabled },
        sourceManualEnabledProvider: { prefs.learningSourceManualEnabled }
      )
      self.lexiconSourceRepository = lexRepo
      self.vocabularyRepository = vocabRepo
      self.reviewService = reviewService
      saveBox = { [weak self] in self?.saveContext() ?? false }
      saveSilentlyBox = { [weak self] in _ = self?.saveContext() }
    } else {
      self.lexiconSourceRepository = nil
      self.vocabularyRepository = nil
      self.reviewService = nil
    }
  }

  // MARK: - Store lifecycle

  public static func initialize(dataDirectory: URL) throws -> RiCInitResult {
    let fm = FileManager.default
    try fm.createDirectory(at: dataDirectory, withIntermediateDirectories: true)
    let learningURL = dataDirectory.appending(path: "Learning.sqlite")
    let lexiconURL = dataDirectory.appending(path: "Lexicon.sqlite")

    let learningExists = fm.fileExists(atPath: learningURL.path)
    let lexiconExists = fm.fileExists(atPath: lexiconURL.path)

    // Validate every existing store before creating anything, so a broken
    // existing store can never trigger creation of its counterpart.
    if learningExists {
      try RiCDatabaseValidator.validateLearningDatabase(at: learningURL)
    }
    if lexiconExists {
      try RiCDatabaseValidator.validateLexiconDatabase(at: lexiconURL)
    }

    var createdLearning = false
    var createdLexicon = false

    func removeNewStore(_ url: URL) {
      for suffix in ["", "-wal", "-shm"] {
        try? fm.removeItem(atPath: url.path + suffix)
      }
    }

    if !learningExists {
      let schema = Schema(LearningSchemaV1.models)
      let configuration = ModelConfiguration(
        "RiC",
        schema: schema,
        url: learningURL,
        allowsSave: true,
        cloudKitDatabase: .none
      )
      do {
        let container = try ModelContainer(
          for: schema,
          migrationPlan: LearningMigrationPlan.self,
          configurations: [configuration]
        )
        let context = container.mainContext
        context.processPendingChanges()
        try context.save()
      } catch {
        removeNewStore(learningURL)
        throw RiCDataError.writeFailed("Could not create Learning.sqlite: \(error.localizedDescription)")
      }
      createdLearning = true
    }

    if !lexiconExists {
      do {
        _ = try LexiconStore(databaseURL: lexiconURL)
      } catch {
        if createdLearning { removeNewStore(learningURL) }
        removeNewStore(lexiconURL)
        throw RiCDataError.writeFailed("Could not create Lexicon.sqlite: \(error.localizedDescription)")
      }
      createdLexicon = true
    }

    let inspection = RiCStoreInspector.inspect(dataDirectory: dataDirectory)
    return RiCInitResult(
      dataDirectory: dataDirectory.path,
      createdLearningDatabase: createdLearning,
      createdLexiconDatabase: createdLexicon,
      inspection: inspection
    )
  }

  private func requireWritable() throws {
    guard access == .readWrite else { throw RiCDataError.readOnlySession }
  }

  private func requireLearning() throws -> (ModelContext, VocabularyRepository, ReviewService, LexiconSourceRepository) {
    guard let context, let vocabularyRepository, let reviewService, let lexiconSourceRepository else {
      throw RiCDataError.invalidArgument("This command requires the Learning database.")
    }
    return (context, vocabularyRepository, reviewService, lexiconSourceRepository)
  }

  private func requireLexicon() throws -> (LexiconStore, LexiconSourceRepository) {
    guard let lexiconStore, let lexiconSourceRepository else {
      throw RiCDataError.invalidArgument("This command requires the Lexicon database.")
    }
    return (lexiconStore, lexiconSourceRepository)
  }

  @discardableResult
  private func saveContext() -> Bool {
    guard access == .readWrite, let context else {
      lastSaveError = RiCDataError.readOnlySession
      return false
    }
    context.processPendingChanges()
    do {
      try context.save()
      lastSaveError = nil
      return true
    } catch {
      lastSaveError = error
      context.rollback()
      return false
    }
  }

  private func writeFailure(_ fallback: String) -> RiCDataError {
    if let lastSaveError {
      return .writeFailed("\(fallback): \(lastSaveError.localizedDescription)")
    }
    return .writeFailed(fallback)
  }

  /// Reconciles interrupted lexicon generations and settles any in-flight state before a write command.
  public func prepareForWrite() async throws {
    try requireWritable()
    guard !didReconcile else { return }
    didReconcile = true
    if let lexiconSourceRepository {
      await lexiconSourceRepository.reconcilePendingLexiconOperations()
    }
  }

  // MARK: - DTO mapping helpers

  private func fsrsStateName(_ state: FSRSState) -> String {
    switch state {
    case .new: return "new"
    case .learning: return "learning"
    case .review: return "review"
    case .relearning: return "relearning"
    }
  }

  private func ratingName(_ rating: FSRSRating) -> String {
    switch rating {
    case .again: return "again"
    case .hard: return "hard"
    case .good: return "good"
    case .easy: return "easy"
    }
  }

  private func sourceDTO(_ source: LexiconSource) -> LexiconSourceDTO {
    let builtin = BuiltinLexiconCatalog.info(for: source.id)
    return LexiconSourceDTO(
      id: source.id.uuidString,
      name: source.name,
      format: source.format,
      priority: source.priority,
      isEnabled: source.isEnabled,
      entryCount: source.entryCount,
      importedAt: source.importedAt,
      isBuiltin: builtin != nil,
      slug: builtin?.slug,
      builtinTag: builtin?.tag
    )
  }

  private func entryDTO(_ entry: LexiconEntry, sourceNames: [UUID: String], strategy: String? = nil) -> LexiconEntryDTO {
    LexiconEntryDTO(
      id: entry.id,
      sourceId: entry.sourceId.uuidString,
      sourceName: sourceNames[entry.sourceId],
      word: entry.word,
      normalizedWord: entry.normalizedWord,
      lemma: entry.lemma,
      phonetic: entry.phonetic,
      pos: entry.pos,
      meaning: entry.meaning,
      tags: entry.tags,
      example: entry.example,
      matchedStrategy: strategy
    )
  }

  private func captureDTO(_ capture: Capture, vocabulary: Vocabulary) -> CaptureDTO {
    CaptureDTO(
      id: capture.id.uuidString,
      surfaceForm: capture.surfaceForm,
      rawText: capture.rawText,
      contextSentence: capture.contextSentence,
      contextStatus: capture.contextStatus,
      captureMode: capture.captureMode,
      sourceAppBundleId: capture.sourceAppBundleId,
      sourceAppName: capture.sourceAppName,
      sourceWindowTitle: capture.sourceWindowTitle,
      capturedAt: capture.capturedAt,
      isPrimary: vocabulary.primaryCaptureId == capture.id
    )
  }

  private func reviewLogDTO(_ log: ReviewLog, word: String?) -> ReviewLogDTO {
    ReviewLogDTO(
      id: log.id.uuidString,
      vocabularyId: log.vocabulary?.id.uuidString,
      word: word ?? log.vocabulary?.displayWord,
      reviewedAt: log.reviewedAt,
      rating: ratingName(log.resolvedRating),
      ratingValue: log.rating,
      reviewMode: log.reviewMode,
      contextCaptureId: log.contextCaptureId?.uuidString,
      stabilityBefore: log.stabilityBefore,
      stabilityAfter: log.stabilityAfter,
      difficultyBefore: log.difficultyBefore,
      difficultyAfter: log.difficultyAfter,
      scheduledDays: log.scheduledDays,
      durationMs: log.durationMs
    )
  }

  private func vocabularyDTO(
    _ vocab: Vocabulary,
    includeCaptures: Bool = false,
    includeReviewLogs: Bool = false
  ) -> VocabularyDTO {
    let primary = vocab.primaryCapture
    let captures: [CaptureDTO]? = includeCaptures
      ? vocab.captures.sorted { $0.capturedAt > $1.capturedAt }.map { captureDTO($0, vocabulary: vocab) }
      : nil
    let logs: [ReviewLogDTO]? = includeReviewLogs
      ? vocab.reviewLogs.sorted { $0.reviewedAt > $1.reviewedAt }.map { reviewLogDTO($0, word: vocab.displayWord) }
      : nil
    return VocabularyDTO(
      id: vocab.id.uuidString,
      word: vocab.word,
      displayWord: vocab.displayWord,
      phonetic: vocab.phonetic,
      partOfSpeech: vocab.partOfSpeech,
      meaning: vocab.meaning,
      customNote: vocab.customNote,
      lexiconTags: vocab.lexiconTags,
      matchStatus: vocab.matchStatus,
      matchedLexiconName: vocab.matchedLexiconName,
      encounterCount: vocab.encounterCount,
      createdAt: vocab.createdAt,
      updatedAt: vocab.updatedAt,
      fsrsState: fsrsStateName(vocab.resolvedFSRSState),
      isMastered: vocab.isMastered,
      stability: vocab.stability,
      difficulty: vocab.difficulty,
      elapsedDays: vocab.elapsedDays,
      scheduledDays: vocab.scheduledDays,
      reps: vocab.reps,
      lapses: vocab.lapses,
      lastReviewAt: vocab.lastReviewAt,
      dueAt: vocab.dueAt,
      primaryCaptureId: vocab.primaryCaptureId?.uuidString,
      primaryContextSentence: primary?.contextSentence,
      primarySourceAppName: primary?.sourceAppName,
      captures: captures,
      reviewLogs: logs
    )
  }

  private func resolveVocabulary(_ reference: String) throws -> Vocabulary {
    let (context, vocabularyRepository, _, _) = try requireLearning()
    let trimmed = reference.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { throw RiCDataError.invalidArgument("Vocabulary reference is empty.") }
    if let uuid = UUID(uuidString: trimmed) {
      var descriptor = FetchDescriptor<Vocabulary>(predicate: #Predicate { $0.id == uuid })
      descriptor.fetchLimit = 1
      if let found = try context.fetch(descriptor).first { return found }
    }
    let key = LexiconImporter.normalizeKey(trimmed)
    if !key.isEmpty, let found = vocabularyRepository.findVocabulary(byKey: key) { return found }
    let all = try context.fetch(FetchDescriptor<Vocabulary>())
    if let found = all.first(where: {
      $0.displayWord.caseInsensitiveCompare(trimmed) == .orderedSame
        || $0.word.caseInsensitiveCompare(trimmed) == .orderedSame
    }) {
      return found
    }
    throw RiCDataError.notFound(kind: "vocabulary", reference: reference)
  }

  private func findVocabularyIfPresent(_ reference: String) throws -> Vocabulary? {
    do {
      return try resolveVocabulary(reference)
    } catch RiCDataError.notFound {
      return nil
    }
  }

  private func resolveLexiconSource(_ reference: String) throws -> LexiconSource {
    let (_, lexiconSourceRepository) = try requireLexicon()
    let sources = lexiconSourceRepository.fetchLexiconSources()
    let trimmed = reference.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { throw RiCDataError.invalidArgument("Lexicon source reference is empty.") }
    if let uuid = UUID(uuidString: trimmed), let found = sources.first(where: { $0.id == uuid }) {
      return found
    }
    if let found = sources.first(where: { $0.name.caseInsensitiveCompare(trimmed) == .orderedSame }) {
      return found
    }
    if let builtin = BuiltinLexiconCatalog.all.first(where: {
      $0.slug.caseInsensitiveCompare(trimmed) == .orderedSame
        || $0.tag.caseInsensitiveCompare(trimmed) == .orderedSame
        || $0.id.uuidString.caseInsensitiveCompare(trimmed) == .orderedSame
    }), let found = sources.first(where: { $0.id == builtin.id }) {
      return found
    }
    throw RiCDataError.notFound(kind: "lexicon source", reference: reference)
  }

  // MARK: - Lexicon

  public func listLexiconSources() throws -> [LexiconSourceDTO] {
    let (_, repository) = try requireLexicon()
    return repository.fetchLexiconSources().map(sourceDTO)
  }

  public func listBuiltinLexicons() throws -> [BuiltinLexiconDTO] {
    let (_, repository) = try requireLexicon()
    let installed = Dictionary(uniqueKeysWithValues: repository.fetchLexiconSources().map { ($0.id, $0) })
    return BuiltinLexiconCatalog.all.map { info in
      let source = installed[info.id]
      return BuiltinLexiconDTO(
        id: info.id.uuidString,
        slug: info.slug,
        tag: info.tag,
        name: info.name,
        shortBadge: info.shortBadge,
        approximateWordCount: info.approximateWordCount,
        licenseNote: info.licenseNote,
        installed: source != nil,
        enabled: source?.isEnabled ?? false,
        importedAt: source?.importedAt
      )
    }
  }

  public func lookupLexicon(query: String, suggestionLimit: Int = 8) async throws -> LexiconLookupDTO {
    let (store, repository) = try requireLexicon()
    let sources = repository.fetchLexiconSources()
    let descriptors = sources.map {
      LexiconSourceDescriptor(id: $0.id, name: $0.name, priority: $0.priority, isEnabled: $0.isEnabled)
    }
    let sourceNames = Dictionary(uniqueKeysWithValues: sources.map { ($0.id, $0.name) })
    let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { throw RiCDataError.invalidArgument("Lookup query is empty.") }
    let matcher = LexiconMatcher(store: store)
    let matched = try await matcher.match(surfaceForm: trimmed, sources: descriptors)
    var suggestions: [LexiconEntryDTO] = []
    if suggestionLimit > 0 {
      let searchResults = try await matcher.search(query: trimmed, sources: descriptors, limit: suggestionLimit + 1)
      suggestions = searchResults.compactMap { item in
        if let matched, item.entry.id == matched.entry.id { return nil }
        return entryDTO(item.entry, sourceNames: sourceNames)
      }
      if suggestions.count > suggestionLimit { suggestions = Array(suggestions.prefix(suggestionLimit)) }
    }
    return LexiconLookupDTO(
      query: query,
      normalizedQuery: LexiconImporter.normalizeKey(trimmed),
      matched: matched.map { entryDTO($0.entry, sourceNames: sourceNames, strategy: $0.strategy.rawValue) },
      matchStrategy: matched?.strategy.rawValue,
      sourceName: matched?.sourceName,
      suggestions: suggestions
    )
  }

  public func searchLexicon(
    query: String,
    includeDisabled: Bool = false,
    limit: Int = 20,
    offset: Int = 0
  ) async throws -> LexiconSearchResultDTO {
    let (store, repository) = try requireLexicon()
    let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { throw RiCDataError.invalidArgument("Search query is empty.") }
    let safeLimit = min(max(limit, 1), 200)
    let safeOffset = max(offset, 0)
    let sources = repository.fetchLexiconSources()
    let usable = includeDisabled ? sources : sources.filter(\.isEnabled)
    let sourceIds = usable.map(\.id)
    let sourceNames = Dictionary(uniqueKeysWithValues: sources.map { ($0.id, $0.name) })
    guard !sourceIds.isEmpty else {
      return LexiconSearchResultDTO(
        query: query, sourceId: nil, sourceName: nil, total: 0,
        offset: safeOffset, limit: safeLimit, count: 0, hasMore: false, entries: []
      )
    }
    let raw = try await store.search(
      prefixOrExact: trimmed,
      enabledSourceIds: sourceIds,
      limit: safeLimit + 1,
      offset: safeOffset
    )
    let hasMore = raw.count > safeLimit
    let entries = raw.prefix(safeLimit).map { entryDTO($0, sourceNames: sourceNames) }
    let total = hasMore ? nil : try await store.searchCount(
      prefixOrExact: trimmed,
      enabledSourceIds: sourceIds
    )
    return LexiconSearchResultDTO(
      query: query,
      sourceId: nil,
      sourceName: nil,
      total: total,
      offset: safeOffset,
      limit: safeLimit,
      count: entries.count,
      hasMore: hasMore,
      entries: entries
    )
  }

  public func lexiconEntries(
    sourceReference: String,
    limit: Int = 50,
    offset: Int = 0
  ) async throws -> LexiconSearchResultDTO {
    let (store, _) = try requireLexicon()
    let source = try resolveLexiconSource(sourceReference)
    let safeLimit = min(max(limit, 1), 500)
    let safeOffset = max(offset, 0)
    let total = try await store.entryCount(forSourceId: source.id)
    let page = try await store.fetchEntriesPage(forSourceId: source.id, offset: safeOffset, limit: safeLimit)
    let sourceNames = [source.id: source.name]
    let entries = page.map { entryDTO($0, sourceNames: sourceNames) }
    return LexiconSearchResultDTO(
      query: source.name,
      sourceId: source.id.uuidString,
      sourceName: source.name,
      total: total,
      offset: safeOffset,
      limit: safeLimit,
      count: entries.count,
      hasMore: safeOffset + entries.count < total,
      entries: entries
    )
  }

  public func setLexiconSourceEnabled(
    reference: String,
    enabled: Bool,
    dryRun: Bool = false
  ) throws -> LexiconSourceMutationDTO {
    if !dryRun { try requireWritable() }
    let source = try resolveLexiconSource(reference)
    let wouldChange = source.isEnabled != enabled
    if !dryRun, wouldChange {
      source.isEnabled = enabled
      guard saveContext() else { throw writeFailure("Could not update lexicon source") }
    }
    return LexiconSourceMutationDTO(
      source: sourceDTO(source),
      changed: wouldChange,
      action: dryRun ? (wouldChange ? "wouldUpdate" : "unchanged") : (wouldChange ? "updated" : "unchanged")
    )
  }

  public func moveLexiconSourcePriority(
    reference: String,
    delta: Int,
    dryRun: Bool = false
  ) throws -> LexiconSourceMutationDTO {
    if !dryRun { try requireWritable() }
    let (_, repository) = try requireLexicon()
    let source = try resolveLexiconSource(reference)
    let sources = repository.fetchLexiconSources()
    let currentIndex = sources.firstIndex(where: { $0.id == source.id }) ?? 0
    let targetIndex = currentIndex + delta
    let canMove = delta != 0 && targetIndex >= 0 && targetIndex < sources.count
    if dryRun {
      return LexiconSourceMutationDTO(
        source: sourceDTO(source),
        changed: canMove,
        action: canMove ? "wouldMove" : "unchanged"
      )
    }
    if canMove {
      repository.moveLexiconPriority(source, delta: delta)
      if let lastSaveError { throw writeFailure("Could not reorder lexicon sources: \(lastSaveError.localizedDescription)") }
    }
    return LexiconSourceMutationDTO(
      source: sourceDTO(source),
      changed: canMove,
      action: canMove ? "moved" : "unchanged"
    )
  }

  public func deleteLexiconSource(reference: String, dryRun: Bool = false) async throws -> LexiconSourceMutationDTO {
    let source = try resolveLexiconSource(reference)
    let dto = sourceDTO(source)
    if dryRun {
      return LexiconSourceMutationDTO(source: dto, changed: true, action: "wouldDelete")
    }
    try requireWritable()
    try await prepareForWrite()
    let (_, repository) = try requireLexicon()
    do {
      try await repository.deleteLexiconSource(source)
    } catch {
      throw RiCDataError.writeFailed("Could not delete lexicon source: \(error.localizedDescription)")
    }
    if lastSaveError != nil { throw writeFailure("Could not delete lexicon source") }
    return LexiconSourceMutationDTO(source: dto, changed: true, action: "deleted")
  }

  public func installBuiltinLexicon(
    reference: String,
    bundle: Bundle,
    forceReindex: Bool = false,
    dryRun: Bool = false
  ) async throws -> LexiconImportResultDTO {
    let (_, repository) = try requireLexicon()
    let trimmed = reference.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let info = BuiltinLexiconCatalog.all.first(where: {
      $0.slug.caseInsensitiveCompare(trimmed) == .orderedSame
        || $0.tag.caseInsensitiveCompare(trimmed) == .orderedSame
        || $0.id.uuidString.caseInsensitiveCompare(trimmed) == .orderedSame
    }) else {
      throw RiCDataError.notFound(kind: "built-in lexicon", reference: reference)
    }
    let existing = repository.installedBuiltinLexiconSource(info)
    if dryRun {
      let sources = repository.fetchLexiconSources()
      let nextPriority = (sources.map(\.priority).max() ?? -1) + 1
      let dto: LexiconSourceDTO
      if let existing {
        dto = sourceDTO(existing)
      } else {
        dto = LexiconSourceDTO(
          id: info.id.uuidString, name: info.name, format: LexiconFormat.ecdictCSV.rawValue,
          priority: nextPriority, isEnabled: true, entryCount: 0, importedAt: .now,
          isBuiltin: true, slug: info.slug, builtinTag: info.tag
        )
      }
      return LexiconImportResultDTO(
        source: dto, importedCount: 0, skippedCount: 0,
        detectedFormat: LexiconFormat.ecdictCSV.rawValue, rematchedCount: 0
      )
    }
    try requireWritable()
    try await prepareForWrite()
    do {
      let result = try await repository.enableBuiltinLexicon(
        info,
        in: bundle,
        forceReindex: forceReindex,
        rematchUnmatched: { [weak self] in
          guard let self, let vocab = self.vocabularyRepository else { return 0 }
          return await vocab.rematchAllUnmatchedVocabularies()
        }
      )
      let source = repository.installedBuiltinLexiconSource(info)
      let dto = source.map(sourceDTO) ?? LexiconSourceDTO(
        id: info.id.uuidString, name: info.name, format: LexiconFormat.ecdictCSV.rawValue,
        priority: 0, isEnabled: true, entryCount: result.importedCount, importedAt: .now,
        isBuiltin: true, slug: info.slug, builtinTag: info.tag
      )
      return LexiconImportResultDTO(
        source: dto,
        importedCount: result.importedCount,
        skippedCount: 0,
        detectedFormat: LexiconFormat.ecdictCSV.rawValue,
        rematchedCount: result.rematchedCount
      )
    } catch let error as LexiconImportError {
      throw RiCDataError.writeFailed(error.localizedDescription)
    } catch {
      throw RiCDataError.writeFailed("Built-in lexicon install failed: \(error.localizedDescription)")
    }
  }

  public func importLexiconFile(
    url: URL,
    name: String? = nil,
    format: LexiconFormat? = nil,
    dryRun: Bool = false
  ) async throws -> LexiconImportResultDTO {
    let (_, repository) = try requireLexicon()
    let trimmedName = name?.trimmingCharacters(in: .whitespacesAndNewlines)
    let resolvedName: String
    if let trimmedName, !trimmedName.isEmpty {
      resolvedName = trimmedName
    } else {
      resolvedName = url.deletingPathExtension().lastPathComponent
    }
    if dryRun {
      guard FileManager.default.isReadableFile(atPath: url.path) else {
        throw RiCDataError.invalidArgument("Lexicon file is not readable: \(url.path)")
      }
      let detected: LexiconFormat
      if let format {
        detected = format
      } else if let header = try? LexiconImporter.inspectHeaders(at: url) {
        detected = header.isECDICT ? .ecdictCSV : .customCSV
      } else {
        switch url.pathExtension.lowercased() {
        case "json": detected = .json
        case "txt": detected = .txt
        default: detected = .customCSV
        }
      }
      let sources = repository.fetchLexiconSources()
      let nextPriority = (sources.map(\.priority).max() ?? -1) + 1
      let dto = LexiconSourceDTO(
        id: UUID().uuidString, name: resolvedName, format: detected.rawValue,
        priority: nextPriority, isEnabled: true, entryCount: 0, importedAt: .now,
        isBuiltin: false, slug: nil, builtinTag: nil
      )
      return LexiconImportResultDTO(
        source: dto, importedCount: 0, skippedCount: 0,
        detectedFormat: detected.rawValue, rematchedCount: nil
      )
    }
    try requireWritable()
    try await prepareForWrite()
    do {
      let result = try await repository.importLexiconFile(
        at: url,
        name: resolvedName,
        formatOverride: format
      )
      return LexiconImportResultDTO(
        source: sourceDTO(result.source),
        importedCount: result.summary.importedCount,
        skippedCount: result.summary.skippedCount,
        detectedFormat: result.summary.detectedFormat.rawValue,
        rematchedCount: nil
      )
    } catch let error as LexiconImportError {
      throw RiCDataError.writeFailed(error.localizedDescription)
    } catch {
      throw RiCDataError.writeFailed("Lexicon import failed: \(error.localizedDescription)")
    }
  }

  // MARK: - Vocabulary queries

  public func listVocabularies(_ query: RiCVocabularyQuery) throws -> VocabularyListDTO {
    let (context, _, _, _) = try requireLearning()
    let all = try context.fetch(FetchDescriptor<Vocabulary>())
    let search = query.search?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    let tag = query.tag?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    let sourceApp = query.sourceApp?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

    let filtered = all.filter { vocab in
      if let search, !search.isEmpty {
        var haystack = [vocab.word, vocab.displayWord, vocab.meaning ?? "", vocab.customNote ?? "",
                        vocab.matchedLexiconName ?? "", vocab.lexiconTags.joined(separator: " ")]
        if let sentence = vocab.primaryCapture?.contextSentence { haystack.append(sentence) }
        let joined = haystack.joined(separator: "\n").lowercased()
        if !joined.contains(search) { return false }
      }
      if let state = query.state, vocab.resolvedFSRSState != state { return false }
      if let status = query.matchStatus, vocab.resolvedMatchStatus != status { return false }
      if let mastered = query.mastered, vocab.isMastered != mastered { return false }
      if let tag, !tag.isEmpty, !vocab.lexiconTags.contains(where: { $0.lowercased() == tag }) { return false }
      if let sourceApp, !sourceApp.isEmpty {
        let matched = vocab.captures.contains { capture in
          (capture.sourceAppName?.lowercased().contains(sourceApp) ?? false)
            || (capture.sourceAppBundleId?.lowercased().contains(sourceApp) ?? false)
        }
        if !matched { return false }
      }
      if let dueBefore = query.dueBefore, vocab.dueAt > dueBefore { return false }
      if let dueAfter = query.dueAfter, vocab.dueAt < dueAfter { return false }
      if let createdAfter = query.createdAfter, vocab.createdAt < createdAfter { return false }
      if let createdBefore = query.createdBefore, vocab.createdAt > createdBefore { return false }
      if let hasNote = query.hasNote {
        let has = !(vocab.customNote?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        if has != hasNote { return false }
      }
      if let hasContext = query.hasContext {
        let has = !(vocab.primaryCapture?.contextSentence?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        if has != hasContext { return false }
      }
      return true
    }

    let ascending = query.ascending
    func compare<T: Comparable>(_ lhs: T, _ rhs: T) -> Bool {
      ascending ? lhs < rhs : lhs > rhs
    }
    let sorted = filtered.sorted { lhs, rhs in
      let primary: Bool
      switch query.sort {
      case .updatedAt:
        if lhs.updatedAt != rhs.updatedAt { primary = compare(lhs.updatedAt, rhs.updatedAt) }
        else { primary = compare(lhs.createdAt, rhs.createdAt) }
      case .createdAt:
        if lhs.createdAt != rhs.createdAt { primary = compare(lhs.createdAt, rhs.createdAt) }
        else { primary = lhs.id.uuidString < rhs.id.uuidString }
      case .dueAt:
        if lhs.dueAt != rhs.dueAt { primary = compare(lhs.dueAt, rhs.dueAt) }
        else { primary = lhs.id.uuidString < rhs.id.uuidString }
      case .word:
        let order = lhs.displayWord.localizedCaseInsensitiveCompare(rhs.displayWord)
        if order != .orderedSame { primary = ascending ? order == .orderedAscending : order == .orderedDescending }
        else { primary = lhs.id.uuidString < rhs.id.uuidString }
      case .stability:
        if lhs.stability != rhs.stability { primary = compare(lhs.stability, rhs.stability) }
        else { primary = lhs.id.uuidString < rhs.id.uuidString }
      case .reps:
        if lhs.reps != rhs.reps { primary = compare(lhs.reps, rhs.reps) }
        else { primary = lhs.id.uuidString < rhs.id.uuidString }
      }
      if lhs.id == rhs.id { return false }
      return primary
    }

    let safeLimit = min(max(query.limit ?? 50, 1), 500)
    let safeOffset = max(query.offset, 0)
    let page = Array(sorted.dropFirst(safeOffset).prefix(safeLimit))
    let records = page.map {
      vocabularyDTO($0, includeCaptures: query.includeCaptures, includeReviewLogs: query.includeReviewLogs)
    }
    return VocabularyListDTO(
      total: all.count,
      matched: filtered.count,
      offset: safeOffset,
      limit: safeLimit,
      hasMore: safeOffset + records.count < filtered.count,
      records: records
    )
  }

  public func getVocabulary(
    reference: String,
    includeCaptures: Bool = true,
    includeReviewLogs: Bool = true
  ) throws -> VocabularyDTO {
    let vocab = try resolveVocabulary(reference)
    return vocabularyDTO(vocab, includeCaptures: includeCaptures, includeReviewLogs: includeReviewLogs)
  }

  // MARK: - Capture / edit / delete

  public func capture(_ input: RiCCaptureInput, dryRun: Bool = false) async throws -> CaptureResultDTO {
    if !dryRun { try requireWritable() }
    let (_, vocabularyRepository, _, lexiconSourceRepository) = try requireLearning()
    let rawWord = input.word.trimmingCharacters(in: .whitespacesAndNewlines)
    let normalized = LexiconImporter.normalizeKey(rawWord)
    guard !normalized.isEmpty else {
      throw RiCDataError.invalidArgument("Word is empty or has no English letters.")
    }

    let sources = lexiconSourceRepository.enabledLexiconDescriptors()
    var match: LexiconMatchResult?
    if input.autoMatch, !sources.isEmpty, let store = lexiconStore {
      match = try? await LexiconMatcher(store: store).match(
        surfaceForm: rawWord,
        sources: sources
      )
    }
    let canonicalKey = (match?.entry.normalizedWord ?? normalized).lowercased()
    let existing = vocabularyRepository.findVocabulary(byKey: canonicalKey)

    if input.ifAbsent, let existing {
      return CaptureResultDTO(
        action: "exists",
        word: existing.displayWord,
        vocabularyId: existing.id.uuidString,
        matchedLexicon: existing.matchedLexiconName,
        matchStrategy: match?.strategy.rawValue,
        meaning: existing.meaning,
        reason: nil,
        vocabulary: vocabularyDTO(existing)
      )
    }

    let sentence = input.contextSentence?.trimmingCharacters(in: .whitespacesAndNewlines)
    let validSentence = sentence?.isEmpty == false ? sentence : nil
    let meaning = input.meaning?.trimmingCharacters(in: .whitespacesAndNewlines)
    let note = input.note?.trimmingCharacters(in: .whitespacesAndNewlines)

    if dryRun {
      let action: String
      if existing != nil {
        action = "wouldUpdate"
      } else {
        action = "wouldCreate"
      }
      return CaptureResultDTO(
        action: action,
        word: match?.entry.word ?? existing?.displayWord ?? rawWord,
        vocabularyId: existing?.id.uuidString,
        matchedLexicon: match?.sourceName ?? existing?.matchedLexiconName,
        matchStrategy: match?.strategy.rawValue,
        meaning: meaning?.isEmpty == false ? meaning : (match?.entry.meaning ?? existing?.meaning),
        reason: nil,
        vocabulary: existing.map { vocabularyDTO($0) }
      )
    }

    let textKind: CaptureTextKind
    if rawWord.split(whereSeparator: \.isWhitespace).count >= 2 { textKind = .phrase } else { textKind = .word }
    let candidate = FilteredCaptureCandidate(
      surfaceForm: rawWord,
      normalizedWord: normalized,
      lemma: nil,
      inferredPartOfSpeech: nil,
      textKind: textKind,
      contextSentence: validSentence,
      contextStatus: validSentence != nil ? .manualAdded : .wordOnly,
      captureMode: input.captureMode,
      sourceAppBundleId: input.sourceAppBundleId,
      sourceAppName: (input.sourceAppName?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
        ? input.sourceAppName : "RiC CLI",
      sourceWindowTitle: input.sourceWindowTitle,
      capturedAt: input.capturedAt
    )

    let outcome = vocabularyRepository.recordCapturedCandidate(candidate, matchResult: match)
    let action: String
    var reason: String?
    switch outcome {
    case .created:
      action = "created"
    case .appendedContext:
      action = "appendedContext"
    case .deduplicated:
      action = "deduplicated"
    case .queued:
      action = "queued"
    case .skipped(let skipReason):
      action = "skipped"
      reason = skipReason.rawValue
      if skipReason == .persistenceFailed {
        throw writeFailure("Capture could not be saved")
      }
    }

    guard action != "skipped", action != "queued" else {
      return CaptureResultDTO(
        action: action,
        word: rawWord,
        vocabularyId: nil,
        matchedLexicon: nil,
        matchStrategy: match?.strategy.rawValue,
        meaning: nil,
        reason: reason,
        vocabulary: nil
      )
    }

    guard let vocab = vocabularyRepository.findVocabulary(byKey: canonicalKey) else {
      throw writeFailure("Captured vocabulary could not be reloaded")
    }
    if (meaning?.isEmpty == false) || (note?.isEmpty == false) {
      let saved = vocabularyRepository.updateVocabulary(
        vocab,
        meaning: meaning?.isEmpty == false ? meaning : nil,
        customNote: note?.isEmpty == false ? note : nil
      )
      guard saved else { throw writeFailure("Captured vocabulary metadata could not be saved") }
    }
    return CaptureResultDTO(
      action: action,
      word: vocab.displayWord,
      vocabularyId: vocab.id.uuidString,
      matchedLexicon: vocab.matchedLexiconName,
      matchStrategy: match?.strategy.rawValue,
      meaning: vocab.meaning,
      reason: nil,
      vocabulary: vocabularyDTO(vocab)
    )
  }

  public func updateVocabulary(
    reference: String,
    changes: RiCVocabularyChanges,
    dryRun: Bool = false
  ) throws -> VocabularyUpdateResultDTO {
    guard changes.hasChanges else {
      throw RiCDataError.invalidArgument("No changes were provided. Use --meaning, --note, --phonetic, --pos, --tags, --context, --word, or a --clear-* flag.")
    }
    if !dryRun { try requireWritable() }
    let (context, vocabularyRepository, _, _) = try requireLearning()
    let vocab = try resolveVocabulary(reference)
    let before = (
      displayWord: vocab.displayWord,
      phonetic: vocab.phonetic,
      partOfSpeech: vocab.partOfSpeech,
      meaning: vocab.meaning,
      customNote: vocab.customNote,
      tags: vocab.lexiconTags,
      captureCount: vocab.captures.count
    )
    if dryRun {
      return VocabularyUpdateResultDTO(
        action: "wouldUpdate",
        changed: true,
        vocabulary: vocabularyDTO(vocab)
      )
    }
    let saved = vocabularyRepository.updateVocabulary(
      vocab,
      displayWord: changes.displayWord,
      phonetic: changes.phonetic,
      partOfSpeech: changes.partOfSpeech,
      meaning: changes.meaning,
      customNote: changes.customNote,
      lexiconTags: changes.lexiconTags,
      appendContextSentence: changes.appendContextSentence,
      clearPhonetic: changes.clearPhonetic,
      clearPartOfSpeech: changes.clearPartOfSpeech,
      clearMeaning: changes.clearMeaning,
      clearNote: changes.clearNote
    )
    guard saved else { throw writeFailure("Vocabulary update failed") }
    // Re-fetch so callers see the persisted values.
    let updated = (try? resolveVocabulary(reference)) ?? vocab
    let changed = before.displayWord != updated.displayWord
      || before.phonetic != updated.phonetic
      || before.partOfSpeech != updated.partOfSpeech
      || before.meaning != updated.meaning
      || before.customNote != updated.customNote
      || before.tags != updated.lexiconTags
      || before.captureCount != updated.captures.count
    _ = context
    return VocabularyUpdateResultDTO(
      action: changed ? "updated" : "unchanged",
      changed: changed,
      vocabulary: vocabularyDTO(updated)
    )
  }

  public func deleteVocabularies(references: [String], dryRun: Bool = false) throws -> DeleteBatchResultDTO {
    if !dryRun { try requireWritable() }
    let (context, _, _, _) = try requireLearning()
    var seen = Set<String>()
    var seenIDs = Set<UUID>()
    var results: [DeleteItemResultDTO] = []
    var toDelete: [Vocabulary] = []
    var skipped = 0
    for reference in references {
      let key = reference.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
      guard !key.isEmpty else { continue }
      guard seen.insert(key).inserted else { continue }
      if let vocab = try findVocabularyIfPresent(reference) {
        guard seenIDs.insert(vocab.id).inserted else { continue }
        results.append(DeleteItemResultDTO(
          target: "vocabulary",
          id: vocab.id.uuidString,
          word: vocab.displayWord,
          action: dryRun ? "wouldDelete" : "deleted",
          reason: nil
        ))
        if !dryRun { toDelete.append(vocab) }
      } else {
        skipped += 1
        results.append(DeleteItemResultDTO(
          target: "vocabulary",
          id: nil,
          word: reference,
          action: "notFound",
          reason: "Vocabulary not found"
        ))
      }
    }
    if !dryRun, !toDelete.isEmpty {
      for vocab in toDelete { context.delete(vocab) }
      guard saveContext() else { throw writeFailure("Vocabulary deletion failed") }
    }
    return DeleteBatchResultDTO(
      dryRun: dryRun,
      deletedCount: dryRun ? 0 : toDelete.count,
      skippedCount: skipped,
      results: results
    )
  }

  public func rematchUnmatched(dryRun: Bool = false) async throws -> RematchResultDTO {
    if !dryRun { try requireWritable() }
    let (context, vocabularyRepository, _, lexiconSourceRepository) = try requireLearning()
    if dryRun {
      let sources = lexiconSourceRepository.enabledLexiconDescriptors()
      guard !sources.isEmpty, let store = lexiconStore else {
        return RematchResultDTO(dryRun: true, unmatchedChecked: 0, matchedCount: 0, matches: [])
      }
      let unmatched = vocabularyRepository.fetchAllVocabularies().filter { $0.resolvedMatchStatus == .unmatched }
      let matcher = LexiconMatcher(store: store)
      var matches: [RematchMatchDTO] = []
      for vocab in unmatched {
        let sentence = vocab.primaryCapture?.contextSentence
        let surface = vocab.primaryCapture?.surfaceForm ?? vocab.displayWord
        guard let result = try? await matcher.match(
          surfaceForm: surface, lemma: vocab.word, contextSentence: sentence, sources: sources
        ) else { continue }
        matches.append(RematchMatchDTO(
          word: vocab.displayWord,
          targetWord: result.entry.word,
          lexicon: result.sourceName
        ))
      }
      return RematchResultDTO(
        dryRun: true,
        unmatchedChecked: unmatched.count,
        matchedCount: matches.count,
        matches: matches
      )
    }
    let before = (try context.fetch(FetchDescriptor<Vocabulary>())).filter { $0.resolvedMatchStatus == .unmatched }.count
    let matched = await vocabularyRepository.rematchAllUnmatchedVocabularies()
    return RematchResultDTO(
      dryRun: false,
      unmatchedChecked: before,
      matchedCount: matched,
      matches: nil
    )
  }

  public func extractUnmatchedPhrases(
    deleteOriginals: Bool = true,
    dryRun: Bool = false
  ) async throws -> PhraseExtractionResultDTO {
    if !dryRun { try requireWritable() }
    let (_, vocabularyRepository, _, _) = try requireLearning()
    let result = await vocabularyRepository.batchExtractUnmatchedPhrases(
      deleteOriginals: deleteOriginals,
      dryRun: dryRun
    )
    return PhraseExtractionResultDTO(
      dryRun: dryRun,
      processedPhraseCount: result.processedPhraseCount,
      extractedWordCount: result.extractedWordCount,
      matchedWordCount: result.matchedWordCount,
      deletedOriginalCount: result.deletedOriginalCount,
      firstExtractedVocabularyId: result.firstExtractedVocabularyId?.uuidString
    )
  }

  // MARK: - Review

  public func reviewQueue(_ options: RiCReviewQueueOptions) throws -> ReviewQueueDTO {
    let (_, _, reviewService, _) = try requireLearning()
    let newLimit = max(0, options.dailyNewLimit ?? preferences.dailyNewWordLimit)
    let reviewLimit = max(0, options.dailyReviewLimit ?? preferences.dailyReviewLimit)
    let plan = reviewService.dailyReviewPlan(
      dailyNewLimit: newLimit,
      dailyReviewLimit: reviewLimit,
      now: options.now
    )
    let cards: [Vocabulary]
    if let cardLimit = options.cardLimit {
      cards = Array(plan.cards.prefix(max(0, cardLimit)))
    } else {
      cards = plan.cards
    }
    let cardDTOs: [ReviewCardDTO]? = options.includeCards
      ? cards.map { vocab in
        let primary = vocab.primaryCapture
        return ReviewCardDTO(
          id: vocab.id.uuidString,
          word: vocab.word,
          displayWord: vocab.displayWord,
          phonetic: vocab.phonetic,
          meaning: vocab.meaning,
          fsrsState: fsrsStateName(vocab.resolvedFSRSState),
          stability: vocab.stability,
          difficulty: vocab.difficulty,
          reps: vocab.reps,
          lapses: vocab.lapses,
          dueAt: vocab.dueAt,
          lastReviewAt: vocab.lastReviewAt,
          primaryContextSentence: primary?.contextSentence,
          primarySourceAppName: primary?.sourceAppName,
          primaryCaptureId: vocab.primaryCaptureId?.uuidString
        )
      }
      : nil
    return ReviewQueueDTO(
      now: options.now,
      dailyNewLimit: newLimit,
      dailyReviewLimit: reviewLimit,
      usedFirstReviews: plan.usage.firstReviews,
      usedRepeatReviews: plan.usage.repeatReviews,
      remainingNewQuota: max(0, newLimit - plan.usage.firstReviews),
      remainingRepeatQuota: plan.remainingRepeatQuota,
      dueTotal: reviewService.fetchDueVocabularyCount(now: options.now),
      deferredCount: plan.deferredCount,
      cardCount: cards.count,
      nextDueDate: plan.nextDueDate,
      nextRefreshAt: plan.nextRefreshAt,
      cards: cardDTOs
    )
  }

  public func submitReview(_ input: RiCReviewSubmitInput) async throws -> ReviewSubmitResultDTO {
    if !input.dryRun { try requireWritable() }
    let (context, _, reviewService, _) = try requireLearning()
    let vocab = try resolveVocabulary(input.word)
    let before = FSRSCardState(
      state: vocab.resolvedFSRSState,
      stability: vocab.stability,
      difficulty: vocab.difficulty,
      elapsedDays: vocab.elapsedDays,
      scheduledDays: vocab.scheduledDays,
      reps: vocab.reps,
      lapses: vocab.lapses,
      lastReviewAt: vocab.lastReviewAt,
      dueAt: vocab.dueAt
    )
    let scheduler = FSRSScheduler(parameters: FSRSParameters(intensity: preferences.reviewIntensity))
    let preview = scheduler.schedule(card: before, rating: input.rating, at: input.at)
    let contextCaptureId: UUID?
    if let raw = input.contextCaptureId?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
      guard let uuid = UUID(uuidString: raw) else {
        throw RiCDataError.invalidArgument("Invalid context capture id: \(raw)")
      }
      contextCaptureId = uuid
    } else {
      contextCaptureId = nil
    }

    if input.dryRun {
      return ReviewSubmitResultDTO(
        dryRun: true,
        submitted: false,
        word: vocab.displayWord,
        vocabularyId: vocab.id.uuidString,
        rating: ratingName(input.rating),
        reviewMode: input.reviewMode.rawValue,
        reviewedAt: input.at,
        reviewLogId: nil,
        previousState: fsrsStateName(before.state),
        newState: fsrsStateName(preview.card.state),
        stabilityBefore: before.stability,
        stabilityAfter: preview.card.stability,
        difficultyBefore: before.difficulty,
        difficultyAfter: preview.card.difficulty,
        scheduledDays: preview.card.scheduledDays,
        dueAt: preview.card.dueAt,
        intervalDescription: preview.intervalDescription,
        card: nil
      )
    }

    let ok = reviewService.submitReview(
      vocabulary: vocab,
      rating: input.rating,
      reviewMode: input.reviewMode,
      contextCaptureId: contextCaptureId,
      durationMs: max(0, input.durationMs),
      at: input.at
    )
    guard ok else { throw writeFailure("Review submission failed") }

    let targetID = vocab.id
    var descriptor = FetchDescriptor<Vocabulary>(predicate: #Predicate { $0.id == targetID })
    descriptor.fetchLimit = 1
    guard let updated = try context.fetch(descriptor).first else {
      throw writeFailure("Reviewed vocabulary could not be reloaded")
    }
    let log = updated.reviewLogs
      .filter { abs($0.reviewedAt.timeIntervalSince(input.at)) < 0.001 }
      .max(by: { $0.reviewedAt < $1.reviewedAt })
    return ReviewSubmitResultDTO(
      dryRun: false,
      submitted: true,
      word: updated.displayWord,
      vocabularyId: updated.id.uuidString,
      rating: ratingName(input.rating),
      reviewMode: input.reviewMode.rawValue,
      reviewedAt: input.at,
      reviewLogId: log?.id.uuidString,
      previousState: fsrsStateName(before.state),
      newState: fsrsStateName(updated.resolvedFSRSState),
      stabilityBefore: before.stability,
      stabilityAfter: updated.stability,
      difficultyBefore: before.difficulty,
      difficultyAfter: updated.difficulty,
      scheduledDays: updated.scheduledDays,
      dueAt: updated.dueAt,
      intervalDescription: preview.intervalDescription,
      card: vocabularyDTO(updated)
    )
  }

  public func reviewHistory(_ query: RiCReviewHistoryQuery) throws -> ReviewHistoryDTO {
    let (context, _, _, _) = try requireLearning()
    // Push the date bounds into the fetch so date-scoped queries don't materialize
    // every log row. Distant sentinels keep an unbounded query behavior-identical.
    let from = query.from ?? Date.distantPast
    let to = query.to ?? Date.distantFuture
    let predicate = #Predicate<ReviewLog> { log in
      log.reviewedAt >= from && log.reviewedAt <= to
    }
    let descriptor = FetchDescriptor<ReviewLog>(predicate: predicate)
    let candidates = try context.fetch(descriptor)
    let total = try context.fetchCount(FetchDescriptor<ReviewLog>())
    let wordFilter = query.word?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    // `word` traverses a relationship with lowercased()/contains() and `rating` uses
    // resolvedRating's fallback-to-.good semantics, so both stay in Swift to keep
    // results identical (neither is safe to express in a #Predicate).
    let filtered = candidates.filter { log in
      if let wordFilter, !wordFilter.isEmpty {
        let vocab = log.vocabulary
        let matches = (vocab?.word.lowercased().contains(wordFilter) ?? false)
          || (vocab?.displayWord.lowercased().contains(wordFilter) ?? false)
        if !matches { return false }
      }
      if let rating = query.rating, log.resolvedRating != rating { return false }
      return true
    }
    let sorted = filtered.sorted { $0.reviewedAt > $1.reviewedAt }
    let safeLimit = min(max(query.limit, 1), 500)
    let safeOffset = max(query.offset, 0)
    let page = Array(sorted.dropFirst(safeOffset).prefix(safeLimit))
    return ReviewHistoryDTO(
      total: total,
      matched: filtered.count,
      offset: safeOffset,
      limit: safeLimit,
      hasMore: safeOffset + page.count < filtered.count,
      records: page.map { reviewLogDTO($0, word: $0.vocabulary?.displayWord) }
    )
  }

  public func masterySummary(now: Date = .now) throws -> MasterySummaryDTO {
    let (context, _, _, _) = try requireLearning()
    let all = try context.fetch(FetchDescriptor<Vocabulary>())
    let mastered = all.filter(\.isMastered).count
    var byState: [String: Int] = [:]
    var byStatus: [String: Int] = [:]
    for vocab in all {
      byState[fsrsStateName(vocab.resolvedFSRSState), default: 0] += 1
      byStatus[vocab.matchStatus, default: 0] += 1
    }
    let todayStart = Calendar.current.startOfDay(for: now)
    let dueNow = all.filter { $0.dueAt <= now }.count
    let overdue = all.filter { $0.dueAt < todayStart }.count
    return MasterySummaryDTO(
      totalVocabulary: all.count,
      masteredCount: mastered,
      masteryRate: all.isEmpty ? 0 : Double(mastered) / Double(all.count),
      byFSRSState: byState,
      byMatchStatus: byStatus,
      dueNow: dueNow,
      overdue: overdue
    )
  }

  // MARK: - Statistics

  public func statistics(_ options: RiCStatisticsOptions) async throws -> StatsDTO {
    let (context, _, _, _) = try requireLearning()
    let sessions = try context.fetch(FetchDescriptor<StudySession>()).map { $0.toAnalyticsRecord() }
    let statisticsService = StatisticsService(context: context)
    let snapshot = try await statisticsService.computeAnalytics(
      dataVersion: 0,
      sessions: sessions,
      liveFocusIntervals: [],
      trendDays: options.trendDays,
      heatmapSpan: options.heatmapSpan,
      heatmapMetric: options.heatmapMetric,
      now: options.now
    )
    let sourceInsights: SourceAndTagInsights? = options.includeInsights ? snapshot.sourceAndTagInsights : nil
    let trend: [DailyTrendDTO]? = options.includeTrend
      ? snapshot.dailyTrend.map { item in
        DailyTrendDTO(
          date: item.date,
          capturesCount: item.capturesCount,
          newWordsCount: item.newWordsCount,
          reviewsCount: item.reviewsCount,
          studyDurationSeconds: item.studyDurationSeconds,
          cumulativeVocabulary: item.cumulativeVocabulary,
          cumulativeMastered: item.cumulativeMastered
        )
      }
      : nil
    let heatmap: [HeatmapDayDTO]? = options.includeHeatmap
      ? snapshot.heatmapDays.map { day in
        HeatmapDayDTO(
          date: day.date,
          capturesCount: day.capturesCount,
          newWordsCount: day.newWordsCount,
          reviewsCount: day.reviewsCount,
          studyDurationSeconds: day.studyDurationSeconds,
          retentionRate: day.retentionRate,
          intensityLevel: day.intensityLevel
        )
      }
      : nil
    return StatsDTO(
      generatedAt: options.now,
      todayCaptures: snapshot.todayCaptures,
      todayNewWords: snapshot.todayNewWords,
      todayReviews: snapshot.todayReviews,
      dueCount: snapshot.dueCount,
      totalVocabulary: snapshot.totalVocabulary,
      matchedCount: snapshot.matchedCount,
      masteredCount: snapshot.masteredCount,
      matchRate: snapshot.matchRate,
      masteryRate: snapshot.masteryRate,
      streakAndFocus: snapshot.streakAndFocus,
      memoryHealth: snapshot.memoryHealth,
      upcomingDue: snapshot.upcomingDue,
      sourceAndTagInsights: sourceInsights,
      dailyTrend: trend,
      heatmapDays: heatmap
    )
  }

  // MARK: - Export

  public func export(format: RiCExportFormat) throws -> RiCExportPayload {
    let (context, _, _, _) = try requireLearning()
    let vocabularies = try context.fetch(FetchDescriptor<Vocabulary>())
      .sorted { $0.createdAt > $1.createdAt }
    let iso = ISO8601DateFormatter()
    switch format {
    case .ankiTSV:
      let items = vocabularies.map { vocab -> ExportableVocabulary in
        let base = vocab.exportableRecord
        return ExportableVocabulary(
          id: vocab.id, word: base.word, displayWord: base.displayWord, phonetic: base.phonetic,
          partOfSpeech: base.partOfSpeech, meaning: base.meaning, contextSentence: base.contextSentence,
          sourceAppName: base.sourceAppName, lexiconName: base.lexiconName, tags: base.tags,
          fsrsState: base.fsrsState, stability: base.stability, reps: base.reps, lapses: base.lapses,
          dueAt: base.dueAt, createdAt: base.createdAt, mnemonicNote: base.mnemonicNote
        )
      }
      let text = AnkiTSVExporter.export(items)
      return RiCExportPayload(format: format.rawValue, entryCount: items.count, content: Data(text.utf8))
    case .markdown:
      let items = vocabularies.map { vocab -> ExportableVocabulary in
        let base = vocab.exportableRecord
        return ExportableVocabulary(
          id: vocab.id, word: base.word, displayWord: base.displayWord, phonetic: base.phonetic,
          partOfSpeech: base.partOfSpeech, meaning: base.meaning, contextSentence: base.contextSentence,
          sourceAppName: base.sourceAppName, lexiconName: base.lexiconName, tags: base.tags,
          fsrsState: base.fsrsState, stability: base.stability, reps: base.reps, lapses: base.lapses,
          dueAt: base.dueAt, createdAt: base.createdAt, mnemonicNote: base.mnemonicNote
        )
      }
      let text = MarkdownExporter.export(items, grouping: .lexicon)
      return RiCExportPayload(format: format.rawValue, entryCount: items.count, content: Data(text.utf8))
    case .json:
      let sessions = try context.fetch(FetchDescriptor<StudySession>())
      let rows: [[String: Any]] = vocabularies.map { vocab in
        var row: [String: Any] = [
          "id": vocab.id.uuidString,
          "word": vocab.word,
          "displayWord": vocab.displayWord,
          "lexiconTags": vocab.lexiconTags,
          "matchedLexiconName": vocab.matchedLexiconName ?? NSNull(),
          "matchStatus": vocab.matchStatus,
          "encounterCount": vocab.encounterCount,
          "fsrsState": fsrsStateName(vocab.resolvedFSRSState),
          "stability": vocab.stability,
          "difficulty": vocab.difficulty,
          "reps": vocab.reps,
          "lapses": vocab.lapses,
          "dueAt": iso.string(from: vocab.dueAt),
          "createdAt": iso.string(from: vocab.createdAt),
          "updatedAt": iso.string(from: vocab.updatedAt),
          "captures": vocab.captures.map { cap in
            [
              "id": cap.id.uuidString,
              "surfaceForm": cap.surfaceForm,
              "contextSentence": cap.contextSentence ?? NSNull(),
              "sourceAppName": cap.sourceAppName ?? NSNull(),
              "captureMode": cap.captureMode,
              "capturedAt": iso.string(from: cap.capturedAt)
            ] as [String: Any]
          },
          "reviewLogs": vocab.reviewLogs.map { log in
            [
              "id": log.id.uuidString,
              "reviewedAt": iso.string(from: log.reviewedAt),
              "rating": ratingName(log.resolvedRating),
              "reviewMode": log.reviewMode,
              "stabilityBefore": log.stabilityBefore,
              "stabilityAfter": log.stabilityAfter,
              "scheduledDays": log.scheduledDays,
              "durationMs": log.durationMs
            ] as [String: Any]
          }
        ]
        row["phonetic"] = vocab.phonetic ?? NSNull()
        row["partOfSpeech"] = vocab.partOfSpeech ?? NSNull()
        row["meaning"] = vocab.meaning ?? NSNull()
        row["personalNote"] = vocab.customNote ?? NSNull()
        return row
      }
      let sessionRows: [[String: Any]] = sessions.map { session in
        [
          "id": session.id.uuidString,
          "startedAt": iso.string(from: session.startedAt),
          "durationSeconds": session.durationSeconds,
          "kind": session.kind
        ]
      }
      let bundle: [String: Any] = [
        "exportedAt": iso.string(from: .now),
        "vocabularyCount": rows.count,
        "studySessionCount": sessionRows.count,
        "vocabularies": rows,
        "studySessions": sessionRows
      ]
      let data = try JSONSerialization.data(withJSONObject: bundle, options: [.prettyPrinted, .sortedKeys])
      return RiCExportPayload(format: format.rawValue, entryCount: rows.count, content: data)
    case .csv:
      func escape(_ value: String?) -> String {
        guard let value else { return "" }
        if value.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" || $0 == "\r" }) {
          return "\"\(value.replacingOccurrences(of: "\"", with: "\"\""))\""
        }
        return value
      }
      let header = "word,display_word,phonetic,part_of_speech,meaning,context,source,lexicon,tags,fsrs_state,stability,reps,lapses,due_at,created_at,note"
      var lines = [header]
      for vocab in vocabularies {
        let base = vocab.exportableRecord
        lines.append([
          escape(base.word), escape(base.displayWord), escape(base.phonetic), escape(base.partOfSpeech),
          escape(base.meaning), escape(base.contextSentence), escape(base.sourceAppName),
          escape(base.lexiconName), escape(base.tags.joined(separator: " ")), escape(base.fsrsState),
          String(base.stability), String(base.reps), String(base.lapses),
          escape(base.dueAt.map { iso.string(from: $0) }), escape(iso.string(from: base.createdAt)),
          escape(base.mnemonicNote)
        ].joined(separator: ","))
      }
      return RiCExportPayload(format: format.rawValue, entryCount: vocabularies.count, content: Data(lines.joined(separator: "\n").utf8))
    }
  }

  // MARK: - Backups

  public static func listBackups(in dataDirectory: URL) -> BackupListDTO {
    BackupListDTO(
      dataDirectory: dataDirectory.path,
      backups: RiCBackupManager.list(in: dataDirectory)
    )
  }

  public static func createBackup(in dataDirectory: URL) throws -> BackupDTO {
    try RiCBackupManager.createManualBackup(in: dataDirectory)
  }

  public func listBackups() -> BackupListDTO {
    Self.listBackups(in: dataDirectory)
  }

  public func createBackup() throws -> BackupDTO {
    try requireWritable()
    return try RiCBackupManager.createManualBackup(in: dataDirectory)
  }
}
