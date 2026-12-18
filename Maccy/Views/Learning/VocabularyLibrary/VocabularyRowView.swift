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
  let selectionNamespace: Namespace.ID
  var canEnrichWithAI: Bool = false
  var onSelect: (() -> Void)? = nil
  var onEnrich: (() async -> Void)? = nil

  @Environment(\.learningVisualStyle) var visualStyle
  @Environment(\.accessibilityReduceMotion) var reduceMotion
  @State var isHovered: Bool = false
  @State private var isEnriching = false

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
    let meaning = trimmedMeaning
    let displayMeaning = meaning?.replacingOccurrences(of: "\n", with: " ")
    let hoverAnimation = LearningMotion.resolve(LearningMotion.hover, reduceMotion: reduceMotion)

    ZStack(alignment: .bottomTrailing) {
      Button {
        onSelect?()
      } label: {
        VStack(alignment: .leading, spacing: 4) {
          HStack(alignment: .top, spacing: 6) {
            Text(vocabulary.displayWord)
              .font(LearningFont.pt13Semibold)
              .foregroundStyle(primaryText)
              .lineLimit(2)
              .fixedSize(horizontal: false, vertical: true)

            if vocabulary.isMastered {
              Image(systemName: "checkmark.circle.fill")
                .font(LearningFont.pt10p5)
                .foregroundStyle(accent)
                .padding(.top, 2)
                .accessibilityLabel("Mastered")
            } else if vocabulary.aiEnrichedAt != nil && meaning != nil {
              Image(systemName: "sparkles")
                .font(LearningFont.pt9p5Medium)
                .foregroundStyle(accent)
                .padding(.top, 2)
                .accessibilityLabel("DeepSeek AI Definition")
            }

            Spacer(minLength: 4)

            HStack(spacing: 4) {
              if meaning == nil {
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

          if let displayMeaning {
            Text(displayMeaning)
              .font(.caption)
              .foregroundStyle(secondaryText.opacity(isSelected ? 0.92 : 0.82))
              .lineLimit(2)
              .fixedSize(horizontal: false, vertical: true)
          } else {
            HStack(alignment: .center, spacing: 6) {
              Text(missingMeaningPlaceholder)
                .font(.caption)
                .foregroundStyle(secondaryText.opacity(isSelected ? 0.78 : 0.62))
                .lineLimit(1)

              Spacer(minLength: 4)
            }
            // 为悬停/选中时出现的行内 AI 按钮预留空间，避免布局跳动。
            .padding(.trailing, onEnrich != nil ? 78 : 0)
          }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9.5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(rowShape)
      }
      .buttonStyle(.plain)
      .accessibilityAddTraits(isSelected ? .isSelected : [])

      if meaning == nil, let onEnrich {
        inlineEnrichButton(onEnrich: onEnrich, accent: accent, hoverAnimation: hoverAnimation)
          .padding(.trailing, 10)
          .padding(.bottom, 5)
      }
    }
    .background {
      ZStack {
        rowShape
          .fill(LearningTheme.controlSurfaceFill(for: visualStyle, isHovered: true))
          .opacity(isHovered && !isSelected ? 1 : 0)
          .animation(hoverAnimation, value: isHovered)

        if isSelected {
          rowShape
            .fill(selectedFill)
            .overlay {
              rowShape.strokeBorder(
                selectedBorder,
                lineWidth: LearningTheme.thinBorderWidth
              )
            }
            .matchedGeometryEffect(id: "VocabularyRowSelectionPill", in: selectionNamespace)
        }
      }
    }
    .contentShape(rowShape)
    .onHover { hovering in
      guard hovering != isHovered else { return }
      isHovered = hovering
    }
  }

  private func inlineEnrichButton(
    onEnrich: @escaping () async -> Void,
    accent: Color,
    hoverAnimation: Animation?
  ) -> some View {
    let isVisible = showsInlineEnrichAction || isEnriching
    return Button {
      guard !isEnriching, canEnrichWithAI else { return }
      isEnriching = true
      Task { @MainActor in
        await onEnrich()
        isEnriching = false
      }
    } label: {
      HStack(spacing: 3) {
        if isEnriching {
          ProgressView()
            .controlSize(.mini)
        } else {
          Image(systemName: "sparkles")
            .font(LearningFont.pt9p5Semibold)
        }
        Text(NSLocalizedString("AI Fill-In", comment: ""))
          .font(LearningFont.pt10Semibold)
      }
      .foregroundStyle(accent)
      .padding(.horizontal, 7)
      .padding(.vertical, 2.5)
      .background(
        LearningTheme.accentBadgeFill(for: visualStyle),
        in: Capsule()
      )
      .overlay(
        Capsule()
          .strokeBorder(
            LearningTheme.accentBadgeBorder(for: visualStyle),
            lineWidth: 0.75
          )
      )
    }
    .buttonStyle(MarginPressButtonStyle(scale: 0.94, opacity: 0.9))
    .disabled(isEnriching || !canEnrichWithAI)
    .opacity(isVisible ? 1 : 0)
    .allowsHitTesting(isVisible)
    .animation(hoverAnimation, value: isVisible)
    .help(canEnrichWithAI ? NSLocalizedString("Fill definition with AI", comment: "") : NSLocalizedString("Configure AI to fill definitions", comment: ""))
    .accessibilityLabel(NSLocalizedString("AI Fill-In", comment: ""))
    .accessibilityHidden(!isVisible)
  }

  private var showsInlineEnrichAction: Bool {
    trimmedMeaning == nil && (isHovered || isSelected)
  }
}
