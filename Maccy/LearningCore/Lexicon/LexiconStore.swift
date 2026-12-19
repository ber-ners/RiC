import Foundation
import SQLite3

nonisolated private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

private extension Array {
  nonisolated func chunked(into size: Int) -> [[Element]] {
    guard size > 0 else { return [self] }
    return stride(from: 0, to: count, by: size).map {
      Array(self[$0..<Swift.min($0 + size, count)])
    }
  }
}

/// 尚未完成的跨存储操作：行数据保留在 SQLite 的代际中，元数据提交结果由启动时协调器判定。
/// 语境选词的轻量候选投影：只包含评分所需列，不含音标与例句。
nonisolated public struct LexiconCandidate: Sendable, Equatable {
  public let id: Int64
  public let sourceId: UUID
  public let word: String
  public let normalizedWord: String
  public let lemma: String?
  public let pos: String?
  public let meaning: String?
  public let tags: [String]

  public var asEntry: LexiconEntry {
    LexiconEntry(
      id: id, sourceId: sourceId, word: word, normalizedWord: normalizedWord,
      lemma: lemma, pos: pos, meaning: meaning, tags: tags
    )
  }
}

/// 批量查词结果：同一个词形在多个词库中各命中一条，调用方按词库优先级自行挑选。
nonisolated public struct LexiconBatchLookup: Sendable, Equatable {
  /// 命中的查询值（精确列或 lemma 列），用于还原 tier 与词库优先级。
  public let queryValue: String
  public let sourceId: UUID
  public let entry: LexiconEntry
}

nonisolated public struct LexiconTransition: Sendable, Equatable {
  public enum Kind: String, Sendable {
    case remove
    case reindex
  }

  public enum Phase: String, Sendable {
    case prepared
    case published
  }

  public let sourceId: UUID
  public let kind: Kind
  public let backupId: UUID
  public let stagedId: UUID?
  public let phase: Phase
  public let expectedCount: Int
  /// 元数据提交时写入的 importedAt；用于区分重建已提交与仅行数相同的旧元数据。
  public let expectedImportedAt: Double?
}

nonisolated public enum LexiconStoreError: Error, LocalizedError, Sendable {
  case cannotOpenDatabase(String)
  case prepareFailed(String)
  case executionFailed(String)

  public var errorDescription: String? {
    switch self {
    case .cannotOpenDatabase(let msg): return String(format: "Could not open the lexicon database: %@", String(describing: msg))
    case .prepareFailed(let msg): return String(format: "SQL statement preparation failed: %@", String(describing: msg))
    case .executionFailed(let msg): return String(format: "SQL execution failed: %@", String(describing: msg))
    }
  }
}

