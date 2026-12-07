import Foundation
import NaturalLanguage

/// 选词优先级因子（支持用户拖拽排序，并真实影响本地选词召回与 AI 精排提示词）。
nonisolated public enum WordSelectionPriority: String, CaseIterable, Codable, Sendable, Identifiable {
  case readingRelevance
  case recentCaptureTime
  case wordFrequency
  case aiRanking

  public var id: String { rawValue }

  public static let defaultOrder: [WordSelectionPriority] = [
    .readingRelevance,
    .recentCaptureTime,
    .wordFrequency,
    .aiRanking
  ]

  public var title: String {
    switch self {
    case .readingRelevance: return NSLocalizedString("阅读关联度", comment: "")
    case .recentCaptureTime: return NSLocalizedString("最近捕获时间", comment: "")
    case .wordFrequency: return NSLocalizedString("词频与重要性", comment: "")
    case .aiRanking: return NSLocalizedString("AI 综合排序", comment: "")
    }
  }

  public var detail: String {
    switch self {
    case .readingRelevance: return NSLocalizedString("优先挑选与近期阅读原句共现、同词族或语义相近的词", comment: "")
    case .recentCaptureTime: return NSLocalizedString("按最近捕获时间倒序优先安排相关候选词", comment: "")
    case .wordFrequency: return NSLocalizedString("优先选择跨考纲高频标签与核心词频靠前的词汇", comment: "")
    case .aiRanking: return NSLocalizedString("由 DeepSeek 结合阅读语境进行综合精排（不可用时自动回退本机规则）", comment: "")
    }
  }

  /// 规范化优先级数组，确保四项齐全且不重复。
  public static func normalized(_ list: [WordSelectionPriority]) -> [WordSelectionPriority] {
    var seen = Set<WordSelectionPriority>()
    var ordered = list.filter { seen.insert($0).inserted }
    for item in defaultOrder where seen.insert(item).inserted {
      ordered.append(item)
    }
    return ordered
  }

  public static func signature(for list: [WordSelectionPriority]) -> String {
    normalized(list).map(\.rawValue).joined(separator: ">")
  }
}

nonisolated public enum WordbookSelectionMode: String, CaseIterable, Codable, Sendable {
  case contextWithAI
  case contextOnDevice
  case wordbookOrder

  public var title: String {
    switch self {
    case .contextWithAI: return NSLocalizedString("结合阅读 · DeepSeek 排序", comment: "")
    case .contextOnDevice: return NSLocalizedString("结合阅读 · 仅在本机排序", comment: "")
    case .wordbookOrder: return NSLocalizedString("按词书原顺序", comment: "")
    }
  }

  public var planDescription: String {
    switch self {
    case .contextWithAI, .contextOnDevice:
      return NSLocalizedString("单词和释义来自词书。昨日收录的内容会影响学习顺序。", comment: "")
    case .wordbookOrder:
      return NSLocalizedString("按词书原顺序学习尚未收录的词。", comment: "")
    }
  }
}

// MARK: - AI 精排数据契约

/// AI 精排返回的选词理由类型，与提示词中的 reasonType 字段一一对应。
nonisolated public enum DailyWordbookAIPickReason: String, Sendable, Hashable, Codable {
  case cooccurrence
  case wordFamily = "word_family"
  case topicRelated = "topic_related"
  case highValue = "high_value"
}

/// AI 精排返回的单个词条。字段与提示词 JSON 严格一致，未知词会被本地层过滤。
nonisolated public struct DailyWordbookAIPick: Sendable, Hashable, Codable {
  public let word: String
  public let reasonType: String
  public let anchorWord: String?
  public let reasonText: String?
  public let matchedContextSentence: String?
  public let personalizedExample: String?

  public init(
    word: String,
    reasonType: String,
    anchorWord: String? = nil,
    reasonText: String? = nil,
    matchedContextSentence: String? = nil,
    personalizedExample: String? = nil
  ) {
    self.word = word
    self.reasonType = reasonType
    self.anchorWord = anchorWord
    self.reasonText = reasonText
    self.matchedContextSentence = matchedContextSentence
    self.personalizedExample = personalizedExample
  }

  public var resolvedReason: DailyWordbookAIPickReason {
    DailyWordbookAIPickReason(rawValue: reasonType.lowercased()) ?? .highValue
  }
}

