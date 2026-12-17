import Foundation
import SwiftData

/// 词库源领域仓库：管理本地词库源的注册、启停、排序、删除与内置 ECDICT 词库安装。
@MainActor
final class LexiconSourceRepository {
  private let context: ModelContext
  private let lexiconStore: LexiconStore
  private let save: () -> Bool
  private let saveSilently: () -> Void
  private let onLexiconSourceRemoved: (UUID) -> Void
  private let onLexiconSourceReindexed: (UUID) -> Void

  /// 同一 source 的删除与重建串行化，避免两条路径各自守卫导致交错提交。
  private final class SourceOperationTail {
    let task: Task<Void, Never>
    init(task: Task<Void, Never>) { self.task = task }
  }

  private var operationTails: [UUID: SourceOperationTail] = [:]

  private func withSourceOperation<T: Sendable>(
    for sourceId: UUID,
    _ body: @escaping @MainActor () async throws -> T
  ) async throws -> T {
    let previous = operationTails[sourceId]?.task
    let work = Task<Result<T, Error>, Never> {
      if let previous { await previous.value }
      do { return .success(try await body()) } catch { return .failure(error) }
    }
    let tail = SourceOperationTail(task: Task { _ = await work.value })
    operationTails[sourceId] = tail
    defer { if operationTails[sourceId] === tail { operationTails[sourceId] = nil } }
    let result = await withTaskCancellationHandler {
      await work.value
    } onCancel: {
      work.cancel()
    }
    return try result.get()
  }

  init(
    context: ModelContext,
    lexiconStore: LexiconStore,
    save: @escaping () -> Bool,
    saveSilently: @escaping () -> Void,
    onLexiconSourceRemoved: @escaping (UUID) -> Void = { _ in },
    onLexiconSourceReindexed: @escaping (UUID) -> Void = { _ in }
  ) {
    self.context = context
    self.lexiconStore = lexiconStore
    self.save = save
    self.saveSilently = saveSilently
    self.onLexiconSourceRemoved = onLexiconSourceRemoved
    self.onLexiconSourceReindexed = onLexiconSourceReindexed
  }

  func fetchLexiconSources() -> [LexiconSource] {
    let descriptor = FetchDescriptor<LexiconSource>(
      sortBy: [SortDescriptor(\.priority, order: .forward), SortDescriptor(\.importedAt, order: .reverse)]
    )
    return (try? context.fetch(descriptor)) ?? []
  }

  func enabledLexiconDescriptors() -> [LexiconSourceDescriptor] {
    fetchLexiconSources().map {
      LexiconSourceDescriptor(id: $0.id, name: $0.name, priority: $0.priority, isEnabled: $0.isEnabled)
    }
  }

  func registerLexiconSource(
    id: UUID,
    name: String,
    format: LexiconFormat,
    entryCount: Int
  ) -> LexiconSource? {
    let existing = fetchLexiconSources()
    let nextPriority = (existing.map(\.priority).max() ?? -1) + 1
    let source = LexiconSource(
      id: id,
      name: name,
      format: format,
      priority: nextPriority,
      isEnabled: true,
      entryCount: entryCount,
      importedAt: .now
    )
    context.insert(source)
    return save() ? source : nil
  }

  func toggleLexiconSource(_ source: LexiconSource) {
    source.isEnabled.toggle()
    _ = save()
  }

  func moveLexiconPriority(_ source: LexiconSource, delta: Int) {
    var sources = fetchLexiconSources()
    guard let idx = sources.firstIndex(where: { $0.id == source.id }) else { return }
    let targetIdx = idx + delta
    guard targetIdx >= 0, targetIdx < sources.count else { return }
    sources.swapAt(idx, targetIdx)
    for (index, item) in sources.enumerated() {
      item.priority = index
    }
    _ = save()
  }

  func reorderLexiconSources(_ orderedSources: [LexiconSource], notify: Bool = true) {
    var didChange = false
    for (index, item) in orderedSources.enumerated() where item.priority != index {
      item.priority = index
      didChange = true
    }
    guard didChange || notify else { return }
    if notify {
      _ = save()
    } else {
      saveSilently()
    }
  }

