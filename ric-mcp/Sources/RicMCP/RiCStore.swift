import Foundation
import SQLite3

/// Read-only projection of the two RiC SQLite stores.
/// Uses the frozen CoreData `Z*` schema; all date columns are seconds since the
/// CoreData reference date (2001-01-01T00:00:00Z).
struct RiCStore {
  let learning: ReadOnlyDatabase
  let lexicon: ReadOnlyDatabase
  let now: Date

  init(learningDBURL: URL? = nil, lexiconDBURL: URL? = nil, now: Date = Date()) throws {
    let dataDirectory = FileManager.default.homeDirectoryForCurrentUser
      .appendingPathComponent("Library/Application Support/LexiContext", isDirectory: true)
    let learningURL = learningDBURL ?? dataDirectory.appendingPathComponent("Learning.sqlite")
    let lexiconURL = lexiconDBURL ?? dataDirectory.appendingPathComponent("Lexicon.sqlite")
    self.learning = try ReadOnlyDatabase(path: learningURL.path)
    self.lexicon = try ReadOnlyDatabase(path: lexiconURL.path)
    self.now = now
  }

  // MARK: - Vocabulary search

  func searchVocabulary(
    query: String? = nil,
    status: String? = nil,
    mastery: String? = nil,
    limit: Int = 20
  ) throws -> [VocabularyRecord] {
    var conditions: [String] = []
    var bindings: [SQLValue] = []

    if let query, !query.isEmpty {
      conditions.append("(ZWORD LIKE ? ESCAPE '\\' OR ZDISPLAYWORD LIKE ? ESCAPE '\\' OR ZMEANING LIKE ? ESCAPE '\\')")
      let pattern: SQLValue = .text(likePattern(query))
      bindings.append(contentsOf: [pattern, pattern, pattern])
    }
    if let status, !status.isEmpty {
      guard ["matched", "manualMatched", "unmatched"].contains(status) else {
        throw RicMCPError.invalidArgument("status must be matched, manualMatched or unmatched")
      }
      conditions.append("ZMATCHSTATUS = ?")
      bindings.append(.text(status))
    }
    if let mastery, !mastery.isEmpty {
      guard let clause = Self.masteryClause(mastery) else {
        throw RicMCPError.invalidArgument("mastery must be new, learning, review, mastered or lapsed")
      }
      conditions.append(clause)
    }

    let whereSQL = conditions.isEmpty ? "" : " WHERE " + conditions.joined(separator: " AND ")
    let sql = """
    SELECT \(VocabularyRecord.columns) FROM ZVOCABULARY\(whereSQL)
    ORDER BY ZDUEAT ASC, ZWORD ASC LIMIT ?
    """
    bindings.append(.int(min(max(limit, 1), 200)))

    var results: [VocabularyRecord] = []
    try learning.query(sql, bindings: bindings) { row in
      results.append(VocabularyRecord(row: row))
    }
    return results
  }

  // MARK: - Word detail + context

  func wordDetail(word: String, contextLimit: Int = 10) throws -> (VocabularyRecord?, [CaptureRecord]) {
    let normalized = word.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
    guard !normalized.isEmpty else {
      throw RicMCPError.invalidArgument("word is required")
    }
    var record: VocabularyRecord?
    try learning.query(
      "SELECT \(VocabularyRecord.columns) FROM ZVOCABULARY WHERE ZWORD = ? LIMIT 1",
      bindings: [.text(normalized)]
    ) { row in
      record = VocabularyRecord(row: row)
    }
    guard let record else { return (nil, []) }

    var captures: [CaptureRecord] = []
    try learning.query(
      """
      SELECT \(CaptureRecord.columns) FROM ZCAPTURE
      WHERE ZVOCABULARY = ? ORDER BY ZCAPTUREDAT DESC LIMIT ?
      """,
      bindings: [.int(record.pk), .int(min(max(contextLimit, 1), 50))]
    ) { row in
      captures.append(CaptureRecord(row: row))
    }
    return (record, captures)
  }

  // MARK: - Due reviews

  struct DueReport {
    let items: [VocabularyRecord]
    let summary: [String: Any]
  }

