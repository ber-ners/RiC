import Combine
import Foundation

// MARK: - Install Metadata

nonisolated struct CLIInstallMetadata: Equatable, Sendable {
  let name: String
  let version: String
  let prefix: String
  let binary: String?
  let resourceBundle: String?
  let installedAt: String?

  /// 解析 scripts/install-ric-cli.sh 写入的 INSTALL.json。
  /// 只接受 JSON 对象：name 必须为 "ric"，version 与 prefix 必须为非空字符串；
  /// 可选的 binary / resourceBundle / installedAt 在出现时必须是字符串。
  static func parse(_ data: Data) -> CLIInstallMetadata? {
    guard let object = try? JSONSerialization.jsonObject(with: data),
          let dictionary = object as? [String: Any] else {
      return nil
    }
    guard let name = dictionary["name"] as? String, name == "ric",
          let version = dictionary["version"] as? String,
          !version.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
          let prefix = dictionary["prefix"] as? String,
          !prefix.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      return nil
    }

    func optionalString(_ key: String) -> String?? {
      guard let raw = dictionary[key] else { return .some(nil) }
      guard let value = raw as? String else { return nil }
      return .some(value)
    }

    guard let binary = optionalString("binary"),
          let resourceBundle = optionalString("resourceBundle"),
          let installedAt = optionalString("installedAt") else {
      return nil
    }

    return CLIInstallMetadata(
      name: name,
      version: version,
      prefix: prefix,
      binary: binary,
      resourceBundle: resourceBundle,
      installedAt: installedAt
    )
  }
}

// MARK: - Installation Models

nonisolated enum CLIInstallationKind: Equatable, Sendable {
  case managed
  case unmanaged
}

nonisolated enum CLIVersionComparison: Equatable, Sendable {
  case matches
  case differs(installed: String, app: String)
  case unknown
}

nonisolated struct CLIInstallation: Equatable, Sendable {
  let executablePath: String
  let resolvedBinaryPath: String?
  let prefix: String?
  let version: String?
  let installedAt: String?
  let kind: CLIInstallationKind
  let metadataPath: String?
  let skillPath: String?
  let skillExists: Bool
  let versionComparison: CLIVersionComparison
}

// MARK: - Doctor Models

nonisolated struct CLIDoctorErrorInfo: Equatable, Sendable {
  let code: String?
  let message: String
  let hint: String?
}

nonisolated struct CLIDoctorData: Equatable, Sendable {
  let dataDirectory: String?
  let learningDatabasePath: String?
  let lexiconDatabasePath: String?
  let initialized: Bool
  let valid: Bool
  let learningValid: Bool?
  let lexiconValid: Bool?
  let learningSchemaVersion: String?
  let lexiconSchemaVersion: Int?
  let learningProblem: String?
  let lexiconProblem: String?
  let vocabularyCount: Int?
  let captureCount: Int?
  let reviewLogCount: Int?
  let lexiconSourceCount: Int?
  let studySessionCount: Int?
  let lexiconEntryCount: Int?
  let dataDirectoryExists: Bool?
  let dataDirectoryWritable: Bool?
  let writeLockExists: Bool?
  let writeLockHeld: Bool?
  let pendingLexiconTransitions: Int?
  let warnings: [String]
}

nonisolated struct CLIDoctorEnvelope: Equatable, Sendable {
  let ok: Bool
  let command: String?
  let data: CLIDoctorData?
  let error: CLIDoctorErrorInfo?
}

nonisolated enum CLIDoctorParseResult: Equatable, Sendable {
  case success(CLIDoctorEnvelope)
  case invalid(String)
}

nonisolated struct CLIDoctorRunResult: Equatable, Sendable {
  let envelope: CLIDoctorEnvelope
  let rawOutput: String
  let exitCode: Int32
}

nonisolated enum CLIDoctorRunOutcome: Equatable, Sendable {
  case finished(CLIDoctorRunResult)
  case failed(String)
}

// MARK: - Snapshot Models

