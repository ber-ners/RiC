import Darwin
import Foundation
import SQLite3

enum RiCLearningSchema {
  static let supportedVersion = "1.0.0"
  static let requiredTables = ["ZVOCABULARY", "ZCAPTURE", "ZREVIEWLOG", "ZLEXICONSOURCE", "ZSTUDYSESSION"]
  static let requiredEntityKeys = ["Vocabulary", "Capture", "ReviewLog", "LexiconSource", "StudySession"]
}

enum RiCLexiconSchema {
  static let supportedUserVersion = 1
  static let requiredTables = ["lexicon_entries", "lexicon_transitions"]
  static let requiredTransitionColumns = ["source_id", "kind", "backup_id", "staged_id", "phase", "expected_count", "expected_imported_at"]
}

enum RiCDatabaseValidator {
  private static func sqliteMessage(_ db: OpaquePointer?) -> String {
    guard let db, let raw = sqlite3_errmsg(db) else { return "Unknown SQLite error" }
    return String(cString: raw)
  }

  private static func openReadOnly(_ url: URL) throws -> OpaquePointer {
    var db: OpaquePointer?
    let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX
    let status = sqlite3_open_v2(url.path, &db, flags, nil)
    if status != SQLITE_OK {
      let message = sqliteMessage(db)
      if let db { sqlite3_close(db) }
      switch status {
      case SQLITE_BUSY, SQLITE_LOCKED:
        throw RiCDataError.databaseLocked(path: url.path, detail: message)
      case SQLITE_CORRUPT, SQLITE_NOTADB:
        throw RiCDataError.corruptDatabase(path: url.path, detail: message)
      default:
        throw RiCDataError.corruptDatabase(path: url.path, detail: "SQLite open error \(status): \(message)")
      }
    }
    guard let opened = db else {
      throw RiCDataError.corruptDatabase(path: url.path, detail: "Null SQLite handle")
    }
    sqlite3_busy_timeout(opened, 3_000)
    return opened
  }

  private static func tableNames(_ db: OpaquePointer) throws -> Set<String> {
    var stmt: OpaquePointer?
    guard sqlite3_prepare_v2(db, "SELECT name FROM sqlite_master WHERE type = 'table';", -1, &stmt, nil) == SQLITE_OK else {
      let message = sqliteMessage(db)
      sqlite3_finalize(stmt)
      throw RiCDataError.corruptDatabase(path: "", detail: "Unable to inspect tables: \(message)")
    }
    defer { sqlite3_finalize(stmt) }
    var names = Set<String>()
    while sqlite3_step(stmt) == SQLITE_ROW {
      if let text = sqlite3_column_text(stmt, 0) {
        names.insert(String(cString: text))
      }
    }
    return names
  }

  private static func columns(_ db: OpaquePointer, table: String) -> Set<String> {
    var stmt: OpaquePointer?
    guard sqlite3_prepare_v2(db, "PRAGMA table_info(\(table));", -1, &stmt, nil) == SQLITE_OK else {
      sqlite3_finalize(stmt)
      return []
    }
    defer { sqlite3_finalize(stmt) }
    var result = Set<String>()
    while sqlite3_step(stmt) == SQLITE_ROW {
      if let text = sqlite3_column_text(stmt, 1) {
        result.insert(String(cString: text))
      }
    }
    return result
  }

  private static func quickCheck(_ db: OpaquePointer) throws {
    var stmt: OpaquePointer?
    let prep = sqlite3_prepare_v2(db, "PRAGMA quick_check(1);", -1, &stmt, nil)
    guard prep == SQLITE_OK else {
      let message = sqliteMessage(db)
      sqlite3_finalize(stmt)
      throw RiCDataError.corruptDatabase(path: "", detail: "quick_check failed: \(message)")
    }
    defer { sqlite3_finalize(stmt) }
    let step = sqlite3_step(stmt)
    guard step == SQLITE_ROW,
          let raw = sqlite3_column_text(stmt, 0),
          String(cString: raw).lowercased() == "ok" else {
      let detail = sqliteMessage(db)
      throw RiCDataError.corruptDatabase(path: "", detail: "quick_check reported: \(detail)")
    }
  }