/// AI 精排的完整当日计划。
nonisolated public struct DailyWordbookAIPlan: Sendable, Hashable, Codable {
  public let yesterdayTopicSummary: String?
  public let selectedWords: [DailyWordbookAIPick]
  public let providerName: String?
  public let generatedAt: Date?

  public init(
    yesterdayTopicSummary: String? = nil,
    selectedWords: [DailyWordbookAIPick],
    providerName: String? = nil,
    generatedAt: Date? = nil
  ) {
    self.yesterdayTopicSummary = yesterdayTopicSummary
    self.selectedWords = selectedWords
    self.providerName = providerName
    self.generatedAt = generatedAt
  }
}

/// 每日词书 AI 精排协议。本地召回完成后调用，失败时由调用方回退到本地排序。
nonisolated public protocol DailyWordbookAIPlanningProvider: Sendable {
  func planDailyWords(
    wordbookName: String,
    yesterdayDate: String,
    anchors: [WordbookAnchor],
    candidates: [LexiconEntry],
    targetCount: Int
  ) async throws -> DailyWordbookAIPlan
}

/// 提示词构造器：把昨日复制画像与本地召回候选词序列化为 LLM 输入。
nonisolated public enum DailyWordbookAIPromptBuilder {
  public static func systemPrompt() -> String {
    """
    你是面向中文母语者的个性化英语词汇规划导师。
    你的任务是：结合用户「昨日剪贴板复制记录」（包括复制过的单词、英文句子/段落及来源应用）与「当前词书的未学候选词列表」，从候选词中智能挑选出最适合用户今日学习的 N 个单词。

    选词原则（按优先级）：
    1. 语境直连：在用户昨日复制的句子中出现过、或与昨日高频卡点词属于同一事件/讨论主题的词。
    2. 场景迁移：根据用户昨日阅读/工作的领域（如软件工程、AI、金融、学术阅读、日常沟通等），挑选同一语境下最容易再次遇到的高频核心词。
    3. 词族延伸：与用户昨日复制过的词属于同一词根/词族、或构成高频近义/反义对比的词。
    4. 实用价值优先：若昨日复制内容较少，优先挑选跨场景通用度高、表达力强的词汇，避免生僻孤立词。

    严格约束：
    - 只能从用户提供的 candidates 列表中选词，严禁输出 candidates 之外的任何单词。
    - 选出的单词不可重复，数量不超过要求的 targetCount。
    - 严格返回合法 JSON 对象，不要包含 Markdown 代码块（```json）或任何多余说明文字：
    {
      "yesterdayTopicSummary": "用不超过 30 字概括用户昨日复制内容的核心场景或主题（若昨日几乎无内容则写“昨日复制较少，已为你精选高频实用词”）",
      "selectedWords": [
        {
          "word": "必须与 candidates 中的 word 完全一致（小写）",
          "reasonType": "cooccurrence | word_family | topic_related | high_value",
          "anchorWord": "触发该词的昨日关联词（无则为 null）",
          "reasonText": "用不超过 35 字向用户说明为什么今天背它（尽量点出昨日复制的词、主题或来源 App）",
          "matchedContextSentence": "如果该词与某条昨日复制原句直接相关，可引用该原句；否则为 null",
          "personalizedExample": "结合用户昨日阅读/工作主题，生成 1 句自然地道的英文新例句（包含该词，10~22 词）"
        }
      ]
    }
    """
  }

  public static func userPrompt(
    wordbookName: String,
    yesterdayDate: String,
    anchors: [WordbookAnchor],
    candidates: [LexiconEntry],
    targetCount: Int
  ) -> String {
    let prioritizedAnchors = Array(
      anchors
        .sorted { $0.captureCount > $1.captureCount }
        .prefix(24)
    )
    let wordsBlock: String
    if prioritizedAnchors.isEmpty {
      wordsBlock = "（昨日无重点复制词）"
    } else {
      wordsBlock = prioritizedAnchors.map { anchor in
        let sources = anchor.sourceAppNames.isEmpty ? NSLocalizedString("未知来源", comment: "") : anchor.sourceAppNames.joined(separator: ", ")
        return String(format: "- %@ (复制 %@ 次, 来源: %@)", String(describing: anchor.displayWord), String(describing: anchor.captureCount), String(describing: sources))
      }.joined(separator: "\n")
    }

    let sentenceLines = Array(
      prioritizedAnchors.flatMap { anchor in
        anchor.contextSentences.enumerated().map { index, sentence in
          let app = index < anchor.contextSentenceSources.count ? anchor.contextSentenceSources[index] : NSLocalizedString("剪贴板", comment: "")
          return "- [\(app)] \"\(sentence)\""
        }
      }.prefix(16)
    )
    let sentencesBlock = sentenceLines.isEmpty ? "（昨日无英文句子摘录）" : sentenceLines.joined(separator: "\n")

    let candidateLines = candidates.prefix(120).map { entry -> String in
      let word = entry.normalizedWord.lowercased()
      let pos = entry.pos?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      let meaning = entry.meaning?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      let detail = [pos, meaning].filter { !$0.isEmpty }.joined(separator: " ")
      return detail.isEmpty ? word : "\(word) (\(detail))"
    }
    let candidatesBlock = candidateLines.joined(separator: ", ")

    return """
    请根据以下信息，从候选词列表中为我规划今日的 \(targetCount) 个必背单词：

    【当前词书】
    \(wordbookName)

    【昨日复制画像（时间：\(yesterdayDate)）】
    1. 昨日重点复制/查询过的词（含次数与来源）：
    \(wordsBlock)

    2. 昨日复制过的英文句子/段落摘录：
    \(sentencesBlock)

    【词书未学候选词（只能从中挑选，共 \(candidateLines.count) 个）】
    \(candidatesBlock)
    """
  }
}