  func deleteLexiconSource(_ source: LexiconSource) async throws {
    let sourceId = source.id
    try await withSourceOperation(for: sourceId) {
      let store = self.lexiconStore
      let backupId = UUID()

      // 先把整代行移到 SQLite 内的备份代，而不是拷进 Swift 数组；
      // 元数据提交失败时可以从备份代恢复，进程中断则留下待协调记录。
      do {
        try await store.beginLexiconTransition(
          sourceId: sourceId, kind: .remove, backupId: backupId, stagedId: nil, expectedCount: 0
        )
        try await store.moveEntries(from: sourceId, to: backupId)
        self.context.delete(source)
        guard self.save() else { throw CocoaError(.fileWriteUnknown) }
      } catch {
        self.context.rollback()
        try? await store.moveEntries(from: backupId, to: sourceId)
        try? await store.completeLexiconTransition(sourceId: sourceId)
        throw error
      }

      try await store.deleteEntries(forSourceId: backupId)
      try await store.completeLexiconTransition(sourceId: sourceId)
      self.onLexiconSourceRemoved(sourceId)
      // Leave compaction to SQLite maintenance. A VACUUM immediately after every
      // deletion would block other actor requests against large dictionaries.
    }
  }

  /// 导入本地词库文件并注册元数据；失败时清理本次 staging 生成的词条。
  func importLexiconFile(
    at url: URL,
    name: String? = nil,
    formatOverride: LexiconFormat? = nil,
    columnMapping: LexiconColumnMapping? = nil,
    onProgress: (@Sendable (LexiconImportProgress) -> Void)? = nil
  ) async throws -> (source: LexiconSource, summary: LexiconImportSummary) {
    let importer = LexiconImporter(store: lexiconStore, batchSize: 5_000)
    let summary = try await importer.importFile(
      at: url,
      formatOverride: formatOverride,
      columnMapping: columnMapping,
      onProgress: onProgress
    )
    let resolvedName: String
    if let trimmedName = name?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmedName.isEmpty {
      resolvedName = trimmedName
    } else {
      resolvedName = url.deletingPathExtension().lastPathComponent
    }
    guard let source = registerLexiconSource(
      id: summary.sourceId,
      name: resolvedName,
      format: summary.detectedFormat,
      entryCount: summary.importedCount
    ) else {
      try? await lexiconStore.deleteEntries(forSourceId: summary.sourceId)
      throw CocoaError(.fileWriteUnknown)
    }
    return (source, summary)
  }

  func installedBuiltinLexiconSource(_ info: BuiltinLexiconInfo) -> LexiconSource? {
    fetchLexiconSources().first { $0.id == info.id }
  }

  func builtinLexiconCoverage(
    for info: BuiltinLexiconInfo,
    vocabularies: [Vocabulary]
  ) -> (collected: Int, mastered: Int) {
    let targetTag = info.tag.lowercased()
    let matched = vocabularies.filter { vocab in
      vocab.matchedLexiconName == info.name ||
        vocab.lexiconTags.contains { $0.lowercased() == targetTag }
    }
    let mastered = matched.filter(\.isMastered).count
    return (matched.count, mastered)
  }

  func enableBuiltinLexicon(
    _ info: BuiltinLexiconInfo,
    in bundle: Bundle = .main,
    forceReindex: Bool = false,
    rematchUnmatched: @escaping () async -> Int,
    onProgress: (@Sendable (LexiconImportProgress) -> Void)? = nil
  ) async throws -> (importedCount: Int, rematchedCount: Int) {
    try await withSourceOperation(for: info.id) {
      try await self.reindexBuiltinLexicon(
        info, in: bundle, forceReindex: forceReindex,
        rematchUnmatched: rematchUnmatched, onProgress: onProgress
      )
    }
  }

