import AppKit
import CoreServices.DictionaryServices
import Defaults
import SwiftUI
#if canImport(Translation)
import Translation
#endif

extension VocabularyDetailPane {
  // MARK: - 2B. Extracted Words & Per-Word Explanations (Unified Arc Liquid Glass)

  func extractedWordsSection(showTitleHeader: Bool) -> some View {
    let accent = LearningTheme.sectionAccent(for: visualStyle)
    let secondaryText = LearningTheme.secondaryText(for: visualStyle)
    let uncollectedItems = phraseBreakdowns.filter { existingVocabId(for: $0) == nil }

    return VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 8) {
        if showTitleHeader {
          Text(isSentence ? "Words in the Sentence (Choose Which to Collect)" : "Word Extraction & Per-Word Explanations")
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(accent)

          if !phraseBreakdowns.isEmpty {
            Text("(\(phraseBreakdowns.count))")
              .font(.system(size: 13, weight: .semibold).monospacedDigit())
              .foregroundStyle(accent)
          }
        }

        Spacer(minLength: 4)

        Button {
          flushDraftsImmediately()
          triggerAIEnrichment()
        } label: {
          if isEnrichingWithAI {
            HStack(spacing: 4) {
              ProgressView()
                .controlSize(.mini)
              Text("Analyzing…")
            }
          } else {
            Text("AI Word-by-Word Breakdown")
          }
        }
        .buttonStyle(LearningGlassPillButtonStyle(tint: LearningTheme.accentBadgeForeground(for: visualStyle)))
        .disabled(isEnrichingWithAI)

        if !uncollectedItems.isEmpty {
          Button(String(format: "Collect All (%@)", String(describing: uncollectedItems.count))) {
            saveAllBreakdownItems(uncollectedItems)
          }
          .buttonStyle(LearningGlassPillButtonStyle())
        }

        if extractableWords.count >= 2 {
          Button("Featured…") {
            flushDraftsImmediately()
            onRequestExtractWords()
          }
          .buttonStyle(LearningGlassPillButtonStyle())
        }
      }

      if phraseBreakdowns.isEmpty {
        HStack(spacing: 6) {
          ProgressView()
            .controlSize(.small)
          Text("Extracting words…")
            .font(.caption)
            .foregroundStyle(secondaryText)
        }
      } else {
        VStack(spacing: 0) {
          ForEach(phraseBreakdowns) { item in
            let existingId = existingVocabId(for: item)
            PhraseBreakdownRow(
              item: item,
              isCollected: existingId != nil,
              showsDivider: item.id != phraseBreakdowns.last?.id,
              speech: speech
            ) {
              if let existingId {
                onSelectVocabulary(existingId)
              } else {
                saveBreakdownItem(item)
              }
            }
          }
        }
      }
    }
  }

  func saveBreakdownItem(_ item: PhraseWordBreakdownItem) {
    saveAllBreakdownItems([item])
  }

  func saveAllBreakdownItems(_ items: [PhraseWordBreakdownItem]) {
    guard !items.isEmpty else { return }
    let primaryCap = vocabulary.primaryCapture ?? vocabulary.captures.first
    let defaultSentence = primaryCap?.contextSentence ?? vocabulary.displayWord
    let appName = primaryCap?.sourceAppName
    let bundleId = primaryCap?.sourceAppBundleId

    Task {
      let sources = repository.lexiconSourceRepository.enabledLexiconDescriptors()
      let matcher = LexiconMatcher(store: Storage.shared.lexiconStore)
      for item in items {
        let sentence = item.contextSentence ?? defaultSentence
        let match = sources.isEmpty ? nil : (try? await matcher.match(
          surfaceForm: item.surfaceWord,
          lemma: item.displayWord,
          contextSentence: sentence,
          sources: sources
        ))
        await MainActor.run {
          _ = repository.aiEnrichmentService.saveExtractedWordWithExplanation(
            word: item.displayWord,
            surfaceForm: item.surfaceWord,
            contextSentence: sentence,
            matchResult: match,
            fallbackMeaning: item.meaning,
            fallbackPhonetic: item.phonetic,
            fallbackPOS: item.partOfSpeech,
            fallbackNote: item.usageNote,
            fallbackSourceName: item.sourceName,
            sourceAppName: appName,
            sourceAppBundleId: bundleId,
            isAIExplanation: item.isAIExplanation
          )
        }
      }
    }
  }

  @ViewBuilder
  var personalNoteSection: some View {
    let hasNote = !noteDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    let secondaryText = LearningTheme.secondaryText(for: visualStyle)
    let accent = LearningTheme.adaptiveSlate(for: colorScheme)

    if hasNote || isEditingNote {
      VStack(alignment: .leading, spacing: 4) {
        HStack {
          Text("Mnemonic / Notes")
            .font(.caption2.weight(.semibold))
            .foregroundStyle(secondaryText.opacity(0.75))
          Spacer()
          if isEditingNote {
            Button("Done") {
              withAnimation(LearningMotion.resolve(LearningMotion.disclosure, reduceMotion: reduceMotion)) {
                flushDraftsImmediately()
                isNoteFieldFocused = false
                if noteDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                  isEditingNote = false
                }
              }
            }
            .buttonStyle(LearningGlassPillButtonStyle(tint: accent))
          }
        }

        TextField("Record mnemonics, collocations or easily confused words…", text: $noteDraft, axis: .vertical)
          .textFieldStyle(.plain)
          .font(.callout)
          .focused($isNoteFieldFocused)
          .onChange(of: noteDraft) { _, _ in
            scheduleDebouncedSave()
          }
      }
      .padding(11)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(
        LearningTheme.nestedSurfaceFill(for: visualStyle),
        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
      )
      .overlay(
        RoundedRectangle(cornerRadius: 10, style: .continuous)
          .strokeBorder(LearningTheme.nestedSurfaceBorder(for: visualStyle), lineWidth: LearningTheme.thinBorderWidth)
      )
      .transition(.opacity)
    } else {
      Button {
        withAnimation(LearningMotion.resolve(LearningMotion.disclosure, reduceMotion: reduceMotion)) {
          isEditingNote = true
        }
        isNoteFieldFocused = true
      } label: {
        HStack(spacing: 5) {
          Image(systemName: "plus")
            .font(.system(size: 10, weight: .semibold))
          Text("Add Mnemonic / Notes")
            .font(.caption)
        }
        .foregroundStyle(secondaryText)
      }
      .buttonStyle(MarginPressButtonStyle())
    }
  }
}

