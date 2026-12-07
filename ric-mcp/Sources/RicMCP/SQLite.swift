import Foundation
import SQLite3

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

enum RicMCPError: Error, LocalizedError, Sendable {
  case fileNotFound(String)
  case openFailed(String)
  case queryFailed(String)
  case invalidArgument(String)

  var errorDescription: String? {
    switch self {
    case .fileNotFound(let path): return "Database file not found: \(path)"
    case .openFailed(let message): return "Could not open database read-only: \(message)"
    case .queryFailed(let message): return "SQLite query failed: \(message)"
    case .invalidArgument(let message): return "Invalid argument: \(message)"
    }
  }
}

/// Narrow value type for binding parameters into prepared statements.
enum SQLValue {
  case text(String)
  case int(Int)
  case double(Double)
  case null

  func bind(to statement: OpaquePointer, index: Int32) {
    switch self {
    case .text(let value):
      sqlite3_bind_text(statement, index, (value as NSString).utf8String, -1, sqliteTransient)
    case .int(let value):
      sqlite3_bind_int64(statement, index, Int64(value))
    case .double(let value):
      sqlite3_bind_double(statement, index, value)
    case .null:
      sqlite3_bind_null(statement, index)
    }
  }
}

/// A single result row. Only valid inside the closure passed to `ReadOnlyDatabase.query`.
struct Row {
  let statement: OpaquePointer

  func text(_ index: Int32) -> String? {
    guard let pointer = sqlite3_column_text(statement, index) else { return nil }
    return String(cString: pointer)
  }

  func string(_ index: Int32) -> String { text(index) ?? "" }
  func int(_ index: Int32) -> Int { Int(sqlite3_column_int64(statement, index)) }
  func int64(_ index: Int32) -> Int64 { sqlite3_column_int64(statement, index) }
  func double(_ index: Int32) -> Double { sqlite3_column_double(statement, index) }
  func isNull(_ index: Int32) -> Bool { sqlite3_column_type(statement, index) == SQLITE_NULL }

  func data(_ index: Int32) -> Data? {
    guard let pointer = sqlite3_column_blob(statement, index) else { return nil }
    return Data(bytes: pointer, count: Int(sqlite3_column_bytes(statement, index)))
  }

  func optionalDouble(_ index: Int32) -> Double? {
    isNull(index) ? nil : double(index)
  }

  func optionalInt(_ index: Int32) -> Int? {
    isNull(index) ? nil : int(index)
  }
}

/// Read-only SQLite connection. The connection never creates or writes a database file.
final class ReadOnlyDatabase {
  private final class Handle: @unchecked Sendable {
    let pointer: OpaquePointer
    init(_ pointer: OpaquePointer) { self.pointer = pointer }
    deinit { sqlite3_close(pointer) }
  }

  private let handle: Handle
  var pointer: OpaquePointer { handle.pointer }

  init(path: String) throws {
    guard FileManager.default.fileExists(atPath: path) else {
      throw RicMCPError.fileNotFound(path)
    }
    var raw: OpaquePointer?
    let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX
    let status = sqlite3_open_v2(path, &raw, flags, nil)
    if status != SQLITE_OK {
      let message = raw.map { String(cString: sqlite3_errmsg($0)) } ?? "SQLite returned \(status)"
      if let raw { sqlite3_close(raw) }
      throw RicMCPError.openFailed(message)
    }
    guard let raw else {
      throw RicMCPError.openFailed("Null SQLite handle")
    }
    handle = Handle(raw)
    // Read-only connections still need to wait for a writer to commit (WAL mode).
    _ = sqlite3_busy_timeout(pointer, 5_000)
  }

  func query(_ sql: String, bindings: [SQLValue] = [], _ body: (Row) throws -> Void) throws {
    var statement: OpaquePointer?
    guard sqlite3_prepare_v2(pointer, sql, -1, &statement, nil) == SQLITE_OK else {
      throw RicMCPError.queryFailed(lastErrorMessage())
    }
    defer { sqlite3_finalize(statement) }
    guard let statement else {
      throw RicMCPError.queryFailed("Empty statement")
    }
    for (offset, value) in bindings.enumerated() {
      value.bind(to: statement, index: Int32(offset + 1))
    }
    while true {
      let status = sqlite3_step(statement)
      if status == SQLITE_DONE { return }
      guard status == SQLITE_ROW else {
        throw RicMCPError.queryFailed(lastErrorMessage())
      }
      try body(Row(statement: statement))
    }
  }

  private func lastErrorMessage() -> String {
    String(cString: sqlite3_errmsg(pointer))
  }
}

enum CoreDataDate {
  /// CoreData / SwiftData store dates as seconds since 2001-01-01T00:00:00Z.
  static func date(from referenceSeconds: Double) -> Date {
    Date(timeIntervalSinceReferenceDate: referenceSeconds)
  }

  static func iso8601(_ referenceSeconds: Double?) -> String? {
    guard let referenceSeconds else { return nil }
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime]
    formatter.timeZone = TimeZone(secondsFromGMT: 0)
    return formatter.string(from: date(from: referenceSeconds))
  }

  static func referenceSeconds(from date: Date) -> Double {
    date.timeIntervalSinceReferenceDate
  }
}
