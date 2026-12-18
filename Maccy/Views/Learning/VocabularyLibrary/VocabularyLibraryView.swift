import AppKit
import CoreServices.DictionaryServices
import Defaults
import SwiftUI
#if canImport(Translation)
import Translation
#endif

/// 过滤与排序使用的纯值快照：在 MainActor 上从模型对象取值，
/// 后续筛选/排序只处理 Sendable 值，可脱离 MainActor 执行。
fileprivate struct VocabularyFilterSnapshot: Sendable {
  let id: UUID
  let word: String
  let displayWord: String
  let lowerDisplayWord: String
  let lowerMeaning: String?
  let encounterCount: Int
  let dueAt: Date
  let updatedAt: Date
  let isUnmatched: Bool
  let isMastered: Bool
  let aiEnrichedAt: Date?
  let contextSentences: [String]

  @MainActor
  init(_ vocabulary: Vocabulary) {
    id = vocabulary.id
    word = vocabulary.word
    displayWord = vocabulary.displayWord
    lowerDisplayWord = vocabulary.displayWord.lowercased()
    lowerMeaning = vocabulary.meaning?.lowercased()
    encounterCount = vocabulary.encounterCount
    dueAt = vocabulary.dueAt
    updatedAt = vocabulary.updatedAt
    isUnmatched = vocabulary.resolvedMatchStatus == .unmatched
    isMastered = vocabulary.isMastered
    aiEnrichedAt = vocabulary.aiEnrichedAt
    contextSentences = vocabulary.captures.compactMap { $0.contextSentence?.lowercased() }
  }
}

struct VocabularyLibraryView: View {
  @Binding var selectedVocabularyId: UUID?
  @Binding var requestedDate: Date?
  @Binding var searchFocusRequest: Int

  @Environment(\.learningVisualStyle) var visualStyle
  @Environment(\.accessibilityReduceMotion) var reduceMotion
  @Default(.learningWindowSurface) private var windowSurface
  @Default(.learningGlassUsesLightAppearance) private var glassUsesLightAppearance
  @State var apiKeyStore = DeepSeekAPIKeyStore.shared
  @State var repository = LearningRepository.shared
  @State var speech = SpeechSynthesizerService.shared
  @Default(.autoExtractWordsFromPhrases) var autoExtractWordsFromPhrases

  // 日期范围（默认今天）
  @State var dateScope: VocabularyDateScope = .day(Calendar.current.startOfDay(for: .now))
  @State var showDatePickerPopover: Bool = false

  // 左栏唯一搜索框 + 状态筛选 + 排序
  @State var searchText: String = ""
  @State var selectedFilter: VocabularyFilter = .all
  @State var sortOption: VocabularySortOption = .recent
  @State var pendingDeleteVocabulary: Vocabulary? = nil
  @Namespace var listSelectionNamespace

  // 独立查词收录弹窗、对话拆词精讲弹窗、手动绑定词库弹窗、单条拆词弹窗 & 批量整理未匹配短语弹窗
  @State var showQuickCaptureSheet: Bool = false
  @State var showDialogueExtractorSheet: Bool = false
  @State var dialogueExtractorInitialText: String = ""
  @State var showBatchExtractSheet: Bool = false
  @State var bindingTargetVocabulary: Vocabulary?
  @State var extractTargetVocabulary: Vocabulary?

  // 批量 AI 补全状态
  @State var isBatchEnrichingAI: Bool = false
  @State var batchAIStatusMessage: String? = nil
  @State var batchAITask: Task<Void, Never>? = nil

  init(
    selectedVocabularyId: Binding<UUID?> = .constant(nil),
    requestedDate: Binding<Date?> = .constant(nil),
    searchFocusRequest: Binding<Int> = .constant(0)
  ) {
    self._selectedVocabularyId = selectedVocabularyId
    self._requestedDate = requestedDate
    self._searchFocusRequest = searchFocusRequest
  }

  /// 消费顶栏搜索聚焦请求：递增本地 token 并复位绑定，避免再次进入词库时重复自动聚焦。
  private func consumeSearchFocusRequestIfNeeded() {
    guard searchFocusRequest > 0 else { return }
    searchFocusRequestToken &+= 1
    searchFocusRequest = 0
  }

