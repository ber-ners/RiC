import Foundation
import SQLite3
import Testing
@testable import LexiContextCore

private func makeTempFile(name: String, content: String) throws -> URL {
  let dir = FileManager.default.temporaryDirectory.appendingPathComponent("LexiContextTests-\(UUID().uuidString)")
  try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
  let url = dir.appendingPathComponent(name)
  try content.write(to: url, atomically: true, encoding: .utf8)
  return url
}

private func sqliteUserVersion(of databaseURL: URL) throws -> Int {
  var db: OpaquePointer?
  defer { sqlite3_close(db) }
  try #require(sqlite3_open(databaseURL.path, &db) == SQLITE_OK)
  var stmt: OpaquePointer?
  defer { sqlite3_finalize(stmt) }
  try #require(sqlite3_prepare_v2(db, "PRAGMA user_version;", -1, &stmt, nil) == SQLITE_OK)
  try #require(sqlite3_step(stmt) == SQLITE_ROW)
  return Int(sqlite3_column_int64(stmt, 0))
}

@Suite("Lexicon Tests")
struct LexiconTests {
  @Test func failedImportDoesNotLeavePartialRowsOrDeleteAnExistingSource() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let databaseURL = directory.appending(path: "Lexicon.sqlite")
    let store = try LexiconStore(databaseURL: databaseURL)
    let words = directory.appending(path: "Words.txt")
    let importer = LexiconImporter(store: store, batchSize: 100)
    try "original".write(to: words, atomically: true, encoding: .utf8)
    let sourceID = try await importer.importFile(at: words, formatOverride: .txt).sourceId

    var db: OpaquePointer?
    do {
      defer { sqlite3_close(db) }
      try #require(sqlite3_open(databaseURL.path, &db) == SQLITE_OK)
      let trigger = """
      CREATE TRIGGER reject_test_word BEFORE INSERT ON lexicon_entries
      WHEN NEW.normalized_word = 'sentinel' BEGIN SELECT RAISE(ABORT, 'write failure'); END;
      """
      try #require(sqlite3_exec(db, trigger, nil, nil, nil) == SQLITE_OK)
    }
    let contents = ((0..<105).map { "testword\($0)" } + ["sentinel"]).joined(separator: "\n")
    try contents.write(to: words, atomically: true, encoding: .utf8)

