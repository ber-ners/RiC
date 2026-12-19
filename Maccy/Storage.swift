import CryptoKit
import Defaults
import Darwin
import Foundation
import IOKit
import Observation
import OSLog
import Security
import SQLite3
import SwiftData

private let storageLogger = Logger(
  subsystem: Bundle.main.bundleIdentifier ?? "com.lexicontext.app",
  category: "Storage"
)

// MARK: - Phase 3: Keychain API Key Storage

/// API Key 持久化抽象协议，便于测试注入内存实现。
protocol APIKeyStoring: Sendable {
  func readKey() -> String?
  func saveKey(_ key: String) throws
  func deleteKey() throws
}

enum KeychainAPIKeyStoreError: LocalizedError {
  case osStatus(OSStatus)

  var errorDescription: String? {
    switch self {
    case .osStatus(let status):
      return "Keychain operation failed with status \(status)"
    }
  }
}

/// 基于 macOS 钥匙串（`kSecClassGenericPassword`）的安全存储实现。
struct KeychainAPIKeyStore: APIKeyStoring {
  private static let interactionLock = NSLock()

  let service: String
  let account: String

  init(
    service: String = Bundle.main.bundleIdentifier ?? "com.lexicontext.app",
    account: String = "deepseek_api_key"
  ) {
    self.service = service
    self.account = account
  }

  func readKey() -> String? {
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: account,
      kSecReturnData as String: true,
      kSecMatchLimit as String: kSecMatchLimitOne
    ]
    var item: CFTypeRef?
    let status = Self.withoutUserInteraction {
      SecItemCopyMatching(query as CFDictionary, &item)
    }
    guard status == errSecSuccess, let data = item as? Data else {
      return nil
    }
    let decoded = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
    return decoded?.isEmpty == true ? nil : decoded
  }

  func saveKey(_ key: String) throws {
    let data = Data(key.utf8)
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: account
    ]
    let updateAttributes: [String: Any] = [
      kSecValueData as String: data,
      kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
    ]

    let status = Self.withoutUserInteraction {
      let updateStatus = SecItemUpdate(query as CFDictionary, updateAttributes as CFDictionary)
      guard updateStatus == errSecItemNotFound else { return updateStatus }

      var addQuery = query
      addQuery[kSecValueData as String] = data
      addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
      return SecItemAdd(addQuery as CFDictionary, nil)
    }
    guard status == errSecSuccess else {
      throw KeychainAPIKeyStoreError.osStatus(status)
    }
  }

  func deleteKey() throws {
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: account
    ]
    let status = Self.withoutUserInteraction {
      SecItemDelete(query as CFDictionary)
    }
    guard status == errSecSuccess || status == errSecItemNotFound else {
      throw KeychainAPIKeyStoreError.osStatus(status)
    }
  }

  private static func withoutUserInteraction(_ operation: () -> OSStatus) -> OSStatus {
    // Existing credentials live in the file-based keychain. Its interaction setting is process-wide.
    interactionLock.lock()
    defer { interactionLock.unlock() }

    var previousSetting: DarwinBoolean = false
    let readStatus = SecKeychainGetUserInteractionAllowed(&previousSetting)
    guard readStatus == errSecSuccess else { return readStatus }

    let disableStatus = SecKeychainSetUserInteractionAllowed(false)
    guard disableStatus == errSecSuccess else { return disableStatus }
    defer { SecKeychainSetUserInteractionAllowed(previousSetting.boolValue) }

    return operation()
  }
}

/// 供单元测试与预览使用的内存 API Key 存储实现。
final class InMemoryAPIKeyStore: APIKeyStoring, @unchecked Sendable {
  private let lock = NSLock()
  private var storedValue: String?

  init(initialKey: String? = nil) {
    self.storedValue = initialKey
  }

  func readKey() -> String? {
    lock.lock()
    defer { lock.unlock() }
    return storedValue
  }

  func saveKey(_ key: String) throws {
    lock.lock()
    defer { lock.unlock() }
    storedValue = key
  }

  func deleteKey() throws {
    lock.lock()
    defer { lock.unlock() }
    storedValue = nil
  }
}

/// DeepSeek API Key 管理器：使用 macOS 钥匙串安全持久化，并在首次启动时自动迁移旧版加密文件或明文 UserDefaults。
@MainActor
@Observable
final class DeepSeekAPIKeyStore {
  static let shared = DeepSeekAPIKeyStore()

  private let store: any APIKeyStoring
  private var cachedKey: String

  var apiKey: String {
    get { cachedKey }
    set {
      guard newValue != cachedKey else { return }
      cachedKey = newValue
      persistKey(newValue)
    }
  }

