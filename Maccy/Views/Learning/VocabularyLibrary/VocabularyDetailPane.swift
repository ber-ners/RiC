import AppKit
import CoreServices.DictionaryServices
import Defaults
import SwiftUI
#if canImport(Translation)
import Translation
#endif

/// 详情面板的高开销派生值缓存：按输入签名更新一次，避免每次 body 重新排序/正则。
struct VocabularyDerivedCache {
  var deduplicatedTags: [String] = []
  var sortedCaptures: [Capture] = []
  var lexiconExamples: [(sourceName: String, sentence: String)] = []
  var uniqueSurfaceForms: [String] = []
  var sourceAppBreakdown: [(name: String, count: Int)] = []
}

struct VocabularyDerivedInputs: Equatable {
  let vocabularyID: UUID
  let updatedAt: Date
  let lexiconTags: [String]
  let matchedLexiconName: String?
  let displayWord: String
  let partOfSpeech: String?
  let captureCount: Int
  let lastCaptureID: UUID?
  let lastCapturedAt: Date?
  let highlightedDay: Date?
  let referenceCount: Int
  let lastReferenceID: String?
}

/// 详情页派生缓存容器：随视图生命周期存活，避免在 View.init 中重复计算，
/// 也避免用 @State 写回造成额外的渲染事务。
final class VocabularyDerivedCacheStore {
  private var appliedInputs: VocabularyDerivedInputs?
  private var cache = VocabularyDerivedCache()

  var current: VocabularyDerivedCache { cache }

  func cache(for inputs: VocabularyDerivedInputs, build: () -> VocabularyDerivedCache) -> VocabularyDerivedCache {
    if appliedInputs == inputs { return cache }
    let built = build()
    appliedInputs = inputs
    cache = built
    return built
  }
}

struct VocabularyDetailPane: View {
  @Bindable var vocabulary: Vocabulary
  let highlightedDay: Date?
  let collectedVocabByNormalizedWord: [String: UUID]
  let onSelectVocabulary: (UUID) -> Void
  let onRequestManualBind: () -> Void
  let onRequestExtractWords: () -> Void
  let onDelete: () -> Void

  @Environment(\.learningVisualStyle) var visualStyle
  @Environment(\.accessibilityReduceMotion) var reduceMotion
  @State var apiKeyStore = DeepSeekAPIKeyStore.shared
  @State var integratedTab: IntegratedReadingDetailTab = .words
  @Namespace var integratedTabNamespace
  @Default(.autoEnrichUnmatchedWithAI) var autoEnrichUnmatchedWithAI
  @State var repository = LearningRepository.shared
  @State var speech = SpeechSynthesizerService.shared

  // 释义：阅读态与编辑态分离
  @State var isEditingMeaning: Bool = false
  @State var meaningDraft: String = ""
  @FocusState var isMeaningFieldFocused: Bool

  // 个人笔记：按需展开
  @State var isEditingNote: Bool = false
  @State var noteDraft: String = ""
  @FocusState var isNoteFieldFocused: Bool

  // 原句语境：按需展开补充框
  @State var showAddSentenceField: Bool = false
  @State var newSentenceText: String = ""
  @FocusState var isNewSentenceFocused: Bool

  // 静默防抖保存
  @State var syncedVocabularyId: UUID?
  @State var saveDebounceTask: Task<Void, Never>?
  @State var referenceLoadTask: Task<Void, Never>?
  @State var referenceLoadTargetVocabId: UUID?
  @State var aiEnrichTask: Task<Void, Never>?
  @State var copiedFeedback: Bool = false