  @discardableResult
  static func validateLearningDatabase(at url: URL) throws -> String {
    guard FileManager.default.fileExists(atPath: url.path) else {
      throw RiCDataError.databaseNotInitialized(path: url.path)
    }
    let db: OpaquePointer
    do {
      db = try openReadOnly(url)
    } catch let error as RiCDataError {
      throw errorWithPath(error, path: url.path)
    }
    defer { sqlite3_close(db) }

    do {
      try quickCheck(db)
      let tables = try tableNames(db)
      let missingTables = Set(RiCLearningSchema.requiredTables).subtracting(tables)
      guard missingTables.isEmpty else {
        throw RiCDataError.schemaIncompatible(
          path: url.path,
          detail: "Missing required tables: \(missingTables.sorted().joined(separator: ", "))"
        )
      }

      var stmt: OpaquePointer?
      guard sqlite3_prepare_v2(db, "SELECT Z_PLIST FROM Z_METADATA LIMIT 1;", -1, &stmt, nil) == SQLITE_OK else {
        let message = sqliteMessage(db)
        sqlite3_finalize(stmt)
        throw RiCDataError.schemaIncompatible(path: url.path, detail: "Unable to read SwiftData metadata: \(message)")
      }
      defer { sqlite3_finalize(stmt) }
      guard sqlite3_step(stmt) == SQLITE_ROW,
            let blob = sqlite3_column_blob(stmt, 0) else {
        throw RiCDataError.schemaIncompatible(path: url.path, detail: "Missing SwiftData Z_METADATA record")
      }
      let byteCount = Int(sqlite3_column_bytes(stmt, 0))
      let data = Data(bytes: blob, count: byteCount)
      guard let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
            let dictionary = plist as? [String: Any] else {
        throw RiCDataError.corruptDatabase(path: url.path, detail: "SwiftData metadata plist is unreadable")
      }
      let identifiers = dictionary["NSStoreModelVersionIdentifiers"] as? [String] ?? []
      guard identifiers == [RiCLearningSchema.supportedVersion] else {
        throw RiCDataError.schemaIncompatible(
          path: url.path,
          detail: "Unsupported SwiftData model version(s): \(identifiers.isEmpty ? "<none>" : identifiers.joined(separator: ", ")); this CLI supports \(RiCLearningSchema.supportedVersion)"
        )
      }
      let storeType = dictionary["NSStoreType"] as? String
      guard storeType == "SQLite" else {
        throw RiCDataError.schemaIncompatible(path: url.path, detail: "Unexpected store type: \(storeType ?? "<none>")")
      }
      let hashes = dictionary["NSStoreModelVersionHashes"] as? [String: Any] ?? [:]
      let expected = Set(RiCLearningSchema.requiredEntityKeys)
      let actual = Set(hashes.keys)
      guard actual == expected else {
        throw RiCDataError.schemaIncompatible(
          path: url.path,
          detail: "Entity set does not match LearningSchemaV1 (found: \(actual.sorted().joined(separator: ", ")))"
        )
      }
      return RiCLearningSchema.supportedVersion
    } catch let error as RiCDataError {
      throw errorWithPath(error, path: url.path)
    }
  }

  @discardableResult
  static func validateLexiconDatabase(at url: URL) throws -> Int {
    guard FileManager.default.fileExists(atPath: url.path) else {
      throw RiCDataError.databaseNotInitialized(path: url.path)
    }
    let db: OpaquePointer
    do {
      db = try openReadOnly(url)
    } catch let error as RiCDataError {
      throw errorWithPath(error, path: url.path)
    }
    defer { sqlite3_close(db) }

    do {
      try quickCheck(db)
      let tables = try tableNames(db)
      let missing = Set(RiCLexiconSchema.requiredTables).subtracting(tables)
      guard missing.isEmpty else {
        throw RiCDataError.schemaIncompatible(
          path: url.path,
          detail: "Missing required lexicon tables: \(missing.sorted().joined(separator: ", "))"
        )
      }
      var stmt: OpaquePointer?
      guard sqlite3_prepare_v2(db, "PRAGMA user_version;", -1, &stmt, nil) == SQLITE_OK else {
        throw RiCDataError.schemaIncompatible(path: url.path, detail: "Unable to read lexicon schema version")
      }
      var version = 0
      if sqlite3_step(stmt) == SQLITE_ROW { version = Int(sqlite3_column_int64(stmt, 0)) }
      sqlite3_finalize(stmt)
      guard version == RiCLexiconSchema.supportedUserVersion else {
        let detail: String
        if version > RiCLexiconSchema.supportedUserVersion {
          detail = "Lexicon schema version \(version) is newer than supported version \(RiCLexiconSchema.supportedUserVersion)"
        } else {
          detail = "Lexicon schema version \(version) requires a migration; open RiC once before using this CLI"
        }
        throw RiCDataError.schemaIncompatible(path: url.path, detail: detail)
      }
      let transitionColumns = columns(db, table: "lexicon_transitions")
      let missingColumns = Set(RiCLexiconSchema.requiredTransitionColumns).subtracting(transitionColumns)
      guard missingColumns.isEmpty else {
        throw RiCDataError.schemaIncompatible(
          path: url.path,
          detail: "lexicon_transitions is missing columns: \(missingColumns.sorted().joined(separator: ", "))"
        )
      }
      return version
    } catch let error as RiCDataError {
      throw errorWithPath(error, path: url.path)
    }
  }