/// 独立原生 SQLite3 大词库索引引擎（支持 10 万～70 万词条，<1ms 单次查询）。
public actor LexiconStore {
  private final class SQLiteHandle: @unchecked Sendable {
    let pointer: OpaquePointer
    init(_ pointer: OpaquePointer) { self.pointer = pointer }
    deinit { sqlite3_close(pointer) }
  }

  private let handle: SQLiteHandle
  private var db: OpaquePointer { handle.pointer }
  public let databaseURL: URL

  public init(databaseURL: URL) throws {
    self.databaseURL = databaseURL
    let directory = databaseURL.deletingLastPathComponent()
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

    var raw: OpaquePointer?
    let flags = SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX
    if sqlite3_open_v2(databaseURL.path, &raw, flags, nil) != SQLITE_OK {
      let message = raw.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "Unknown error"
      if let raw { sqlite3_close(raw) }
      throw LexiconStoreError.cannotOpenDatabase(message)
    }
    guard let raw else {
      throw LexiconStoreError.cannotOpenDatabase("Null SQLite handle")
    }

    self.handle = SQLiteHandle(raw)
    try Self.configureAndMigrate(db: raw)
  }

  /// 只读打开已存在的词库数据库：不创建文件、不迁移 schema、不写 WAL。
  public init(readOnlyDatabaseURL databaseURL: URL) throws {
    self.databaseURL = databaseURL
    var raw: OpaquePointer?
    let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX
    if sqlite3_open_v2(databaseURL.path, &raw, flags, nil) != SQLITE_OK {
      let message = raw.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "Unknown error"
      if let raw { sqlite3_close(raw) }
      throw LexiconStoreError.cannotOpenDatabase(message)
    }
    guard let raw else {
      throw LexiconStoreError.cannotOpenDatabase("Null SQLite handle")
    }
    self.handle = SQLiteHandle(raw)
    try Self.configureForReadOnly(db: raw)
  }

  private static func configureForReadOnly(db: OpaquePointer) throws {
    try executeStatic(db: db, sql: "PRAGMA busy_timeout = 5000;")
    try executeStatic(db: db, sql: "PRAGMA cache_size = -2048;")
    try executeStatic(db: db, sql: "PRAGMA temp_store = FILE;")
    try executeStatic(db: db, sql: "PRAGMA mmap_size = 0;")
  }

  /// 内存数据库初始化（供单元测试使用）。
  public init(inMemory: Bool = true) throws {
    self.databaseURL = URL(fileURLWithPath: ":memory:")
    var raw: OpaquePointer?
    let path = inMemory ? ":memory:" : NSTemporaryDirectory() + "Lexicon-\(UUID().uuidString).sqlite"
    let flags = SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX
    if sqlite3_open_v2(path, &raw, flags, nil) != SQLITE_OK {
      let message = raw.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "Unknown error"
      if let raw { sqlite3_close(raw) }
      throw LexiconStoreError.cannotOpenDatabase(message)
    }
    guard let raw else {
      throw LexiconStoreError.cannotOpenDatabase("Null SQLite handle")
    }

    self.handle = SQLiteHandle(raw)
    try Self.configureAndMigrate(db: raw)
  }

  /// 记录于 SQLite `PRAGMA user_version` 的词库 schema 版本。
  /// v1：词库基线 schema，包含 `lexicon_transitions.expected_imported_at`。
  private static let currentSchemaVersion = 1

  private static func configureAndMigrate(db: OpaquePointer?) throws {
    try executeStatic(db: db, sql: "PRAGMA busy_timeout = 5000;")
    try executeStatic(db: db, sql: "PRAGMA journal_mode = WAL;")
    try executeStatic(db: db, sql: "PRAGMA synchronous = NORMAL;")
    // 菜单栏应用常驻：限制页面缓存到 2 MiB，临时排序落到磁盘而非常驻堆，
    // 关闭内存映射以避免大词库把地址空间与脏页长期挂在进程里。
    try executeStatic(db: db, sql: "PRAGMA cache_size = -2048;")
    try executeStatic(db: db, sql: "PRAGMA temp_store = FILE;")
    try executeStatic(db: db, sql: "PRAGMA mmap_size = 0;")
    try executeStatic(db: db, sql: "PRAGMA wal_autocheckpoint = 1000;")

    let schemaSQL = """
    CREATE TABLE IF NOT EXISTS lexicon_entries (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      source_id TEXT NOT NULL,
      word TEXT NOT NULL,
      normalized_word TEXT NOT NULL,
      lemma TEXT,
      phonetic TEXT,
      pos TEXT,
      meaning TEXT,
      tags TEXT,
      example TEXT
    );
    CREATE INDEX IF NOT EXISTS idx_lexicon_norm ON lexicon_entries(normalized_word, source_id);
    CREATE INDEX IF NOT EXISTS idx_lexicon_source_norm ON lexicon_entries(source_id, normalized_word);
    CREATE INDEX IF NOT EXISTS idx_lexicon_lemma ON lexicon_entries(lemma, source_id);
    CREATE INDEX IF NOT EXISTS idx_lexicon_source ON lexicon_entries(source_id);
    CREATE TABLE IF NOT EXISTS lexicon_transitions (
      source_id TEXT PRIMARY KEY,
      kind TEXT NOT NULL,
      backup_id TEXT NOT NULL,
      staged_id TEXT,
      phase TEXT NOT NULL,
      expected_count INTEGER NOT NULL DEFAULT 0,
      expected_imported_at REAL,
      created_at REAL NOT NULL
    );
    """
    try executeStatic(db: db, sql: schemaSQL)

    // 未版本化的旧库（user_version = 0）可能已经建好两张表并带有
    // `expected_imported_at` 列；迁移只做幂等的补列，不改写任何行数据，
    // 随后把库标记为 v1。已标记库（含未来版本）直接跳过，重复打开保持幂等。
    guard Self.userVersion(db: db) < Self.currentSchemaVersion else { return }
    if !Self.tableHasColumn(db: db, table: "lexicon_transitions", column: "expected_imported_at") {
      try executeStatic(db: db, sql: "ALTER TABLE lexicon_transitions ADD COLUMN expected_imported_at REAL;")
    }
    try Self.setUserVersion(db: db, Self.currentSchemaVersion)
  }

  private static func userVersion(db: OpaquePointer?) -> Int {
    var stmt: OpaquePointer?
    defer { sqlite3_finalize(stmt) }
    guard sqlite3_prepare_v2(db, "PRAGMA user_version;", -1, &stmt, nil) == SQLITE_OK,
          sqlite3_step(stmt) == SQLITE_ROW else { return 0 }
    return Int(sqlite3_column_int64(stmt, 0))
  }

  private static func setUserVersion(db: OpaquePointer?, _ version: Int) throws {
    try executeStatic(db: db, sql: "PRAGMA user_version = \(version);")
  }

  private static func tableHasColumn(db: OpaquePointer?, table: String, column: String) -> Bool {
    var stmt: OpaquePointer?
    defer { sqlite3_finalize(stmt) }
    guard sqlite3_prepare_v2(db, "PRAGMA table_info(\(table));", -1, &stmt, nil) == SQLITE_OK else {
      return false
    }
    while sqlite3_step(stmt) == SQLITE_ROW {
      guard let pointer = sqlite3_column_text(stmt, 1) else { continue }
      if String(cString: pointer) == column { return true }
    }
    return false
  }

  private static func executeStatic(db: OpaquePointer?, sql: String) throws {
    var errorMessage: UnsafeMutablePointer<CChar>?
    if sqlite3_exec(db, sql, nil, nil, &errorMessage) != SQLITE_OK {
      let message = errorMessage.map { String(cString: $0) } ?? "SQL execution error"
      sqlite3_free(errorMessage)
      throw LexiconStoreError.executionFailed(message)
    }
  }

  private func execute(_ sql: String) throws {
    try Self.executeStatic(db: db, sql: sql)
  }

  /// 预编译语句；调用方负责在作用域结束时 finalize。
  private func prepareStatement(_ sql: String) throws -> OpaquePointer {
    var stmt: OpaquePointer?
    guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
      throw LexiconStoreError.prepareFailed(lastErrorMessage())
    }
    return stmt
  }

  /// 批量事务写入（每批建议 5000 条，不阻塞主线程）。
  public func insertBatch(_ entries: [LexiconEntry]) throws {
    guard !entries.isEmpty else { return }
    try withTransaction { try insertEntries(entries) }
  }

  private func withTransaction(_ operation: () throws -> Void) throws {
    try execute("BEGIN IMMEDIATE TRANSACTION;")
    do {
      try operation()
      try execute("COMMIT TRANSACTION;")
    } catch {
      try? execute("ROLLBACK TRANSACTION;")
      throw error
    }
  }

  private func insertEntries(_ entries: [LexiconEntry]) throws {
    let sql = """
    INSERT INTO lexicon_entries
      (source_id, word, normalized_word, lemma, phonetic, pos, meaning, tags, example)
    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?);
    """
    let stmt = try prepareStatement(sql)
    defer { sqlite3_finalize(stmt) }

    for entry in entries {
      sqlite3_reset(stmt)
      sqlite3_clear_bindings(stmt)

      bindText(stmt, index: 1, value: entry.sourceId.uuidString)
      bindText(stmt, index: 2, value: entry.word)
      bindText(stmt, index: 3, value: entry.normalizedWord)
      bindOptionalText(stmt, index: 4, value: entry.lemma)
      bindOptionalText(stmt, index: 5, value: entry.phonetic)
      bindOptionalText(stmt, index: 6, value: entry.pos)
      bindOptionalText(stmt, index: 7, value: entry.meaning)
      let tagsJoined = entry.tags.isEmpty ? nil : entry.tags.joined(separator: ",")
      bindOptionalText(stmt, index: 8, value: tagsJoined)
      bindOptionalText(stmt, index: 9, value: entry.example)

      guard sqlite3_step(stmt) == SQLITE_DONE else {
        throw LexiconStoreError.executionFailed(lastErrorMessage())
      }
    }
  }

  func publishImport(stagedAs stagingId: UUID, to sourceId: UUID) throws {
    try moveEntries(from: stagingId, to: sourceId)
  }

  /// 在 SQLite 内整体搬移一代词条，不把整张表拷贝成 Swift 值。
  func moveEntries(from sourceId: UUID, to destinationId: UUID) throws {
    try Task.checkCancellation()
    let sql = "UPDATE lexicon_entries SET source_id = ? WHERE source_id = ?;"
    let stmt = try prepareStatement(sql)
    defer { sqlite3_finalize(stmt) }

    bindText(stmt, index: 1, value: destinationId.uuidString)
    bindText(stmt, index: 2, value: sourceId.uuidString)
    guard sqlite3_step(stmt) == SQLITE_DONE else {
      throw LexiconStoreError.executionFailed(lastErrorMessage())
    }
  }

  // MARK: - Cross-store Transition Bookkeeping

  func beginLexiconTransition(
    sourceId: UUID,
    kind: LexiconTransition.Kind,
    backupId: UUID,
    stagedId: UUID?,
    expectedCount: Int,
    expectedImportedAt: Double? = nil
  ) throws {
    let sql = """
    INSERT OR REPLACE INTO lexicon_transitions
      (source_id, kind, backup_id, staged_id, phase, expected_count, expected_imported_at, created_at)
    VALUES (?, ?, ?, ?, ?, ?, ?, ?);
    """
    let stmt = try prepareStatement(sql)
    defer { sqlite3_finalize(stmt) }

    bindText(stmt, index: 1, value: sourceId.uuidString)
    bindText(stmt, index: 2, value: kind.rawValue)
    bindText(stmt, index: 3, value: backupId.uuidString)
    bindOptionalText(stmt, index: 4, value: stagedId?.uuidString)
    bindText(stmt, index: 5, value: LexiconTransition.Phase.prepared.rawValue)
    sqlite3_bind_int(stmt, 6, Int32(expectedCount))
    if let expectedImportedAt {
      sqlite3_bind_double(stmt, 7, expectedImportedAt)
    } else {
      sqlite3_bind_null(stmt, 7)
    }
    sqlite3_bind_double(stmt, 8, Date.now.timeIntervalSince1970)
    guard sqlite3_step(stmt) == SQLITE_DONE else {
      throw LexiconStoreError.executionFailed(lastErrorMessage())
    }
  }

  func updateLexiconTransitionPhase(sourceId: UUID, phase: LexiconTransition.Phase) throws {
    let sql = "UPDATE lexicon_transitions SET phase = ? WHERE source_id = ?;"
    let stmt = try prepareStatement(sql)
    defer { sqlite3_finalize(stmt) }

    bindText(stmt, index: 1, value: phase.rawValue)
    bindText(stmt, index: 2, value: sourceId.uuidString)
    guard sqlite3_step(stmt) == SQLITE_DONE else {
      throw LexiconStoreError.executionFailed(lastErrorMessage())
    }
  }

  func completeLexiconTransition(sourceId: UUID) throws {
    let sql = "DELETE FROM lexicon_transitions WHERE source_id = ?;"
    let stmt = try prepareStatement(sql)
    defer { sqlite3_finalize(stmt) }

    bindText(stmt, index: 1, value: sourceId.uuidString)
    guard sqlite3_step(stmt) == SQLITE_DONE else {
      throw LexiconStoreError.executionFailed(lastErrorMessage())
    }
  }

  func pendingLexiconTransitions() throws -> [LexiconTransition] {
    let sql = """
    SELECT source_id, kind, backup_id, staged_id, phase, expected_count, expected_imported_at
    FROM lexicon_transitions ORDER BY created_at ASC;
    """
    let stmt = try prepareStatement(sql)
    defer { sqlite3_finalize(stmt) }

    var results: [LexiconTransition] = []
    while sqlite3_step(stmt) == SQLITE_ROW {
      guard let sourceString = readText(stmt, index: 0), let sourceId = UUID(uuidString: sourceString),
            let kindString = readText(stmt, index: 1), let kind = LexiconTransition.Kind(rawValue: kindString),
            let backupString = readText(stmt, index: 2), let backupId = UUID(uuidString: backupString),
            let phaseString = readText(stmt, index: 4), let phase = LexiconTransition.Phase(rawValue: phaseString) else {
        continue
      }
      let stagedId = readText(stmt, index: 3).flatMap(UUID.init(uuidString:))
      let expectedImportedAt = sqlite3_column_type(stmt, 6) == SQLITE_NULL
        ? nil
        : sqlite3_column_double(stmt, 6)
      results.append(LexiconTransition(
        sourceId: sourceId,
        kind: kind,
        backupId: backupId,
        stagedId: stagedId,
        phase: phase,
        expectedCount: Int(sqlite3_column_int64(stmt, 5)),
        expectedImportedAt: expectedImportedAt
      ))
    }
    return results
  }

  /// 只读诊断：暴露当前生效的 SQLite 参数，便于测量后决定是否调优。
  public func sqlitePragmas() -> [String: Int] {
    var result: [String: Int] = [:]
    for name in ["cache_size", "mmap_size", "wal_autocheckpoint", "busy_timeout"] {
      var stmt: OpaquePointer?
      guard sqlite3_prepare_v2(db, "PRAGMA \(name);", -1, &stmt, nil) == SQLITE_OK else {
        sqlite3_finalize(stmt)
        continue
      }
      defer { sqlite3_finalize(stmt) }
      if sqlite3_step(stmt) == SQLITE_ROW { result[name] = Int(sqlite3_column_int64(stmt, 0)) }
    }
    return result
  }

  /// 在批量导入/选词等一次性重操作后主动归还 SQLite 缓存页，降低空闲常驻内存。
  public func releaseMemory() {
    _ = sqlite3_db_release_memory(db)
  }

  /// 删除指定词库的所有词条。
  public func deleteEntries(forSourceId sourceId: UUID) throws {
    let sql = "DELETE FROM lexicon_entries WHERE source_id = ?;"
    let stmt = try prepareStatement(sql)
    defer { sqlite3_finalize(stmt) }

    bindText(stmt, index: 1, value: sourceId.uuidString)
    guard sqlite3_step(stmt) == SQLITE_DONE else {
      throw LexiconStoreError.executionFailed(lastErrorMessage())
    }
  }

  /// 统计指定词库或全局词条数。
  public func entryCount(forSourceId sourceId: UUID? = nil) throws -> Int {
    let sql: String
    if sourceId != nil {
      sql = "SELECT COUNT(*) FROM lexicon_entries WHERE source_id = ?;"
    } else {
      sql = "SELECT COUNT(*) FROM lexicon_entries;"
    }
    let stmt = try prepareStatement(sql)
    defer { sqlite3_finalize(stmt) }

    if let sourceId {
      bindText(stmt, index: 1, value: sourceId.uuidString)
    }
    if sqlite3_step(stmt) == SQLITE_ROW {
      return Int(sqlite3_column_int64(stmt, 0))
    }
    return 0
  }

  /// 按 `normalized_word` 在指定词库内精确查询（O(log N) 索引查找）。
  public func findExact(normalizedWord: String, sourceId: UUID) throws -> LexiconEntry? {
    let sql = """
    SELECT id, source_id, word, normalized_word, lemma, phonetic, pos, meaning, tags, example
    FROM lexicon_entries
    WHERE normalized_word = ? AND source_id = ?
    LIMIT 1;
    """
    let stmt = try prepareStatement(sql)
    defer { sqlite3_finalize(stmt) }

    bindText(stmt, index: 1, value: normalizedWord.lowercased())
    bindText(stmt, index: 2, value: sourceId.uuidString)

    if sqlite3_step(stmt) == SQLITE_ROW {
      return readEntry(stmt)
    }
    return nil
  }

  /// 一次 SQLite 往返查完多个词形 × 多个词库，替代逐候选逐词库的 actor 调用。
  /// 每个 (词形, 词库) 只保留 id 最小的一条，调用方仍按 match tier 与词库优先级决定胜者。
  public func findExactBatch(normalizedWords: [String], sourceIds: [UUID]) throws -> [LexiconBatchLookup] {
    try findBatch(column: "normalized_word", values: normalizedWords, sourceIds: sourceIds)
  }

  /// 按 lemma 索引批量查询，语义与 `findByLemma` 一致。
  public func findByLemmaBatch(lemmas: [String], sourceIds: [UUID]) throws -> [LexiconBatchLookup] {
    try findBatch(column: "lemma", values: lemmas, sourceIds: sourceIds)
  }

  private func findBatch(column: String, values: [String], sourceIds: [UUID]) throws -> [LexiconBatchLookup] {
    let uniqueValues = Array(Set(values.map { $0.lowercased() }.filter { !$0.isEmpty }))
    let uniqueSources = Array(Set(sourceIds))
    guard !uniqueValues.isEmpty, !uniqueSources.isEmpty else { return [] }

    var results: [LexiconBatchLookup] = []
    // SQLite 默认最多 999 个绑定参数，分批保证大词表不会执行失败。
    let valueChunkSize = 400
    for valueChunk in uniqueValues.chunked(into: valueChunkSize) {
      for sourceChunk in uniqueSources.chunked(into: 200) {
        let valuePlaceholders = Array(repeating: "?", count: valueChunk.count).joined(separator: ", ")
        let sourcePlaceholders = Array(repeating: "?", count: sourceChunk.count).joined(separator: ", ")
        let sql = """
        SELECT id, source_id, word, normalized_word, lemma, phonetic, pos, meaning, tags, example, \(column)
        FROM lexicon_entries
        WHERE \(column) IN (\(valuePlaceholders)) AND source_id IN (\(sourcePlaceholders))
        ORDER BY id ASC;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
          throw LexiconStoreError.prepareFailed(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }

        var index: Int32 = 1
        for value in valueChunk {
          bindText(stmt, index: index, value: value)
          index += 1
        }
        for id in sourceChunk {
          bindText(stmt, index: index, value: id.uuidString)
          index += 1
        }

        var seen = Set<String>()
        while sqlite3_step(stmt) == SQLITE_ROW {
          guard let entry = readEntry(stmt), let matched = readText(stmt, index: 10) else { continue }
          let queryValue = matched.lowercased()
          let key = "\(queryValue)|\(entry.sourceId.uuidString)"
          guard seen.insert(key).inserted else { continue }
          results.append(LexiconBatchLookup(
            queryValue: queryValue,
            sourceId: entry.sourceId,
            entry: entry
          ))
        }
      }
    }
    return results
  }

  /// 按 `lemma` 在指定词库内查询。
  public func findByLemma(_ lemma: String, sourceId: UUID) throws -> LexiconEntry? {
    let sql = """
    SELECT id, source_id, word, normalized_word, lemma, phonetic, pos, meaning, tags, example
    FROM lexicon_entries
    WHERE lemma = ? AND source_id = ?
    LIMIT 1;
    """
    let stmt = try prepareStatement(sql)
    defer { sqlite3_finalize(stmt) }

    bindText(stmt, index: 1, value: lemma.lowercased())
    bindText(stmt, index: 2, value: sourceId.uuidString)

    if sqlite3_step(stmt) == SQLITE_ROW {
      return readEntry(stmt)
    }
    return nil
  }

  /// 实时检索（支持精确匹配优先 + 走 B-tree 索引的范围前缀匹配 + lemma 匹配），供菜单栏与主窗口查词栏使用。
  public func search(
    prefixOrExact query: String,
    enabledSourceIds: [UUID],
    limit: Int = 20,
    offset: Int = 0
  ) throws -> [LexiconEntry] {
    let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    let safeOffset = max(offset, 0)
    guard !trimmed.isEmpty, !enabledSourceIds.isEmpty, limit > 0 else { return [] }

    let upperBound = Self.prefixUpperBound(for: trimmed)
    let placeholders = Array(repeating: "?", count: enabledSourceIds.count).joined(separator: ", ")
    let sql = """
    SELECT id, source_id, word, normalized_word, lemma, phonetic, pos, meaning, tags, example
    FROM (
      SELECT id, source_id, word, normalized_word, lemma, phonetic, pos, meaning, tags, example
      FROM lexicon_entries
      WHERE source_id IN (\(placeholders))
        AND normalized_word >= ? AND normalized_word < ?
      UNION
      SELECT id, source_id, word, normalized_word, lemma, phonetic, pos, meaning, tags, example
      FROM lexicon_entries
      WHERE source_id IN (\(placeholders))
        AND lemma = ?
    )
    ORDER BY
      CASE
        WHEN normalized_word = ? THEN 0
        WHEN lemma = ? THEN 1
        ELSE 2
      END,
      LENGTH(normalized_word) ASC,
      normalized_word ASC,
      id ASC
    LIMIT ? OFFSET ?;
    """

    let stmt = try prepareStatement(sql)
    defer { sqlite3_finalize(stmt) }

    var bindIndex: Int32 = 1
    for id in enabledSourceIds {
      bindText(stmt, index: bindIndex, value: id.uuidString)
      bindIndex += 1
    }
    bindText(stmt, index: bindIndex, value: trimmed); bindIndex += 1
    bindText(stmt, index: bindIndex, value: upperBound); bindIndex += 1
    for id in enabledSourceIds {
      bindText(stmt, index: bindIndex, value: id.uuidString)
      bindIndex += 1
    }
    bindText(stmt, index: bindIndex, value: trimmed); bindIndex += 1
    bindText(stmt, index: bindIndex, value: trimmed); bindIndex += 1
    bindText(stmt, index: bindIndex, value: trimmed); bindIndex += 1
    sqlite3_bind_int64(stmt, bindIndex, sqlite3_int64(min(limit, Int(Int32.max))))
    bindIndex += 1
    sqlite3_bind_int64(stmt, bindIndex, sqlite3_int64(safeOffset))

    var results: [LexiconEntry] = []
    while sqlite3_step(stmt) == SQLITE_ROW {
      if let entry = readEntry(stmt) {
        results.append(entry)
      }
    }
    return results
  }

  /// 统计与 `search(prefixOrExact:enabledSourceIds:limit:offset:)` 相同匹配集合的总条目数。
  public func searchCount(
    prefixOrExact query: String,
    enabledSourceIds: [UUID]
  ) throws -> Int {
    let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard !trimmed.isEmpty, !enabledSourceIds.isEmpty else { return 0 }

    let upperBound = Self.prefixUpperBound(for: trimmed)
    let placeholders = Array(repeating: "?", count: enabledSourceIds.count).joined(separator: ", ")
    let sql = """
    SELECT COUNT(*) FROM (
      SELECT id, normalized_word, lemma
      FROM lexicon_entries
      WHERE source_id IN (\(placeholders))
        AND normalized_word >= ? AND normalized_word < ?
      UNION
      SELECT id, normalized_word, lemma
      FROM lexicon_entries
      WHERE source_id IN (\(placeholders))
        AND lemma = ?
    );
    """
    let stmt = try prepareStatement(sql)
    defer { sqlite3_finalize(stmt) }

    var bindIndex: Int32 = 1
    for id in enabledSourceIds {
      bindText(stmt, index: bindIndex, value: id.uuidString)
      bindIndex += 1
    }
    bindText(stmt, index: bindIndex, value: trimmed); bindIndex += 1
    bindText(stmt, index: bindIndex, value: upperBound); bindIndex += 1
    for id in enabledSourceIds {
      bindText(stmt, index: bindIndex, value: id.uuidString)
      bindIndex += 1
    }
    bindText(stmt, index: bindIndex, value: trimmed)

    guard sqlite3_step(stmt) == SQLITE_ROW else { return 0 }
    return Int(sqlite3_column_int64(stmt, 0))
  }

  /// 计算字典序前缀上界，使 SQLite 范围查询 `>= prefix AND < upperBound` 稳定命中 B-tree 索引。
  private static func prefixUpperBound(for prefix: String) -> String {
    var scalars = Array(prefix.unicodeScalars)
    while let last = scalars.popLast() {
      if last.value < 0x10FFFF, let next = UnicodeScalar(last.value + 1) {
        scalars.append(next)
        return String(String.UnicodeScalarView(scalars))
      }
    }
    return prefix + "\u{10FFFF}"
  }

  /// 语境选词阶段只读取评分所需列；入选后再按 id 补齐例句与音标。
  /// `maxEntries` 用等距抽样把超大词库的候选池限制在有界范围内，避免整本词库进入内存。
  public func fetchCandidates(forSourceId sourceId: UUID, maxEntries: Int? = nil) throws -> [LexiconCandidate] {
    var sampled = false
    var stride = 1
    if let maxEntries, maxEntries > 0 {
      let total = try entryCount(forSourceId: sourceId)
      if total > maxEntries {
        stride = max(1, total / maxEntries)
        sampled = true
      }
    }
    let sql = sampled ? """
    SELECT id, source_id, word, normalized_word, lemma, pos, meaning, tags
    FROM lexicon_entries WHERE source_id = ? AND (id % ?) = 0 ORDER BY id ASC LIMIT ?;
    """ : """
    SELECT id, source_id, word, normalized_word, lemma, pos, meaning, tags
    FROM lexicon_entries WHERE source_id = ? ORDER BY id ASC;
    """
    let stmt = try prepareStatement(sql)
    defer { sqlite3_finalize(stmt) }
    bindText(stmt, index: 1, value: sourceId.uuidString)
    if sampled {
      sqlite3_bind_int(stmt, 2, Int32(stride))
      sqlite3_bind_int(stmt, 3, Int32(maxEntries ?? 0))
    }

    var results: [LexiconCandidate] = []
    while sqlite3_step(stmt) == SQLITE_ROW {
      guard let sourceString = readText(stmt, index: 1),
            let sourceID = UUID(uuidString: sourceString),
            let word = readText(stmt, index: 2),
            let normalized = readText(stmt, index: 3) else { continue }
      let tagsRaw = readText(stmt, index: 7)
      results.append(LexiconCandidate(
        id: sqlite3_column_int64(stmt, 0),
        sourceId: sourceID,
        word: word,
        normalizedWord: normalized,
        lemma: readText(stmt, index: 4),
        pos: readText(stmt, index: 5),
        meaning: readText(stmt, index: 6),
        tags: tagsRaw?.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
          .filter { !$0.isEmpty } ?? []
      ))
    }
    return results
  }

  /// 按 id 补齐入选词条的完整字段（音标与例句）。
  public func fetchEntries(ids: [Int64]) throws -> [LexiconEntry] {
    let uniqueIDs = Array(Set(ids))
    guard !uniqueIDs.isEmpty else { return [] }
    var results: [LexiconEntry] = []
    var seen = Set<Int64>()
    // SQLite 默认最多 999 个绑定参数，分批保证大 id 列表不会执行失败。
    // 各批的 id 互不相交，再用 seen 兜底，保持「每个 id 只返回一条」的语义。
    let idChunkSize = 500
    for idChunk in uniqueIDs.chunked(into: idChunkSize) {
      // 用内层作用域让每批的 defer 在本次迭代结束时即 finalize，避免语句累积到函数返回。
      do {
        let placeholders = Array(repeating: "?", count: idChunk.count).joined(separator: ", ")
        let sql = """
        SELECT id, source_id, word, normalized_word, lemma, phonetic, pos, meaning, tags, example
        FROM lexicon_entries WHERE id IN (\(placeholders));
        """
        let stmt = try prepareStatement(sql)
        defer { sqlite3_finalize(stmt) }
        for (index, id) in idChunk.enumerated() {
          sqlite3_bind_int64(stmt, Int32(index + 1), id)
        }
        while sqlite3_step(stmt) == SQLITE_ROW {
          guard let entry = readEntry(stmt), seen.insert(entry.id).inserted else { continue }
          results.append(entry)
        }
      }
    }
    return results
  }

  /// 按词书原序读取一页词条，供顺序选词与候选预筛使用，避免把整本词库读成 Swift 值。
  public func fetchEntriesPage(forSourceId sourceId: UUID, offset: Int, limit: Int) throws -> [LexiconEntry] {
    guard limit > 0 else { return [] }
    var stmt: OpaquePointer?
    let sql = """
    SELECT id, source_id, word, normalized_word, lemma, phonetic, pos, meaning, tags, example
    FROM lexicon_entries
    WHERE source_id = ?
    ORDER BY id ASC
    LIMIT ? OFFSET ?;
    """
    guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
      throw LexiconStoreError.prepareFailed(lastErrorMessage())
    }
    defer { sqlite3_finalize(stmt) }

    bindText(stmt, index: 1, value: sourceId.uuidString)
    sqlite3_bind_int64(stmt, 2, sqlite3_int64(limit))
    sqlite3_bind_int64(stmt, 3, sqlite3_int64(max(0, offset)))

    var results: [LexiconEntry] = []
    while sqlite3_step(stmt) == SQLITE_ROW {
      if let entry = readEntry(stmt) { results.append(entry) }
    }
    return results
  }

  /// 以 id 为游标的分页读取：避免大 OFFSET 带来的逐行跳过。
  public func fetchEntriesPage(afterID: Int64, sourceId: UUID, limit: Int) throws -> [LexiconEntry] {
    guard limit > 0 else { return [] }
    let sql = """
    SELECT id, source_id, word, normalized_word, lemma, phonetic, pos, meaning, tags, example
    FROM lexicon_entries
    WHERE source_id = ? AND id > ?
    ORDER BY id ASC LIMIT ?;
    """
    let stmt = try prepareStatement(sql)
    defer { sqlite3_finalize(stmt) }
    bindText(stmt, index: 1, value: sourceId.uuidString)
    sqlite3_bind_int64(stmt, 2, afterID)
    sqlite3_bind_int(stmt, 3, Int32(limit))
    var results: [LexiconEntry] = []
    while sqlite3_step(stmt) == SQLITE_ROW {
      if let entry = readEntry(stmt) { results.append(entry) }
    }
    return results
  }

  /// 按词书原序读取指定词库的全部词条（供每日词书选词引擎使用）。
  public func fetchEntries(forSourceId sourceId: UUID) throws -> [LexiconEntry] {
    let sql = """
    SELECT id, source_id, word, normalized_word, lemma, phonetic, pos, meaning, tags, example
    FROM lexicon_entries
    WHERE source_id = ?
    ORDER BY id ASC;
    """
    let stmt = try prepareStatement(sql)
    defer { sqlite3_finalize(stmt) }

    bindText(stmt, index: 1, value: sourceId.uuidString)

    var results: [LexiconEntry] = []
    while sqlite3_step(stmt) == SQLITE_ROW {
      if let entry = readEntry(stmt) {
        results.append(entry)
      }
    }
    return results
  }

  /// 读取指定词库的全部归一化词形集合（用于精确统计词书已背进度）。
  public func fetchNormalizedWords(forSourceId sourceId: UUID) throws -> Set<String> {
    let sql = "SELECT normalized_word FROM lexicon_entries WHERE source_id = ?;"
    let stmt = try prepareStatement(sql)
    defer { sqlite3_finalize(stmt) }

    bindText(stmt, index: 1, value: sourceId.uuidString)

    var words = Set<String>()
    while sqlite3_step(stmt) == SQLITE_ROW {
      if let word = readText(stmt, index: 0), !word.isEmpty {
        words.insert(word.lowercased())
      }
    }
    return words
  }

  // MARK: - Helpers

  private func bindText(_ stmt: OpaquePointer?, index: Int32, value: String) {
    sqlite3_bind_text(stmt, index, (value as NSString).utf8String, -1, sqliteTransient)
  }

  private func bindOptionalText(_ stmt: OpaquePointer?, index: Int32, value: String?) {
    if let value, !value.isEmpty {
      bindText(stmt, index: index, value: value)
    } else {
      sqlite3_bind_null(stmt, index)
    }
  }

  private func readText(_ stmt: OpaquePointer?, index: Int32) -> String? {
    guard let cString = sqlite3_column_text(stmt, index) else { return nil }
    return String(cString: cString)
  }

  private func readEntry(_ stmt: OpaquePointer?) -> LexiconEntry? {
    let id = sqlite3_column_int64(stmt, 0)
    guard let sourceIdString = readText(stmt, index: 1),
          let sourceId = UUID(uuidString: sourceIdString),
          let word = readText(stmt, index: 2),
          let normalizedWord = readText(stmt, index: 3) else {
      return nil
    }
    let lemma = readText(stmt, index: 4)
    let phonetic = readText(stmt, index: 5)
    let pos = readText(stmt, index: 6)
    let meaning = readText(stmt, index: 7)
    let tagsRaw = readText(stmt, index: 8)
    let tags = tagsRaw?
      .split(separator: ",")
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty } ?? []
    let example = readText(stmt, index: 9)

    return LexiconEntry(
      id: id,
      sourceId: sourceId,
      word: word,
      normalizedWord: normalizedWord,
      lemma: lemma,
      phonetic: phonetic,
      pos: pos,
      meaning: meaning,
      tags: tags,
      example: example
    )
  }

  private func lastErrorMessage() -> String {
    String(cString: sqlite3_errmsg(db))
  }
}
