import AppKit
import ObjectiveC.runtime
import SwiftUI

struct AuroraPinkGlassBackground: View {
  var body: some View {
    GeometryReader { proxy in
      let w = max(proxy.size.width, 320)
      let h = max(proxy.size.height, 240)
      let baseDim = max(w, h)

      ZStack {
        Color(red: 0.105, green: 0.102, blue: 0.125)

        // 左上角柔雾樱粉主光晕（透过顶栏与左侧区域柔和漫射）
        RadialGradient(
          stops: [
            .init(color: Color(red: 0.90, green: 0.56, blue: 0.72).opacity(0.30), location: 0.0),
            .init(color: Color(red: 0.76, green: 0.44, blue: 0.62).opacity(0.16), location: 0.40),
            .init(color: Color(red: 0.52, green: 0.32, blue: 0.48).opacity(0.05), location: 0.75),
            .init(color: Color.clear, location: 1.0)
          ],
          center: UnitPoint(x: 0.10, y: 0.12),
          startRadius: 8,
          endRadius: baseDim * 0.56
        )

        // 右上角柔雾粉紫环境光
        RadialGradient(
          stops: [
            .init(color: Color(red: 0.86, green: 0.52, blue: 0.68).opacity(0.22), location: 0.0),
            .init(color: Color(red: 0.66, green: 0.38, blue: 0.56).opacity(0.10), location: 0.45),
            .init(color: Color.clear, location: 1.0)
          ],
          center: UnitPoint(x: 0.90, y: 0.08),
          startRadius: 8,
          endRadius: baseDim * 0.44
        )

        // 中左侧冷紫粉氛围过渡光（平衡暖粉并柔化暗部过渡）
        RadialGradient(
          stops: [
            .init(color: Color(red: 0.66, green: 0.45, blue: 0.66).opacity(0.14), location: 0.0),
            .init(color: Color(red: 0.46, green: 0.36, blue: 0.56).opacity(0.055), location: 0.50),
            .init(color: Color.clear, location: 1.0)
          ],
          center: UnitPoint(x: 0.30, y: 0.44),
          startRadius: 12,
          endRadius: baseDim * 0.42
        )

        // 右下角柔雾樱粉环境光
        RadialGradient(
          stops: [
            .init(color: Color(red: 0.88, green: 0.54, blue: 0.70).opacity(0.26), location: 0.0),
            .init(color: Color(red: 0.70, green: 0.40, blue: 0.58).opacity(0.13), location: 0.42),
            .init(color: Color(red: 0.48, green: 0.28, blue: 0.44).opacity(0.04), location: 0.78),
            .init(color: Color.clear, location: 1.0)
          ],
          center: UnitPoint(x: 0.90, y: 0.84),
          startRadius: 8,
          endRadius: baseDim * 0.54
        )

        // 右侧中段柔粉光桥
        RadialGradient(
          stops: [
            .init(color: Color(red: 0.82, green: 0.50, blue: 0.66).opacity(0.13), location: 0.0),
            .init(color: Color(red: 0.60, green: 0.38, blue: 0.54).opacity(0.04), location: 0.60),
            .init(color: Color.clear, location: 1.0)
          ],
          center: UnitPoint(x: 0.94, y: 0.44),
          startRadius: 8,
          endRadius: baseDim * 0.36
        )

        // 下方中段淡烟粉微光平衡画面
        RadialGradient(
          stops: [
            .init(color: Color(red: 0.72, green: 0.48, blue: 0.64).opacity(0.10), location: 0.0),
            .init(color: Color(red: 0.50, green: 0.36, blue: 0.50).opacity(0.03), location: 0.60),
            .init(color: Color.clear, location: 1.0)
          ],
          center: UnitPoint(x: 0.48, y: 0.94),
          startRadius: 10,
          endRadius: baseDim * 0.40
        )
      }
      .frame(width: proxy.size.width, height: proxy.size.height)
        // 多层径向光晕是静态的：一次性合并为单一合成层，避免转场时逐层离屏混合。
        .drawingGroup(opaque: true)
    }
    .allowsHitTesting(false)
  }
}

/// 统一画布背景视图：粉雾玻璃风格渲染弥散光极光底，其余风格渲染纯色画布。
struct LearningCanvasBackdrop: View {
  let style: LearningVisualStyle

  var body: some View {
    if style.isGlassAmbient {
      AuroraPinkGlassBackground()
    } else {
      LearningTheme.detailCanvasBackground(for: style)
    }
  }
}

// MARK: - Arc Liquid Glass Surface Modifiers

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
          // 使用静态磨砂近似替代实时 ultraThinMaterial：后者在转场时会逐帧离屏采样背景。
          ZStack {
            shape.fill(
              LinearGradient(
                colors: [
                  Color.white.opacity(0.10),
                  Color(red: 0.94, green: 0.72, blue: 0.84).opacity(0.055),
                  Color.white.opacity(0.04)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
              )
            )
            shape.fill(LearningTheme.surfaceCardFill(for: visualStyle))
            shape.fill(
              LinearGradient(
                colors: [
                  Color.white.opacity(isHovered ? 0.065 : 0.042),
                  Color(red: 0.94, green: 0.72, blue: 0.84).opacity(isHovered ? 0.032 : 0.020),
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
      // 固定投影参数，避免 hover 切换半径触发离屏重绘；hover 反馈由高光与描边承担。
      .shadow(
        color: visualStyle.isGlassAmbient ? Color.black.opacity(0.24) : .clear,
        radius: 10,
        x: 0,
        y: 4
      )
  }
}

extension View {
  /// Arc 液态玻璃卡片容器（磨砂底层 + 高光折光边 + 轻柔自适应投影）。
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

// MARK: - Unified Interactive Button Styles

/// 液态玻璃次级胶囊按钮（自带悬停折光提亮 + 按压轻缩放反馈）。
