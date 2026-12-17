import AppKit
import CoreServices.DictionaryServices
import Defaults
import SwiftUI
#if canImport(Translation)
import Translation
#endif

extension VocabularyDetailPane {
  // MARK: - 2. Meaning, Match & Personal Note (Editorial Reading Flow)

  var meaningAndNoteSection: some View {
    let hasMeaning = !meaningDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    let accent = LearningTheme.sectionAccent(for: visualStyle)
    let secondaryText = LearningTheme.secondaryText(for: visualStyle)
    let primaryText = LearningTheme.primaryText(for: visualStyle)

    return VStack(alignment: .leading, spacing: 12) {
      HStack(spacing: 8) {
        Text(isSentence ? "Full-Sentence Definition" : "Core Definition")
          .font(.system(size: 13, weight: .semibold))
          .foregroundStyle(accent)

        Spacer()

        if hasMeaning {
          Button {
            triggerAIEnrichment()
          } label: {
            if isEnrichingWithAI {
              HStack(spacing: 4) {
                ProgressView()
                  .controlSize(.mini)
                Text("Analyzing…")
              }
            } else {
              Label(vocabulary.aiEnrichedAt != nil ? "Re-Analyze with AI" : "AI Analysis", systemImage: "sparkles")
            }
          }
          .buttonStyle(LearningGlassPillButtonStyle(tint: accent))
          .disabled(isEnrichingWithAI)
        }

        if vocabulary.resolvedMatchStatus == .unmatched && hasMeaning {
          Button("Match Lexicon") {
            flushDraftsImmediately()
            onRequestManualBind()
          }
          .buttonStyle(LearningGlassPillButtonStyle())
        } else if vocabulary.resolvedMatchStatus != .unmatched {
          Button("Switch Match") {
            flushDraftsImmediately()
            onRequestManualBind()
          }
          .buttonStyle(LearningGlassPillButtonStyle())
        }

        Button(isEditingMeaning ? "Done" : "Edit") {
          withAnimation(LearningMotion.resolve(LearningMotion.disclosure, reduceMotion: reduceMotion)) {
            if isEditingMeaning {
              flushDraftsImmediately()
              isMeaningFieldFocused = false
              isEditingMeaning = false
            } else {
              isEditingMeaning = true
              isMeaningFieldFocused = true
            }
          }
        }
        .buttonStyle(LearningGlassPillButtonStyle(tint: accent))
      }

      if isEditingMeaning {
        TextEditor(text: $meaningDraft)
          .font(.body)
          .scrollContentBackground(.hidden)
          .scrollIndicators(.hidden)
          .focused($isMeaningFieldFocused)
          .frame(minHeight: 72, maxHeight: 160)
          .padding(8)
          .background(LearningTheme.controlSurfaceFill(for: visualStyle), in: RoundedRectangle(cornerRadius: LearningTheme.itemCornerRadius, style: .continuous))
          .overlay(
            RoundedRectangle(cornerRadius: LearningTheme.itemCornerRadius, style: .continuous)
              .strokeBorder(LearningTheme.controlSurfaceBorder(for: visualStyle, isFocused: true), lineWidth: LearningTheme.hairlineWidth)
          )
          .onChange(of: meaningDraft) { _, _ in
            scheduleDebouncedSave()
          }
      } else if hasMeaning {
        FormattedMeaningText(
          meaning: meaningDraft,
          font: .system(size: 16, weight: .semibold),
          lineSpacing: 5.5
        )

        if let breakdown = vocabulary.aiMorphologyBreakdown?.trimmingCharacters(in: .whitespacesAndNewlines),
           !breakdown.isEmpty {
          if visualStyle.isDarkCanvas {
            HStack(alignment: .top, spacing: 6) {
              Text(String(format: "✦ %@: %@", String(describing: isSentence ? "Sentence Pattern" : "Word Structure"), String(describing: breakdown)))
                .font(.callout)
                .lineSpacing(4)
                .foregroundStyle(primaryText.opacity(0.82))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
              LearningTheme.nestedSurfaceFill(for: visualStyle),
              in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .overlay(
              RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(LearningTheme.nestedSurfaceBorder(for: visualStyle), lineWidth: LearningTheme.thinBorderWidth)
            )
          } else {
            Text(String(format: "%@: %@", String(describing: isSentence ? "Sentence Pattern" : "Word Structure"), String(describing: breakdown)))
              .font(.callout)
              .lineSpacing(4.5)
              .foregroundStyle(secondaryText)
              .textSelection(.enabled)
              .fixedSize(horizontal: false, vertical: true)
          }
        }

        if let err = aiEnrichError, !isEnrichingWithAI {
          Label(err, systemImage: "exclamationmark.triangle.fill")
            .font(.caption)
            .foregroundStyle(LearningTheme.coral)
        }
      } else if vocabulary.resolvedMatchStatus != .unmatched {
        Text("No definition yet")
          .font(.callout)
          .foregroundStyle(secondaryText.opacity(0.7))
      }

      if vocabulary.resolvedMatchStatus == .unmatched && !hasMeaning {
        unmatchedCandidateSection
      }

      personalNoteSection
        .padding(.top, 2)
    }
  }

  var unmatchedCandidateSection: some View {
    let hasConfiguredAI = apiKeyStore.hasConfiguredKey
    let slateColor = LearningTheme.adaptiveSlate(for: visualStyle)
    let secondaryText = LearningTheme.secondaryText(for: visualStyle)
    let primaryText = LearningTheme.primaryText(for: visualStyle)

    return VStack(alignment: .leading, spacing: 10) {
      // 顶部精简操作条：Margin 玻璃胶囊
      WrappingFlowLayout(horizontalSpacing: 6, verticalSpacing: 6) {
        Text(isSentence ? "No full-sentence definition yet. Get an offline translation or AI analysis." : (phraseBreakdowns.isEmpty ? "No local dictionary definition" : "Phrase Breakdown & Definition Fill-In"))
          .font(.caption.weight(.medium))
          .foregroundStyle(secondaryText)
          .padding(.trailing, 4)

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
            Label("AI Definition", systemImage: "sparkles")
          }
        }
        .buttonStyle(LearningGlassPillButtonStyle(tint: hasConfiguredAI ? LearningTheme.indigo : nil))
        .disabled(isEnrichingWithAI)

        #if canImport(Translation)
        if #available(macOS 15.0, *) {
          Button {
            offlineTranslationError = nil
            isAutoOfflineTranslation = false
            isTranslatingOffline = true
            offlineTranslationTriggerId = UUID()
          } label: {
            if isTranslatingOffline {
              HStack(spacing: 4) {
                ProgressView()
                  .controlSize(.mini)
                Text("Translating…")
              }
            } else {
              Label("Offline Translation", systemImage: "translate")
            }
          }
          .buttonStyle(LearningGlassPillButtonStyle())
          .disabled(isTranslatingOffline)
        }
        #endif

        if !isSentence {
          Button("Match Lexicon…") {
            flushDraftsImmediately()
            onRequestManualBind()
          }
          .buttonStyle(LearningGlassPillButtonStyle())
        }
      }

