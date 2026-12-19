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
  @Environment(\.learningVisualStyle) var visualStyle
  @Environment(\.accessibilityReduceMotion) var reduceMotion
  @State var apiKeyStore = DeepSeekAPIKeyStore.shared
  @State var repository = LearningRepository.shared
  @State var speech = SpeechSynthesizerService.shared
  @FocusState var isWordFieldFocused: Bool

  @State var wordInput: String = ""
  @State var sentenceInput: String = ""
  @State var results: [(entry: LexiconEntry, sourceName: String)] = []
  @State var isSearching: Bool = false

  var detectedMultiWordTokens: [String] {
    let trimmed = wordInput.trimmingCharacters(in: .whitespacesAndNewlines)
    guard trimmed.split(whereSeparator: \.isWhitespace).count >= 2 else { return [] }
    return CaptureFilterPipeline.extractContentEnglishWords(from: trimmed)
  }

  var body: some View {
    let accent = LearningTheme.sectionAccent(for: visualStyle)
    let secondaryText = LearningTheme.secondaryText(for: visualStyle)
    let primaryText = LearningTheme.primaryText(for: visualStyle)

    VStack(alignment: .leading, spacing: 14) {
      HStack {
        Text("Look Up & Add to Vocabulary")
          .font(.headline)
          .foregroundStyle(primaryText)
        Spacer()
        Button("Close") {
          speech.stop()
          dismiss()
        }
        .buttonStyle(LearningGlassPillButtonStyle())
        .keyboardShortcut(.cancelAction)
      }

      // 词头输入栏
      HStack(spacing: 8) {
        Image(systemName: "magnifyingglass")
          .font(.subheadline)
          .foregroundStyle(isWordFieldFocused ? accent : secondaryText)
        TextField("Type an English word or phrase to search local lexicons in real time…", text: $wordInput)
          .textFieldStyle(.plain)
          .font(.title3)
          .foregroundStyle(primaryText)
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
              .foregroundStyle(secondaryText.opacity(0.75))
          }
          .buttonStyle(MarginPressButtonStyle())
        }
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 9)
      .background(
        LearningTheme.controlSurfaceFill(for: visualStyle, isHovered: isWordFieldFocused),
        in: RoundedRectangle(cornerRadius: LearningTheme.itemCornerRadius, style: .continuous)
      )
      .overlay(
        RoundedRectangle(cornerRadius: LearningTheme.itemCornerRadius, style: .continuous)
          .strokeBorder(
            LearningTheme.controlSurfaceBorder(for: visualStyle, isFocused: isWordFieldFocused),
            lineWidth: isWordFieldFocused ? LearningTheme.hairlineWidth : LearningTheme.thinBorderWidth
          )
      )
      .animation(LearningMotion.resolve(LearningMotion.focus, reduceMotion: reduceMotion), value: isWordFieldFocused)

      // 多词对话/句子检测提示条：引导提取单词并逐词解释，避免直接把整段对话当一条生词
      if detectedMultiWordTokens.count >= 2, let onSwitchToDialogueExtractor {
        HStack(spacing: 10) {
          Image(systemName: "text.word.spacing")
            .font(.subheadline)
            .foregroundStyle(LearningTheme.indigo)
          VStack(alignment: .leading, spacing: 2) {
            Text(String(format: "Sentence or dialogue detected (%@ core words can be extracted)", String(describing: detectedMultiWordTokens.count)))
              .font(.caption.weight(.semibold))
              .foregroundStyle(primaryText)
            Text("Extract individual words from the passage.")
              .font(.caption2)
              .foregroundStyle(secondaryText)
          }
          Spacer()
          Button("Extract Words & Explain") {
            let captured = wordInput
            speech.stop()
            dismiss()
            onSwitchToDialogueExtractor(captured)
          }
          .buttonStyle(LearningGlassPillButtonStyle(tint: LearningTheme.indigo))
        }
        .padding(10)
        .background(
          LearningTheme.indigo.opacity(0.08),
          in: RoundedRectangle(cornerRadius: LearningTheme.itemCornerRadius, style: .continuous)
        )
        .overlay(
          RoundedRectangle(cornerRadius: LearningTheme.itemCornerRadius, style: .continuous)
            .strokeBorder(LearningTheme.indigo.opacity(0.24), lineWidth: LearningTheme.thinBorderWidth)
        )
      }

      // 可选原句输入
      VStack(alignment: .leading, spacing: 4) {
        Text("Include Original Sentence Context (Optional)")
          .font(.caption.weight(.medium))
          .foregroundStyle(secondaryText)
        TextField("Paste or enter a sentence containing this word…", text: $sentenceInput, axis: .vertical)
          .textFieldStyle(.plain)
          .font(.subheadline)
          .foregroundStyle(primaryText)
          .lineLimit(2...4)
          .padding(.horizontal, 10)
          .padding(.vertical, 7)
          .background(
            LearningTheme.controlSurfaceFill(for: visualStyle),
            in: RoundedRectangle(cornerRadius: LearningTheme.itemCornerRadius, style: .continuous)
          )
          .overlay(
            RoundedRectangle(cornerRadius: LearningTheme.itemCornerRadius, style: .continuous)
              .strokeBorder(LearningTheme.controlSurfaceBorder(for: visualStyle), lineWidth: LearningTheme.thinBorderWidth)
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
              .foregroundStyle(secondaryText)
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
                    .foregroundStyle(primaryText)
                  if let phonetic = item.entry.phonetic, !phonetic.isEmpty {
                    Text("/\(phonetic)/")
                      .font(.caption)
                      .foregroundStyle(secondaryText)
                  }
                  if let pos = item.entry.pos, !pos.isEmpty {
                    SubtleTagPill(pos, tint: secondaryText)
                  }
                  SubtleTagPill(item.sourceName, tint: accent)
                }

                if let meaning = item.entry.meaning, !meaning.isEmpty {
                  Text(meaning.replacingOccurrences(of: "\\n", with: "\n"))
                    .font(.callout)
                    .foregroundStyle(secondaryText)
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
                    .foregroundStyle(isPlaying ? accent : secondaryText)
                    .frame(width: 24, height: 24)
                }
                .buttonStyle(LearningGlassPillButtonStyle(tint: isPlaying ? accent : nil))
                .accessibilityLabel("Preview Pronunciation")

                Button("Collect") {
                  addMatchedEntry(item)
                }
                .buttonStyle(LearningGlassPillButtonStyle(tint: accent))
              }
            }
            .padding(.vertical, 6)
          }
          .insetCardList()
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)

      // 底部操作栏
      HStack {
        Text("Press Enter to collect the word you typed")
          .font(.caption)
          .foregroundStyle(secondaryText.opacity(0.75))
        Spacer()
        Button("Add to Vocabulary") {
          addDirectWord()
        }
        .buttonStyle(LearningPrimaryCTAButtonStyle(cornerRadius: LearningTheme.itemCornerRadius))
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