  private static func errorWithPath(_ error: RiCDataError, path: String) -> RiCDataError {
    switch error {
    case .corruptDatabase(let existing, let detail):
      return .corruptDatabase(path: existing.isEmpty ? path : existing, detail: detail)
    case .schemaIncompatible(let existing, let detail):
      return .schemaIncompatible(path: existing.isEmpty ? path : existing, detail: detail)
    case .databaseLocked(let existing, let detail):
      return .databaseLocked(path: existing.isEmpty ? path : existing, detail: detail)
    default:
      return error
    }
  }
}

// MARK: - Read-only inspection

public enum RiCStoreInspector {
  public static func defaultDataDirectory(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
    if let override = environment["RIC_DATA_DIR"]?.trimmingCharacters(in: .whitespacesAndNewlines), !override.isEmpty {
      return URL(fileURLWithPath: (override as NSString).expandingTildeInPath, isDirectory: true)
    }
    let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
      ?? URL(fileURLWithPath: NSHomeDirectory()).appending(path: "Library/Application Support", directoryHint: .isDirectory)
    return base.appending(path: "LexiContext", directoryHint: .isDirectory)
  }

  public static func inspect(dataDirectory: URL) -> RiCStoreInspection {
    let fm = FileManager.default
    let learningURL = dataDirectory.appending(path: "Learning.sqlite")
    let lexiconURL = dataDirectory.appending(path: "Lexicon.sqlite")
    let learningExists = fm.fileExists(atPath: learningURL.path)
    let lexiconExists = fm.fileExists(atPath: lexiconURL.path)

    var learningValid = false
    var lexiconValid = false
    var learningSchemaVersion: String?
    var lexiconSchemaVersion: Int?
    var learningProblem: String?
    var lexiconProblem: String?
    var learningProblemCode: String?
    var lexiconProblemCode: String?

    if learningExists {
      do {
        learningSchemaVersion = try RiCDatabaseValidator.validateLearningDatabase(at: learningURL)
        learningValid = true
      } catch let error as RiCDataError {
        learningProblem = error.localizedDescription
        learningProblemCode = error.code
      } catch {
        learningProblem = error.localizedDescription
        learningProblemCode = "CORRUPT_DATABASE"
      }
    } else {
      learningProblem = "Learning.sqlite does not exist"
      learningProblemCode = "DATABASE_NOT_INITIALIZED"
    }

    if lexiconExists {
      do {
        lexiconSchemaVersion = try RiCDatabaseValidator.validateLexiconDatabase(at: lexiconURL)
        lexiconValid = true
      } catch let error as RiCDataError {
        lexiconProblem = error.localizedDescription
        lexiconProblemCode = error.code
      } catch {
        lexiconProblem = error.localizedDescription
        lexiconProblemCode = "CORRUPT_DATABASE"
      }
    } else {
      lexiconProblem = "Lexicon.sqlite does not exist"
      lexiconProblemCode = "DATABASE_NOT_INITIALIZED"
    }

    var vocabularyCount: Int?
    var captureCount: Int?
    var reviewLogCount: Int?
    var lexiconSourceCount: Int?
    var studySessionCount: Int?
    var lexiconEntryCount: Int?

    if learningValid {
      let counts = readLearningCounts(at: learningURL)
      vocabularyCount = counts.vocabulary
      captureCount = counts.capture
      reviewLogCount = counts.reviewLog
      lexiconSourceCount = counts.lexiconSource
      studySessionCount = counts.studySession
    }
    if lexiconValid {
      lexiconEntryCount = readScalarCount(at: lexiconURL, sql: "SELECT COUNT(*) FROM lexicon_entries;")
    }

    let directoryExists = fm.fileExists(atPath: dataDirectory.path, isDirectory: nil)
    let directoryWritable = directoryExists && fm.isWritableFile(atPath: dataDirectory.path)
    let lockURL = dataDirectory.appending(path: ".ric-write.lock")
    let lockExists = fm.fileExists(atPath: lockURL.path)
    let lockHeld = lockExists ? isWriteLockHeld(at: lockURL) : false
    let pendingTransitions = lexiconValid
      ? readScalarCount(at: lexiconURL, sql: "SELECT COUNT(*) FROM lexicon_transitions;")
      : nil

    var warnings: [String] = []
    if !directoryExists {
      warnings.append("Data directory does not exist; run `ric init` or launch RiC once.")
    } else if !directoryWritable {
      warnings.append("Data directory is not writable; write commands will fail.")
    }
    if !learningValid, let learningProblem {
      warnings.append("Learning.sqlite: \(learningProblem)")
    }
    if !lexiconValid, let lexiconProblem {
      warnings.append("Lexicon.sqlite: \(lexiconProblem)")
    }
    if lockHeld {
      warnings.append("Another ric writer currently holds the CLI write lock.")
    }
    if let pendingTransitions, pendingTransitions > 0 {
      warnings.append("\(pendingTransitions) pending lexicon transition(s); the next write reconciles them.")
    }
    if directoryExists, let entries = try? fm.contentsOfDirectory(atPath: dataDirectory.path) {
      let staleStaging = entries.filter { $0.hasPrefix(".ric-backup-") }.count
      if staleStaging > 0 {
        warnings.append("\(staleStaging) leftover backup staging director\(staleStaging == 1 ? "y" : "ies") found in the data directory.")
      }
    }

    return RiCStoreInspection(
      dataDirectory: dataDirectory.path,
      learningDatabasePath: learningURL.path,
      lexiconDatabasePath: lexiconURL.path,
      learningExists: learningExists,
      lexiconExists: lexiconExists,
      initialized: learningValid && lexiconValid,
      valid: learningValid && lexiconValid,
      learningValid: learningValid,
      lexiconValid: lexiconValid,
      learningSchemaVersion: learningSchemaVersion,
      lexiconSchemaVersion: lexiconSchemaVersion,
      learningProblem: learningProblem,
      lexiconProblem: lexiconProblem,
      learningProblemCode: learningProblemCode,
      lexiconProblemCode: lexiconProblemCode,
      vocabularyCount: vocabularyCount,
      captureCount: captureCount,
      reviewLogCount: reviewLogCount,
      lexiconSourceCount: lexiconSourceCount,
      studySessionCount: studySessionCount,
      lexiconEntryCount: lexiconEntryCount,
      dataDirectoryExists: directoryExists,
      dataDirectoryWritable: directoryWritable,
      writeLockPath: lockURL.path,
      writeLockExists: lockExists,
      writeLockHeld: lockHeld,
      pendingLexiconTransitions: pendingTransitions,
      warnings: warnings
    )
  }