    await #expect(throws: LexiconStoreError.self) {
      _ = try await importer.importFile(at: words, sourceId: sourceID, formatOverride: .txt)
    }
    #expect(try await store.entryCount() == 1)
    #expect(try await store.findExact(normalizedWord: "original", sourceId: sourceID) != nil)
  }

  @Test func ecdictAndPriorityMatching() async throws {
    do {
      let store = try LexiconStore(inMemory: true)
      // 使用较小的 chunkSize 验证流式分块跨越引号和行边界的解析正确性
      let importer = LexiconImporter(store: store, batchSize: 2, chunkSize: 64)
      let sourceId = UUID()

      let csv = """
      word,phonetic,definition,translation,pos,collins,oxford,tag,bnc,frq,exchange
      ephemeral,ɪˈfemərəl,"lasting for a ""very"" short time","adj. 短暂的，转瞬即逝的\\nn. 短命事物",a,2,0,gre toefl,12000,15000,
      run,rʌn,"move at a speed faster than a walk","v. 跑；运行",v,5,1,zk gk cet4,300,280,p:ran/d:ran/i:running/3:runs
      study,ˈstʌdi,"devote time to acquiring knowledge","v. 学习；研究",v,5,1,zk gk cet4,400,350,p:studied/d:studied/i:studying/3:studies
      stop,stɒp,"come to an end","v. 停止",v,5,1,zk gk,250,240,p:stopped/d:stopped/i:stopping/3:stops
      """

      let url = try makeTempFile(name: "ecdict_sample.csv", content: csv)
      let headerInfo = try LexiconImporter.inspectHeaders(at: url)
      #expect(headerInfo.isECDICT, "8KB header inspection should detect ECDICT")

      let summary = try await importer.importFile(at: url, sourceId: sourceId)
      #expect(summary.detectedFormat == .ecdictCSV, "ECDICT format detection")
      #expect(summary.importedCount == 4, "ECDICT imported count")
      let count = try await store.entryCount(forSourceId: sourceId)
      #expect(count == 4, "SQLite entryCount")

      let matcher = LexiconMatcher(store: store)
      let sources = [LexiconSourceDescriptor(id: sourceId, name: "ECDICT", priority: 0, isEnabled: true)]

      let exact = try await matcher.match(surfaceForm: "Ephemeral", sources: sources)
      #expect(exact?.entry.normalizedWord == "ephemeral", "Case-insensitive exact match")
      #expect(exact?.strategy == .exactSurface)
      #expect(exact?.entry.tags.contains("gre") == true, "Tag parsed")
      #expect(exact?.entry.tags.contains("Collins-2") == true, "Collins tag parsed")

      let irregular = try await matcher.match(
        surfaceForm: "ran",
        contextSentence: "She ran across the quiet street before dawn.",
        sources: sources
      )
      #expect(irregular?.entry.normalizedWord == "run", "Irregular verb lemma match")
      #expect(irregular?.strategy == .exactLemma)

      let studies = try await matcher.match(surfaceForm: "studies", sources: sources)
      #expect(studies?.entry.normalizedWord == "study", "Inflection studies -> study")

      let stopped = try await matcher.match(surfaceForm: "stopped", sources: sources)
      #expect(stopped?.entry.normalizedWord == "stop", "Inflection stopped -> stop")

      let adverb = try await matcher.match(surfaceForm: "ephemerally", sources: sources)
      #expect(adverb?.entry.normalizedWord == "ephemeral", "Suffix ephemerally -> ephemeral")
    }

    do {
      let store = try LexiconStore(inMemory: true)
      let importer = LexiconImporter(store: store, batchSize: 2, chunkSize: 32)
      let highPriorityId = UUID()
      let lowPriorityId = UUID()

      let jsonContent = """
      [
        {"word": "resilient", "phonetic": "rɪˈzɪliənt", "pos": "adj.", "meaning": "有韧性的（高优词库）", "tags": ["IELTS"]},
        {"word": "resilience", "phonetic": "rɪˈzɪliəns", "pos": "n.", "meaning": "韧性；恢复力", "tags": ["IELTS"]}
      ]
      """
      let txtContent = """
      # IELTS target list
      resilient\t有弹性的（低优词库）
      ubiquitous\t无处不在的
      """

      let jsonURL = try makeTempFile(name: "custom.json", content: jsonContent)
      let txtURL = try makeTempFile(name: "ielts.txt", content: txtContent)

      let s1 = try await importer.importFile(at: jsonURL, sourceId: highPriorityId)
      let s2 = try await importer.importFile(at: txtURL, sourceId: lowPriorityId)

      #expect(s1.importedCount == 2)
      #expect(s2.importedCount == 2)

      let matcher = LexiconMatcher(store: store)
      let sources = [
        LexiconSourceDescriptor(id: lowPriorityId, name: "TXT词表", priority: 10, isEnabled: true),
        LexiconSourceDescriptor(id: highPriorityId, name: "JSON精编", priority: 1, isEnabled: true)
      ]

      let matched = try await matcher.match(surfaceForm: "resilient", sources: sources)
      #expect(matched?.sourceName == "JSON精编")
      #expect(matched?.entry.meaning == "有韧性的（高优词库）")

      let searchResults = try await matcher.search(query: "resil", sources: sources, limit: 10)
      #expect(searchResults.count >= 2, "Prefix search count")
      #expect(searchResults.first?.entry.normalizedWord == "resilient")

      try await store.deleteEntries(forSourceId: highPriorityId)
      let remaining = try await store.entryCount(forSourceId: highPriorityId)
      #expect(remaining == 0)

      let fallbackMatch = try await matcher.match(surfaceForm: "resilient", sources: sources)
      #expect(fallbackMatch?.sourceName == "TXT词表")
    }
  }

  @Test("keyset 分页无重叠且覆盖全部词条")
  func keysetPaginationCoversAllEntries() async throws {
    let store = try LexiconStore(inMemory: true)
    let sourceID = UUID()
    try await store.insertBatch((0..<250).map { index in
      LexiconEntry(sourceId: sourceID, word: "key\(index)", normalizedWord: "key\(index)")
    })
    var seen = Set<Int64>()
    var cursor: Int64 = 0
    var pages = 0
    while true {
      let page = try await store.fetchEntriesPage(afterID: cursor, sourceId: sourceID, limit: 32)
      guard !page.isEmpty else { break }
      pages += 1
      for entry in page {
        #expect(seen.insert(entry.id).inserted)
        #expect(entry.id > cursor)
      }
      cursor = page.last!.id
      if page.count < 32 { break }
    }
    #expect(seen.count == 250)
    #expect(pages == 8)

    let pragmas = await store.sqlitePragmas()
    #expect(pragmas["cache_size"] != nil)
    #expect(pragmas["wal_autocheckpoint"] != nil)
  }

  @Test("按 id 批量查询跨越 SQLite 绑定参数上限")
  func fetchEntriesByIDsChunksLargeIDLists() async throws {
    let store = try LexiconStore(inMemory: true)
    let sourceID = UUID()
    let entries = (0..<1_200).map { index in
      LexiconEntry(sourceId: sourceID, word: "id\(index)", normalizedWord: "id\(index)")
    }
    try await store.insertBatch(entries)
    let expectedIDs = try await store.fetchEntries(forSourceId: sourceID).map(\.id)
    #expect(expectedIDs.count == 1_200)
    #expect(Set(expectedIDs).count == 1_200)

    // 传入 1200 个 id，超过 SQLite 默认 999 绑定参数上限；内部按 500 分批查询。
    let fetched = try await store.fetchEntries(ids: expectedIDs)
    #expect(fetched.count == expectedIDs.count)
    #expect(Set(fetched.map(\.id)) == Set(expectedIDs), "All requested ids should be returned exactly once")
    #expect(fetched.count == Set(fetched.map(\.id)).count, "Returned ids should be unique")
  }

  @Test("批量查词保留 tier 优先与词库优先级")
  func batchedMatchingPreservesTierAndSourcePriority() async throws {
    let store = try LexiconStore(inMemory: true)
    let primary = UUID()
    let secondary = UUID()
    try await store.insertBatch([
      LexiconEntry(sourceId: primary, word: "run", normalizedWord: "run", lemma: "run", meaning: "高优先：跑"),
      LexiconEntry(sourceId: primary, word: "study", normalizedWord: "study", lemma: "study", meaning: "高优先：学习"),
      LexiconEntry(sourceId: secondary, word: "ran", normalizedWord: "ran", lemma: "run", meaning: "低优先：跑（过去式）")
    ])
    let sources = [
      LexiconSourceDescriptor(id: secondary, name: "低优", priority: 9, isEnabled: true),
      LexiconSourceDescriptor(id: primary, name: "高优", priority: 0, isEnabled: true)
    ]
    let matcher = LexiconMatcher(store: store)

    // surface 精确命中在两本词库都存在时，必须选 priority 更小的一本。
    try await store.insertBatch([
      LexiconEntry(sourceId: secondary, word: "run", normalizedWord: "run", lemma: "run", meaning: "低优先：跑")
    ])
    let exact = try #require(await matcher.match(surfaceForm: "run", sources: sources))
    #expect(exact.sourceName == "高优")
    #expect(exact.strategy == .exactSurface)

    // 精确未命中时 lemma tier 先于屈折回退，且同 tier 内仍按词库优先级。
    let lemma = try #require(await matcher.match(surfaceForm: "running", lemma: "run", sources: sources))
    #expect(lemma.sourceName == "高优")
    #expect(lemma.strategy == .exactLemma)

    // 批量接口可直接核对每个 (词形, 词库) 只返回一条。
    let lookups = try await store.findExactBatch(normalizedWords: ["run", "study"], sourceIds: sources.map(\.id))
    #expect(lookups.count == 3)
    #expect(Set(lookups.map { "\($0.queryValue)|\($0.sourceId.uuidString)" }).count == 3)
  }

  @Test("语境候选池有界且仍覆盖整本词书")
  func candidateSampleIsBoundedAndSpread() async throws {
    let store = try LexiconStore(inMemory: true)
    let sourceId = UUID()
    let entries = (0..<5_000).map { index in
      LexiconEntry(sourceId: sourceId, word: "word\(index)", normalizedWord: "word\(index)")
    }
    try await store.insertBatch(entries)

    let all = try await store.fetchCandidates(forSourceId: sourceId)
    let sampled = try await store.fetchCandidates(forSourceId: sourceId, maxEntries: 100)
    #expect(all.count == 5_000)
    #expect(sampled.count <= 100)
    #expect(sampled.count >= 90)
    // 等距抽样覆盖词书首尾，而不是只取前 100 条。
    #expect(sampled.first?.normalizedWord.hasPrefix("word") == true)
    #expect(sampled.last?.normalizedWord.hasPrefix("word") == true)
    #expect(sampled.last?.normalizedWord != sampled.first?.normalizedWord)
  }

  @Test("流式 JSON 导入支持键值根对象并跳过非词条值")
  func streamedKeyValueJSONImport() async throws {
    let store = try LexiconStore(inMemory: true)
    let importer = LexiconImporter(store: store, batchSize: 2)
    let sourceId = UUID()
    let json = """
    {
      "resilient": {"meaning": "有韧性", "tags": ["IELTS"]},
      "ubiquitous": "无处不在的",
      "ignoredNumber": 42
    }
    """
    let url = try makeTempFile(name: "keyed.json", content: json)
    let summary = try await importer.importFile(at: url, sourceId: sourceId)

    #expect(summary.importedCount == 2)
    #expect(summary.skippedCount == 1)
    #expect(try await store.findExact(normalizedWord: "resilient", sourceId: sourceId)?.meaning == "有韧性")
    #expect(try await store.findExact(normalizedWord: "ubiquitous", sourceId: sourceId)?.meaning == "无处不在的")
  }

  @Test("流式 JSON 导入跨越预读分块仍保留全部词条")
  func streamedJSONImportAcrossChunkBoundaries() async throws {
    let store = try LexiconStore(inMemory: true)
    let importer = LexiconImporter(store: store, batchSize: 7)
    let sourceId = UUID()
    // 每条约 90 字节，总量远大于 8 KiB 预读块，强制多次滚动缓冲压缩。
    let entries = (0..<200).map { index in
      "{\"word\": \"word\(index)\", \"meaning\": \"释义编号\(index) 填充填充填充填充填充填充填充填充填充填充填充填充填充\"}"
    }
    let json = "[\n" + entries.joined(separator: ",\n") + "\n]"
    let url = try makeTempFile(name: "large.json", content: json)
    let summary = try await importer.importFile(at: url, sourceId: sourceId)

    #expect(summary.importedCount == 200)
    #expect(try await store.entryCount(forSourceId: sourceId) == 200)
    #expect(try await store.findExact(normalizedWord: "word199", sourceId: sourceId) != nil)
  }

  @Test("fresh lexicon database is stamped schema version 1")
  func freshDatabaseStartsAtSchemaVersionOne() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let databaseURL = directory.appending(path: "Lexicon.sqlite")

    _ = try LexiconStore(databaseURL: databaseURL)

    #expect(try sqliteUserVersion(of: databaseURL) == 1)
  }

  @Test("unversioned v0 database migrates to version 1 without data loss")
  func unversionedDatabaseMigratesWithoutDataLoss() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let databaseURL = directory.appending(path: "Lexicon.sqlite")
    let sourceID = UUID(uuidString: "0F1E2D3C-4B5A-6978-8796-A5B4C3D2E1F0")!

    // 模拟历史未版本化库：两张表与 `expected_imported_at` 列都已存在，并含一行数据。
    do {
      var db: OpaquePointer?
      defer { sqlite3_close(db) }
      try #require(sqlite3_open(databaseURL.path, &db) == SQLITE_OK)
      let legacySQL = """
      CREATE TABLE lexicon_entries (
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
      CREATE TABLE lexicon_transitions (
        source_id TEXT PRIMARY KEY,
        kind TEXT NOT NULL,
        backup_id TEXT NOT NULL,
        staged_id TEXT,
        phase TEXT NOT NULL,
        expected_count INTEGER NOT NULL DEFAULT 0,
        expected_imported_at REAL,
        created_at REAL NOT NULL
      );
      INSERT INTO lexicon_entries (source_id, word, normalized_word, meaning)
        VALUES ('0F1E2D3C-4B5A-6978-8796-A5B4C3D2E1F0', 'legacy', 'legacy', 'legacy meaning');
      PRAGMA user_version = 0;
      """
      try #require(sqlite3_exec(db, legacySQL, nil, nil, nil) == SQLITE_OK)
    }
    #expect(try sqliteUserVersion(of: databaseURL) == 0)

    let store = try LexiconStore(databaseURL: databaseURL)

    #expect(try sqliteUserVersion(of: databaseURL) == 1)
    #expect(try await store.entryCount(forSourceId: sourceID) == 1)
    let entry = try await store.findExact(normalizedWord: "legacy", sourceId: sourceID)
    #expect(entry?.meaning == "legacy meaning")
    #expect(entry?.word == "legacy")
  }

  @Test("reopening a migrated database stays at version 1 with data intact")
  func reopeningMigratedDatabaseIsClean() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let databaseURL = directory.appending(path: "Lexicon.sqlite")
    let sourceID = UUID()

    do {
      let store = try LexiconStore(databaseURL: databaseURL)
      try await store.insertBatch([
        LexiconEntry(sourceId: sourceID, word: "reopen", normalizedWord: "reopen")
      ])
      #expect(try sqliteUserVersion(of: databaseURL) == 1)
    }

    do {
      let reopened = try LexiconStore(databaseURL: databaseURL)
      #expect(try sqliteUserVersion(of: databaseURL) == 1)
      #expect(try await reopened.entryCount(forSourceId: sourceID) == 1)
      #expect(try await reopened.findExact(normalizedWord: "reopen", sourceId: sourceID) != nil)
    }
  }

  // MARK: - 2. Capture Filter Pipeline, Window Offset Extraction & Deduplication Tests

}
