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

  func syncDateScopeForExternalSelectionIfNeeded(vocabId: UUID?, all: [Vocabulary]) {
    guard let vocabId,
          let target = all.first(where: { $0.id == vocabId }) else {
      return
    }
    if case .day(let selectedDay) = dateScope,
       !repository.vocabularyRepository.isVocabulary(target, activeOn: selectedDay, calendar: calendar) {
      let latestDate = repository.vocabularyRepository.latestActivityDate(for: target, on: nil, calendar: calendar)
      dateScope = .day(calendar.startOfDay(for: latestDate))
    }
    if selectedFilter != .all {
      let now = Date.now
      let scoped = scopedVocabularies(from: all)
      let currentFiltered = filteredAndSortedVocabularies(from: scoped, activeDay: dateScope.selectedDay, now: now).sorted
      if !currentFiltered.contains(where: { $0.id == vocabId }) {
        selectedFilter = .all
        searchText = ""
      }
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