/// Keeps the row's nested SwiftUI layout inside its own body when ForEach updates.
private struct PhraseBreakdownRow: View {
  let item: PhraseWordBreakdownItem
  let isCollected: Bool
  let showsDivider: Bool
  let speech: SpeechSynthesizerService
  let onOpenOrSave: () -> Void

  @Environment(\.learningVisualStyle) private var visualStyle
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var isHovered = false

  var body: some View {
    let accent = LearningTheme.sectionAccent(for: visualStyle)
    let secondaryText = LearningTheme.secondaryText(for: visualStyle)
    let primaryText = LearningTheme.primaryText(for: visualStyle)
    let speakToken = "phrase-part:\(item.id)"
    let isPlaying = speech.isPlaying(token: speakToken)

    VStack(spacing: 0) {
      HStack(alignment: .center, spacing: 12) {
        VStack(alignment: .leading, spacing: 4) {
          WrappingFlowLayout(horizontalSpacing: 6, verticalSpacing: 3) {
            Text(item.displayWord)
              .font(.system(size: 14, weight: .semibold))
              .foregroundStyle(primaryText)
              .textSelection(.enabled)

            if item.surfaceWord.caseInsensitiveCompare(item.displayWord) != .orderedSame {
              Text("(\(item.surfaceWord))")
                .font(.caption2)
                .foregroundStyle(secondaryText.opacity(0.75))
            }

            if let p = item.phonetic, !p.isEmpty {
              Text("/\(VocabularyDetailPane.compactPhonetic(p))/")
                .font(.caption)
                .foregroundStyle(secondaryText)
            }

            let wordMeta = [item.partOfSpeech, item.sourceName]
              .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
              .filter { !$0.isEmpty }
            if !wordMeta.isEmpty {
              Text(wordMeta.joined(separator: " · "))
                .font(.caption)
                .foregroundStyle(secondaryText)
            }
          }

          if let m = item.meaning, !m.isEmpty {
            Text(m)
              .font(.callout)
              .foregroundStyle(primaryText.opacity(0.86))
              .lineLimit(3)
              .fixedSize(horizontal: false, vertical: true)
              .textSelection(.enabled)
          } else {
            Text("Not in the local lexicon")
              .font(.caption)
              .foregroundStyle(secondaryText.opacity(0.7))
          }

          if let note = item.usageNote, !note.isEmpty {
            Text(note)
              .font(.caption)
              .foregroundStyle(secondaryText)
              .fixedSize(horizontal: false, vertical: true)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)

        HStack(spacing: 6) {
          Button {
            speech.toggleSpeak(
              item.displayWord,
              accent: speech.preferredAccent,
              rate: SpeechSynthesizerService.normalRate,
              token: speakToken
            )
          } label: {
            Image(systemName: isPlaying ? "stop.fill" : "speaker.wave.2")
              .font(.caption)
              .foregroundStyle(isPlaying ? accent : secondaryText)
              .frame(width: 24, height: 24)
          }
          .buttonStyle(MarginPressButtonStyle())
          .accessibilityLabel(String(format: "Speak %@", String(describing: item.displayWord)))

          Button(action: onOpenOrSave) {
            Image(systemName: isCollected ? "checkmark" : "plus")
              .font(.caption.weight(.semibold))
              .foregroundStyle(LearningTheme.accentBadgeForeground(for: visualStyle))
              .frame(width: 26, height: 24)
              .background(
                LearningTheme.accentBadgeFill(for: visualStyle, isHovered: isHovered),
                in: .rect(cornerRadius: 6)
              )
              .overlay {
                RoundedRectangle(cornerRadius: 6)
                  .strokeBorder(
                    LearningTheme.accentBadgeBorder(for: visualStyle, isHovered: isHovered),
                    lineWidth: LearningTheme.thinBorderWidth
                  )
              }
              .contentShape(.rect(cornerRadius: 6))
          }
          .buttonStyle(MarginPressButtonStyle())
          .accessibilityLabel(
            isCollected ? String(format: "View “%@” in Vocabulary", String(describing: item.displayWord)) : String(format: "Collect “%@”", String(describing: item.displayWord))
          )
        }
      }
      .padding(.vertical, 11)

      if showsDivider {
        Rectangle()
          .fill(LearningTheme.hairline(for: visualStyle))
          .frame(height: LearningTheme.thinBorderWidth)
      }
    }
    .onHover { hovering in
      withAnimation(LearningMotion.resolve(LearningMotion.hover, reduceMotion: reduceMotion)) {
        isHovered = hovering
      }
    }
  }
}
