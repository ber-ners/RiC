import AppKit
import CoreServices.DictionaryServices
import Defaults
import SwiftUI
#if canImport(Translation)
import Translation
#endif

extension VocabularyDetailPane {
  // MARK: - 5. Related & Word-Family Comparison Table (Option B Core)

  var relatedWordsSection: some View {
    let collectedMap = collectedVocabByNormalizedWord
    let secondaryText = LearningTheme.secondaryText(for: visualStyle)
    let primaryText = LearningTheme.primaryText(for: visualStyle)
    let accent = LearningTheme.adaptiveSlate(for: visualStyle)

    return VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 6) {
        Text("Word Family & Related Words")
          .font(.caption.weight(.semibold))
          .foregroundStyle(secondaryText)
        Text("\(relatedWords.count)")
          .font(.caption2.monospacedDigit())
          .foregroundStyle(secondaryText.opacity(0.7))
        Spacer()
      }

      VStack(spacing: 0) {
        // 表头
        HStack(spacing: 12) {
          Text("Entry")
            .frame(width: 155, alignment: .leading)
          Text("Core Definition")
            .frame(maxWidth: .infinity, alignment: .leading)
          Text("Actions")
            .frame(width: 56, alignment: .trailing)
        }
        .font(.caption2.weight(.semibold))
        .foregroundStyle(secondaryText.opacity(0.75))
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(LearningTheme.nestedOverlay(for: visualStyle, alpha: 0.04))

        Rectangle()
          .fill(LearningTheme.nestedOverlay(for: visualStyle, alpha: 0.06))
          .frame(height: LearningTheme.thinBorderWidth)

        ForEach(Array(relatedWords.enumerated()), id: \.element.id) { index, item in
          let existingId = collectedMap[item.entry.normalizedWord.lowercased()]
          let speakToken = "related:\(item.entry.id)"
          let isPlaying = speech.isPlaying(token: speakToken)

          HStack(alignment: .center, spacing: 12) {
            HStack(spacing: 5) {
              Text(item.word)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(primaryText)
                .lineLimit(1)

              if let pos = item.pos, !pos.isEmpty {
                Text(pos)
                  .font(.system(size: 10, weight: .medium, design: .monospaced))
                  .foregroundStyle(secondaryText)
              }

              Spacer(minLength: 2)

              Button {
                speech.toggleSpeak(
                  item.word,
                  accent: speech.preferredAccent,
                  rate: SpeechSynthesizerService.normalRate,
                  token: speakToken
                )
              } label: {
                Image(systemName: isPlaying ? "stop.fill" : "speaker.wave.1")
                  .font(.system(size: 10))
                  .foregroundStyle(isPlaying ? accent : secondaryText.opacity(0.75))
              }
              .buttonStyle(MarginPressButtonStyle())
              .accessibilityLabel(String(format: "Speak %@", String(describing: item.word)))
            }
            .frame(width: 155, alignment: .leading)

            Text(item.meaning)
              .font(.caption)
              .foregroundStyle(secondaryText)
              .lineLimit(2)
              .frame(maxWidth: .infinity, alignment: .leading)

            Group {
              if let existingId {
                Button("View") {
                  onSelectVocabulary(existingId)
                }
                .buttonStyle(MarginPressButtonStyle())
                .font(.caption.weight(.medium))
                .foregroundStyle(accent)
              } else {
                Button("+ Collect") {
                  let match = LexiconMatchResult(
                    entry: item.entry,
                    sourceName: item.sourceName,
                    strategy: .exactSurface
                  )
                  let created = repository.vocabularyRepository.addManualVocabulary(
                    word: item.entry.word,
                    surfaceForm: item.entry.word,
                    contextSentence: "",
                    matchResult: match
                  )
                  if repository.persistenceError == nil { onSelectVocabulary(created.id) }
                }
                .buttonStyle(MarginPressButtonStyle())
                .font(.caption.weight(.medium))
                .foregroundStyle(secondaryText)
              }
            }
            .frame(width: 56, alignment: .trailing)
          }
          .padding(.horizontal, 12)
          .padding(.vertical, 9)

          if index < relatedWords.count - 1 {
            Rectangle()
              .fill(LearningTheme.nestedOverlay(for: visualStyle, alpha: 0.04))
              .frame(height: LearningTheme.thinBorderWidth)
              .padding(.leading, 12)
          }
        }
      }
      .background(
        LearningTheme.nestedOverlay(for: visualStyle, alpha: 0.035),
        in: RoundedRectangle(cornerRadius: LearningTheme.itemCornerRadius, style: .continuous)
      )
      .overlay(
        RoundedRectangle(cornerRadius: LearningTheme.itemCornerRadius, style: .continuous)
          .strokeBorder(LearningTheme.nestedOverlay(for: visualStyle, alpha: 0.055), lineWidth: LearningTheme.thinBorderWidth)
      )
    }
  }

  // MARK: - 6. Structured macOS System Dictionary (De-boxed)

  func systemDictionarySection(formattedLines: [String]) -> some View {
    let visibleLines = isSystemDictionaryExpanded ? formattedLines : Array(formattedLines.prefix(3))
    let canExpand = formattedLines.count > 3
    let secondaryText = LearningTheme.secondaryText(for: visualStyle)
    let primaryText = LearningTheme.primaryText(for: visualStyle)

    return VStack(alignment: .leading, spacing: 8) {
      HStack {
        Text("System Dictionary Detailed Definition")
          .font(.caption.weight(.semibold))
          .foregroundStyle(secondaryText)
        Spacer()
        Button("Open in Dictionary") {
          openSystemDictionaryApp()
        }
        .buttonStyle(LearningGlassPillButtonStyle(tint: LearningTheme.sectionAccent(for: visualStyle)))
      }

      VStack(alignment: .leading, spacing: 6) {
        ForEach(Array(visibleLines.enumerated()), id: \.offset) { _, line in
          Text(line)
            .font(.callout)
            .lineSpacing(3.5)
            .foregroundStyle(primaryText.opacity(0.88))
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)

      if canExpand {
        Button(isSystemDictionaryExpanded ? "Collapse" : String(format: "Expand All %@ Definitions", String(describing: formattedLines.count))) {
          withAnimation(LearningMotion.resolve(LearningMotion.disclosure, reduceMotion: reduceMotion)) {
            isSystemDictionaryExpanded.toggle()
          }
        }
        .buttonStyle(LearningGlassPillButtonStyle(tint: LearningTheme.sectionAccent(for: visualStyle)))
      }
    }
  }

  // MARK: - 7. Folded Learning Archive & FSRS Data (De-boxed Footer)

  func learningArchiveExpandedContent(showHeader: Bool) -> some View {
    let sortedLogs = vocabulary.reviewLogs.sorted { $0.reviewedAt > $1.reviewedAt }
    let secondaryText = LearningTheme.secondaryText(for: visualStyle)

    return VStack(alignment: .leading, spacing: 12) {
      if showHeader {
        HStack(spacing: 8) {
          Text("Learning Profile & Memory Data")
            .font(.caption.weight(.semibold))
            .foregroundStyle(LearningTheme.sectionAccent(for: visualStyle))
          Spacer()
          Text(String(format: "%@ · encountered %@ times · reviewed %@ times", String(describing: vocabulary.resolvedFSRSState.displayName), String(describing: vocabulary.encounterCount), String(describing: vocabulary.reps)))
            .font(.caption2.monospacedDigit())
            .foregroundStyle(secondaryText.opacity(0.75))
        }
      }

      HStack(spacing: 20) {
        archiveStatItem(NSLocalizedString("Stage", comment: ""), vocabulary.resolvedFSRSState.displayName)
        archiveStatItem(NSLocalizedString("Stability S", comment: ""), String(format: NSLocalizedString("%.1f days", comment: ""), vocabulary.stability))
        archiveStatItem(NSLocalizedString("Difficulty D", comment: ""), String(format: "%.1f", vocabulary.difficulty))
        archiveStatItem(NSLocalizedString("Review / Forgot", comment: ""), "\(vocabulary.reps) / \(vocabulary.lapses)")
        archiveStatItem(NSLocalizedString("Next Due", comment: ""), vocabulary.dueAt.formatted(date: .abbreviated, time: .shortened))
      }
      .frame(maxWidth: .infinity, alignment: .leading)

      HStack(spacing: 20) {
        archiveStatItem(NSLocalizedString("Total Encounters", comment: ""), String(format: "%@ encounters", String(describing: vocabulary.encounterCount)))
        archiveStatItem(NSLocalizedString("First Capture", comment: ""), vocabulary.createdAt.formatted(date: .abbreviated, time: .omitted))
        if !uniqueSurfaceForms.isEmpty {
          archiveStatItem(NSLocalizedString("Surface Form", comment: ""), uniqueSurfaceForms.joined(separator: " / "))
        }
        if !sourceAppBreakdown.isEmpty {
          let summary = sourceAppBreakdown.prefix(3).map { "\($0.name)(\($0.count))" }.joined(separator: " · ")
          archiveStatItem(NSLocalizedString("Source App", comment: ""), summary)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)

      if !sortedLogs.isEmpty {
        VStack(alignment: .leading, spacing: 5) {
          Text(String(format: "Recent Reviews (%@)", String(describing: sortedLogs.count)))
            .font(.caption2.weight(.medium))
            .foregroundStyle(secondaryText)

          ForEach(sortedLogs.prefix(5), id: \.id) { log in
            HStack(spacing: 8) {
              SubtleTagPill(log.resolvedRating.title, tint: ratingTint(for: log.resolvedRating))
              Text(String(format: "S %.1f → %.1f days", log.stabilityBefore, log.stabilityAfter))
                .font(.caption2.monospacedDigit())
                .foregroundStyle(secondaryText)
              Spacer()
              Text(log.reviewedAt.formatted(date: .abbreviated, time: .shortened))
                .font(.caption2.monospacedDigit())
                .foregroundStyle(secondaryText.opacity(0.75))
            }
          }
        }
        .padding(.top, 4)
      }
    }
  }

  var learningArchiveDisclosure: some View {
    let secondaryText = LearningTheme.secondaryText(for: visualStyle)
    return VStack(alignment: .leading, spacing: 0) {
      Button {
        withAnimation(LearningMotion.resolve(LearningMotion.disclosure, reduceMotion: reduceMotion)) {
          isArchiveExpanded.toggle()
        }
      } label: {
        HStack(spacing: 8) {
          Image(systemName: isArchiveExpanded ? "chevron.down" : "chevron.right")
            .font(.system(size: 9.5, weight: .semibold))
            .foregroundStyle(secondaryText)
            .frame(width: 10, alignment: .leading)

          Text("Learning Profile & Memory Data")
            .font(.caption.weight(.semibold))
            .foregroundStyle(secondaryText)

          Spacer()

          Text(String(format: "%@ · encountered %@ times · reviewed %@ times", String(describing: vocabulary.resolvedFSRSState.displayName), String(describing: vocabulary.encounterCount), String(describing: vocabulary.reps)))
            .font(.caption2.monospacedDigit())
            .foregroundStyle(secondaryText.opacity(0.75))
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(MarginPressButtonStyle(scale: 0.985, opacity: 0.92))

      if isArchiveExpanded {
        learningArchiveExpandedContent(showHeader: false)
          .padding(.top, 8)
          .padding(.bottom, 4)
      }
    }
  }

}
