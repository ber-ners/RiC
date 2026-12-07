import AppKit
import CoreServices.DictionaryServices
import Defaults
import SwiftUI
#if canImport(Translation)
import Translation
#endif

extension VocabularyDetailPane {
  // MARK: - 3. Context Sentences & Lexicon Examples (De-boxed Quote Rows)

  var contextSentencesSection: some View {
    let accent = LearningTheme.sectionAccent(for: visualStyle)

    return VStack(alignment: .leading, spacing: 12) {
      HStack {
        Text("Contextual Example")
          .font(.system(size: 13, weight: .semibold))
          .foregroundStyle(accent)
        Text("\(vocabulary.captures.count)")
          .font(.caption.weight(.medium).monospacedDigit())
          .foregroundStyle(Color.primary.opacity(0.55))
        Spacer()
        if !showAddSentenceField {
          Button {
            withAnimation(LearningMotion.resolve(LearningMotion.snappy, reduceMotion: reduceMotion)) {
              showAddSentenceField = true
            }
            isNewSentenceFocused = true
          } label: {
            Label("Add Original Sentence", systemImage: "plus")
              .font(.caption)
          }
          .buttonStyle(.plain)
          .foregroundStyle(accent)
        }
      }

      if sortedCaptures.isEmpty {
        Text("No original sentence captured")
          .font(.caption)
          .foregroundStyle(.tertiary)
          .padding(.vertical, 2)
      } else {
        VStack(alignment: .leading, spacing: 10) {
          ForEach(sortedCaptures, id: \.id) { capture in
            let isHighlightedDayCapture = highlightedDay.map { calendar.isDate(capture.capturedAt, inSameDayAs: $0) } ?? false
            CaptureSentenceCardRow(
              vocabulary: vocabulary,
              capture: capture,
              isPrimary: vocabulary.primaryCaptureId == capture.id,
              isHighlightedDay: isHighlightedDayCapture,
              onTogglePrimary: {
                if vocabulary.primaryCaptureId == capture.id {
                  vocabulary.primaryCaptureId = nil
                } else {
                  vocabulary.primaryCaptureId = capture.id
                }
                repository.saveContext()
              },
              onDelete: {
                repository.vocabularyRepository.deleteCapture(capture, from: vocabulary)
              }
            )
          }
        }
      }

      if showAddSentenceField {
        HStack(spacing: 8) {
          TextField(String(format: "Type or paste a sentence containing “%@”…", String(describing: vocabulary.displayWord)), text: $newSentenceText)
            .textFieldStyle(.plain)
            .font(.subheadline)
            .focused($isNewSentenceFocused)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(LearningTheme.controlSurfaceFill(for: visualStyle), in: RoundedRectangle(cornerRadius: LearningTheme.itemCornerRadius, style: .continuous))
            .overlay(
              RoundedRectangle(cornerRadius: LearningTheme.itemCornerRadius, style: .continuous)
                .strokeBorder(LearningTheme.sectionAccent(for: visualStyle).opacity(0.50), lineWidth: 1)
            )
            .onSubmit {
              submitNewSentence()
            }

          Button("Add") {
            submitNewSentence()
          }
          .buttonStyle(LearningGlassPillButtonStyle(tint: LearningTheme.adaptiveSlate(for: colorScheme)))
          .disabled(newSentenceText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

          Button("Cancel") {
            withAnimation(LearningMotion.resolve(LearningMotion.snappy, reduceMotion: reduceMotion)) {
              newSentenceText = ""
              showAddSentenceField = false
            }
          }
          .buttonStyle(LearningGlassPillButtonStyle())
        }
        .transition(.opacity.combined(with: .move(edge: .top)))
      }

      // 词库附带例句（轻量化内嵌展示）
      if !lexiconExamples.isEmpty {
        VStack(alignment: .leading, spacing: 8) {
          Text("Lexicon Example")
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.tertiary)
            .padding(.top, 4)

          ForEach(lexiconExamples, id: \.sentence) { item in
            let alreadyAdded = addedExampleSentences.contains(item.sentence.lowercased())
              || vocabulary.captures.contains { $0.contextSentence?.caseInsensitiveCompare(item.sentence) == .orderedSame }
            let normalToken = "lexicon-ex:\(item.sentence.hashValue):normal"
            let slowToken = "lexicon-ex:\(item.sentence.hashValue):slow"
            let playingNormal = speech.isPlaying(token: normalToken)
            let playingSlow = speech.isPlaying(token: slowToken)

            VStack(alignment: .leading, spacing: 5) {
              HighlightedSentenceText(
                sentence: item.sentence,
                targetWord: vocabulary.displayWord,
                surfaceForm: vocabulary.displayWord,
                font: .callout,
                lineSpacing: 4
              )

              HStack(spacing: 8) {
                Text(item.sourceName)
                  .font(.caption2)
                  .foregroundStyle(.tertiary)

                Spacer()

                Button {
                  speech.toggleSpeak(item.sentence, accent: speech.preferredAccent, rate: SpeechSynthesizerService.normalRate, token: normalToken)
                } label: {
                  Image(systemName: playingNormal ? "stop.fill" : "speaker.wave.1")
                    .font(.caption2)
                    .foregroundStyle(playingNormal ? LearningTheme.adaptiveSlate(for: colorScheme) : .secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(playingNormal ? "Stop Speaking" : "Speak at Normal Speed")

                Button {
                  speech.toggleSpeak(item.sentence, accent: speech.preferredAccent, rate: SpeechSynthesizerService.slowRate, token: slowToken)
                } label: {
                  Text(playingSlow ? "Stop" : "0.8×")
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(playingSlow ? LearningTheme.adaptiveSlate(for: colorScheme) : .secondary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(
                      playingSlow ? LearningTheme.adaptiveSlate(for: colorScheme).opacity(0.14) : Color.primary.opacity(0.05),
                      in: RoundedRectangle(cornerRadius: 4, style: .continuous)
                    )
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Slow Speech")

                Button {
                  repository.vocabularyRepository.addContextSentence(item.sentence, to: vocabulary)
                  addedExampleSentences.insert(item.sentence.lowercased())
                } label: {
                  Label(alreadyAdded ? "Added" : "Save as Original Sentence", systemImage: alreadyAdded ? "checkmark" : "plus")
                    .font(.caption2)
                }
                .buttonStyle(LearningGlassPillButtonStyle(tint: alreadyAdded ? LearningTheme.accent : nil))
                .disabled(alreadyAdded)
              }
            }
            .padding(10)
            .background(
              Color.primary.opacity(colorScheme == .dark ? 0.04 : 0.025),
              in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
          }
        }
      }
    }
  }

  // MARK: - 4. High-Frequency Collocations (Option B Core — Clickable Audio Pills)

  func collocationsSection(phrases: [String]) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 6) {
        Text("High-Frequency Collocations")
          .font(.caption.weight(.semibold))
          .foregroundStyle(.secondary)
        Text("\(phrases.count)")
          .font(.caption2.monospacedDigit())
          .foregroundStyle(.tertiary)
        Spacer()
        Text("Click to Pronounce")
          .font(.caption2)
          .foregroundStyle(.tertiary)
      }

      WrappingFlowLayout(horizontalSpacing: 8, verticalSpacing: 8) {
        ForEach(phrases, id: \.self) { phrase in
          let token = "collocation:\(vocabulary.id.uuidString):\(phrase.lowercased())"
          let isPlaying = speech.isPlaying(token: token)

          Button {
            speech.toggleSpeak(
              phrase,
              accent: speech.preferredAccent,
              rate: SpeechSynthesizerService.normalRate,
              token: token
            )
          } label: {
            let accent = LearningTheme.sectionAccent(for: visualStyle)
            HStack(spacing: 5) {
              Text(phrase)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(isPlaying ? accent : .primary)
                .lineLimit(1)
              Image(systemName: isPlaying ? "stop.fill" : "speaker.wave.1")
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(isPlaying ? accent : .secondary)
                .symbolEffect(.variableColor.iterative, isActive: isPlaying)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5.5)
            .background(
              isPlaying
                ? LearningTheme.accentBadgeFill(for: visualStyle)
                : LearningTheme.controlSurfaceFill(for: visualStyle),
              in: RoundedRectangle(cornerRadius: 7, style: .continuous)
            )
            .overlay(
              RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(
                  isPlaying
                    ? LearningTheme.accentBadgeBorder(for: visualStyle)
                    : LearningTheme.controlSurfaceBorder(for: visualStyle),
                  lineWidth: 0.75
                )
            )
          }
          .buttonStyle(.plain)
          .accessibilityLabel(isPlaying ? "Stop Speaking" : String(format: "Speak phrase: %@", String(describing: phrase)))
        }
      }
    }
  }

}
