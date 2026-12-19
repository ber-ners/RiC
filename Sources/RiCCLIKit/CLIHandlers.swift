import Foundation
import LexiContextCore

struct LexiconSourceListPayload: Encodable {
  let count: Int
  let sources: [LexiconSourceDTO]
}

struct BuiltinLexiconListPayload: Encodable {
  let count: Int
  let lexicons: [BuiltinLexiconDTO]
}

struct VersionPayload: Encodable {
  let cliVersion: String
  let commandSchemaVersion: Int
  let bundleIdentifier: String
  let dataDirectoryName: String
  let defaultDataDirectory: String
  let supportedLearningSchemaVersion: String
  let supportedLexiconSchemaVersion: Int
  let externalChangeNotification: String
  let outputFormat: String
}

struct ExportResultPayload: Encodable {
  let format: String
  let entryCount: Int
  let outputPath: String?
  let byteCount: Int
  let content: String?
  let dryRun: Bool?
}

private final class RiCResourceBundleFinder {}

@MainActor
enum CLICommandHandlers {
  // MARK: Shared validation / resolution helpers

  nonisolated static func resolvePath(_ raw: String, currentDirectory: URL) -> URL {
    let expanded = (raw as NSString).expandingTildeInPath
    if expanded.hasPrefix("/") {
      return URL(fileURLWithPath: expanded).standardizedFileURL
    }
    return URL(fileURLWithPath: expanded, relativeTo: currentDirectory).standardizedFileURL
  }

  static func validateInt(_ value: Int?, option: String, default fallback: Int, range: ClosedRange<Int>) throws -> Int {
    let resolved = value ?? fallback
    guard range.contains(resolved) else {
      throw RiCCLIError.invalidArgument(
        "--\(option) must be between \(range.lowerBound) and \(range.upperBound); got \(resolved)."
      )
    }
    return resolved
  }

  static func optionalDate(_ name: String, in parsed: ParsedCLIArguments) throws -> Date? {
    guard let raw = parsed.optionalString(name) else { return nil }
    return try CLIDate.parse(raw, option: name)
  }

  static func date(_ name: String, in parsed: ParsedCLIArguments) throws -> Date {
    let raw = parsed.optionalString(name) ?? "now"
    return try CLIDate.parse(raw, option: name)
  }

  static func mapFSRSState(_ raw: String?) -> FSRSState? {
    guard let raw else { return nil }
    switch raw {
    case "new": return .new
    case "learning": return .learning
    case "review": return .review
    case "relearning": return .relearning
    default: return nil
    }
  }

  static func mapRating(_ raw: String) -> FSRSRating? {
    switch raw {
    case "again": return .again
    case "hard": return .hard
    case "good": return .good
    case "easy": return .easy
    default: return nil
    }
  }

  static func mapMatchStatus(_ raw: String?) -> MatchStatus? {
    guard let raw else { return nil }
    switch raw {
    case "matched": return .matched
    case "manualMatched": return .manualMatched
    case "unmatched": return .unmatched
    default: return nil
    }
  }

  static func mapCaptureMode(_ raw: String) -> CaptureMode? {
    CaptureMode(rawValue: raw)
  }

  static func mapReviewMode(_ raw: String) -> ReviewMode? {
    ReviewMode(rawValue: raw)
  }

  static func mapSort(_ raw: String?) -> RiCVocabularySort {
    switch raw {
    case "createdAt": return .createdAt
    case "dueAt": return .dueAt
    case "word": return .word
    case "stability": return .stability
    case "reps": return .reps
    default: return .updatedAt
    }
  }