/// 昨日剪贴板锚点：用于驱动今日词书的关联出词。
nonisolated public struct WordbookAnchor: Sendable, Hashable, Codable {
  public let normalizedWord: String
  public let displayWord: String
  public let contextSentences: [String]
  public let captureCount: Int
  public let sourceAppNames: [String]
  /// 与 contextSentences 一一对应的来源 App 名称。
  public let contextSentenceSources: [String]

  public init(
    normalizedWord: String,
    displayWord: String,
    contextSentences: [String] = [],
    captureCount: Int = 1,
    sourceAppNames: [String] = [],
    contextSentenceSources: [String] = []
  ) {
    self.normalizedWord = normalizedWord.lowercased()
    self.displayWord = displayWord
    self.contextSentences = contextSentences
    self.captureCount = max(1, captureCount)
    self.sourceAppNames = sourceAppNames
    self.contextSentenceSources = contextSentenceSources
  }
}

/// 词书每日选词的关联原因（用于在复习卡片上展示极简来源标签）。
nonisolated public enum WordbookPickReason: Sendable, Hashable, Codable {
  case sentenceCooccurrence(anchorWord: String)
  case wordFamily(anchorWord: String)
  case semanticRelated(anchorWord: String)
  case sequentialFill

  public var isAnchorLinked: Bool {
    switch self {
    case .sequentialFill:
      return false
    case .sentenceCooccurrence, .wordFamily, .semanticRelated:
      return true
    }
  }
}

/// 今日词书计划中的单个待背词条。
nonisolated public struct PlannedWordbookItem: Sendable, Identifiable, Hashable, Codable {
  public var id: String { entry.normalizedWord }
  public let entry: LexiconEntry
  public let sourceName: String
  public let reason: WordbookPickReason
  public let reasonText: String?
  public let copiedSentence: String?
  public let personalizedExample: String?
  public let hasOriginalEntry: Bool

  public var practiceExample: String? { personalizedExample ?? copiedSentence ?? entry.example }

  public init(
    entry: LexiconEntry,
    sourceName: String,
    reason: WordbookPickReason,
    reasonText: String? = nil,
    copiedSentence: String? = nil,
    personalizedExample: String? = nil,
    hasOriginalEntry: Bool = true
  ) {
    self.entry = entry
    self.sourceName = sourceName
    self.reason = reason
    self.reasonText = reasonText
    self.copiedSentence = copiedSentence
    self.personalizedExample = personalizedExample
    self.hasOriginalEntry = hasOriginalEntry
  }

  private enum CodingKeys: String, CodingKey {
    case entry, sourceName, reason, reasonText, copiedSentence, personalizedExample, hasOriginalEntry
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    entry = try container.decode(LexiconEntry.self, forKey: .entry)
    sourceName = try container.decode(String.self, forKey: .sourceName)
    reason = try container.decode(WordbookPickReason.self, forKey: .reason)
    reasonText = try container.decodeIfPresent(String.self, forKey: .reasonText)
    copiedSentence = try container.decodeIfPresent(String.self, forKey: .copiedSentence)
    personalizedExample = try container.decodeIfPresent(String.self, forKey: .personalizedExample)
    // Earlier AI plans could overwrite entry.example with a generated example.
    hasOriginalEntry = try container.decodeIfPresent(Bool.self, forKey: .hasOriginalEntry) ?? false
  }

  public func encode(to encoder: Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(entry, forKey: .entry)
    try container.encode(sourceName, forKey: .sourceName)
    try container.encode(reason, forKey: .reason)
    try container.encodeIfPresent(reasonText, forKey: .reasonText)
    try container.encodeIfPresent(copiedSentence, forKey: .copiedSentence)
    try container.encodeIfPresent(personalizedExample, forKey: .personalizedExample)
    try container.encode(hasOriginalEntry, forKey: .hasOriginalEntry)
  }
}