  /// 显式读取材质/明暗偏好，让弹层的背景与配色方案随设置变化刷新。
  private var sheetColorScheme: ColorScheme {
    _ = (windowSurface, glassUsesLightAppearance)
    return LearningTheme.prefersLightBackdropText(for: visualStyle) ? .light : .dark
  }

  var calendar: Calendar { Calendar.current }

  var todayStart: Date {
    calendar.startOfDay(for: .now)
  }

  @State var cachedVocabularies: [Vocabulary] = []
  @State var cachedActiveDays: [ActiveVocabularyDay] = []
  /// 日历弹层柱状图专用：全量词汇按天聚合，不受 dateScope 裁剪，仅在弹层打开时加载。
  @State var cachedCalendarActiveDays: [ActiveVocabularyDay] = []
  @State var cachedActivityByDay: [Date: [UUID: Date]] = [:]
  @State var cachedLatestActivity: [UUID: Date] = [:]
  @State var cachedAllUnmatchedPhrases: [Vocabulary] = []
  @State var cachedCollectedVocabMap: [String: UUID] = [:]
  @State var cachedScopedVocabularies: [Vocabulary] = []
  @State var cachedFilterCounts: [VocabularyFilter: Int] = [:]
  @State var cachedFilteredVocabularies: [Vocabulary] = []
  @State var cachedDayGroups: [VocabularyDayGroup] = []
  @State var cachedScopedUnmatchedPhrases: [Vocabulary] = []
  @State var cachedScopedMissingMeaningVocabs: [Vocabulary] = []
  @State var cachedTrailingMetaByVocabId: [UUID: String] = [:]
  @State var searchDebounceTask: Task<Void, Never>? = nil
  /// 低条目数引导提示：测量词表内容高度，让提示在剩余空白区域内居中。
  @State var lowCountRowsHeight: CGFloat = 0
  /// 顶栏搜索按钮触发聚焦：递增给 `LearningSearchField` 驱动 `@FocusState`。
  @State var searchFocusRequestToken: Int = 0
  /// 日历柱状图按版本缓存：全量聚合不在弹层弹出动画期间同步执行。
  @State var calendarLoadTask: Task<Void, Never>? = nil
  @State var calendarDaysVersion: Int = -1

