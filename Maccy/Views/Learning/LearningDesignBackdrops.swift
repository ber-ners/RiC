import AppKit
import Defaults
import SwiftUI

// MARK: - Window Vibrancy (Margin Glass)

/// 窗口级 `NSVisualEffectView` 封装：负责真正的背后模糊，与着色层解耦。
/// alpha / hidden 由模糊强度、窗口材质与不透明度共同控制（对齐 Margin）。
struct MarginVisualEffectView: NSViewRepresentable {
  var material: NSVisualEffectView.Material = .hudWindow
  var blendingMode: NSVisualEffectView.BlendingMode = .behindWindow
  var state: NSVisualEffectView.State = .active
  var alpha: Double = 1
  var isHidden: Bool = false

  func makeNSView(context: Context) -> NSVisualEffectView {
    let view = NSVisualEffectView()
    view.material = material
    view.blendingMode = blendingMode
    view.state = state
    view.isEmphasized = false
    view.alphaValue = CGFloat(alpha)
    view.isHidden = isHidden
    return view
  }

  func updateNSView(_ view: NSVisualEffectView, context: Context) {
    if view.material != material { view.material = material }
    if view.blendingMode != blendingMode { view.blendingMode = blendingMode }
    if view.state != state { view.state = state }
    if abs(view.alphaValue - CGFloat(alpha)) > 0.001 { view.alphaValue = CGFloat(alpha) }
    if view.isHidden != isHidden { view.isHidden = isHidden }
  }
}

/// 主窗口内的侧栏 / 弹层背景层：唯一的 behindWindow 模糊由窗口根部的 `MarginGlassBackdrop` 统一绘制。
/// 可为单个窗格提供同源的可调色调层，避免侧栏或弹层再叠加独立实底。
struct MarginLayeredGlassBackground: View {
  enum Layer: Equatable {
    case sidebar
    case listColumn
    case detailCanvas
    case popover
  }

  let layer: Layer

  @Default(.learningWindowSurface) private var surface
  @Default(.learningBackgroundBlur) private var backgroundBlur
  @Default(.learningBackgroundOpacity) private var backgroundOpacity
  @Default(.learningBackgroundTintOpacity) private var backgroundTintOpacity
  @Default(.learningBackgroundTintHex) private var tintHex
  @Default(.learningBackgroundCustomTintEnabled) private var customTintEnabled
  @Default(.learningGlassUsesLightAppearance) private var glassUsesLightAppearance
  @Default(.learningVisualStyle) private var visualStyle

  init(layer: Layer) {
    self.layer = layer
  }

  /// 独立 Popover 使用自己的不透明度键；主窗口侧栏跟随窗口同源的背景不透明度。
  private var resolvedTintOpacity: Double {
    _ = (backgroundOpacity, backgroundTintOpacity)
    return layer == .popover
      ? LearningTheme.clampedBackgroundOpacity(backgroundOpacity)
      : LearningTheme.effectiveBackgroundTintOpacity(
        defaultOpacity: LearningTheme.defaultBackgroundOpacity,
        newOpacity: backgroundTintOpacity
      )
  }

  private var isDark: Bool {
    !LearningTheme.isLightBackdrop(
      surface: surface,
      style: visualStyle,
      glassUsesLightAppearance: glassUsesLightAppearance
    )
  }

  private var tintFill: Color {
    let base = LearningTheme.glassTintBaseColor(
      isDark: isDark,
      tintHex: tintHex,
      customTintEnabled: customTintEnabled
    )
    return base.opacity(LearningTheme.marginWindowAlpha(fromTintDepth: resolvedTintOpacity))
  }

  var body: some View {
    ZStack {
      if surface == .glass {
        if layer == .popover {
          // 独立 Popover 窗口：保留唯一一层背后模糊 + 与设置联动的可调色调层。
          MarginVisualEffectView(
            material: LearningTheme.workspaceMaterial(isDark: isDark),
            alpha: LearningTheme.glassBlurAlpha(backgroundBlur),
            isHidden: !LearningTheme.shouldShowGlassBackdrop(
              surface: surface,
              blur: backgroundBlur,
              opacity: backgroundOpacity
            )
          )
        }
        tintFill
      } else {
        layer == .sidebar
          ? LearningTheme.solidSidebarBackground(isDark: isDark)
          : LearningTheme.solidCanvasBackground(isDark: isDark)
      }
    }
    .allowsHitTesting(false)
  }
}

