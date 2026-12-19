import Defaults
import SwiftUI

// MARK: - Margin-Style FSRS Rating Button

struct ReviewRatingGlassButton: View {
  let rating: FSRSRating
  let intervalText: String
  let tint: Color
  let action: () -> Void

  @Environment(\.learningVisualStyle) var visualStyle
  @Environment(\.accessibilityReduceMotion) var reduceMotion
  @State var isHovered = false

  var body: some View {
    Button(action: action) {
      VStack(spacing: 3) {
        HStack(spacing: 5) {
          KeycapBadge("\(rating.rawValue)")
          Text(rating.title)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(LearningTheme.prefersLightBackdropText(for: visualStyle) ? LearningTheme.primaryText(for: visualStyle) : tint.opacity(0.95))
        }
        Text(intervalText)
          .font(.caption2.monospacedDigit())
          .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
      }
      .frame(maxWidth: .infinity)
      .padding(.vertical, 8)
    }
    .buttonStyle(
      ReviewRatingButtonStyle(
        tint: tint,
        isHovered: isHovered,
        isDarkCanvas: !LearningTheme.prefersLightBackdropText(for: visualStyle),
        reduceMotion: reduceMotion
      )
    )
    .onHover { hovering in
      withAnimation(LearningMotion.resolve(LearningMotion.hover, reduceMotion: reduceMotion)) {
        isHovered = hovering
      }
    }
  }
}

/// Margin 同色相半透明评分按钮样式：静态填充 + 细描边，按压缩放 0.95，无上浮位移。
private struct ReviewRatingButtonStyle: ButtonStyle {
  let tint: Color
  let isHovered: Bool
  let isDarkCanvas: Bool
  let reduceMotion: Bool

  func makeBody(configuration: Configuration) -> some View {
    let shape = RoundedRectangle(cornerRadius: LearningTheme.cardCornerRadius, style: .continuous)
    let fillOpacity: Double = isDarkCanvas
      ? (isHovered ? 0.23 : 0.16)
      : (isHovered ? 0.20 : 0.13)
    let borderOpacity: Double = isDarkCanvas
      ? (isHovered ? 0.12 : 0.08)
      : (isHovered ? 0.10 : 0.07)

    configuration.label
      .background {
        // 静态半透明近似：评分按钮在切卡时批量出现，避免实时 material + 动画投影造成离屏合成抖动。
        shape.fill(tint.opacity(fillOpacity))
      }
      .overlay(
        shape.strokeBorder(
          tint.opacity(borderOpacity),
          lineWidth: LearningTheme.thinBorderWidth
        )
      )
      .contentShape(shape)
      .scaleEffect(configuration.isPressed && !reduceMotion ? 0.95 : 1)
      .opacity(configuration.isPressed ? 0.9 : 1)
      .animation(
        LearningMotion.resolve(LearningMotion.press, reduceMotion: reduceMotion),
        value: configuration.isPressed
      )
  }
}

#if DEBUG
#Preview(NSLocalizedString("Original Sentence Review", comment: "")) {
  LearningRepository.shared.seedPreviewDataIfNeeded()
  return ReviewSessionView()
    .frame(width: 780, height: 620)
}
#endif
