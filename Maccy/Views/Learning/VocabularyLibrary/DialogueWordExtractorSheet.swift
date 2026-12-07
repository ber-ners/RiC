import AppKit
import CoreServices.DictionaryServices
import Defaults
import SwiftUI
#if canImport(Translation)
import Translation
#endif

// MARK: - Dialogue / Text Word Extraction & Explanation Sheet

struct DialogueExtractedWordRowItem: Identifiable {
  let id: String
  var word: String
  var surfaceForm: String
  var phonetic: String?
  var partOfSpeech: String?
  var meaning: String?
  var usageNote: String?
  var contextSentence: String?
  var sourceName: String?
  var matchResult: LexiconMatchResult?
  var isAIExplanation: Bool
  var alreadyCollected: Bool
}

struct DialogueWordExtractorSheet: View {
  let initialText: String
  let onSaved: (UUID?) -> Void

  @Environment(\.dismiss) var dismiss
  @State var apiKeyStore = DeepSeekAPIKeyStore.shared
  @State var repository = LearningRepository.shared
  @State var speech = SpeechSynthesizerService.shared

  @State var dialogueText: String
  @State var topicSummary: String? = nil
  @State var items: [DialogueExtractedWordRowItem] = []
  @State var selectedIds: Set<String> = []
  @State var isExtractingLocal: Bool = false
  @State var isAnalyzingAI: Bool = false
  @State var aiError: String? = nil
  @State var localExtractTask: Task<Void, Never>? = nil
  @State var aiTask: Task<Void, Never>? = nil

  init(initialText: String = "", onSaved: @escaping (UUID?) -> Void) {
    self.initialText = initialText
    self.onSaved = onSaved
    self._dialogueText = State(initialValue: initialText)
  }