  // 自动匹配候选（未匹配词条 Top 3）、短语内联拆解、词库例句、关联词对照、系统词典详释
  @State var matchCandidates: [(entry: LexiconEntry, sourceName: String)] = []
  @State var phraseBreakdowns: [PhraseWordBreakdownItem] = []
  @State var isLoadingCandidates: Bool = false
  @State var lexiconReferences: [LexiconReferenceItem] = []
  @State var relatedWords: [RelatedWordItem] = []
  @State var systemDictionaryText: String? = nil
  @State var cachedDictLines: [String] = []
  @State var cachedCollocations: [String] = []
  @State var cachedExtractableWords: [String] = []
  @State var isSystemDictionaryExpanded: Bool = false
  @State var addedExampleSentences: Set<String> = []

  // DeepSeek AI 释义增强与系统离线翻译状态
  @State var isEnrichingWithAI: Bool = false
  @State var aiEnrichError: String? = nil
  @State var offlineTranslationResult: String? = nil
  @State var offlineTranslationError: String? = nil
  @State var isTranslatingOffline: Bool = false
  @State var isAutoOfflineTranslation: Bool = false
  @State var offlineTranslationTriggerId: UUID? = nil

  // 学习档案与记忆数据（默认折叠）
  @State var isArchiveExpanded: Bool = false

  // 派生值缓存（排序/去重结果），以引用类型跨 body 复用，避免重算与额外状态写入。
  @State private var derivedCacheStore = VocabularyDerivedCacheStore()
  // 轻量内容过渡：切词时仅对正文做极短淡入，绝不保留两套重型详情子树。
  // 用 revealedVocabId 在 body 中同步判定“是否处于新词首帧”，避免先闪一帧旧透明度再淡出。
  @State var revealedVocabId: UUID?
  @State var contentRevealOpacity: Double = 1
  @State private var contentRevealTask: Task<Void, Never>?

  init(
    vocabulary: Vocabulary,
    highlightedDay: Date?,
    collectedVocabByNormalizedWord: [String: UUID],
    onSelectVocabulary: @escaping (UUID) -> Void,
    onRequestManualBind: @escaping () -> Void,
    onRequestExtractWords: @escaping () -> Void,
    onDelete: @escaping () -> Void
  ) {
    self.vocabulary = vocabulary
    self.highlightedDay = highlightedDay
    self.collectedVocabByNormalizedWord = collectedVocabByNormalizedWord
    self.onSelectVocabulary = onSelectVocabulary
    self.onRequestManualBind = onRequestManualBind
    self.onRequestExtractWords = onRequestExtractWords
    self.onDelete = onDelete
    _revealedVocabId = State(initialValue: vocabulary.id)
  }

  // 预编译正则表达式（避免在 body 或后台解析循环中反复编译）
  nonisolated static let collocationBracketRegex = try? NSRegularExpression(pattern: "[‹<]([^›>]{2,80})[›>]", options: [])
  nonisolated static let pipePrefixRegex = try? NSRegularExpression(pattern: "^[^|\\n]{1,40}\\s*\\|[^|]+\\|\\s*", options: [])
  nonisolated static let breakCircleRegex = try? NSRegularExpression(pattern: "(?<!\\n)([①②③④⑤⑥⑦⑧⑨⑩])", options: [])
  nonisolated static let breakBulletRegex = try? NSRegularExpression(pattern: "(?<!\\n)([▸▶•])", options: [])
  nonisolated static let breakSectionRegex = try? NSRegularExpression(pattern: "(?<!\\n)\\b(DERIVATIVES|ORIGIN|PHRASES)\\b", options: [])
  nonisolated static let pinyinRegex = try? NSRegularExpression(
    pattern: "\\s+(?:[a-zA-Z]*[āáǎàēéěèīíǐìōóǒòūúǔùǖǘǚǜ][a-zA-Z']*\\s*)+(?:(?:de|le|zhe|ma|ne|ba|de)\\b\\s*)?",
    options: []
  )

  var calendar: Calendar { Calendar.current }

  var wordCount: Int {
    vocabulary.displayWord.split(whereSeparator: \.isWhitespace).count
  }

  var isSentence: Bool {
    wordCount >= 5
  }

  var isMultiWord: Bool {
    wordCount >= 2
  }