  func dueReviews(limit: Int = 50) throws -> DueReport {
    let nowSeconds = CoreDataDate.referenceSeconds(from: now)
    let recentLapseCutoff = nowSeconds - 7 * 86_400
    let bindings: [SQLValue] = [
      .double(nowSeconds), .double(recentLapseCutoff),
      .int(min(max(limit, 1), 200))
    ]
    let sql = """
    SELECT \(VocabularyRecord.columns) FROM ZVOCABULARY
    WHERE ZDUEAT <= ? OR (ZLAPSES > 0 AND ZLASTREVIEWAT >= ?)
    ORDER BY ZDUEAT ASC LIMIT ?
    """
    var items: [VocabularyRecord] = []
    try learning.query(sql, bindings: bindings) { row in
      items.append(VocabularyRecord(row: row))
    }

    let dueCount = try count("SELECT COUNT(*) FROM ZVOCABULARY WHERE ZDUEAT <= ?", bindings: [.double(nowSeconds)])
    let lapsedCount = try count(
      "SELECT COUNT(*) FROM ZVOCABULARY WHERE ZLAPSES > 0 AND ZLASTREVIEWAT >= ?",
      bindings: [.double(recentLapseCutoff)]
    )
    let overdueCount = try count(
      "SELECT COUNT(*) FROM ZVOCABULARY WHERE ZDUEAT < ?",
      bindings: [.double(nowSeconds - 86_400)]
    )
    let total = try count("SELECT COUNT(*) FROM ZVOCABULARY")
    var nextDue: Double?
    try learning.query(
      "SELECT MIN(ZDUEAT) FROM ZVOCABULARY WHERE ZDUEAT > ?",
      bindings: [.double(nowSeconds)]
    ) { row in
      if !row.isNull(0) { nextDue = row.double(0) }
    }

    let summary: [String: Any] = [
      "totalVocabulary": total,
      "dueCount": dueCount,
      "overdueMoreThanOneDay": overdueCount,
      "recentlyLapsedCount": lapsedCount,
      "newCount": try count("SELECT COUNT(*) FROM ZVOCABULARY WHERE ZSTABILITY < 21 AND ZFSRSSTATE = 0"),
      "masteredCount": try count("SELECT COUNT(*) FROM ZVOCABULARY WHERE ZSTABILITY >= 21"),
      "nextDueAt": CoreDataDate.iso8601(nextDue) ?? NSNull(),
      "asOf": CoreDataDate.iso8601(nowSeconds) ?? NSNull()
    ]
    return DueReport(items: items, summary: summary)
  }

  // MARK: - Study statistics

  struct StudyStats {
    let summary: [String: Any]
    let recentSessions: [StudySessionRecord]
  }

  func studyStats(days: Int = 30, sessionsLimit: Int = 10) throws -> StudyStats {
    let safeDays = min(max(days, 1), 365)
    let nowSeconds = CoreDataDate.referenceSeconds(from: now)
    let cutoff = nowSeconds - Double(safeDays) * 86_400

    let totals = try scalarRow(
      """
      SELECT
        (SELECT COUNT(*) FROM ZVOCABULARY),
        (SELECT COUNT(*) FROM ZCAPTURE),
        (SELECT COUNT(*) FROM ZREVIEWLOG),
        (SELECT COUNT(*) FROM ZSTUDYSESSION),
        (SELECT COUNT(*) FROM ZVOCABULARY WHERE ZMATCHSTATUS != 'unmatched'),
        (SELECT COUNT(*) FROM ZVOCABULARY WHERE ZSTABILITY >= 21),
        (SELECT COUNT(*) FROM ZVOCABULARY WHERE ZDUEAT <= ?)
      """,
      bindings: [.double(nowSeconds)]
    )
    let window = try scalarRow(
      """
      SELECT
        (SELECT COUNT(*) FROM ZCAPTURE WHERE ZCAPTUREDAT >= ?),
        (SELECT COUNT(*) FROM ZREVIEWLOG WHERE ZREVIEWEDAT >= ?),
        (SELECT COUNT(*) FROM ZVOCABULARY WHERE ZCREATEDAT >= ?),
        (SELECT COALESCE(SUM(ZDURATIONSECONDS), 0) FROM ZSTUDYSESSION WHERE ZSTARTEDAT >= ?)
      """,
      bindings: [.double(cutoff), .double(cutoff), .double(cutoff), .double(cutoff)]
    )
    let mastery = try scalarRow(
      """
      SELECT
        (SELECT COUNT(*) FROM ZVOCABULARY WHERE ZSTABILITY < 21 AND ZFSRSSTATE = 0),
        (SELECT COUNT(*) FROM ZVOCABULARY WHERE ZSTABILITY < 21 AND ZFSRSSTATE IN (1, 3)),
        (SELECT COUNT(*) FROM ZVOCABULARY WHERE ZSTABILITY < 21 AND ZFSRSSTATE = 2),
        (SELECT COUNT(*) FROM ZVOCABULARY WHERE ZSTABILITY >= 21)
      """
    )

    var ratings: [String: Int] = [:]
    try learning.query(
      """
      SELECT ZRATING, COUNT(*) FROM ZREVIEWLOG
      WHERE ZREVIEWEDAT >= ? GROUP BY ZRATING ORDER BY ZRATING
      """,
      bindings: [.double(cutoff)]
    ) { row in
      let name: String
      switch row.int(0) {
      case 1: name = "again"
      case 2: name = "hard"
      case 3: name = "good"
      case 4: name = "easy"
      default: name = "rating_\(row.int(0))"
      }
      ratings[name] = row.int(1)
    }

    var sessions: [StudySessionRecord] = []
    try learning.query(
      """
      SELECT \(StudySessionRecord.columns) FROM ZSTUDYSESSION
      WHERE ZSTARTEDAT >= ? ORDER BY ZSTARTEDAT DESC LIMIT ?
      """,
      bindings: [.double(cutoff), .int(min(max(sessionsLimit, 0), 50))]
    ) { row in
      sessions.append(StudySessionRecord(row: row))
    }

    let summary: [String: Any] = [
      "totalVocabulary": totals[0],
      "totalCaptures": totals[1],
      "totalReviewLogs": totals[2],
      "totalStudySessions": totals[3],
      "matchedVocabulary": totals[4],
      "masteredVocabulary": totals[5],
      "dueVocabulary": totals[6],
      "windowDays": safeDays,
      "capturesInWindow": window[0],
      "reviewsInWindow": window[1],
      "newWordsInWindow": window[2],
      "studySecondsInWindow": window[3],
      "masteryBreakdown": [
        "new": mastery[0],
        "learning": mastery[1],
        "review": mastery[2],
        "mastered": mastery[3]
      ],
      "ratingsInWindow": ratings,
      "asOf": CoreDataDate.iso8601(nowSeconds) ?? NSNull()
    ]
    return StudyStats(summary: summary, recentSessions: sessions)
  }

