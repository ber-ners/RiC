import AppKit
import Defaults
import Observation
import SwiftUI

// MARK: - Unified Motion System (Margin-aligned)

/// RiC 统一动效规范：对齐 Margin 的时长梯度与缓动曲线，并尊重系统「减弱动态效果」。
/// 每个 token 对应一种交互语义，避免散落的魔法数字。
enum LearningMotion {
  // MARK: Timing Tokens (seconds, aligned with MarginMotion)

  /// 按压反馈（按钮缩放、卡片按下去）。
  static let press: Animation = .easeOut(duration: 0.08)
  /// 悬停态（边框提亮、行高亮、图标显露）。
  static let hover: Animation = .easeOut(duration: 0.12)
  /// 聚焦态（输入框、搜索框焦点环）。
  static let focus: Animation = .easeOut(duration: 0.18)
  /// 选中态（侧边栏选中胶囊、分段滑块、列表选中）。
  static let selection: Animation = .easeInOut(duration: 0.20)
  /// 折叠/展开（折叠面板、详情区展开）。
  static let disclosure: Animation = .easeOut(duration: 0.22)
  /// 显露（横幅、提示、浮层出现）。
  static let reveal: Animation = .easeOut(duration: 0.24)
  /// 页面/模块导航切换。
  static let navigation: Animation = .easeInOut(duration: 0.26)
  /// 布局重排（列表重排、宽度调整）。
  static let reflow: Animation = .easeInOut(duration: 0.28)
  /// 拖放落位。
  static let drop: Animation = .easeOut(duration: 0.30)
  /// 形态变换（闪卡翻面、尺寸形变）。
  static let morph: Animation = .easeInOut(duration: 0.32)
  /// 进度推进（进度条、进度环、数字滚动）。
  static let progress: Animation = .easeOut(duration: 0.32)
  /// 数字翻牌过渡。
  static let digitFlip: Animation = .easeInOut(duration: 0.32)
  /// 面板展开（菜单栏面板、抽屉）。
  static let dockUnfurl: Animation = .easeOut(duration: 0.60)

  /// Margin 解析阻尼弹簧（response 0.5 / damping 0.86），克制的轻微回弹。
  static let softSpring: Animation = .spring(response: 0.5, dampingFraction: 0.86)
  /// 复习卡片评分退场：按评分语义轻推离场。
  static let reviewCardExit: Animation = .spring(response: 0.34, dampingFraction: 0.92)
  /// 复习卡片新卡补位：柔顺回位。
  static let reviewCardEnter: Animation = .spring(response: 0.44, dampingFraction: 0.88)
  /// 答案内容逐段展开。
  static let answerReveal: Animation = .easeOut(duration: 0.26)

  // MARK: Legacy Aliases (kept for call-site compatibility)

  /// 轻快弹性交互（侧边栏选中囊、液态分段滑块、胶囊切换、面板展开收起）。
  static let snappy: Animation = .spring(response: 0.32, dampingFraction: 0.86)
  /// 顺滑阻尼过渡（卡片上浮、闪卡翻面与切题、进度条与进度环推进）。
  static let smooth: Animation = .spring(response: 0.42, dampingFraction: 0.88)
  /// 主模块切换与页面级淡入。
  static let page: Animation = .easeInOut(duration: 0.26)

  // MARK: Durations (for custom CA / timing needs)

  static let pressDuration: TimeInterval = 0.08
  static let hoverDuration: TimeInterval = 0.12
  static let focusDuration: TimeInterval = 0.18
  static let selectionDuration: TimeInterval = 0.20
  static let revealDuration: TimeInterval = 0.24
  static let navigationDuration: TimeInterval = 0.26
  static let reflowDuration: TimeInterval = 0.28
  static let progressDuration: TimeInterval = 0.32
  static let digitFlipFirstPhase: TimeInterval = 0.14
  static let digitFlipSecondPhase: TimeInterval = 0.18

  /// 结合系统无障碍设置返回最终动画；开启「减弱动态效果」时自动退化或关闭。
  static func resolve(_ animation: Animation, reduceMotion: Bool) -> Animation? {
    reduceMotion ? nil : animation
  }

  // MARK: Reduce-Motion Aware Transitions

  /// 过渡缩放倍率：开启「减弱动态效果」时退化为 1（仅保留透明度变化）。
  static func transitionScale(_ scale: CGFloat, reduceMotion: Bool) -> CGFloat {
    reduceMotion ? 1 : scale
  }

  /// 过渡垂直位移：开启「减弱动态效果」时退化为 0（仅保留透明度变化）。
  static func transitionOffsetY(_ offsetY: CGFloat, reduceMotion: Bool) -> CGFloat {
    reduceMotion ? 0 : offsetY
  }

  /// 组合默认缩放 + 透明度过渡；开启「减弱动态效果」时退化为纯透明度过渡。
  static func scaleFadeTransition(reduceMotion: Bool) -> AnyTransition {
    reduceMotion ? .opacity : AnyTransition.scale.combined(with: .opacity)
  }

  /// 组合指定倍率缩放 + 透明度过渡；开启「减弱动态效果」时退化为纯透明度过渡。
  static func scaleFadeTransition(
    scale: CGFloat,
    anchor: UnitPoint = .center,
    reduceMotion: Bool
  ) -> AnyTransition {
    let resolved = transitionScale(scale, reduceMotion: reduceMotion)
    if resolved == 1 { return .opacity }
    return .opacity.combined(with: .scale(scale: resolved, anchor: anchor))
  }

  /// 组合垂直位移 + 透明度过渡；开启「减弱动态效果」时退化为纯透明度过渡。
  static func offsetFadeTransition(offsetY: CGFloat, reduceMotion: Bool) -> AnyTransition {
    let resolved = transitionOffsetY(offsetY, reduceMotion: reduceMotion)
    if resolved == 0 { return .opacity }
    return .opacity.combined(with: .offset(y: resolved))
  }

  /// 组合边缘滑入 + 透明度过渡；开启「减弱动态效果」时退化为纯透明度过渡。
  static func edgeFadeTransition(edge: Edge, reduceMotion: Bool) -> AnyTransition {
    reduceMotion ? .opacity : AnyTransition.opacity.combined(with: .move(edge: edge))
  }
}

// MARK: - Unified Typography Scale

/// 全站语义字阶，逐步替代零散的 `.font(.system(size: ...))`。
enum LearningFont {
  // 语义 token（优先使用）：收敛为 7 个层级，避免半号字碎片化。
  /// Hero 主指标（28–32pt Bold Rounded）。
  static let heroMetric: Font = .system(size: 30, weight: .bold, design: .rounded)
  /// 页面标题 / 大标题（22–24pt）。
  static let pageTitle: Font = .system(size: 23, weight: .bold, design: .rounded)
  /// 区块标题（14pt Semibold）。
  static let sectionTitle: Font = .system(size: 14, weight: .semibold)
  /// 单词展示大字。
  static let wordDisplay: Font = .system(size: 30, weight: .bold, design: .rounded)
  /// 次级指标数字。
  static let metricLarge: Font = .system(size: 22, weight: .bold, design: .rounded)
  static let metricMedium: Font = .system(size: 18, weight: .bold, design: .rounded)
  /// 正文（13pt）。
  static let body: Font = .system(size: 13)
  /// 说明文字（12pt）。
  static let callout: Font = .system(size: 12)
  /// 说明文字（12pt Medium），用于紧凑侧栏次级标签。
  static let calloutMedium: Font = .system(size: 12, weight: .medium)
  /// 辅助说明（11pt）。
  static let caption: Font = .system(size: 11)
  /// 最小标签（10pt）。
  static let micro: Font = .system(size: 10, weight: .medium)
  /// 单位 / 弱化后缀，比同组数字小约 30%。
  static let metricUnit: Font = .system(size: 11, weight: .medium)