  var hasConfiguredKey: Bool {
    !cachedKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  private convenience init() {
    let service = Bundle.main.bundleIdentifier ?? "com.lexicontext.app"
    let appSupportDir = URL.applicationSupportDirectory.appending(path: "LexiContext", directoryHint: .isDirectory)
    let legacyFileURL = appSupportDir.appending(path: ".deepseek_api_key")

    #if DEBUG
    if AppDelegate.isTesting || Storage.isPreview {
      self.init(
        store: InMemoryAPIKeyStore(),
        legacyEncryptedFileURL: nil,
        legacyService: service,
        legacyUserDefaultsReader: { "" },
        legacyUserDefaultsClearer: {}
      )
      return
    }
    #endif

    self.init(
      store: KeychainAPIKeyStore(service: service, account: "deepseek_api_key"),
      legacyEncryptedFileURL: legacyFileURL,
      legacyService: service,
      legacyUserDefaultsReader: { Defaults[.deepSeekAPIKey] },
      legacyUserDefaultsClearer: { Defaults[.deepSeekAPIKey] = "" }
    )
  }

  init(
    store: any APIKeyStoring,
    legacyEncryptedFileURL: URL? = nil,
    legacyService: String = Bundle.main.bundleIdentifier ?? "com.lexicontext.app",
    legacyUserDefaultsReader: (() -> String)? = nil,
    legacyUserDefaultsClearer: (() -> Void)? = nil
  ) {
    self.store = store
    self.cachedKey = ""

    // 1. 优先从 Keychain 读取
    if let keychainKey = store.readKey()?.trimmingCharacters(in: .whitespacesAndNewlines),
       !keychainKey.isEmpty {
      self.cachedKey = keychainKey
      if let reader = legacyUserDefaultsReader, !reader().isEmpty {
        legacyUserDefaultsClearer?()
      }
      if let legacyURL = legacyEncryptedFileURL, FileManager.default.fileExists(atPath: legacyURL.path) {
        try? FileManager.default.removeItem(at: legacyURL)
      }
      return
    }

    // 2. 迁移旧版 ~/.deepseek_api_key 混淆文件：先解密写入 Keychain，确认写入成功后再删除旧文件
    if let legacyURL = legacyEncryptedFileURL,
       let migratedFromFile = Self.readLegacyObfuscatedKey(from: legacyURL, service: legacyService),
       !migratedFromFile.isEmpty {
      self.cachedKey = migratedFromFile
      do {
        try store.saveKey(migratedFromFile)
        if store.readKey() == migratedFromFile {
          try? FileManager.default.removeItem(at: legacyURL)
          if let reader = legacyUserDefaultsReader, !reader().isEmpty {
            legacyUserDefaultsClearer?()
          }
          storageLogger.info("Migrated DeepSeek API key from legacy file to Keychain.")
        }
      } catch {
        storageLogger.error("Failed to migrate legacy API key file to Keychain: \(error.localizedDescription, privacy: .public)")
      }
      return
    }

    // 3. 兼容旧版 UserDefaults 明文迁移并清除
    if let reader = legacyUserDefaultsReader {
      let legacy = reader().trimmingCharacters(in: .whitespacesAndNewlines)
      if !legacy.isEmpty {
        self.cachedKey = legacy
        do {
          try store.saveKey(legacy)
          if store.readKey() == legacy {
            legacyUserDefaultsClearer?()
          }
        } catch {
          storageLogger.error("Failed to migrate UserDefaults API key to Keychain: \(error.localizedDescription, privacy: .public)")
        }
      }
    }
  }

  private func persistKey(_ value: String) {
    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
    do {
      if trimmed.isEmpty {
        try store.deleteKey()
      } else {
        try store.saveKey(trimmed)
      }
    } catch {
      storageLogger.error("Failed to persist DeepSeek API key in Keychain: \(error.localizedDescription, privacy: .public)")
    }
  }

  /// 仅供旧版文件迁移与迁移测试使用的遗留 AES-GCM 解密器。
  static func readLegacyObfuscatedKey(from url: URL, service: String) -> String? {
    guard let data = try? Data(contentsOf: url), !data.isEmpty else { return nil }
    do {
      let key = deriveLegacyDeviceKey(service: service)
      let box = try AES.GCM.SealedBox(combined: data)
      let decrypted = try AES.GCM.open(box, using: key)
      return String(data: decrypted, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
    } catch {
      storageLogger.error("Failed to decrypt legacy DeepSeek API key file: \(error.localizedDescription, privacy: .public)")
      return nil
    }
  }

  /// 仅供单元测试构造旧版 `.deepseek_api_key` 迁移样本使用。
  static func writeLegacyObfuscatedKey(_ plainKey: String, to url: URL, service: String) throws {
    let dir = url.deletingLastPathComponent()
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let key = deriveLegacyDeviceKey(service: service)
    let sealed = try AES.GCM.seal(Data(plainKey.utf8), using: key)
    guard let combined = sealed.combined else { return }
    try combined.write(to: url, options: [.atomic])
  }

  private static func deriveLegacyDeviceKey(service: String) -> SymmetricKey {
    let hardwareUUID = platformUUID() ?? NSUserName()
    let material = "LexiContext.APIKey.v1|\(service)|\(hardwareUUID)"
    let digest = SHA256.hash(data: Data(material.utf8))
    return SymmetricKey(data: digest)
  }

  private static func platformUUID() -> String? {
    let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPlatformExpertDevice"))
    guard service != 0 else { return nil }
    defer { IOObjectRelease(service) }
    guard let uuid = IORegistryEntryCreateCFProperty(
      service,
      kIOPlatformUUIDKey as CFString,
      kCFAllocatorDefault,
      0
    )?.takeRetainedValue() as? String else {
      return nil
    }
    return uuid
  }
}

// MARK: - Phase 2: Versioned SwiftData Storage & Safe Recovery

enum DatabaseOpenErrorCategory: Equatable, Sendable {
  case migrationOrSchemaIncompatible
  case corruptedFile
  case transientIO
}

enum DatabaseBackupKind: String, Sendable, Hashable {
  case manual
  case preRestore
  case corrupted

  var displayName: String {
    switch self {
    case .manual: return NSLocalizedString("Manual Backup", comment: "")
    case .preRestore: return NSLocalizedString("Pre-Restore Snapshot", comment: "")
    case .corrupted: return NSLocalizedString("Automatic Backup on Error", comment: "")
    }
  }
}

struct DatabaseBackupInfo: Identifiable, Hashable, Sendable {
  let url: URL
  let fileName: String
  let createdAt: Date
  let sizeBytes: Int64
  let kind: DatabaseBackupKind

  var id: String { url.path }

  var formattedSize: String {
    ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file)
  }
}

enum LearningExportFormat: String, CaseIterable, Identifiable, Sendable {
  case json
  case csv
  case ankiTSV
  case markdown

  var id: String { rawValue }

