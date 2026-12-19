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
    let secondaryText = LearningTheme.secondaryText(for: visualStyle)
    let primaryText = LearningTheme.primaryText(for: visualStyle)

    return VStack(alignment: .leading, spacing: 12) {
      HStack {
        Text("Contextual Example")
          .font(LearningFont.pt13Semibold)
          .foregroundStyle(accent)
        Text("\(vocabulary.captures.count)")
          .font(.caption.weight(.medium).monospacedDigit())
          .foregroundStyle(secondaryText)
        Spacer()
        if !showAddSentenceField {
          Button {
            withAnimation(LearningMotion.resolve(LearningMotion.disclosure, reduceMotion: reduceMotion)) {
              showAddSentenceField = true
            }
            isNewSentenceFocused = true
          } label: {
            Label("Add Original Sentence", systemImage: "plus")
              .font(.caption)
          }
          .buttonStyle(LearningGlassPillButtonStyle(tint: accent))
        }
      }

      if sortedCaptures.isEmpty {
        Text("No original sentence captured")
          .font(.caption)
          .foregroundStyle(secondaryText.opacity(0.75))
          .padding(.vertical, 2)
      } else {
        VStack(alignment: .leading, spacing: 0) {
          ForEach(Array(sortedCaptures.indices), id: \.self) { index in
            let capture = sortedCaptures[index]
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

            if index < sortedCaptures.count - 1 {
              Rectangle()
                .fill(LearningTheme.nestedOverlay(for: visualStyle, alpha: 0.055))
                .frame(height: LearningTheme.thinBorderWidth)
                .padding(.vertical, 4)
            }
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
                .strokeBorder(LearningTheme.controlSurfaceBorder(for: visualStyle, isFocused: isNewSentenceFocused), lineWidth: isNewSentenceFocused ? LearningTheme.hairlineWidth : LearningTheme.thinBorderWidth)
            )
            .onSubmit {
              submitNewSentence()
            }

          Button("Add") {
            submitNewSentence()
          }
          .buttonStyle(LearningGlassPillButtonStyle(tint: LearningTheme.adaptiveSlate(for: visualStyle)))
          .disabled(newSentenceText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

          Button("Cancel") {
            withAnimation(LearningMotion.resolve(LearningMotion.disclosure, reduceMotion: reduceMotion)) {
              newSentenceText = ""
              showAddSentenceField = false
            }
          }
          .buttonStyle(LearningGlassPillButtonStyle())
        }
        .transition(LearningMotion.edgeFadeTransition(edge: .top, reduceMotion: reduceMotion))
      }

      // 词库附带例句（轻量化内嵌展示）
      if !lexiconExamples.isEmpty {
        VStack(alignment: .leading, spacing: 8) {
          Text("Lexicon Example")
            .font(.caption2.weight(.semibold))
            .foregroundStyle(secondaryText.opacity(0.75))
            .padding(.top, 4)

          ForEach(Array(lexiconExamples.indices), id: \.self) { index in
            let item = lexiconExamples[index]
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
                  .foregroundStyle(secondaryText.opacity(0.75))

                Spacer()

                Button {
                  speech.toggleSpeak(item.sentence, accent: speech.preferredAccent, rate: SpeechSynthesizerService.normalRate, token: normalToken)
                } label: {
                  Image(systemName: playingNormal ? "stop.fill" : "speaker.wave.1")
                    .font(.caption2)
                    .foregroundStyle(playingNormal ? LearningTheme.adaptiveSlate(for: visualStyle) : secondaryText)
                }
                .buttonStyle(MarginPressButtonStyle())
                .accessibilityLabel(playingNormal ? "Stop Speaking" : "Speak at Normal Speed")

                Button {
                  speech.toggleSpeak(item.sentence, accent: speech.preferredAccent, rate: SpeechSynthesizerService.slowRate, token: slowToken)
                } label: {
                  Text(playingSlow ? "Stop" : "0.8×")
                    .font(LearningFont.pt10MediumMonospaced)
                    .foregroundStyle(playingSlow ? LearningTheme.adaptiveSlate(for: visualStyle) : secondaryText)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(
                      playingSlow
                        ? LearningTheme.accentBadgeFill(for: visualStyle)
                        : LearningTheme.controlSurfaceFill(for: visualStyle),
                      in: RoundedRectangle(cornerRadius: LearningTheme.microCornerRadius, style: .continuous)
                    )
                }
                .buttonStyle(MarginPressButtonStyle())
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
            .marginInsetSurface(cornerRadius: LearningTheme.itemCornerRadius, padding: 10)

            if index < lexiconExamples.count - 1 {
              Rectangle()
                .fill(LearningTheme.nestedOverlay(for: visualStyle, alpha: 0.05))
                .frame(height: LearningTheme.thinBorderWidth)
            }
          }
        }
      }
    }
  }

  // MARK: - 4. High-Frequency Collocations (Margin clickable audio pills)

  func collocationsSection(phrases: [String]) -> some View {
    let secondaryText = LearningTheme.secondaryText(for: visualStyle)
    return VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 6) {
        Text("High-Frequency Collocations")
          .font(.caption.weight(.semibold))
          .foregroundStyle(secondaryText)
        Text("\(phrases.count)")
          .font(.caption2.monospacedDigit())
          .foregroundStyle(secondaryText.opacity(0.7))
        Spacer()
        Text("Click to Pronounce")
          .font(.caption2)
          .foregroundStyle(secondaryText.opacity(0.7))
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
                .font(LearningFont.pt12p5Medium)
                .foregroundStyle(isPlaying ? accent : LearningTheme.primaryText(for: visualStyle))
                .lineLimit(1)
              Image(systemName: isPlaying ? "stop.fill" : "speaker.wave.1")
                .font(LearningFont.pt9p5Semibold)
                .foregroundStyle(isPlaying ? accent : secondaryText)
                .symbolEffect(.variableColor.iterative, isActive: isPlaying)
                .symbolEffectsRemoved(reduceMotion)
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
                    ? LearningTheme.sectionAccent(for: visualStyle).opacity(0.10)
                    : LearningTheme.nestedOverlay(for: visualStyle, alpha: 0.06),
                  lineWidth: LearningTheme.thinBorderWidth
                )
            )
          }
          .buttonStyle(MarginPressButtonStyle())
          .accessibilityLabel(isPlaying ? "Stop Speaking" : String(format: "Speak phrase: %@", String(describing: phrase)))
        }
      }
    }
  }

}