  static func bundledResourceBundle() throws -> Bundle {
    let bundleName = "LexiContextCore_RiCCLIKit.bundle"
    var searchBases: [URL] = []
    let environment = ProcessInfo.processInfo.environment
    if let override = environment["PACKAGE_RESOURCE_BUNDLE_PATH"]
      ?? environment["PACKAGE_RESOURCE_BUNDLE_URL"],
      !override.isEmpty {
      let overrideURL = URL(fileURLWithPath: override)
      if let bundle = Bundle(url: overrideURL), bundle.resourceURL != nil { return bundle }
      searchBases.append(overrideURL.deletingLastPathComponent())
    }
    if let resourceURL = Bundle.main.resourceURL { searchBases.append(resourceURL) }
    searchBases.append(Bundle.main.bundleURL)
    let moduleBundle = Bundle(for: RiCResourceBundleFinder.self)
    if let resourceURL = moduleBundle.resourceURL { searchBases.append(resourceURL) }
    searchBases.append(moduleBundle.bundleURL)
    if let executableURL = Bundle.main.executableURL { searchBases.append(executableURL) }
    if let testBundlePath = environment["XCTestBundlePath"], !testBundlePath.isEmpty {
      searchBases.append(URL(fileURLWithPath: testBundlePath))
    }
    searchBases.append(URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath())
    searchBases.append(URL(fileURLWithPath: FileManager.default.currentDirectoryPath))

    func loadBundle(at bundleURL: URL) -> Bundle? {
      guard FileManager.default.fileExists(atPath: bundleURL.path) else { return nil }
      guard let bundle = Bundle(url: bundleURL), bundle.resourceURL != nil else { return nil }
      return bundle
    }

    for rawBase in searchBases {
      var base = rawBase.standardizedFileURL
      if base.hasDirectoryPath == false {
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: base.path, isDirectory: &isDirectory), !isDirectory.boolValue {
          base.deleteLastPathComponent()
        }
      }
      for _ in 0..<8 {
        let direct = base.appendingPathComponent(bundleName)
        if let bundle = loadBundle(at: direct) { return bundle }
        let nestedResources = base.appendingPathComponent("Contents/Resources/\(bundleName)")
        if let bundle = loadBundle(at: nestedResources) { return bundle }
        let resources = base.appendingPathComponent("Resources/\(bundleName)")
        if let bundle = loadBundle(at: resources) { return bundle }
        let parent = base.deletingLastPathComponent()
        if parent.path == base.path || parent.path == "/" { break }
        base = parent
      }
    }
    throw RiCDataError.lexiconUnavailable(
      path: bundleName,
      hint: "The bundled lexicon resources are missing. Reinstall with scripts/install-ric-cli.sh so \(bundleName) is installed next to the ric binary."
    )
  }

  // MARK: Static / read-only store commands

  static func version(parsed: ParsedCLIArguments, dataDirectory: URL) throws -> Any {
    let payload = VersionPayload(
      cliVersion: CLIVersion.current,
      commandSchemaVersion: CLIVersion.commandSchemaVersion,
      bundleIdentifier: RiCCompatibility.bundleIdentifier,
      dataDirectoryName: RiCCompatibility.dataDirectoryName,
      defaultDataDirectory: dataDirectory.path,
      supportedLearningSchemaVersion: RiCCompatibility.supportedLearningSchemaVersion,
      supportedLexiconSchemaVersion: RiCCompatibility.supportedLexiconSchemaVersion,
      externalChangeNotification: RiCCompatibility.externalDataChangeNotification,
      outputFormat: "json-envelope"
    )
    return try CLIJSON.object(payload)
  }

  static func schema(parsed: ParsedCLIArguments) throws -> Any {
    let filter: CLICommandSpec?
    if parsed.positionals.isEmpty {
      filter = nil
    } else {
      let joined = parsed.positionals.joined(separator: " ")
      guard let command = CLICommandRegistry.find(singleName: joined) else {
        throw RiCCLIError.unknownCommand(joined)
      }
      filter = command
    }
    return try CLIJSON.object(CLIHelp.schemaDocument(for: filter))
  }

  static func doctor(dataDirectory: URL) throws -> Any {
    let inspection = RiCStoreInspector.inspect(dataDirectory: dataDirectory)
    return try CLIJSON.object(inspection)
  }

  static func listBackups(dataDirectory: URL) throws -> Any {
    try CLIJSON.object(RiCDatabase.listBackups(in: dataDirectory))
  }

  static func createBackup(dataDirectory: URL) throws -> Any {
    try CLIJSON.object(RiCDatabase.createBackup(in: dataDirectory))
  }

  // MARK: Lexicon handlers

  static func execute(parsed: ParsedCLIArguments, database db: RiCDatabase, currentDirectory: URL) async throws -> Any {
    switch parsed.spec.name {
    // Lexicon
    case "lexicon.lookup":
      let query = parsed.positionals[0]
      let limit = try validateInt(parsed.optionalInt("limit"), option: "limit", default: 8, range: 0...50)
      let suggestionLimit = parsed.bool("no-suggestions") ? 0 : limit
      return try CLIJSON.object(await db.lookupLexicon(query: query, suggestionLimit: suggestionLimit))

    case "lexicon.search":
      let query = parsed.positionals[0]
      let limit = try validateInt(parsed.optionalInt("limit"), option: "limit", default: 20, range: 1...200)
      let offset = try validateInt(parsed.optionalInt("offset"), option: "offset", default: 0, range: 0...Int.max)
      return try CLIJSON.object(await db.searchLexicon(
        query: query,
        includeDisabled: parsed.bool("include-disabled"),
        limit: limit,
        offset: offset
      ))

    case "lexicon.entries":
      let source = parsed.positionals[0]
      let limit = try validateInt(parsed.optionalInt("limit"), option: "limit", default: 50, range: 1...500)
      let offset = try validateInt(parsed.optionalInt("offset"), option: "offset", default: 0, range: 0...Int.max)
      return try CLIJSON.object(await db.lexiconEntries(sourceReference: source, limit: limit, offset: offset))

    case "lexicon.sources":
      let sources = try db.listLexiconSources()
      return try CLIJSON.object(LexiconSourceListPayload(count: sources.count, sources: sources))

    case "lexicon.builtin":
      let lexicons = try db.listBuiltinLexicons()
      return try CLIJSON.object(BuiltinLexiconListPayload(count: lexicons.count, lexicons: lexicons))

    case "lexicon.enable":
      let source = parsed.positionals[0]
      let dryRun = parsed.bool("dry-run")
      return try CLIJSON.object(db.setLexiconSourceEnabled(reference: source, enabled: true, dryRun: dryRun))

    case "lexicon.disable":
      let source = parsed.positionals[0]
      let dryRun = parsed.bool("dry-run")
      return try CLIJSON.object(db.setLexiconSourceEnabled(reference: source, enabled: false, dryRun: dryRun))

    case "lexicon.priority":
      let source = parsed.positionals[0]
      let delta = try parsed.requiredInt("delta")
      let dryRun = parsed.bool("dry-run")
      return try CLIJSON.object(db.moveLexiconSourcePriority(reference: source, delta: delta, dryRun: dryRun))

    case "lexicon.install":
      let builtin = parsed.positionals[0]
      let dryRun = parsed.bool("dry-run")
      let bundle = try bundledResourceBundle()
      return try CLIJSON.object(await db.installBuiltinLexicon(
        reference: builtin,
        bundle: bundle,
        forceReindex: parsed.bool("force-reindex"),
        dryRun: dryRun
      ))

    case "lexicon.import":
      let path = resolvePath(parsed.positionals[0], currentDirectory: currentDirectory)
      var isDirectory: ObjCBool = false
      guard FileManager.default.fileExists(atPath: path.path, isDirectory: &isDirectory), !isDirectory.boolValue else {
        throw RiCCLIError.fileNameNotFound(path.path)
      }
      let rawFormat = parsed.optionalString("format") ?? "auto"
      let format: LexiconFormat?
      switch rawFormat {
      case "auto": format = nil
      case "ecdictCSV", "ecdict": format = .ecdictCSV
      case "customCSV", "csv": format = .customCSV
      case "json": format = .json
      case "txt": format = .txt
      default:
        throw RiCCLIError.invalidArgument("Unsupported lexicon format `\(rawFormat)`.")
      }
      let dryRun = parsed.bool("dry-run")
      return try CLIJSON.object(await db.importLexiconFile(
        url: path,
        name: parsed.optionalString("name"),
        format: format,
        dryRun: dryRun
      ))

    case "lexicon.delete":
      let source = parsed.positionals[0]
      let dryRun = parsed.bool("dry-run")
      if !dryRun, !parsed.bool("yes") {
        throw RiCCLIError.confirmationRequired(command: "lexicon delete")
      }
      return try CLIJSON.object(await db.deleteLexiconSource(reference: source, dryRun: dryRun))

    // Vocabulary
    case "vocab.list":
      var query = RiCVocabularyQuery()
      query.search = parsed.optionalString("search")
      query.state = mapFSRSState(parsed.optionalString("state"))
      query.matchStatus = mapMatchStatus(parsed.optionalString("match-status"))
      if parsed.bool("mastered"), parsed.bool("unmastered") {
        throw RiCCLIError.invalidArgument("--mastered and --unmastered cannot be combined.")
      }
      if parsed.bool("mastered") { query.mastered = true }
      if parsed.bool("unmastered") { query.mastered = false }
      query.tag = parsed.optionalString("tag")
      query.sourceApp = parsed.optionalString("source-app")
      query.dueBefore = try optionalDate("due-before", in: parsed)
      query.dueAfter = try optionalDate("due-after", in: parsed)
      query.createdAfter = try optionalDate("created-after", in: parsed)
      query.createdBefore = try optionalDate("created-before", in: parsed)
      if parsed.bool("has-note"), parsed.bool("no-note") {
        throw RiCCLIError.invalidArgument("--has-note and --no-note cannot be combined.")
      }
      if parsed.bool("has-note") { query.hasNote = true }
      if parsed.bool("no-note") { query.hasNote = false }
      if parsed.bool("has-context"), parsed.bool("no-context") {
        throw RiCCLIError.invalidArgument("--has-context and --no-context cannot be combined.")
      }
      if parsed.bool("has-context") { query.hasContext = true }
      if parsed.bool("no-context") { query.hasContext = false }
      if parsed.bool("asc"), parsed.bool("desc") {
        throw RiCCLIError.invalidArgument("--asc and --desc cannot be combined.")
      }
      query.sort = mapSort(parsed.optionalString("sort"))
      query.ascending = parsed.bool("asc")
      query.limit = try validateInt(parsed.optionalInt("limit"), option: "limit", default: 50, range: 1...500)
      query.offset = try validateInt(parsed.optionalInt("offset"), option: "offset", default: 0, range: 0...Int.max)
      query.includeCaptures = parsed.bool("include-captures")
      query.includeReviewLogs = parsed.bool("include-review-logs")
      return try CLIJSON.object(try db.listVocabularies(query))

    case "vocab.get":
      let reference = parsed.positionals[0]
      return try CLIJSON.object(try db.getVocabulary(
        reference: reference,
        includeCaptures: !parsed.bool("no-captures"),
        includeReviewLogs: !parsed.bool("no-review-logs")
      ))

    case "vocab.capture":
      let word = parsed.positionals[0]
      let modeRaw = parsed.optionalString("mode") ?? "manualInput"
      guard let mode = mapCaptureMode(modeRaw) else {
        throw RiCCLIError.invalidArgument("Unsupported capture mode `\(modeRaw)`.")
      }
      let capturedAt = try optionalDate("captured-at", in: parsed) ?? Date()
      let input = RiCCaptureInput(
        word: word,
        contextSentence: parsed.optionalString("context"),
        meaning: parsed.optionalString("meaning"),
        note: parsed.optionalString("note"),
        sourceAppName: parsed.optionalString("source-app"),
        sourceAppBundleId: parsed.optionalString("source-bundle-id"),
        sourceWindowTitle: parsed.optionalString("source-window"),
        capturedAt: capturedAt,
        captureMode: mode,
        autoMatch: !parsed.bool("no-match"),
        ifAbsent: parsed.bool("if-absent")
      )
      return try CLIJSON.object(await db.capture(input, dryRun: parsed.bool("dry-run")))

    case "vocab.update":
      let reference = parsed.positionals[0]
      if parsed.has("meaning"), parsed.bool("clear-meaning") {
        throw RiCCLIError.invalidArgument("--meaning and --clear-meaning cannot be combined.")
      }
      if parsed.has("note"), parsed.bool("clear-note") {
        throw RiCCLIError.invalidArgument("--note and --clear-note cannot be combined.")
      }
      if parsed.has("phonetic"), parsed.bool("clear-phonetic") {
        throw RiCCLIError.invalidArgument("--phonetic and --clear-phonetic cannot be combined.")
      }
      if parsed.has("pos"), parsed.bool("clear-pos") {
        throw RiCCLIError.invalidArgument("--pos and --clear-pos cannot be combined.")
      }
      var tags: [String]?
      if let rawTags = parsed.optionalList("tags") {
        tags = rawTags.filter { !$0.isEmpty }
      }
      let changes = RiCVocabularyChanges(
        displayWord: parsed.optionalString("word"),
        phonetic: parsed.optionalString("phonetic"),
        partOfSpeech: parsed.optionalString("pos"),
        meaning: parsed.optionalString("meaning"),
        customNote: parsed.optionalString("note"),
        lexiconTags: tags,
        appendContextSentence: parsed.optionalString("append-context"),
        clearPhonetic: parsed.bool("clear-phonetic"),
        clearPartOfSpeech: parsed.bool("clear-pos"),
        clearMeaning: parsed.bool("clear-meaning"),
        clearNote: parsed.bool("clear-note")
      )
      return try CLIJSON.object(try db.updateVocabulary(
        reference: reference,
        changes: changes,
        dryRun: parsed.bool("dry-run")
      ))

    case "vocab.delete":
      let dryRun = parsed.bool("dry-run")
      if !dryRun, !parsed.bool("yes") {
        throw RiCCLIError.confirmationRequired(command: "vocab delete")
      }
      return try CLIJSON.object(try db.deleteVocabularies(references: parsed.positionals, dryRun: dryRun))

    case "vocab.rematch":
      return try CLIJSON.object(await db.rematchUnmatched(dryRun: parsed.bool("dry-run")))

    case "vocab.extract-phrases":
      let deleteOriginals = parsed.bool("delete-originals")
      let keepOriginals = parsed.bool("keep-originals")
      if deleteOriginals && keepOriginals {
        throw RiCCLIError.invalidArgument(
          "Cannot combine `--delete-originals` and `--keep-originals`.",
          hint: "Omit both to keep originals by default, or pass `--delete-originals --yes` to remove originals."
        )
      }
      let dryRun = parsed.bool("dry-run")
      if deleteOriginals, !dryRun, !parsed.bool("yes") {
        throw RiCCLIError.confirmationRequired(command: "vocab extract-phrases --delete-originals")
      }
      return try CLIJSON.object(await db.extractUnmatchedPhrases(
        deleteOriginals: deleteOriginals,
        dryRun: dryRun
      ))

    // Review
    case "review.queue":
      let options = RiCReviewQueueOptions(
        dailyNewLimit: try parsed.optionalInt("daily-new").map {
          try validateNonNegative($0, option: "daily-new")
        },
        dailyReviewLimit: try parsed.optionalInt("daily-review").map {
          try validateNonNegative($0, option: "daily-review")
        },
        now: try date("now", in: parsed),
        cardLimit: try parsed.optionalInt("limit").map {
          try validateInt($0, option: "limit", default: 0, range: 1...10000)
        },
        includeCards: !parsed.bool("no-cards")
      )
      return try CLIJSON.object(try db.reviewQueue(options))

    case "review.submit":
      let word = parsed.positionals[0]
      let ratingRaw = try parsed.requiredString("rating")
      guard let rating = mapRating(ratingRaw) else {
        throw RiCCLIError.invalidArgument("Unsupported rating `\(ratingRaw)`.")
      }
      let modeRaw = parsed.optionalString("mode") ?? "contextRecall"
      guard let mode = mapReviewMode(modeRaw) else {
        throw RiCCLIError.invalidArgument("Unsupported review mode `\(modeRaw)`.")
      }
      let duration = try validateInt(parsed.optionalInt("duration-ms"), option: "duration-ms", default: 0, range: 0...Int.max)
      let input = RiCReviewSubmitInput(
        word: word,
        rating: rating,
        reviewMode: mode,
        durationMs: duration,
        at: try date("at", in: parsed),
        contextCaptureId: parsed.optionalString("context-capture-id"),
        dryRun: parsed.bool("dry-run")
      )
      return try CLIJSON.object(await db.submitReview(input))

    case "review.history":
      var query = RiCReviewHistoryQuery()
      query.word = parsed.optionalString("word")
      query.from = try optionalDate("from", in: parsed)
      query.to = try optionalDate("to", in: parsed)
      if let raw = parsed.optionalString("rating") {
        guard let rating = mapRating(raw) else {
          throw RiCCLIError.invalidArgument("Unsupported rating `\(raw)`.")
        }
        query.rating = rating
      }
      query.limit = try validateInt(parsed.optionalInt("limit"), option: "limit", default: 50, range: 1...500)
      query.offset = try validateInt(parsed.optionalInt("offset"), option: "offset", default: 0, range: 0...Int.max)
      return try CLIJSON.object(try db.reviewHistory(query))

    case "review.mastery":
      return try CLIJSON.object(try db.masterySummary(now: try date("now", in: parsed)))

    // Statistics
    case "stats.summary":
      let trendDays = try validateInt(parsed.optionalInt("trend-days"), option: "trend-days", default: 30, range: 1...730)
      let spanRaw = parsed.optionalString("heatmap-span") ?? "halfYear"
      let span: HeatmapSpan
      switch spanRaw {
      case "halfYear", "half-year", "26": span = .halfYear
      case "fullYear", "full-year", "52": span = .fullYear
      default: throw RiCCLIError.invalidArgument("Unsupported heatmap span `\(spanRaw)`.")
      }
      let metricRaw = parsed.optionalString("heatmap-metric") ?? "totalActivity"
      let metric: HeatmapMetricKind
      switch metricRaw {
      case "totalActivity": metric = .totalActivity
      case "reviews": metric = .reviews
      case "newWords": metric = .newWords
      case "studyMinutes": metric = .studyMinutes
      default: throw RiCCLIError.invalidArgument("Unsupported heatmap metric `\(metricRaw)`.")
      }
      let options = RiCStatisticsOptions(
        trendDays: trendDays,
        heatmapSpan: span,
        heatmapMetric: metric,
        now: try date("now", in: parsed),
        includeTrend: parsed.bool("include-trend"),
        includeHeatmap: parsed.bool("include-heatmap"),
        includeInsights: !parsed.bool("no-insights")
      )
      return try CLIJSON.object(await db.statistics(options))

    // Export
    case "export":
      let formatRaw = parsed.optionalString("format") ?? "json"
      let dryRun = parsed.bool("dry-run")
      let format: RiCExportFormat
      switch formatRaw {
      case "json": format = .json
      case "csv": format = .csv
      case "markdown": format = .markdown
      case "anki": format = .ankiTSV
      default: throw RiCCLIError.invalidArgument("Unsupported export format `\(formatRaw)`.")
      }
      let payload = try db.export(format: format)
      if let rawOutput = parsed.optionalString("output") {
        let outputURL = resolvePath(rawOutput, currentDirectory: currentDirectory)
        let parent = outputURL.deletingLastPathComponent()
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: parent.path, isDirectory: &isDirectory), isDirectory.boolValue else {
          throw RiCCLIError.invalidArgument(
            "Output directory does not exist: \(parent.path)",
            hint: "Create the parent directory first; RiC CLI does not create arbitrary directories."
          )
        }
        if FileManager.default.fileExists(atPath: outputURL.path, isDirectory: &isDirectory) {
          if isDirectory.boolValue {
            throw RiCCLIError.invalidArgument(
              "Output path is a directory: \(outputURL.path)",
              hint: "Provide a file path, not a directory."
            )
          }
          if !parsed.bool("force") {
            throw RiCCLIError(
              code: "FILE_EXISTS",
              message: "Output file already exists: \(outputURL.path)",
              hint: "Pass --force to overwrite the existing file, or choose a different --output path.",
              exitCode: CLIExitCode.conflict
            )
          }
        }
        guard let content = String(data: payload.content, encoding: .utf8) else {
          throw RiCCLIError(code: "INTERNAL_ERROR", message: "Export content was not valid UTF-8.", exitCode: CLIExitCode.internalError)
        }
        if dryRun {
          return try CLIJSON.object(ExportResultPayload(
            format: payload.format,
            entryCount: payload.entryCount,
            outputPath: outputURL.path,
            byteCount: payload.content.count,
            content: nil,
            dryRun: true
          ))
        }
        do {
          try payload.content.write(to: outputURL, options: .atomic)
          _ = content
        } catch {
          throw RiCCLIError(code: "WRITE_FAILED", message: "Could not write export file: \(error.localizedDescription)", exitCode: CLIExitCode.writeFailed)
        }
        return try CLIJSON.object(ExportResultPayload(
          format: payload.format,
          entryCount: payload.entryCount,
          outputPath: outputURL.path,
          byteCount: payload.content.count,
          content: nil,
          dryRun: nil
        ))
      }
      guard let content = String(data: payload.content, encoding: .utf8) else {
        throw RiCCLIError(code: "INTERNAL_ERROR", message: "Export content was not valid UTF-8.", exitCode: CLIExitCode.internalError)
      }
      return try CLIJSON.object(ExportResultPayload(
        format: payload.format,
        entryCount: payload.entryCount,
        outputPath: nil,
        byteCount: payload.content.count,
        content: content,
        dryRun: dryRun ? true : nil
      ))

    default:
      throw RiCCLIError(
        code: "INTERNAL_ERROR",
        message: "No handler registered for `\(parsed.spec.name)`.",
        exitCode: CLIExitCode.internalError
      )
    }
  }

  static func validateNonNegative(_ value: Int, option: String) throws -> Int {
    guard value >= 0 else {
      throw RiCCLIError.invalidArgument("--\(option) must be >= 0; got \(value).")
    }
    return value
  }
}
