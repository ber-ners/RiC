import Foundation
import LexiContextCore

public enum CLIVersion {
  public static let current = "0.3.0"
  public static let commandSchemaVersion = 1
}

public enum CLIExitCode {
  public static let success: Int32 = 0
  public static let internalError: Int32 = 1
  public static let usage: Int32 = 2
  public static let notFound: Int32 = 3
  public static let dataUnavailable: Int32 = 4
  public static let conflict: Int32 = 5
  public static let writeFailed: Int32 = 6
}

public struct RiCCLIError: Error, Sendable {
  public let code: String
  public let message: String
  public let hint: String?
  public let details: String?
  public let exitCode: Int32

  public init(
    code: String,
    message: String,
    hint: String? = nil,
    details: String? = nil,
    exitCode: Int32
  ) {
    self.code = code
    self.message = message
    self.hint = hint
    self.details = details
    self.exitCode = exitCode
  }

  public static func invalidArgument(_ message: String, hint: String? = nil) -> RiCCLIError {
    RiCCLIError(code: "INVALID_ARGUMENT", message: message, hint: hint, exitCode: CLIExitCode.usage)
  }

  public static func missingArgument(_ message: String, hint: String? = nil) -> RiCCLIError {
    RiCCLIError(code: "MISSING_ARGUMENT", message: message, hint: hint, exitCode: CLIExitCode.usage)
  }

  public static func unknownCommand(_ command: String) -> RiCCLIError {
    RiCCLIError(
      code: "UNKNOWN_COMMAND",
      message: "Unknown command: \(command)",
      hint: "Run `ric --help` for commands or `ric schema` for machine-readable metadata.",
      exitCode: CLIExitCode.usage
    )
  }

  public static func confirmationRequired(command: String) -> RiCCLIError {
    RiCCLIError(
      code: "CONFIRMATION_REQUIRED",
      message: "\(command) is destructive and requires explicit confirmation.",
      hint: "Re-run with --yes after reviewing the target, or use --dry-run to preview.",
      exitCode: CLIExitCode.usage
    )
  }

  public static func fileNameNotFound(_ path: String) -> RiCCLIError {
    RiCCLIError(
      code: "NOT_FOUND",
      message: "File not found: \(path)",
      hint: "Check the path, or pass `-` if the command supports standard input.",
      exitCode: CLIExitCode.notFound
    )
  }

  public static func from(_ error: Error) -> RiCCLIError {
    if let cliError = error as? RiCCLIError { return cliError }
    if let dataError = error as? RiCDataError {
      let exitCode: Int32
      switch dataError {
      case .notFound:
        exitCode = CLIExitCode.notFound
      case .invalidArgument:
        exitCode = CLIExitCode.usage
      case .databaseNotInitialized, .corruptDatabase, .schemaIncompatible, .lexiconUnavailable:
        exitCode = CLIExitCode.dataUnavailable
      case .databaseLocked, .readOnlySession:
        exitCode = CLIExitCode.conflict
      case .writeFailed:
        exitCode = CLIExitCode.writeFailed
      }
      return RiCCLIError(
        code: dataError.code,
        message: dataError.errorDescription ?? String(describing: dataError),
        hint: dataError.hint,
        exitCode: exitCode
      )
    }
    return RiCCLIError(
      code: "INTERNAL_ERROR",
      message: error.localizedDescription,
      hint: "Retry once; if the problem persists, run `ric doctor` and include the output in a bug report.",
      exitCode: CLIExitCode.internalError
    )
  }
}

// MARK: - JSON encoding / output

enum CLIJSON {
  static let encoder: JSONEncoder = {
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    return encoder
  }()

  static func object<T: Encodable>(_ value: T) throws -> Any {
    let data = try encoder.encode(value)
    return try JSONSerialization.jsonObject(with: data, options: [])
  }

  static func parseObject(_ data: Data) throws -> Any {
    try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
  }

  static func serialize(_ object: Any, pretty: Bool) throws -> String {
    guard JSONSerialization.isValidJSONObject(object) else {
      throw RiCCLIError(
        code: "INTERNAL_ERROR",
        message: "Could not serialize command output as JSON.",
        exitCode: CLIExitCode.internalError
      )
    }
    var options: JSONSerialization.WritingOptions = [.sortedKeys, .withoutEscapingSlashes]
    if pretty { options.insert(.prettyPrinted) }
    let data = try JSONSerialization.data(withJSONObject: object, options: options)
    return String(decoding: data, as: UTF8.self)
  }