  var selectedCount: Int {
    items.filter { selectedIds.contains($0.id) }.count
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack(alignment: .firstTextBaseline) {
        VStack(alignment: .leading, spacing: 3) {
          Text("Dialogue / Text Word Breakdown")
            .font(.headline)
        }
        Spacer()
        Button("Paste from Clipboard") {
          if let str = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
             !str.isEmpty {
            dialogueText = str
            aiError = nil
            topicSummary = nil
          }
        }
        .buttonStyle(.bordered)
        .controlSize(.small)

        Button("Close") {
          speech.stop()
          localExtractTask?.cancel()
          aiTask?.cancel()
          dismiss()
        }
        .keyboardShortcut(.cancelAction)
      }

      // 英文对话输入区
      VStack(alignment: .leading, spacing: 6) {
        TextEditor(text: $dialogueText)
          .font(.callout)
          .scrollContentBackground(.hidden)
          .scrollIndicators(.hidden)
          .frame(minHeight: 86, maxHeight: 132)
          .padding(8)
          .background(LearningTheme.surfaceBackground, in: RoundedRectangle(cornerRadius: LearningTheme.itemCornerRadius, style: .continuous))
          .overlay(
            RoundedRectangle(cornerRadius: LearningTheme.itemCornerRadius, style: .continuous)
              .strokeBorder(Color.accentColor.opacity(0.32), lineWidth: 1)
          )
          .overlay(alignment: .topLeading) {
            if dialogueText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
              Text("Paste an English dialogue, e.g.:\nAlice: How did the negotiation go?\nBob: We reached a compromise.")
                .font(.callout)
                .foregroundStyle(.tertiary)
                .padding(.horizontal, 13)
                .padding(.vertical, 10)
                .allowsHitTesting(false)
            }
          }

        HStack(spacing: 8) {
          if let summary = topicSummary, !summary.isEmpty {
            SubtleTagPill(String(format: "Context topic: %@", String(describing: summary)), tint: .indigo, systemImage: "sparkles")
          } else {
            Text(String(format: "Detected %@ learnable content words", String(describing: items.count)))
              .font(.caption)
              .foregroundStyle(.secondary)
          }

          Spacer()

          if apiKeyStore.hasConfiguredKey {
            Button {
              runAIWordExtraction()
            } label: {
              if isAnalyzingAI {
                HStack(spacing: 5) {
                  ProgressView()
                    .controlSize(.mini)
                  Text("AI word-by-word breakdown in progress…")
                }
              } else {
                Label("AI Word-by-Word Breakdown", systemImage: "sparkles")
              }
            }
            .buttonStyle(.borderedProminent)
            .tint(.indigo)
            .controlSize(.small)
            .disabled(isAnalyzingAI || dialogueText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
          } else {
            Text("Configure a DeepSeek API key for AI breakdown")
              .font(.caption2)
              .foregroundStyle(.tertiary)
          }
        }

        if let aiError, !isAnalyzingAI {
          Label(aiError, systemImage: "exclamationmark.triangle.fill")
            .font(.caption)
            .foregroundStyle(LearningTheme.coral)
            .fixedSize(horizontal: false, vertical: true)
        }
      }

      // 拆词与解释结果列表
      Group {
        if dialogueText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
          ContentUnavailableView(
            NSLocalizedString("Paste an English dialogue", comment: ""),
            systemImage: "text.word.spacing"
          )
        } else if isExtractingLocal && items.isEmpty {
          HStack(spacing: 8) {
            ProgressView()
              .controlSize(.small)
            Text("Extracting words…")
              .font(.caption)
              .foregroundStyle(.secondary)
          }
          .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if items.isEmpty {
          ContentUnavailableView(
            NSLocalizedString("No English content words extracted", comment: ""),
            systemImage: "doc.text.magnifyingglass"
          )
        } else {
          List(items) { item in
            let isSelected = selectedIds.contains(item.id)
            let speakToken = "dialogue-word:\(item.id)"
            let isPlaying = speech.isPlaying(token: speakToken)

            HStack(alignment: .top, spacing: 10) {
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
                  .padding(.top, 2)
              }
              .buttonStyle(.plain)

              VStack(alignment: .leading, spacing: 5) {
                WrappingFlowLayout(horizontalSpacing: 6, verticalSpacing: 4) {
                  Text(item.word)
                    .font(.subheadline.weight(.semibold))
                  if item.surfaceForm.caseInsensitiveCompare(item.word) != .orderedSame {
                    Text("(\(item.surfaceForm))")
                      .font(.caption2)
                      .foregroundStyle(.tertiary)
                  }
                  if let p = item.phonetic, !p.isEmpty {
                    Text("/\(p)/")
                      .font(.caption2)
                      .foregroundStyle(.secondary)
                  }
                  if let pos = item.partOfSpeech, !pos.isEmpty {
                    SubtleTagPill(pos, tint: .secondary)
                  }
                  if let source = item.sourceName, !source.isEmpty {
                    SubtleTagPill(source, tint: item.isAIExplanation ? .indigo : LearningTheme.accent)
                  }
                  if item.alreadyCollected {
                    SubtleTagPill("Collected", tint: LearningTheme.accent)
                  }
                }

                if let meaning = item.meaning, !meaning.isEmpty {
                  Text(meaning)
                    .font(.callout)
                    .foregroundStyle(.primary.opacity(0.88))
                    .fixedSize(horizontal: false, vertical: true)
                } else {
                  Text("Not in the local lexicon")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                }

                if let note = item.usageNote, !note.isEmpty {
                  Text(note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }

                if let sentence = item.contextSentence, !sentence.isEmpty {
                  Text(String(format: "Sentence: %@", String(describing: sentence)))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
              }
              .frame(maxWidth: .infinity, alignment: .leading)
              .contentShape(Rectangle())
              .onTapGesture {
                if isSelected {
                  selectedIds.remove(item.id)
                } else {
                  selectedIds.insert(item.id)
                }
              }

              Button {
                speech.toggleSpeak(
                  item.word,
                  accent: speech.preferredAccent,
                  rate: SpeechSynthesizerService.normalRate,
                  token: speakToken
                )
              } label: {
                Image(systemName: isPlaying ? "stop.fill" : "speaker.wave.2")
                  .font(.caption)
                  .foregroundStyle(isPlaying ? Color.accentColor : .secondary)
                  .frame(width: 24, height: 24)
              }
              .buttonStyle(.plain)
              .accessibilityLabel(String(format: "Speak %@", String(describing: item.word)))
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
      HStack(spacing: 10) {
        if !items.isEmpty {
          let allSelected = selectedIds.count == items.count
          Button(allSelected ? "Deselect All" : String(format: "Select All (%@)", String(describing: items.count))) {
            if allSelected {
              selectedIds.removeAll()
            } else {
              selectedIds = Set(items.map(\.id))
            }
          }
          .buttonStyle(.bordered)
          .controlSize(.small)
        }

        Spacer()

        Button(String(format: "Collect Selected Words (%@)", String(describing: selectedCount))) {
          saveSelectedWords()
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.small)
        .disabled(selectedCount == 0)
      }
    }
    .padding(18)
    .frame(width: 740, height: 590)
    .onAppear {
      if !dialogueText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        runLocalExtraction(for: dialogueText)
      }
    }
    .onChange(of: dialogueText) { _, newValue in
      topicSummary = nil
      aiError = nil
      runLocalExtraction(for: newValue)
    }
    .onDisappear {
      speech.stop()
      localExtractTask?.cancel()
      aiTask?.cancel()
    }
  }

  func runLocalExtraction(for rawText: String) {
    localExtractTask?.cancel()
    let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else {
      items = []
      selectedIds = []
      isExtractingLocal = false
      return
    }

    let filterCode = Defaults[.filterCodeTokens]
    let candidates = CaptureFilterPipeline.extractDialogueWords(from: trimmed, filterCodeTokens: filterCode)
    let sources = repository.lexiconSourceRepository.enabledLexiconDescriptors()
    let existingKeys = Set(repository.vocabularyRepository.fetchAllVocabularies().map(\.word))

    isExtractingLocal = true
    localExtractTask = Task {
      let matcher = LexiconMatcher(store: Storage.shared.lexiconStore)
      var built: [DialogueExtractedWordRowItem] = []
      var seenKeys = Set<String>()
      var defaultSelection = Set<String>()

      for cand in candidates {
        guard !Task.isCancelled else { return }
        let match = sources.isEmpty ? nil : (try? await matcher.match(
          surfaceForm: cand.surfaceForm,
          lemma: cand.lemma,
          contextSentence: cand.contextSentence,
          sources: sources
        ))
        let canonical = (match?.entry.normalizedWord ?? cand.lemma ?? cand.normalizedWord).lowercased()
        guard seenKeys.insert(canonical).inserted else { continue }

        let already = existingKeys.contains(canonical)
        let displayWord = match?.entry.word ?? cand.lemma ?? cand.surfaceForm
        var meaning = match?.entry.meaning?
          .replacingOccurrences(of: "\\n", with: "；")
          .replacingOccurrences(of: "\n", with: "；")
          .trimmingCharacters(in: .whitespacesAndNewlines)
        var sourceName = match?.sourceName

        if meaning?.isEmpty ?? true, Defaults[.localDictionaryFallbackEnabled] {
          let sysLine: String? = await Task.detached(priority: .userInitiated) {
            guard let raw = Self.lookupSystemDictionary(for: displayWord) ?? Self.lookupSystemDictionary(for: cand.surfaceForm) else {
              return nil
            }
            return Self.extractFirstSystemDefinition(raw)
          }.value
          if let sysLine, !sysLine.isEmpty {
            meaning = sysLine
            sourceName = NSLocalizedString("System Dictionary", comment: "")
          }
        }

        let row = DialogueExtractedWordRowItem(
          id: canonical,
          word: displayWord,
          surfaceForm: cand.surfaceForm,
          phonetic: match?.entry.phonetic,
          partOfSpeech: match?.entry.pos ?? cand.inferredPartOfSpeech,
          meaning: (meaning?.isEmpty == false) ? meaning : nil,
          usageNote: nil,
          contextSentence: cand.contextSentence,
          sourceName: sourceName,
          matchResult: match,
          isAIExplanation: false,
          alreadyCollected: already
        )
        built.append(row)
        if !already {
          defaultSelection.insert(row.id)
        }
      }

      guard !Task.isCancelled else { return }
      await MainActor.run {
        guard !Task.isCancelled else { return }
        items = built
        selectedIds = defaultSelection
        isExtractingLocal = false
      }
    }
  }

  func runAIWordExtraction() {
    let trimmed = dialogueText.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return }
    aiTask?.cancel()
    isAnalyzingAI = true
    aiError = nil
    let candidateWords = items.map(\.word)

    aiTask = Task {
      do {
        let result = try await repository.aiEnrichmentService.extractAndExplainDialogueWithAI(
          text: trimmed,
          targetWords: candidateWords
        )
        guard !Task.isCancelled else { return }

        let sources = await MainActor.run { repository.lexiconSourceRepository.enabledLexiconDescriptors() }
        let existingKeys = await MainActor.run { Set(repository.vocabularyRepository.fetchAllVocabularies().map(\.word)) }
        let matcher = LexiconMatcher(store: Storage.shared.lexiconStore)

        var mergedByKey: [String: DialogueExtractedWordRowItem] = Dictionary(
          uniqueKeysWithValues: items.map { ($0.id, $0) }
        )
        var orderedKeys: [String] = items.map(\.id)

        for aiWord in result.words {
          let key = aiWord.word.lowercased()
          let match = sources.isEmpty ? nil : (try? await matcher.match(
            surfaceForm: aiWord.surfaceForm,
            lemma: aiWord.word,
            contextSentence: aiWord.contextSentence,
            sources: sources
          ))
          let canonical = (match?.entry.normalizedWord ?? key).lowercased()

          if var existingRow = mergedByKey[canonical] ?? mergedByKey[key] {
            existingRow.phonetic = existingRow.phonetic ?? aiWord.phonetic ?? match?.entry.phonetic
            existingRow.partOfSpeech = aiWord.partOfSpeech ?? existingRow.partOfSpeech ?? match?.entry.pos
            existingRow.meaning = aiWord.meaning
            existingRow.usageNote = aiWord.usageNote
            existingRow.contextSentence = aiWord.contextSentence ?? existingRow.contextSentence
            existingRow.sourceName = "DeepSeek AI"
            existingRow.isAIExplanation = true
            existingRow.matchResult = existingRow.matchResult ?? match
            mergedByKey[existingRow.id] = existingRow
          } else {
            let already = existingKeys.contains(canonical)
            let row = DialogueExtractedWordRowItem(
              id: canonical,
              word: aiWord.word,
              surfaceForm: aiWord.surfaceForm,
              phonetic: aiWord.phonetic ?? match?.entry.phonetic,
              partOfSpeech: aiWord.partOfSpeech ?? match?.entry.pos,
              meaning: aiWord.meaning,
              usageNote: aiWord.usageNote,
              contextSentence: aiWord.contextSentence,
              sourceName: "DeepSeek AI",
              matchResult: match,
              isAIExplanation: true,
              alreadyCollected: already
            )
            mergedByKey[canonical] = row
            orderedKeys.append(canonical)
          }
        }

        let updatedItems = orderedKeys.compactMap { mergedByKey[$0] }

        await MainActor.run {
          guard !Task.isCancelled else { return }
          topicSummary = result.topicSummary
          items = updatedItems
          if selectedIds.isEmpty {
            selectedIds = Set(updatedItems.filter { !$0.alreadyCollected }.map(\.id))
          }
          isAnalyzingAI = false
          aiError = nil
        }
      } catch {
        guard !Task.isCancelled else { return }
        await MainActor.run {
          isAnalyzingAI = false
          aiError = error.localizedDescription
        }
      }
    }
  }

  func saveSelectedWords() {
    let picked = items.filter { selectedIds.contains($0.id) }
    guard !picked.isEmpty else { return }

    var firstId: UUID?
    for item in picked {
      let vocab = repository.aiEnrichmentService.saveExtractedWordWithExplanation(
        word: item.word,
        surfaceForm: item.surfaceForm,
        contextSentence: item.contextSentence,
        matchResult: item.matchResult,
        fallbackMeaning: item.meaning,
        fallbackPhonetic: item.phonetic,
        fallbackPOS: item.partOfSpeech,
        fallbackNote: item.usageNote,
        sourceAppName: NSLocalizedString("Dialogue Word Extraction", comment: ""),
        isAIExplanation: item.isAIExplanation,
        deferSave: true
      )
      if firstId == nil {
        firstId = vocab.id
      }
    }

    guard repository.saveContext() else {
      aiError = repository.persistenceError
      return
    }
    speech.stop()
    onSaved(firstId)
    dismiss()
  }

  nonisolated private static func lookupSystemDictionary(for word: String) -> String? {
    let trimmed = word.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }
    let cfWord = trimmed as CFString
    let range = CFRange(location: 0, length: trimmed.utf16.count)
    guard let raw = DCSCopyTextDefinition(nil, cfWord, range)?.takeRetainedValue() as String? else {
      return nil
    }
    let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    return cleaned.isEmpty ? nil : cleaned
  }

  nonisolated private static func extractFirstSystemDefinition(_ raw: String) -> String? {
    let lines = raw
      .components(separatedBy: .newlines)
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }
    guard lines.count > 1 else { return lines.first }
    return lines.dropFirst().first(where: { line in
      line.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }
    }) ?? lines.dropFirst().first
  }
}

