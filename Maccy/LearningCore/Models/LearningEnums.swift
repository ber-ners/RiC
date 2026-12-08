import Foundation

nonisolated public enum ContextStatus: String, Codable, Sendable, CaseIterable {
  case fullSentence
  case wordOnly
  case manualAdded
  case unavailable
}

nonisolated public enum CaptureMode: String, Codable, Sendable, CaseIterable {
  case passiveClipboard
  case hotkeyAX
  case hotkeyFallbackCopy
  case manualInput
  case lexiconPlan
}

nonisolated public enum MatchStatus: String, Codable, Sendable, CaseIterable {
  case matched
  case manualMatched
  case unmatched
}

nonisolated public enum LexiconFormat: String, Codable, Sendable, CaseIterable {
  case ecdictCSV
  case customCSV
  case json
  case txt

  public var displayName: String {
    switch self {
    case .ecdictCSV: return "ECDICT CSV"
    case .customCSV: return "CSV / TSV"
    case .json: return "JSON"
    case .txt: return NSLocalizedString("TXT Word List", comment: "")
    }
  }
}

nonisolated public enum FSRSState: Int, Codable, Sendable, CaseIterable {
  case new = 0
  case learning = 1
  case review = 2
  case relearning = 3

  public var displayName: String {
    switch self {
    case .new: return NSLocalizedString("New Words", comment: "")
    case .learning: return NSLocalizedString("Learning", comment: "")
    case .review: return NSLocalizedString("Reviewing", comment: "")
    case .relearning: return NSLocalizedString("Relearning", comment: "")
    }
  }
}

nonisolated public enum FSRSRating: Int, Codable, Sendable, CaseIterable {
  case again = 1
  case hard = 2
  case good = 3
  case easy = 4

  public var title: String {
    switch self {
    case .again: return NSLocalizedString("Again", comment: "")
    case .hard: return NSLocalizedString("Hard", comment: "")
    case .good: return NSLocalizedString("Good", comment: "")
    case .easy: return NSLocalizedString("Easy", comment: "")
    }
  }

}

nonisolated public enum ReviewMode: String, Codable, Sendable, CaseIterable {
  case contextRecall
  case clozeTyping

  public var displayName: String {
    switch self {
    case .contextRecall: return NSLocalizedString("Context Recall", comment: "")
    case .clozeTyping: return NSLocalizedString("Cloze Typing", comment: "")
    }
  }
}

nonisolated public enum CapturePolicyMode: String, Codable, Sendable, CaseIterable {
  case allEnglishWords
  case lexiconOnly

  public var displayName: String {
    switch self {
    case .allEnglishWords: return NSLocalizedString("Collect All English New Words (Auto-Fill from Lexicons)", comment: "")
    case .lexiconOnly: return NSLocalizedString("Only words contained in imported lexicons", comment: "")
    }
  }
}