  // 兼容既有调用点的精确 token：统一映射到上面的语义字阶，不再保留半号字号。
  static let pt8Bold: Font = .system(size: 10, weight: .bold)
  static let pt8Semibold: Font = .system(size: 10, weight: .semibold)
  static let pt8p5Semibold: Font = .system(size: 10, weight: .semibold)
  static let pt9: Font = .system(size: 10)
  static let pt9Semibold: Font = .system(size: 10, weight: .semibold)
  static let pt9p5Medium: Font = .system(size: 10, weight: .medium)
  static let pt9p5Semibold: Font = .system(size: 10, weight: .semibold)
  static let pt10: Font = .system(size: 10)
  static let pt10Bold: Font = .system(size: 10, weight: .bold)
  static let pt10Medium: Font = .system(size: 10, weight: .medium)
  static let pt10MediumMonospaced: Font = .system(size: 10, weight: .medium, design: .monospaced)
  static let pt10Semibold: Font = .system(size: 10, weight: .semibold)
  static let pt10SemiboldMonospaced: Font = .system(size: 10, weight: .semibold, design: .monospaced)
  static let pt10SemiboldRounded: Font = .system(size: 10, weight: .semibold, design: .rounded)
  static let pt10p5: Font = .system(size: 11)
  static let pt10p5Medium: Font = .system(size: 11, weight: .medium)
  static let pt10p5Semibold: Font = .system(size: 11, weight: .semibold)
  static let pt10p5SemiboldRounded: Font = .system(size: 11, weight: .semibold, design: .rounded)
  static let pt11Medium: Font = .system(size: 11, weight: .medium)
  static let pt11Bold: Font = .system(size: 11, weight: .bold)
  static let pt11Semibold: Font = .system(size: 11, weight: .semibold)
  static let pt11p5: Font = .system(size: 12)
  static let pt11p5Medium: Font = .system(size: 12, weight: .medium)
  static let pt11p5Semibold: Font = .system(size: 12, weight: .semibold)
  static let pt12: Font = .system(size: 12)
  static let pt12p5: Font = .system(size: 13)
  static let pt12Semibold: Font = .system(size: 12, weight: .semibold)
  static let pt12p5Medium: Font = .system(size: 13, weight: .medium)
  static let pt12p5Semibold: Font = .system(size: 13, weight: .semibold)
  static let pt13: Font = .system(size: 13)
  static let pt13Medium: Font = .system(size: 13, weight: .medium)
  static let pt13Semibold: Font = .system(size: 13, weight: .semibold)
  static let pt13p5Semibold: Font = .system(size: 14, weight: .semibold)
  static let pt14: Font = .system(size: 14)
  static let pt14Semibold: Font = .system(size: 14, weight: .semibold)
  static let pt15Bold: Font = .system(size: 15, weight: .bold)
  static let pt16: Font = .system(size: 16)
  static let pt16Medium: Font = .system(size: 16, weight: .medium)
  static let pt16Semibold: Font = .system(size: 16, weight: .semibold)
  static let pt19BoldRounded: Font = .system(size: 20, weight: .bold, design: .rounded)
  static let pt20BoldRounded: Font = .system(size: 20, weight: .bold, design: .rounded)
  static let pt26: Font = .system(size: 24)
  static let pt26Semibold: Font = .system(size: 24, weight: .semibold)
  static let pt76BoldRounded: Font = .system(size: 64, weight: .bold, design: .rounded)
}

// MARK: - Visual Style System (Margin 四层色彩：深色 / 磨砂玻璃 / 浅色)

/// RiC 视觉风格：曜石深色、磨砂玻璃与纸感浅色三种 Margin 风格皮肤。
/// 保留既有 `rawValue` 以兼容已保存的用户偏好（无需数据迁移）。
nonisolated enum LearningVisualStyle: String, CaseIterable, Identifiable, Codable, Sendable {
  /// 曜石深色（Margin Solid Dark）：炭灰四级明度阶梯 + 冷白文字 + 同色相半透明强调。
  /// 保留既有偏好存储值 `obsidianJade`。
  case darkPink = "obsidianJade"
  /// 磨砂玻璃（Margin Glass）：NSVisualEffectView 分层材质 + 独立着色层，通透克制。
  case auroraPinkGlass = "auroraPinkGlass"
  /// 纸感浅色（Margin Light）：温暖纸面 + 克制 hairline + 高对比排版。
  case integratedReading = "integratedReading"

  var id: String { rawValue }

  var displayName: String {
    switch self {
    case .darkPink: return NSLocalizedString("Obsidian Dark", comment: "")
    case .auroraPinkGlass: return NSLocalizedString("Frosted Glass", comment: "")
    case .integratedReading: return NSLocalizedString("Paper Light", comment: "")
    }
  }

  var systemImage: String {
    switch self {
    case .darkPink: return "moon.stars.fill"
    case .auroraPinkGlass: return "sparkles"
    case .integratedReading: return "sun.max.fill"
    }
  }

  /// 有效配色方案：按当前材质解析明暗基调（玻璃取独立明暗偏好，纯色取皮肤）。
  @MainActor
  var preferredColorScheme: ColorScheme {
    LearningTheme.prefersLightBackdropText(for: self) ? .light : .dark
  }

  @MainActor
  var isDarkCanvas: Bool {
    !LearningTheme.prefersLightBackdropText(for: self)
  }

  /// 是否使用玻璃材质：由正交的窗口材质偏好决定，外观皮肤仅保留兼容表现。
  @MainActor
  var isGlassAmbient: Bool {
    LearningTheme.isGlassSurface
  }

  /// Margin 玻璃外观使用窗口级模糊；纯色皮肤使用不透明表面。
  @MainActor
  var usesWindowVibrancy: Bool {
    LearningTheme.isGlassSurface
  }
}

// MARK: - Orthogonal Appearance Model

/// 明暗维度：与窗口材质、背景染色、强调色正交。
nonisolated enum LearningAppearanceTone: String, CaseIterable, Identifiable, Codable, Sendable {
  case dark = "dark"
  case light = "light"

  var id: String { rawValue }

  var displayName: String {
    switch self {
    case .dark: return NSLocalizedString("Dark", comment: "")
    case .light: return NSLocalizedString("Light", comment: "")
    }
  }

  var systemImage: String {
    switch self {
    case .dark: return "moon.stars.fill"
    case .light: return "sun.max.fill"
    }
  }
}

/// 窗口材质维度：纯色实心表面或磨砂玻璃材质。
nonisolated enum LearningWindowSurface: String, CaseIterable, Identifiable, Codable, Sendable {
  case solid = "solid"
  case glass = "glass"

  var id: String { rawValue }

  var displayName: String {
    switch self {
    case .glass: return NSLocalizedString("Translucent", comment: "")
    case .solid: return NSLocalizedString("Solid", comment: "")
    }
  }

  var isGlass: Bool { self == .glass }

  var systemImage: String {
    switch self {
    case .solid: return "rectangle.inset.filled"
    case .glass: return "sparkles"
    }
  }
}

// MARK: - Glass Material System (Margin background personalization)

/// 磨砂玻璃皮肤的窗口级模糊材质档位；映射到 `NSVisualEffectView.Material`。
nonisolated enum LearningGlassMaterial: String, CaseIterable, Identifiable, Codable, Sendable {
  /// 轻磨砂：更克制的侧栏级模糊。
  case subtle = "subtle"
  /// 标准磨砂：HUD 级模糊（默认）。
  case frosted = "frosted"
  /// 通透玻璃：更低层级的清透模糊。
  case clear = "clear"

  var id: String { rawValue }

  var displayName: String {
    switch self {
    case .subtle: return NSLocalizedString("Subtle", comment: "")
    case .frosted: return NSLocalizedString("Frosted", comment: "")
    case .clear: return NSLocalizedString("Clear", comment: "")
    }
  }

  var nsMaterial: NSVisualEffectView.Material {
    switch self {
    case .subtle: return .sidebar
    case .frosted: return .hudWindow
    case .clear: return .underWindowBackground
    }
  }
}

private struct LearningVisualStyleKey: EnvironmentKey {
  static let defaultValue: LearningVisualStyle = .darkPink
}

extension EnvironmentValues {
  var learningVisualStyle: LearningVisualStyle {
    get { self[LearningVisualStyleKey.self] }
    set { self[LearningVisualStyleKey.self] = newValue }
  }
}

// MARK: - Live Appearance Observation

/// 集中观察外观偏好变更：外观键变化时递增 `revision`，
/// 主题 token 在计算时读取该令牌，从而让所有 SwiftUI 视图自动刷新，而无需逐层传递绑定。
@MainActor
@Observable
final class LearningAppearanceStore {
  static let shared = LearningAppearanceStore()

  private(set) var revision: Int = 0
  @ObservationIgnored private var updatesTask: Task<Void, Never>?

  private init() {
    let keys: [Defaults.Keys] = [
      Defaults.Keys.learningVisualStyle,
      Defaults.Keys.learningWindowSurface,
      Defaults.Keys.learningBackgroundBlur,
      Defaults.Keys.learningGlassUsesLightAppearance,
      Defaults.Keys.learningBackgroundOpacity,
      Defaults.Keys.learningBackgroundTintHex,
      Defaults.Keys.learningBackgroundCustomTintEnabled,
      Defaults.Keys.learningBackgroundTintOpacity,
      Defaults.Keys.learningGlassMaterial,
      Defaults.Keys.learningAccentHex,
      Defaults.Keys.learningCustomAccentEnabled
    ]
    updatesTask = Task { @MainActor [weak self] in
      for await _ in Defaults.updates(keys, initial: false) {
        guard let self else { return }
        self.revision &+= 1
      }
    }
  }
}

// MARK: - Unified Visual Tokens (Margin 4-layer palette)

/// RiC 统一视觉规范：对齐 Margin 的四层色彩体系
/// 1. 基础表面与细线（四级明度阶梯 / 纸面 / 玻璃分层材质）
/// 2. 文字与嵌套表面（主文字 / 次文字 / 半透明嵌套层）
/// 3. 强调色与同色相半透明填充（16%/23% 悬停，28%/78% 边框）
/// 4. 警示与状态色（暖橙 / 珊瑚红 / 番茄绿）
enum LearningTheme {
  // MARK: Background Personalization (Margin)

  /// 自定义背景预设色板（按明暗分组的统一色板）。
  nonisolated struct BackgroundPresetSwatch: Identifiable, Hashable, Sendable {
    let id: String
    let nameKey: String
    let hex: String
    let isLight: Bool
  }

