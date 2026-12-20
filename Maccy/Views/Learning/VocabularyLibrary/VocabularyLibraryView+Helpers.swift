import AppKit
import CoreServices.DictionaryServices
import Defaults
import SwiftUI
#if canImport(Translation)
import Translation
#endif

extension VocabularyLibraryView {
  // MARK: - Right Detail Stage

  @ViewBuilder
  func rightDetailStage(selectedVocab: Vocabulary?, collectedVocabMap: [String: UUID]) -> some View {
    if let vocab = selectedVocab {
      VocabularyDetailPane(
        vocabulary: vocab,
        highlightedDay: dateScope.selectedDay,
        collectedVocabByNormalizedWord: collectedVocabMap,
        onSelectVocabulary: { targetId in
          // 选中指示由列表行自身动画；这里避免把详情面板重算包进动画事务。
          selectedVocabularyId = targetId
        },
        onRequestManualBind: { bindingTargetVocabulary = vocab },
        onRequestExtractWords: { extractTargetVocabulary = vocab },
        onDelete: {
          requestDeleteVocabulary(vocab)
        }
      )
      // 不按 vocab.id 重建整棵详情子树；切换条目走原地更新，避免加载器与缓存抖动。
      .transition(
        .asymmetric(
          insertion: LearningMotion.offsetFadeTransition(offsetY: 6, reduceMotion: reduceMotion),
          removal: .identity
        )
      )
    } else {
      ContentUnavailableView(
        NSLocalizedString("Select a word", comment: ""),
        systemImage: "text.book.closed"
      )
    }
  }

  // MARK: - External Selection Sync

  func applyRequestedDateIfNeeded(_ date: Date?) {
    guard let date else { return }
    dateScope = .day(calendar.startOfDay(for: date))
    selectedFilter = .all
    searchText = ""
    selectedVocabularyId = nil
    requestedDate = nil
  }

  static func resolveDateScopeForExternalSelection(
    target: Vocabulary,
    currentScope: VocabularyDateScope,
    repository: VocabularyRepository,
    calendar: Calendar
  ) -> VocabularyDateScope {
    guard case .day(let selectedDay) = currentScope,
          !repository.isVocabulary(target, activeOn: selectedDay, calendar: calendar) else {
      return currentScope
    }
    // 与 reloadVocabularies() 保持一致：有捕获取最近捕获日，无捕获取 createdAt 所在日（不用 updatedAt）。
    if let targetDay = repository.captureDays(for: target, calendar: calendar).first {
      return .day(targetDay)
    }
    return .all
  }

  static func matchesExternalSelection(
    _ target: Vocabulary,
    query: String,
    filter: VocabularyFilter,
    now: Date = .now
  ) -> Bool {
    !orderedSnapshotIDs(
      [VocabularyFilterSnapshot(target)],
      query: query,
      filter: filter,
      sort: .recent,
      activityDates: [:],
      now: now
    ).isEmpty
  }

  func syncDateScopeForExternalSelectionIfNeeded(vocabId: UUID?, all: [Vocabulary]) {
    guard let vocabId else {
      pendingScrollToVocabularyId = nil
      pendingScrollTask?.cancel()
      pendingScrollTask = nil
      return
    }
    // 跨天词条不在当前 cachedVocabularies 内时，按 ID 精确回查。
    guard let target = all.first(where: { $0.id == vocabId })
            ?? repository.vocabularyRepository.fetchVocabularies(ids: [vocabId]).first else {
      pendingScrollToVocabularyId = nil
      return
    }

    let previousScope = dateScope
    let targetScope = Self.resolveDateScopeForExternalSelection(
      target: target,
      currentScope: dateScope,
      repository: repository.vocabularyRepository,
      calendar: calendar
    )
    if targetScope != dateScope {
      dateScope = targetScope
    }

    let hasSearch = !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    var didResetFilters = false
    if (selectedFilter != .all || hasSearch),
       !Self.matchesExternalSelection(target, query: searchText, filter: selectedFilter) {
      selectedFilter = .all
      searchText = ""
      searchDebounceTask?.cancel()
      searchDebounceTask = nil
      didResetFilters = true
    }

    pendingScrollToVocabularyId = vocabId

    // 若切换了 dateScope 或清空了筛选/搜索，立即同步刷新，避免滚动等待防抖或下一轮状态传播。
    if dateScope != previousScope {
      reloadVocabularies()
    } else if didResetFilters {
      recomputeFilteredAndSorted()
    }
  }

  // MARK: - Date Formatting Helpers

  static let sameYearDayFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.locale = Locale.current
    formatter.setLocalizedDateFormatFromTemplate("MMM d")
    return formatter
  }()

  static let otherYearDayFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.locale = Locale.current
    formatter.setLocalizedDateFormatFromTemplate("MMM d, yyyy")
    return formatter
  }()

  static let daySectionFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.locale = Locale.current
    formatter.dateFormat = "yyyy-MM-dd · E"
    return formatter
  }()

  static func shortDayTitle(for day: Date, calendar: Calendar = .current) -> String {
    if calendar.isDateInToday(day) { return NSLocalizedString("Today", comment: "") }
    if calendar.isDateInYesterday(day) { return NSLocalizedString("Yesterday", comment: "") }
    let sameYear = calendar.component(.year, from: day) == calendar.component(.year, from: .now)
    return (sameYear ? sameYearDayFormatter : otherYearDayFormatter).string(from: day)
  }

  static func daySectionTitle(for day: Date, calendar: Calendar = .current) -> String {
    if calendar.isDateInToday(day) { return NSLocalizedString("Today", comment: "") }
    if calendar.isDateInYesterday(day) { return NSLocalizedString("Yesterday", comment: "") }
    return daySectionFormatter.string(from: day)
  }
}