  // MARK: - Lexicon lookup

  func lookupLexicon(word: String, limit: Int = 5) throws -> [LexiconEntryRecord] {
    let normalized = word.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
    guard !normalized.isEmpty else {
      throw RicMCPError.invalidArgument("word is required")
    }
    let safeLimit = min(max(limit, 1), 50)
    // The app stores normalized_word and lemma lowercased and indexes both;
    // avoid lower(word)/lower(lemma) here so large lexicons keep using the index.
    let exactSQL = """
    SELECT \(LexiconEntryRecord.columns) FROM lexicon_entries
    WHERE normalized_word = ? OR lemma = ?
    ORDER BY CASE
      WHEN normalized_word = ? THEN 0
      ELSE 1
    END, id ASC LIMIT ?
    """
    var exact: [LexiconEntryRecord] = []
    try lexicon.query(exactSQL, bindings: [
      .text(normalized), .text(normalized),
      .text(normalized), .int(safeLimit)
    ]) { row in
      exact.append(LexiconEntryRecord(row: row))
    }
    if !exact.isEmpty { return exact }

    let upperBound = Self.prefixUpperBound(for: normalized)
    var prefix: [LexiconEntryRecord] = []
    try lexicon.query(
      """
      SELECT \(LexiconEntryRecord.columns) FROM lexicon_entries
      WHERE normalized_word >= ? AND normalized_word < ?
      ORDER BY normalized_word ASC, id ASC LIMIT ?
      """,
      bindings: [.text(normalized), .text(upperBound), .int(safeLimit)]
    ) { row in
      prefix.append(LexiconEntryRecord(row: row))
    }
    return prefix
  }

  // MARK: - Helpers

  private func count(_ sql: String, bindings: [SQLValue] = []) throws -> Int {
    try scalarRow(sql, bindings: bindings).first ?? 0
  }

  private func scalarRow(_ sql: String, bindings: [SQLValue] = []) throws -> [Int] {
    var values: [Int] = []
    try learning.query(sql, bindings: bindings) { row in
      for index in 0..<Int(sqlite3_column_count(row.statement)) {
        values.append(row.isNull(Int32(index)) ? 0 : row.int(Int32(index)))
      }
    }
    return values
  }

  private func likePattern(_ value: String) -> String {
    let escaped = value
      .replacingOccurrences(of: "\\", with: "\\\\")
      .replacingOccurrences(of: "%", with: "\\%")
      .replacingOccurrences(of: "_", with: "\\_")
    return "%\(escaped)%"
  }

  private static func masteryClause(_ mastery: String) -> String? {
    switch mastery {
    case "mastered": return "ZSTABILITY >= 21"
    case "new": return "ZSTABILITY < 21 AND ZFSRSSTATE = 0"
    case "review": return "ZSTABILITY < 21 AND ZFSRSSTATE = 2"
    case "learning": return "ZSTABILITY < 21 AND ZFSRSSTATE IN (1, 3)"
    case "lapsed": return "ZLAPSES > 0"
    default: return nil
    }
  }

  /// Index-friendly upper bound for a prefix range query (same trick as LexiconStore).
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
}
