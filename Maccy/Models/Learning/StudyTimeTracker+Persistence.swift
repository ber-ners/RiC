import AppKit
import CoreGraphics
import Defaults
import Foundation
import OSLog
import SwiftData

private enum LegacyMigrationError: Error, LocalizedError, Sendable {
  case fileTooLarge(bytes: Int)

  var errorDescription: String? {
    switch self {
    case .fileTooLarge(let bytes):
      return String(format: "Skipped legacy study sessions file larger than 50 MB (%d bytes).", bytes)
    }
  }
}

extension StudyTimeTracker {
  // MARK: - SwiftData Persistence & Legacy Migration

  func upsertCheckpointSlices(
    _ slices: [StudyDaySlice],
    kind: StudySessionKind,
    section: String?
  ) {
    guard !slices.isEmpty else { return }

    var didMutate = false
    for slice in slices where slice.durationSeconds > 0 {
      if let existingRowId = activePersistedRowIDs[slice.dayStart],
         let existingModel = fetchStudySession(byId: existingRowId) {
        existingModel.durationSeconds += slice.durationSeconds
        existingModel.endedAt = max(existingModel.endedAt, slice.endedAt)
        if let section {
          existingModel.sourceSection = section
        }
        updateCachedRecord(existingModel.toAnalyticsRecord())
        didMutate = true
      } else {
        let newModel = StudySession(
          startedAt: slice.startedAt,
          endedAt: slice.endedAt,
          durationSeconds: slice.durationSeconds,
          kind: kind.rawValue,
          sourceSection: section,
          sourceAppName: "RiC"
        )
        activePersistedRowIDs[slice.dayStart] = newModel.id
        context.insert(newModel)
        sessions.append(newModel.toAnalyticsRecord())
        didMutate = true
      }
    }

    if didMutate {
      saveStoreAndBumpVersion()
    }
  }

  func deductFromActivePersistedRows(seconds: Int) {
    var remaining = seconds
    guard remaining > 0, !activePersistedRowIDs.isEmpty else { return }

    var didMutate = false
    for dayStart in activePersistedRowIDs.keys.sorted(by: >) {
      guard remaining > 0,
            let rowId = activePersistedRowIDs[dayStart],
            let model = fetchStudySession(byId: rowId) else {
        continue
      }

      if model.durationSeconds > remaining {
        model.durationSeconds -= remaining
        model.endedAt = model.startedAt.addingTimeInterval(TimeInterval(model.durationSeconds))
        updateCachedRecord(model.toAnalyticsRecord())
        remaining = 0
        didMutate = true
      } else {
        remaining -= model.durationSeconds
        context.delete(model)
        sessions.removeAll { $0.id == rowId }
        activePersistedRowIDs.removeValue(forKey: dayStart)
        didMutate = true
      }
    }

    if didMutate {
      saveStoreAndBumpVersion()
    }
  }

  @discardableResult
  func persistSlices(
    _ slices: [StudyDaySlice],
    kind: StudySessionKind,
    section: String?,
    sourceApp: String?
  ) -> Bool {
    let valid = slices.filter { $0.durationSeconds > 0 }
    guard !valid.isEmpty else { return true }

    for slice in valid {
      let model = StudySession(
        startedAt: slice.startedAt,
        endedAt: slice.endedAt,
        durationSeconds: slice.durationSeconds,
        kind: kind.rawValue,
        sourceSection: section,
        sourceAppName: sourceApp
      )
      context.insert(model)
      sessions.append(model.toAnalyticsRecord())
    }
    return saveStoreAndBumpVersion()
  }

  func fetchStudySession(byId id: UUID) -> StudySession? {
    let descriptor = FetchDescriptor<StudySession>(
      predicate: #Predicate { $0.id == id }
    )
    return (try? context.fetch(descriptor))?.first
  }

  func updateCachedRecord(_ record: StudySessionAnalyticsRecord) {
    if let idx = sessions.firstIndex(where: { $0.id == record.id }) {
      sessions[idx] = record
    } else {
      sessions.append(record)
    }
  }

  @discardableResult
  func saveStoreAndBumpVersion() -> Bool {
    context.processPendingChanges()
    do {
      guard !Storage.shared.isUsingInMemoryFallback else { throw CocoaError(.fileWriteNoPermission) }
      try context.save()
      persistenceError = nil
      studyTimeVersion += 1
      return true
    } catch {
      context.rollback()
      reloadSessionsFromStore()
      let knownIDs = Set(sessions.map(\.id))
      activePersistedRowIDs = activePersistedRowIDs.filter { knownIDs.contains($0.value) }
      persistenceError = NSLocalizedString("Could not save study time. Check disk space and try again.", comment: "")
      studyTimeLogger.error("Failed to save StudySession: \(error.localizedDescription, privacy: .public)")
      return false
    }
  }

