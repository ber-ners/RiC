import AppKit
import CoreServices.DictionaryServices
import Defaults
import SwiftUI
#if canImport(Translation)
import Translation
#endif

// MARK: - Right Detail Stage (720pt De-boxed Editorial Reading Canvas — Option B)

struct LexiconReferenceItem: Identifiable, Hashable {
  let id: String
  let sourceName: String
  let entry: LexiconEntry
}

struct RelatedWordItem: Identifiable, Hashable {
  let id: String
  let word: String
  let pos: String?
  let meaning: String
  let sourceName: String
  let entry: LexiconEntry
  let relationTag: String
}

struct PhraseWordBreakdownItem: Identifiable, Hashable {
  let id: String
  let surfaceWord: String
  let displayWord: String
  let phonetic: String?
  let partOfSpeech: String?
  let meaning: String?
  let usageNote: String?
  let contextSentence: String?
  let sourceName: String?
  let isAIExplanation: Bool
}

#if canImport(Translation)
@available(macOS 15.0, *)
struct OfflineTranslationBridgeModifier: ViewModifier {
  let text: String
  let triggerId: UUID?
  let onTranslated: @MainActor @Sendable (String) -> Void
  let onFailed: @MainActor @Sendable (String) -> Void

  @State var configuration: TranslationSession.Configuration? = nil

  func body(content: Content) -> some View {
    content
      .onChange(of: triggerId) { _, newId in
        guard newId != nil else { return }
        if configuration == nil {
          configuration = TranslationSession.Configuration(
            source: Locale.Language(identifier: "en"),
            target: Locale.Language(identifier: "zh-Hans")
          )
        } else {
          configuration?.invalidate()
        }
      }
      .translationTask(configuration) { @concurrent session in
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        do {
          let response = try await session.translate(query)
          let translated = response.targetText.trimmingCharacters(in: .whitespacesAndNewlines)
          await MainActor.run {
            if !translated.isEmpty {
              onTranslated(translated)
            } else {
              onFailed(NSLocalizedString("System offline translation returned no valid translation.", comment: ""))
            }
          }
        } catch {
          await MainActor.run {
            onFailed(String(format: "System offline translation is temporarily unavailable: %@", String(describing: error.localizedDescription)))
          }
        }
      }
  }
}
#endif

enum IntegratedReadingDetailTab: String, CaseIterable, Identifiable {
  case words = "words"
  case examples = "examples"
  case archive = "archive"

  var id: String { rawValue }

  var localizedTitle: String {
    switch self {
    case .words: return NSLocalizedString("Word-by-Word Explanation", comment: "")
    case .examples: return NSLocalizedString("Contextual Example", comment: "")
    case .archive: return NSLocalizedString("Word Family & Profile", comment: "")
    }
  }
}

