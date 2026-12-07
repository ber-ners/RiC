import AppKit
import ObjectiveC.runtime
import SwiftUI

// MARK: - Unified Motion System

/// RiC 统一动效规范（全局收口曲线与时长，并支持系统「减弱动态效果」）。
enum LearningMotion {
  /// 所有悬停态（边框提亮、行高亮、图标显露）。
  static let hover: Animation = .easeOut(duration: 0.12)

  /// 轻快弹性交互（侧边栏选中囊、液态分段滑块、胶囊切换、面板展开收起）。
  static let snappy: Animation = .spring(duration: 0.24, bounce: 0.08)

  /// 顺滑阻尼过渡（卡片上浮、闪卡翻面与切题、进度条与进度环推进）。
  static let smooth: Animation = .spring(duration: 0.30, bounce: 0.05)

  /// 主模块切换与页面级淡入。
  static let page: Animation = .easeInOut(duration: 0.18)

  /// 结合系统无障碍设置返回最终动画；开启「减弱动态效果」时自动退化或关闭。
  static func resolve(_ animation: Animation, reduceMotion: Bool) -> Animation? {
    reduceMotion ? nil : animation
  }
}

// MARK: - Unified Typography Scale

/// 全站语义字阶，逐步替代零散的 `.font(.system(size: ...))`。
enum LearningFont {
  static let sectionTitle: Font = .system(size: 14, weight: .semibold)
  static let wordDisplay: Font = .system(size: 32, weight: .bold, design: .rounded)
  static let metricLarge: Font = .system(size: 22, weight: .bold, design: .rounded)
  static let metricMedium: Font = .system(size: 18, weight: .bold, design: .rounded)
  static let body: Font = .body
  static let callout: Font = .callout
  static let caption: Font = .caption
  static let micro: Font = .system(size: 10, weight: .medium)
}

// MARK: - Visual Style System (黑粉工作台 / 粉雾玻璃 / 精读一体工作台)

