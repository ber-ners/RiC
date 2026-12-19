import CoreFoundation
import Darwin
import Foundation
import LexiContextCore

public struct RiCInvocationResult: Sendable {
  public let exitCode: Int32
  public let stdout: String
  public let stderr: String

  public init(exitCode: Int32, stdout: String, stderr: String) {
    self.exitCode = exitCode
    self.stdout = stdout
    self.stderr = stderr
  }
}

enum CLIRunnerSupport {
  static func result(_ exitCode: Int32, _ stdout: String, _ stderr: String = "") -> RiCInvocationResult {
    RiCInvocationResult(exitCode: exitCode, stdout: stdout, stderr: stderr)
  }

  static func resolveDataDirectory(
    override: String?,
    environment: [String: String],
    currentDirectory: URL
  ) -> URL {
    if let override = override?.trimmingCharacters(in: .whitespacesAndNewlines), !override.isEmpty {
      return CLICommandHandlers.resolvePath(override, currentDirectory: currentDirectory)
    }
    let defaultURL = RiCStoreInspector.defaultDataDirectory(environment: environment)
    if defaultURL.path.hasPrefix("/") {
      return defaultURL.standardizedFileURL
    }
    return defaultURL
  }

  static func ensureDataDirectoryExists(_ url: URL) throws {
    var isDirectory: ObjCBool = false
    guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue else {
      throw RiCDataError.databaseNotInitialized(path: url.appending(path: "Learning.sqlite").path)
    }
  }

  static func acquireWriteLock(dataDirectory: URL) throws -> RiCFileLock {
    try ensureDataDirectoryExists(dataDirectory)
    return try RiCFileLock(url: dataDirectory.appending(path: ".ric-write.lock"))
  }

  static func postExternalChangeNotification() {
    DistributedNotificationCenter.default().postNotificationName(
      Notification.Name(RiCCompatibility.externalDataChangeNotification),
      object: nil,
      userInfo: nil,
      deliverImmediately: true
    )
  }

  static func errorObject(_ error: RiCCLIError) -> [String: Any] {
    var object: [String: Any] = [
      "code": error.code,
      "message": error.message
    ]
    if let hint = error.hint { object["hint"] = hint }
    if let details = error.details { object["details"] = details }
    return object
  }

  static func isJSONBool(_ value: Any) -> Bool {
    guard let number = value as? NSNumber else { return false }
    return CFGetTypeID(number) == CFBooleanGetTypeID()
  }

  static func numberString(_ number: NSNumber) -> String {
    let doubleValue = number.doubleValue
    if doubleValue.truncatingRemainder(dividingBy: 1) == 0,
       doubleValue >= Double(Int64.min), doubleValue <= Double(Int64.max) {
      return String(number.int64Value)
    }
    return String(doubleValue)
  }
}

@MainActor
final class CLIDatabaseSession {
  let dataDirectory: URL
  let access: RiCAccess
  private var lock: RiCFileLock?
  private var database: RiCDatabase?

  init(dataDirectory: URL, writable: Bool) throws {
    self.dataDirectory = dataDirectory
    if writable {
      self.access = .readWrite
      self.lock = try CLIRunnerSupport.acquireWriteLock(dataDirectory: dataDirectory)
    } else {
      self.access = .readOnly
      self.lock = nil
    }
  }

  func databaseInstance() async throws -> RiCDatabase {
    if let database { return database }
    let opened = try RiCDatabase(dataDirectory: dataDirectory, access: access, stores: .both)
    if access == .readWrite {
      try await opened.prepareForWrite()
    }
    database = opened
    return opened
  }

  func releaseLock() {
    lock = nil
  }
}

struct CLIPreparedBatchItem {
  let index: Int
  let rawCommand: String
  let spec: CLICommandSpec?
  let parsed: ParsedCLIArguments?
  let error: RiCCLIError?
  let willWrite: Bool
}