/// 当日已锁定的词书背诵清单快照（按自然日缓存，避免重复打开界面时词表跳动）。
nonisolated public struct DailyWordbookPlanSnapshot: Sendable, Hashable, Codable {
  public let dayKey: String
  public let sourceId: UUID
  public let dailyLimit: Int
  public let anchorSignature: String
  public let items: [PlannedWordbookItem]
  /// 标记本次计划是否由 AI 精排生成。
  public let usedAI: Bool
  public let selectionMode: WordbookSelectionMode
  /// 选词优先级顺序签名，变化时自动失效重建。
  public let prioritiesSignature: String
  /// AI 对昨日复制内容的主题概括（离线或未配置 AI 时为 nil）。
  public let yesterdayTopicSummary: String?

  public init(
    dayKey: String,
    sourceId: UUID,
    dailyLimit: Int,
    anchorSignature: String,
    items: [PlannedWordbookItem],
    usedAI: Bool = false,
    yesterdayTopicSummary: String? = nil,
    selectionMode: WordbookSelectionMode = .contextWithAI,
    prioritiesSignature: String = WordSelectionPriority.signature(for: WordSelectionPriority.defaultOrder)
  ) {
    self.dayKey = dayKey
    self.sourceId = sourceId
    self.dailyLimit = dailyLimit
    self.anchorSignature = anchorSignature
    self.items = items
    self.usedAI = usedAI
    self.yesterdayTopicSummary = yesterdayTopicSummary
    self.selectionMode = selectionMode
    self.prioritiesSignature = prioritiesSignature
  }

  private enum CodingKeys: String, CodingKey {
    case dayKey, sourceId, dailyLimit, anchorSignature, items, usedAI, yesterdayTopicSummary, selectionMode, prioritiesSignature
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    dayKey = try container.decode(String.self, forKey: .dayKey)
    sourceId = try container.decode(UUID.self, forKey: .sourceId)
    dailyLimit = try container.decode(Int.self, forKey: .dailyLimit)
    anchorSignature = try container.decode(String.self, forKey: .anchorSignature)
    items = try container.decode([PlannedWordbookItem].self, forKey: .items)
    usedAI = try container.decodeIfPresent(Bool.self, forKey: .usedAI) ?? false
    yesterdayTopicSummary = try container.decodeIfPresent(String.self, forKey: .yesterdayTopicSummary)
    selectionMode = try container.decodeIfPresent(WordbookSelectionMode.self, forKey: .selectionMode) ?? .contextWithAI
    prioritiesSignature = try container.decodeIfPresent(String.self, forKey: .prioritiesSignature)
      ?? WordSelectionPriority.signature(for: WordSelectionPriority.defaultOrder)
  }

  public func encode(to encoder: Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(dayKey, forKey: .dayKey)
    try container.encode(sourceId, forKey: .sourceId)
    try container.encode(dailyLimit, forKey: .dailyLimit)
    try container.encode(anchorSignature, forKey: .anchorSignature)
    try container.encode(items, forKey: .items)
    try container.encode(usedAI, forKey: .usedAI)
    try container.encodeIfPresent(yesterdayTopicSummary, forKey: .yesterdayTopicSummary)
    try container.encode(selectionMode, forKey: .selectionMode)
    try container.encode(prioritiesSignature, forKey: .prioritiesSignature)
  }
}

/// 一次词书生成的产物：词条清单以及是否使用了 AI 精排。
nonisolated public struct DailyWordbookGenerationResult: Sendable {
  public let items: [PlannedWordbookItem]
  public let usedAI: Bool
  public let yesterdayTopicSummary: String?

  public init(items: [PlannedWordbookItem], usedAI: Bool, yesterdayTopicSummary: String? = nil) {
    self.items = items
    self.usedAI = usedAI
    self.yesterdayTopicSummary = yesterdayTopicSummary
  }
}

/// 语义近邻检索协议（默认使用 macOS 原生离线 `NLEmbedding`，单元测试可注入确定性实现）。
nonisolated public protocol WordSemanticNeighborProvider: Sendable {
  func neighbors(for normalizedWord: String, maxCount: Int) -> [(word: String, distance: Double)]
}