  static let shortTimeFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.timeStyle = .short
    formatter.dateStyle = .none
    return formatter
  }()

  /// 日历弹层打开时加载全量按天数据供柱状图使用。
  /// 与词表用的 cachedActiveDays 分离：后者在 .day 模式下只含当天词条，
  /// 复用它会让柱状图只剩聚焦日一根柱。弹层按需触发，避免平时 faulting 整张历史表。
  func reloadCalendarActiveDays() {
    let calendar = calendar
    let vocabularies = repository.vocabularyRepository.fetchAllVocabularies()
    var byDay: [Date: [UUID: Date]] = [:]
    var unmatchedByDay: [Date: Int] = [:]
    for vocab in vocabularies {
      let id = vocab.id
      let unmatched = vocab.resolvedMatchStatus == .unmatched
      let captures = vocab.captures
      let dates = captures.isEmpty ? [vocab.createdAt] : captures.map(\.capturedAt)
      for date in dates {
        let day = calendar.startOfDay(for: date)
        let previous = byDay[day]?[id]
        if unmatched && previous == nil { unmatchedByDay[day, default: 0] += 1 }
        byDay[day, default: [:]][id] = max(previous ?? date, date)
      }
    }
    cachedCalendarActiveDays = byDay.map { day, words in
      ActiveVocabularyDay(date: day, count: words.count, unmatchedCount: unmatchedByDay[day] ?? 0)
    }.sorted { $0.date > $1.date }
    calendarDaysVersion = repository.vocabularyVersion
  }

  /// 弹层先弹出，再把全表聚合挪到动画之后；同一版本只算一次。
  func scheduleCalendarActiveDaysReloadIfNeeded() {
    guard calendarDaysVersion != repository.vocabularyVersion else { return }
    calendarLoadTask?.cancel()
    calendarLoadTask = Task { @MainActor in
      try? await Task.sleep(for: .milliseconds(120))
      guard !Task.isCancelled else { return }
      reloadCalendarActiveDays()
      calendarLoadTask = nil
    }
  }

  func reloadVocabularies() {
    // Today 视图只读当天有界捕获涉及的词条，避免为一天的列表 faulting 整张历史表。
    let all: [Vocabulary]
    switch dateScope {
    case .day(let day):
      let active = repository.vocabularyRepository.activityIDs(on: day, calendar: calendar)
      all = repository.vocabularyRepository.fetchVocabularies(ids: Set(active.keys))
    case .all:
      all = repository.vocabularyRepository.fetchAllVocabularies()
    }
    cachedVocabularies = all
    let calendar = calendar
    var byDay: [Date: [UUID: Date]] = [:]
    var latest: [UUID: Date] = [:]
    var unmatchedByDay: [Date: Int] = [:]
    for vocab in all {
      let id = vocab.id
      let unmatched = vocab.resolvedMatchStatus == .unmatched
      let captures = vocab.captures
      latest[id] = captures.isEmpty ? vocab.updatedAt : nil
      let dates = captures.isEmpty ? [vocab.createdAt] : captures.map(\.capturedAt)
      for date in dates {
        let day = calendar.startOfDay(for: date)
        let previous = byDay[day]?[id]
        if unmatched && previous == nil { unmatchedByDay[day, default: 0] += 1 }
        byDay[day, default: [:]][id] = max(previous ?? date, date)
        if !captures.isEmpty { latest[id] = max(latest[id] ?? date, date) }
      }
    }
    cachedActivityByDay = byDay
    cachedLatestActivity = latest
    cachedActiveDays = byDay.map { day, words in
      ActiveVocabularyDay(date: day, count: words.count, unmatchedCount: unmatchedByDay[day] ?? 0)
    }.sorted { $0.date > $1.date }
    cachedAllUnmatchedPhrases = repository.vocabularyRepository.fetchUnmatchedMultiWordVocabularies(from: all)
    cachedCollectedVocabMap = Dictionary(
      all.map { ($0.word.lowercased(), $0.id) },
      uniquingKeysWith: { first, _ in first }
    )
    recomputeScopedAndFiltered()
  }

  func recomputeScopedAndFiltered() {
    let scoped = scopedVocabularies(from: cachedVocabularies)
    cachedScopedVocabularies = scoped

    let scopedIdSet = Set(scoped.map(\.id))
    cachedScopedUnmatchedPhrases = cachedAllUnmatchedPhrases.filter { scopedIdSet.contains($0.id) }

    let now = Date.now
    var matchedCount = 0
    var unmatchedCount = 0
    var dueCount = 0
    var masteredCount = 0
    var missingMeaning: [Vocabulary] = []

    for vocab in scoped {
      if vocab.resolvedMatchStatus == .unmatched {
        unmatchedCount += 1
      } else {
        matchedCount += 1
      }
      if vocab.dueAt <= now { dueCount += 1 }
      if vocab.isMastered { masteredCount += 1 }
      let hasMeaning = !(vocab.meaning?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
      if !hasMeaning && vocab.aiEnrichedAt == nil {
        missingMeaning.append(vocab)
      }
    }

    cachedFilterCounts = [
      .all: scoped.count,
      .matched: matchedCount,
      .unmatched: unmatchedCount,
      .due: dueCount,
      .mastered: masteredCount
    ]
    cachedScopedMissingMeaningVocabs = missingMeaning
    recomputeFilteredAndSorted(from: scoped, now: now)
  }

  func recomputeFilteredAndSorted(from scopedOverride: [Vocabulary]? = nil, now: Date = .now) {
    let scoped = scopedOverride ?? cachedScopedVocabularies
    let activeDay = dateScope.selectedDay
    let (sorted, activityDates) = filteredAndSortedVocabularies(from: scoped, activeDay: activeDay, now: now)
    cachedFilteredVocabularies = sorted

    let showDayGroups = dateScope.isAll && sortOption == .recent
    if showDayGroups {
      cachedDayGroups = groupedByDay(sorted, activityDates: activityDates)
    } else {
      cachedDayGroups = []
    }

    var trailingMeta: [UUID: String] = Dictionary(minimumCapacity: sorted.count)
    if activeDay != nil || showDayGroups {
      for vocab in sorted {
        let date = activityDates[vocab.id] ?? repository.vocabularyRepository.latestActivityDate(for: vocab, on: activeDay, calendar: calendar)
        trailingMeta[vocab.id] = Self.shortTimeFormatter.string(from: date)
      }
    } else {
      for vocab in sorted {
        trailingMeta[vocab.id] = String(format: "%@ encounters", String(describing: vocab.encounterCount))
      }
    }
    cachedTrailingMetaByVocabId = trailingMeta
  }

  func scheduleSearchRecompute() {
    searchDebounceTask?.cancel()
    if searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      searchDebounceTask = nil
      recomputeFilteredAndSorted()
      return
    }
    searchDebounceTask = Task { @MainActor in
      try? await Task.sleep(for: .milliseconds(120))
      guard !Task.isCancelled else { return }
      recomputeFilteredAndSorted()
      searchDebounceTask = nil
    }
  }

  func scopedVocabularies(from all: [Vocabulary]) -> [Vocabulary] {
    switch dateScope {
    case .all:
      return all
    case .day(let day):
      guard let activity = cachedActivityByDay[calendar.startOfDay(for: day)] else { return [] }
      return all.filter { activity[$0.id] != nil }
    }
  }

  fileprivate nonisolated static func orderedSnapshotIDs(
    _ snapshots: [VocabularyFilterSnapshot],
    query: String,
    filter: VocabularyFilter,
    sort: VocabularySortOption,
    activityDates: [UUID: Date],
    now: Date
  ) -> [UUID] {
    let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    let filtered = snapshots.filter { vocab in
      let matchesFilter: Bool
      switch filter {
      case .all: matchesFilter = true
      case .matched: matchesFilter = !vocab.isUnmatched
      case .unmatched: matchesFilter = vocab.isUnmatched
      case .due: matchesFilter = vocab.dueAt <= now
      case .mastered: matchesFilter = vocab.isMastered
      }
      guard matchesFilter else { return false }
      guard !q.isEmpty else { return true }
      return vocab.word.contains(q)
        || vocab.lowerDisplayWord.contains(q)
        || (vocab.lowerMeaning?.contains(q) ?? false)
        || vocab.contextSentences.contains { $0.contains(q) }
    }

    let ordered: [VocabularyFilterSnapshot]
    switch sort {
    case .recent:
      ordered = filtered.sorted { lhs, rhs in
        let lDate = activityDates[lhs.id] ?? lhs.updatedAt
        let rDate = activityDates[rhs.id] ?? rhs.updatedAt
        if lDate != rDate { return lDate > rDate }
        return lhs.displayWord.localizedCaseInsensitiveCompare(rhs.displayWord) == .orderedAscending
      }
    case .encounters:
      ordered = filtered.sorted { lhs, rhs in
        if lhs.encounterCount != rhs.encounterCount { return lhs.encounterCount > rhs.encounterCount }
        return lhs.updatedAt > rhs.updatedAt
      }
    case .dueDate:
      ordered = filtered.sorted { lhs, rhs in
        if lhs.dueAt != rhs.dueAt { return lhs.dueAt < rhs.dueAt }
        return lhs.displayWord.localizedCaseInsensitiveCompare(rhs.displayWord) == .orderedAscending
      }
    case .alphabetical:
      ordered = filtered.sorted { $0.displayWord.localizedCaseInsensitiveCompare($1.displayWord) == .orderedAscending }
    }
    return ordered.map(\.id)
  }

  func filteredAndSortedVocabularies(
    from scoped: [Vocabulary],
    activeDay: Date?,
    now: Date
  ) -> (sorted: [Vocabulary], activityDates: [UUID: Date]) {
    // 关系遍历只发生在 MainActor 的快照构造阶段，真正的筛选与排序是纯值运算。
    let snapshots = scoped.map { VocabularyFilterSnapshot($0) }
    var activityDates: [UUID: Date] = [:]
    if let activeDay {
      activityDates = cachedActivityByDay[calendar.startOfDay(for: activeDay)] ?? [:]
    } else if sortOption == .recent {
      activityDates = cachedLatestActivity
    }
    let orderedIDs = Self.orderedSnapshotIDs(
      snapshots,
      query: searchText,
      filter: selectedFilter,
      sort: sortOption,
      activityDates: activityDates,
      now: now
    )
    let byID = Dictionary(scoped.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    return (orderedIDs.compactMap { byID[$0] }, activityDates)
  }

  func groupedByDay(_ vocabs: [Vocabulary], activityDates: [UUID: Date]) -> [VocabularyDayGroup] {
    var grouped: [Date: [Vocabulary]] = [:]
    for vocab in vocabs {
      let latest = activityDates[vocab.id] ?? repository.vocabularyRepository.latestActivityDate(for: vocab, on: nil, calendar: calendar)
      let day = calendar.startOfDay(for: latest)
      grouped[day, default: []].append(vocab)
    }
    return grouped.keys.sorted(by: >).map { day in
      let items = grouped[day] ?? []
      return VocabularyDayGroup(
        day: day,
        title: Self.daySectionTitle(for: day, calendar: calendar),
        items: items
      )
    }
  }

  func resolveSelectedVocabulary(
    filtered: [Vocabulary],
    all: [Vocabulary]
  ) -> Vocabulary? {
    if let id = selectedVocabularyId {
      if let inFiltered = filtered.first(where: { $0.id == id }) {
        return inFiltered
      }
      if let inAll = all.first(where: { $0.id == id }) {
        return inAll
      }
    }
    return filtered.first
  }

  var body: some View {
    let allSnapshot = cachedVocabularies
    let scopedSnapshot = cachedScopedVocabularies
    let filtered = cachedFilteredVocabularies
    let activeDays = cachedActiveDays
    let calendarActiveDays = cachedCalendarActiveDays
    let selectedVocab = resolveSelectedVocabulary(filtered: filtered, all: allSnapshot)
    let allUnmatchedPhrases = cachedAllUnmatchedPhrases
    let scopedUnmatchedPhrases = cachedScopedUnmatchedPhrases
    let scopedMissingMeaningVocabs = cachedScopedMissingMeaningVocabs
    let hasConfiguredAI = apiKeyStore.hasConfiguredKey
    let collectedVocabMap = cachedCollectedVocabMap

    VStack(spacing: 0) {
      VocabularySplitContainer {
        leftListColumn(
          allSnapshot: allSnapshot,
          scopedSnapshot: scopedSnapshot,
          filtered: filtered,
          activeDays: activeDays,
          calendarActiveDays: calendarActiveDays,
          displayedVocabularyId: selectedVocab?.id,
          scopedUnmatchedPhraseCount: scopedUnmatchedPhrases.count,
          scopedMissingMeaningVocabs: scopedMissingMeaningVocabs,
          hasConfiguredAI: hasConfiguredAI
        )
        // 仅让左栏选中指示（胶囊 matchedGeometry + 行高亮）响应选择动画，
        // 详情面板重算、列表过滤与 scrollTo 不进入动画事务。
        .animation(
          LearningMotion.resolve(LearningMotion.selection, reduceMotion: reduceMotion),
          value: selectedVocab?.id
        )
        .background(LearningTheme.listColumnBackground(for: visualStyle))
      } right: {
        rightDetailStage(selectedVocab: selectedVocab, collectedVocabMap: collectedVocabMap)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .clipped()
          .background(LearningTheme.detailCanvasBackground(for: visualStyle))
        // 选择动画由行点击处的 withAnimation 显式驱动；此处不再叠加 value 动画，避免与详情面板 transition 冲突。
      }
    }
    // 快捷键朗读：⌘R 朗读当前选中单词，⌘⇧R 朗读主例句（与原句复习页保持一致）
    .background {
      if let vocab = selectedVocab {
        Group {
          Button("") {
            speakVocabulary(vocab)
          }
          .keyboardShortcut("r", modifiers: .command)

          if let sentence = vocab.primaryCapture?.contextSentence?.trimmingCharacters(in: .whitespacesAndNewlines),
             !sentence.isEmpty {
            Button("") {
              let capId = vocab.primaryCapture?.id.uuidString ?? "primary"
              let token = "sentence:\(capId):normal"
              speech.toggleSpeak(sentence, accent: speech.preferredAccent, rate: SpeechSynthesizerService.normalRate, token: token)
            }
            .keyboardShortcut("r", modifiers: [.command, .shift])
          }
        }
        .frame(width: 0, height: 0)
        .opacity(0)
        .accessibilityHidden(true)
      }
    }
    // 列表键盘操作：↑/↓ 切换选中条目、Space 朗读选中词、⌘⌫ 删除选中词（输入框聚焦时由监视器自动放行）。
    .background {
      VocabularyKeyboardMonitor(
        onMove: { delta in
          moveVocabularySelection(by: delta, in: filtered)
        },
        onSpeak: {
          guard let vocab = selectedVocab else { return false }
          speakVocabulary(vocab)
          return true
        },
        onDelete: {
          guard let vocab = selectedVocab else { return false }
          requestDeleteVocabulary(vocab)
          return true
        }
      )
    }
    .confirmationDialog(
      pendingDeleteVocabulary.map {
        String(format: NSLocalizedString("Delete “%@”?", comment: ""), String(describing: $0.displayWord))
      } ?? NSLocalizedString("Delete Word", comment: ""),
      isPresented: Binding(
        get: { pendingDeleteVocabulary != nil },
        set: { if !$0 { pendingDeleteVocabulary = nil } }
      ),
      titleVisibility: .visible,
      presenting: pendingDeleteVocabulary
    ) { vocab in
      Button("Delete Word", role: .destructive) {
        performDeleteVocabulary(vocab)
      }
      Button("Cancel", role: .cancel) {
        pendingDeleteVocabulary = nil
      }
    } message: { vocab in
      Text(
        String(
          format: NSLocalizedString("This will delete “%@” from your vocabulary. This action cannot be undone.", comment: ""),
          String(describing: vocab.displayWord)
        )
      )
    }
    .toolbar {
      if isBatchEnrichingAI {
        ToolbarItem(placement: .automatic) {
          Button {
            batchAITask?.cancel()
            batchAITask = nil
            isBatchEnrichingAI = false
          } label: {
            HStack(spacing: 5) {
              ProgressView()
                .controlSize(.small)
              Text("Stop AI Fill-In")
            }
          }
        }
      } else if hasConfiguredAI && !scopedMissingMeaningVocabs.isEmpty {
        ToolbarItem(placement: .automatic) {
          Button {
            startBatchAIEnrichment(for: scopedMissingMeaningVocabs)
          } label: {
            Label(String(format: "AI Fill-In (%@)", String(describing: scopedMissingMeaningVocabs.count)), systemImage: "sparkles")
          }
        }
      }
      if autoExtractWordsFromPhrases && !allUnmatchedPhrases.isEmpty {
        ToolbarItem(placement: .automatic) {
          Button {
            showBatchExtractSheet = true
          } label: {
            Label("Sort Phrases", systemImage: "wand.and.stars")
          }
        }
      }
      ToolbarItem(placement: .automatic) {
        Button {
          dialogueExtractorInitialText = ""
          showDialogueExtractorSheet = true
        } label: {
          Label("Dialogue Word Extraction", systemImage: "text.word.spacing")
        }
      }
      ToolbarItem(placement: .primaryAction) {
        Button {
          showQuickCaptureSheet = true
        } label: {
          Image(systemName: "plus")
        }
        .keyboardShortcut("n", modifiers: .command)
        .accessibilityLabel("Collect Word")
      }
    }
    .sheet(isPresented: $showQuickCaptureSheet) {
      QuickCaptureWordSheet(
        onAdded: { addedVocab in
          dateScope = .day(todayStart)
          selectedFilter = .all
          searchText = ""
          selectedVocabularyId = addedVocab.id
        },
        onSwitchToDialogueExtractor: { text in
          dialogueExtractorInitialText = text
          showDialogueExtractorSheet = true
        }
      )
      .background(LearningCanvasBackdrop(style: visualStyle))
      .environment(\.learningVisualStyle, visualStyle)
      .preferredColorScheme(sheetColorScheme)
    }
    .sheet(isPresented: $showDialogueExtractorSheet) {
      DialogueWordExtractorSheet(initialText: dialogueExtractorInitialText) { firstVocabId in
        dateScope = .day(todayStart)
        selectedFilter = .all
        searchText = ""
        if let firstVocabId {
          selectedVocabularyId = firstVocabId
        }
      }
      .background(LearningCanvasBackdrop(style: visualStyle))
      .environment(\.learningVisualStyle, visualStyle)
      .preferredColorScheme(sheetColorScheme)
    }
    .sheet(isPresented: $showBatchExtractSheet) {
      BatchExtractPhrasesSheet(
        scopedPhrases: scopedUnmatchedPhrases,
        allPhrases: allUnmatchedPhrases,
        scopedLabel: dateScope.isAll ? NSLocalizedString("All", comment: "") : Self.shortDayTitle(for: dateScope.selectedDay ?? todayStart, calendar: calendar)
      ) { result in
        if let firstId = result.firstExtractedVocabularyId {
          selectedVocabularyId = firstId
        } else if result.deletedOriginalCount > 0 {
          selectedVocabularyId = nil
        }
      }
      .background(LearningCanvasBackdrop(style: visualStyle))
      .environment(\.learningVisualStyle, visualStyle)
      .preferredColorScheme(sheetColorScheme)
    }
    .sheet(item: $bindingTargetVocabulary) { vocab in
      ManualLexiconBindSheet(vocabulary: vocab)
        .background(LearningCanvasBackdrop(style: visualStyle))
        .environment(\.learningVisualStyle, visualStyle)
        .preferredColorScheme(sheetColorScheme)
    }
    .sheet(item: $extractTargetVocabulary) { vocab in
      ExtractWordsFromPhraseSheet(vocabulary: vocab) { firstAddedId, deletedOriginal in
        if deletedOriginal && selectedVocabularyId == vocab.id {
          selectedVocabularyId = firstAddedId
        } else if let firstAddedId {
          selectedVocabularyId = firstAddedId
        }
      }
      .background(LearningCanvasBackdrop(style: visualStyle))
      .environment(\.learningVisualStyle, visualStyle)
      .preferredColorScheme(sheetColorScheme)
    }
    .onAppear {
      reloadVocabularies()
      applyRequestedDateIfNeeded(requestedDate)
      syncDateScopeForExternalSelectionIfNeeded(vocabId: selectedVocabularyId, all: cachedVocabularies)
      consumeSearchFocusRequestIfNeeded()
    }
    // 只有词汇/捕获域提交才重建工作台；评分、词库与统计保存不再触发全量刷新。
    .onChange(of: repository.vocabularyVersion) {
      reloadVocabularies()
    }
    .onChange(of: dateScope) { _, _ in
      reloadVocabularies()
    }
    .onChange(of: selectedFilter) { _, _ in
      recomputeFilteredAndSorted()
    }
    .onChange(of: sortOption) { _, _ in
      recomputeFilteredAndSorted()
    }
    .onChange(of: searchText) { _, _ in
      scheduleSearchRecompute()
    }
    .onChange(of: requestedDate) { _, newDate in
      applyRequestedDateIfNeeded(newDate)
    }
    .onChange(of: selectedVocabularyId) { _, newId in
      syncDateScopeForExternalSelectionIfNeeded(vocabId: newId, all: cachedVocabularies)
    }
    .onChange(of: searchFocusRequest) { _, _ in
      consumeSearchFocusRequestIfNeeded()
    }
    .onDisappear {
      searchDebounceTask?.cancel()
      searchDebounceTask = nil
      batchAITask?.cancel()
      batchAITask = nil
      calendarLoadTask?.cancel()
      calendarLoadTask = nil
    }
  }

  func startBatchAIEnrichment(for targets: [Vocabulary]) {
    guard !isBatchEnrichingAI, !targets.isEmpty else { return }
    batchAITask?.cancel()
    isBatchEnrichingAI = true
    batchAIStatusMessage = String(format: "Filling in %@ definitions via DeepSeek…", String(describing: targets.count))

    batchAITask = Task {
      let result = await repository.aiEnrichmentService.batchEnrichVocabulariesWithAI(targets)
      await MainActor.run {
        isBatchEnrichingAI = false
        if Task.isCancelled {
          batchAIStatusMessage = nil
        } else if let err = result.errorMessage, result.succeededCount == 0 {
          batchAIStatusMessage = err
        } else if result.failedCount > 0 {
          batchAIStatusMessage = String(format: "%@ filled in, %@ failed", String(describing: result.succeededCount), String(describing: result.failedCount))
        } else if result.succeededCount > 0 {
          batchAIStatusMessage = String(format: "Filled in AI definitions and examples for %@ entries", String(describing: result.succeededCount))
        } else {
          batchAIStatusMessage = nil
        }
      }
    }
  }

}
