import AppKit
import CoreServices.DictionaryServices
import Defaults
import SwiftUI
#if canImport(Translation)
import Translation
#endif

// MARK: - Streamlined Left List Row (2-Line Compact Layout)

struct VocabularyRowView: View {
  let vocabulary: Vocabulary
  let trailingMeta: String
  let isSelected: Bool

  @Environment(\.learningVisualStyle) var visualStyle
  @Environment(\.accessibilityReduceMotion) var reduceMotion
  @State var isHovered: Bool = false

  var trimmedMeaning: String? {
    let text = vocabulary.meaning?.trimmingCharacters(in: .whitespacesAndNewlines)
    return (text?.isEmpty == false) ? text : nil
  }

  var missingMeaningPlaceholder: String {
    let count = vocabulary.displayWord.split(whereSeparator: \.isWhitespace).count
    if count >= 5 { return NSLocalizedString("Full sentence · No definition yet", comment: "") }
    if count >= 2 { return NSLocalizedString("Phrase · No definition yet", comment: "") }
    return NSLocalizedString("No definition yet", comment: "")
  }

  var body: some View {
    let rowShape = RoundedRectangle(cornerRadius: 10, style: .continuous)
    let selectedFill = LearningTheme.selectedListRowFill(for: visualStyle)
    let selectedBorder = LearningTheme.selectedListRowBorder(for: visualStyle)
    let primaryText = LearningTheme.primaryText(for: visualStyle)
    let secondaryText = LearningTheme.secondaryText(for: visualStyle)
    let accent = LearningTheme.sectionAccent(for: visualStyle)

    VStack(alignment: .leading, spacing: 4) {
      HStack(alignment: .top, spacing: 6) {
        Text(vocabulary.displayWord)
          .font(.system(size: 13.5, weight: .semibold))
          .foregroundStyle(primaryText)
          .lineLimit(2)
          .fixedSize(horizontal: false, vertical: true)

        if vocabulary.isMastered {
          Image(systemName: "checkmark.circle.fill")
            .font(.system(size: 10.5))
            .foregroundStyle(accent)
            .padding(.top, 2)
            .accessibilityLabel("Mastered")
        } else if vocabulary.aiEnrichedAt != nil && trimmedMeaning != nil {
          Image(systemName: "sparkles")
            .font(.system(size: 9.5, weight: .medium))
            .foregroundStyle(accent)
            .padding(.top, 2)
            .accessibilityLabel("DeepSeek AI Definition")
        }

        Spacer(minLength: 4)

        HStack(spacing: 4) {
          if trimmedMeaning == nil {
            Circle()
              .fill(isSelected ? accent : LearningTheme.amber.opacity(0.85))
              .frame(width: 5, height: 5)
              .accessibilityLabel("Definition Needed")
          }

          Text(trailingMeta)
            .font(.caption2.monospacedDigit())
            .foregroundStyle(secondaryText.opacity(isSelected ? 0.85 : 0.72))
            .lineLimit(1)
            .fixedSize()
        }
        .padding(.top, 2)
      }

      if let meaning = trimmedMeaning {
        Text(meaning.replacingOccurrences(of: "\n", with: " "))
          .font(.caption)
          .foregroundStyle(secondaryText.opacity(isSelected ? 0.92 : 0.82))
          .lineLimit(2)
          .fixedSize(horizontal: false, vertical: true)
      } else {
        Text(missingMeaningPlaceholder)
          .font(.caption)
          .foregroundStyle(secondaryText.opacity(isSelected ? 0.78 : 0.62))
          .lineLimit(1)
      }
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 10)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background {
      ZStack {
        rowShape.fill(LearningTheme.controlSurfaceFill(for: visualStyle, isHovered: true))
          .opacity(isHovered && !isSelected ? 1 : 0)

        rowShape.fill(selectedFill)
          .overlay { rowShape.strokeBorder(selectedBorder, lineWidth: LearningTheme.thinBorderWidth + 0.5) }
          .scaleEffect(isSelected || reduceMotion ? 1 : 0.975)
          .opacity(isSelected ? 1 : 0)
      }
    }
    .contentShape(rowShape)
    .animation(
      LearningMotion.resolve(LearningMotion.hover, reduceMotion: reduceMotion),
      value: isHovered
    )
    .animation(
      LearningMotion.resolve(LearningMotion.selection, reduceMotion: reduceMotion),
      value: isSelected
    )
    .onHover { hovering in
      isHovered = hovering
    }
  }
}