  nonisolated static let defaultBackgroundBlur: Double = 0.80
  nonisolated static let defaultBackgroundOpacity: Double = 0.35
  nonisolated static let defaultBackgroundTintHex: String = "#1E2124"
  nonisolated static let defaultBackgroundTintOpacity: Double = 0.95

  /// 当前窗口材质是否为玻璃（Translucent）；外观皮肤与材质正交。
  static var isGlassSurface: Bool {
    _ = LearningAppearanceStore.shared.revision
    return Defaults[.learningWindowSurface] == .glass
  }

  /// 将不透明度裁剪至 0...1（0%...100%）。
  nonisolated static func clampedBackgroundOpacity(_ opacity: Double) -> Double {
    min(max(opacity, 0), 1)
  }

  /// 将模糊强度裁剪至 0...1（0%...100%）。
  nonisolated static func clampedBackgroundBlur(_ blur: Double) -> Double {
    min(max(blur, 0), 1)
  }

  /// 窗口级 NSVisualEffectView 材质：深色用 .hudWindow，浅色用 .contentBackground。
  nonisolated static func workspaceMaterial(isDark: Bool) -> NSVisualEffectView.Material {
    isDark ? .hudWindow : .contentBackground
  }

  /// 窗口级模糊强度（0...1 线性），独立于着色层不透明度。
  nonisolated static func glassBlurAlpha(_ blur: Double) -> Double {
    clampedBackgroundBlur(blur)
  }

  /// 是否显示背后模糊：玻璃材质且模糊强度 > 0 时保留窗口毛玻璃；
  /// 背景不透明度只驱动可调的半透明色调层，不再隐藏毛玻璃本身。
  nonisolated static func shouldShowGlassBackdrop(
    surface: LearningWindowSurface,
    blur: Double,
    opacity: Double? = nil
  ) -> Bool {
    surface == .glass && glassBlurAlpha(blur) > 0
  }

  /// 玻璃模式背景不透明度（0...1），语义对应设置页的「背景不透明度」。
  nonisolated static func clampedBackgroundTintOpacity(_ opacity: Double) -> Double {
    clampedBackgroundOpacity(opacity)
  }

  /// 有效背景不透明度：新键确实已持久化时使用新键；否则仅当旧版
  /// `learningBackgroundOpacity` 确实已持久化时沿用旧值，避免已保存过旧偏好的用户升级后背景突变；
  /// 两个键都未保存时使用默认 95%，而不是旧键的默认 35%。
  @MainActor
  static func effectiveBackgroundTintOpacity(
    defaultOpacity: Double? = nil,
    newOpacity: Double? = nil,
    hasStoredTintOpacity: Bool? = nil
  ) -> Double {
    let fallback = defaultOpacity ?? defaultBackgroundTintOpacity
    let raw: Double
    if let newOpacity {
      raw = newOpacity
    } else if hasStoredTintOpacity ?? isStoredInPreferences(Defaults.Keys.learningBackgroundTintOpacity) {
      raw = Defaults[.learningBackgroundTintOpacity]
    } else if isStoredInPreferences(Defaults.Keys.learningBackgroundOpacity) {
      raw = Defaults[.learningBackgroundOpacity]
    } else {
      raw = defaultOpacity ?? defaultBackgroundTintOpacity
    }
    return clampedBackgroundTintOpacity(raw.isFinite ? raw : fallback)
  }

  /// 判断偏好键是否真实写入持久化域；`Defaults.Key` 会注册默认值，
  /// `object(forKey:)` 会包含 registration domain，不能用来判断“用户是否保存过”。
  @MainActor
  private static func isStoredInPreferences(_ key: Defaults._AnyKey) -> Bool {
    let suiteName = Defaults.Keys.preferencesSuiteName
    guard let domain = key.suite.persistentDomain(forName: suiteName) else { return false }
    return domain[key.name] != nil
  }

  /// 玻璃窗口当前的有效背景不透明度（读取已保存偏好并应用旧版兜底规则）。
  @MainActor
  static func currentBackgroundTintOpacity() -> Double {
    _ = LearningAppearanceStore.shared.revision
    return effectiveBackgroundTintOpacity()
  }

  /// Margin「背景不透明度」= 95%（0.95）时对应的窗口着色 alpha。
  /// Margin 用同一个值既控制窗口底色的 alpha，也驱动 NSVisualEffectView 的强度；
  /// 这里不做二次叠加，避免 32% 叠加两层变成 54% 那种与 Margin 不符的观感。
  nonisolated static let marginDefaultWindowAlpha: Double = 0.95

  /// 将 0...1 的背景不透明度直接映射为窗口着色 alpha（与 Margin 一致：0 → 0，100 → 1）。
  nonisolated static func marginWindowAlpha(fromTintDepth depth: Double) -> Double {
    clampedBackgroundTintOpacity(depth)
  }