  var displayName: String {
    switch self {
    case .json: return NSLocalizedString("JSON (Full Lexicon & Learning History)", comment: "")
    case .csv: return NSLocalizedString("CSV (Word List & Learning Progress)", comment: "")
    case .ankiTSV: return NSLocalizedString("Anki TSV (Tab-Separated, Ready to Import)", comment: "")
    case .markdown: return NSLocalizedString("Markdown (Review Notes Grouped by Lexicon)", comment: "")
    }
  }

  var fileExtension: String {
    switch self {
    case .ankiTSV: return "tsv"
    case .markdown: return "md"
    default: return rawValue
    }
  }
}

@MainActor
final class Storage {
  /// `static let` 本身就是惰性且线程安全的单次初始化：首个真正需要数据库的调用方才触发
  /// 备份恢复/keychain 迁移，后续写入不会看到部分初始化的存储。
  static let shared = Storage()
  nonisolated static var isPreview: Bool {
    ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] == "1"
  }

  static let pendingRestoreMarkerFileName = ".pending_restore_backup"
  static let maxCorruptedBackupsToKeep = 3

  let container: ModelContainer
  var context: ModelContext { container.mainContext }
  let lexiconStore: LexiconStore

  let dataDirectoryURL: URL
  let learningDatabaseURL: URL
  let lexiconDatabaseURL: URL
  let databaseRecoveryWarning: String?
  let isUsingInMemoryFallback: Bool
  private(set) var isUsingTemporaryLexicon = false

  var size: String {
    let total = Self.sqliteBundleSize(at: learningDatabaseURL) + Self.sqliteBundleSize(at: lexiconDatabaseURL)
    guard total > 0 else { return "0 KB" }
    return ByteCountFormatter.string(fromByteCount: total, countStyle: .file)
  }

  private convenience init() {
    let directory = URL.applicationSupportDirectory.appending(path: "LexiContext", directoryHint: .isDirectory)
    #if DEBUG
    self.init(directory: directory, inMemory: AppDelegate.isTesting || Self.isPreview)
    #else
    self.init(directory: directory)
    #endif
  }

  init(
    directory: URL,
    inMemory: Bool = false,
    schema: Schema = Schema(versionedSchema: LearningSchemaV1.self),
    migrationPlan: (any SchemaMigrationPlan.Type)? = LearningMigrationPlan.self
  ) {
    self.dataDirectoryURL = directory
    let learningURL = directory.appending(path: "Learning.sqlite")
    let lexiconURL = directory.appending(path: "Lexicon.sqlite")
    self.learningDatabaseURL = learningURL
    self.lexiconDatabaseURL = lexiconURL

    if inMemory {
      (container, lexiconStore) = Self.makeInMemoryStores(schema: schema)
      databaseRecoveryWarning = nil
      isUsingInMemoryFallback = false
      return
    }

    do {
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
      let restoreWarning = Self.applyPendingRestoreIfNeeded(
        in: directory, learningURL: learningURL, schema: schema, migrationPlan: migrationPlan
      )
      let persistentContainer = try Self.openLearningContainer(at: learningURL, schema: schema, migrationPlan: migrationPlan)
      let index = Self.openLexiconOrTemporary(at: lexiconURL)
      container = persistentContainer
      lexiconStore = index.store
      isUsingTemporaryLexicon = index.warning != nil
      let warnings = [restoreWarning, index.warning].compactMap { $0 }
      databaseRecoveryWarning = warnings.isEmpty ? nil : warnings.joined(separator: "\n")
      isUsingInMemoryFallback = false
    } catch {
      let category = Self.classifyDatabaseOpenError(error, databaseURL: learningURL)
      switch category {
      case .migrationOrSchemaIncompatible:
        storageLogger.fault(
          "Database schema/migration incompatibility at \(learningURL.path, privacy: .public): \(error.localizedDescription, privacy: .public)"
        )
        // 严禁移动、重命名或删除原库，切至内存只读/临时模式并明确告知路径
        (container, lexiconStore) = Self.makeInMemoryStores(schema: schema)
        databaseRecoveryWarning = String(format: "The database version is incompatible. Original data is preserved at %@. Switched to in-memory mode; changes will not be saved.", String(describing: learningURL.path))
        isUsingInMemoryFallback = true

      case .corruptedFile:
        storageLogger.fault(
          "Corrupted SQLite database detected at \(learningURL.path, privacy: .public): \(error.localizedDescription, privacy: .public)"
        )
        // 复制备份（不移动原文件引用语义），保留最近 3 份，再重建空库
        guard let backupURL = Self.copyCorruptedSQLiteBundle(
          at: learningURL,
          keepLatest: Self.maxCorruptedBackupsToKeep
        ) else {
          (container, lexiconStore) = Self.makeInMemoryStores(schema: schema)
          databaseRecoveryWarning = NSLocalizedString("The study database is corrupted and a complete backup could not be created. The original file is preserved. Free up disk space or check directory permissions.", comment: "")
          isUsingInMemoryFallback = true
          return
        }
        Self.removeSQLiteBundleFiles(at: learningURL)
        do {
          let rebuiltContainer = try Self.openLearningContainer(at: learningURL, schema: schema, migrationPlan: migrationPlan)
          let index = Self.openLexiconOrTemporary(at: lexiconURL)
          container = rebuiltContainer
          lexiconStore = index.store
          isUsingTemporaryLexicon = index.warning != nil
          let recovered = String(format: "The local study database was found corrupted and rebuilt as an empty database. The original file is backed up as %@ and can be found in Settings → Review Plan.", String(describing: backupURL.lastPathComponent))
          databaseRecoveryWarning = [recovered, index.warning].compactMap { $0 }.joined(separator: "\n")
          isUsingInMemoryFallback = false
        } catch {
          storageLogger.fault("Failed to rebuild Learning.sqlite after corruption: \(error.localizedDescription, privacy: .public)")
          (container, lexiconStore) = Self.makeInMemoryStores(schema: schema)
          databaseRecoveryWarning = String(format: "The local study database was corrupted and could not be rebuilt. Switched to temporary in-memory mode. The original backup is at %@.", String(describing: directory.path))
          isUsingInMemoryFallback = true
        }

      case .transientIO:
        storageLogger.error("Failed to open RiC databases: \(error.localizedDescription, privacy: .public)")
        (container, lexiconStore) = Self.makeInMemoryStores(schema: schema)
        databaseRecoveryWarning = String(format: "The local database could not be opened. Original data is preserved at %@. Changes will not be saved; quit and reopen RiC.", String(describing: learningURL.path))
        isUsingInMemoryFallback = true
      }
    }
  }