  private static func isWriteLockHeld(at url: URL) -> Bool {
    let descriptor = open(url.path, O_RDONLY)
    guard descriptor >= 0 else { return false }
    defer { close(descriptor) }
    if flock(descriptor, LOCK_EX | LOCK_NB) == 0 {
      _ = flock(descriptor, LOCK_UN)
      return false
    }
    return errno == EWOULDBLOCK || errno == EAGAIN
  }

  private static func readLearningCounts(at url: URL) -> (vocabulary: Int?, capture: Int?, reviewLog: Int?, lexiconSource: Int?, studySession: Int?) {
    var db: OpaquePointer?
    guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK, let db else {
      if let db { sqlite3_close(db) }
      return (nil, nil, nil, nil, nil)
    }
    defer { sqlite3_close(db) }
    return (
      readCount(db, table: "ZVOCABULARY"),
      readCount(db, table: "ZCAPTURE"),
      readCount(db, table: "ZREVIEWLOG"),
      readCount(db, table: "ZLEXICONSOURCE"),
      readCount(db, table: "ZSTUDYSESSION")
    )
  }

  private static func readCount(_ db: OpaquePointer, table: String) -> Int? {
    var stmt: OpaquePointer?
    guard sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM \(table);", -1, &stmt, nil) == SQLITE_OK else {
      sqlite3_finalize(stmt)
      return nil
    }
    defer { sqlite3_finalize(stmt) }
    guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
    return Int(sqlite3_column_int64(stmt, 0))
  }

  private static func readScalarCount(at url: URL, sql: String) -> Int? {
    var db: OpaquePointer?
    guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK, let db else {
      if let db { sqlite3_close(db) }
      return nil
    }
    defer { sqlite3_close(db) }
    var stmt: OpaquePointer?
    guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
      sqlite3_finalize(stmt)
      return nil
    }
    defer { sqlite3_finalize(stmt) }
    guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
    return Int(sqlite3_column_int64(stmt, 0))
  }
}