public enum RiCCommandRunner {
  @MainActor
  public static func run(
    arguments: [String],
    environment: [String: String] = ProcessInfo.processInfo.environment,
    currentDirectory: URL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath),
    readInput: @escaping @Sendable () -> Data = { FileHandle.standardInput.readDataToEndOfFile() }
  ) async -> RiCInvocationResult {
    let stdoutIsTTY = isatty(STDOUT_FILENO) == 1
    var errorCommand: String?
    var prettyOutput = stdoutIsTTY

    do {
      var leading: [String] = []
      var index = 0
      var rootHelp = false
      var rootVersion = false
      var rootSchema = false

      while index < arguments.count {
        let token = arguments[index]
        if token == "--help" || token == "-h" {
          rootHelp = true
          index += 1
          continue
        }
        if token == "--version" || token == "-V" {
          rootVersion = true
          index += 1
          continue
        }
        if token == "--schema" {
          rootSchema = true
          index += 1
          continue
        }
        if token == "--data-dir" || token == "--fields" {
          guard index + 1 < arguments.count else {
            throw RiCCLIError.missingArgument("Option \(token) requires a value.")
          }
          leading.append(token)
          leading.append(arguments[index + 1])
          index += 2
          continue
        }
        if token.hasPrefix("--data-dir=") || token.hasPrefix("--fields=")
          || token == "--pretty" || token == "--compact" || token == "--json" {
          leading.append(token)
          index += 1
          continue
        }
        if token.hasPrefix("--") {
          throw RiCCLIError.invalidArgument("Unknown option \(token).", hint: "Run `ric --help`.")
        }
        if token.hasPrefix("-") && token != "-" {
          throw RiCCLIError.invalidArgument("Unknown option \(token).", hint: "Run `ric --help`.")
        }
        break
      }

      if rootVersion {
        return CLIRunnerSupport.result(0, "ric \(CLIVersion.current)\n")
      }
      if rootHelp {
        return CLIRunnerSupport.result(0, CLIHelp.rootHelp())
      }
      if rootSchema {
        let remaining = arguments[index...].filter { !$0.hasPrefix("-") }
        let filter: CLICommandSpec?
        if remaining.isEmpty {
          filter = nil
        } else {
          let joined = remaining.joined(separator: " ")
          guard let command = CLICommandRegistry.find(singleName: joined) else {
            throw RiCCLIError.unknownCommand(joined)
          }
          filter = command
        }
        let data = try CLIJSON.object(CLIHelp.schemaDocument(for: filter))
        let pretty = leading.contains("--pretty") || (leading.contains("--compact") == false && stdoutIsTTY)
        return CLIRunnerSupport.result(0, try CLIJSON.successEnvelope(command: "schema", data: data, pretty: pretty) + "\n")
      }
      if index >= arguments.count {
        return CLIRunnerSupport.result(0, CLIHelp.rootHelp())
      }

      let first = arguments[index]
      index += 1
      let lowerFirst = first.lowercased()

      if lowerFirst == "help" {
        let trailing = Array(arguments[index...])
        if let bad = trailing.first(where: { $0.hasPrefix("-") && $0 != "-h" && $0 != "--help" }) {
          throw RiCCLIError.invalidArgument("Unknown option \(bad) for `help`.")
        }
        let words = trailing.filter { !$0.hasPrefix("-") }
        if words.isEmpty {
          return CLIRunnerSupport.result(0, CLIHelp.rootHelp())
        }
        if CLICommandRegistry.groups.contains(words[0].lowercased()) {
          if words.count == 1 {
            return CLIRunnerSupport.result(0, CLIHelp.groupHelp(words[0].lowercased()))
          }
          let joined = words.joined(separator: " ")
          guard let command = CLICommandRegistry.find(singleName: joined) else {
            throw RiCCLIError.unknownCommand(joined)
          }
          return CLIRunnerSupport.result(0, CLIHelp.commandHelp(command))
        }
        let joined = words.joined(separator: " ")
        guard let command = CLICommandRegistry.find(singleName: joined) else {
          throw RiCCLIError.unknownCommand(joined)
        }
        return CLIRunnerSupport.result(0, CLIHelp.commandHelp(command))
      }

      let spec: CLICommandSpec
      if lowerFirst.contains(".") {
        guard let found = CLICommandRegistry.find(path: [first]) else {
          throw RiCCLIError.unknownCommand(first)
        }
        spec = found
      } else if CLICommandRegistry.groups.contains(lowerFirst) {
        guard index < arguments.count else {
          return CLIRunnerSupport.result(0, CLIHelp.groupHelp(lowerFirst))
        }
        let next = arguments[index]
        if next == "--help" || next == "-h" {
          return CLIRunnerSupport.result(0, CLIHelp.groupHelp(lowerFirst))
        }
        if next.hasPrefix("-") {
          throw RiCCLIError.missingArgument(
            "Missing subcommand for `ric \(lowerFirst)`.",
            hint: "Run `ric \(lowerFirst) --help`."
          )
        }
        index += 1
        guard let found = CLICommandRegistry.find(path: [lowerFirst, next]) else {
          throw RiCCLIError.unknownCommand("\(lowerFirst) \(next)")
        }
        spec = found
      } else {
        guard let found = CLICommandRegistry.find(path: [first]) else {
          throw RiCCLIError.unknownCommand(first)
        }
        spec = found
      }
      errorCommand = spec.name

      var tokens = leading
      tokens.append(contentsOf: arguments[index...])
      let parsed = try CLIArgumentParser.parse(tokens: tokens, spec: spec)
      prettyOutput = parsed.bool("pretty") || (stdoutIsTTY && !parsed.bool("compact"))

      if parsed.helpRequested {
        return CLIRunnerSupport.result(0, CLIHelp.commandHelp(spec))
      }

      let dataDirectory = CLIRunnerSupport.resolveDataDirectory(
        override: parsed.dataDirOverride,
        environment: environment,
        currentDirectory: currentDirectory
      )

      if spec.name == "batch" {
        return try await runBatch(
          parsed: parsed,
          dataDirectory: dataDirectory,
          currentDirectory: currentDirectory,
          readInput: readInput,
          pretty: prettyOutput
        )
      }

      let data: Any
      var didWrite = false

      switch spec.name {
      case "version":
        data = try CLICommandHandlers.version(parsed: parsed, dataDirectory: dataDirectory)
      case "schema":
        data = try CLICommandHandlers.schema(parsed: parsed)
      case "doctor":
        data = try CLICommandHandlers.doctor(dataDirectory: dataDirectory)
      case "backup.list":
        data = try CLICommandHandlers.listBackups(dataDirectory: dataDirectory)
      case "backup.create":
        let lock = try CLIRunnerSupport.acquireWriteLock(dataDirectory: dataDirectory)
        do {
          data = try CLICommandHandlers.createBackup(dataDirectory: dataDirectory)
          _ = lock
        } catch {
          _ = lock
          throw error
        }
      case "init":
        let fm = FileManager.default
        do {
          try fm.createDirectory(at: dataDirectory, withIntermediateDirectories: true)
        } catch {
          throw RiCDataError.writeFailed("Could not create data directory \(dataDirectory.path): \(error.localizedDescription)")
        }
        let lock = try RiCFileLock(url: dataDirectory.appending(path: ".ric-write.lock"))
        let initialized = try RiCDatabase.initialize(dataDirectory: dataDirectory)
        _ = lock
        didWrite = initialized.createdLearningDatabase || initialized.createdLexiconDatabase
        data = try CLIJSON.object(initialized)
      default:
        let dryRun = spec.supportsDryRun && parsed.bool("dry-run")
        let shouldWrite = spec.mutating && !dryRun
        let session = try CLIDatabaseSession(dataDirectory: dataDirectory, writable: shouldWrite)
        do {
          let database = try await session.databaseInstance()
          data = try await CLICommandHandlers.execute(
            parsed: parsed,
            database: database,
            currentDirectory: currentDirectory
          )
          session.releaseLock()
          didWrite = shouldWrite
        } catch {
          session.releaseLock()
          throw error
        }
      }

      if didWrite {
        CLIRunnerSupport.postExternalChangeNotification()
      }

      let projected = CLIFieldProjection.apply(data, paths: parsed.fields ?? [])
      let envelope = try CLIJSON.successEnvelope(command: spec.name, data: projected, pretty: prettyOutput)
      return CLIRunnerSupport.result(0, envelope + "\n")
    } catch {
      let cliError = RiCCLIError.from(error)
      let output: String
      if let encoded = try? CLIJSON.errorEnvelope(command: errorCommand, error: cliError, pretty: prettyOutput) {
        output = encoded + "\n"
      } else {
        output = "{\"ok\":false,\"error\":{\"code\":\"\(cliError.code)\",\"message\":\"\(cliError.message)\"}}\n"
      }
      return CLIRunnerSupport.result(cliError.exitCode, output)
    }
  }

  // MARK: - Batch

  @MainActor
  private static func runBatch(
    parsed: ParsedCLIArguments,
    dataDirectory: URL,
    currentDirectory: URL,
    readInput: @escaping @Sendable () -> Data,
    pretty: Bool
  ) async throws -> RiCInvocationResult {
    let formatRaw = parsed.optionalString("format") ?? "auto"
    let globalDryRun = parsed.bool("dry-run")
    let stopOnError = parsed.bool("stop-on-error")

    let inputData: Data
    if let rawFile = parsed.optionalString("file"), rawFile != "-" {
      let url = CLICommandHandlers.resolvePath(rawFile, currentDirectory: currentDirectory)
      var isDirectory: ObjCBool = false
      guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), !isDirectory.boolValue else {
        throw RiCCLIError.fileNameNotFound(url.path)
      }
      do {
        inputData = try Data(contentsOf: url)
      } catch {
        throw RiCCLIError.invalidArgument("Could not read batch input file \(url.path): \(error.localizedDescription)")
      }
    } else {
      inputData = readInput()
    }

    let rawItems = try parseBatchInput(data: inputData, format: formatRaw)
    guard !rawItems.isEmpty else {
      throw RiCCLIError.invalidArgument("Batch input contains no items.")
    }
    guard rawItems.count <= 5000 else {
      throw RiCCLIError.invalidArgument("Batch input exceeds the 5000-item safety limit (got \(rawItems.count)).")
    }

    var prepared: [CLIPreparedBatchItem] = []
    for (index, rawItem) in rawItems.enumerated() {
      prepared.append(prepareBatchItem(index: index, rawItem: rawItem, globalDryRun: globalDryRun))
    }

    let validItems = prepared.filter { $0.error == nil && $0.parsed != nil }
    let anyWrite = validItems.contains(where: \.willWrite)
    var session: CLIDatabaseSession?
    var database: RiCDatabase?
    if !validItems.isEmpty {
      let created = try CLIDatabaseSession(dataDirectory: dataDirectory, writable: anyWrite)
      session = created
      database = try await created.databaseInstance()
    }

    var results: [[String: Any]] = []
    var succeeded = 0
    var failed = 0
    var firstError: RiCCLIError?
    var firstErrorExitCode: Int32 = 0
    var anyWriteSucceeded = false

    for item in prepared {
      if stopOnError && failed > 0 { break }
      if let error = item.error, item.parsed == nil || error.code == "CONFIRMATION_REQUIRED" {
        let commandName = item.spec?.name ?? item.rawCommand
        results.append([
          "index": item.index,
          "command": commandName,
          "ok": false,
          "exitCode": Int(error.exitCode),
          "error": CLIRunnerSupport.errorObject(error)
        ])
        failed += 1
        if firstError == nil {
          firstError = error
          firstErrorExitCode = error.exitCode
        }
        continue
      }
      guard let spec = item.spec, let itemParsed = item.parsed, let database else {
        let error = item.error ?? RiCCLIError(code: "INTERNAL_ERROR", message: "Batch item could not be prepared.", exitCode: CLIExitCode.internalError)
        results.append([
          "index": item.index,
          "command": item.spec?.name ?? item.rawCommand,
          "ok": false,
          "exitCode": Int(error.exitCode),
          "error": CLIRunnerSupport.errorObject(error)
        ])
        failed += 1
        if firstError == nil {
          firstError = error
          firstErrorExitCode = error.exitCode
        }
        continue
      }
      do {
        let itemData = try await CLICommandHandlers.execute(
          parsed: itemParsed,
          database: database,
          currentDirectory: currentDirectory
        )
        let projected = CLIFieldProjection.apply(itemData, paths: itemParsed.fields ?? parsed.fields ?? [])
        results.append([
          "index": item.index,
          "command": spec.name,
          "ok": true,
          "exitCode": 0,
          "data": projected
        ])
        succeeded += 1
        if item.willWrite { anyWriteSucceeded = true }
      } catch {
        let cliError = RiCCLIError.from(error)
        results.append([
          "index": item.index,
          "command": spec.name,
          "ok": false,
          "exitCode": Int(cliError.exitCode),
          "error": CLIRunnerSupport.errorObject(cliError)
        ])
        failed += 1
        if firstError == nil {
          firstError = cliError
          firstErrorExitCode = cliError.exitCode
        }
      }
    }

    session?.releaseLock()
    if anyWriteSucceeded {
      CLIRunnerSupport.postExternalChangeNotification()
    }

    let dataObject: [String: Any] = [
      "dryRun": globalDryRun,
      "requested": rawItems.count,
      "processed": results.count,
      "succeeded": succeeded,
      "failed": failed,
      "results": results
    ]

    if failed == 0 {
      let envelope = try CLIJSON.successEnvelope(command: "batch", data: dataObject, pretty: pretty)
      return CLIRunnerSupport.result(0, envelope + "\n")
    }

    let summaryError = firstError ?? RiCCLIError(code: "INTERNAL_ERROR", message: "Batch item failed.", exitCode: CLIExitCode.internalError)
    var errorObject = CLIRunnerSupport.errorObject(summaryError)
    errorObject["message"] = "\(failed) of \(results.count) processed batch items failed."
    errorObject["hint"] = "Inspect data.results for per-item outcomes."
    let envelopeObject: [String: Any] = [
      "ok": false,
      "command": "batch",
      "data": dataObject,
      "error": errorObject
    ]
    let output = try CLIJSON.serialize(envelopeObject, pretty: pretty)
    return CLIRunnerSupport.result(firstErrorExitCode, output + "\n")
  }

  private static func parseBatchInput(data: Data, format: String) throws -> [[String: Any]] {
    guard let text = String(data: data, encoding: .utf8) else {
      throw RiCCLIError.invalidArgument("Batch input is not valid UTF-8.")
    }
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else {
      throw RiCCLIError.invalidArgument("Batch input is empty.")
    }

    let resolvedFormat: String
    if format == "auto" {
      resolvedFormat = trimmed.hasPrefix("[") ? "json" : "ndjson"
    } else {
      resolvedFormat = format
    }

    switch resolvedFormat {
    case "json":
      let object: Any
      do {
        object = try JSONSerialization.jsonObject(with: Data(trimmed.utf8), options: [])
      } catch {
        throw RiCCLIError.invalidArgument("Batch JSON could not be parsed: \(error.localizedDescription)")
      }
      guard let array = object as? [Any] else {
        throw RiCCLIError.invalidArgument("Batch JSON input must be an array of request objects.")
      }
      return try array.enumerated().map { index, element in
        guard let item = element as? [String: Any] else {
          throw RiCCLIError.invalidArgument("Batch JSON item \(index) must be an object.")
        }
        return item
      }
    case "ndjson":
      var items: [[String: Any]] = []
      let lines = text.split(whereSeparator: \.isNewline)
      for (lineIndex, rawLine) in lines.enumerated() {
        let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
        if line.isEmpty { continue }
        let object: Any
        do {
          object = try JSONSerialization.jsonObject(with: Data(line.utf8), options: [])
        } catch {
          throw RiCCLIError.invalidArgument("Batch NDJSON line \(lineIndex + 1) could not be parsed: \(error.localizedDescription)")
        }
        guard let item = object as? [String: Any] else {
          throw RiCCLIError.invalidArgument("Batch NDJSON line \(lineIndex + 1) must be an object.")
        }
        items.append(item)
      }
      return items
    default:
      throw RiCCLIError.invalidArgument("Unsupported batch format `\(format)`; use auto, json, or ndjson.")
    }
  }

  private static func prepareBatchItem(
    index: Int,
    rawItem: [String: Any],
    globalDryRun: Bool
  ) -> CLIPreparedBatchItem {
    do {
      let allowedKeys: Set<String> = ["command", "args", "positional", "options", "dryRun"]
      if let unknown = rawItem.keys.first(where: { !allowedKeys.contains($0) }) {
        throw RiCCLIError.invalidArgument("Batch item \(index) has unknown key `\(unknown)`.")
      }
      guard let rawCommand = rawItem["command"] as? String,
            !rawCommand.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
        throw RiCCLIError.missingArgument("Batch item \(index) requires a non-empty string `command`.")
      }

      let words = rawCommand.split(whereSeparator: { $0 == "." || $0.isWhitespace }).map(String.init)
      guard !words.isEmpty else {
        throw RiCCLIError.missingArgument("Batch item \(index) has an empty command.")
      }
      guard let spec = CLICommandRegistry.find(path: words) else {
        throw RiCCLIError.unknownCommand(rawCommand)
      }
      if ["batch", "init", "schema", "version", "doctor", "backup.list", "backup.create"].contains(spec.name) || spec.name == "help" {
        throw RiCCLIError.invalidArgument("Command `\(spec.name)` is not allowed inside batch.")
      }

      var tokens: [String] = []
      let hasArgs = rawItem["args"] != nil
      let hasStructured = rawItem["positional"] != nil || rawItem["options"] != nil
      if hasArgs && hasStructured {
        throw RiCCLIError.invalidArgument("Batch item \(index) cannot combine `args` with `positional`/`options`.")
      }
      if let rawArgs = rawItem["args"] {
        guard let args = rawArgs as? [Any], args.allSatisfy({ $0 is String }) else {
          throw RiCCLIError.invalidArgument("Batch item \(index) `args` must be an array of strings.")
        }
        tokens.append(contentsOf: args.compactMap { $0 as? String })
      } else {
        if let rawPositional = rawItem["positional"] {
          guard let positional = rawPositional as? [Any], positional.allSatisfy({ $0 is String }) else {
            throw RiCCLIError.invalidArgument("Batch item \(index) `positional` must be an array of strings.")
          }
          tokens.append(contentsOf: positional.compactMap { $0 as? String })
        }
        if let rawOptions = rawItem["options"] {
          guard let options = rawOptions as? [String: Any] else {
            throw RiCCLIError.invalidArgument("Batch item \(index) `options` must be an object.")
          }
          for key in options.keys.sorted() {
            var optionName = key
            while optionName.hasPrefix("-") { optionName.removeFirst() }
            guard !optionName.isEmpty else {
              throw RiCCLIError.invalidArgument("Batch item \(index) has an empty option name.")
            }
            if optionName == "dryRun" {
              optionName = "dry-run"
            }
            guard let value = options[key] else { continue }
            if CLIRunnerSupport.isJSONBool(value), let number = value as? NSNumber {
              tokens.append("--\(optionName)")
              if !number.boolValue { tokens.append("=false") }
              // `--flag` + `=false` is not a valid separate token; encode boolean false via inline form.
              if !number.boolValue {
                tokens.removeLast(2)
                tokens.append("--\(optionName)=false")
              }
            } else if let string = value as? String {
              tokens.append("--\(optionName)")
              tokens.append(string)
            } else if let number = value as? NSNumber {
              tokens.append("--\(optionName)")
              tokens.append(CLIRunnerSupport.numberString(number))
            } else if let array = value as? [Any] {
              guard array.allSatisfy({ $0 is String }) else {
                throw RiCCLIError.invalidArgument(
                  "Batch item \(index) option `\(key)` array values must be strings."
                )
              }
              for element in array {
                if let string = element as? String {
                  tokens.append("--\(optionName)")
                  tokens.append(string)
                }
              }
            } else {
              throw RiCCLIError.invalidArgument(
                "Batch item \(index) option `\(key)` must be a string, number, boolean, or string array."
              )
            }
          }
        }
      }

      var itemDryRun = false
      if let rawDryRun = rawItem["dryRun"] {
        guard CLIRunnerSupport.isJSONBool(rawDryRun), let number = rawDryRun as? NSNumber else {
          throw RiCCLIError.invalidArgument("Batch item \(index) `dryRun` must be a boolean.")
        }
        itemDryRun = number.boolValue
        if itemDryRun {
          if spec.mutating && !spec.supportsDryRun {
            throw RiCCLIError.invalidArgument("Command `\(spec.name)` does not support --dry-run.")
          }
          if spec.supportsDryRun {
            tokens.append("--dry-run")
          }
        }
      }

      if globalDryRun {
        guard !spec.mutating || spec.supportsDryRun else {
          throw RiCCLIError.invalidArgument("Command `\(spec.name)` does not support --dry-run and cannot run under batch --dry-run.")
        }
        if spec.supportsDryRun && !tokens.contains("--dry-run") {
          tokens.append("--dry-run")
        }
      }

      let parsed = try CLIArgumentParser.parse(tokens: tokens, spec: spec)
      if parsed.helpRequested {
        throw RiCCLIError.invalidArgument("Help flags are not supported inside batch items.")
      }
      let itemDryRunFlag = globalDryRun || parsed.bool("dry-run")
      if spec.destructive && !itemDryRunFlag && !parsed.bool("yes") {
        let error = RiCCLIError.confirmationRequired(command: spec.name)
        return CLIPreparedBatchItem(
          index: index,
          rawCommand: rawCommand,
          spec: spec,
          parsed: parsed,
          error: error,
          willWrite: false
        )
      }
      let willWrite = spec.mutating && !itemDryRunFlag
      return CLIPreparedBatchItem(
        index: index,
        rawCommand: rawCommand,
        spec: spec,
        parsed: parsed,
        error: nil,
        willWrite: willWrite
      )
    } catch {
      let cliError = RiCCLIError.from(error)
      return CLIPreparedBatchItem(
        index: index,
        rawCommand: (rawItem["command"] as? String) ?? "<unknown>",
        spec: nil,
        parsed: nil,
        error: cliError,
        willWrite: false
      )
    }
  }
}
