import Foundation
import NaturalLanguage

/// 可单测纯函数链：空白与长度边界 → 噪声/代码过滤 → 语言检测 → 清洗与分流 → NLTagger 词形还原与词性推断。
/// 不依赖任何窗口/原句上下文的前置判定结果，可在 Accessibility 探针之前完成。
nonisolated public enum CapturePreflightResult: Sendable, Equatable {
  case passed(cleaned: String)
  case skipped(CaptureSkipReason)
}

nonisolated public struct CaptureFilterPipeline: Sendable {
  public let config: CaptureFilterConfig

  public init(config: CaptureFilterConfig = CaptureFilterConfig()) {
    self.config = config
  }

  /// 纯文本、上下文无关的预检。调用方（CaptureCoordinator）可在 AX IPC 之前调用，
  /// 让明显的网址、代码、噪声复制不消耗 Accessibility 队列与超时。
  public func preflight(_ event: RawCaptureEvent) -> CapturePreflightResult {
    let cleaned = Self.collapseWhitespace(event.rawText)
    guard !cleaned.isEmpty else { return .skipped(.emptyOrTooShort) }

    let effectiveMax = (event.captureMode == .hotkeyAX || event.captureMode == .manualInput)
      ? max(config.maxLength, config.maxSentenceLength)
      : config.maxLength
    guard cleaned.count <= effectiveMax else { return .skipped(.tooLong) }

    // Preserve matching on both the original clipboard text and its normalized form.
    let raw = event.captureMode == .passiveClipboard
      ? event.rawText.trimmingCharacters(in: .whitespacesAndNewlines) : cleaned
    for pattern in config.customIgnoreRegexPatterns where !pattern.isEmpty {
      if let regex = RegexCache.shared.regex(for: pattern),
         regex.matches(in: cleaned) || (raw != cleaned && regex.matches(in: raw)) {
        return .skipped(.customRegexMatched)
      }
    }

    if event.captureMode == .passiveClipboard, isClipboardNoise(event.rawText, cleaned: cleaned) {
      return .skipped(.clipboardNoise)
    }

    if (config.filterURLsAndEmails && Self.isURLOrEmail(cleaned))
      || (config.filterFilePaths && Self.isFilePath(cleaned)) {
      return .skipped(.urlOrEmailOrPath)
    }

    if Self.isUUIDOrHex(cleaned) { return .skipped(.uuidOrHex) }
    if Self.isNumericOrPunctuationOnly(cleaned) { return .skipped(.numericOrPunctuation) }
    if config.filterCodeTokens && Self.hasCodeSyntaxMarkers(cleaned) { return .skipped(.codeToken) }

    return .passed(cleaned: cleaned)
  }

  public func process(_ event: RawCaptureEvent) -> CaptureFilterResult {
    let cleaned: String
    switch preflight(event) {
    case .skipped(let reason): return .skipped(reason)
    case .passed(let passedCleaned):
      cleaned = passedCleaned
    }

    // 剥离对话说话人前缀与列表编号/项目符号（如 `Alice: `、`2. Ravenfield`、`1) Foo`、`• Bar`），并清洗首尾标点（保留连字符和撇号）
    let speakerCleaned = Self.collapseWhitespace(Self.stripDialogueSpeakerPrefixes(from: event.rawText))
    let withoutListPrefix = Self.stripLeadingListPrefix(speakerCleaned.isEmpty ? cleaned : speakerCleaned)
    let surfaceForm = Self.trimEdgePunctuation(withoutListPrefix)
    guard surfaceForm.count >= 2 else {
      return .skipped(.emptyOrTooShort)
    }

    if config.filterCodeTokens && Self.looksLikeCodeToken(surfaceForm) {
      return .skipped(.codeToken)
    }

    // 单词/短语/整句分流
    let words = surfaceForm.split(whereSeparator: \.isWhitespace)
    let textKind: CaptureTextKind
    if words.count == 1 {
      textKind = .word
    } else if words.count <= 4 {
      textKind = .phrase
    } else {
      textKind = .sentence
    }

    switch config.intakeMode {
    case .smart:
      if textKind == .sentence && !config.allowWholeSentenceCapture {
        return .skipped(.wholeSentenceIgnored)
      }
    case .wordOnly:
      guard textKind == .word else {
        return .skipped(.intakeModeExcluded)
      }
    case .phraseOnly:
      guard textKind == .phrase else {
        return .skipped(.intakeModeExcluded)
      }
    case .sentenceOnly:
      guard textKind == .sentence else {
        return .skipped(.intakeModeExcluded)
      }
    }

    // 语言检测：结合 NLLanguageRecognizer 与 ASCII 英文字母占比，避免误杀英文单词
    guard Self.isValidEnglish(surfaceForm, kind: textKind) else {
      return .skipped(.nonEnglish)
    }

    let normalizedWord = surfaceForm.lowercased()

    // 整理原句语境
    var resolvedSentence = event.contextSentence.map { Self.collapseWhitespace($0) }
    var resolvedStatus = event.contextStatus
    if event.captureMode == .passiveClipboard, let original = event.contextSentence,
       let sentence = resolvedSentence, isClipboardNoise(original, cleaned: sentence) {
      resolvedSentence = nil
      resolvedStatus = .wordOnly
    }
    if let s = resolvedSentence, s.count > config.maxSentenceLength {
      resolvedSentence = Self.extractSentence(containing: surfaceForm, in: s, maxLength: config.maxSentenceLength)
    }
    if textKind == .sentence && (resolvedSentence == nil || resolvedSentence?.isEmpty == true) {
      resolvedSentence = speakerCleaned.isEmpty ? cleaned : speakerCleaned
      resolvedStatus = .fullSentence
    }

    // NLTagger 词形还原与词性推断
    let (lemma, pos): (String?, String?)
    if textKind == .word {
      let analysis = Self.analyzeWord(surfaceForm, in: resolvedSentence)
      lemma = analysis.lemma ?? LexiconMatcher.extractLemma(for: normalizedWord, in: resolvedSentence)
      pos = analysis.pos
    } else {
      lemma = nil
      pos = textKind == .phrase ? "phrase" : nil
    }

    return .accepted(FilteredCaptureCandidate(
      surfaceForm: surfaceForm,
      normalizedWord: normalizedWord,
      lemma: lemma,
      inferredPartOfSpeech: pos,
      textKind: textKind,
      contextSentence: resolvedSentence,
      contextStatus: resolvedStatus,
      captureMode: event.captureMode,
      sourceAppBundleId: event.sourceAppBundleId,
      sourceAppName: event.sourceAppName,
      sourceWindowTitle: event.sourceWindowTitle,
      capturedAt: event.capturedAt
    ))
  }

  // MARK: - Sentence Extraction (NLTokenizer)

  /// 以选中区间为中心使用 `NLTokenizer(unit: .sentence)` 提取包含目标词的完整原句（最大 400 字符）。
  public static func extractSentence(
    in fullText: String,
    selectionRange: Range<String.Index>,
    maxLength: Int = 400
  ) -> String? {
    guard !fullText.isEmpty,
          selectionRange.lowerBound >= fullText.startIndex,
          selectionRange.upperBound <= fullText.endIndex else {
      return nil
    }

    let tokenizer = NLTokenizer(unit: .sentence)
    tokenizer.string = fullText

    var matchedSentence: String?
    tokenizer.enumerateTokens(in: fullText.startIndex..<fullText.endIndex) { tokenRange, _ in
      if tokenRange.overlaps(selectionRange) || (tokenRange.lowerBound <= selectionRange.lowerBound && tokenRange.upperBound >= selectionRange.upperBound) {
        matchedSentence = String(fullText[tokenRange])
        return false
      }
      return true
    }

    let raw = matchedSentence ?? String(fullText[selectionRange])
    let cleaned = collapseWhitespace(raw)
    guard !cleaned.isEmpty else { return nil }
    if cleaned.count <= maxLength {
      return cleaned
    }
    return clampAroundSelection(sentence: cleaned, target: String(fullText[selectionRange]), maxLength: maxLength)
  }

  /// 处理 Accessibility 分段窗口偏移（P1-4）：将全局 `NSRange` 转换为窗口内局部区间并做边界校验，越界时自动回退到文本匹配。
  public static func extractSentence(
    inWindow windowText: String,
    windowOffset: Int,
    globalSelectionRange: NSRange?,
    selectedTextFallback: String,
    maxLength: Int = 400,
    allowTextSearch: Bool = true
  ) -> String? {
    let target = collapseWhitespace(selectedTextFallback)
    guard !windowText.isEmpty, !target.isEmpty else { return nil }

    if let range = globalSelectionRange, windowOffset >= 0, range.location >= windowOffset {
      let location = range.location - windowOffset
      let length = windowText.utf16.count
      if location <= length, range.length > 0, range.length <= length - location,
         let selection = Range(NSRange(location: location, length: range.length), in: windowText),
         collapseWhitespace(String(windowText[selection])).caseInsensitiveCompare(target) == .orderedSame {
        return extractSentence(in: windowText, selectionRange: selection, maxLength: maxLength)
      }
    }

    // A stale range can point at a different word. Search for the copied text at word boundaries.
    guard allowTextSearch else { return nil }
    let text = collapseWhitespace(windowText)
    let escapedTarget = NSRegularExpression.escapedPattern(for: target)
    let pattern = #"(?<![\p{L}\p{N}_])"# + escapedTarget + #"(?![\p{L}\p{N}_])"#
    guard let regex = RegexCache.shared.regex(for: pattern, options: [.caseInsensitive]),
          let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
          let matchRange = Range(match.range, in: text) else { return nil }
    return extractSentence(in: text, selectionRange: matchRange, maxLength: maxLength)
  }

  /// 在文本中查找目标词并提取其所在完整原句。
  public static func extractSentence(
    containing target: String,
    in fullText: String,
    maxLength: Int = 400
  ) -> String? {
    let trimmedTarget = target.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmedTarget.isEmpty, !fullText.isEmpty else { return nil }
    guard let range = fullText.range(of: trimmedTarget, options: [.caseInsensitive]) else {
      return nil
    }
    return extractSentence(in: fullText, selectionRange: range, maxLength: maxLength)
  }

  private static func clampAroundSelection(sentence: String, target: String, maxLength: Int) -> String {
    guard sentence.count > maxLength else { return sentence }
    guard let range = sentence.range(of: target, options: [.caseInsensitive]) else {
      return String(sentence.prefix(maxLength)).trimmingCharacters(in: .whitespaces)
    }

    let targetOffset = sentence.distance(from: sentence.startIndex, to: range.lowerBound)
    let targetLen = sentence.distance(from: range.lowerBound, to: range.upperBound)
    let halfWindow = max(0, (maxLength - targetLen) / 2)
    let startOffset = max(0, targetOffset - halfWindow)
    let endOffset = min(sentence.count, startOffset + maxLength)

    let startIdx = sentence.index(sentence.startIndex, offsetBy: startOffset)
    let endIdx = sentence.index(sentence.startIndex, offsetBy: endOffset)
    var snippet = String(sentence[startIdx..<endIdx]).trimmingCharacters(in: .whitespaces)
    if startOffset > 0 { snippet = "…" + snippet }
    if endOffset < sentence.count { snippet += "…" }
    return snippet
  }

  // MARK: - NLP Analysis

  private static func analyzeWord(_ word: String, in sentence: String?) -> (lemma: String?, pos: String?) {
    let normalized = word.lowercased()
    let text = sentence ?? word
    let tagger = NLTagger(tagSchemes: [.lemma, .lexicalClass])
    tagger.string = text
    tagger.setLanguage(.english, range: text.startIndex..<text.endIndex)

    var foundLemma: String?
    var foundPOS: String?

    tagger.enumerateTags(
      in: text.startIndex..<text.endIndex,
      unit: .word,
      scheme: .lemma,
      options: [.omitWhitespace, .omitPunctuation]
    ) { tag, tokenRange in
      if String(text[tokenRange]).lowercased() == normalized {
        if let raw = tag?.rawValue, !raw.isEmpty {
          foundLemma = raw.lowercased()
        }
        let (posTag, _) = tagger.tag(at: tokenRange.lowerBound, unit: .word, scheme: .lexicalClass)
        if let posTag {
          foundPOS = mapLexicalClass(posTag)
        }
        return false
      }
      return true
    }

    return (foundLemma, foundPOS)
  }

  private static func mapLexicalClass(_ tag: NLTag) -> String? {
    switch tag {
    case .noun: return "n."
    case .verb: return "v."
    case .adjective: return "adj."
    case .adverb: return "adv."
    case .pronoun: return "pron."
    case .preposition: return "prep."
    case .conjunction: return "conj."
    case .interjection: return "int."
    default: return nil
    }
  }

  // MARK: - Heuristic Filters

  public static func collapseWhitespace(_ text: String) -> String {
    text
      .components(separatedBy: .whitespacesAndNewlines)
      .filter { !$0.isEmpty }
      .joined(separator: " ")
  }

  /// 常见英文功能词/停用词表（用于短语/长句自动提取实词时过滤无学习价值的虚词）。
  private static let englishStopwords: Set<String> = [
    "a", "an", "the", "and", "or", "but", "nor", "so", "yet",
    "of", "to", "in", "on", "at", "for", "with", "by", "from", "as", "into", "onto", "upon",
    "over", "under", "about", "above", "below", "between", "among", "through", "during",
    "before", "after", "without", "within", "along", "across", "behind", "beyond", "near",
    "is", "am", "are", "was", "were", "be", "been", "being",
    "have", "has", "had", "do", "does", "did",
    "will", "would", "shall", "should", "can", "could", "may", "might", "must",
    "i", "me", "my", "mine", "myself",
    "you", "your", "yours", "yourself", "yourselves",
    "he", "him", "his", "himself",
    "she", "her", "hers", "herself",
    "it", "its", "itself",
    "we", "us", "our", "ours", "ourselves",
    "they", "them", "their", "theirs", "themselves",
    "this", "that", "these", "those",
    "who", "whom", "whose", "which", "what", "where", "when", "why", "how",
    "if", "then", "than", "else", "while", "until", "unless", "because", "although", "though",
    "not", "no", "yes", "very", "just", "also", "only", "too", "here", "there",
    "all", "any", "both", "each", "either", "neither", "few", "more", "most", "other",
    "some", "such", "own", "same", "up", "down", "out", "off", "again", "once"
  ]

  /// 从英文短语或句子中提取去重后的独立英文单词（保留首次出现顺序，过滤纯数字与单字母）。
  public static func extractUniqueEnglishWords(from text: String) -> [String] {
    let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ'-")
    let rawTokens = text.components(separatedBy: allowed.inverted)
    var seen = Set<String>()
    var results: [String] = []

    for raw in rawTokens {
      let trimmed = raw.trimmingCharacters(in: CharacterSet(charactersIn: "'-"))
      guard trimmed.count >= 2 else { continue }
      let letterCount = trimmed.unicodeScalars.filter {
        ($0.value >= 65 && $0.value <= 90) || ($0.value >= 97 && $0.value <= 122)
      }.count
      guard letterCount >= 2 else { continue }
      let key = trimmed.lowercased()
      if seen.insert(key).inserted {
        results.append(trimmed)
      }
    }
    return results
  }

  /// 剥离对话中的说话人前缀（如 `Alice: `、`User: `、`Speaker 1: `、`A: `），避免将说话人标签提取为生词。
  public static func stripDialogueSpeakerPrefixes(from text: String) -> String {
    let lines = text.components(separatedBy: .newlines)
    let regex = Self.dialogueSpeakerPrefixRegex

    let cleanedLines = lines.map { line -> String in
      let trimmed = line.trimmingCharacters(in: .whitespaces)
      guard !trimmed.isEmpty, let regex else { return trimmed }
      let range = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)
      return regex.stringByReplacingMatches(in: trimmed, options: [], range: range, withTemplate: "")
    }.filter { !$0.isEmpty }

    return cleanedLines.joined(separator: " ")
  }

  /// 从英文对话或段落中直接提取去重后的实词候选（保留每个词所在的具体原句，而非整段对话）。
  public static func extractDialogueWords(
    from text: String,
    filterCodeTokens: Bool = true
  ) -> [FilteredCaptureCandidate] {
    let normalizedDialogue = collapseWhitespace(stripDialogueSpeakerPrefixes(from: text))
    guard !normalizedDialogue.isEmpty else { return [] }
    let synthetic = FilteredCaptureCandidate(
      surfaceForm: normalizedDialogue,
      normalizedWord: normalizedDialogue.lowercased(),
      lemma: nil,
      inferredPartOfSpeech: nil,
      textKind: .sentence,
      contextSentence: normalizedDialogue,
      contextStatus: .fullSentence,
      captureMode: .manualInput,
      sourceAppBundleId: nil,
      sourceAppName: nil,
      sourceWindowTitle: nil,
      capturedAt: .now
    )
    return extractVocabularyCandidates(from: synthetic, filterCodeTokens: filterCodeTokens)
  }

  /// 提取去重后的实词词形列表（自动过滤 `or`、`and`、`the` 等功能词与停用词，适用于 UI 短语拆解与选词提取）。
  public static func extractContentEnglishWords(
    from text: String,
    contextSentence: String? = nil,
    filterCodeTokens: Bool = true
  ) -> [String] {
    let cleaned = collapseWhitespace(stripLeadingListPrefix(stripDialogueSpeakerPrefixes(from: text)))
    guard !cleaned.isEmpty else { return [] }
    let synthetic = FilteredCaptureCandidate(
      surfaceForm: cleaned,
      normalizedWord: cleaned.lowercased(),
      lemma: nil,
      inferredPartOfSpeech: "phrase",
      textKind: .phrase,
      contextSentence: contextSentence ?? cleaned,
      contextStatus: .fullSentence,
      captureMode: .manualInput,
      sourceAppBundleId: nil,
      sourceAppName: nil,
      sourceWindowTitle: nil,
      capturedAt: .now
    )
    return extractVocabularyCandidates(from: synthetic, filterCodeTokens: filterCodeTokens).map(\.surfaceForm)
  }

  /// 从短语或长句中自动识别并提取有学习价值的英文实词（过滤停用词、虚词与代码标识符，并结合原句做词形还原、词性推断与单句切分）。
  public static func extractVocabularyCandidates(
    from candidate: FilteredCaptureCandidate,
    filterCodeTokens: Bool = true
  ) -> [FilteredCaptureCandidate] {
    let sourceText = collapseWhitespace(stripDialogueSpeakerPrefixes(from: candidate.surfaceForm))
    let rawResolvedSentence = candidate.contextSentence?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
      ? collapseWhitespace(stripDialogueSpeakerPrefixes(from: candidate.contextSentence!))
      : sourceText
    let resolvedSentence: String? = rawResolvedSentence.isEmpty ? nil : rawResolvedSentence

    let rawTokens = extractUniqueEnglishWords(from: sourceText)
    guard !rawTokens.isEmpty else { return [] }

    // 一次性对整句运行 NLTagger，获取每个词在语境中的词形还原（lemma）与词性
    let analysisText = resolvedSentence ?? sourceText
    let tagger = NLTagger(tagSchemes: [.lemma, .lexicalClass])
    tagger.string = analysisText
    tagger.setLanguage(.english, range: analysisText.startIndex..<analysisText.endIndex)

    var nlpBySurface: [String: (lemma: String?, posTag: NLTag?)] = [:]
    tagger.enumerateTags(
      in: analysisText.startIndex..<analysisText.endIndex,
      unit: .word,
      scheme: .lemma,
      options: [.omitWhitespace, .omitPunctuation]
    ) { lemmaTag, tokenRange in
      let token = String(analysisText[tokenRange]).lowercased()
      if nlpBySurface[token] == nil {
        let (posTag, _) = tagger.tag(at: tokenRange.lowerBound, unit: .word, scheme: .lexicalClass)
        let rawLemma = lemmaTag?.rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let lemma: String?
        if let rawLemma, !rawLemma.isEmpty {
          lemma = rawLemma.lowercased()
        } else {
          lemma = nil
        }
        nlpBySurface[token] = (lemma, posTag)
      }
      return true
    }

    var seenKeys = Set<String>()
    var results: [FilteredCaptureCandidate] = []

    for token in rawTokens {
      let lowered = token.lowercased()
      if englishStopwords.contains(lowered) {
        continue
      }
      if filterCodeTokens && looksLikeCodeToken(token) {
        continue
      }

      let nlp = nlpBySurface[lowered]
      if let posTag = nlp?.posTag, Self.functionWordTags.contains(posTag) {
        continue
      }

      let lemma = nlp?.lemma ?? LexiconMatcher.extractLemma(for: lowered, in: resolvedSentence)
      if let lemma, englishStopwords.contains(lemma.lowercased()) {
        continue
      }

      let dedupKey = (lemma ?? lowered).lowercased()
      guard seenKeys.insert(dedupKey).inserted else { continue }

      let pos = nlp?.posTag.flatMap(mapLexicalClass)
      let wordSentence = Self.extractSentence(containing: token, in: analysisText) ?? resolvedSentence

      results.append(FilteredCaptureCandidate(
        surfaceForm: token,
        normalizedWord: lowered,
        lemma: lemma,
        inferredPartOfSpeech: pos,
        textKind: .word,
        contextSentence: wordSentence,
        contextStatus: .fullSentence,
        captureMode: candidate.captureMode,
        sourceAppBundleId: candidate.sourceAppBundleId,
        sourceAppName: candidate.sourceAppName,
        sourceWindowTitle: candidate.sourceWindowTitle,
        capturedAt: candidate.capturedAt
      ))
    }

    return results
  }

  private static func stripLeadingListPrefix(_ text: String) -> String {
    guard let regex = Self.leadingListPrefixRegex else { return text }
    let range = NSRange(text.startIndex..<text.endIndex, in: text)
    return regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: "")
  }

  private static func trimEdgePunctuation(_ text: String) -> String {
    let keep = CharacterSet(charactersIn: "-'")
    let trimSet = CharacterSet.punctuationCharacters.subtracting(keep).union(.whitespacesAndNewlines)
    return text.trimmingCharacters(in: trimSet)
  }

  private static func isURLOrEmail(_ text: String) -> Bool {
    let tokens = text.split(whereSeparator: \.isWhitespace).map(String.init)
    guard !tokens.isEmpty else { return false }
    if tokens.count == 1 {
      return isSingleURLOrEmail(tokens[0])
    }
    let trimmedText = text.trimmingCharacters(in: CharacterSet(charactersIn: "\"'`,;()[]<>"))
    let loweredText = trimmedText.lowercased()
    if loweredText.hasPrefix("http://")
        || loweredText.hasPrefix("https://")
        || loweredText.hasPrefix("ftp://")
        || loweredText.hasPrefix("www.") {
      return true
    }
    if tokens.count <= 6, tokens.contains(where: { isSingleURLOrEmail($0) }) {
      return true
    }
    return false
  }

  private static func isFilePath(_ text: String) -> Bool {
    let tokens = text.split(whereSeparator: \.isWhitespace).map(String.init)
    guard !tokens.isEmpty else { return false }
    if tokens.count == 1 {
      return isSingleFilePath(tokens[0])
    }
    let trimmedText = text.trimmingCharacters(in: CharacterSet(charactersIn: "\"'`,;()[]<>"))
    let loweredText = trimmedText.lowercased()
    if loweredText.hasPrefix("file://")
        || trimmedText.hasPrefix("/")
        || trimmedText.hasPrefix("~/")
        || trimmedText.hasPrefix("./")
        || trimmedText.hasPrefix("../")
        || Self.windowsDrivePathRegex?.matches(in: trimmedText) == true {
      return true
    }
    if tokens.count <= 6, tokens.contains(where: { isSingleFilePath($0) }) {
      return true
    }
    return false
  }

  private static func isSingleURLOrEmail(_ rawToken: String) -> Bool {
    let wrapperSet = CharacterSet(charactersIn: "\"'`,;()[]<>?!:")
    var token = rawToken.trimmingCharacters(in: wrapperSet)
    while token.hasSuffix(".") && !token.hasSuffix("..") {
      token.removeLast()
    }
    guard !token.isEmpty else { return false }

    let lowered = token.lowercased()
    if lowered.hasPrefix("http://")
        || lowered.hasPrefix("https://")
        || lowered.hasPrefix("ftp://")
        || lowered.hasPrefix("www.")
        || (lowered.contains("://") && !lowered.hasPrefix("file://")) {
      return true
    }
    if token.contains("@") && !token.contains(" ") {
      if Self.emailRegex?.matches(in: token) == true {
        return true
      }
    }
    return false
  }

  private static func isSingleFilePath(_ rawToken: String) -> Bool {
    let wrapperSet = CharacterSet(charactersIn: "\"'`,;()[]<>?!:")
    var token = rawToken.trimmingCharacters(in: wrapperSet)
    while token.hasSuffix(".") && !token.hasSuffix("..") {
      token.removeLast()
    }
    guard !token.isEmpty else { return false }

    let lowered = token.lowercased()
    if lowered.hasPrefix("file://")
        || token.hasPrefix("/")
        || token.hasPrefix("~/")
        || token.hasPrefix("./")
        || token.hasPrefix("../")
        || token.contains(":\\") {
      return true
    }
    let slashCount = token.filter { $0 == "/" }.count
    if slashCount >= 2 {
      return true
    }
    if slashCount == 1 {
      let parts = token.split(separator: "/", omittingEmptySubsequences: false)
      guard parts.count == 2 else { return true }
      let left = String(parts[0])
      let right = String(parts[1])
      if left.isEmpty || right.isEmpty {
        return true
      }
      let pathMarkers = CharacterSet(charactersIn: "._?#&=%~")
      if token.rangeOfCharacter(from: pathMarkers) != nil {
        return true
      }
      let wordChars = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ-'")
      let isNaturalSlashPair = left.unicodeScalars.allSatisfy { wordChars.contains($0) }
        && right.unicodeScalars.allSatisfy { wordChars.contains($0) }
      return !isNaturalSlashPair
    }
    return false
  }

  private static func isUUIDOrHex(_ text: String) -> Bool {
    Self.uuidRegex?.matches(in: text) == true || Self.hexRegex?.matches(in: text) == true
  }

  private static func isNumericOrPunctuationOnly(_ text: String) -> Bool {
    !text.unicodeScalars.contains { CharacterSet.letters.contains($0) }
  }

  // 固定规则只编译一次：热路径上此前每次调用都重新编译这些正则。
  private static let dialogueSpeakerPrefixRegex = RegexCache.shared.regex(
    for: #"^(?:[-•·*]\s*)?(?:[A-Z][A-Za-z0-9_-]{0,18}|[A-Za-z]{1,12}\s+\d{1,2})\s*:\s+"#
  )
  private static let leadingListPrefixRegex = RegexCache.shared.regex(
    for: #"^(?:(?:\d{1,3}[.)]|[-•·▪▫◦*])\s+)+(?=[A-Za-z])"#
  )
  private static let emailRegex = RegexCache.shared.regex(
    for: #"^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$"#
  )
  private static let uuidRegex = RegexCache.shared.regex(
    for: #"^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$"#
  )
  private static let hexRegex = RegexCache.shared.regex(for: #"^(0x)?[0-9a-fA-F]{8,}$"#)
  private static let compactSemicolonRegex = RegexCache.shared.regex(for: #";\S"#)
  private static let windowsDrivePathRegex = RegexCache.shared.regex(for: #"^[A-Za-z]:\\"#)

  private static let ignoredAbbreviations: Set<String> = ["e.g.", "i.e.", "u.s.", "u.k.", "etc."]
  private static let functionWordTags: Set<NLTag> = [
    .pronoun, .preposition, .conjunction, .determiner, .particle, .interjection
  ]

  private static let authenticationPrompt = try? NSRegularExpression(
    pattern: #"^(?:\[sudo\]\s+)?(?:password(?: for [^:]+)?\s*:|enter (?:your |the )?(?:current |new )?(?:password|passphrase)(?:\s*:|[.!]?$))"#,
    options: .caseInsensitive
  )

  private static let authenticationFailure = try? NSRegularExpression(
    pattern: #"^(?:sorry, try again\.?|(?:authentication|permission) denied \(publickey(?:,password)?\)\.?)$"#,
    options: .caseInsensitive
  )

  private static let clipboardNoisePatterns = [
    // 命令行必须从已知可执行文件和子命令开始，保留正文中出现的工具名。
    #"^(?:(?:\$|%)\s+)?(?:(?:python[23]?(?:\.\d+)?\s+-m\s+)?pip[23]?|uv\s+pip|npm|pnpm|yarn|brew|cargo)\s+(?:install|uninstall|add|remove|upgrade)(?:\s|$)"#,
    #"^(?:(?:\$|%)\s+)?(?:npx|npm\s+exec|pnpm\s+dlx|yarn\s+dlx)\s+(?:(?:--[a-z][\w-]*|-y)\s+)*[@a-z0-9][\w./@-]*(?=\s|$)"#,
    #"(?i)^(?:(?:TypeError|NetworkError|Error):\s*)?(?:failed to fetch|connection refused|permission denied|command not found)(?:[.!]?|\s*[:(].*)$"#,
    #"(?i)^(?:Uncaught (?:TypeError|ReferenceError|SyntaxError|RangeError):|Traceback \(most recent call last\):|(?:npm|pnpm) (?:ERR!|error)\s|zsh: command not found:)"#
  ].compactMap { try? NSRegularExpression(pattern: $0) }

  private static let diagnosticField = try? NSRegularExpression(
    pattern: #"\b(?:model provider|chatgpt workspace|thread name|collaboration mode|context window)\s*:"#,
    options: .caseInsensitive
  )

  private static let shellPrompt = try? NSRegularExpression(
    pattern: #"^(?:[\w.-]+@[\w.-]+(?::[^\r\n]*?)?|PS\s+[A-Za-z]:\\[^>]*|\[[\w.-]+@[\w.-]+[^\]]*\])\s*[#$%>]\s+\S"#
  )

  private static let transcriptLinePatterns = [
    #"^[$%]\s+[a-z][\w.-]*(?:\s|$)"#,
    #"^(?:(?:\d{4}-\d{2}-\d{2}[T ]\d{2}:\d{2}[^ ]+|\d{2}:\d{2}:\d{2}(?:[.,]\d+)?)\s+\[?(?i:TRACE|DEBUG|INFO|WARN(?:ING)?|ERROR|FATAL|CRITICAL)\b|\[(?i:TRACE|DEBUG|INFO|WARN(?:ING)?|ERROR|FATAL|CRITICAL)\]\s+\S)"#,
    #"^(?:at\s+[\w$.<>]+\s*\((?:[^)]*:\d+(?::\d+)?|Native Method|Unknown Source)\)|at\s+[^\s]+:\d+:\d+|File\s+"[^"]+",\s+line\s+\d+|\d+\s+\S+\s+0x[\da-fA-F]+\s+)"#
  ].compactMap { try? NSRegularExpression(pattern: $0) }

  private static let statusField = try? NSRegularExpression(
    pattern: #"^[A-Za-z][A-Za-z0-9 _.-]{0,32}\s*:\s+\S"#
  )

  private static let structuredStatusValue = try? NSRegularExpression(
    pattern: #":\s+(?:v?\d+(?:\.\d+){1,3}(?:[-+][\w.-]+)?|\d{1,3}%|\d+(?:\.\d+)?\s*(?:ms|MiB|GiB|KiB)|[\da-fA-F]{8}(?:-[\da-fA-F]{4}){3}-[\da-fA-F]{12}|\d{4}-\d{2}-\d{2}[T ]\d{2}:\d{2}\S*)\s*$"#
  )

  private func isClipboardNoise(_ original: String, cleaned: String) -> Bool {
    let lines = original.split(whereSeparator: \.isNewline)
      .map { $0.trimmingCharacters(in: .whitespaces) }
      .filter { !$0.isEmpty }
    if config.filterSensitiveInfo
      && (Self.authenticationPrompt?.matches(in: cleaned) == true
        || Self.authenticationFailure?.matches(in: cleaned) == true
        || (lines.count > 1 && lines.contains(where: { Self.authenticationPrompt?.matches(in: $0) == true }))) {
      return true
    }
    guard config.filterTerminalCommands else { return false }
    let range = NSRange(cleaned.startIndex..., in: cleaned)
    if Self.clipboardNoisePatterns.contains(where: { $0.matches(in: cleaned) })
      || (Self.diagnosticField?.numberOfMatches(in: cleaned, range: range) ?? 0) >= 2
      || Self.shellPrompt?.matches(in: cleaned) == true {
      return true
    }

    guard lines.count >= 2 else { return false }
    let minimumEvidence = max(2, (lines.count + 1) / 2)
    let transcriptLines = lines.filter { line in
      Self.shellPrompt?.matches(in: line) == true
        || Self.transcriptLinePatterns.contains { $0.matches(in: line) }
        || Self.clipboardNoisePatterns.contains { $0.matches(in: line) }
    }
    if transcriptLines.count >= minimumEvidence {
      return true
    }

    let statusFields = lines.filter { Self.statusField?.matches(in: $0) == true }
    let machineValues = statusFields.filter { Self.structuredStatusValue?.matches(in: $0) == true }
    return statusFields.count >= max(3, minimumEvidence) && machineValues.count >= 2
  }

  private static func hasCodeSyntaxMarkers(_ text: String) -> Bool {
    let codeMarkers = ["::", "->", "=>", "{", "}", "()", "[]", "==", "!=", "<=", ">=", "&&", "||", "/*", "*/", "//"]
    if codeMarkers.contains(where: { text.contains($0) }) {
      return true
    }
    if text.contains("_") {
      return true
    }
    // 分号：保留英文长句中标准的 `; ` 标点用法，仅将句末分号（代码语句结尾）或紧凑分号（如 `a;b`）判定为代码
    if text.contains(";") {
      if text.hasSuffix(";") {
        return true
      }
      if Self.compactSemicolonRegex?.matches(in: text) == true {
        return true
      }
      let wordCount = text.split(whereSeparator: \.isWhitespace).count
      if wordCount <= 3 {
        return true
      }
    }
    return false
  }

  private static func looksLikeCodeToken(_ text: String) -> Bool {
    if hasCodeSyntaxMarkers(text) {
      return true
    }

    let tokens = text.split(whereSeparator: \.isWhitespace).map(String.init)
    // 单词或短语（<= 4 个 token）内出现驼峰标识符、点号文件名/属性链、CLI 参数或超长无空格串时视为代码/命令
    if tokens.count <= 4 {
      let edgeTrim = CharacterSet.punctuationCharacters.subtracting(CharacterSet(charactersIn: "-_."))
      for token in tokens {
        let cleaned = token.trimmingCharacters(in: edgeTrim)
        if cleaned.hasPrefix("-") && cleaned.count >= 2 {
          return true
        }
        if cleaned.count > 32 && !cleaned.contains("-") {
          return true
        }
        let scalars = cleaned.unicodeScalars
        for (previous, current) in zip(scalars, scalars.dropFirst()) {
          if CharacterSet.lowercaseLetters.contains(previous) && CharacterSet.uppercaseLetters.contains(current) {
            return true
          }
        }
        if cleaned.contains(".")
            && !cleaned.hasSuffix(".")
            && !Self.ignoredAbbreviations.contains(cleaned.lowercased()) {
          return true
        }
      }
    }
    return false
  }

  private static func isValidEnglish(_ text: String, kind: CaptureTextKind) -> Bool {
    var asciiLetterCount = 0
    var nonSpaceCount = 0
    for scalar in text.unicodeScalars {
      if !CharacterSet.whitespacesAndNewlines.contains(scalar) { nonSpaceCount += 1 }
      if (scalar.value >= 65 && scalar.value <= 90) || (scalar.value >= 97 && scalar.value <= 122) {
        asciiLetterCount += 1
      }
    }
    guard nonSpaceCount > 0, asciiLetterCount > 0 else { return false }

    let ratio = Double(asciiLetterCount) / Double(nonSpaceCount)

    // 单词/短语级输入：NLLanguageRecognizer 对短文本可能不稳定，优先用 ASCII 字母占比 + 允许连字符/撇号规则
    if kind == .word {
      let allowedWordChars = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ-'")
      let allAllowed = text.unicodeScalars.allSatisfy { allowedWordChars.contains($0) }
      return allAllowed && ratio >= 0.75
    }

    if kind == .phrase {
      // 短语不得包含中文/日韩文/Emoji 等非拉丁字符（标点除外）
      let hasNonEnglishScript = text.unicodeScalars.contains { scalar in
        if scalar.value <= 127 { return false }
        return !CharacterSet.punctuationCharacters.contains(scalar)
      }
      guard !hasNonEnglishScript else { return false }
      return ratio >= 0.7
    }

    // 整句级输入：结合 NLLanguageRecognizer 与英文字母占比
    let recognizer = NLLanguageRecognizer()
    recognizer.processString(text)
    if let dominant = recognizer.dominantLanguage {
      if dominant == .english {
        return ratio >= 0.65
      }
      let hypotheses = recognizer.languageHypotheses(withMaximum: 3)
      if (hypotheses[.english] ?? 0) >= 0.45 && ratio >= 0.75 {
        return true
      }
      return false
    }
    return ratio >= 0.75
  }
}

private extension NSRegularExpression {
  nonisolated func matches(in text: String) -> Bool {
    firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
  }
}

/// 有界的编译正则缓存。捕获热路径会对同一批规则反复求值，编译一次即可复用；
/// 上限避免用户动态输入把缓存变成无界常驻内存，非法 pattern 的 nil 结果同样缓存以避免反复失败重编译。
nonisolated final class RegexCache: @unchecked Sendable {
  static let shared = RegexCache()

  private struct Key: Hashable {
    let pattern: String
    let optionsRawValue: UInt
  }

  private let lock = NSLock()
  private var entries: [Key: NSRegularExpression?] = [:]
  private let limit = 64

  func regex(for pattern: String, options: NSRegularExpression.Options = []) -> NSRegularExpression? {
    let key = Key(pattern: pattern, optionsRawValue: options.rawValue)
    lock.lock()
    if let hit = entries[key] {
      lock.unlock()
      return hit
    }
    lock.unlock()

    let compiled = try? NSRegularExpression(pattern: pattern, options: options)

    lock.lock()
    if entries.count >= limit { entries.removeAll(keepingCapacity: true) }
    entries[key] = compiled
    lock.unlock()
    return compiled
  }
}

/// 60 秒短时间重复防抖器（同应用 + 同词 + 同原句静默去重）。
public actor CaptureDeduplicator {
  private struct Key: Hashable {
    let appBundleId: String
    let normalizedWord: String
    let normalizedSentence: String
  }

  private var recentTimestamps: [Key: Date] = [:]
  private let windowSeconds: TimeInterval

  public init(windowSeconds: TimeInterval = 60) {
    self.windowSeconds = windowSeconds
  }

  public func shouldDeduplicate(
    appBundleId: String?,
    normalizedWord: String,
    contextSentence: String?,
    at now: Date = .now,
    record: Bool = true
  ) -> Bool {
    // 就地清理过期键：捕获热路径每次调用都会走到这里，
    // 不再为整张字典做一次完整复制，只收集真正过期的少量键。
    let expiredKeys = recentTimestamps.compactMap { key, timestamp -> Key? in
      now.timeIntervalSince(timestamp) > windowSeconds ? key : nil
    }
    for key in expiredKeys {
      recentTimestamps.removeValue(forKey: key)
    }

    let key = Key(
      appBundleId: appBundleId ?? "",
      normalizedWord: normalizedWord.lowercased(),
      normalizedSentence: (contextSentence ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    )

    if let previous = recentTimestamps[key], now.timeIntervalSince(previous) <= windowSeconds {
      return true
    }

    if record { recentTimestamps[key] = now }
    return false
  }
}