  /// 启动时只加载近期明细：更早的会话仍留在磁盘， streak / focus-overlap 在加载窗口内保持原语义。
  func reloadSessionsFromStore(recentDays: Int = 730) {
    let cutoff = Date().addingTimeInterval(-Double(max(1, recentDays)) * 86_400)
    var descriptor = FetchDescriptor<StudySession>(
      predicate: #Predicate { $0.startedAt >= cutoff },
      sortBy: [SortDescriptor(\.startedAt, order: .forward)]
    )
    descriptor.fetchLimit = 20_000
    let fetched = (try? context.fetch(descriptor)) ?? []
    sessions = fetched.map { $0.toAnalyticsRecord() }
  }

  func migrateLegacyJSONIfNeeded() {
    #if DEBUG
    if AppDelegate.isTesting || Storage.isPreview {
      return
    }
    #endif

    let storage = Storage.shared
    guard storage.databaseRecoveryWarning == nil else { return }
    do {
      try Self.migrateLegacyStudySessions(at: legacyStorageURL, into: storage.container)
    } catch {
      studyTimeLogger.error("Failed to migrate legacy study sessions: \(error.localizedDescription, privacy: .public)")
    }
  }

  static func migrateLegacyStudySessions(at url: URL, into container: ModelContainer) throws {
    let fileManager = FileManager.default
    guard fileManager.fileExists(atPath: url.path) else { return }

    // 避免异常巨大的遗留文件被一次性读入内存并阻塞启动：超过 50 MB 时跳过迁移并保留原文件。
    let fileSize = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
    let maxLegacyMigrationBytes = 50 * 1024 * 1024
    guard fileSize <= maxLegacyMigrationBytes else {
      studyTimeLogger.error("Skipping oversized legacy study sessions file (\(fileSize) bytes) at \(url.path, privacy: .public)")
      throw LegacyMigrationError.fileTooLarge(bytes: fileSize)
    }

    let data = try Data(contentsOf: url)
    let sessions = try JSONDecoder().decode([StudySessionAnalyticsRecord].self, from: data)
    let context = ModelContext(container)
    context.autosaveEnabled = false
    var existingIDs = Set(try context.fetch(FetchDescriptor<StudySession>()).map(\.id))

    for session in sessions where session.durationSeconds > 0 && existingIDs.insert(session.id).inserted {
      let start = session.startedAt ?? session.date
      context.insert(StudySession(
        id: session.id,
        startedAt: start,
        endedAt: start.addingTimeInterval(TimeInterval(session.durationSeconds)),
        durationSeconds: session.durationSeconds,
        kind: session.kind,
        sourceSection: session.sourceSection,
        sourceAppName: session.sourceAppName
      ))
    }

    if context.hasChanges {
      try context.save()
    }

    let directory = url.deletingLastPathComponent()
    var backupURL = directory.appending(path: "study_sessions.migrated.json")
    if fileManager.fileExists(atPath: backupURL.path) {
      backupURL = directory.appending(path: "study_sessions.migrated-\(UUID().uuidString).json")
    }
    try fileManager.moveItem(at: url, to: backupURL)
  }

  static func formatClock(seconds total: Int) -> String {
    let clamped = max(0, total)
    let hours = clamped / 3600
    let minutes = (clamped % 3600) / 60
    let seconds = clamped % 60
    if hours > 0 {
      return String(format: "%d:%02d:%02d", hours, minutes, seconds)
    }
    return String(format: "%02d:%02d", minutes, seconds)
  }

  #if DEBUG
  func seedPreviewSessionsIfNeeded(now: Date = .now) {
    guard Storage.isPreview, sessions.isEmpty else { return }
    let cal = Calendar.current
    let offsets: [(Int, Int, StudySessionKind)] = [
      (0, 1080, .autoInApp),
      (1, 1500, .autoInApp),
      (2, 900, .autoInApp),
      (4, 1800, .focusTimer),
      (6, 1200, .autoInApp)
    ]
    sessions = offsets.compactMap { offset, secs, kind in
      guard let d = cal.date(byAdding: .day, value: -offset, to: now) else { return nil }
      return StudySessionAnalyticsRecord(date: d, durationSeconds: secs, kind: kind.rawValue, startedAt: d)
    }
  }
  #endif
}
