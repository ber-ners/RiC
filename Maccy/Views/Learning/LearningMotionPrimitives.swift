import AppKit
import SwiftUI

// MARK: - Margin Motion Primitives

/// Margin 风格按压反馈按钮样式：按下缩放 0.95 + 轻微降透明度，释放用 press 0.08s。
struct MarginPressButtonStyle: ButtonStyle {
  var scale: CGFloat = 0.95
  var opacity: CGFloat = 0.9

  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .scaleEffect(configuration.isPressed && !reduceMotion ? scale : 1)
      .opacity(configuration.isPressed ? opacity : 1)
      .animation(
        LearningMotion.resolve(configuration.isPressed ? LearningMotion.press : LearningMotion.hover, reduceMotion: reduceMotion),
        value: configuration.isPressed
      )
  }
}

/// Margin 风格悬停高亮：通过统一 hover token 驱动填充变化，避免多套 timing 互相打断。
struct MarginHoverHighlightModifier: ViewModifier {
  var shape: AnyShape = AnyShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
  var baseOpacity: Double = 0.0
  var hoverOpacity: Double = 0.05
  @Environment(\.learningVisualStyle) private var visualStyle
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var isHovered = false

  func body(content: Content) -> some View {
    content
      .background {
        shape
          .fill(LearningTheme.nestedOverlay(for: visualStyle, alpha: isHovered ? hoverOpacity : baseOpacity))
          .animation(LearningMotion.resolve(LearningMotion.hover, reduceMotion: reduceMotion), value: isHovered)
      }
      .onHover { hovering in
        isHovered = hovering
      }
  }
}

extension View {
  /// 通用 Margin 悬停高亮修饰器。
  func marginHoverHighlight(
    shape: AnyShape = AnyShape(RoundedRectangle(cornerRadius: 8, style: .continuous)),
    baseOpacity: Double = 0.0,
    hoverOpacity: Double = 0.05
  ) -> some View {
    modifier(MarginHoverHighlightModifier(shape: shape, baseOpacity: baseOpacity, hoverOpacity: hoverOpacity))
  }
}

/// 数字滚动文本：数值变化时仅变化的字形做翻转/滚动过渡（Margin DigitFlip 语义）。
struct MarginNumericText: View {
  let value: Int
  var font: Font = .system(size: 22, weight: .bold, design: .rounded).monospacedDigit()
  var color: Color = .primary
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    Text("\(value)")
      .font(font)
      .foregroundStyle(color)
      .contentTransition(.numericText(value: Double(value)))
      .animation(
        LearningMotion.resolve(LearningMotion.digitFlip, reduceMotion: reduceMotion),
        value: value
      )
      .accessibilityLabel("\(value)")
  }
}

/// 带进度推进的环形/线性进度动画值包装：统一 progress token。
struct MarginAnimatedProgress: View {
  let progress: Double
  var tint: Color = LearningTheme.accent
  var height: CGFloat = 4
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private var clamped: Double {
    guard progress.isFinite, !progress.isNaN else { return 0 }
    return max(0, min(1, progress))
  }

  var body: some View {
    GeometryReader { geo in
      ZStack(alignment: .leading) {
        Capsule().fill(Color.primary.opacity(0.07))
        Capsule()
          .fill(tint.opacity(0.9))
          .frame(width: clamped > 0 ? max(height, geo.size.width * clamped) : 0)
          .animation(LearningMotion.resolve(LearningMotion.progress, reduceMotion: reduceMotion), value: clamped)
      }
    }
    .frame(height: height)
  }
}

/// 侧栏选中胶囊的几何优先动画容器：切换时仅滑动选中指示，不重排内容。
struct MarginSelectionCapsule: View {
  @Environment(\.learningVisualStyle) private var visualStyle
  let isSelected: Bool
  var cornerRadius: CGFloat = 8

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
    if isSelected {
      shape.fill(LearningTheme.sidebarSelectedFill(for: visualStyle))
    }
  }
}