      if isEnrichingWithAI {
        HStack(spacing: 6) {
          ProgressView()
            .controlSize(.small)
          Text(String(format: "Requesting DeepSeek analysis of “%@”…", String(describing: vocabulary.displayWord)))
            .font(.caption)
            .foregroundStyle(secondaryText)
        }
      } else if let err = aiEnrichError {
        Label(err, systemImage: err.contains("API Key") ? "info.circle" : "exclamationmark.triangle.fill")
          .font(.caption)
          .foregroundStyle(err.contains("API Key") ? AnyShapeStyle(secondaryText) : AnyShapeStyle(LearningTheme.coral))
      }

      // 兜底 1：Apple 系统离线翻译结果（macOS 15+）
      if let translated = offlineTranslationResult, !translated.isEmpty {
        HStack(alignment: .center, spacing: 10) {
          VStack(alignment: .leading, spacing: 3) {
            SubtleTagPill("System Offline Translation", tint: LearningTheme.softBlue, systemImage: "translate")
            Text(translated)
              .font(.callout)
              .foregroundStyle(primaryText)
              .textSelection(.enabled)
          }
          Spacer(minLength: 6)
          Button("Adopt as Core Definition") {
            repository.vocabularyRepository.applyFallbackMeaning(translated, sourceName: NSLocalizedString("System Offline Translation", comment: ""), to: vocabulary)
            meaningDraft = vocabulary.meaning ?? translated
          }
          .buttonStyle(LearningGlassPillButtonStyle(tint: slateColor))
        }
        .arcGlassCard(cornerRadius: LearningTheme.itemCornerRadius, padding: 10)
      } else if let transErr = offlineTranslationError {
        Text(transErr)
          .font(.caption)
          .foregroundStyle(secondaryText)
      }