/// RiC 视觉风格：可在「黑粉工作台」、「粉雾玻璃」与「精读一体工作台」之间即时切换。
nonisolated enum LearningVisualStyle: String, CaseIterable, Identifiable, Codable, Sendable {
  /// 保留既有偏好存储值，以便原深色主题直接切换为黑粉工作台。
  case darkPink = "obsidianJade"
  /// 粉雾玻璃：暗色毛玻璃卡片 + 柔粉极光弥散环境光背景（Dark Glassmorphism + Aurora Ambient Glow）。
  case auroraPinkGlass = "auroraPinkGlass"
  /// 精读一体工作台：纯净白列表与专注阅读面 + 轻量标签切换「拆词 / 例句 / 档案」。
  case integratedReading = "integratedReading"

  var id: String { rawValue }

  var displayName: String {
    switch self {
    case .darkPink: return NSLocalizedString("Dark Pink Workbench", comment: "")
    case .auroraPinkGlass: return NSLocalizedString("Pink Mist Glass", comment: "")
    case .integratedReading: return NSLocalizedString("Integrated Close-Reading Workbench", comment: "")
    }
  }

  var systemImage: String {
    switch self {
    case .darkPink: return "moon.stars.fill"
    case .auroraPinkGlass: return "sparkles"
    case .integratedReading: return "book.pages.fill"
    }
  }

  var preferredColorScheme: ColorScheme {
    switch self {
    case .darkPink, .auroraPinkGlass: return .dark
    case .integratedReading: return .light
    }
  }

  var isDarkCanvas: Bool {
    self == .darkPink || self == .auroraPinkGlass
  }

  var isGlassAmbient: Bool {
    self == .auroraPinkGlass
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

// MARK: - Unified Visual Tokens (Dual Style: 黑粉工作台 & 精读一体工作台)

/// RiC 统一视觉规范（支持「黑粉工作台」与「精读一体工作台」双风格切换）。
enum LearningTheme {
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

  // MARK: Semantic Color Palette (全站语义色板)
  private nonisolated static let darkAccentColor = NSColor(
    srgbRed: 241.0 / 255, green: 119.0 / 255, blue: 175.0 / 255, alpha: 1
  )

  static let darkAccent = Color(nsColor: darkAccentColor)

  /// 掌握、打卡和收录高亮随工作台外观切换。
  static let accent = Color(nsColor: NSColor(name: nil) { appearance in
    appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
      ? darkAccentColor
      : NSColor(srgbRed: 0.14, green: 0.78, blue: 0.56, alpha: 1)
  })
  /// 深墨玉青（浅色精读模式高对比强调色）
  static let deepJade = Color(red: 0.06, green: 0.49, blue: 0.38)
  /// 石板蓝：主操作 / 趋势对比 / 沉稳强调
  static let slate = Color(red: 0.10, green: 0.15, blue: 0.22)

  /// 深色工作台使用粉色，浅色精读使用深青色。
  static func adaptiveSlate(for colorScheme: ColorScheme) -> Color {
    colorScheme == .dark ? darkAccent : deepJade
  }

  /// 柔天蓝：简单(Easy) / 新词 / 轻量提示
  static let softBlue = Color(red: 0.38, green: 0.56, blue: 0.84)
  /// 暖琥珀：困难(Hard) / 未匹配 / 提醒与待处理
  static let amber = Color(red: 0.90, green: 0.60, blue: 0.26)
  /// 柔珊瑚：忘记(Again) / 逾期 / 危险操作
  static let coral = Color(red: 0.88, green: 0.38, blue: 0.38)
  /// 靛紫：复习巩固 / 累计成长
  static let indigo = Color(red: 0.52, green: 0.48, blue: 0.88)

  /// 全站唯一 FSRS 4 档评分语义色（复习页、词汇详情、统计页强制一致）。
  static func fsrsRatingColor(_ rating: FSRSRating) -> Color {
    switch rating {
    case .again: return coral
    case .hard: return amber
    case .good: return accent
    case .easy: return softBlue
    }
  }

  // MARK: - Multi-Style Workbench Tokens

  private static let darkCanvas = Color(white: 24.0 / 255)
  private static let darkSidebar = Color(white: 35.0 / 255)
  private static let darkList = Color(white: 30.0 / 255)
  private static let darkCard = Color(white: 34.0 / 255)
  private static let darkControl = Color(white: 42.0 / 255)
  private static let darkControlHover = Color(white: 52.0 / 255)

  /// 粉雾玻璃底层深炭灰石板基色与柔粉高光色。
  private static let auroraBaseCanvas = Color(red: 0.105, green: 0.102, blue: 0.125)
  private static let auroraPinkRim = Color(red: 0.95, green: 0.74, blue: 0.85)

  /// 左侧导航栏背景色，粉雾玻璃使用窗口的共享画布。
  static func sidebarBackground(for style: LearningVisualStyle) -> Color {
    switch style {
    case .darkPink:
      return darkSidebar
    case .auroraPinkGlass:
      return .clear
    case .integratedReading:
      return Color.white
    }
  }

  /// 左侧导航栏与主内容区之间的分割线色。
  static func sidebarSeparator(for style: LearningVisualStyle) -> Color {
    switch style {
    case .darkPink:
      return Color.white.opacity(0.075)
    case .auroraPinkGlass:
      return .clear
    case .integratedReading:
      return Color(red: 0.89, green: 0.91, blue: 0.94)
    }
  }

  /// 左侧导航栏选中项的左侧竖向指示条颜色。
  static func sidebarAccentBar(for style: LearningVisualStyle) -> Color {
    switch style {
    case .darkPink, .auroraPinkGlass:
      return darkAccent
    case .integratedReading:
      return deepJade
    }
  }

  /// 左侧导航栏选中项背景色。
  static func sidebarSelectedFill(for style: LearningVisualStyle) -> Color {
    switch style {
    case .darkPink:
      return darkControlHover
    case .auroraPinkGlass:
      return darkAccent.opacity(0.16)
    case .integratedReading:
      return deepJade.opacity(0.085)
    }
  }

  /// 左侧导航栏选中项文字与图标前景色。
  static func sidebarSelectedForeground(for style: LearningVisualStyle) -> Color {
    switch style {
    case .darkPink, .auroraPinkGlass:
      return darkAccent
    case .integratedReading:
      return deepJade
    }
  }

  /// 左侧导航栏底部状态条背景色。
  static func sidebarFooterPillFill(for style: LearningVisualStyle) -> Color {
    switch style {
    case .darkPink:
      return darkControl
    case .auroraPinkGlass:
      return Color.white.opacity(0.065)
    case .integratedReading:
      return Color(red: 0.961, green: 0.969, blue: 0.980) // #F5F7FA
    }
  }

  /// 中间词表列背景色。
  static func listColumnBackground(for style: LearningVisualStyle) -> Color {
    switch style {
    case .darkPink:
      return darkList
    case .auroraPinkGlass:
      return .clear
    case .integratedReading:
      return Color.white
    }
  }

  /// 右侧详情区与主内容画布背景色。
  static func detailCanvasBackground(for style: LearningVisualStyle) -> Color {
    switch style {
    case .darkPink:
      return darkCanvas
    case .auroraPinkGlass:
      return auroraBaseCanvas
    case .integratedReading:
      return Color.white
    }
  }

  /// 列与列之间的分割线颜色。
  static func columnSeparatorColor(for style: LearningVisualStyle) -> Color {
    switch style {
    case .darkPink:
      return Color.white.opacity(0.075)
    case .auroraPinkGlass:
      return Color.white.opacity(0.085)
    case .integratedReading:
      return Color(red: 0.89, green: 0.91, blue: 0.94)
    }
  }

  /// 内容区块标题强调色（如「核心释义」「单词提取与逐词解释」「语境例句」）。
  static func sectionAccent(for style: LearningVisualStyle) -> Color {
    switch style {
    case .darkPink, .auroraPinkGlass:
      return darkAccent
    case .integratedReading:
      return deepJade
    }
  }

  /// 强调色徽章 / 按钮填充色（如「AI 逐词精讲」「已收录」「+ 收录」）。
  static func accentBadgeFill(for style: LearningVisualStyle, isHovered: Bool = false) -> Color {
    switch style {
    case .darkPink:
      return darkAccent.opacity(isHovered ? 0.24 : 0.15)
    case .auroraPinkGlass:
      return darkAccent.opacity(isHovered ? 0.28 : 0.18)
    case .integratedReading:
      return Color(red: 0.89, green: 0.97, blue: 0.94).opacity(isHovered ? 1.0 : 0.92)
    }
  }

  /// 强调色徽章 / 按钮前景色。
  static func accentBadgeForeground(for style: LearningVisualStyle) -> Color {
    switch style {
    case .darkPink, .auroraPinkGlass:
      return darkAccent
    case .integratedReading:
      return deepJade
    }
  }

  /// 强调色徽章 / 按钮描边色。
  static func accentBadgeBorder(for style: LearningVisualStyle, isHovered: Bool = false) -> Color {
    switch style {
    case .darkPink:
      return darkAccent.opacity(isHovered ? 0.42 : 0.26)
    case .auroraPinkGlass:
      return darkAccent.opacity(isHovered ? 0.52 : 0.34)
    case .integratedReading:
      return Color(red: 0.08, green: 0.55, blue: 0.43).opacity(isHovered ? 0.28 : 0.16)
    }
  }

  /// 词汇列表选中行背景色（深色风格使用粉色强调，精读使用深色实心背景）。
  static func selectedListRowFill(for style: LearningVisualStyle) -> Color {
    switch style {
    case .darkPink:
      return darkAccent.opacity(0.14)
    case .auroraPinkGlass:
      return darkAccent.opacity(0.18)
    case .integratedReading:
      return Color(red: 0.059, green: 0.098, blue: 0.149) // #0F1926
    }
  }

  /// 词汇列表选中行描边色。
  static func selectedListRowBorder(for style: LearningVisualStyle) -> Color {
    switch style {
    case .darkPink:
      return darkAccent.opacity(0.65)
    case .auroraPinkGlass:
      return darkAccent.opacity(0.72)
    case .integratedReading:
      return Color.clear
    }
  }

  /// 卡片容器填充色（黑粉使用深灰，粉雾玻璃使用半透明烟熏暗玻璃，精读使用白色）。
  static func surfaceCardFill(for style: LearningVisualStyle) -> Color {
    switch style {
    case .darkPink:
      return darkCard
    case .auroraPinkGlass:
      return Color(red: 0.148, green: 0.142, blue: 0.168).opacity(0.42)
    case .integratedReading:
      return Color.white
    }
  }

  /// 卡片容器描边色。
  static func surfaceCardBorder(for style: LearningVisualStyle, isHovered: Bool = false) -> Color {
    switch style {
    case .darkPink:
      return Color.white.opacity(isHovered ? 0.16 : 0.085)
    case .auroraPinkGlass:
      return Color.white.opacity(isHovered ? 0.22 : 0.12)
    case .integratedReading:
      return Color(red: 0.88, green: 0.90, blue: 0.93).opacity(isHovered ? 1.0 : 0.85)
    }
  }

  /// 卡片高光折光边渐变（粉雾玻璃左上泛出清透白粉折光边）。
  static func cardRimGradient(for style: LearningVisualStyle, isHovered: Bool = false) -> LinearGradient {
    switch style {
    case .auroraPinkGlass:
      return LinearGradient(
        colors: [
          Color.white.opacity(isHovered ? 0.24 : 0.15),
          auroraPinkRim.opacity(isHovered ? 0.18 : 0.10),
          Color.white.opacity(isHovered ? 0.08 : 0.045)
        ],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
      )
    case .darkPink, .integratedReading:
      let border = surfaceCardBorder(for: style, isHovered: isHovered)
      return LinearGradient(colors: [border, border], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
  }

  /// 嵌套子区块背景色（词构解析框、例句行底色等）。
  static func nestedSurfaceFill(for style: LearningVisualStyle, isHovered: Bool = false) -> Color {
    switch style {
    case .darkPink:
      return isHovered ? darkControlHover : darkControl
    case .auroraPinkGlass:
      return Color.white.opacity(isHovered ? 0.085 : 0.048)
    case .integratedReading:
      return isHovered
        ? Color(red: 0.945, green: 0.960, blue: 0.980)
        : Color(red: 0.972, green: 0.980, blue: 0.990) // #F8FAFC
    }
  }

  /// 嵌套子区块描边色。
  static func nestedSurfaceBorder(for style: LearningVisualStyle) -> Color {
    switch style {
    case .darkPink:
      return Color.white.opacity(0.075)
    case .auroraPinkGlass:
      return Color.white.opacity(0.095)
    case .integratedReading:
      return Color(red: 0.90, green: 0.92, blue: 0.95)
    }
  }

  /// 轻量控件（搜索框、次级按钮、分段轨道）底色。
  static func controlSurfaceFill(for style: LearningVisualStyle, isHovered: Bool = false) -> Color {
    switch style {
    case .darkPink:
      return isHovered ? darkControlHover : darkControl
    case .auroraPinkGlass:
      return Color.white.opacity(isHovered ? 0.11 : 0.065)
    case .integratedReading:
      return isHovered
        ? Color(red: 0.925, green: 0.941, blue: 0.965)
        : Color(red: 0.953, green: 0.965, blue: 0.980)
    }
  }

  /// 轻量控件描边色。
  static func controlSurfaceBorder(for style: LearningVisualStyle, isFocused: Bool = false) -> Color {
    if isFocused {
      return sectionAccent(for: style).opacity(0.65)
    }
    switch style {
    case .darkPink:
      return Color.white.opacity(0.10)
    case .auroraPinkGlass:
      return Color.white.opacity(0.12)
    case .integratedReading:
      return Color(red: 0.87, green: 0.89, blue: 0.93)
    }
  }

  // MARK: Legacy-Compatible Dynamic Surface Tokens
  static var surfaceBackground: Color {
    Color(nsColor: .controlBackgroundColor)
  }

  static var hairlineBorder: Color {
    Color.primary.opacity(0.08)
  }

  static var selectedFill: Color {
    Color.accentColor.opacity(0.12)
  }

  // MARK: Adaptive Surfaces

  static func glassCardFill(for colorScheme: ColorScheme) -> Color {
    colorScheme == .dark
      ? darkCard
      : Color.white
  }

  static func glassControlFill(for colorScheme: ColorScheme, isHovered: Bool = false) -> Color {
    if colorScheme == .dark {
      return isHovered ? darkControlHover : darkControl
    } else {
      return isHovered
        ? Color(red: 0.915, green: 0.935, blue: 0.960)
        : Color(red: 0.949, green: 0.961, blue: 0.976)
    }
  }

  static func specularRimGradient(for colorScheme: ColorScheme, isHovered: Bool = false) -> LinearGradient {
    if colorScheme == .dark {
      let alpha = isHovered ? 0.16 : 0.085
      return LinearGradient(
        colors: [Color.white.opacity(alpha), Color.white.opacity(alpha * 0.7)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
      )
    } else {
      let color = Color(red: 0.87, green: 0.89, blue: 0.93).opacity(isHovered ? 1.0 : 0.82)
      return LinearGradient(
        colors: [color, color],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
      )
    }
  }

  static func cardShadowColor(for colorScheme: ColorScheme, isHovered: Bool = false) -> Color {
    if colorScheme == .dark {
      return Color.black.opacity(isHovered ? 0.36 : 0.20)
    } else {
      return Color(red: 0.08, green: 0.12, blue: 0.20).opacity(isHovered ? 0.08 : 0.04)
    }
  }

  /// 主 CTA 按钮填充色（黑粉工作台为粉色，精读为深青色）。
  static func primaryCTAFill(for colorScheme: ColorScheme, isHovered: Bool = false) -> Color {
    if colorScheme == .dark {
      return darkAccent.opacity(isHovered ? 1.0 : 0.94)
    } else {
      return deepJade.opacity(isHovered ? 1.0 : 0.92)
    }
  }

  /// 主 CTA 按钮文字前景色。
  static func primaryCTAForeground(for colorScheme: ColorScheme) -> Color {
    colorScheme == .dark
      ? Color(white: 0.08)
      : Color.white
  }

  /// 浅深双态自适应热力图色阶（0...4）。
  static func heatmapColor(level: Int, colorScheme: ColorScheme) -> Color {
    if colorScheme == .dark {
      switch level {
      case 0:
        return Color.white.opacity(0.06)
      case 1:
        return darkAccent.opacity(0.28)
      case 2:
        return darkAccent.opacity(0.48)
      case 3:
        return darkAccent.opacity(0.72)
      default:
        return darkAccent
      }
    } else {
      switch level {
      case 0:
        return Color.primary.opacity(0.055)
      case 1:
        return Color(red: 0.72, green: 0.89, blue: 0.79).opacity(0.75)
      case 2:
        return Color(red: 0.45, green: 0.77, blue: 0.59).opacity(0.85)
      case 3:
        return Color(red: 0.24, green: 0.64, blue: 0.45).opacity(0.92)
      default:
        return Color(red: 0.14, green: 0.49, blue: 0.34)
      }
    }
  }
}

// MARK: - Ambient Aurora Backdrop (粉雾玻璃弥散光背景)

/// 粉雾玻璃极光弥散画布背景：深炭灰石板底色叠加柔雾樱粉与淡紫冷雾径向光晕，供半透明磨砂玻璃卡片柔光透色。

extension NSScrollView {
  @MainActor
  private static let installNoScrollbarsOnce: Void = {
    let originalSelector = #selector(NSScrollView.tile)
    let swizzledSelector = #selector(NSScrollView.lexi_tileWithoutScrollbars)
    guard
      let originalMethod = class_getInstanceMethod(NSScrollView.self, originalSelector),
      let swizzledMethod = class_getInstanceMethod(NSScrollView.self, swizzledSelector)
    else { return }
    method_exchangeImplementations(originalMethod, swizzledMethod)
  }()

  /// 全局隐藏所有 `NSScrollView`（含 SwiftUI `List` / `ScrollView` / `Form` / `TextEditor`）的滚动条与预留轨道宽度，同时保留滚轮与触控板滚动。
  @MainActor
  static func suppressAllScrollbarsGlobally() {
    _ = installNoScrollbarsOnce
  }

  /// 交换 IMP 后，这里对 `lexi_tileWithoutScrollbars()` 的调用直接进入原始 `tile`，不存在递归；
  /// 原先的 Set 重入保护在每次 tile 时都要做哈希与主线程状态访问，属于纯开销，已移除。
  @objc private func lexi_tileWithoutScrollbars() {
    if hasVerticalScroller { hasVerticalScroller = false }
    if hasHorizontalScroller { hasHorizontalScroller = false }
    lexi_tileWithoutScrollbars()
    if hasVerticalScroller { hasVerticalScroller = false }
    if hasHorizontalScroller { hasHorizontalScroller = false }
  }
}
