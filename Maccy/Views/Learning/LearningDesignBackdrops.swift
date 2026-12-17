import AppKit
import ObjectiveC.runtime
import SwiftUI

// MARK: - Window Vibrancy (Margin Glass)

/// 窗口级 `NSVisualEffectView` 封装：负责真正的背后模糊，与着色层解耦。
/// 仅在「磨砂玻璃」皮肤下启用；纯色皮肤不创建该视图。
struct MarginVisualEffectView: NSViewRepresentable {
  var material: NSVisualEffectView.Material = .hudWindow
  var blendingMode: NSVisualEffectView.BlendingMode = .behindWindow
  var state: NSVisualEffectView.State = .active

  func makeNSView(context: Context) -> NSVisualEffectView {
    let view = NSVisualEffectView()
    view.material = material
    view.blendingMode = blendingMode
    view.state = state
    view.isEmphasized = false
    return view
  }

  func updateNSView(_ view: NSVisualEffectView, context: Context) {
    if view.material != material { view.material = material }
    if view.blendingMode != blendingMode { view.blendingMode = blendingMode }
    if view.state != state { view.state = state }
  }
}

/// Margin 磨砂玻璃画布：背后模糊 + 独立深炭着色层（与模糊强度解耦）。
struct MarginGlassBackdrop: View {
  var tintOpacity: Double = 0.78

  var body: some View {
    ZStack {
      MarginVisualEffectView(material: .hudWindow)
      Color(red: 36.0 / 255, green: 38.0 / 255, blue: 40.0 / 255)
        .opacity(tintOpacity)
    }
    .allowsHitTesting(false)
  }
}

/// 兼容旧调用名：粉雾玻璃已替换为 Margin 磨砂玻璃（背后模糊 + 冷灰着色）。
struct AuroraPinkGlassBackground: View {
  var body: some View {
    MarginGlassBackdrop()
  }
}

/// 统一画布背景视图：
/// - 磨砂玻璃：窗口级模糊 + 半透明着色（不叠加静态渐变，保持通透与低噪）
/// - 曜石深色：纯炭灰画布 #242628
/// - 纸感浅色：纯白画布 #FCFCFD
struct LearningCanvasBackdrop: View {
  let style: LearningVisualStyle

  var body: some View {
    if style.isGlassAmbient {
      MarginGlassBackdrop()
    } else {
      LearningTheme.detailCanvasBackground(for: style)
    }
  }
}

// MARK: - Margin Surface Modifiers

struct ArcGlassCardModifier: ViewModifier {
  @Environment(\.learningVisualStyle) private var visualStyle
  var cornerRadius: CGFloat = LearningTheme.cardCornerRadius
  var padding: CGFloat = LearningTheme.cardPadding
  var isHovered: Bool = false

  func body(content: Content) -> some View {
    let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
    content
      .padding(padding)
      .background {
        if visualStyle.isGlassAmbient {
          // 半透明嵌套表面 + 极轻顶部高光；模糊由窗口级 NSVisualEffectView 统一承担。
          ZStack {
            shape.fill(LearningTheme.surfaceCardFill(for: visualStyle))
            shape.fill(
              LinearGradient(
                colors: [
                  Color.white.opacity(isHovered ? 0.07 : 0.045),
                  Color.clear
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
              )
            )
          }
        } else {
          shape.fill(LearningTheme.surfaceCardFill(for: visualStyle))
        }
      }
      .overlay(
        shape.strokeBorder(
          LearningTheme.cardRimGradient(for: visualStyle, isHovered: isHovered),
          lineWidth: LearningTheme.hairlineWidth
        )
      )
      .shadow(
        color: visualStyle.isGlassAmbient ? Color.black.opacity(0.20) : .clear,
        radius: 10,
        x: 0,
        y: 4
      )
  }
}

extension View {
  /// Margin 卡片容器（细线描边 + 嵌套表面 + 克制的玻璃高光）。
  func arcGlassCard(
    cornerRadius: CGFloat = LearningTheme.cardCornerRadius,
    padding: CGFloat = LearningTheme.cardPadding,
    isHovered: Bool = false
  ) -> some View {
    modifier(
      ArcGlassCardModifier(
        cornerRadius: cornerRadius,
        padding: padding,
        isHovered: isHovered
      )
    )
  }
}
