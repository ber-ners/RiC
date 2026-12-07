import AppKit
import CoreServices.DictionaryServices
import Defaults
import SwiftUI
#if canImport(Translation)
import Translation
#endif

// MARK: - Extract Words From Phrase Sheet

struct ExtractedWordCandidate: Identifiable {
  let id: String
  let surfaceWord: String
  let matchResult: LexiconMatchResult?
  let alreadyCollected: Bool

  var displayWord: String {
    matchResult?.entry.word ?? surfaceWord
  }
}

struct ExtractWordsFromPhraseSheet: View {
  let vocabulary: Vocabulary
  let onCompleted: (UUID?, Bool) -> Void

  @Environment(\.dismiss) var dismiss
  @State var apiKeyStore = DeepSeekAPIKeyStore.shared
  @State var repository = LearningRepository.shared
  @State var speech = SpeechSynthesizerService.shared

  @State var candidates: [ExtractedWordCandidate] = []
  @State var selectedIds: Set<String> = []
  @State var isLoading: Bool = true
  @State var deleteOriginalAfterExtract: Bool = false

  var selectedCount: Int {
    selectedIds.count
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack(alignment: .firstTextBaseline) {
        VStack(alignment: .leading, spacing: 3) {
          Text("Extract Words from Phrase")
            .font(.headline)
          Text(vocabulary.displayWord)
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(2)
        }
        Spacer()
        Button("Close") {
          speech.stop()
          dismiss()
        }
        .keyboardShortcut(.cancelAction)
      }

      Group {
        if isLoading {
          HStack(spacing: 8) {
            ProgressView()
              .controlSize(.small)
            Text("Splitting and matching against local lexicons…")
              .font(.caption)
              .foregroundStyle(.secondary)
          }
          .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if candidates.isEmpty {
          ContentUnavailableView("No extractable English words detected", systemImage: "text.magnifyingglass")
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
          List(candidates) { item in
            let isSelected = selectedIds.contains(item.id)
            let speakToken = "extract:\(item.id)"
            let isPlaying = speech.isPlaying(token: speakToken)

            HStack(alignment: .center, spacing: 10) {
              Button {
                if isSelected {
                  selectedIds.remove(item.id)
                } else {
                  selectedIds.insert(item.id)
                }
              } label: {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                  .font(.system(size: 16))
                  .foregroundStyle(isSelected ? Color.accentColor : .secondary)
              }
              .buttonStyle(.plain)

              VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                  Text(item.displayWord)
                    .font(.subheadline.weight(.semibold))
                  if item.displayWord.lowercased() != item.surfaceWord.lowercased() {
                    Text("(\(item.surfaceWord))")
                      .font(.caption2)
                      .foregroundStyle(.tertiary)
                  }
                  if let phonetic = item.matchResult?.entry.phonetic, !phonetic.isEmpty {
                    Text("/\(phonetic)/")
                      .font(.caption2)
                      .foregroundStyle(.secondary)
                  }
                  if let sourceName = item.matchResult?.sourceName {
                    SubtleTagPill(sourceName, tint: LearningTheme.accent)
                  }
                  if item.alreadyCollected {
                    SubtleTagPill("Collected", tint: LearningTheme.accent)
                  }
                }

                if let meaning = item.matchResult?.entry.meaning?.trimmingCharacters(in: .whitespacesAndNewlines), !meaning.isEmpty {
                  Text(meaning.replacingOccurrences(of: "\\n", with: " ").replacingOccurrences(of: "\n", with: " "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                } else {
                  Text("No Local Lexicon Match")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                }
              }
              .contentShape(Rectangle())
              .onTapGesture {
                if isSelected {
                  selectedIds.remove(item.id)
                } else {
                  selectedIds.insert(item.id)
                }
              }

              Spacer(minLength: 6)

              Button {
                speech.toggleSpeak(
                  item.displayWord,
                  accent: speech.preferredAccent,
                  rate: SpeechSynthesizerService.normalRate,
                  token: speakToken
                )
              } label: {
                Image(systemName: isPlaying ? "stop.fill" : "speaker.wave.1")
                  .font(.caption)
                  .foregroundStyle(isPlaying ? Color.accentColor : .secondary)
              }
              .buttonStyle(.plain)
              .accessibilityLabel("Preview Pronunciation")
            }
            .padding(.vertical, 4)
          }
          .listStyle(.inset)
          .scrollIndicators(.hidden)
          .clipShape(RoundedRectangle(cornerRadius: LearningTheme.itemCornerRadius, style: .continuous))
          .overlay(
            RoundedRectangle(cornerRadius: LearningTheme.itemCornerRadius, style: .continuous)
              .strokeBorder(LearningTheme.hairlineBorder, lineWidth: 1)
          )
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)

      HStack(spacing: 12) {
        Toggle("Delete Original Phrase After Collecting", isOn: $deleteOriginalAfterExtract)
          .toggleStyle(.checkbox)
          .font(.caption)
          .foregroundStyle(.secondary)

        Spacer()

        Button("Select All") {
          selectedIds = Set(candidates.map(\.id))
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .disabled(candidates.isEmpty || selectedIds.count == candidates.count)

        Button(String(format: "Collect Selected (%@)", String(describing: selectedCount))) {
          commitExtraction()
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.small)
        .disabled(selectedCount == 0)
      }
    }
    .padding(18)
    .frame(width: 560, height: 460)
    .onAppear {
      loadCandidates()
    }
    .onDisappear {
      speech.stop()
    }
  }

  func loadCandidates() {
    let tokens = CaptureFilterPipeline.extractContentEnglishWords(
      from: vocabulary.displayWord,
      contextSentence: vocabulary.primaryCapture?.contextSentence
    )
    let sources = repository.lexiconSourceRepository.enabledLexiconDescriptors()
    let existingKeys = Set(repository.vocabularyRepository.fetchAllVocabularies().map(\.word))
    let contextSentence = vocabulary.primaryCapture?.contextSentence ?? vocabulary.displayWord

    isLoading = true
    Task {
      let matcher = LexiconMatcher(store: Storage.shared.lexiconStore)
      var built: [ExtractedWordCandidate] = []
      var defaultSelected = Set<String>()

      let isSentenceInput = vocabulary.displayWord.split(whereSeparator: \.isWhitespace).count >= 5
      for token in tokens {
        let match = try? await matcher.match(
          surfaceForm: token,
          contextSentence: contextSentence,
          sources: sources
        )
        let canonicalKey = (match?.entry.normalizedWord ?? token).lowercased()
        let already = existingKeys.contains(canonicalKey)
        let item = ExtractedWordCandidate(
          id: token.lowercased(),
          surfaceWord: token,
          matchResult: match,
          alreadyCollected: already
        )
        built.append(item)
        if !already && !isSentenceInput {
          defaultSelected.insert(item.id)
        }
      }

      await MainActor.run {
        candidates = built
        selectedIds = defaultSelected
        isLoading = false
      }
    }
  }

  func commitExtraction() {
    let picked = candidates.filter { selectedIds.contains($0.id) }
    guard !picked.isEmpty else { return }

    let primaryCap = vocabulary.primaryCapture ?? vocabulary.captures.first
    let existingSentence = primaryCap?.contextSentence?.trimmingCharacters(in: .whitespacesAndNewlines)
    let resolvedSentence = (existingSentence?.isEmpty == false) ? existingSentence : vocabulary.displayWord
    let appName = primaryCap?.sourceAppName
    let bundleId = primaryCap?.sourceAppBundleId

    var firstAddedId: UUID?
    for item in picked {
      let vocab = repository.vocabularyRepository.addManualVocabulary(
        word: item.displayWord,
        surfaceForm: item.surfaceWord,
        contextSentence: resolvedSentence,
        matchResult: item.matchResult,
        sourceAppName: appName,
        sourceAppBundleId: bundleId,
        deferSave: true
      )
      if firstAddedId == nil {
        firstAddedId = vocab.id
      }
    }

    let shouldDeleteOriginal = deleteOriginalAfterExtract
    if shouldDeleteOriginal {
      repository.vocabularyRepository.deleteVocabulary(vocabulary, deferSave: true)
    }
    guard repository.saveContext() else { return }

    speech.stop()
    onCompleted(firstAddedId, shouldDeleteOriginal)
    dismiss()
  }
}