nonisolated struct CLIPathStatus: Equatable, Sendable {
  let directory: String
  let isOnPath: Bool
  let exportCommand: String
  let pathValue: String
}

nonisolated struct CLIIntegrationSnapshot: Equatable, Sendable {
  let installation: CLIInstallation?
  let pathStatus: CLIPathStatus
  let skillPath: String
  let skillExists: Bool
  let appVersion: String
  let dataDirectoryPath: String
  let bundledExecutablePath: String?
}

// MARK: - Pure Helpers

nonisolated enum CLIIntegration {
  /// 解析 `ric doctor --json` 的标准信封。
  static func parseDoctorEnvelope(_ data: Data) -> CLIDoctorParseResult {
    guard !data.isEmpty else {
      return .invalid("Doctor output was empty.")
    }
    let rawObject: Any
    do {
      rawObject = try JSONSerialization.jsonObject(with: data)
    } catch {
      return .invalid("Doctor output is not valid JSON: \(error.localizedDescription)")
    }
    guard let object = rawObject as? [String: Any] else {
      return .invalid("Doctor output must be a JSON object.")
    }
    guard let ok = jsonBool(object["ok"]) else {
      return .invalid("Doctor envelope is missing a boolean `ok` field.")
    }
    let command = object["command"] as? String

    if ok {
      guard let dataObject = object["data"] as? [String: Any] else {
        return .invalid("Doctor success envelope is missing a `data` object.")
      }
      guard let initialized = jsonBool(dataObject["initialized"]),
            let valid = jsonBool(dataObject["valid"]) else {
        return .invalid("Doctor data is missing required boolean `initialized` or `valid` fields.")
      }
      let warnings: [String]
      if let rawWarnings = dataObject["warnings"] as? [Any] {
        warnings = rawWarnings.compactMap { $0 as? String }
      } else {
        warnings = []
      }
      let data = CLIDoctorData(
        dataDirectory: dataObject["dataDirectory"] as? String,
        learningDatabasePath: dataObject["learningDatabasePath"] as? String,
        lexiconDatabasePath: dataObject["lexiconDatabasePath"] as? String,
        initialized: initialized,
        valid: valid,
        learningValid: jsonBool(dataObject["learningValid"]),
        lexiconValid: jsonBool(dataObject["lexiconValid"]),
        learningSchemaVersion: dataObject["learningSchemaVersion"] as? String,
        lexiconSchemaVersion: jsonInt(dataObject["lexiconSchemaVersion"]),
        learningProblem: dataObject["learningProblem"] as? String,
        lexiconProblem: dataObject["lexiconProblem"] as? String,
        vocabularyCount: jsonInt(dataObject["vocabularyCount"]),
        captureCount: jsonInt(dataObject["captureCount"]),
        reviewLogCount: jsonInt(dataObject["reviewLogCount"]),
        lexiconSourceCount: jsonInt(dataObject["lexiconSourceCount"]),
        studySessionCount: jsonInt(dataObject["studySessionCount"]),
        lexiconEntryCount: jsonInt(dataObject["lexiconEntryCount"]),
        dataDirectoryExists: jsonBool(dataObject["dataDirectoryExists"]),
        dataDirectoryWritable: jsonBool(dataObject["dataDirectoryWritable"]),
        writeLockExists: jsonBool(dataObject["writeLockExists"]),
        writeLockHeld: jsonBool(dataObject["writeLockHeld"]),
        pendingLexiconTransitions: jsonInt(dataObject["pendingLexiconTransitions"]),
        warnings: warnings
      )
      return .success(CLIDoctorEnvelope(ok: true, command: command, data: data, error: nil))
    }

    guard let errorObject = object["error"] as? [String: Any] else {
      return .invalid("Doctor failure envelope is missing an `error` object.")
    }
    let errorInfo = CLIDoctorErrorInfo(
      code: errorObject["code"] as? String,
      message: errorObject["message"] as? String ?? "",
      hint: errorObject["hint"] as? String
    )
    return .success(CLIDoctorEnvelope(ok: false, command: command, data: nil, error: errorInfo))
  }

  /// 解析 `ric --version` 或 `ric 0.2.4` 输出中的版本号。
  static func parseBinaryVersion(_ output: String) -> String? {
    let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }
    let tokens = trimmed.split(whereSeparator: \.isWhitespace).map(String.init)
    switch tokens.count {
    case 1:
      return SemanticVersion.parse(tokens[0]) != nil ? tokens[0] : nil
    case 2 where tokens[0].lowercased() == "ric":
      return SemanticVersion.parse(tokens[1]) != nil ? tokens[1] : nil
    default:
      return nil
    }
  }

  /// 按冒号拆分 PATH，逐项去空白、丢弃空项，并按字面值保序去重。
  static func deduplicatedPathEntries(_ rawPath: String) -> [String] {
    var seen = Set<String>()
    var result: [String] = []
    for rawEntry in rawPath.split(separator: ":", omittingEmptySubsequences: false) {
      let entry = String(rawEntry).trimmingCharacters(in: .whitespacesAndNewlines)
      guard !entry.isEmpty, seen.insert(entry).inserted else { continue }
      result.append(entry)
    }
    return result
  }

  /// 展开开头的 `~` / `~` 或 `$HOME`，并去掉末尾斜杠、规范冗余路径。
  static func expandPathEntry(_ entry: String, homeDirectory: String) -> String {
    var value = entry.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !value.isEmpty else { return "" }
    let home = (homeDirectory.trimmingCharacters(in: .whitespacesAndNewlines) as NSString).standardizingPath

    if value == "~" || value == "$HOME" || value == "${HOME}" {
      value = home
    } else if value.hasPrefix("~/") {
      value = (home as NSString).appendingPathComponent(String(value.dropFirst(2)))
    } else if value.hasPrefix("$HOME/") {
      value = (home as NSString).appendingPathComponent(String(value.dropFirst("$HOME/".count)))
    } else if value.hasPrefix("${HOME}/") {
      value = (home as NSString).appendingPathComponent(String(value.dropFirst("${HOME}/".count)))
    }

    if value == "/" { return "/" }
    return (value as NSString).standardizingPath
  }

  /// 将 PATH 中每一项展开后与目标目录做标准化比较。
  static func isDirectoryOnPath(_ directory: String, pathValue: String, homeDirectory: String) -> Bool {
    let target = expandPathEntry(directory, homeDirectory: homeDirectory)
    guard !target.isEmpty else { return false }
    for entry in deduplicatedPathEntries(pathValue) {
      if expandPathEntry(entry, homeDirectory: homeDirectory) == target {
        return true
      }
    }
    return false
  }

  /// 候选可执行文件顺序：常见前缀，再追加 PATH 中的目录；按展开后的路径保序去重。
  static func candidateExecutablePaths(homeDirectory: String, pathValue: String) -> [String] {
    let home = expandPathEntry(homeDirectory, homeDirectory: homeDirectory)
    var seen = Set<String>()
    var result: [String] = []

    func appendCandidate(_ raw: String) {
      let normalized = expandPathEntry(raw, homeDirectory: homeDirectory)
      guard !normalized.isEmpty, seen.insert(normalized).inserted else { return }
      result.append(normalized)
    }

    if !home.isEmpty {
      appendCandidate((home as NSString).appendingPathComponent(".local/bin/ric"))
    }
    appendCandidate("/opt/homebrew/bin/ric")
    appendCandidate("/usr/local/bin/ric")

    for entry in deduplicatedPathEntries(pathValue) {
      let directory = expandPathEntry(entry, homeDirectory: homeDirectory)
      guard !directory.isEmpty else { continue }
      appendCandidate((directory as NSString).appendingPathComponent("ric"))
    }
    return result
  }

  /// 从 `<prefix>/bin/ric` 推断安装前缀；其他布局返回 nil。
  static func inferPrefix(fromExecutablePath path: String) -> String? {
    let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }
    let normalized = (trimmed as NSString).standardizingPath
    let components = (normalized as NSString).pathComponents
    guard components.count >= 3 else { return nil }
    guard components.last == "ric", components[components.count - 2] == "bin" else {
      return nil
    }
    let binDirectory = (normalized as NSString).deletingLastPathComponent
    let prefix = (binDirectory as NSString).deletingLastPathComponent
    return prefix == "" ? nil : prefix
  }

  /// 合并脚本元数据与探测到的二进制信息。
  static func deriveInstallation(
    executablePath: String,
    resolvedBinaryPath: String?,
    metadataPath: String?,
    metadataData: Data?,
    observedVersion: String?,
    skillPath: String?,
    skillExists: Bool,
    appVersion: String?
  ) -> CLIInstallation {
    if let metadataData, let metadata = CLIInstallMetadata.parse(metadataData) {
      let resolvedBinary: String?
      if let metadataBinary = metadata.binary, !metadataBinary.isEmpty {
        // 安装器写入的 binary 是绝对路径；相对值无法可靠定位，回退到已解析路径。
        resolvedBinary = metadataBinary.hasPrefix("/")
          ? metadataBinary
          : (resolvedBinaryPath ?? metadataBinary)
      } else {
        resolvedBinary = resolvedBinaryPath
      }
      let chosenSkillPath = skillPath
        ?? joinedPath(metadata.prefix, ["share", "ric", "SKILL.md"])
      return CLIInstallation(
        executablePath: executablePath,
        resolvedBinaryPath: resolvedBinary,
        prefix: metadata.prefix,
        version: metadata.version,
        installedAt: metadata.installedAt,
        kind: .managed,
        metadataPath: metadataPath,
        skillPath: chosenSkillPath,
        skillExists: skillExists,
        versionComparison: deriveVersionComparison(installed: metadata.version, appVersion: appVersion)
      )
    }

    let inferredPrefix = inferPrefix(fromExecutablePath: executablePath)
    let chosenSkillPath = skillPath
      ?? inferredPrefix.flatMap { joinedPath($0, ["share", "ric", "SKILL.md"]) }
    return CLIInstallation(
      executablePath: executablePath,
      resolvedBinaryPath: resolvedBinaryPath,
      prefix: inferredPrefix,
      version: observedVersion,
      installedAt: nil,
      kind: .unmanaged,
      metadataPath: nil,
      skillPath: chosenSkillPath,
      skillExists: skillExists,
      versionComparison: deriveVersionComparison(installed: observedVersion, appVersion: appVersion)
    )
  }

  /// 用 SemanticVersion 比较 CLI 与 App 版本；任一不可解析则返回 .unknown。
  static func deriveVersionComparison(installed: String?, appVersion: String?) -> CLIVersionComparison {
    guard let installed, let appVersion else { return .unknown }
    let trimmedInstalled = installed.trimmingCharacters(in: .whitespacesAndNewlines)
    let trimmedApp = appVersion.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let installedVersion = SemanticVersion.parse(trimmedInstalled),
          let appSemanticVersion = SemanticVersion.parse(trimmedApp) else {
      return .unknown
    }
    if installedVersion == appSemanticVersion {
      return .matches
    }
    return .differs(installed: trimmedInstalled, app: trimmedApp)
  }

  static func installCommand() -> String {
    "scripts/install-ric-cli.sh"
  }

  static func upgradeCommand() -> String {
    "scripts/install-ric-cli.sh"
  }

  static func uninstallCommand() -> String {
    "scripts/uninstall-ric-cli.sh"
  }

  static func doctorCommand(executablePath: String) -> String {
    "\(shellSingleQuoted(executablePath)) doctor --json"
  }

  static func pathExportCommand(binDirectory: String, homeDirectory: String) -> String {
    let rawDirectory = binDirectory.trimmingCharacters(in: .whitespacesAndNewlines)
    let home = (homeDirectory.trimmingCharacters(in: .whitespacesAndNewlines) as NSString).standardizingPath
    let expanded = expandPathEntry(rawDirectory, homeDirectory: home)

    if home != "/" {
      if expanded == home {
        return "export PATH=\"$HOME:$PATH\""
      }
      let homePrefix = home.hasSuffix("/") ? home : home + "/"
      if expanded.hasPrefix(homePrefix) {
        let relative = String(expanded.dropFirst(homePrefix.count))
        if relative.isEmpty {
          return "export PATH=\"$HOME:$PATH\""
        }
        let escapedRelative = escapeDoubleQuoted(relative)
        return "export PATH=\"$HOME/\(escapedRelative):$PATH\""
      }
    }

    let escaped = escapeDoubleQuoted(expanded)
    return "export PATH=\"\(escaped):$PATH\""
  }

  // MARK: - Private Parsing Helpers

  private static func jsonBool(_ value: Any?) -> Bool? {
    guard let value else { return nil }
    guard CFGetTypeID(value as AnyObject) == CFBooleanGetTypeID() else { return nil }
    return value as? Bool
  }

  private static func jsonInt(_ value: Any?) -> Int? {
    guard let value, let number = value as? NSNumber,
          CFGetTypeID(number) != CFBooleanGetTypeID() else {
      return nil
    }
    let doubleValue = number.doubleValue
    guard doubleValue.isFinite, doubleValue.rounded() == doubleValue,
          doubleValue >= Double(Int.min), doubleValue <= Double(Int.max) else {
      return nil
    }
    return number.intValue
  }

  fileprivate static func joinedPath(_ base: String, _ components: [String]) -> String {
    components.reduce(base) { partial, component in
      (partial as NSString).appendingPathComponent(component)
    }
  }

  private static func shellSingleQuoted(_ value: String) -> String {
    "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
  }

  private static func escapeDoubleQuoted(_ value: String) -> String {
    var escaped = value.replacingOccurrences(of: "\\", with: "\\\\")
    escaped = escaped.replacingOccurrences(of: "\"", with: "\\\"")
    escaped = escaped.replacingOccurrences(of: "$", with: "\\$")
    escaped = escaped.replacingOccurrences(of: "`", with: "\\`")
    return escaped
  }
}