/// 基于 Apple `NaturalLanguage` 框架的离线英文词向量近邻检索。
nonisolated public struct AppleNLEmbeddingNeighborProvider: WordSemanticNeighborProvider {
  public init() {}

  public func neighbors(for normalizedWord: String, maxCount: Int) -> [(word: String, distance: Double)] {
    guard maxCount > 0, let embedding = NLEmbedding.wordEmbedding(for: .english) else {
      return []
    }
    let rawNeighbors = embedding.neighbors(
      for: normalizedWord.lowercased(),
      maximumCount: maxCount,
      distanceType: .cosine
    )
    return rawNeighbors.map { ($0.0.lowercased(), $0.1) }
  }
}

/// 每日词书选词引擎：以昨日剪贴板捕获词与原句为锚点，按「昨句共现 → 同词族/词根 → 离线语义近邻 → 词书顺序补位」生成每日词书清单。
nonisolated public enum DailyWordbookPlanner {
  private static let highValueTags: Set<String> = [
    "OX3000", "CET4", "CET6", "IELTS", "TOEFL", "GRE", "KY", "COLLINS", "FREQ10K"
  ]

  private static let derivationalSuffixes: [String] = [
    "ization", "isation", "ational", "fulness", "ousness", "iveness",
    "ication", "ability", "ibility", "ically",
    "ation", "ition", "ment", "ness", "able", "ible", "ious", "eous",
    "ally", "ance", "ence", "ancy", "ency", "ship", "hood", "less",
    "ward", "wise", "ized", "ised", "izing", "ising", "ying",
    "ing", "ied", "ies", "ion", "ity", "ive", "ous", "ful", "ize", "ise",
    "ist", "ism", "ant", "ent", "ary", "ory", "ate", "ify",
    "ed", "er", "or", "ly", "al", "ic", "es", "s"
  ]

  public static func dayKey(for date: Date, calendar: Calendar = .current) -> String {
    let comps = calendar.dateComponents([.year, .month, .day], from: date)
    let y = comps.year ?? 1970
    let m = comps.month ?? 1
    let d = comps.day ?? 1
    return String(format: "%04d-%02d-%02d", y, m, d)
  }

  public static func anchorSignature(for anchors: [WordbookAnchor]) -> String {
    anchors
      .map(\.normalizedWord)
      .sorted()
      .joined(separator: ",")
  }

  public static func buildDailyPlan(
    candidates: [LexiconEntry],
    sourceName: String,
    anchors: [WordbookAnchor],
    excludingNormalizedWords: Set<String>,
    dailyLimit: Int,
    priorities: [WordSelectionPriority] = WordSelectionPriority.defaultOrder,
    semanticProvider: (any WordSemanticNeighborProvider)? = AppleNLEmbeddingNeighborProvider()
  ) -> [PlannedWordbookItem] {
    guard dailyLimit > 0, !candidates.isEmpty else { return [] }

    // 1. 过滤已学词并按词书原序去重
    var seenKeys = Set<String>()
    var unlearned: [LexiconEntry] = []
    unlearned.reserveCapacity(candidates.count)
    for entry in candidates {
      let key = entry.normalizedWord.lowercased()
      guard !key.isEmpty, !excludingNormalizedWords.contains(key), seenKeys.insert(key).inserted else {
        continue
      }
      unlearned.append(entry)
    }
    guard !unlearned.isEmpty else { return [] }

    let targetCount = min(dailyLimit, unlearned.count)
    var unlearnedByWord: [String: LexiconEntry] = [:]
    var unlearnedByLemma: [String: LexiconEntry] = [:]
    unlearnedByWord.reserveCapacity(unlearned.count)
    for entry in unlearned {
      let key = entry.normalizedWord.lowercased()
      unlearnedByWord[key] = entry
      if let lemma = entry.lemma?.lowercased(), !lemma.isEmpty, unlearnedByLemma[lemma] == nil {
        unlearnedByLemma[lemma] = entry
      }
    }

    var pickedKeys = Set<String>()
    var result: [PlannedWordbookItem] = []
    result.reserveCapacity(targetCount)

    func tryPick(_ entry: LexiconEntry, reason: WordbookPickReason, copiedSentence: String? = nil) -> Bool {
      guard result.count < targetCount else { return false }
      let key = entry.normalizedWord.lowercased()
      guard pickedKeys.insert(key).inserted else { return false }
      result.append(PlannedWordbookItem(entry: entry, sourceName: sourceName, reason: reason, copiedSentence: copiedSentence))
      return true
    }

    let anchorSet = Set(anchors.map(\.normalizedWord))
    let normalizedPriorities = WordSelectionPriority.normalized(priorities)
    let isDefaultOrder = normalizedPriorities == WordSelectionPriority.defaultOrder

    func pickSentenceCooccurrence(using orderedAnchors: [WordbookAnchor], limit: Int) {
      guard !orderedAnchors.isEmpty, result.count < limit else { return }
      for anchor in orderedAnchors {
        guard result.count < limit else { break }
        for sentence in anchor.contextSentences {
          let tokens = extractEnglishTokens(from: sentence)
          for token in tokens {
            guard token != anchor.normalizedWord, !anchorSet.contains(token) else { continue }
            if let matched = unlearnedByWord[token] ?? unlearnedByLemma[token] {
              _ = tryPick(matched, reason: .sentenceCooccurrence(anchorWord: anchor.displayWord), copiedSentence: sentence)
              if result.count >= limit { break }
            } else {
              for fallback in simpleInflectionCandidates(for: token) {
                if let matched = unlearnedByWord[fallback] ?? unlearnedByLemma[fallback] {
                  _ = tryPick(matched, reason: .sentenceCooccurrence(anchorWord: anchor.displayWord), copiedSentence: sentence)
                  break
                }
              }
              if result.count >= limit { break }
            }
          }
          if result.count >= limit { break }
        }
      }
    }

    func pickWordFamilyAndSemantic(using orderedAnchors: [WordbookAnchor], limit: Int) {
      guard !orderedAnchors.isEmpty, result.count < limit else { return }
      let anchorStems: [(anchor: WordbookAnchor, stem: String)] = orderedAnchors.compactMap { anchor in
        let stem = extractStem(anchor.normalizedWord)
        return stem.count >= 4 ? (anchor, stem) : nil
      }
      if !anchorStems.isEmpty {
        var familyBuckets: [[(LexiconEntry, String)]] = Array(repeating: [], count: anchorStems.count)
        for entry in unlearned {
          let key = entry.normalizedWord.lowercased()
          guard !pickedKeys.contains(key) else { continue }
          let entryStem = extractStem(key)
          for (idx, item) in anchorStems.enumerated() {
            if isSameWordFamily(
              wordA: key,
              stemA: entryStem,
              wordB: item.anchor.normalizedWord,
              stemB: item.stem
            ) {
              familyBuckets[idx].append((entry, item.anchor.displayWord))
              break
            }
          }
        }
        var cursor = 0
        var progressed = true
        while result.count < limit && progressed {
          progressed = false
          for bucketIndex in familyBuckets.indices {
            if cursor < familyBuckets[bucketIndex].count {
              let (entry, anchorDisplay) = familyBuckets[bucketIndex][cursor]
              _ = tryPick(entry, reason: .wordFamily(anchorWord: anchorDisplay))
              progressed = true
              if result.count >= limit { break }
            }
          }
          cursor += 1
        }
      }

      if result.count < limit, let semanticProvider {
        let maxDistance = 1.05
        let maxNeighborsPerAnchor = 160
        var semanticBuckets: [[(entry: LexiconEntry, anchorDisplay: String, distance: Double)]] = []
        semanticBuckets.reserveCapacity(orderedAnchors.count)
        for anchor in orderedAnchors.prefix(30) {
          let neighbors = semanticProvider.neighbors(for: anchor.normalizedWord, maxCount: maxNeighborsPerAnchor)
          var bucket: [(entry: LexiconEntry, anchorDisplay: String, distance: Double)] = []
          for (neighborWord, distance) in neighbors {
            guard distance <= maxDistance else { continue }
            if let matched = unlearnedByWord[neighborWord] ?? unlearnedByLemma[neighborWord],
               !pickedKeys.contains(matched.normalizedWord.lowercased()) {
              bucket.append((matched, anchor.displayWord, distance))
            }
          }
          if !bucket.isEmpty {
            bucket.sort { $0.distance < $1.distance }
            semanticBuckets.append(bucket)
          }
        }
        var cursor = 0
        var progressed = true
        while result.count < limit && progressed {
          progressed = false
          for bucket in semanticBuckets {
            if cursor < bucket.count {
              let item = bucket[cursor]
              _ = tryPick(item.entry, reason: .semanticRelated(anchorWord: item.anchorDisplay))
              progressed = true
              if result.count >= limit { break }
            }
          }
          cursor += 1
        }
      }
    }

    func pickByWordFrequencyImportance(limit: Int) {
      guard result.count < limit else { return }
      // 预先算分：原写法在排序比较器里对每个 tag 反复 uppercased + reduce，
      // 大词库下会产生 O(N log N × tags) 次临时字符串分配。
      let ranked = unlearned.enumerated()
        .map { (entry: $0.element, offset: $0.offset,
                 score: $0.element.tags.reduce(0) { $0 + (Self.highValueTags.contains($1.uppercased()) ? 2 : 1) }) }
        .sorted { lhs, rhs in
          if lhs.score != rhs.score { return lhs.score > rhs.score }
          return lhs.offset < rhs.offset
        }
      for item in ranked {
        guard result.count < limit else { break }
        _ = tryPick(item.entry, reason: .sequentialFill)
      }
    }

    if isDefaultOrder {
      pickSentenceCooccurrence(using: anchors, limit: targetCount)
      pickWordFamilyAndSemantic(using: anchors, limit: targetCount)
    } else {
      let freqOrderedAnchors = anchors.sorted { $0.captureCount > $1.captureCount }
      for (index, criterion) in normalizedPriorities.enumerated() {
        guard result.count < targetCount else { break }
        let stepLimit: Int = index == 0 ? max(1, Int(ceil(Double(targetCount) * 0.6))) : targetCount
        switch criterion {
        case .readingRelevance:
          pickSentenceCooccurrence(using: freqOrderedAnchors, limit: stepLimit)
          pickWordFamilyAndSemantic(using: freqOrderedAnchors, limit: stepLimit)
        case .recentCaptureTime:
          pickSentenceCooccurrence(using: anchors, limit: stepLimit)
          pickWordFamilyAndSemantic(using: Array(anchors.prefix(12)), limit: stepLimit)
        case .wordFrequency:
          pickByWordFrequencyImportance(limit: stepLimit)
        case .aiRanking:
          break
        }
      }
    }

    if result.count < targetCount {
      for entry in unlearned {
        guard result.count < targetCount else { break }
        _ = tryPick(entry, reason: .sequentialFill)
      }
    }

    return result
  }

  /// AI 精排前的本地召回规模：按日目标的 3 倍召回，控制在 80~120 词以节省 Token。
  public static let aiRecallCandidateCount = 120

  public static func recallCandidates(
    candidates: [LexiconEntry],
    sourceName: String,
    anchors: [WordbookAnchor],
    excludingNormalizedWords: Set<String>,
    targetCount: Int,
    priorities: [WordSelectionPriority] = WordSelectionPriority.defaultOrder,
    semanticProvider: (any WordSemanticNeighborProvider)? = AppleNLEmbeddingNeighborProvider()
  ) -> [PlannedWordbookItem] {
    let recallCount = max(min(max(targetCount * 3, 80), aiRecallCandidateCount), targetCount)
    return buildDailyPlan(
      candidates: candidates,
      sourceName: sourceName,
      anchors: anchors,
      excludingNormalizedWords: excludingNormalizedWords,
      dailyLimit: recallCount,
      priorities: priorities,
      semanticProvider: semanticProvider
    )
  }

  /// 将 AI 精排结果映射回现有词书计划结构：严格过滤候选词之外的词、去重、补位，
  /// 并把 reasonType 映射为复习卡片现有的理由徽章。
  public static func applyAIPlan(
    _ plan: DailyWordbookAIPlan,
    to recalled: [PlannedWordbookItem],
    targetCount: Int,
    sourceName: String,
    anchors: [WordbookAnchor] = []
  ) -> [PlannedWordbookItem] {
    guard targetCount > 0, !recalled.isEmpty, !plan.selectedWords.isEmpty else { return [] }

    var itemsByWord: [String: PlannedWordbookItem] = [:]
    var itemsByLemma: [String: PlannedWordbookItem] = [:]
    for item in recalled {
      let key = item.entry.normalizedWord.lowercased()
      itemsByWord[key] = item
      if let lemma = item.entry.lemma?.lowercased(), !lemma.isEmpty, itemsByLemma[lemma] == nil {
        itemsByLemma[lemma] = item
      }
    }

    var result: [PlannedWordbookItem] = []
    var pickedKeys = Set<String>()
    let copiedSentences = Set(anchors.flatMap(\.contextSentences))

    for pick in plan.selectedWords {
      guard result.count < targetCount else { break }
      let key = pick.word.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
      guard !key.isEmpty, let matched = itemsByWord[key] ?? itemsByLemma[key],
            pickedKeys.insert(matched.entry.normalizedWord.lowercased()).inserted else { continue }

      let anchor = pick.anchorWord?.trimmingCharacters(in: .whitespacesAndNewlines)
      let reason: WordbookPickReason
      switch pick.resolvedReason {
      case .cooccurrence:
        reason = .sentenceCooccurrence(anchorWord: anchor ?? NSLocalizedString("昨日原句", comment: ""))
      case .wordFamily:
        reason = .wordFamily(anchorWord: anchor ?? NSLocalizedString("昨日词", comment: ""))
      case .topicRelated:
        reason = .semanticRelated(anchorWord: anchor ?? NSLocalizedString("昨日主题", comment: ""))
      case .highValue:
        reason = .sequentialFill
      }

      let example = pick.personalizedExample?.trimmingCharacters(in: .whitespacesAndNewlines)
      let quotedSentence = pick.matchedContextSentence?.trimmingCharacters(in: .whitespacesAndNewlines)
      let verifiedQuote = quotedSentence.flatMap { copiedSentences.contains($0) ? $0 : nil }
      let trimmedReason = pick.reasonText?.trimmingCharacters(in: .whitespacesAndNewlines)
      result.append(PlannedWordbookItem(
        entry: matched.entry, sourceName: sourceName, reason: reason,
        reasonText: trimmedReason?.isEmpty == false ? trimmedReason : nil,
        copiedSentence: matched.copiedSentence ?? verifiedQuote,
        personalizedExample: example?.isEmpty == false ? example : nil,
        hasOriginalEntry: matched.hasOriginalEntry
      ))
    }

    guard !result.isEmpty else { return [] }
    for item in recalled where result.count < targetCount {
      guard pickedKeys.insert(item.entry.normalizedWord.lowercased()).inserted else { continue }
      result.append(item)
    }

    return result
  }

  // MARK: - Helpers

  nonisolated static func extractEnglishTokens(from sentence: String) -> [String] {
    var tokens: [String] = []
    var current = ""
    for scalar in sentence.unicodeScalars {
      if (scalar.value >= 65 && scalar.value <= 90) || (scalar.value >= 97 && scalar.value <= 122) {
        current.unicodeScalars.append(scalar)
      } else if !current.isEmpty {
        if current.count >= 3 {
          tokens.append(current.lowercased())
        }
        current.removeAll(keepingCapacity: true)
      }
    }
    if current.count >= 3 {
      tokens.append(current.lowercased())
    }
    return tokens
  }

  nonisolated static func simpleInflectionCandidates(for token: String) -> [String] {
    var results: [String] = []
    if token.hasSuffix("ies") && token.count > 4 {
      results.append(String(token.dropLast(3)) + "y")
    }
    if token.hasSuffix("ied") && token.count > 4 {
      results.append(String(token.dropLast(3)) + "y")
    }
    if token.hasSuffix("ing") && token.count > 5 {
      let base = String(token.dropLast(3))
      results.append(base)
      results.append(base + "e")
    }
    if token.hasSuffix("ed") && token.count > 4 {
      let base = String(token.dropLast(2))
      results.append(base)
      results.append(base + "e")
    }
    if token.hasSuffix("es") && token.count > 4 {
      results.append(String(token.dropLast(2)))
    }
    if token.hasSuffix("s") && token.count > 3 {
      results.append(String(token.dropLast(1)))
    }
    return results
  }

  nonisolated static func extractStem(_ word: String) -> String {
    let lower = word.lowercased()
    for suffix in derivationalSuffixes {
      if lower.hasSuffix(suffix) {
        let candidate = String(lower.dropLast(suffix.count))
        if candidate.count >= 4 {
          return candidate
        }
      }
    }
    return lower
  }

  nonisolated static func isSameWordFamily(
    wordA: String,
    stemA: String,
    wordB: String,
    stemB: String
  ) -> Bool {
    guard wordA != wordB else { return false }
    if stemA.count >= 4 && stemA == stemB {
      return true
    }
    let minLen = min(wordA.count, wordB.count)
    guard minLen >= 5 else { return false }
    let commonPrefix = sharedPrefixLength(wordA, wordB)
    return commonPrefix >= 5 && Double(commonPrefix) / Double(minLen) >= 0.72
  }

  nonisolated private static func sharedPrefixLength(_ a: String, _ b: String) -> Int {
    var count = 0
    for (ca, cb) in zip(a, b) {
      if ca == cb {
        count += 1
      } else {
        break
      }
    }
    return count
  }
}
