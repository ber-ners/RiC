import AppKit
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
  static let progressDuration: TimeInterval = 0.32
  static let digitFlipFirstPhase: TimeInterval = 0.14
  static let digitFlipSecondPhase: TimeInterval = 0.18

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

  /// Margin 玻璃外观使用窗口级模糊；纯色皮肤使用不透明表面。
  var usesWindowVibrancy: Bool {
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

// MARK: - Unified Visual Tokens (Margin 4-layer palette)

/// RiC 统一视觉规范：对齐 Margin 的四层色彩体系
/// 1. 基础表面与细线（四级明度阶梯 / 纸面 / 玻璃分层材质）
/// 2. 文字与嵌套表面（主文字 / 次文字 / 半透明嵌套层）
/// 3. 强调色与同色相半透明填充（16%/23% 悬停，28%/78% 边框）
/// 4. 警示与状态色（暖橙 / 珊瑚红 / 番茄绿）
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

  // MARK: Layer 1 — Base Surfaces & Hairlines (Margin)

  // 曜石深色：侧栏 → 词表列 → 阅读画布 → 浮起卡片 四级明度阶梯
  private nonisolated static let obsidianSidebarColor = NSColor(
    srgbRed: 26.0 / 255, green: 28.0 / 255, blue: 30.0 / 255, alpha: 1 // #1A1C1E
  )
  private nonisolated static let obsidianListColor = NSColor(
    srgbRed: 32.0 / 255, green: 34.0 / 255, blue: 37.0 / 255, alpha: 1 // #202225
  )
  private nonisolated static let obsidianCanvasColor = NSColor(
    srgbRed: 37.0 / 255, green: 40.0 / 255, blue: 43.0 / 255, alpha: 1 // #25282B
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

  // 纸感浅色：温暖纸面与克制细线
  private nonisolated static let paperSidebarColor = NSColor(
    srgbRed: 240.0 / 255, green: 235.0 / 255, blue: 226.0 / 255, alpha: 1 // #F0EBE2
  )
  private nonisolated static let paperListColor = NSColor(
    srgbRed: 245.0 / 255, green: 241.0 / 255, blue: 233.0 / 255, alpha: 1 // #F5F1E9
  )
  private nonisolated static let paperCanvasColor = NSColor(
    srgbRed: 251.0 / 255, green: 249.0 / 255, blue: 244.0 / 255, alpha: 1 // #FBF9F4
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
  static let primaryTextLight = Color(red: 32.0 / 255, green: 30.0 / 255, blue: 26.0 / 255) // #201E1A
  static let secondaryTextLight = Color(red: 104.0 / 255, green: 98.0 / 255, blue: 88.0 / 255) // #686258

  /// 主文字色（按皮肤解析）。
  static func primaryText(for style: LearningVisualStyle) -> Color {
    style.isDarkCanvas ? primaryTextDark : primaryTextLight
  }

  /// 次文字色（按皮肤解析）。
  static func secondaryText(for style: LearningVisualStyle) -> Color {
    style.isDarkCanvas ? secondaryTextDark : secondaryTextLight
  }

  /// 细线颜色（Margin hairline：深色冷白 14% / 浅色墨黑 12%）。
  static func hairline(for style: LearningVisualStyle, elevated: Bool = false) -> Color {
    switch style {
    case .darkPink:
      return Color(red: 232.0 / 255, green: 238.0 / 255, blue: 244.0 / 255)
        .opacity(elevated ? 0.18 : 0.11)
    case .auroraPinkGlass:
      return Color.white.opacity(elevated ? 0.20 : 0.12)
    case .integratedReading:
      return Color(red: 40.0 / 255, green: 34.0 / 255, blue: 24.0 / 255)
        .opacity(elevated ? 0.16 : 0.10)
    }
  }

  /// 嵌套覆盖层（Margin nestedOverlay：深色白 5% / 浅色墨黑 5%）。
  static func nestedOverlay(for style: LearningVisualStyle, alpha: CGFloat = 0.05) -> Color {
    switch style {
    case .darkPink, .auroraPinkGlass:
      return Color.white.opacity(alpha)
    case .integratedReading:
      return Color(red: 30.0 / 255, green: 26.0 / 255, blue: 18.0 / 255).opacity(alpha)
    }
  }

  // MARK: Layer 3 — Accents & Same-Hue Translucent Fills

  /// 深色工作台主强调色（Margin palette teal #49a3b0）。
  private nonisolated static let darkAccentColor = NSColor(
    srgbRed: 73.0 / 255, green: 163.0 / 255, blue: 176.0 / 255, alpha: 1
  )

  static let darkAccent = Color(nsColor: darkAccentColor)

  /// 掌握、打卡和收录高亮：深色 teal / 浅色深青。
  static let accent = Color(nsColor: NSColor(name: nil) { appearance in
    appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
      ? darkAccentColor
      : NSColor(srgbRed: 0.184, green: 0.498, blue: 0.549, alpha: 1) // #2F7F8C
  })
  /// 深墨玉青（浅色纸感模式高对比强调色）。
  static let deepJade = Color(red: 47.0 / 255, green: 127.0 / 255, blue: 140.0 / 255) // #2F7F8C
  /// 石板蓝（Margin palette slate #8593a7）：沉稳强调 / 次级信息。
  static let slate = Color(red: 133.0 / 255, green: 147.0 / 255, blue: 167.0 / 255) // #8593A7

  /// 深色工作台使用 teal，浅色纸感使用深青（不再读取系统 colorScheme）。
  static func adaptiveSlate(for style: LearningVisualStyle) -> Color {
    style.isDarkCanvas ? darkAccent : deepJade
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

  /// 左侧导航栏背景色：玻璃皮肤透明（由 `.sidebar` 材质层承担）。
  static func sidebarBackground(for style: LearningVisualStyle) -> Color {
    switch style {
    case .darkPink:
      return darkSidebar
    case .auroraPinkGlass:
      return .clear
    case .integratedReading:
      return lightSidebar
    }
  }

  /// 左侧导航栏与主内容区之间的分割线色。
  static func sidebarSeparator(for style: LearningVisualStyle) -> Color {
    switch style {
    case .darkPink, .integratedReading:
      return hairline(for: style)
    case .auroraPinkGlass:
      return Color.white.opacity(0.10)
    }
  }

  /// 主题主强调色：深色/玻璃共用 teal，浅色使用深青。
  static func primaryAccent(for style: LearningVisualStyle) -> Color {
    switch style {
    case .darkPink, .auroraPinkGlass:
      return darkAccent
    case .integratedReading:
      return deepJade
    }
  }

  /// 左侧导航栏选中项的左侧竖向指示条颜色。
  static func sidebarAccentBar(for style: LearningVisualStyle) -> Color {
    primaryAccent(for: style)
  }

  /// 左侧导航栏选中项背景色（Margin 嵌套覆盖层，而非高饱和色块）。
  static func sidebarSelectedFill(for style: LearningVisualStyle) -> Color {
    switch style {
    case .darkPink:
      return Color.white.opacity(0.08)
    case .auroraPinkGlass:
      return Color.white.opacity(0.12)
    case .integratedReading:
      return Color(red: 40.0 / 255, green: 34.0 / 255, blue: 24.0 / 255).opacity(0.08)
    }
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
      return Color.white.opacity(0.07)
    case .integratedReading:
      return Color(red: 226.0 / 255, green: 219.0 / 255, blue: 206.0 / 255) // #E2DBCE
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
      return lightList
    }
  }

  /// 右侧详情区与主内容画布背景色（玻璃皮肤由窗口模糊层负责，返回透明）。
  static func detailCanvasBackground(for style: LearningVisualStyle) -> Color {
    switch style {
    case .darkPink:
      return darkCanvas
    case .auroraPinkGlass:
      return .clear
    case .integratedReading:
      return lightCanvas
    }
  }

  /// 列与列之间的分割线颜色。
  static func columnSeparatorColor(for style: LearningVisualStyle) -> Color {
    switch style {
    case .darkPink, .integratedReading:
      return hairline(for: style)
    case .auroraPinkGlass:
      return Color.white.opacity(0.11)
    }
  }

  /// 内容区块标题强调色（如「核心释义」「单词提取与逐词解释」「语境例句」）。
  static func sectionAccent(for style: LearningVisualStyle) -> Color {
    primaryAccent(for: style)
  }

  /// 强调色徽章 / 按钮填充色（Margin blockFill：深色 16%/23%，浅色 13%/20%）。
  static func accentBadgeFill(for style: LearningVisualStyle, isHovered: Bool = false) -> Color {
    switch style {
    case .darkPink, .auroraPinkGlass:
      return darkAccent.opacity(isHovered ? 0.23 : 0.16)
    case .integratedReading:
      return deepJade.opacity(isHovered ? 0.20 : 0.13)
    }
  }

  /// 强调色徽章 / 按钮前景色。
  static func accentBadgeForeground(for style: LearningVisualStyle) -> Color {
    primaryAccent(for: style)
  }

  /// 强调色徽章 / 按钮描边色（Margin blockBorder：28%/26%，选中 78%/72%）。
  static func accentBadgeBorder(for style: LearningVisualStyle, isHovered: Bool = false) -> Color {
    switch style {
    case .darkPink, .auroraPinkGlass:
      return darkAccent.opacity(isHovered ? 0.45 : 0.28)
    case .integratedReading:
      return deepJade.opacity(isHovered ? 0.36 : 0.26)
    }
  }

  /// 词汇列表选中行背景色（Margin 嵌套覆盖层）。
  static func selectedListRowFill(for style: LearningVisualStyle) -> Color {
    switch style {
    case .darkPink:
      return Color.white.opacity(0.08)
    case .auroraPinkGlass:
      return Color.white.opacity(0.12)
    case .integratedReading:
      return Color(red: 40.0 / 255, green: 34.0 / 255, blue: 24.0 / 255).opacity(0.08)
    }
  }

  /// 词汇列表选中行描边色。
  static func selectedListRowBorder(for style: LearningVisualStyle) -> Color {
    switch style {
    case .darkPink, .auroraPinkGlass:
      return darkAccent.opacity(0.55)
    case .integratedReading:
      return deepJade.opacity(0.45)
    }
  }

  /// 卡片容器填充色（深色浮起层 / 玻璃半透明烟熏 / 浅色纸白）。
  static func surfaceCardFill(for style: LearningVisualStyle) -> Color {
    switch style {
    case .darkPink:
      return darkCard
    case .auroraPinkGlass:
      return Color.white.opacity(0.07)
    case .integratedReading:
      return lightCard
    }
  }

  /// 卡片容器描边色。
  static func surfaceCardBorder(for style: LearningVisualStyle, isHovered: Bool = false) -> Color {
    hairline(for: style, elevated: isHovered)
  }

  /// 卡片高光折光边渐变（玻璃皮肤左上泛出极细冷白折光边，其余为统一细线）。
  static func cardRimGradient(for style: LearningVisualStyle, isHovered: Bool = false) -> LinearGradient {
    switch style {
    case .auroraPinkGlass:
      return LinearGradient(
        colors: [
          Color.white.opacity(isHovered ? 0.26 : 0.18),
          Color.white.opacity(isHovered ? 0.10 : 0.06),
          Color.white.opacity(isHovered ? 0.05 : 0.03)
        ],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
      )
    case .darkPink, .integratedReading:
      let border = surfaceCardBorder(for: style, isHovered: isHovered)
      return LinearGradient(colors: [border, border], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
  }

  /// 嵌套子区块背景色（Margin nestedOverlay）。
  static func nestedSurfaceFill(for style: LearningVisualStyle, isHovered: Bool = false) -> Color {
    switch style {
    case .darkPink:
      return Color.white.opacity(isHovered ? 0.08 : 0.045)
    case .auroraPinkGlass:
      return Color.white.opacity(isHovered ? 0.10 : 0.055)
    case .integratedReading:
      return Color(red: 40.0 / 255, green: 34.0 / 255, blue: 24.0 / 255).opacity(isHovered ? 0.07 : 0.04)
    }
  }

  /// 嵌套子区块描边色。
  static func nestedSurfaceBorder(for style: LearningVisualStyle) -> Color {
    switch style {
    case .darkPink:
      return Color.white.opacity(0.09)
    case .auroraPinkGlass:
      return Color.white.opacity(0.12)
    case .integratedReading:
      return Color(red: 40.0 / 255, green: 34.0 / 255, blue: 24.0 / 255).opacity(0.09)
    }
  }

  /// 轻量控件（搜索框、次级按钮、分段轨道）底色。
  static func controlSurfaceFill(for style: LearningVisualStyle, isHovered: Bool = false) -> Color {
    switch style {
    case .darkPink:
      return Color.white.opacity(isHovered ? 0.09 : 0.055)
    case .auroraPinkGlass:
      return Color.white.opacity(isHovered ? 0.12 : 0.07)
    case .integratedReading:
      return Color(red: 40.0 / 255, green: 34.0 / 255, blue: 24.0 / 255).opacity(isHovered ? 0.065 : 0.04)
    }
  }

  /// 轻量控件描边色。
  static func controlSurfaceBorder(for style: LearningVisualStyle, isFocused: Bool = false) -> Color {
    if isFocused {
      return sectionAccent(for: style).opacity(0.65)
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

  static func glassCardFill(for style: LearningVisualStyle) -> Color {
    surfaceCardFill(for: style)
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
      return Color.black.opacity(isHovered ? 0.34 : 0.24)
    case .auroraPinkGlass:
      return Color.black.opacity(isHovered ? 0.26 : 0.16)
    case .integratedReading:
      return Color(red: 60.0 / 255, green: 50.0 / 255, blue: 34.0 / 255).opacity(isHovered ? 0.12 : 0.07)
    }
  }

  /// 主 CTA 按钮填充色（深色 teal / 浅色深青）。
  static func primaryCTAFill(for style: LearningVisualStyle, isHovered: Bool = false) -> Color {
    switch style {
    case .darkPink, .auroraPinkGlass:
      return darkAccent.opacity(isHovered ? 1.0 : 0.92)
    case .integratedReading:
      return deepJade.opacity(isHovered ? 1.0 : 0.92)
    }
  }

  /// 主 CTA 按钮文字前景色。
  static func primaryCTAForeground(for style: LearningVisualStyle) -> Color {
    style.isDarkCanvas
      ? Color(red: 10.0 / 255, green: 18.0 / 255, blue: 20.0 / 255)
      : Color.white
  }

  /// 三态自适应热力图色阶（0...4，Margin 同色相递进）。
  static func heatmapColor(level: Int, style: LearningVisualStyle) -> Color {
    switch style {
    case .darkPink, .auroraPinkGlass:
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
    case .integratedReading:
      switch level {
      case 0:
        return Color(red: 40.0 / 255, green: 34.0 / 255, blue: 24.0 / 255).opacity(0.055)
      case 1:
        return deepJade.opacity(0.24)
      case 2:
        return deepJade.opacity(0.44)
      case 3:
        return deepJade.opacity(0.68)
      default:
        return deepJade
      }
    }
  }
}