// MARK: - Doctor Process Helpers

nonisolated private final class DoctorRunGate: @unchecked Sendable {
  private let lock = NSLock()
  private var finished = false

  func tryFinish() -> Bool {
    lock.lock()
    defer { lock.unlock() }
    guard !finished else { return false }
    finished = true
    return true
  }
}

nonisolated private final class DoctorProcessOutputBox: @unchecked Sendable {
  private let lock = NSLock()
  private var stdoutData = Data()
  private var stderrData = Data()
  private var exitStatus: Int32 = 0

  func setStdout(_ data: Data) {
    lock.lock()
    stdoutData = data
    lock.unlock()
  }

  func setStderr(_ data: Data) {
    lock.lock()
    stderrData = data
    lock.unlock()
  }

  func setExitStatus(_ status: Int32) {
    lock.lock()
    exitStatus = status
    lock.unlock()
  }

  func snapshot() -> (stdout: Data, stderr: Data, exitStatus: Int32) {
    lock.lock()
    defer { lock.unlock() }
    return (stdoutData, stderrData, exitStatus)
  }
}

// MARK: - Service

@MainActor
final class CLIIntegrationService: ObservableObject {
  static let shared = CLIIntegrationService()
  nonisolated static let doctorTimeout: TimeInterval = 5