      // 兜底 2：macOS 系统词典速览提权
      if let dictPreview = systemDictionaryPreview {
        HStack(alignment: .top, spacing: 10) {
          VStack(alignment: .leading, spacing: 4) {
            SubtleTagPill("macOS Dictionary", tint: LearningTheme.softBlue, systemImage: "book.closed")
            Text(dictPreview)
              .font(.caption)
              .lineSpacing(3)
              .foregroundStyle(primaryText.opacity(0.88))
              .lineLimit(3)
              .textSelection(.enabled)
          }
          Spacer(minLength: 6)
          Button("Adopt as Core Definition") {
            repository.vocabularyRepository.applyFallbackMeaning(dictPreview, sourceName: NSLocalizedString("System Dictionary", comment: ""), to: vocabulary)
            meaningDraft = vocabulary.meaning ?? dictPreview
          }
          .buttonStyle(LearningGlassPillButtonStyle(tint: slateColor))
        }
        .arcGlassCard(cornerRadius: LearningTheme.itemCornerRadius, padding: 10)
      }

      // 兜底 4：本地词库近似候选
      if isLoadingCandidates {
        HStack(spacing: 6) {
          ProgressView()
            .controlSize(.small)
          Text("Searching local lexicon…")
            .font(.caption)
            .foregroundStyle(secondaryText)
        }
        .padding(.vertical, 2)
      } else if !matchCandidates.isEmpty {
        VStack(spacing: 6) {
          ForEach(matchCandidates.prefix(3), id: \.entry.id) { item in
            let speakToken = "candidate:\(item.entry.id)"
            let isPlaying = speech.isPlaying(token: speakToken)
            HStack(alignment: .center, spacing: 8) {
              VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                  Text(item.entry.word)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(primaryText)
                  if let p = item.entry.phonetic, !p.isEmpty {
                    Text("/\(Self.compactPhonetic(p))/")
                      .font(.caption2)
                      .foregroundStyle(secondaryText)
                  }
                  SubtleTagPill(item.sourceName, tint: LearningTheme.softBlue)
                }
                if let m = item.entry.meaning, !m.isEmpty {
                  Text(m.replacingOccurrences(of: "\n", with: " "))
                    .font(.caption)
                    .foregroundStyle(secondaryText)
                    .lineLimit(2)
                }
              }

              Spacer(minLength: 6)

              Button {
                speech.toggleSpeak(item.entry.word, accent: speech.preferredAccent, rate: SpeechSynthesizerService.normalRate, token: speakToken)
              } label: {
                Image(systemName: isPlaying ? "stop.fill" : "speaker.wave.1")
                  .font(.caption)
                  .foregroundStyle(isPlaying ? slateColor : secondaryText)
              }
              .buttonStyle(MarginPressButtonStyle())
              .accessibilityLabel("Preview Pronunciation")

              Button("One-Tap Bind") {
                repository.vocabularyRepository.bindLexiconEntry(item.entry, sourceName: item.sourceName, to: vocabulary)
                meaningDraft = vocabulary.meaning ?? ""
              }
              .buttonStyle(LearningGlassPillButtonStyle(tint: slateColor))
            }
            .arcGlassCard(cornerRadius: LearningTheme.itemCornerRadius, padding: 10)
          }
        }
      }
    }
    .arcGlassCard(cornerRadius: LearningTheme.cardCornerRadius, padding: 12)
  }

}