  /// 当前玻璃窗口着色色：用户启用自定义背景色时使用其 hex，否则用明暗基调中性色。
  /// 这是唯一的全窗口色调层，侧栏 / 卡片 / 控件都不再各自铺实底。
  nonisolated static func glassTintBaseColor(isDark: Bool, tintHex: String, customTintEnabled: Bool) -> Color {
    guard customTintEnabled, !tintHex.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      return isDark
        ? Color(.sRGB, red: 37.0 / 255, green: 39.0 / 255, blue: 41.0 / 255, opacity: 1)
        : Color(.sRGB, red: 252.0 / 255, green: 252.0 / 255, blue: 253.0 / 255, opacity: 1)
    }
    return color(fromHex: tintHex).opacity(1)
  }

  /// Margin 风格背景色调层：亮度自适应 alpha 后再按背景不透明度缩放，
  /// 贴合 Margin 的「半透明背景 = 色板颜色 × 背景不透明度 + 系统毛玻璃」合成。
  nonisolated static func backgroundGlassTintFill(isDark: Bool, opacity: Double) -> Color {
    let alpha = marginWindowAlpha(fromTintDepth: opacity)
    guard alpha > 0 else { return .clear }
    return isDark
      ? Color(.sRGB, red: 37.0 / 255, green: 39.0 / 255, blue: 41.0 / 255, opacity: alpha)
      : Color(.sRGB, red: 252.0 / 255, green: 252.0 / 255, blue: 253.0 / 255, opacity: alpha)
  }

  // MARK: Margin 背景色（与 MarginTheme 对齐）

  /// 设置页外观实时预览条的壁纸渐变（保持与预览原有配色一致）。
  nonisolated static func appearancePreviewWallpaper(isLight: Bool) -> LinearGradient {
    LinearGradient(
      colors: isLight
        ? [
          Color.white,
          Color(.sRGB, red: 236.0 / 255, green: 239.0 / 255, blue: 244.0 / 255, opacity: 1)
        ]
        : [
          Color(.sRGB, red: 43.0 / 255, green: 43.0 / 255, blue: 51.0 / 255, opacity: 1),
          Color(.sRGB, red: 26.0 / 255, green: 27.0 / 255, blue: 34.0 / 255, opacity: 1)
        ],
      startPoint: .topLeading,
      endPoint: .bottomTrailing
    )
  }

  /// 纯色画布：深色 #252729 / 浅色 #FCFCFD。
  nonisolated static func solidCanvasBackground(isDark: Bool) -> Color {
    isDark
      ? Color(.sRGB, red: 37.0 / 255, green: 39.0 / 255, blue: 41.0 / 255, opacity: 1)
      : Color(.sRGB, red: 252.0 / 255, green: 252.0 / 255, blue: 253.0 / 255, opacity: 1)
  }

  /// 纯色侧栏：深色 #303437 / 浅色 #F4F6F8。
  nonisolated static func solidSidebarBackground(isDark: Bool) -> Color {
    isDark
      ? Color(.sRGB, red: 48.0 / 255, green: 52.0 / 255, blue: 55.0 / 255, opacity: 1)
      : Color(.sRGB, red: 244.0 / 255, green: 246.0 / 255, blue: 248.0 / 255, opacity: 1)
  }

  /// 玻璃画布着色：深色 #242628 / 浅色 #FCFCFD，alpha = opacity。
  nonisolated static func canvasGlassTint(isDark: Bool, opacity: Double) -> Color {
    let alpha = clampedBackgroundOpacity(opacity)
    return isDark
      ? Color(.sRGB, red: 36.0 / 255, green: 38.0 / 255, blue: 40.0 / 255, opacity: alpha)
      : Color(.sRGB, red: 252.0 / 255, green: 252.0 / 255, blue: 253.0 / 255, opacity: alpha)
  }

  /// 玻璃侧栏着色：深色 #303437 / 浅色 #F4F6F8，alpha = opacity<=0 ? 0 : min(1, opacity+0.04)。
  nonisolated static func sidebarGlassTint(isDark: Bool, opacity: Double) -> Color {
    let clamped = clampedBackgroundOpacity(opacity)
    let alpha = clamped <= 0 ? 0 : min(1, clamped + 0.04)
    return isDark
      ? Color(.sRGB, red: 48.0 / 255, green: 52.0 / 255, blue: 55.0 / 255, opacity: alpha)
      : Color(.sRGB, red: 244.0 / 255, green: 246.0 / 255, blue: 248.0 / 255, opacity: alpha)
  }

  /// 外层窗口只铺这一层毛玻璃，避免侧栏、列表和设置分别叠加色板。
  nonisolated static func hasOpaqueSurface(_ surface: LearningWindowSurface) -> Bool {
    surface == .solid
  }

  /// 窗口是否存在不透明白底：半透明玻璃模式不会绘制实色表面。
  nonisolated static func hasOpaqueWindow(_ surface: LearningWindowSurface) -> Bool {
    hasOpaqueSurface(surface)
  }

  /// 玻璃模式的侧栏、卡片和设置面板都透明；纯色模式的返回值专供不透明模式使用。
  nonisolated static func surfaceFill(
    _ fill: Color,
    surface: LearningWindowSurface
  ) -> Color {
    hasOpaqueSurface(surface) ? fill : .clear
  }

  /// NSColor 版本，供 AppDelegate 配置窗口底色使用（玻璃模式取同一套可调色调）。
  nonisolated static func solidCanvasNSColor(isDark: Bool) -> NSColor {
    isDark
      ? NSColor(srgbRed: 37.0 / 255, green: 39.0 / 255, blue: 41.0 / 255, alpha: 1)
      : NSColor(srgbRed: 252.0 / 255, green: 252.0 / 255, blue: 253.0 / 255, alpha: 1)
  }

  /// 玻璃窗口底色：Margin 只有一个着色层，由 `MarginGlassBackdrop` 统一绘制；
  /// 窗口 backgroundColor 保持 .clear，避免两层叠加导致背景比 Margin 更实。
  @MainActor
  static func currentGlassCanvasNSColor(isDark: Bool) -> NSColor {
    .clear
  }

  /// 兼容旧调用：玻璃窗口不再单独铺底色，始终透明。
  nonisolated static func glassCanvasNSColor(isDark: Bool, opacity: Double) -> NSColor {
    .clear
  }

  /// 明暗默认背景底色：深色炭灰 / 浅色纸面。
  nonisolated static func defaultBackgroundTintHex(for isLight: Bool) -> String {
    isLight ? "#F5F1E9" : "#1E2124"
  }

  /// 自定义背景预设色板：深色 8 个 + 浅色 6 个，覆盖明暗两个维度的情绪与明度。
  nonisolated static let backgroundPresetSwatches: [BackgroundPresetSwatch] = [
    // 深色系
    BackgroundPresetSwatch(id: "slateCharcoal", nameKey: "Slate Charcoal", hex: "#1E2124", isLight: false),
    BackgroundPresetSwatch(id: "deepInk", nameKey: "Deep Ink", hex: "#14161A", isLight: false),
    BackgroundPresetSwatch(id: "graphite", nameKey: "Graphite", hex: "#26292E", isLight: false),
    BackgroundPresetSwatch(id: "warmSlate", nameKey: "Warm Slate", hex: "#272420", isLight: false),
    BackgroundPresetSwatch(id: "midnight", nameKey: "Midnight", hex: "#16202E", isLight: false),
    BackgroundPresetSwatch(id: "deepTeal", nameKey: "Deep Teal", hex: "#13262A", isLight: false),
    BackgroundPresetSwatch(id: "forest", nameKey: "Forest", hex: "#18241E", isLight: false),
    BackgroundPresetSwatch(id: "plumDusk", nameKey: "Plum Dusk", hex: "#231B26", isLight: false),
    // 浅色系
    BackgroundPresetSwatch(id: "warmPaper", nameKey: "Warm Paper", hex: "#FBF9F4", isLight: true),
    BackgroundPresetSwatch(id: "parchment", nameKey: "Parchment", hex: "#F3EDE1", isLight: true),
    BackgroundPresetSwatch(id: "softLinen", nameKey: "Soft Linen", hex: "#F7F3EA", isLight: true),
    BackgroundPresetSwatch(id: "coolMist", nameKey: "Cool Mist", hex: "#EDF1F5", isLight: true),
    BackgroundPresetSwatch(id: "sageMist", nameKey: "Sage Mist", hex: "#EBF3F0", isLight: true),
    BackgroundPresetSwatch(id: "lavenderMist", nameKey: "Lavender Mist", hex: "#F0EEF6", isLight: true)
  ]

  /// 按明暗筛选背景预设色板。
  nonisolated static func backgroundPresetSwatches(for isLight: Bool) -> [BackgroundPresetSwatch] {
    backgroundPresetSwatches.filter { $0.isLight == isLight }
  }

  // MARK: Accent Personalization (Margin)

  /// Margin 主题强调色预设：深浅皮肤自动匹配高对比 variant。
  nonisolated struct AccentPresetSwatch: Identifiable, Hashable, Sendable {
    let id: String
    let nameKey: String
    let darkHex: String
    let lightHex: String
  }

  nonisolated static let defaultAccentHex: String = "#49A3B0"

  nonisolated static let accentPresetSwatches: [AccentPresetSwatch] = [
    AccentPresetSwatch(id: "marginTeal", nameKey: "Margin Teal", darkHex: "#49A3B0", lightHex: "#2F7F8C"),
    AccentPresetSwatch(id: "marginSky", nameKey: "Margin Sky", darkHex: "#439FCF", lightHex: "#2378A4"),
    AccentPresetSwatch(id: "pomodoroMint", nameKey: "Pomodoro Mint", darkHex: "#3EB8A0", lightHex: "#218773"),
    AccentPresetSwatch(id: "marginIndigo", nameKey: "Margin Indigo", darkHex: "#9B7EDE", lightHex: "#6E52B3"),
    AccentPresetSwatch(id: "marginSlate", nameKey: "Margin Slate", darkHex: "#8593A7", lightHex: "#556377"),
    AccentPresetSwatch(id: "marginAmber", nameKey: "Margin Amber", darkHex: "#D4A359", lightHex: "#9E6E24"),
    AccentPresetSwatch(id: "warmCoral", nameKey: "Warm Coral", darkHex: "#F47788", lightHex: "#C94658"),
    AccentPresetSwatch(id: "sunsetOrange", nameKey: "Sunset Orange", darkHex: "#F4A073", lightHex: "#C3683B"),
    AccentPresetSwatch(id: "roseMist", nameKey: "Rose Mist", darkHex: "#D982B5", lightHex: "#A64D83")
  ]

  /// 将请求的强调色 hex 解析为当前画布明度下的高对比 variant（预设命中时自动切换深浅 variant）。
  nonisolated static func resolvedAccentHex(requestedHex: String, isDarkCanvas: Bool) -> String {
    let raw = requestedHex.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !raw.isEmpty else { return defaultAccentHex }
    if let preset = accentPresetSwatches.first(where: {
      $0.darkHex.caseInsensitiveCompare(raw) == .orderedSame
        || $0.lightHex.caseInsensitiveCompare(raw) == .orderedSame
    }) {
      return isDarkCanvas ? preset.darkHex : preset.lightHex
    }
    return raw
  }

  /// 解析 `#RRGGBB` / `#RRGGBBAA`（`#` 可省略）；格式无效时返回 fallback。
  nonisolated static func color(
    fromHex hex: String,
    fallback: Color = Color(red: 30.0 / 255, green: 33.0 / 255, blue: 36.0 / 255)
  ) -> Color {
    guard let rgba = parsedRGBA(fromHex: hex) else { return fallback }
    return Color(.sRGB, red: rgba.r, green: rgba.g, blue: rgba.b, opacity: rgba.a)
  }

  /// 解析 `#RRGGBB` / `#RRGGBBAA`（`#` 可省略）；格式无效时返回 fallback。
  nonisolated static func nsColor(
    fromHex hex: String,
    fallback: NSColor = NSColor(srgbRed: 30.0 / 255, green: 33.0 / 255, blue: 36.0 / 255, alpha: 1)
  ) -> NSColor {
    guard let rgba = parsedRGBA(fromHex: hex) else { return fallback }
    return NSColor(srgbRed: rgba.r, green: rgba.g, blue: rgba.b, alpha: rgba.a)
  }

  /// 将 `Color` 转为 `#RRGGBB`（sRGB），解析失败时返回默认背景色。
  nonisolated static func hexString(from color: Color) -> String {
    let ns = NSColor(color).usingColorSpace(.sRGB)
    guard let ns else { return defaultBackgroundTintHex }
    let r = UInt32(max(0, min(255, Int((ns.redComponent * 255).rounded()))))
    let g = UInt32(max(0, min(255, Int((ns.greenComponent * 255).rounded()))))
    let b = UInt32(max(0, min(255, Int((ns.blueComponent * 255).rounded()))))
    return String(format: "#%02X%02X%02X", r, g, b)
  }

  /// 解析 hex 的相对亮度（0...1，Rec.709 权重）；格式无效时返回 fallback。
  nonisolated static func relativeLuminance(ofHex hex: String, fallback: Double = 0.1) -> Double {
    guard let rgba = parsedRGBA(fromHex: hex) else { return fallback }
    return 0.2126 * rgba.r + 0.7152 * rgba.g + 0.0722 * rgba.b
  }

  /// 判断给定背景色是否属于浅雾 / 亮色系（用于自适应文字与玻璃对比度）。
  nonisolated static func isLightBackgroundHex(_ hex: String) -> Bool {
    relativeLuminance(ofHex: hex) > 0.56
  }

  /// 磨砂玻璃皮肤下当前背景是否为浅雾色，用于切换深色文字与更实的着色层。
  nonisolated static func glassUsesLightBackdrop(
    hex: String,
    customTintEnabled: Bool
  ) -> Bool {
    guard customTintEnabled else { return false }
    return isLightBackgroundHex(hex)
  }

  /// 磨砂玻璃皮肤下实际使用的着色不透明度：浅雾背景提高一点覆盖以保持对比，暗色背景保持通透。
  nonisolated static func glassTintOpacity(
    requestedOpacity: Double,
    hex: String,
    customTintEnabled: Bool
  ) -> Double {
    let clamped = min(max(requestedOpacity, 0.05), 0.95)
    guard customTintEnabled else { return clamped }
    let luminance = relativeLuminance(ofHex: hex)
    // 浅雾背景略提高不透明度，保持深色文字对比度；亮色在玻璃上仍需保持足够覆盖。
    if luminance > 0.56 {
      return min(max(clamped * 1.22 + 0.08, 0.22), 0.94)
    }
    // 过暗的背景略微收敛，保留玻璃通透感。
    if luminance < 0.12 {
      return min(max(clamped * 0.94, 0.05), 0.92)
    }
    return clamped
  }

  /// Given background whether dark text on a light canvas should be used.
  /// Legacy overload kept for AppDelegate/tests and explicit non-surface inputs.
  nonisolated static func isLightBackdrop(
    for style: LearningVisualStyle,
    tintHex: String,
    customTintEnabled: Bool,
    glassUsesLightAppearance: Bool
  ) -> Bool {
    switch style {
    case .darkPink:
      return false
    case .auroraPinkGlass:
      if customTintEnabled {
        return glassUsesLightBackdrop(hex: tintHex, customTintEnabled: true)
      }
      return glassUsesLightAppearance
    case .integratedReading:
      return true
    }
  }

  /// 兼容旧调用：磨砂玻璃未指定明暗偏好时按深色玻璃处理。
  nonisolated static func isLightBackdrop(
    for style: LearningVisualStyle,
    tintHex: String,
    customTintEnabled: Bool
  ) -> Bool {
    isLightBackdrop(
      for: style,
      tintHex: tintHex,
      customTintEnabled: customTintEnabled,
      glassUsesLightAppearance: false
    )
  }

  /// 表面感知的有效明暗：玻璃材质取独立明暗偏好，纯色材质取皮肤是否为浅色。
  nonisolated static func isLightBackdrop(
    surface: LearningWindowSurface,
    style: LearningVisualStyle,
    glassUsesLightAppearance: Bool
  ) -> Bool {
    surface == .glass ? glassUsesLightAppearance : style == .integratedReading
  }

  /// 读取共享外观观察令牌，按当前窗口材质与皮肤解析是否应使用浅色文字体系。
  static func prefersLightBackdropText(for style: LearningVisualStyle) -> Bool {
    _ = LearningAppearanceStore.shared.revision
    return isLightBackdrop(
      surface: Defaults[.learningWindowSurface],
      style: style,
      glassUsesLightAppearance: Defaults[.learningGlassUsesLightAppearance]
    )
  }

  /// 读取自定义强调色偏好并解析为当前皮肤下的实际强调色 hex。
  static func activeAccentHex(for style: LearningVisualStyle) -> String? {
    _ = LearningAppearanceStore.shared.revision
    guard Defaults[.learningCustomAccentEnabled] else { return nil }
    let requested = Defaults[.learningAccentHex]
    guard !requested.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
    return resolvedAccentHex(requestedHex: requested, isDarkCanvas: !prefersLightBackdropText(for: style))
  }

  /// 解析当前生效的强调色（未启用自定义时回落到默认深青 / 深色 teal）。
  static func resolvedAccentColor(for style: LearningVisualStyle) -> Color {
    if let hex = activeAccentHex(for: style) {
      return color(fromHex: hex, fallback: defaultAccentFallback(for: style))
    }
    return defaultAccentFallback(for: style)
  }

  private static func defaultAccentFallback(for style: LearningVisualStyle) -> Color {
    prefersLightBackdropText(for: style)
      ? color(fromHex: "#2F7F8C")
      : color(fromHex: defaultAccentHex)
  }

  /// 纯色皮肤下自定义背景着色的有效混合比例：按着色亮度约束上限，避免破坏主文字对比度。
  nonisolated static func solidBackgroundTintFraction(
    for style: LearningVisualStyle,
    hex: String,
    requestedOpacity: Double
  ) -> Double {
    let opacity = min(max(requestedOpacity, 0.05), 0.95)
    guard let rgba = parsedRGBA(fromHex: hex) else { return 0 }
    let luminance = 0.2126 * rgba.r + 0.7152 * rgba.g + 0.0722 * rgba.b
    if style == .darkPink {
      // 深色画布使用浅色文字：着色越亮越压低混合上限，保持正文对比度。
      let t = min(max((luminance - 0.25) / 0.50, 0), 1)
      let cap = 0.88 + (0.10 - 0.88) * t
      return min(opacity * 0.92, cap)
    }
    // 浅色纸面使用深色文字：着色越深越压低混合上限，保持正文对比度。
    let t = min(max((0.55 - luminance) / 0.40, 0), 1)
    let cap = 0.55 + (0.08 - 0.55) * t
    return min(opacity * 0.62, cap)
  }

  /// 纯色皮肤的实心表面：按当前有效明暗取 Margin 纯色画布色（玻璃皮肤返回透明由窗口模糊层承担）。
  private static func tintedSolidSurface(_ base: NSColor, for style: LearningVisualStyle) -> Color {
    guard isGlassSurface else { return Color(nsColor: base) }
    return .clear
  }

  private nonisolated static func parsedRGBA(fromHex hex: String) -> (r: Double, g: Double, b: Double, a: Double)? {
    var raw = hex.trimmingCharacters(in: .whitespacesAndNewlines)
    if raw.hasPrefix("#") { raw.removeFirst() }
    guard raw.count == 6 || raw.count == 8, let value = UInt64(raw, radix: 16) else { return nil }
    if raw.count == 6 {
      return (
        Double((value >> 16) & 0xFF) / 255.0,
        Double((value >> 8) & 0xFF) / 255.0,
        Double(value & 0xFF) / 255.0,
        1.0
      )
    }
    return (
      Double((value >> 24) & 0xFF) / 255.0,
      Double((value >> 16) & 0xFF) / 255.0,
      Double((value >> 8) & 0xFF) / 255.0,
      Double(value & 0xFF) / 255.0
    )
  }

  // MARK: Radius Scale (统一圆角梯度)
  static let microCornerRadius: CGFloat = 4
  static let smallCornerRadius: CGFloat = 6
  static let itemCornerRadius: CGFloat = 8
  static let cardCornerRadius: CGFloat = 12
  static let bookCornerRadius: CGFloat = 14
  static let canvasCornerRadius: CGFloat = 16

  // MARK: Spacing & Border Scale
  static let cardPadding: CGFloat = 14
  static let windowInsetPadding: CGFloat = 10
  static let thinBorderWidth: CGFloat = 0.75
  static let hairlineWidth: CGFloat = 1

  // MARK: Layer 1 — Base Surfaces & Hairlines (Margin)

  // Margin 纯色画布：侧栏 #303437 / 画布（词表列与详情）#252729
  private nonisolated static let obsidianSidebarColor = NSColor(
    srgbRed: 48.0 / 255, green: 52.0 / 255, blue: 55.0 / 255, alpha: 1 // #303437
  )
  private nonisolated static let obsidianListColor = NSColor(
    srgbRed: 37.0 / 255, green: 39.0 / 255, blue: 41.0 / 255, alpha: 1 // #252729
  )
  private nonisolated static let obsidianCanvasColor = NSColor(
    srgbRed: 37.0 / 255, green: 39.0 / 255, blue: 41.0 / 255, alpha: 1 // #252729
  )
  private nonisolated static let obsidianCardColor = NSColor(
    srgbRed: 46.0 / 255, green: 50.0 / 255, blue: 54.0 / 255, alpha: 1 // #2E3236
  )
  private nonisolated static let obsidianControlColor = NSColor(
    srgbRed: 46.0 / 255, green: 50.0 / 255, blue: 54.0 / 255, alpha: 1 // #2E3236
  )
  private nonisolated static let obsidianControlHoverColor = NSColor(
    srgbRed: 56.0 / 255, green: 60.0 / 255, blue: 64.0 / 255, alpha: 1 // #383C40
  )

  // 纸感浅色：Margin 纯色浅色画布与侧栏
  private nonisolated static let paperSidebarColor = NSColor(
    srgbRed: 244.0 / 255, green: 246.0 / 255, blue: 248.0 / 255, alpha: 1 // #F4F6F8
  )
  private nonisolated static let paperListColor = NSColor(
    srgbRed: 252.0 / 255, green: 252.0 / 255, blue: 253.0 / 255, alpha: 1 // #FCFCFD
  )
  private nonisolated static let paperCanvasColor = NSColor(
    srgbRed: 252.0 / 255, green: 252.0 / 255, blue: 253.0 / 255, alpha: 1 // #FCFCFD
  )
  private nonisolated static let paperCardColor = NSColor(
    srgbRed: 255.0 / 255, green: 254.0 / 255, blue: 251.0 / 255, alpha: 1 // #FFFEFB
  )

  static let darkCanvas = Color(nsColor: obsidianCanvasColor)
  static let darkSidebar = Color(nsColor: obsidianSidebarColor)
  static let darkList = Color(nsColor: obsidianListColor)
  static let darkCard = Color(nsColor: obsidianCardColor)
  static let darkControl = Color(nsColor: obsidianControlColor)
  static let darkControlHover = Color(nsColor: obsidianControlHoverColor)
  static let lightSidebar = Color(nsColor: paperSidebarColor)
  static let lightList = Color(nsColor: paperListColor)
  static let lightCanvas = Color(nsColor: paperCanvasColor)
  static let lightCard = Color(nsColor: paperCardColor)

  // MARK: Layer 2 — Text & Nested Surfaces

  static let primaryTextDark = Color(red: 236.0 / 255, green: 240.0 / 255, blue: 244.0 / 255) // #ECF0F4
  static let secondaryTextDark = Color(red: 158.0 / 255, green: 168.0 / 255, blue: 179.0 / 255) // #9EA8B3
  static let primaryTextLight = Color(red: 28.0 / 255, green: 30.0 / 255, blue: 34.0 / 255) // #1C1E22
  static let secondaryTextLight = Color(red: 96.0 / 255, green: 104.0 / 255, blue: 116.0 / 255) // #606874

  /// 主文字色（按皮肤与有效背景解析；磨砂玻璃浅雾背景自动切换为深色文字）。
  static func primaryText(for style: LearningVisualStyle) -> Color {
    prefersLightBackdropText(for: style) ? primaryTextLight : primaryTextDark
  }

  /// 次文字色（按皮肤与有效背景解析；磨砂玻璃浅雾背景自动切换为深色文字）。
  static func secondaryText(for style: LearningVisualStyle) -> Color {
    prefersLightBackdropText(for: style) ? secondaryTextLight : secondaryTextDark
  }

  /// 细线颜色（无边框画布：深色冷白 6% / 抬升 8%，浅色墨黑 5% / 抬升 8%）。
  static func hairline(for style: LearningVisualStyle, elevated: Bool = false) -> Color {
    switch style {
    case .darkPink:
      return Color(red: 232.0 / 255, green: 238.0 / 255, blue: 244.0 / 255)
        .opacity(elevated ? 0.08 : 0.06)
    case .auroraPinkGlass:
      if prefersLightBackdropText(for: style) {
        return Color(red: 24.0 / 255, green: 28.0 / 255, blue: 36.0 / 255)
          .opacity(elevated ? 0.08 : 0.05)
      }
      return Color.white.opacity(elevated ? 0.08 : 0.06)
    case .integratedReading:
      return Color(red: 24.0 / 255, green: 28.0 / 255, blue: 36.0 / 255)
        .opacity(elevated ? 0.08 : 0.05)
    }
  }

  /// 嵌套覆盖层（Margin nestedOverlay：深色白 5% / 浅色墨黑 5%）。
  static func nestedOverlay(for style: LearningVisualStyle, alpha: CGFloat = 0.05) -> Color {
    switch style {
    case .darkPink:
      return Color.white.opacity(alpha)
    case .auroraPinkGlass:
      if prefersLightBackdropText(for: style) {
        return Color(red: 15.0 / 255, green: 18.0 / 255, blue: 24.0 / 255).opacity(alpha)
      }
      return Color.white.opacity(alpha)
    case .integratedReading:
      return Color(red: 15.0 / 255, green: 18.0 / 255, blue: 24.0 / 255).opacity(alpha)
    }
  }

  // MARK: Layer 3 — Accents & Same-Hue Translucent Fills

  /// 深色工作台主强调色（Margin palette teal #49a3b0）。
  private nonisolated static let darkAccentColor = NSColor(
    srgbRed: 73.0 / 255, green: 163.0 / 255, blue: 176.0 / 255, alpha: 1
  )

  static let darkAccent = Color(nsColor: darkAccentColor)

  /// 掌握、打卡和收录高亮：按当前皮肤与自定义强调色解析，并通过外观令牌驱动刷新。
  static var accent: Color {
    primaryAccent(for: Defaults[.learningVisualStyle])
  }
  /// 深墨玉青（浅色纸感模式高对比强调色）。
  static let deepJade = Color(red: 47.0 / 255, green: 127.0 / 255, blue: 140.0 / 255) // #2F7F8C
  /// 石板蓝（Margin palette slate #8593a7）：沉稳强调 / 次级信息。
  static let slate = Color(red: 133.0 / 255, green: 147.0 / 255, blue: 167.0 / 255) // #8593A7

  /// 深色工作台使用 teal，浅色纸感或浅雾玻璃使用深青（不再读取系统 colorScheme）。
  static func adaptiveSlate(for style: LearningVisualStyle) -> Color {
    prefersLightBackdropText(for: style) ? deepJade : darkAccent
  }

  /// 柔天蓝（Margin palette sky #439fcf）：简单(Easy) / 新词 / 轻量提示。
  static let softBlue = Color(red: 67.0 / 255, green: 159.0 / 255, blue: 207.0 / 255) // #439FCF
  /// 暖琥珀（Margin palette amber #d4a359）：困难(Hard) / 未匹配 / 提醒与待处理。
  static let amber = Color(red: 212.0 / 255, green: 163.0 / 255, blue: 89.0 / 255) // #D4A359
  /// 柔珊瑚（Margin currentTimeRed #f47788）：忘记(Again) / 逾期 / 危险操作。
  static let coral = Color(red: 244.0 / 255, green: 119.0 / 255, blue: 136.0 / 255) // #F47788
  /// 靛紫（Margin palette purple #9b7ede）：复习巩固 / 累计成长。
  static let indigo = Color(red: 155.0 / 255, green: 126.0 / 255, blue: 222.0 / 255) // #9B7EDE
  /// 暖橙（Margin warningOrange #f4a073）：警示 / 困难。
  static let warningOrange = Color(red: 244.0 / 255, green: 160.0 / 255, blue: 115.0 / 255) // #F4A073
  /// 番茄绿（Margin pomodoroGreen #3eb8a0）：掌握 / 完成 / 良好。
  static let pomodoroGreen = Color(red: 62.0 / 255, green: 184.0 / 255, blue: 160.0 / 255) // #3EB8A0

  /// 全站唯一 FSRS 4 档评分语义色（复习页、词汇详情、统计页强制一致）。
  static func fsrsRatingColor(_ rating: FSRSRating) -> Color {
    switch rating {
    case .again: return coral
    case .hard: return warningOrange
    case .good: return pomodoroGreen
    case .easy: return softBlue
    }
  }

  // MARK: - Multi-Style Workbench Tokens

  /// 曜石深色画布环境光（极克制的左上冷光 + 右下暖光）。
  static func ambientGlow(for style: LearningVisualStyle) -> LinearGradient? {
    guard style == .darkPink else { return nil }
    return LinearGradient(
      colors: [
        Color(red: 92.0 / 255, green: 148.0 / 255, blue: 164.0 / 255).opacity(0.07),
        Color.clear,
        Color(red: 160.0 / 255, green: 132.0 / 255, blue: 96.0 / 255).opacity(0.04)
      ],
      startPoint: .topLeading,
      endPoint: .bottomTrailing
    )
  }

  /// 左侧导航栏背景色：整窗共用唯一画布（玻璃透明透出根部模糊与色调层，纯色与主画布同色）。
  @MainActor
  static func sidebarBackground(for style: LearningVisualStyle) -> Color {
    guard isGlassSurface else {
      return prefersLightBackdropText(for: style)
        ? solidCanvasBackground(isDark: false)
        : solidCanvasBackground(isDark: true)
    }
    return .clear
  }

  /// 左侧导航栏与主内容区之间的分割线色（无边框画布：极弱，仅保留最轻微分界）。
  static func sidebarSeparator(for style: LearningVisualStyle) -> Color {
    switch style {
    case .darkPink, .integratedReading:
      return hairline(for: style)
    case .auroraPinkGlass:
      if prefersLightBackdropText(for: style) {
        return Color(red: 24.0 / 255, green: 28.0 / 255, blue: 36.0 / 255).opacity(0.05)
      }
      return Color.white.opacity(0.06)
    }
  }

  /// 主题主强调色：优先使用用户自定义强调色；默认深色/玻璃共用 teal，浅色使用深青。
  static func primaryAccent(for style: LearningVisualStyle) -> Color {
    resolvedAccentColor(for: style)
  }

  /// 左侧导航栏选中项背景色（无边框画布：玻璃模式保留低饱和主题色填充与细描边层次）。
  static func sidebarSelectedFill(for style: LearningVisualStyle) -> Color {
    let accent = primaryAccent(for: style)
    if isGlassSurface {
      return accent.opacity(prefersLightBackdropText(for: style) ? 0.14 : 0.16)
    }
    if prefersLightBackdropText(for: style) {
      return accent.opacity(0.14)
    }
    switch style {
    case .darkPink:
      return accent.opacity(0.16)
    case .auroraPinkGlass:
      return accent.opacity(0.16)
    case .integratedReading:
      return accent.opacity(0.14)
    }
  }

  /// 左侧导航栏选中项描边色（玻璃与纯色模式均保留同色细描边，确保三态可辨）。
  static func sidebarSelectedBorder(for style: LearningVisualStyle) -> Color {
    primaryAccent(for: style).opacity(prefersLightBackdropText(for: style) ? 0.22 : 0.28)
  }

  /// 左侧导航栏选中项文字与图标前景色。
  static func sidebarSelectedForeground(for style: LearningVisualStyle) -> Color {
    primaryAccent(for: style)
  }

  /// 左侧导航栏底部状态条背景色。
  static func sidebarFooterPillFill(for style: LearningVisualStyle) -> Color {
    switch style {
    case .darkPink:
      return darkControl
    case .auroraPinkGlass:
      if prefersLightBackdropText(for: style) {
        return Color(red: 24.0 / 255, green: 28.0 / 255, blue: 36.0 / 255).opacity(0.06)
      }
      return Color.white.opacity(0.07)
    case .integratedReading:
      return Color(red: 24.0 / 255, green: 28.0 / 255, blue: 36.0 / 255).opacity(0.06)
    }
  }

  /// 中间词表列背景色：玻璃材质透明、直接复用窗口模糊；纯色用 Margin 画布色。
  @MainActor
  static func listColumnBackground(for style: LearningVisualStyle) -> Color {
    guard isGlassSurface else {
      return prefersLightBackdropText(for: style)
        ? solidCanvasBackground(isDark: false)
        : solidCanvasBackground(isDark: true)
    }
    return .clear
  }

  /// 右侧详情区、设置页和主内容画布背景色：玻璃材质透明、直接复用窗口模糊；纯色用 Margin 画布色。
  @MainActor
  static func detailCanvasBackground(for style: LearningVisualStyle) -> Color {
    guard isGlassSurface else {
      return prefersLightBackdropText(for: style)
        ? solidCanvasBackground(isDark: false)
        : solidCanvasBackground(isDark: true)
    }
    return .clear
  }

  /// 列与列之间的分割线颜色（无边框画布：几乎隐形的 4%–5% 明度线）。
  static func columnSeparatorColor(for style: LearningVisualStyle) -> Color {
    switch style {
    case .darkPink, .integratedReading:
      return hairline(for: style).opacity(0.75)
    case .auroraPinkGlass:
      if prefersLightBackdropText(for: style) {
        return Color(red: 24.0 / 255, green: 28.0 / 255, blue: 36.0 / 255).opacity(0.04)
      }
      return Color.white.opacity(0.045)
    }
  }

  /// 内容区块标题强调色（如「核心释义」「单词提取与逐词解释」「语境例句」）。
  static func sectionAccent(for style: LearningVisualStyle) -> Color {
    primaryAccent(for: style)
  }

  /// 强调色徽章 / 按钮填充色（Margin blockFill：深色 16%/23%，浅色 13%/20%）。
  static func accentBadgeFill(for style: LearningVisualStyle, isHovered: Bool = false) -> Color {
    let accent = primaryAccent(for: style)
    let isLight = prefersLightBackdropText(for: style)
    return accent.opacity(isHovered ? (isLight ? 0.20 : 0.23) : (isLight ? 0.13 : 0.16))
  }

  /// 强调色徽章 / 按钮前景色。
  static func accentBadgeForeground(for style: LearningVisualStyle) -> Color {
    primaryAccent(for: style)
  }

  /// 强调色徽章 / 按钮描边色（无边框画布：弱化至 14%–22%，避免亮边）。
  static func accentBadgeBorder(for style: LearningVisualStyle, isHovered: Bool = false) -> Color {
    let accent = primaryAccent(for: style)
    let isLight = prefersLightBackdropText(for: style)
    return accent.opacity(isHovered ? (isLight ? 0.20 : 0.22) : (isLight ? 0.14 : 0.16))
  }

  /// 词汇列表选中行背景色（低饱和主题色填充；玻璃与纯色模式均保持清晰选中反馈）。
  static func selectedListRowFill(for style: LearningVisualStyle) -> Color {
    primaryAccent(for: style).opacity(prefersLightBackdropText(for: style) ? 0.14 : 0.17)
  }

  /// 词汇列表选中行描边色（同色细描边，玻璃模式下同样可见）。
  static func selectedListRowBorder(for style: LearningVisualStyle) -> Color {
    primaryAccent(for: style).opacity(prefersLightBackdropText(for: style) ? 0.22 : 0.28)
  }

  /// 侧栏、列表、详情、卡片与控件填充：玻璃模式返回克制的半透明微明度差浮层，纯色模式保留完整色样。
  @MainActor
  static func surfaceFill(for style: LearningVisualStyle) -> Color {
    let surface = Defaults[.learningWindowSurface]
    _ = LearningAppearanceStore.shared.revision
    if !hasOpaqueSurface(surface) {
      return prefersLightBackdropText(for: style)
        ? Color(red: 24.0 / 255, green: 28.0 / 255, blue: 36.0 / 255).opacity(0.035)
        : Color.white.opacity(0.04)
    }
    return preferredSolidCanvasFill(for: style)
  }

  @MainActor
  static var sidebarSurfaceFill: Color {
    let surface = Defaults[.learningWindowSurface]
    _ = LearningAppearanceStore.shared.revision
    if !hasOpaqueSurface(surface) {
      let style = Defaults[.learningVisualStyle]
      return prefersLightBackdropText(for: style)
        ? Color(red: 24.0 / 255, green: 28.0 / 255, blue: 36.0 / 255).opacity(0.028)
        : Color.white.opacity(0.032)
    }
    return sidebarBackground(for: Defaults[.learningVisualStyle])
  }

  private static func preferredSolidCanvasFill(for style: LearningVisualStyle) -> Color {
    prefersLightBackdropText(for: style)
      ? solidCanvasBackground(isDark: false)
      : solidCanvasBackground(isDark: true)
  }

  @MainActor
  static func surfaceCardFill(for style: LearningVisualStyle) -> Color {
    if !Defaults[.learningWindowSurface].isGlass {
      return preferredSolidCanvasFill(for: style)
    }
    return prefersLightBackdropText(for: style)
      ? Color(red: 24.0 / 255, green: 28.0 / 255, blue: 36.0 / 255).opacity(0.042)
      : Color.white.opacity(0.048)
  }

  /// 控件底色：玻璃模式使用克制的半透明浮层（悬停略亮），纯色模式沿用原色样。
  @MainActor
  static func controlSurfaceFill(for style: LearningVisualStyle, isHovered: Bool = false) -> Color {
    let surface = Defaults[.learningWindowSurface]
    _ = LearningAppearanceStore.shared.revision
    if !hasOpaqueSurface(surface) {
      if prefersLightBackdropText(for: style) {
        return Color(red: 24.0 / 255, green: 28.0 / 255, blue: 36.0 / 255)
          .opacity(isHovered ? 0.07 : 0.04)
      }
      return Color.white.opacity(isHovered ? 0.075 : 0.042)
    }
    switch style {
    case .darkPink:
      return Color.white.opacity(isHovered ? 0.09 : 0.055)
    case .auroraPinkGlass:
      if prefersLightBackdropText(for: style) {
        return Color(red: 24.0 / 255, green: 28.0 / 255, blue: 36.0 / 255)
          .opacity(isHovered ? 0.09 : 0.055)
      }
      return Color.white.opacity(isHovered ? 0.12 : 0.07)
    case .integratedReading:
      return Color(red: 24.0 / 255, green: 28.0 / 255, blue: 36.0 / 255).opacity(isHovered ? 0.065 : 0.04)
    }
  }

  /// 卡片填充：玻璃模式保留极淡半透明底色 + 细描边区分层级；纯色模式沿用实色卡片。
  @MainActor
  static func cardSurfaceFill(for style: LearningVisualStyle) -> Color {
    let surface = Defaults[.learningWindowSurface]
    _ = LearningAppearanceStore.shared.revision
    if !hasOpaqueSurface(surface) {
      return prefersLightBackdropText(for: style)
        ? Color(red: 24.0 / 255, green: 28.0 / 255, blue: 36.0 / 255).opacity(0.042)
        : Color.white.opacity(0.048)
    }
    if style == .auroraPinkGlass {
      return prefersLightBackdropText(for: style)
        ? Color.white.opacity(0.30)
        : Color.white.opacity(0.045)
    }
    return surfaceCardFill(for: style)
  }

  /// 卡片容器描边色。
  static func surfaceCardBorder(for style: LearningVisualStyle, isHovered: Bool = false) -> Color {
    hairline(for: style, elevated: isHovered)
  }

  /// 玻璃模式下无实底控件的细线边界，保证控件与下层毛玻璃之间仍有可辨识的层级。
  static func cardRimColor(for style: LearningVisualStyle, isHovered: Bool = false) -> Color {
    switch style {
    case .auroraPinkGlass:
      if prefersLightBackdropText(for: style) {
        return Color.black.opacity(isHovered ? 0.09 : 0.075)
      }
      return Color.white.opacity(isHovered ? 0.09 : 0.075)
    case .darkPink, .integratedReading:
      return hairline(for: style, elevated: isHovered)
    }
  }

  /// 卡片折光边渐变（无边框画布：暗色玻璃顶部微亮 1px 高光并向下自然衰减；浅色保持克制墨线）。
  static func cardRimGradient(for style: LearningVisualStyle, isHovered: Bool = false) -> LinearGradient {
    switch style {
    case .auroraPinkGlass:
      if prefersLightBackdropText(for: style) {
        return LinearGradient(
          colors: [
            Color.black.opacity(isHovered ? 0.08 : 0.07),
            Color.black.opacity(isHovered ? 0.06 : 0.05),
            Color.black.opacity(0.04)
          ],
          startPoint: .topLeading,
          endPoint: .bottomTrailing
        )
      }
      return LinearGradient(
        colors: [
          Color.white.opacity(isHovered ? 0.20 : 0.16),
          Color.white.opacity(isHovered ? 0.08 : 0.07),
          Color.white.opacity(isHovered ? 0.03 : 0.025)
        ],
        startPoint: .top,
        endPoint: .bottom
      )
    case .darkPink:
      let rim = Color(red: 232.0 / 255, green: 238.0 / 255, blue: 244.0 / 255)
      return LinearGradient(
        colors: [
          rim.opacity(isHovered ? 0.21 : 0.16),
          rim.opacity(isHovered ? 0.09 : 0.08),
          rim.opacity(isHovered ? 0.035 : 0.03)
        ],
        startPoint: .top,
        endPoint: .bottom
      )
    case .integratedReading:
      let border = surfaceCardBorder(for: style, isHovered: isHovered)
      return LinearGradient(colors: [border, border], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
  }

  /// 嵌套浮层填充：玻璃模式保留极淡半透明浮层（悬停略亮），纯色模式保留 Margin 的悬停与选中层次。
  @MainActor
  static func nestedSurfaceFill(for style: LearningVisualStyle, isHovered: Bool = false) -> Color {
    let surface = Defaults[.learningWindowSurface]
    _ = LearningAppearanceStore.shared.revision
    if !hasOpaqueSurface(surface) {
      if prefersLightBackdropText(for: style) {
        return Color(red: 24.0 / 255, green: 28.0 / 255, blue: 36.0 / 255)
          .opacity(isHovered ? 0.07 : 0.038)
      }
      return Color.white.opacity(isHovered ? 0.075 : 0.04)
    }
    switch style {
    case .darkPink:
      return Color.white.opacity(isHovered ? 0.08 : 0.045)
    case .auroraPinkGlass:
      if prefersLightBackdropText(for: style) {
        return Color(red: 24.0 / 255, green: 28.0 / 255, blue: 36.0 / 255)
          .opacity(isHovered ? 0.08 : 0.045)
      }
      return Color.white.opacity(isHovered ? 0.10 : 0.055)
    case .integratedReading:
      return Color(red: 24.0 / 255, green: 28.0 / 255, blue: 36.0 / 255).opacity(isHovered ? 0.07 : 0.04)
    }
  }

  /// 嵌套子区块描边色（无边框画布：统一柔和至 5%–6%）。
  static func nestedSurfaceBorder(for style: LearningVisualStyle) -> Color {
    switch style {
    case .darkPink:
      return Color.white.opacity(0.06)
    case .auroraPinkGlass:
      if prefersLightBackdropText(for: style) {
        return Color(red: 24.0 / 255, green: 28.0 / 255, blue: 36.0 / 255).opacity(0.05)
      }
      return Color.white.opacity(0.06)
    case .integratedReading:
      return Color(red: 24.0 / 255, green: 28.0 / 255, blue: 36.0 / 255).opacity(0.05)
    }
  }

  /// 轻量控件描边色（未聚焦收敛至柔和 hairline，聚焦保留弱化强调色）。
  static func controlSurfaceBorder(for style: LearningVisualStyle, isFocused: Bool = false) -> Color {
    if isFocused {
      return sectionAccent(for: style).opacity(0.42)
    }
    if isGlassSurface {
      return cardRimColor(for: style)
    }
    return hairline(for: style)
  }

  // MARK: Legacy-Compatible Dynamic Surface Tokens
  static var surfaceBackground: Color {
    Color(nsColor: .controlBackgroundColor)
  }

  static var hairlineBorder: Color {
    Color.primary.opacity(0.10)
  }

  static var selectedFill: Color {
    Color.accentColor.opacity(0.12)
  }

  // MARK: Adaptive Surfaces (style-driven; never read system colorScheme)

  /// 玻璃模式下卡片仍保留极淡半透明底色与细描边，纯色模式沿用实色卡片。
  @MainActor
  static func glassCardFill(for style: LearningVisualStyle) -> Color {
    cardSurfaceFill(for: style)
  }

  static func glassControlFill(for style: LearningVisualStyle, isHovered: Bool = false) -> Color {
    controlSurfaceFill(for: style, isHovered: isHovered)
  }

  static func specularRimGradient(for style: LearningVisualStyle, isHovered: Bool = false) -> LinearGradient {
    switch style {
    case .auroraPinkGlass:
      return cardRimGradient(for: style, isHovered: isHovered)
    case .darkPink, .integratedReading:
      let border = hairline(for: style, elevated: isHovered)
      return LinearGradient(colors: [border, border], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
  }

  static func cardShadowColor(for style: LearningVisualStyle, isHovered: Bool = false) -> Color {
    switch style {
    case .darkPink:
      return Color.black.opacity(isHovered ? 0.28 : 0.20)
    case .auroraPinkGlass:
      return Color.black.opacity(isHovered ? 0.20 : 0.12)
    case .integratedReading:
      return Color(red: 24.0 / 255, green: 28.0 / 255, blue: 36.0 / 255).opacity(isHovered ? 0.10 : 0.06)
    }
  }

  /// 主 CTA 按钮填充色（优先自定义强调色；默认深色 teal / 浅色深青）。
  static func primaryCTAFill(for style: LearningVisualStyle, isHovered: Bool = false) -> Color {
    primaryAccent(for: style).opacity(isHovered ? 1.0 : 0.92)
  }

  /// 主 CTA 按钮文字前景色：按当前有效强调色填充的线性相对亮度自动选择高对比黑/白。
  static func primaryCTAForeground(for style: LearningVisualStyle) -> Color {
    let fallbackHex = prefersLightBackdropText(for: style) ? "#2F7F8C" : defaultAccentHex
    let requestedHex = activeAccentHex(for: style) ?? fallbackHex
    let validHex = parsedRGBA(fromHex: requestedHex) != nil ? requestedHex : fallbackHex
    return primaryCTAForeground(forAccentHex: validHex)
  }

  /// 按给定强调色 hex 选择主 CTA 前景：浅亮填充用深墨文字，深色填充用白字。
  nonisolated static func primaryCTAForeground(forAccentHex hex: String) -> Color {
    prefersDarkForeground(onHex: hex)
      ? Color(red: 10.0 / 255, green: 18.0 / 255, blue: 20.0 / 255)
      : Color.white
  }

  /// WCAG 2.x sRGB 线性化相对亮度（0...1）；格式无效时返回 fallback。
  nonisolated static func linearRelativeLuminance(ofHex hex: String, fallback: Double = 0.1) -> Double {
    guard let rgba = parsedRGBA(fromHex: hex) else { return fallback }
    func linearize(_ channel: Double) -> Double {
      channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
    }
    return 0.2126 * linearize(rgba.r)
      + 0.7152 * linearize(rgba.g)
      + 0.0722 * linearize(rgba.b)
  }

  /// 比较白色与深墨在给定背景上的对比度，返回是否应使用深色文字。
  nonisolated static func prefersDarkForeground(onHex backgroundHex: String) -> Bool {
    let backgroundLuminance = linearRelativeLuminance(ofHex: backgroundHex)
    let whiteContrast = 1.05 / (backgroundLuminance + 0.05)
    let darkInkLuminance = linearRelativeLuminance(ofHex: "#0A1214")
    let darkContrast = (backgroundLuminance + 0.05) / (darkInkLuminance + 0.05)
    return darkContrast >= whiteContrast
  }

  /// 三态自适应热力图色阶（0...4，Margin 同色相递进）。
  static func heatmapColor(level: Int, style: LearningVisualStyle) -> Color {
    let accent = primaryAccent(for: style)
    if prefersLightBackdropText(for: style) {
      switch level {
      case 0:
        return Color(red: 24.0 / 255, green: 28.0 / 255, blue: 36.0 / 255).opacity(0.055)
      case 1:
        return accent.opacity(0.24)
      case 2:
        return accent.opacity(0.44)
      case 3:
        return accent.opacity(0.68)
      default:
        return accent
      }
    }
    switch level {
    case 0:
      return Color.white.opacity(0.06)
    case 1:
      return accent.opacity(0.28)
    case 2:
      return accent.opacity(0.48)
    case 3:
      return accent.opacity(0.72)
    default:
      return accent
    }
  }
}