  @Published private(set) var snapshot: CLIIntegrationSnapshot
  @Published private(set) var isRunningDoctor = false
  @Published private(set) var lastDoctorOutcome: CLIDoctorRunOutcome?

  init() {
    self.snapshot = CLIIntegrationSnapshot(
      installation: nil,
      pathStatus: CLIPathStatus(directory: "", isOnPath: false, exportCommand: "", pathValue: ""),
      skillPath: "",
      skillExists: false,
      appVersion: "",
      dataDirectoryPath: "",
      bundledExecutablePath: nil
    )
    refresh()
  }

  /// 只读探测本机 CLI 安装、PATH 与 SKILL.md 状态。
  func refresh() {
    let fileManager = FileManager.default
    let home = NSHomeDirectory()
    let pathValue = ProcessInfo.processInfo.environment["PATH"] ?? ""
    let candidates = CLIIntegration.candidateExecutablePaths(
      homeDirectory: home,
      pathValue: pathValue
    )

    let foundPath = candidates.first { Self.isExecutableRegularFile($0, fileManager: fileManager) }
    let installation: CLIInstallation?
    let fallbackSkillPath = CLIIntegration.joinedPath(
      home,
      [".local", "share", "ric", "SKILL.md"]
    )
    let skillPath: String
    let skillExists: Bool

    if let foundPath {
      let prefix = CLIIntegration.inferPrefix(fromExecutablePath: foundPath)
      let metadataPath = prefix.map {
        CLIIntegration.joinedPath($0, ["libexec", "ric", "INSTALL.json"])
      }
      var metadataData: Data?
      if let metadataPath, fileManager.fileExists(atPath: metadataPath) {
        metadataData = try? Data(contentsOf: URL(fileURLWithPath: metadataPath))
      }

      let resolvedBinaryPath = Self.symlinkDestination(of: foundPath, fileManager: fileManager)
        ?? foundPath
      let inferredSkillPath = prefix.map {
        CLIIntegration.joinedPath($0, ["share", "ric", "SKILL.md"])
      }
      let inferredSkillExists = inferredSkillPath.map {
        fileManager.fileExists(atPath: $0)
      } ?? false

      // refresh 不启动子进程，未受管安装的版本在同步探测时保持 nil。
      let derived = CLIIntegration.deriveInstallation(
        executablePath: foundPath,
        resolvedBinaryPath: resolvedBinaryPath,
        metadataPath: metadataPath,
        metadataData: metadataData,
        observedVersion: nil,
        skillPath: inferredSkillPath,
        skillExists: inferredSkillExists,
        appVersion: AppUpdateCoordinator.installedVersion.displayString
      )
      installation = derived
      if let derivedSkillPath = derived.skillPath {
        skillPath = derivedSkillPath
        skillExists = derived.skillExists
      } else {
        skillPath = fallbackSkillPath
        skillExists = fileManager.fileExists(atPath: fallbackSkillPath)
      }
    } else {
      installation = nil
      skillPath = fallbackSkillPath
      skillExists = fileManager.fileExists(atPath: fallbackSkillPath)
    }

    let binDirectory: String
    if let prefix = installation?.prefix, !prefix.isEmpty {
      binDirectory = CLIIntegration.joinedPath(prefix, ["bin"])
    } else {
      binDirectory = CLIIntegration.joinedPath(home, [".local", "bin"])
    }
    let isOnPath = CLIIntegration.isDirectoryOnPath(
      binDirectory,
      pathValue: pathValue,
      homeDirectory: home
    )
    let exportCommand = CLIIntegration.pathExportCommand(
      binDirectory: binDirectory,
      homeDirectory: home
    )
    let pathStatus = CLIPathStatus(
      directory: binDirectory,
      isOnPath: isOnPath,
      exportCommand: exportCommand,
      pathValue: pathValue
    )

    let appVersion = AppUpdateCoordinator.installedVersion.displayString
    let dataDirectoryPath = Storage.shared.dataDirectoryURL.path
    let bundleURL = Bundle.main.bundleURL
    let bundledCandidates = [
      bundleURL.appendingPathComponent("Contents/Helpers/ric").path,
      bundleURL.appendingPathComponent("Contents/MacOS/ric").path
    ]
    let bundledExecutablePath = bundledCandidates.first {
      Self.isExecutableRegularFile($0, fileManager: fileManager)
    }

    snapshot = CLIIntegrationSnapshot(
      installation: installation,
      pathStatus: pathStatus,
      skillPath: skillPath,
      skillExists: skillExists,
      appVersion: appVersion,
      dataDirectoryPath: dataDirectoryPath,
      bundledExecutablePath: bundledExecutablePath
    )
  }

