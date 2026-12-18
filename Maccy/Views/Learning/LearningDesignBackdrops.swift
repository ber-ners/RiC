import AppKit
import Defaults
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

/// 分层玻璃材质背景：侧栏 / 词表列 / 详情区 / 弹出面板。
/// 主窗口内的层仅使用轻量半透明着色（唯一一层 behindWindow 模糊由 `MarginGlassBackdrop` 承担），
/// 避免多层 `NSVisualEffectView` 叠加导致掉帧；仅独立 Popover 窗口保留单层 `.popover` 模糊。
struct MarginLayeredGlassBackground: View {
  enum Layer: Equatable {
    case sidebar
    case listColumn
    case detailCanvas
    case popover
  }

  let layer: Layer

  @Default(.learningBackgroundOpacity) private var backgroundOpacity
  @Default(.learningBackgroundTintHex) private var backgroundTintHex
  @Default(.learningBackgroundCustomTintEnabled) private var customTintEnabled

  init(layer: Layer) {
    self.layer = layer
  }

  private var resolvedTintHex: String {
    customTintEnabled ? backgroundTintHex : LearningTheme.defaultBackgroundTintHex
  }

  private var clampedOpacity: Double {
    min(max(backgroundOpacity, 0.05), 0.95)
  }

  /// 浅雾背景使用更实的着色并切换深色文字体系，避免白字被吞没或脏灰。
  private var usesLightBackdrop: Bool {
    LearningTheme.glassUsesLightBackdrop(
      hex: resolvedTintHex,
      customTintEnabled: customTintEnabled
    )
  }

  /// 以窗口级透明度为基准，为各层计算克制的明度差。
  private func tintOpacity(for layer: Layer) -> Double {
    let base = LearningTheme.glassTintOpacity(
      requestedOpacity: clampedOpacity,
      hex: resolvedTintHex,
      customTintEnabled: customTintEnabled
    )
    switch layer {
    case .sidebar:
      return min(max(base * 0.55, 0.06), 0.52)
    case .listColumn:
      return min(max(base * 0.32, 0.04), 0.36)
    case .detailCanvas:
      return min(max(base * 0.42, 0.05), 0.44)
    case .popover:
      return min(max(base * 1.5, 0.18), 0.95)
    }
  }

  private func brightnessOverlay(for layer: Layer) -> Color {
    if usesLightBackdrop {
      switch layer {
      case .sidebar:
        return Color.black.opacity(0.025)
      case .listColumn:
        return Color.white.opacity(0.012)
      case .detailCanvas:
        return Color.white.opacity(0.02)
      case .popover:
        return .clear
      }
    }
    switch layer {
    case .sidebar:
      return Color.black.opacity(0.05)
    case .listColumn:
      return Color.white.opacity(0.018)
    case .detailCanvas:
      return Color.white.opacity(0.032)
    case .popover:
      return .clear
    }
  }

  var body: some View {
    Group {
      if layer == .popover {
        // 独立 Popover 窗口：保留唯一一层 `.popover` 背后模糊。
        ZStack {
          MarginVisualEffectView(material: .popover, blendingMode: .behindWindow)
          LearningTheme.color(fromHex: resolvedTintHex)
            .opacity(tintOpacity(for: .popover))
          LinearGradient(
            colors: [
              (usesLightBackdrop ? Color.black.opacity(0.03) : Color.white.opacity(0.10)),
              Color.clear,
              Color.clear
            ],
            startPoint: .topLeading,
            endPoint: .center
          )
        }
      } else {
        // 主窗口内：纯轻量半透明着色层，不再叠加第二层 NSVisualEffectView。
        ZStack {
          LearningTheme.color(fromHex: resolvedTintHex)
            .opacity(tintOpacity(for: layer))
          brightnessOverlay(for: layer)
          LinearGradient(
            colors: [
              (usesLightBackdrop
                ? Color.black.opacity(layer == .sidebar ? 0.035 : 0.022)
                : Color.white.opacity(layer == .sidebar ? 0.08 : 0.05)),
              Color.clear,
              Color.clear
            ],
            startPoint: .topLeading,
            endPoint: .center
          )
        }
      }
    }
    .allowsHitTesting(false)
  }
}

/// Margin 磨砂玻璃画布：全窗口唯一一层 `behindWindow` 模糊 + 可个性化着色层。
struct MarginGlassBackdrop: View {
  @Default(.learningBackgroundOpacity) private var backgroundOpacity
  @Default(.learningBackgroundTintHex) private var backgroundTintHex
  @Default(.learningGlassMaterial) private var glassMaterial
  @Default(.learningBackgroundCustomTintEnabled) private var customTintEnabled

  /// 兼容旧调用方的显式着色覆盖；为空时使用用户偏好。
  var tintOpacity: Double? = nil

  init(tintOpacity: Double? = nil) {
    self.tintOpacity = tintOpacity
  }

  private var resolvedTintHex: String {
    customTintEnabled ? backgroundTintHex : LearningTheme.defaultBackgroundTintHex
  }

  private var resolvedOpacity: Double {
    LearningTheme.glassTintOpacity(
      requestedOpacity: tintOpacity ?? backgroundOpacity,
      hex: resolvedTintHex,
      customTintEnabled: customTintEnabled
    )
  }

  private var usesLightBackdrop: Bool {
    LearningTheme.glassUsesLightBackdrop(
      hex: resolvedTintHex,
      customTintEnabled: customTintEnabled
    )
  }

  var body: some View {
    ZStack {
      MarginVisualEffectView(material: glassMaterial.nsMaterial, blendingMode: .behindWindow)
      LearningTheme.color(fromHex: resolvedTintHex)
        .opacity(resolvedOpacity)
      LinearGradient(
        colors: [
          (usesLightBackdrop ? Color.black.opacity(0.025) : Color.white.opacity(0.07)),
          Color.clear
        ],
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
/// - 磨砂玻璃：窗口级唯一一层模糊 + 半透明可个性化着色（不叠加静态渐变，保持通透与低噪）
/// - 曜石深色：纯炭灰画布 + 极弱环境光；画布色通过 `detailCanvasBackground` 按用户颜色柔和平滑着色
/// - 纸感浅色：温暖纸面；画布色通过 `detailCanvasBackground` 按用户颜色柔和平滑着色
struct LearningCanvasBackdrop: View {
  let style: LearningVisualStyle

  @Default(.learningBackgroundOpacity) private var backgroundOpacity
  @Default(.learningBackgroundTintHex) private var backgroundTintHex
  @Default(.learningBackgroundCustomTintEnabled) private var customTintEnabled

  init(style: LearningVisualStyle) {
    self.style = style
  }

  /// 读取偏好包装器，确保纯色皮肤在设置变化时重新计算主题着色。
  private var resolvedSolidCanvas: Color {
    _ = (backgroundOpacity, backgroundTintHex, customTintEnabled)
    return LearningTheme.detailCanvasBackground(for: style)
  }

  var body: some View {
    if style.isGlassAmbient {
      MarginGlassBackdrop()
    } else {
      ZStack {
        // 纯色皮肤下由主题表面着色统一按自定义颜色与透明度混合，避免多层叠加破坏对比度。
        resolvedSolidCanvas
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
        // 磨砂玻璃模式下避免大半径阴影每帧实时重算，改用更轻的半径 + 克制描边高光。
        radius: visualStyle.isGlassAmbient ? 3 : 6,
        x: 0,
        y: visualStyle.isGlassAmbient ? 1.5 : 2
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