// MARK: - CLI write serializer lock

public final class RiCFileLock {
  private var descriptor: Int32

  public init(url: URL, timeout: TimeInterval = 10) throws {
    descriptor = open(url.path, O_CREAT | O_RDWR, S_IRUSR | S_IWUSR)
    guard descriptor >= 0 else {
      throw RiCDataError.writeFailed("Unable to open write lock at \(url.path) (errno \(errno))")
    }
    let deadline = Date().addingTimeInterval(timeout)
    while true {
      if flock(descriptor, LOCK_EX | LOCK_NB) == 0 {
        return
      }
      if errno != EWOULDBLOCK && errno != EAGAIN {
        let code = errno
        close(descriptor)
        descriptor = -1
        throw RiCDataError.writeFailed("Unable to acquire write lock at \(url.path) (errno \(code))")
      }
      if Date() >= deadline {
        close(descriptor)
        descriptor = -1
        throw RiCDataError.databaseLocked(path: url.path, detail: "Timed out waiting for another RiC CLI writer")
      }
      usleep(50_000)
    }
  }

  deinit {
    if descriptor >= 0 {
      flock(descriptor, LOCK_UN)
      close(descriptor)
    }
  }
}

// MARK: - Verified backups

enum RiCBackupManager {
  private static let prefixes: [(prefix: String, kind: String)] = [
    ("Learning.sqlite.manual-", "manual"),
    ("Learning.sqlite.pre-restore-", "preRestore"),
    ("Learning.sqlite.corrupted-", "corrupted")
  ]

  static func list(in directory: URL) -> [BackupDTO] {
    guard let entries = try? FileManager.default.contentsOfDirectory(
      at: directory,
      includingPropertiesForKeys: [.contentModificationDateKey, .creationDateKey, .fileSizeKey],
      options: [.skipsHiddenFiles]
    ) else { return [] }
    return entries.compactMap { url -> BackupDTO? in
      let name = url.lastPathComponent
      if name.hasSuffix("-wal") || name.hasSuffix("-shm") { return nil }
      guard let kind = prefixes.first(where: { name.hasPrefix($0.prefix) })?.kind else { return nil }
      let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .creationDateKey, .fileSizeKey])
      let date = values?.contentModificationDate ?? values?.creationDate ?? .distantPast
      var size = Int64(values?.fileSize ?? 0)
      for suffix in ["-wal", "-shm"] {
        let sidecar = URL(fileURLWithPath: url.path + suffix)
        size += Int64((try? sidecar.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
      }
      return BackupDTO(fileName: name, path: url.path, kind: kind, createdAt: date, sizeBytes: size)
    }.sorted { $0.createdAt > $1.createdAt }
  }