  /// 直接以安装路径执行 `ric doctor --json`，不经过 shell，并强制 5 秒超时。
  @discardableResult
  func runDoctor() async -> CLIDoctorRunOutcome {
    guard let installation = snapshot.installation else {
      let outcome = CLIDoctorRunOutcome.failed("ric executable not found")
      lastDoctorOutcome = outcome
      return outcome
    }

    isRunningDoctor = true
    defer { isRunningDoctor = false }

    let outcome = await Self.executeDoctor(
      executablePath: installation.executablePath,
      timeout: Self.doctorTimeout
    )
    lastDoctorOutcome = outcome
    return outcome
  }

  // MARK: - Private Probing

  private static func isExecutableRegularFile(_ path: String, fileManager: FileManager) -> Bool {
    guard !path.isEmpty, fileManager.isExecutableFile(atPath: path) else { return false }
    let resolvedURL = URL(fileURLWithPath: path).resolvingSymlinksInPath()
    let values = try? resolvedURL.resourceValues(forKeys: [.isRegularFileKey])
    return values?.isRegularFile == true
  }

  private static func symlinkDestination(of path: String, fileManager: FileManager) -> String? {
    guard let destination = try? fileManager.destinationOfSymbolicLink(atPath: path) else {
      return nil
    }
    if destination.hasPrefix("/") {
      return (destination as NSString).standardizingPath
    }
    let parent = (path as NSString).deletingLastPathComponent
    let combined = (parent as NSString).appendingPathComponent(destination)
    return (combined as NSString).standardizingPath
  }

