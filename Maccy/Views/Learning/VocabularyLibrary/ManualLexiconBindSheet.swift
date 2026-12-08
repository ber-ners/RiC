import AppKit
import CoreServices.DictionaryServices
import Defaults
import SwiftUI
#if canImport(Translation)
import Translation
#endif

// MARK: - Manual Lexicon Bind / Switch Sheet

struct ManualLexiconBindSheet: View {
  let vocabulary: Vocabulary
  @Environment(\.dismiss) var dismiss
  @State var apiKeyStore = DeepSeekAPIKeyStore.shared
  @State var repository = LearningRepository.shared
  @State var speech = SpeechSynthesizerService.shared
  @State var query: String = ""
  @State var results: [(entry: LexiconEntry, sourceName: String)] = []
  @State var searchTask: Task<Void, Never>?

  var body: some View {
    VStack(spacing: 12) {
      HStack {
        Text(
          vocabulary.resolvedMatchStatus == .unmatched
            ? String(format: "Match Lexicon Entry for “%@”", String(describing: vocabulary.displayWord))
            : String(format: "Switch Lexicon Match for “%@”", String(describing: vocabulary.displayWord))
        )
        .font(.headline)
        Spacer()
        Button("Close") { dismiss() }
      }

      LearningSearchField(placeholder: NSLocalizedString("Search enabled lexicons…", comment: ""), text: $query)

      if results.isEmpty {
        ContentUnavailableView("No Matching Entry Found", systemImage: "magnifyingglass")
          .frame(maxHeight: .infinity)
      } else {
        List(results, id: \.entry.id) { item in
          let speakToken = "bind:\(item.entry.id)"
          let isPlaying = speech.isPlaying(token: speakToken)
          HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
              HStack(spacing: 6) {
                Text(item.entry.word)
                  .font(.headline)
                if let p = item.entry.phonetic, !p.isEmpty {
                  Text("/\(p)/")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                SubtleTagPill(item.sourceName, tint: LearningTheme.accent)
              }
              if let m = item.entry.meaning, !m.isEmpty {
                Text(m.replacingOccurrences(of: "\\n", with: "\n"))
                  .font(.caption)
                  .foregroundStyle(.secondary)
                  .fixedSize(horizontal: false, vertical: true)
              }
            }
            Spacer()
            HStack(spacing: 6) {
              Button {
                speech.toggleSpeak(item.entry.word, accent: speech.preferredAccent, rate: SpeechSynthesizerService.normalRate, token: speakToken)
              } label: {
                Image(systemName: isPlaying ? "stop.fill" : "speaker.wave.1")
                  .font(.caption)
              }
              .buttonStyle(.bordered)
              .controlSize(.small)

              Button("Bind") {
                repository.vocabularyRepository.bindLexiconEntry(item.entry, sourceName: item.sourceName, to: vocabulary)
                dismiss()
              }
              .buttonStyle(.borderedProminent)
              .controlSize(.small)
            }
          }
          .padding(.vertical, 4)
        }
        .scrollIndicators(.hidden)
      }
    }
    .padding(18)
    .frame(width: 560, height: 440)
    .onAppear {
      query = vocabulary.displayWord
      runSearch(vocabulary.displayWord)
    }
    .onChange(of: query) { _, newValue in
      runSearch(newValue)
    }
    .onDisappear {
      searchTask?.cancel()
      searchTask = nil
    }
  }

  func runSearch(_ text: String) {
    searchTask?.cancel()
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else {
      results = []
      return
    }
    let sources = repository.lexiconSourceRepository.enabledLexiconDescriptors()
    searchTask = Task {
      let matcher = LexiconMatcher(store: Storage.shared.lexiconStore)
      let found = (try? await matcher.search(query: trimmed, sources: sources, limit: 25)) ?? []
      guard !Task.isCancelled else { return }
      await MainActor.run {
        if query.trimmingCharacters(in: .whitespacesAndNewlines) == trimmed {
          results = found
        }
      }
    }
  }
}