  var extractableWords: [String] {
    cachedExtractableWords
  }

  func existingVocabId(for item: PhraseWordBreakdownItem) -> UUID? {
    collectedVocabByNormalizedWord[item.displayWord.lowercased()]
      ?? collectedVocabByNormalizedWord[item.surfaceWord.lowercased()]
  }

  /// 派生值输入签名：只在相关数据真正改变时重算缓存。
  var derivedInputs: VocabularyDerivedInputs {
    let captures = vocabulary.captures
    return VocabularyDerivedInputs(
      vocabularyID: vocabulary.id,
      updatedAt: vocabulary.updatedAt,
      lexiconTags: vocabulary.lexiconTags,
      matchedLexiconName: vocabulary.matchedLexiconName,
      displayWord: vocabulary.displayWord,
      partOfSpeech: vocabulary.partOfSpeech,
      captureCount: captures.count,
      lastCaptureID: captures.last?.id,
      lastCapturedAt: captures.last?.capturedAt,
      highlightedDay: highlightedDay,
      referenceCount: lexiconReferences.count,
      lastReferenceID: lexiconReferences.last?.id
    )
  }

  /// 同步派生缓存；缓存未命中时只重建一次，且不写回 SwiftUI 状态，避免额外渲染事务。
  private var resolvedDerivedCache: VocabularyDerivedCache {
    let inputs = derivedInputs
    return derivedCacheStore.cache(for: inputs) {
      Self.makeDerivedCache(
        vocabulary: vocabulary,
        highlightedDay: highlightedDay,
        lexiconReferences: lexiconReferences
      )
    }
  }

  private static func makeDerivedCache(
    vocabulary: Vocabulary,
    highlightedDay: Date?,
    lexiconReferences: [LexiconReferenceItem]
  ) -> VocabularyDerivedCache {
    let calendar = Calendar.current
    var cache = VocabularyDerivedCache()

    // 去重后的附加标签（忽略连字符与空格差异）
    let normalize: (String) -> String = { text in
      text.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(String.init).joined()
    }
    let sourceNorm = normalize(vocabulary.matchedLexiconName ?? "")
    var seenTags = Set<String>()
    cache.deduplicatedTags = vocabulary.lexiconTags.filter { tag in
      let trimmed = tag.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !trimmed.isEmpty else { return false }
      let tagNorm = normalize(trimmed)
      guard !tagNorm.isEmpty else { return false }
      if !sourceNorm.isEmpty && (sourceNorm.contains(tagNorm) || tagNorm.contains(sourceNorm)) {
        return false
      }
      return seenTags.insert(tagNorm).inserted
    }

    // 排序后的捕获记录（所选日期优先）
    let captures = vocabulary.captures
    cache.sortedCaptures = captures.sorted { lhs, rhs in
      if let day = highlightedDay {
        let lMatch = calendar.isDate(lhs.capturedAt, inSameDayAs: day)
        let rMatch = calendar.isDate(rhs.capturedAt, inSameDayAs: day)
        if lMatch != rMatch { return lMatch }
      }
      return lhs.capturedAt > rhs.capturedAt
    }

    // 词库例句去重
    var seenExamples = Set<String>()
    var examples: [(String, String)] = []
    for ref in lexiconReferences {
      guard let ex = ref.entry.example?.trimmingCharacters(in: .whitespacesAndNewlines), !ex.isEmpty else { continue }
      let key = ex.lowercased()
      if seenExamples.insert(key).inserted {
        examples.append((ref.sourceName, ex))
      }
    }
    cache.lexiconExamples = examples

    // 唯一词形
    var seenForms = Set<String>()
    var forms: [String] = []
    for capture in captures.sorted(by: { $0.capturedAt > $1.capturedAt }) {
      let form = capture.surfaceForm.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !form.isEmpty, seenForms.insert(form.lowercased()).inserted else { continue }
      forms.append(form)
    }
    cache.uniqueSurfaceForms = forms

    // 来源应用分布
    var counts: [String: Int] = [:]
    for capture in captures {
      let raw = capture.sourceAppName?.trimmingCharacters(in: .whitespacesAndNewlines)
      let name = (raw?.isEmpty == false) ? raw! : NSLocalizedString("Unknown Source", comment: "")
      counts[name, default: 0] += 1
    }
    cache.sourceAppBreakdown = counts
      .map { ($0.key, $0.value) }
      .sorted { $0.count != $1.count ? $0.count > $1.count : $0.name < $1.name }

    return cache
  }