  private func reindexBuiltinLexicon(
    _ info: BuiltinLexiconInfo,
    in bundle: Bundle,
    forceReindex: Bool,
    rematchUnmatched: @escaping () async -> Int,
    onProgress: (@Sendable (LexiconImportProgress) -> Void)?
  ) async throws -> (importedCount: Int, rematchedCount: Int) {
    let store = lexiconStore
    let existing = installedBuiltinLexiconSource(info)
    if let existing, !forceReindex, existing.resolvedFormat == .ecdictCSV {
      let existingCount = try await store.entryCount(forSourceId: info.id)
      if existingCount == info.approximateWordCount {
        if !existing.isEnabled {
          existing.isEnabled = true
          guard save() else { throw CocoaError(.fileWriteUnknown) }
        }
        let rematched = await rematchUnmatched()
        return (existingCount, rematched)
      }
    }

    guard let url = BuiltinLexiconCatalog.bundleURL(for: info, in: bundle) else {
      throw LexiconImportError.fileUnreadable("\(info.resourceName).\(info.resourceExtension)")
    }

    // 直接把新版本导入 live SQLite 的唯一 staging 代，不再整表读成 Swift 值。
    let importer = LexiconImporter(store: store, batchSize: 5_000)
    let summary = try await importer.importFile(
      at: url,
      sourceId: nil,
      formatOverride: .ecdictCSV,
      onProgress: onProgress
    )
    let stagedId = summary.sourceId
    let stagedCount = try await store.entryCount(forSourceId: stagedId)
    guard stagedCount == info.approximateWordCount else {
      try? await store.deleteEntries(forSourceId: stagedId)
      throw LexiconImportError.unexpectedBuiltinEntryCount(
        expected: info.approximateWordCount, actual: stagedCount
      )
    }
    try Task.checkCancellation()

    guard let existing else {
      try await store.moveEntries(from: stagedId, to: info.id)
      guard registerLexiconSource(
        id: info.id,
        name: info.name,
        format: summary.detectedFormat,
        entryCount: summary.importedCount
      ) != nil else {
        try? await store.deleteEntries(forSourceId: info.id)
        throw CocoaError(.fileWriteUnknown)
      }
      let rematched = await rematchUnmatched()
      return (summary.importedCount, rematched)
    }

    let backupId = UUID()
    let committedImportedAt = Date.now
    do {
      try await store.beginLexiconTransition(
        sourceId: info.id, kind: .reindex, backupId: backupId,
        stagedId: stagedId, expectedCount: stagedCount,
        expectedImportedAt: committedImportedAt.timeIntervalSince1970
      )
      try await store.moveEntries(from: info.id, to: backupId)
      try await store.moveEntries(from: stagedId, to: info.id)
      try await store.updateLexiconTransitionPhase(sourceId: info.id, phase: .published)

      existing.resolvedFormat = summary.detectedFormat
      existing.entryCount = summary.importedCount
      existing.importedAt = committedImportedAt
      existing.isEnabled = true
      self.onLexiconSourceReindexed(info.id)
      guard save() else { throw CocoaError(.fileWriteUnknown) }
    } catch {
      context.rollback()
      try? await store.moveEntries(from: info.id, to: stagedId)
      try? await store.moveEntries(from: backupId, to: info.id)
      try? await store.deleteEntries(forSourceId: stagedId)
      try? await store.completeLexiconTransition(sourceId: info.id)
      throw error
    }

    // 元数据已提交：新代成为正式数据，旧代与协调记录可以回收。
    try await store.deleteEntries(forSourceId: backupId)
    try await store.completeLexiconTransition(sourceId: info.id)
    let rematched = await rematchUnmatched()
    return (summary.importedCount, rematched)
  }

  /// 进程重启后按元数据状态判定每个未完成操作：要么前滚清理旧代，要么回滚恢复旧代。
  func reconcilePendingLexiconOperations() async {
    let store = lexiconStore
    let pending = (try? await store.pendingLexiconTransitions()) ?? []
    for transition in pending {
      let sourceId = transition.sourceId
      let sourceExists = fetchLexiconSources().contains { $0.id == sourceId }
      if !sourceExists {
        try? await store.deleteEntries(forSourceId: sourceId)
        try? await store.deleteEntries(forSourceId: transition.backupId)
        if let stagedId = transition.stagedId {
          try? await store.deleteEntries(forSourceId: stagedId)
        }
        try? await store.completeLexiconTransition(sourceId: sourceId)
        continue
      }

      switch transition.kind {
      case .remove:
        // 元数据仍存在说明提交失败，把行恢复回正式代。
        if (try? await store.entryCount(forSourceId: transition.backupId)) ?? 0 > 0 {
          try? await store.deleteEntries(forSourceId: sourceId)
          try? await store.moveEntries(from: transition.backupId, to: sourceId)
        }
      case .reindex:
        switch transition.phase {
        case .prepared:
          if (try? await store.entryCount(forSourceId: transition.backupId)) ?? 0 > 0 {
            try? await store.deleteEntries(forSourceId: sourceId)
            try? await store.moveEntries(from: transition.backupId, to: sourceId)
          }
          if let stagedId = transition.stagedId {
            try? await store.deleteEntries(forSourceId: stagedId)
          }
        case .published:
          // 仅比较行数无法区分「已提交的新版」与「行数相同的旧版」，用提交时写入的 importedAt 判定。
          let source = fetchLexiconSources().first { $0.id == sourceId }
          let committed: Bool
          if let expectedImportedAt = transition.expectedImportedAt {
            committed = abs((source?.importedAt.timeIntervalSince1970 ?? -1) - expectedImportedAt) < 0.001
          } else {
            committed = source?.entryCount == transition.expectedCount
          }
          if committed {
            try? await store.deleteEntries(forSourceId: transition.backupId)
          } else {
            try? await store.deleteEntries(forSourceId: sourceId)
            try? await store.moveEntries(from: transition.backupId, to: sourceId)
          }
        }
      }
      try? await store.completeLexiconTransition(sourceId: sourceId)
    }
  }

  func removeBuiltinLexicon(_ info: BuiltinLexiconInfo) async throws {
    guard let source = installedBuiltinLexiconSource(info) else { return }
    try await deleteLexiconSource(source)
  }
}