  // MARK: - Manual Backup, Backup Listing, Export & Scheduled Restore

  /// 创建一份经过 `sqlite3_backup` 与 `PRAGMA quick_check` 校验的真实可恢复独立备份。
  @discardableResult
  func createManualBackup() throws -> DatabaseBackupInfo {
    guard !isUsingInMemoryFallback else {
      throw CocoaError(.fileWriteNoPermission, userInfo: [
        NSLocalizedDescriptionKey: NSLocalizedString("In emergency in-memory mode; the on-disk database cannot be backed up.", comment: "")
      ])
    }
    guard FileManager.default.fileExists(atPath: learningDatabaseURL.path) else {
      throw CocoaError(.fileNoSuchFile, userInfo: [
        NSLocalizedDescriptionKey: NSLocalizedString("No local study database file found.", comment: "")
      ])
    }

    if context.hasChanges {
      try context.save()
    }

    let fm = FileManager.default
    try fm.createDirectory(at: dataDirectoryURL, withIntermediateDirectories: true)
    let fileName = "Learning.sqlite.manual-\(Self.backupTimestampString())"
    let destURL = dataDirectoryURL.appending(path: fileName)
    let stageDir = dataDirectoryURL.appending(path: ".manual-backup-\(UUID().uuidString)", directoryHint: .isDirectory)
    try fm.createDirectory(at: stageDir, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: stageDir) }

    let stagedURL = stageDir.appending(path: "VerifiedBackup.sqlite")
    try Self.makeVerifiedSQLiteCopy(from: learningDatabaseURL, to: stagedURL)
    try fm.moveItem(at: stagedURL, to: destURL)