  static func createManualBackup(in directory: URL) throws -> BackupDTO {
    let fm = FileManager.default
    let source = directory.appending(path: "Learning.sqlite")
    try RiCDatabaseValidator.validateLearningDatabase(at: source)
    guard fm.fileExists(atPath: source.path) else {
      throw RiCDataError.databaseNotInitialized(path: source.path)
    }
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "yyyyMMdd-HHmmss"
    let stamp = formatter.string(from: .now)
    var name = "Learning.sqlite.manual-\(stamp)"
    var destination = directory.appending(path: name)
    var suffix = 2
    while fm.fileExists(atPath: destination.path) {
      name = "Learning.sqlite.manual-\(stamp)-\(suffix)"
      destination = directory.appending(path: name)
      suffix += 1
    }

    let stageDirectory = directory.appending(path: ".ric-backup-\(UUID().uuidString)", directoryHint: .isDirectory)
    try fm.createDirectory(at: stageDirectory, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: stageDirectory) }
    let staged = stageDirectory.appending(path: "VerifiedBackup.sqlite")
    try makeVerifiedSQLiteCopy(from: source, to: staged)
    guard !fm.fileExists(atPath: destination.path) else {
      throw RiCDataError.writeFailed("Backup destination already exists: \(destination.path)")
    }
    try fm.moveItem(at: staged, to: destination)
    let now = Date.now
    try? fm.setAttributes([.modificationDate: now], ofItemAtPath: destination.path)
    let size = Int64((try? destination.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
    return BackupDTO(fileName: name, path: destination.path, kind: "manual", createdAt: now, sizeBytes: size)
  }

  private static func makeVerifiedSQLiteCopy(from source: URL, to destination: URL) throws {
    func check(_ code: Int32, expected: Int32 = SQLITE_OK) throws {
      guard code == expected else {
        throw RiCDataError.writeFailed("SQLite backup operation failed with code \(code)")
      }
    }
    var input: OpaquePointer?
    var output: OpaquePointer?
    defer {
      if let output { sqlite3_close(output) }
      if let input { sqlite3_close(input) }
    }
    let openInput = sqlite3_open_v2(source.path, &input, SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX, nil)
    if openInput == SQLITE_BUSY || openInput == SQLITE_LOCKED {
      throw RiCDataError.databaseLocked(path: source.path, detail: "Database is busy while creating backup")
    }
    try check(openInput)
    if let input { sqlite3_busy_timeout(input, 5_000) }
    try check(sqlite3_open_v2(destination.path, &output, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil))
    guard let output, let input, let backup = sqlite3_backup_init(output, "main", input, "main") else {
      throw RiCDataError.writeFailed("Unable to initialize SQLite online backup")
    }
    let pageSize: Int32 = 4096
    let maxRetries = 100
    var retries = 0
    var stepResult = SQLITE_OK
    backupLoop: while true {
      let code = sqlite3_backup_step(backup, pageSize)
      switch code {
      case SQLITE_OK:
        continue
      case SQLITE_DONE:
        stepResult = code
        break backupLoop
      case SQLITE_BUSY, SQLITE_LOCKED:
        retries += 1
        guard retries <= maxRetries else {
          stepResult = code
          break backupLoop
        }
        usleep(50_000)
      default:
        stepResult = code
        break backupLoop
      }
    }
    let finish = sqlite3_backup_finish(backup)
    if stepResult == SQLITE_BUSY || stepResult == SQLITE_LOCKED {
      throw RiCDataError.databaseLocked(path: source.path, detail: "Database is busy while creating backup")
    }
    try check(stepResult, expected: SQLITE_DONE)
    try check(finish)
    try check(sqlite3_exec(output, "PRAGMA journal_mode = DELETE;", nil, nil, nil))
    var stmt: OpaquePointer?
    defer { sqlite3_finalize(stmt) }
    try check(sqlite3_prepare_v2(output, "PRAGMA quick_check(1);", -1, &stmt, nil))
    try check(sqlite3_step(stmt), expected: SQLITE_ROW)
    guard let value = sqlite3_column_text(stmt, 0), String(cString: value) == "ok" else {
      throw RiCDataError.corruptDatabase(path: source.path, detail: "Backup quick_check failed")
    }
    let previous = sqlite3_finalize(stmt)
    stmt = nil
    try check(previous)
    try check(sqlite3_prepare_v2(
      output,
      "SELECT 1 FROM Z_METADATA, ZVOCABULARY, ZCAPTURE, ZREVIEWLOG, ZLEXICONSOURCE, ZSTUDYSESSION LIMIT 0;",
      -1, &stmt, nil
    ))
  }
}
