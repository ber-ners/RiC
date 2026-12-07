import AppKit
import CoreServices.DictionaryServices
import Defaults
import SwiftUI
#if canImport(Translation)
import Translation
#endif

// MARK: - Dedicated Quick Capture Sheet (⌘N / + 收录单词)

struct QuickCaptureWordSheet: View {
  let onAdded: (Vocabulary) -> Void
  var onSwitchToDialogueExtractor: ((String) -> Void)? = nil

  @Environment(\.dismiss) var dismiss
  @State var apiKeyStore = DeepSeekAPIKeyStore.shared
  @State var repository = LearningRepository.shared
  @State var speech = SpeechSynthesizerService.shared

  @State var wordInput: String = ""
  @State var sentenceInput: String = ""
  @State var results: [(entry: LexiconEntry, sourceName: String)] = []
  @State var isSearching: Bool = false
  @FocusState var isWordFieldFocused: Bool

  var detectedMultiWordTokens: [String] {
    let trimmed = wordInput.trimmingCharacters(in: .whitespacesAndNewlines)
    guard trimmed.split(whereSeparator: \.isWhitespace).count >= 2 else { return [] }
    return CaptureFilterPipeline.extractContentEnglishWords(from: trimmed)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack {
        Text("Look Up & Add to Vocabulary")
          .font(.headline)
        Spacer()
        Button("Close") {
          speech.stop()
          dismiss()
        }
        .keyboardShortcut(.cancelAction)
      }

      // 词头输入栏
      HStack(spacing: 8) {
        Image(systemName: "magnifyingglass")
          .font(.subheadline)
          .foregroundStyle(.secondary)
        TextField("Type an English word or phrase to search local lexicons in real time…", text: $wordInput)
          .textFieldStyle(.plain)
          .font(.title3)
          .focused($isWordFieldFocused)
          .onSubmit {
            addDirectWord()
          }
        if !wordInput.isEmpty {
          Button {
            wordInput = ""
            results = []
          } label: {
            Image(systemName: "xmark.circle.fill")
              .foregroundStyle(.tertiary)
          }
          .buttonStyle(.plain)
        }
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 9)
      .background(LearningTheme.surfaceBackground, in: RoundedRectangle(cornerRadius: LearningTheme.itemCornerRadius, style: .continuous))
      .overlay(
        RoundedRectangle(cornerRadius: LearningTheme.itemCornerRadius, style: .continuous)
          .strokeBorder(Color.accentColor.opacity(0.35), lineWidth: 1)
      )

      // 多词对话/句子检测提示条：引导提取单词并逐词解释，避免直接把整段对话当一条生词
      if detectedMultiWordTokens.count >= 2, let onSwitchToDialogueExtractor {
        HStack(spacing: 10) {
          Image(systemName: "text.word.spacing")
            .font(.subheadline)
            .foregroundStyle(Color.indigo)
          VStack(alignment: .leading, spacing: 2) {
            Text(String(format: "Sentence or dialogue detected (%@ core words can be extracted)", String(describing: detectedMultiWordTokens.count)))
              .font(.caption.weight(.semibold))
              .foregroundStyle(.primary)
            Text("Extract individual words from the passage.")
              .font(.caption2)
              .foregroundStyle(.secondary)
          }
          Spacer()
          Button("Extract Words & Explain") {
            let captured = wordInput
            speech.stop()
            dismiss()
            onSwitchToDialogueExtractor(captured)
          }
          .buttonStyle(.borderedProminent)
          .tint(.indigo)
          .controlSize(.small)
        }
        .padding(10)
        .background(Color.indigo.opacity(0.08), in: RoundedRectangle(cornerRadius: LearningTheme.itemCornerRadius, style: .continuous))
        .overlay(
          RoundedRectangle(cornerRadius: LearningTheme.itemCornerRadius, style: .continuous)
            .strokeBorder(Color.indigo.opacity(0.24), lineWidth: 0.75)
        )
      }

      // 可选原句输入
      VStack(alignment: .leading, spacing: 4) {
        Text("Include Original Sentence Context (Optional)")
          .font(.caption.weight(.medium))
          .foregroundStyle(.secondary)
        TextField("Paste or enter a sentence containing this word…", text: $sentenceInput, axis: .vertical)
          .textFieldStyle(.plain)
          .font(.subheadline)
          .lineLimit(2...4)
          .padding(.horizontal, 10)
          .padding(.vertical, 7)
          .background(LearningTheme.surfaceBackground, in: RoundedRectangle(cornerRadius: LearningTheme.itemCornerRadius, style: .continuous))
          .overlay(
            RoundedRectangle(cornerRadius: LearningTheme.itemCornerRadius, style: .continuous)
              .strokeBorder(LearningTheme.hairlineBorder, lineWidth: 1)
          )
      }

      // 竖向完整检索结果列表
      Group {
        if wordInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
          ContentUnavailableView(
            NSLocalizedString("Type English to start looking up words", comment: ""),
            systemImage: "character.book.closed"
          )
        } else if isSearching && results.isEmpty {
          HStack(spacing: 8) {
            ProgressView()
              .controlSize(.small)
            Text("Searching local lexicons…")
              .font(.caption)
              .foregroundStyle(.secondary)
          }
          .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if results.isEmpty {
          ContentUnavailableView(
            NSLocalizedString("No Local Lexicon Match", comment: ""),
            systemImage: "doc.text.magnifyingglass",
            description: Text("You can still add it to your vocabulary.")
          )
        } else {
          List(results, id: \.entry.id) { item in
            let speakToken = "lookup:\(item.entry.id)"
            let isPlaying = speech.isPlaying(token: speakToken)
            HStack(alignment: .top, spacing: 10) {
              VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                  Text(item.entry.word)
                    .font(.headline)
                  if let phonetic = item.entry.phonetic, !phonetic.isEmpty {
                    Text("/\(phonetic)/")
                      .font(.caption)
                      .foregroundStyle(.secondary)
                  }
                  if let pos = item.entry.pos, !pos.isEmpty {
                    SubtleTagPill(pos, tint: .secondary)
                  }
                  SubtleTagPill(item.sourceName, tint: LearningTheme.accent)
                }

                if let meaning = item.entry.meaning, !meaning.isEmpty {
                  Text(meaning.replacingOccurrences(of: "\\n", with: "\n"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
              }

              Spacer(minLength: 8)

              HStack(spacing: 6) {
                Button {
                  speech.toggleSpeak(
                    item.entry.word,
                    accent: speech.preferredAccent,
                    rate: SpeechSynthesizerService.normalRate,
                    token: speakToken
                  )
                } label: {
                  Image(systemName: isPlaying ? "stop.fill" : "speaker.wave.2.fill")
                    .font(.caption)
                    .foregroundStyle(isPlaying ? Color.accentColor : .secondary)
                    .frame(width: 24, height: 24)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityLabel("Preview Pronunciation")

                Button("Collect") {
                  addMatchedEntry(item)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
              }
            }
            .padding(.vertical, 6)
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

      // 底部操作栏
      HStack {
        Text("Press Enter to collect the word you typed")
          .font(.caption)
          .foregroundStyle(.tertiary)
        Spacer()
        Button("Add to Vocabulary") {
          addDirectWord()
        }
        .buttonStyle(.borderedProminent)
        .disabled(wordInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      }
    }
    .padding(18)
    .frame(width: 560, height: 480)
    .onAppear {
      isWordFieldFocused = true
    }
    .onChange(of: wordInput) { _, newValue in
      runSearch(newValue)
    }
  }

  func runSearch(_ text: String) {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else {
      results = []
      isSearching = false
      return
    }
    let sources = repository.lexiconSourceRepository.enabledLexiconDescriptors()
    isSearching = true
    Task {
      let matcher = LexiconMatcher(store: Storage.shared.lexiconStore)
      let found = (try? await matcher.search(query: trimmed, sources: sources, limit: 20)) ?? []
      await MainActor.run {
        if wordInput.trimmingCharacters(in: .whitespacesAndNewlines) == trimmed {
          results = found
          isSearching = false
        }
      }
    }
  }

  func addMatchedEntry(_ item: (entry: LexiconEntry, sourceName: String)) {
    let match = LexiconMatchResult(entry: item.entry, sourceName: item.sourceName, strategy: .exactSurface)
    let surface = wordInput.trimmingCharacters(in: .whitespacesAndNewlines)
    let vocab = repository.vocabularyRepository.addManualVocabulary(
      word: item.entry.word,
      surfaceForm: surface.isEmpty ? item.entry.word : surface,
      contextSentence: sentenceInput,
      matchResult: match
    )
    guard repository.persistenceError == nil else { return }
    speech.stop()
    onAdded(vocab)
    dismiss()
  }

  func addDirectWord() {
    let trimmed = wordInput.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return }
    let sentence = sentenceInput
    let sources = repository.lexiconSourceRepository.enabledLexiconDescriptors()
    Task {
      let matcher = LexiconMatcher(store: Storage.shared.lexiconStore)
      let matched = try? await matcher.match(
        surfaceForm: trimmed,
        contextSentence: sentence.isEmpty ? nil : sentence,
        sources: sources
      )
      await MainActor.run {
        let vocab = repository.vocabularyRepository.addManualVocabulary(
          word: trimmed,
          surfaceForm: trimmed,
          contextSentence: sentence,
          matchResult: matched
        )
        guard repository.persistenceError == nil else { return }
        speech.stop()
        onAdded(vocab)
        dismiss()
      }
    }
  }
}