  var deduplicatedTags: [String] { resolvedDerivedCache.deduplicatedTags }
  var sortedCaptures: [Capture] { resolvedDerivedCache.sortedCaptures }
  var lexiconExamples: [(sourceName: String, sentence: String)] { resolvedDerivedCache.lexiconExamples }
  var uniqueSurfaceForms: [String] { resolvedDerivedCache.uniqueSurfaceForms }
  var sourceAppBreakdown: [(name: String, count: Int)] { resolvedDerivedCache.sourceAppBreakdown }

  var hasExtractedWordsContent: Bool {
    !phraseBreakdowns.isEmpty || extractableWords.count >= 2
  }

  var availableIntegratedTabs: [IntegratedReadingDetailTab] {
    if hasExtractedWordsContent {
      return [.words, .examples, .archive]
    }
    return [.examples, .archive]
  }

  var resolvedIntegratedTab: IntegratedReadingDetailTab {
    let tabs = availableIntegratedTabs
    return tabs.contains(integratedTab) ? integratedTab : (tabs.first ?? .examples)
  }

  var body: some View {
    let collocations = cachedCollocations
    let dictLines = cachedDictLines
    let isRevealPending = revealedVocabId != vocabulary.id

    ScrollView {
      // 外层结构保持稳定：切词时原地更新同一棵详情树，不销毁/重建，也不保留双树交叉淡入。
      detailReadingLayout(collocations: collocations, dictLines: dictLines)
        .opacity(isRevealPending ? 0 : contentRevealOpacity)
        .frame(maxWidth: .infinity, alignment: .center)
    }
    .scrollIndicators(.hidden)
    .background {
      #if canImport(Translation)
      if #available(macOS 15.0, *) {
        Color.clear
          .modifier(
            OfflineTranslationBridgeModifier(
              text: vocabulary.displayWord,
              triggerId: offlineTranslationTriggerId,
              onTranslated: { translated in
                isTranslatingOffline = false
                offlineTranslationResult = translated
                offlineTranslationError = nil
                if isAutoOfflineTranslation,
                   vocabulary.resolvedMatchStatus == .unmatched,
                   (vocabulary.meaning?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) {
                  isAutoOfflineTranslation = false
                  repository.vocabularyRepository.applyFallbackMeaning(translated, sourceName: NSLocalizedString("System Offline Translation", comment: ""), to: vocabulary)
                  meaningDraft = vocabulary.meaning ?? translated
                } else {
                  isAutoOfflineTranslation = false
                }
              },
              onFailed: { message in
                isTranslatingOffline = false
                let wasAuto = isAutoOfflineTranslation
                isAutoOfflineTranslation = false
                if !wasAuto {
                  offlineTranslationError = message
                }
              }
            )
          )
      }
      #endif
    }
    .onAppear {
      syncedVocabularyId = vocabulary.id
      revealedVocabId = vocabulary.id
      contentRevealOpacity = 1
      syncDraftsFromVocabulary()
      loadWordReferencesAndCandidates()
    }
    // 详情面板不再按 id 重建，切换条目时显式重置局部状态并重新加载。
    .onChange(of: vocabulary.id) { _, _ in
      referenceLoadTask?.cancel()
      referenceLoadTask = nil
      aiEnrichTask?.cancel()
      aiEnrichTask = nil
      contentRevealTask?.cancel()
      contentRevealTask = nil
      isEditingMeaning = false
      isEditingNote = false
      showAddSentenceField = false
      isArchiveExpanded = false
      isEnrichingWithAI = false
      aiEnrichError = nil
      offlineTranslationResult = nil
      offlineTranslationError = nil
      isTranslatingOffline = false
      isAutoOfflineTranslation = false
      offlineTranslationTriggerId = nil
      addedExampleSentences.removeAll(keepingCapacity: true)
      syncedVocabularyId = vocabulary.id
      syncDraftsFromVocabulary()
      revealContentAfterVocabularyChange()
      loadWordReferencesAndCandidates()
    }
    .onChange(of: vocabulary.matchStatus) { _, _ in
      loadWordReferencesAndCandidates()
    }
    .onChange(of: vocabulary.meaning) { _, newValue in
      if syncedVocabularyId == vocabulary.id && !isEditingMeaning && meaningDraft != (newValue ?? "") {
        meaningDraft = newValue ?? ""
      }
    }
    .onChange(of: isMeaningFieldFocused) { oldValue, newValue in
      if oldValue && !newValue {
        flushDraftsImmediately()
      }
    }
    .onChange(of: isNoteFieldFocused) { oldValue, newValue in
      if oldValue && !newValue {
        flushDraftsImmediately()
        if noteDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
          isEditingNote = false
        }
      }
    }
    .onDisappear {
      referenceLoadTask?.cancel()
      referenceLoadTask = nil
      aiEnrichTask?.cancel()
      aiEnrichTask = nil
      contentRevealTask?.cancel()
      contentRevealTask = nil
      flushDraftsImmediately()
    }
  }

  /// 切词时仅对正文做一次短促淡入：新词首帧由 revealedVocabId 判定为透明（无旧/新双树同存），
  /// 下一微步再恢复不透明度，避免同帧销毁重建整棵详情树。
  private func revealContentAfterVocabularyChange() {
    contentRevealTask?.cancel()
    contentRevealTask = nil
    let targetVocabId = vocabulary.id
    guard !reduceMotion else {
      revealedVocabId = targetVocabId
      contentRevealOpacity = 1
      return
    }
    var transaction = Transaction()
    transaction.animation = nil
    withTransaction(transaction) {
      contentRevealOpacity = 0
    }
    contentRevealTask = Task { @MainActor in
      await Task.yield()
      guard !Task.isCancelled, syncedVocabularyId == targetVocabId else { return }
      withAnimation(LearningMotion.resolve(LearningMotion.hover, reduceMotion: reduceMotion)) {
        revealedVocabId = targetVocabId
        contentRevealOpacity = 1
      }
      contentRevealTask = nil
    }
  }

}

/// Margin 单层内嵌表面：四级明度表面 + hairline 细线，不叠加阴影或卡片套卡片。
struct MarginInsetSurface: ViewModifier {
  @Environment(\.learningVisualStyle) private var visualStyle
  var cornerRadius: CGFloat = LearningTheme.itemCornerRadius
  var padding: CGFloat = 10
  var isHovered: Bool = false

  func body(content: Content) -> some View {
    let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
    content
      .padding(padding)
      .background(shape.fill(LearningTheme.nestedOverlay(for: visualStyle, alpha: isHovered ? 0.065 : 0.04)))
      .overlay(
        shape.strokeBorder(
          LearningTheme.nestedOverlay(for: visualStyle, alpha: isHovered ? 0.075 : 0.05),
          lineWidth: LearningTheme.thinBorderWidth
        )
      )
  }
}

extension View {
  func marginInsetSurface(
    cornerRadius: CGFloat = LearningTheme.itemCornerRadius,
    padding: CGFloat = 10,
    isHovered: Bool = false
  ) -> some View {
    modifier(MarginInsetSurface(cornerRadius: cornerRadius, padding: padding, isHovered: isHovered))
  }
}