/// 全窗口唯一一层 `NSVisualEffectView` 模糊 + 可调背景色调层。
/// 侧栏、设置页和内容区共用这一层背景，不各自绘制实底；背景不透明度只调整色调层深浅。
struct MarginGlassBackdrop: View {
  @Default(.learningWindowSurface) private var surface
  @Default(.learningBackgroundBlur) private var backgroundBlur
  @Default(.learningBackgroundOpacity) private var backgroundOpacity
  @Default(.learningBackgroundTintOpacity) private var backgroundTintOpacity
  @Default(.learningBackgroundTintHex) private var tintHex
  @Default(.learningBackgroundCustomTintEnabled) private var customTintEnabled
  @Default(.learningGlassUsesLightAppearance) private var glassUsesLightAppearance
  @Default(.learningVisualStyle) private var visualStyle

  /// 兼容旧调用方的显式着色覆盖；当前 Margin 模型不使用，保留以兼容调用点。
  var tintOpacity: Double? = nil

  init(tintOpacity: Double? = nil) {
    self.tintOpacity = tintOpacity
  }

  private var isDark: Bool {
    !LearningTheme.isLightBackdrop(
      surface: surface,
      style: visualStyle,
      glassUsesLightAppearance: glassUsesLightAppearance
    )
  }

  private var backdropHidden: Bool {
    !LearningTheme.shouldShowGlassBackdrop(
      surface: surface,
      blur: backgroundBlur,
      opacity: backgroundOpacity
    )
  }

  private var resolvedTintOpacity: Double {
    LearningTheme.effectiveBackgroundTintOpacity(
      defaultOpacity: LearningTheme.defaultBackgroundOpacity,
      newOpacity: tintOpacity ?? backgroundTintOpacity
    )
  }

  private var tintFill: Color {
    let base = LearningTheme.glassTintBaseColor(
      isDark: isDark,
      tintHex: tintHex,
      customTintEnabled: customTintEnabled
    )
    return base.opacity(LearningTheme.marginWindowAlpha(fromTintDepth: resolvedTintOpacity))
  }

  var body: some View {
    ZStack {
      MarginVisualEffectView(
        material: LearningTheme.workspaceMaterial(isDark: isDark),
        alpha: surface == .glass ? LearningTheme.glassBlurAlpha(backgroundBlur) : 0,
        isHidden: backdropHidden
      )
      if surface == .glass {
        tintFill
      } else {
        LearningTheme.solidCanvasBackground(isDark: isDark)
      }
    }
    .allowsHitTesting(false)
  }
}

/// 兼容旧调用名：粉雾玻璃已替换为 Margin 磨砂玻璃（仅系统背后模糊）。
struct AuroraPinkGlassBackground: View {
  var body: some View {
    MarginGlassBackdrop()
  }
}

/// 统一画布背景视图：
/// - 玻璃材质：窗口级唯一一层模糊 + 可调色调层
/// - 纯色材质：不透明 Margin 纯色画布
struct LearningCanvasBackdrop: View {
  let style: LearningVisualStyle

  init(style: LearningVisualStyle) {
    self.style = style
  }

  var body: some View {
    MarginGlassBackdrop()
  }
}

// MARK: - Margin Surface Modifiers

struct ArcGlassCardModifier: ViewModifier {
  @Environment(\.learningVisualStyle) private var visualStyle
  @Default(.learningWindowSurface) private var windowSurface
  var cornerRadius: CGFloat = LearningTheme.cardCornerRadius
  var padding: CGFloat = LearningTheme.cardPadding
  var isHovered: Bool = false

  func body(content: Content) -> some View {
    let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
    let isGlass = windowSurface == .glass
    content
      .padding(padding)
      .background {
        shape.fill(LearningTheme.cardSurfaceFill(for: visualStyle))
      }
      .contentShape(shape)
      .overlay(
        shape.strokeBorder(
          LearningTheme.cardRimGradient(for: visualStyle, isHovered: isHovered),
          lineWidth: LearningTheme.hairlineWidth
        )
      )
      .shadow(
        color: LearningTheme.cardShadowColor(for: visualStyle, isHovered: isHovered).opacity(visualStyle == .integratedReading ? 0.5 : 0.65),
        radius: isGlass ? 4 : 7,
        x: 0,
        y: isGlass ? 1.5 : 2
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