  // MARK: - Private Doctor Execution

  nonisolated private static func executeDoctor(
    executablePath: String,
    timeout: TimeInterval
  ) async -> CLIDoctorRunOutcome {
    let process = Process()
    let stdoutPipe = Pipe()
    let stderrPipe = Pipe()
    process.executableURL = URL(fileURLWithPath: executablePath)
    process.arguments = ["doctor", "--json"]
    process.standardOutput = stdoutPipe
    process.standardError = stderrPipe
    process.standardInput = FileHandle.nullDevice

    do {
      try process.run()
    } catch {
      return .failed(error.localizedDescription)
    }

    let stdoutHandle = stdoutPipe.fileHandleForReading
    let stderrHandle = stderrPipe.fileHandleForReading
    let gate = DoctorRunGate()
    let outputBox = DoctorProcessOutputBox()

    return await withTaskCancellationHandler {
      await withCheckedContinuation { continuation in
        let group = DispatchGroup()

        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
          let data = stdoutHandle.readDataToEndOfFile()
          outputBox.setStdout(data)
          group.leave()
        }

        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
          let data = stderrHandle.readDataToEndOfFile()
          outputBox.setStderr(data)
          group.leave()
        }

        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
          process.waitUntilExit()
          outputBox.setExitStatus(process.terminationStatus)
          group.leave()
        }

        group.notify(queue: DispatchQueue.global(qos: .userInitiated)) {
          guard gate.tryFinish() else { return }
          let output = outputBox.snapshot()
          let stdoutText = String(decoding: output.stdout, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
          let stderrText = String(decoding: output.stderr, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
          let rawOutput = stdoutText.isEmpty ? stderrText : stdoutText

          let parseResult = CLIIntegration.parseDoctorEnvelope(Data(stdoutText.utf8))
          switch parseResult {
          case .success(let envelope):
            continuation.resume(returning: .finished(CLIDoctorRunResult(
              envelope: envelope,
              rawOutput: rawOutput,
              exitCode: output.exitStatus
            )))
          case .invalid(let reason):
            let detail = stderrText.isEmpty ? reason : "\(reason): \(stderrText)"
            continuation.resume(returning: .failed(detail))
          }
        }

        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout) {
          guard gate.tryFinish() else { return }
          if process.isRunning {
            process.terminate()
          }
          continuation.resume(returning: .failed("Timed out after 5 seconds"))
        }
      }
    } onCancel: {
      if process.isRunning {
        process.terminate()
      }
    }
  }
}