  static func successEnvelope(command: String, data: Any, pretty: Bool) throws -> String {
    let envelope: [String: Any] = [
      "ok": true,
      "command": command,
      "data": data
    ]
    return try serialize(envelope, pretty: pretty)
  }

  static func errorEnvelope(command: String?, error: RiCCLIError, pretty: Bool) throws -> String {
    var errorObject: [String: Any] = [
      "code": error.code,
      "message": error.message
    ]
    if let hint = error.hint { errorObject["hint"] = hint }
    if let details = error.details { errorObject["details"] = details }
    var envelope: [String: Any] = [
      "ok": false,
      "error": errorObject
    ]
    if let command { envelope["command"] = command }
    return try serialize(envelope, pretty: pretty)
  }
}

// MARK: - Date helpers

enum CLIDate {
  static func parse(_ raw: String, option: String) throws -> Date {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.lowercased() == "now" { return Date() }
    let isoFormatter = ISO8601DateFormatter()
    isoFormatter.formatOptions = [.withInternetDateTime]
    if let date = isoFormatter.date(from: trimmed) { return date }
    let fractionalFormatter = ISO8601DateFormatter()
    fractionalFormatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    if let date = fractionalFormatter.date(from: trimmed) { return date }
    let dayFormatter = DateFormatter()
    dayFormatter.locale = Locale(identifier: "en_US_POSIX")
    dayFormatter.timeZone = .current
    dayFormatter.dateFormat = "yyyy-MM-dd"
    if let date = dayFormatter.date(from: trimmed) { return date }
    if let epoch = TimeInterval(trimmed) { return Date(timeIntervalSince1970: epoch) }
    throw RiCCLIError.invalidArgument(
      "--\(option) expects ISO-8601 (e.g. 2026-12-17T09:30:00Z), YYYY-MM-DD, epoch seconds, or `now`; got `\(raw)`."
    )
  }
}

// MARK: - Field projection

enum CLIFieldProjection {
  private static let collectionArrayKeys: Set<String> = [
    "records", "entries", "cards", "backups", "lexicons", "sources", "matches", "results"
  ]

  final class Node {
    var children: [String: Node] = [:]
    var isLeaf = false
  }

  static func makeTree(_ paths: [String]) -> Node {
    let root = Node()
    for rawPath in paths {
      let parts = rawPath.split(separator: ".").map(String.init).filter { !$0.isEmpty }
      guard !parts.isEmpty else { continue }
      var node = root
      for (index, part) in parts.enumerated() {
        let child = node.children[part] ?? Node()
        node.children[part] = child
        node = child
        if index == parts.count - 1 { node.isLeaf = true }
      }
    }
    return root
  }

  static func apply(_ value: Any, paths: [String]) -> Any {
    guard !paths.isEmpty else { return value }
    let root = makeTree(paths)
    guard !root.children.isEmpty else { return value }
    return project(value, node: root)
  }

  private static func project(_ value: Any, node: Node) -> Any {
    if let dictionary = value as? [String: Any] {
      return projectObject(dictionary, node: node)
    }
    if let array = value as? [Any] {
      return array.map { project($0, node: node) }
    }
    return value
  }

  private static func projectObject(_ object: [String: Any], node: Node) -> Any {
    let directKeys = node.children.keys.filter { object[$0] != nil }
    if !directKeys.isEmpty {
      var result: [String: Any] = [:]
      for key in directKeys {
        guard let child = node.children[key], let value = object[key] else { continue }
        if child.children.isEmpty {
          result[key] = value
        } else {
          result[key] = project(value, node: child)
        }
      }
      return result
    }

    let arrays = object.compactMapValues { $0 as? [Any] }
    guard !arrays.isEmpty else { return [:] }
    let isCollectionEnvelope = object.contains { key, value in
      collectionArrayKeys.contains(key) && value is [Any]
    }
    guard isCollectionEnvelope else { return [:] }
    var result: [String: Any] = [:]
    for (key, value) in object {
      if let array = value as? [Any] {
        let containsObjects = array.contains { $0 is [String: Any] }
        result[key] = containsObjects ? array.map { project($0, node: node) } : array
      } else {
        result[key] = value
      }
    }
    return result
  }
}

// MARK: - Batch item model

struct CLIBatchRequest {
  let command: String
  let argv: [String]
}
