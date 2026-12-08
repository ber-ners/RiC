import Foundation

nonisolated public struct ClozePrompt: Sendable, Equatable {
  public let prefix: String
  public let target: String
  public let suffix: String
  public let hasContextSentence: Bool

  public init(prefix: String, target: String, suffix: String, hasContextSentence: Bool) {
    self.prefix = prefix
    self.target = target
    self.suffix = suffix
    self.hasContextSentence = hasContextSentence
  }
}

nonisolated public enum ClozeTypingEvaluation: Sendable, Equatable {
  case exactMatch
  case lemmaMatch
  case mismatch(expected: String)
}

/// 原句挖空生成器（按词边界匹配原句中的目标词或其屈折形式）。
nonisolated public enum ClozeGenerator {
  public static func makeCloze(
    sentence: String?,
    surfaceForm: String,
    headword: String
  ) -> ClozePrompt {
    guard let sentence, !sentence.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      return ClozePrompt(prefix: "", target: surfaceForm.isEmpty ? headword : surfaceForm, suffix: "", hasContextSentence: false)
    }

    let candidates = uniqueCandidates([surfaceForm, headword])

    // 1. 优先按完整词边界匹配
    for candidate in candidates {
      let escaped = NSRegularExpression.escapedPattern(for: candidate)
      let pattern = #"(?i)\b"# + escaped + #"\b"#
      guard let regex = RegexCache.shared.regex(for: pattern),
            let match = regex.firstMatch(in: sentence, range: NSRange(sentence.startIndex..., in: sentence)),
            let range = Range(match.range, in: sentence) else { continue }
      return ClozePrompt(
        prefix: String(sentence[..<range.lowerBound]),
        target: String(sentence[range]),
        suffix: String(sentence[range.upperBound...]),
        hasContextSentence: true
      )
    }

    // 2. 匹配原词词干的屈折变体（例如 headword = "study", 句中出现 "studying"/"studied"）
    let stem = headword.lowercased().hasSuffix("e") && headword.count > 3
      ? String(headword.dropLast())
      : (headword.lowercased().hasSuffix("y") && headword.count > 3 ? String(headword.dropLast()) : headword)
    if stem.count >= 3 {
      let escapedStem = NSRegularExpression.escapedPattern(for: stem)
      let pattern = #"(?i)\b"# + escapedStem + #"[a-zA-Z'-]{0,6}\b"#
      if let regex = RegexCache.shared.regex(for: pattern),
         let match = regex.firstMatch(in: sentence, range: NSRange(sentence.startIndex..., in: sentence)),
         let range = Range(match.range, in: sentence) {
        return ClozePrompt(
          prefix: String(sentence[..<range.lowerBound]),
          target: String(sentence[range]),
          suffix: String(sentence[range.upperBound...]),
          hasContextSentence: true
        )
      }
    }

    // 3. 若句子里未找到匹配词，仍展示原句并提示目标词
    return ClozePrompt(prefix: sentence + " ", target: surfaceForm.isEmpty ? headword : surfaceForm, suffix: "", hasContextSentence: true)
  }

  public static func evaluateTyping(
    input: String,
    expectedTarget: String,
    headword: String
  ) -> ClozeTypingEvaluation {
    let cleaned = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    let targetLower = expectedTarget.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    let headLower = headword.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

    if cleaned == targetLower {
      return .exactMatch
    }
    if cleaned == headLower {
      return .lemmaMatch
    }
    return .mismatch(expected: expectedTarget)
  }

  private static func uniqueCandidates(_ items: [String]) -> [String] {
    var seen = Set<String>()
    var result: [String] = []
    for item in items {
      let trimmed = item.trimmingCharacters(in: .whitespacesAndNewlines)
      let lower = trimmed.lowercased()
      if !lower.isEmpty, !seen.contains(lower) {
        seen.insert(lower)
        result.append(trimmed)
      }
    }
    return result
  }
}