    let now = Date.now
    try? fm.setAttributes([.modificationDate: now], ofItemAtPath: destURL.path)
    Defaults[.lastBackupDate] = now
    let sizeBytes = Self.sqliteBundleSize(at: destURL)
    storageLogger.info("Created verified manual backup: \(fileName, privacy: .public)")
    return DatabaseBackupInfo(url: destURL, fileName: fileName, createdAt: now, sizeBytes: sizeBytes, kind: .manual)
  }

  /// 导出词库与学习记录到指定路径（JSON / CSV / Anki TSV / Markdown）。
  @discardableResult
  func exportLearningData(
    vocabularies: [Vocabulary],
    sessions: [StudySessionAnalyticsRecord],
    to destinationURL: URL,
    format: LearningExportFormat
  ) throws -> Int {
    let isoFormatter = ISO8601DateFormatter()
    switch format {
    case .json:
      struct ExportCapture: Encodable {
        let surfaceForm: String
        let contextSentence: String?
        let sourceAppName: String?
        let captureMode: String
        let capturedAt: String
      }
      struct ExportVocabulary: Encodable {
        let word: String
        let displayWord: String
        let phonetic: String?
        let partOfSpeech: String?
        let meaning: String?
        let lexiconTags: [String]
        let matchedLexiconName: String?
        let encounterCount: Int
        let fsrsState: String
        let stability: Double
        let difficulty: Double
        let reps: Int
        let lapses: Int
        let dueAt: String
        let createdAt: String
        let personalNote: String?
        let captures: [ExportCapture]
      }
      struct ExportSession: Encodable {
        let date: String
        let durationSeconds: Int
        let kind: String
      }
      struct ExportBundle: Encodable {
        let exportedAt: String
        let vocabularyCount: Int
        let studySessionCount: Int
        let vocabularies: [ExportVocabulary]
        let studySessions: [ExportSession]
      }

      let exportedVocabs = vocabularies.map { vocab in
        ExportVocabulary(
          word: vocab.word,
          displayWord: vocab.displayWord,
          phonetic: vocab.phonetic,
          partOfSpeech: vocab.partOfSpeech,
          meaning: vocab.meaning,
          lexiconTags: vocab.lexiconTags,
          matchedLexiconName: vocab.matchedLexiconName,
          encounterCount: vocab.encounterCount,
          fsrsState: vocab.resolvedFSRSState.displayName,
          stability: vocab.stability,
          difficulty: vocab.difficulty,
          reps: vocab.reps,
          lapses: vocab.lapses,
          dueAt: isoFormatter.string(from: vocab.dueAt),
          createdAt: isoFormatter.string(from: vocab.createdAt),
          personalNote: vocab.customNote,
          captures: vocab.captures.map { cap in
            ExportCapture(
              surfaceForm: cap.surfaceForm,
              contextSentence: cap.contextSentence,
              sourceAppName: cap.sourceAppName,
              captureMode: cap.captureMode,
              capturedAt: isoFormatter.string(from: cap.capturedAt)
            )
          }
        )
      }
      let exportedSessions = sessions.map { s in
        ExportSession(
          date: isoFormatter.string(from: s.startedAt ?? s.date),
          durationSeconds: s.durationSeconds,
          kind: StudySessionKind.parse(s.kind).displayName
        )
      }
      let bundle = ExportBundle(
        exportedAt: isoFormatter.string(from: .now),
        vocabularyCount: exportedVocabs.count,
        studySessionCount: exportedSessions.count,
        vocabularies: exportedVocabs,
        studySessions: exportedSessions
      )
      let encoder = JSONEncoder()
      encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
      let data = try encoder.encode(bundle)
      try data.write(to: destinationURL, options: [.atomic])
      return exportedVocabs.count

    case .csv:
      func csvEscape(_ value: String?) -> String {
        guard let value else { return "" }
        let cleaned = value.replacingOccurrences(of: "\r\n", with: " ").replacingOccurrences(of: "\n", with: " ")
        if cleaned.contains(",") || cleaned.contains("\"") {
          return "\"" + cleaned.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return cleaned
      }
      var lines = ["word,phonetic,part_of_speech,meaning,lexicon,state,reps,lapses,due_at,primary_sentence,source_app,personal_note"]
      for vocab in vocabularies {
        let row = [
          csvEscape(vocab.displayWord),
          csvEscape(vocab.phonetic),
          csvEscape(vocab.partOfSpeech),
          csvEscape(vocab.meaning),
          csvEscape(vocab.matchedLexiconName),
          csvEscape(vocab.resolvedFSRSState.displayName),
          "\(vocab.reps)",
          "\(vocab.lapses)",
          csvEscape(isoFormatter.string(from: vocab.dueAt)),
          csvEscape(vocab.primaryCapture?.contextSentence),
          csvEscape(vocab.primaryCapture?.sourceAppName),
          csvEscape(vocab.customNote)
        ].joined(separator: ",")
        lines.append(row)
      }
      let content = "\u{FEFF}" + lines.joined(separator: "\n")
      try content.write(to: destinationURL, atomically: true, encoding: .utf8)
      return vocabularies.count

    case .ankiTSV:
      let records = vocabularies.map(\.exportableRecord)
      let content = AnkiTSVExporter.export(records)
      try content.write(to: destinationURL, atomically: true, encoding: .utf8)
      return records.count

    case .markdown:
      let records = vocabularies.map(\.exportableRecord)
      let content = MarkdownExporter.export(records, grouping: .lexicon)
      try content.write(to: destinationURL, atomically: true, encoding: .utf8)
      return records.count
    }
  }

  func listCorruptedBackups() -> [DatabaseBackupInfo] {
    Self.listBackups(in: dataDirectoryURL)
  }

  private static let backupPrefixes: [(prefix: String, kind: DatabaseBackupKind)] = [
    ("Learning.sqlite.manual-", .manual),
    ("Learning.sqlite.pre-restore-", .preRestore),
    ("Learning.sqlite.corrupted-", .corrupted)
  ]

  private static func backupKind(for fileName: String) -> DatabaseBackupKind? {
    backupPrefixes.first { fileName.hasPrefix($0.prefix) }?.kind
  }

  /// 校验标记文件里的备份名，避免为确认单个名字而枚举并 stat 整个备份目录。
  static func isValidBackupFileName(_ name: String) -> Bool {
    guard !name.isEmpty, name == (name as NSString).lastPathComponent else { return false }
    return backupKind(for: name) != nil
  }

  static func listBackups(in directory: URL) -> [DatabaseBackupInfo] {
    guard let entries = try? FileManager.default.contentsOfDirectory(
      at: directory,
      includingPropertiesForKeys: [.contentModificationDateKey, .creationDateKey, .fileSizeKey],
      options: [.skipsHiddenFiles]
    ) else {
      return []
    }

    return entries
      .compactMap { url -> DatabaseBackupInfo? in
        let name = url.lastPathComponent
        let isSidecar = name.hasSuffix("-wal") || name.hasSuffix("-shm")
        guard !isSidecar, let kind = backupKind(for: name) else { return nil }
        // 主文件大小与日期在同一次 resourceValues 调用里取得；
        // 仅为 sidecar 额外 stat 两次，不再对每个备份重复枚举 SQLite 文件组。
        let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .creationDateKey, .fileSizeKey])
        let date = values?.contentModificationDate ?? values?.creationDate ?? .distantPast
        let size = Int64(values?.fileSize ?? 0) + sqliteSidecarSize(at: url)
        return DatabaseBackupInfo(url: url, fileName: name, createdAt: date, sizeBytes: size, kind: kind)
      }
      .sorted { $0.createdAt > $1.createdAt }
  }

  var pendingRestoreBackupName: String? {
    let markerURL = dataDirectoryURL.appending(path: Self.pendingRestoreMarkerFileName)
    guard let raw = try? String(contentsOf: markerURL, encoding: .utf8) else { return nil }
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? nil : trimmed
  }

  func scheduleRestoreFromBackup(_ backupURL: URL) throws {
    guard FileManager.default.fileExists(atPath: backupURL.path) else {
      throw CocoaError(.fileNoSuchFile)
    }
    let markerURL = dataDirectoryURL.appending(path: Self.pendingRestoreMarkerFileName)
    try backupURL.lastPathComponent.write(to: markerURL, atomically: true, encoding: .utf8)
  }

  func cancelScheduledRestore() {
    let markerURL = dataDirectoryURL.appending(path: Self.pendingRestoreMarkerFileName)
    try? FileManager.default.removeItem(at: markerURL)
  }

  @discardableResult
  static func applyPendingRestoreIfNeeded(
    in directory: URL,
    learningURL: URL,
    schema: Schema = Schema(versionedSchema: LearningSchemaV1.self),
    migrationPlan: (any SchemaMigrationPlan.Type)? = LearningMigrationPlan.self
  ) -> String? {
    let fm = FileManager.default
    let markerURL = directory.appending(path: pendingRestoreMarkerFileName)
    guard fm.fileExists(atPath: markerURL.path) else { return nil }
    let work = directory.appending(path: ".restore-\(UUID().uuidString)", directoryHint: .isDirectory)
    defer { try? fm.removeItem(at: work) }

    do {
      let name = try String(contentsOf: markerURL, encoding: .utf8)
        .trimmingCharacters(in: .whitespacesAndNewlines)
      guard Self.isValidBackupFileName(name),
            fm.fileExists(atPath: directory.appending(path: name).path) else {
        throw CocoaError(.fileReadCorruptFile)
      }
      try fm.createDirectory(at: work, withIntermediateDirectories: false)
      let candidate = work.appending(path: "Candidate.sqlite")
      try copySQLiteBundle(from: directory.appending(path: name), to: candidate)
      let verified = work.appending(path: "Verified.sqlite")
      try makeVerifiedSQLiteCopy(from: candidate, to: verified)
      // Test the same schema and migration the live database will use before replacing it.
      _ = try openLearningContainer(at: verified, schema: schema, migrationPlan: migrationPlan)
      let staged = work.appending(path: "Replacement.sqlite")
      try makeVerifiedSQLiteCopy(from: verified, to: staged)

      if fm.fileExists(atPath: learningURL.path) {
        let preRestore = directory.appending(path: "Learning.sqlite.pre-restore-\(backupTimestampString())")
        try copySQLiteBundle(from: learningURL, to: preRestore)
      }

      // A SQLite backup is a standalone database. Keep existing sidecars away from it
      // and restore them if the atomic replacement of the main file fails.
      let processingMarker = work.appending(path: "RestoreRequest")
      try fm.moveItem(at: markerURL, to: processingMarker)
      var moved: [(original: URL, staged: URL)] = []
      do {
        for suffix in ["-wal", "-shm"] {
          let original = URL(fileURLWithPath: learningURL.path + suffix)
          guard fm.fileExists(atPath: original.path) else { continue }
          let destination = work.appending(path: "Previous" + suffix)
          try fm.moveItem(at: original, to: destination)
          moved.append((original, destination))
        }
        guard rename(staged.path, learningURL.path) == 0 else {
          throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
      } catch {
        for item in moved.reversed() {
          do {
            try fm.moveItem(at: item.staged, to: item.original)
          } catch {
            storageLogger.error("Failed to put back an SQLite sidecar: \(error.localizedDescription, privacy: .public)")
          }
        }
        do {
          try fm.moveItem(at: processingMarker, to: markerURL)
        } catch {
          storageLogger.error("Failed to restore the pending request: \(error.localizedDescription, privacy: .public)")
        }
        throw error
      }

      storageLogger.info("Restored Learning.sqlite from backup \(name, privacy: .public).")
      return nil
    } catch {
      storageLogger.error("Learning database restore failed: \(error.localizedDescription, privacy: .public)")
      return NSLocalizedString("The selected backup could not be verified or restored. Cancel the schedule or choose another backup in Settings → Review Plan.", comment: "")
    }
  }

  private static func makeVerifiedSQLiteCopy(from source: URL, to destination: URL) throws {
    func check(_ code: Int32, expected: Int32 = SQLITE_OK) throws {
      guard code == expected else { throw CocoaError(.fileReadCorruptFile) }
    }

    var input: OpaquePointer?
    var output: OpaquePointer?
    defer {
      if let output { sqlite3_close(output) }
      if let input { sqlite3_close(input) }
    }
    try check(sqlite3_open_v2(source.path, &input, SQLITE_OPEN_READONLY, nil))
    try check(sqlite3_open_v2(destination.path, &output, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil))
    guard let backup = sqlite3_backup_init(output, "main", input, "main") else {
      throw CocoaError(.fileReadCorruptFile)
    }
    let result = sqlite3_backup_step(backup, -1)
    let finish = sqlite3_backup_finish(backup)
    try check(result, expected: SQLITE_DONE)
    try check(finish)

    // Fold the copied database into one file, including any committed WAL content.
    try check(sqlite3_exec(output, "PRAGMA journal_mode = DELETE;", nil, nil, nil))
    var statement: OpaquePointer?
    defer { if let statement { sqlite3_finalize(statement) } }
    try check(sqlite3_prepare_v2(output, "PRAGMA quick_check(1);", -1, &statement, nil))
    try check(sqlite3_step(statement), expected: SQLITE_ROW)
    guard let value = sqlite3_column_text(statement, 0), String(cString: value) == "ok" else {
      throw CocoaError(.fileReadCorruptFile)
    }
    // Make sure this is a SwiftData learning store, rather than another SQLite file.
    let previous = sqlite3_finalize(statement)
    statement = nil
    try check(previous)
    try check(sqlite3_prepare_v2(output, "SELECT 1 FROM Z_METADATA, ZVOCABULARY, ZCAPTURE, ZREVIEWLOG, ZLEXICONSOURCE, ZSTUDYSESSION LIMIT 0;", -1, &statement, nil))
  }

  // MARK: - Error Classification & Corruption Backup Helpers

  static func classifyDatabaseOpenError(_ error: Error, databaseURL: URL) -> DatabaseOpenErrorCategory {
    let nsError = error as NSError
    let combinedMessage = describeErrorChain(nsError).lowercased()

    // 1. 优先识别 CoreData / SwiftData 迁移或 Schema 不兼容错误
    let migrationErrorCodes: Set<Int> = [
      134020, 134100, 134110, 134120, 134130, 134140, 134150, 134160, 134170, 134180, 134190
    ]
    if containsErrorCode(nsError, in: migrationErrorCodes)
      || combinedMessage.contains("migration")
      || combinedMessage.contains("incompatible")
      || combinedMessage.contains("model configuration")
      || combinedMessage.contains("version hash")
      || combinedMessage.contains("schema") {
      return .migrationOrSchemaIncompatible
    }

    // 2. 识别真正的 SQLite 文件损坏
    if combinedMessage.contains("malformed")
      || combinedMessage.contains("corrupt")
      || combinedMessage.contains("not a database")
      || combinedMessage.contains("file is encrypted")
      || isSQLiteFileCorrupted(at: databaseURL) {
      return .corruptedFile
    }

    return .transientIO
  }

  /// 用原生 SQLite 只读方式执行 `PRAGMA quick_check`，判断文件是否真正损坏。
  static func isSQLiteFileCorrupted(at url: URL) -> Bool {
    guard FileManager.default.fileExists(atPath: url.path) else { return false }
    let fileSize = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
    guard fileSize > 0 else { return false }

    var db: OpaquePointer?
    let openStatus = sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY, nil)
    defer {
      if let db { sqlite3_close(db) }
    }
    if openStatus == SQLITE_CORRUPT || openStatus == SQLITE_NOTADB {
      return true
    }
    guard openStatus == SQLITE_OK, let db else {
      return false
    }

    var stmt: OpaquePointer?
    let prepStatus = sqlite3_prepare_v2(db, "PRAGMA quick_check(1);", -1, &stmt, nil)
    defer {
      if let stmt { sqlite3_finalize(stmt) }
    }
    if prepStatus == SQLITE_CORRUPT || prepStatus == SQLITE_NOTADB {
      return true
    }
    guard prepStatus == SQLITE_OK, let stmt else {
      return false
    }
    let stepStatus = sqlite3_step(stmt)
    if stepStatus == SQLITE_CORRUPT || stepStatus == SQLITE_NOTADB {
      return true
    }
    if stepStatus == SQLITE_ROW, let cStr = sqlite3_column_text(stmt, 0) {
      let result = String(cString: cStr).lowercased()
      return result != "ok"
    }
    return false
  }

  /// 复制（而非移动）损坏的 SQLite 文件组，并仅保留最近 `keepLatest` 份 `.corrupted-*` 备份。
  @discardableResult
  static func copyCorruptedSQLiteBundle(at baseURL: URL, keepLatest: Int = 3) -> URL? {
    guard FileManager.default.fileExists(atPath: baseURL.path) else { return nil }
    let directory = baseURL.deletingLastPathComponent()
    let timestamp = backupTimestampString()
    let backupURL = directory.appending(path: "\(baseURL.lastPathComponent).corrupted-\(timestamp)")
    do {
      try copySQLiteBundle(from: baseURL, to: backupURL)
      pruneCorruptedBackups(in: directory, baseFileName: baseURL.lastPathComponent, keepLatest: keepLatest)
      return backupURL
    } catch {
      storageLogger.error("Failed to back up SQLite file group: \(error.localizedDescription, privacy: .public)")
      return nil
    }
  }

  private static func pruneCorruptedBackups(in directory: URL, baseFileName: String, keepLatest: Int) {
    let prefix = "\(baseFileName).corrupted-"
    guard let entries = try? FileManager.default.contentsOfDirectory(
      at: directory,
      includingPropertiesForKeys: [.contentModificationDateKey, .creationDateKey],
      options: [.skipsHiddenFiles]
    ) else { return }

    // 排序比较器里读文件属性会变成 O(n log n) 次磁盘访问；先一次性取回日期。
    let corruptedBases = entries
      .compactMap { url -> (url: URL, date: Date)? in
        let name = url.lastPathComponent
        guard name.hasPrefix(prefix), !name.hasSuffix("-wal"), !name.hasSuffix("-shm") else { return nil }
        let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
        return (url, date)
      }
      .sorted { lhs, rhs in
        if lhs.date != rhs.date {
          return lhs.date > rhs.date
        }
        return lhs.url.lastPathComponent > rhs.url.lastPathComponent
      }

    if corruptedBases.count > keepLatest {
      for oldBackup in corruptedBases.dropFirst(keepLatest) {
        removeSQLiteBundleFiles(at: oldBackup.url)
      }
    }
  }

  private static func copySQLiteBundle(from sourceBaseURL: URL, to destBaseURL: URL) throws {
    let fm = FileManager.default
    let stage = destBaseURL.deletingLastPathComponent().appending(path: ".sqlite-copy-\(UUID().uuidString)")
    try fm.createDirectory(at: stage, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: stage) }

    var stagedFiles: [(copy: URL, destination: URL)] = []
    // Publish the main file last, so incomplete backups never show up in the backup list.
    for suffix in ["-wal", "-shm", ""] {
      let src = URL(fileURLWithPath: sourceBaseURL.path + suffix)
      let dst = URL(fileURLWithPath: destBaseURL.path + suffix)
      guard suffix.isEmpty || fm.fileExists(atPath: src.path) else { continue }
      let staged = stage.appending(path: "Database" + suffix)
      try fm.copyItem(at: src, to: staged)
      try fm.setAttributes([.modificationDate: Date.now], ofItemAtPath: staged.path)
      stagedFiles.append((staged, dst))
    }
    var published: [URL] = []
    do {
      for file in stagedFiles {
        try fm.moveItem(at: file.copy, to: file.destination)
        published.append(file.destination)
      }
    } catch {
      for url in published { try? fm.removeItem(at: url) }
      throw error
    }
  }

  private static func removeSQLiteBundleFiles(at baseURL: URL) {
    let fm = FileManager.default
    for suffix in ["", "-wal", "-shm"] {
      let target = URL(fileURLWithPath: baseURL.path + suffix)
      if fm.fileExists(atPath: target.path) {
        try? fm.removeItem(at: target)
      }
    }
  }

  private static func backupTimestampString() -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "yyyyMMdd-HHmmss-SSS"
    return formatter.string(from: .now)
  }

  private static func describeErrorChain(_ error: NSError) -> String {
    var parts = [error.domain, "\(error.code)", error.localizedDescription]
    if let reason = error.localizedFailureReason { parts.append(reason) }
    if let underlying = error.userInfo[NSUnderlyingErrorKey] as? NSError {
      parts.append(describeErrorChain(underlying))
    }
    return parts.joined(separator: " | ")
  }

  private static func containsErrorCode(_ error: NSError, in codes: Set<Int>) -> Bool {
    if codes.contains(error.code) { return true }
    if let underlying = error.userInfo[NSUnderlyingErrorKey] as? NSError {
      return containsErrorCode(underlying, in: codes)
    }
    return false
  }

  private static func openLearningContainer(
    at url: URL,
    schema: Schema,
    migrationPlan: (any SchemaMigrationPlan.Type)?
  ) throws -> ModelContainer {
    let config = ModelConfiguration(schema: schema, url: url)
    return try ModelContainer(for: schema, migrationPlan: migrationPlan, configurations: [config])
  }

  private static func openLexiconOrTemporary(at url: URL) -> (store: LexiconStore, warning: String?) {
    let warning = String(format: "The lexicon index is temporarily unavailable; study records are still saved. The lexicon file is preserved at %@.", String(describing: url.path))
    do {
      return (try LexiconStore(databaseURL: url), nil)
    } catch {
      storageLogger.error("Failed to open Lexicon.sqlite: \(error.localizedDescription, privacy: .public)")
    }

    // 内存词库是首层降级：磁盘索引损坏或被占用时仍能启动，并保留原文件。
    // 首次构造偶发失败（例如瞬时资源压力）时重试一次，再做尽力降级，不让启动崩溃。
    if let temporary = try? LexiconStore(inMemory: true) {
      return (temporary, warning)
    }
    storageLogger.error("First in-memory lexicon fallback attempt failed")

    // 第二层降级使用临时目录下的磁盘数据库，失败模式与 `:memory:` 不同（不依赖堆内 schema 初始化）。
    do {
      let fallbackURL = Self.makeTemporaryFallbackDatabaseURL(prefix: "Lexicon-Fallback")
      return (try LexiconStore(databaseURL: fallbackURL), warning)
    } catch {
      storageLogger.fault("All lexicon fallbacks failed: \(error.localizedDescription, privacy: .public)")
    }

    // 全新内存库仅会在进程级资源耗尽时失败，此时已无可用的降级存储；
    // 记录 fault 后继续运行而不是调用 fatalError 终止进程。
    return (try! LexiconStore(inMemory: true), warning)
  }

  private static func makeInMemoryStores(schema: Schema) -> (ModelContainer, LexiconStore) {
    // 内存数据库是最后的降级路径：尝试多次并配合不同的 lexicon 降级方式，
    // 任何一次失败都记录日志，避免用 fatalError 直接终止进程。
    let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
    for _ in 0..<3 {
      guard let container = try? ModelContainer(for: schema, configurations: [config]) else { continue }
      let lexicon = (try? LexiconStore(inMemory: true))
        ?? (try? LexiconStore(databaseURL: Self.makeTemporaryFallbackDatabaseURL(prefix: "RiC-MemoryFallback")))
      if let lexicon {
        return (container, lexicon)
      }
    }
    storageLogger.fault("All in-memory store fallbacks failed; running with a last-resort in-memory store")
    // 三步都失败意味着进程级资源耗尽（OOM），此时任何存储都不可用；
    // 用 try! 作为最终兜底（而非 fatalError）：前面已穷尽内存与临时磁盘路径，
    // 只有在连全新内存库都无法分配时才会触发，概率极低。
    return (try! ModelContainer(for: schema, configurations: [config]), try! LexiconStore(inMemory: true))
  }

  private static func makeTemporaryFallbackDatabaseURL(prefix: String) -> URL {
    let directory = FileManager.default.temporaryDirectory
    pruneStaleTemporaryFallbackDatabases(in: directory)
    return directory.appending(path: "\(prefix)-\(UUID().uuidString).sqlite")
  }

  private static func pruneStaleTemporaryFallbackDatabases(in directory: URL) {
    let fm = FileManager.default
    let prefixes = ["Lexicon-Fallback-", "RiC-MemoryFallback-"]
    let cutoff = Date.now.addingTimeInterval(-24 * 60 * 60)
    guard let entries = try? fm.contentsOfDirectory(
      at: directory,
      includingPropertiesForKeys: [.contentModificationDateKey, .creationDateKey],
      options: []
    ) else { return }

    for entry in entries {
      let name = entry.lastPathComponent
      // 前缀匹配即可覆盖 .sqlite 及 -wal / -shm / -journal 等 sidecar。
      guard prefixes.contains(where: { name.hasPrefix($0) }) else { continue }
      let values = try? entry.resourceValues(forKeys: [.contentModificationDateKey, .creationDateKey])
      let dates = [values?.contentModificationDate, values?.creationDate].compactMap { $0 }
      // 保留 24 小时窗口，避免误删另一进程或当前实例仍在使用的临时降级库。
      guard !dates.isEmpty, dates.allSatisfy({ $0 < cutoff }) else { continue }
      try? fm.removeItem(at: entry)
    }
  }

  private static func sqliteSidecarSize(at baseURL: URL) -> Int64 {
    ["-wal", "-shm"].reduce(Int64(0)) { partial, suffix in
      let url = URL(fileURLWithPath: baseURL.path + suffix)
      return partial + Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
    }
  }

  private static func sqliteBundleSize(at baseURL: URL) -> Int64 {
    let mainSize = Int64((try? baseURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
    return mainSize + sqliteSidecarSize(at: baseURL)
  }
}
