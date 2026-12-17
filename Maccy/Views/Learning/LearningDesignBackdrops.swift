import AppKit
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

/// 分层玻璃材质背景：侧栏 `.sidebar`、词表列 `.underWindowBackground`、详情区 `.hudWindow`。
/// 使用 `withinWindow` 混合模式，避免在系统 `.sheet` / `.popover` 中嵌套 `behindWindow` 造成黑底。
struct MarginLayeredGlassBackground: View {
  enum Layer {
    case sidebar
    case listColumn
    case detailCanvas
    case popover

    var material: NSVisualEffectView.Material {
      switch self {
      case .sidebar: return .sidebar
      case .listColumn: return .underWindowBackground
      case .detailCanvas: return .hudWindow
      case .popover: return .popover
      }
    }

    var blendingMode: NSVisualEffectView.BlendingMode {
      switch self {
      case .sidebar, .listColumn: return .behindWindow
      case .detailCanvas: return .withinWindow
      case .popover: return .behindWindow
      }
    }

    var tintColor: Color {
      switch self {
      case .sidebar: return Color(red: 26.0 / 255, green: 28.0 / 255, blue: 30.0 / 255).opacity(0.46)
      case .listColumn: return Color(red: 32.0 / 255, green: 34.0 / 255, blue: 37.0 / 255).opacity(0.30)
      case .detailCanvas: return Color(red: 37.0 / 255, green: 40.0 / 255, blue: 43.0 / 255).opacity(0.56)
      case .popover: return Color(red: 30.0 / 255, green: 33.0 / 255, blue: 36.0 / 255).opacity(0.62)
      }
    }
  }

  let layer: Layer

  var body: some View {
    ZStack {
      MarginVisualEffectView(material: layer.material, blendingMode: layer.blendingMode)
      layer.tintColor
      // 左上角极细折光边，只做轻微材质提示，不抢内容。
      LinearGradient(
        colors: [Color.white.opacity(0.10), Color.clear, Color.clear],
        startPoint: .topLeading,
        endPoint: .center
      )
    }
    .allowsHitTesting(false)
  }
}

/// Margin 磨砂玻璃画布：背后模糊 + 独立深炭着色层（与模糊强度解耦）。
struct MarginGlassBackdrop: View {
  var tintOpacity: Double = 0.34

  var body: some View {
    ZStack {
      MarginVisualEffectView(material: .underWindowBackground, blendingMode: .behindWindow)
      Color(red: 30.0 / 255, green: 33.0 / 255, blue: 36.0 / 255)
        .opacity(tintOpacity)
      LinearGradient(
        colors: [Color.white.opacity(0.07), Color.clear],
        startPoint: .topLeading,
        endPoint: .center
      )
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
/// - 曜石深色：纯炭灰画布 + 极弱环境光
/// - 纸感浅色：温暖纸面
struct LearningCanvasBackdrop: View {
  let style: LearningVisualStyle

  var body: some View {
    if style.isGlassAmbient {
      MarginGlassBackdrop()
    } else {
      ZStack {
        LearningTheme.detailCanvasBackground(for: style)
        if let glow = LearningTheme.ambientGlow(for: style) {
          glow
        }
      }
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
        color: LearningTheme.cardShadowColor(for: visualStyle, isHovered: isHovered).opacity(visualStyle == .integratedReading ? 0.55 : 0.7),
        radius: visualStyle.isGlassAmbient ? 10 : 6,
        x: 0,
        y: visualStyle.isGlassAmbient ? 4 : 2
      )
  }
}

extension View {
  /// Margin 卡片容器（细线描边 + 嵌套表面 + 克制的玻璃高光）。
  /// 注意：同一信息单元最多一层表面容器，避免卡片套卡片。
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
