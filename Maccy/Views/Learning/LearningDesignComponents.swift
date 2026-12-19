import AppKit
import Defaults
import SwiftUI

/// 统一内容页头：左侧大标题 + 副标题，右侧操作区。
/// 对齐 Margin 的内容页观感（大字号标题 + 固定不随滚动的表头），
/// 侧栏、设置页等已有独立标题结构的页面不强制使用。
struct LearningPageHeader<Trailing: View>: View {
  let title: String
  var subtitle: String? = nil
  @ViewBuilder let trailing: Trailing

  @Environment(\.learningVisualStyle) private var visualStyle

  init(
    title: String,
    subtitle: String? = nil,
    @ViewBuilder trailing: () -> Trailing
  ) {
    self.title = title
    self.subtitle = subtitle
    self.trailing = trailing()
  }

  var body: some View {
    HStack(alignment: .center, spacing: 16) {
      VStack(alignment: .leading, spacing: 4) {
        Text(title)
          .font(LearningFont.pageTitle)
          .foregroundStyle(LearningTheme.primaryText(for: visualStyle))
        if let subtitle {
          Text(subtitle)
            .font(LearningFont.pt12p5Medium)
            .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
            .lineLimit(1)
        }
      }
      Spacer(minLength: 12)
      trailing
    }
    .padding(.horizontal, 24)
    .padding(.top, 18)
    .padding(.bottom, 14)
  }
}

extension LearningPageHeader where Trailing == EmptyView {
  init(title: String, subtitle: String? = nil) {
    self.title = title
    self.subtitle = subtitle
    self.trailing = EmptyView()
  }
}

struct LearningGlassPillButtonStyle: ButtonStyle {
  @Environment(\.learningVisualStyle) private var visualStyle
  @Default(.learningWindowSurface) private var windowSurface
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  var tint: Color? = nil
  /// 指定统一最小高度（如菜单栏底栏 30pt 等高按钮）；为空时沿用胶囊内边距。
  var fixedHeight: CGFloat? = nil
  var horizontalPadding: CGFloat = 11

  func makeBody(configuration: Configuration) -> some View {
    LearningGlassPillButtonBody(
      configuration: configuration,
      tint: tint,
      fixedHeight: fixedHeight,
      horizontalPadding: horizontalPadding,
      visualStyle: visualStyle,
      windowSurface: windowSurface,
      reduceMotion: reduceMotion
    )
  }
}

private struct LearningGlassPillButtonBody: View {
  let configuration: ButtonStyle.Configuration
  let tint: Color?
  let fixedHeight: CGFloat?
  let horizontalPadding: CGFloat
  let visualStyle: LearningVisualStyle
  let windowSurface: LearningWindowSurface
  let reduceMotion: Bool
  @State private var isHovered = false

  var body: some View {
    configuration.label
      .font(.caption.weight(.medium))
      .foregroundStyle(tint ?? LearningTheme.primaryText(for: visualStyle))
      .frame(minHeight: fixedHeight)
      .padding(.horizontal, horizontalPadding)
      .padding(.vertical, fixedHeight == nil ? 5.5 : 0)
      .background {
        if tint == nil, windowSurface == .glass {
          Capsule()
            .strokeBorder(LearningTheme.cardRimColor(for: visualStyle), lineWidth: LearningTheme.hairlineWidth)
        } else {
          Capsule()
            .fill(
              tint.map { $0.opacity(isHovered ? 0.18 : 0.11) }
                ?? LearningTheme.controlSurfaceFill(for: visualStyle, isHovered: isHovered)
            )
        }
      }
      .overlay(
        Capsule()
          .strokeBorder(
            tint.map { $0.opacity(isHovered ? 0.22 : 0.14) }
              ?? LearningTheme.controlSurfaceBorder(for: visualStyle),
            lineWidth: LearningTheme.thinBorderWidth
          )
      )
      .scaleEffect(configuration.isPressed && !reduceMotion ? 0.95 : 1.0)
      .opacity(configuration.isPressed ? 0.9 : 1.0)
      .animation(LearningMotion.resolve(LearningMotion.hover, reduceMotion: reduceMotion), value: isHovered)
      .animation(LearningMotion.resolve(LearningMotion.press, reduceMotion: reduceMotion), value: configuration.isPressed)
      .onHover { isHovered = $0 }
  }
}

/// 全站统一主行动 CTA 按钮（浅色深青 / 深色 teal，自带悬停提亮与按压缩放）。
struct LearningPrimaryCTAButtonStyle: ButtonStyle {
  @Environment(\.learningVisualStyle) private var visualStyle
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  var cornerRadius: CGFloat = 10
  /// 指定统一最小高度（如菜单栏底栏 30pt 等高按钮）；为空时沿用 CTA 内边距。
  var fixedHeight: CGFloat? = nil
  var horizontalPadding: CGFloat = 16

  func makeBody(configuration: Configuration) -> some View {
    LearningPrimaryCTAButtonBody(
      configuration: configuration,
      cornerRadius: cornerRadius,
      fixedHeight: fixedHeight,
      horizontalPadding: horizontalPadding,
      visualStyle: visualStyle,
      reduceMotion: reduceMotion
    )
  }
}

private struct LearningPrimaryCTAButtonBody: View {
  let configuration: ButtonStyle.Configuration
  let cornerRadius: CGFloat
  let fixedHeight: CGFloat?
  let horizontalPadding: CGFloat
  let visualStyle: LearningVisualStyle
  let reduceMotion: Bool
  @State private var isHovered = false

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
    configuration.label
      .foregroundStyle(LearningTheme.primaryCTAForeground(for: visualStyle))
      .frame(minHeight: fixedHeight)
      .padding(.horizontal, horizontalPadding)
      .padding(.vertical, fixedHeight == nil ? 9 : 0)
      .background(
        shape.fill(LearningTheme.primaryCTAFill(for: visualStyle, isHovered: isHovered))
      )
      .overlay(
        shape.strokeBorder(
          Color.white.opacity(LearningTheme.prefersLightBackdropText(for: visualStyle) ? 0.08 : 0.10),
          lineWidth: LearningTheme.thinBorderWidth
        )
      )
      // 固定柔和投影，hover 只改变填充色与缩放，避免动画期间反复离屏合成阴影。
      .shadow(
        color: LearningTheme.cardShadowColor(for: visualStyle),
        radius: 5,
        x: 0,
        y: 2
      )
      .scaleEffect(configuration.isPressed && !reduceMotion ? 0.95 : 1.0)
      .animation(LearningMotion.resolve(LearningMotion.hover, reduceMotion: reduceMotion), value: isHovered)
      .animation(LearningMotion.resolve(LearningMotion.press, reduceMotion: reduceMotion), value: configuration.isPressed)
      .onHover { isHovered = $0 }
  }
}

// MARK: - Reusable Unified Components

/// 全站统一分段控制器（内置 `matchedGeometryEffect` 弹簧滑块，适配三套皮肤）。
/// 同一组件支持横向文字标签与纵向纯图标两种排列，复用选中态、动画与主题样式。
struct LearningSegmentedControl<Option: Identifiable & Hashable>: View {
  let options: [Option]
  @Binding var selection: Option
  let titleForOption: (Option) -> String
  let imageForOption: ((Option) -> String?)?
  let isVertical: Bool

  @Environment(\.learningVisualStyle) private var visualStyle
  @Default(.learningWindowSurface) private var windowSurface
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Namespace private var thumbNamespace

  init(
    options: [Option],
    selection: Binding<Option>,
    title: @escaping (Option) -> String,
    image: ((Option) -> String?)? = nil,
    vertical: Bool = false
  ) {
    self.options = options
    self._selection = selection
    self.titleForOption = title
    self.imageForOption = image
    self.isVertical = vertical
  }

  var body: some View {
    let outerShape = RoundedRectangle(cornerRadius: 8, style: .continuous)

    Group {
      if isVertical {
        VStack(spacing: 2) {
          ForEach(options) { segment(for: $0) }
        }
      } else {
        HStack(spacing: 2) {
          ForEach(options) { segment(for: $0) }
        }
      }
    }
    .padding(isVertical ? 0 : 3)
    .background {
      if !isVertical, windowSurface == .solid {
        outerShape
          .fill(LearningTheme.controlSurfaceFill(for: visualStyle))
      }
    }
    .overlay {
      if !isVertical {
        outerShape
          .strokeBorder(
            windowSurface == .glass
              ? LearningTheme.surfaceCardBorder(for: visualStyle)
              : LearningTheme.controlSurfaceBorder(for: visualStyle),
            lineWidth: 0.75
          )
      }
    }
    .fixedSize(horizontal: isVertical, vertical: false)
  }

  @ViewBuilder
  private func segment(for option: Option) -> some View {
    let isSelected = selection == option
    let thumbShape = RoundedRectangle(cornerRadius: 6, style: .continuous)

    Button {
      withAnimation(LearningMotion.resolve(LearningMotion.selection, reduceMotion: reduceMotion)) {
        selection = option
      }
    } label: {
      segmentLabel(for: option, isSelected: isSelected)
        .background {
          if isSelected {
            thumbShape
              .fill(LearningTheme.nestedOverlay(for: visualStyle, alpha: LearningTheme.prefersLightBackdropText(for: visualStyle) ? 0.09 : 0.12))
              .overlay(
                thumbShape
                  .strokeBorder(LearningTheme.hairline(for: visualStyle, elevated: true), lineWidth: 0.5)
              )
              .shadow(
                color: LearningTheme.cardShadowColor(for: visualStyle),
                radius: 2,
                x: 0,
                y: 1
              )
              .matchedGeometryEffect(id: "LearningSegmentedThumb", in: thumbNamespace)
          }
        }
        .contentShape(thumbShape)
    }
    .buttonStyle(.plain)
    .accessibilityLabel(Text(titleForOption(option)))
    .accessibilityAddTraits(isSelected ? .isSelected : [])
  }

  @ViewBuilder
  private func segmentLabel(for option: Option, isSelected: Bool) -> some View {
    if let imageName = imageForOption?(option), !imageName.isEmpty {
      if isVertical {
        Image(systemName: imageName)
          .font(.system(size: 15, weight: isSelected ? .semibold : .medium))
          .foregroundStyle(isSelected ? LearningTheme.sectionAccent(for: visualStyle) : LearningTheme.secondaryText(for: visualStyle))
          .frame(width: 24, height: 24)
          .padding(.horizontal, 9)
          .padding(.vertical, 6)
          .help(titleForOption(option))
      } else {
        HStack(spacing: 5) {
          Image(systemName: imageName)
            .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
          Text(titleForOption(option))
            .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
        }
        .foregroundStyle(isSelected ? LearningTheme.primaryText(for: visualStyle) : LearningTheme.secondaryText(for: visualStyle))
        .padding(.horizontal, 10)
        .padding(.vertical, 4.5)
      }
    } else {
      Text(titleForOption(option))
        .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
        .foregroundStyle(isSelected ? LearningTheme.primaryText(for: visualStyle) : LearningTheme.secondaryText(for: visualStyle))
        .padding(.horizontal, 10)
        .padding(.vertical, 4.5)
    }
  }
}

/// 全站统一搜索框（适配三套皮肤）。
struct LearningSearchField: View {
  enum Appearance {
    case standard
    /// 菜单栏弹窗等轻量表面：柔和底色 + 极细中性描边，弱化聚焦高亮。
    case popover
  }

  let placeholder: String
  @Binding var text: String
  var onSubmit: (() -> Void)? = nil
  var accessibilityIdentifier: String? = nil
  /// 外部焦点请求计数：递增时聚焦输入框（如顶栏搜索按钮触发）。
  var focusRequestToken: Int = 0
  var appearance: Appearance = .standard

  @Environment(\.learningVisualStyle) private var visualStyle
  @Default(.learningWindowSurface) private var windowSurface
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @FocusState private var isFocused: Bool

  var body: some View {
    let fieldShape = RoundedRectangle(cornerRadius: 8, style: .continuous)
    let isPopover = appearance == .popover
    HStack(spacing: 6) {
      Image(systemName: "magnifyingglass")
        .font(.caption)
        .foregroundStyle(
          isPopover
            ? LearningTheme.secondaryText(for: visualStyle).opacity(isFocused ? 1 : 0.85)
            : (
              isFocused
                ? LearningTheme.sectionAccent(for: visualStyle)
                : LearningTheme.secondaryText(for: visualStyle)
            )
        )

      TextField(placeholder, text: $text)
        .textFieldStyle(.plain)
        .accessibilityIdentifier(accessibilityIdentifier ?? placeholder)
        .font(.subheadline)
        .foregroundStyle(LearningTheme.primaryText(for: visualStyle))
        .focused($isFocused)
        .onSubmit {
          onSubmit?()
        }

      if !text.isEmpty {
        Button {
          text = ""
        } label: {
          Image(systemName: "xmark.circle.fill")
            .font(.caption)
            .foregroundStyle(LearningTheme.secondaryText(for: visualStyle).opacity(0.7))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Clear Search")
      }
    }
    .padding(.horizontal, 10)
    .padding(.vertical, isPopover ? 8 : 7)
    .background {
      if isPopover {
        fieldShape
          .fill(LearningTheme.controlSurfaceFill(for: visualStyle, isHovered: isFocused))
      } else if windowSurface == .solid {
        fieldShape
          .fill(LearningTheme.controlSurfaceFill(for: visualStyle, isHovered: isFocused))
      }
    }
    .overlay(
      fieldShape
        .strokeBorder(
          isPopover
            ? LearningTheme.primaryText(for: visualStyle).opacity(isFocused ? 0.16 : 0.08)
            : LearningTheme.controlSurfaceBorder(for: visualStyle, isFocused: isFocused),
          lineWidth: isPopover ? (isFocused ? 0.75 : 0.5) : (isFocused ? 1 : 0.75)
        )
    )
    .animation(LearningMotion.resolve(LearningMotion.focus, reduceMotion: reduceMotion), value: isFocused)
    .task(id: focusRequestToken) {
      guard focusRequestToken > 0 else { return }
      // 等待所属窗口/视图树完成挂载后再请求焦点，避免切分区后首次聚焦丢失。
      try? await Task.sleep(for: .milliseconds(60))
      guard !Task.isCancelled else { return }
      isFocused = true
    }
  }
}

/// 全站统一语义提示横幅（支持平滑出入场过渡）。
struct LearningBanner: View {
  enum Kind {
    case info
    case success
    case warning
    case error

    var tint: Color {
      switch self {
      case .info: return LearningTheme.softBlue
      case .success: return LearningTheme.accent
      case .warning: return LearningTheme.amber
      case .error: return LearningTheme.coral
      }
    }

    var defaultIcon: String {
      switch self {
      case .info: return "info.circle.fill"
      case .success: return "checkmark.circle.fill"
      case .warning: return "exclamationmark.triangle.fill"
      case .error: return "xmark.octagon.fill"
      }
    }
  }

  let kind: Kind
  let message: String
  var icon: String? = nil
  var onDismiss: (() -> Void)? = nil

  @Environment(\.learningVisualStyle) private var visualStyle
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: LearningTheme.itemCornerRadius, style: .continuous)
    HStack(spacing: 8) {
      Image(systemName: icon ?? kind.defaultIcon)
        .font(.callout)
        .foregroundStyle(kind.tint)
      Text(message)
        .font(.callout)
        .foregroundStyle(LearningTheme.primaryText(for: visualStyle))
      Spacer(minLength: 4)
      if let onDismiss {
        Button(action: onDismiss) {
          Image(systemName: "xmark")
            .font(.caption.weight(.semibold))
            .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Dismiss")
      }
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 9)
    .background(kind.tint.opacity(0.10), in: shape)
    .overlay(
      shape.strokeBorder(kind.tint.opacity(0.24), lineWidth: LearningTheme.thinBorderWidth)
    )
    .transition(LearningMotion.scaleFadeTransition(scale: 0.98, reduceMotion: reduceMotion))
  }
}

// MARK: - Keycap Badge & Semantic Pill

/// 键帽快捷键微标（等宽小字体 + 液态浅底 + 0.5px 细边）。
struct KeycapBadge: View {
  @Environment(\.learningVisualStyle) private var visualStyle
  let label: String

  init(_ label: String) {
    self.label = label
  }

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: LearningTheme.microCornerRadius, style: .continuous)
    Text(label)
      .font(LearningFont.pt10MediumMonospaced)
      .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
      .padding(.horizontal, 5)
      .padding(.vertical, 2)
      .background(
        shape.fill(LearningTheme.controlSurfaceFill(for: visualStyle))
      )
      .overlay(
        shape.strokeBorder(
          LearningTheme.controlSurfaceBorder(for: visualStyle),
          lineWidth: LearningTheme.thinBorderWidth
        )
      )
      .fixedSize()
  }
}

/// 来源应用真实图标视图（优先通过 `bundleId` 读取缓存的 macOS `.app` 图标，缺失时回退语义 SF Symbol）。
struct SourceAppIconView: View {
  let bundleId: String?
  let appName: String
  var size: CGFloat = 14
  var fallbackTint: Color = .secondary

  private var resolvedAppImage: ApplicationImage? {
    guard let trimmed = bundleId?.trimmingCharacters(in: .whitespacesAndNewlines),
          !trimmed.isEmpty else {
      return nil
    }
    let image = ApplicationImageCache.shared.getImage(bundleIdentifier: trimmed)
    return image.isFallback ? nil : image
  }

  private var fallbackSymbolName: String {
    let trimmed = appName.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed == NSLocalizedString("Add Manually", comment: "") || trimmed == NSLocalizedString("Fill In Manually", comment: "") {
      return "square.and.pencil"
    }
    if trimmed.isEmpty || trimmed == NSLocalizedString("Unknown App", comment: "") || trimmed == NSLocalizedString("Unknown Source", comment: "") {
      return "app.dashed"
    }
    return "app.fill"
  }

  var body: some View {
    if let appImage = resolvedAppImage {
      Image(nsImage: appImage.nsImage)
        .resizable()
        .interpolation(.high)
        .aspectRatio(contentMode: .fit)
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: max(2.5, size * 0.22), style: .continuous))
    } else {
      Image(systemName: fallbackSymbolName)
        .font(.system(size: max(9, size * 0.82), weight: .medium))
        .foregroundStyle(fallbackTint)
        .frame(width: size, height: size)
    }
  }
}

/// 自适应换行流式布局（用于词库标签、高频搭配等不等宽胶囊，macOS 14+ 原生 Layout）。
struct WrappingFlowLayout: Layout {
  var horizontalSpacing: CGFloat = 8
  var verticalSpacing: CGFloat = 8

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    let maxWidth = proposal.width ?? .infinity
    var currentX: CGFloat = 0
    var currentY: CGFloat = 0
    var rowHeight: CGFloat = 0
    var totalWidth: CGFloat = 0

    for subview in subviews {
      let size = subview.sizeThatFits(.unspecified)
      if currentX > 0 && currentX + size.width > maxWidth {
        currentX = 0
        currentY += rowHeight + verticalSpacing
        rowHeight = 0
      }
      totalWidth = max(totalWidth, currentX + size.width)
      currentX += size.width + horizontalSpacing
      rowHeight = max(rowHeight, size.height)
    }

    return CGSize(
      width: proposal.width ?? totalWidth,
      height: currentY + rowHeight
    )
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    var currentX = bounds.minX
    var currentY = bounds.minY
    var rowHeight: CGFloat = 0

    for subview in subviews {
      let size = subview.sizeThatFits(.unspecified)
      if currentX > bounds.minX && currentX + size.width > bounds.maxX {
        currentX = bounds.minX
        currentY += rowHeight + verticalSpacing
        rowHeight = 0
      }
      subview.place(
        at: CGPoint(x: currentX, y: currentY),
        proposal: ProposedViewSize(width: size.width, height: size.height)
      )
      currentX += size.width + horizontalSpacing
      rowHeight = max(rowHeight, size.height)
    }
  }
}

extension Set {
  mutating func toggleMember(_ member: Element) {
    if contains(member) {
      remove(member)
    } else {
      insert(member)
    }
  }
}

/// 候选项统一勾选指示器，绑定一个 ID 集合作为选中状态。
struct CandidateSelectionToggle<ID: Hashable>: View {
  @Environment(\.learningVisualStyle) private var visualStyle
  let id: ID
  @Binding var selection: Set<ID>
  var topPadding: CGFloat = 0

  var body: some View {
    Button {
      selection.toggleMember(id)
    } label: {
      Image(systemName: selection.contains(id) ? "checkmark.circle.fill" : "circle")
        .font(LearningFont.pt16)
        .foregroundStyle(selection.contains(id) ? LearningTheme.sectionAccent(for: visualStyle) : LearningTheme.secondaryText(for: visualStyle))
        .padding(.top, topPadding)
    }
    .buttonStyle(.plain)
  }
}

/// 候选列表统一卡片描边样式（提词面板与快速收录共用）。
private struct InsetCardListStyle: ViewModifier {
  @Environment(\.learningVisualStyle) private var visualStyle
  func body(content: Content) -> some View {
    content
      .listStyle(.inset)
      .clipShape(RoundedRectangle(cornerRadius: LearningTheme.itemCornerRadius, style: .continuous))
      .overlay(
        RoundedRectangle(cornerRadius: LearningTheme.itemCornerRadius, style: .continuous)
          .strokeBorder(LearningTheme.hairline(for: visualStyle), lineWidth: 1)
      )
  }
}

extension View {
  func insetCardList() -> some View {
    modifier(InsetCardListStyle())
  }
}

/// 低饱和度语义胶囊标签。
struct SubtleTagPill: View {
  let text: String
  var tint: Color = .secondary
  var systemImage: String? = nil

  init(_ text: String, tint: Color = .secondary, systemImage: String? = nil) {
    self.text = text
    self.tint = tint
    self.systemImage = systemImage
  }

  var body: some View {
    HStack(spacing: 4) {
      if let systemImage {
        Image(systemName: systemImage)
          .font(LearningFont.pt9p5Medium)
      }
      Text(text)
        .font(.caption2.weight(.medium))
    }
    .foregroundStyle(tint)
    .padding(.horizontal, 7.5)
    .padding(.vertical, 2.5)
    .background(tint.opacity(0.14), in: Capsule())
    .overlay(
      Capsule()
        .strokeBorder(tint.opacity(0.26), lineWidth: LearningTheme.thinBorderWidth)
    )
    .fixedSize()
  }
}

/// 轻量细长进度条（4pt 高度，内置平滑弹簧进度过渡）。
struct HairlineProgressBar: View {
  @Environment(\.learningVisualStyle) private var visualStyle
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  let progress: Double
  var tint: Color = LearningTheme.accent
  var height: CGFloat = 4

  private var clampedProgress: Double {
    guard progress.isFinite && !progress.isNaN else { return 0 }
    return max(0, min(1, progress))
  }

  var body: some View {
    GeometryReader { geo in
      ZStack(alignment: .leading) {
        Capsule()
          .fill(LearningTheme.nestedOverlay(for: visualStyle, alpha: 0.05))
        Capsule()
          .fill(tint.opacity(0.88))
          .frame(width: clampedProgress > 0 ? max(height, geo.size.width * clampedProgress) : 0)
          .animation(LearningMotion.resolve(LearningMotion.progress, reduceMotion: reduceMotion), value: clampedProgress)
      }
    }
    .frame(height: height)
  }
}

// MARK: - Highlighted Sentence Text

/// 原句目标词高亮组件：使用 `AttributedString` 按词边界匹配 `surfaceForm` / `headword` / 常见词形变化。
struct HighlightedSentenceText: View {
  @Environment(\.learningVisualStyle) private var visualStyle
  let sentence: String
  let targetWord: String
  var surfaceForm: String? = nil
  var font: Font = .body
  var lineSpacing: CGFloat = 4

  var body: some View {
    Text(attributedSentence)
      .font(font)
      .foregroundStyle(LearningTheme.primaryText(for: visualStyle))
      .lineSpacing(lineSpacing)
      .textSelection(.enabled)
      .fixedSize(horizontal: false, vertical: true)
  }

  private static let regexCache: NSCache<NSString, NSRegularExpression> = {
    let cache = NSCache<NSString, NSRegularExpression>()
    cache.countLimit = 256
    return cache
  }()

  private final class CachedAttributedStringBox: NSObject {
    let value: AttributedString
    init(_ value: AttributedString) { self.value = value }
  }

  private static let attributedCache: NSCache<NSString, CachedAttributedStringBox> = {
    let cache = NSCache<NSString, CachedAttributedStringBox>()
    cache.countLimit = 512
    return cache
  }()

  var attributedSentence: AttributedString {
    let accent = LearningTheme.sectionAccent(for: visualStyle)
    let cacheKey = "\(sentence)\u{1F}\(targetWord)\u{1F}\(surfaceForm ?? "")\u{1F}\(visualStyle.rawValue)" as NSString
    if let cached = Self.attributedCache.object(forKey: cacheKey) {
      return cached.value
    }

    var result = AttributedString(sentence)
    let trimmedSentence = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
    let trimmedTarget = targetWord.trimmingCharacters(in: .whitespacesAndNewlines)
    let trimmedSurface = surfaceForm?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    if trimmedSentence.caseInsensitiveCompare(trimmedTarget) == .orderedSame
      || (!trimmedSurface.isEmpty && trimmedSentence.caseInsensitiveCompare(trimmedSurface) == .orderedSame) {
      Self.attributedCache.setObject(CachedAttributedStringBox(result), forKey: cacheKey)
      return result
    }
    let patterns = Self.buildRegexPatterns(targetWord: targetWord, surfaceForm: surfaceForm)
    guard !patterns.isEmpty else {
      Self.attributedCache.setObject(CachedAttributedStringBox(result), forKey: cacheKey)
      return result
    }

    let combinedPattern = "\\b(?:\(patterns.joined(separator: "|")))\\b"
    let regexKey = combinedPattern as NSString
    let regex: NSRegularExpression
    if let cached = Self.regexCache.object(forKey: regexKey) {
      regex = cached
    } else if let compiled = try? NSRegularExpression(pattern: combinedPattern, options: [.caseInsensitive]) {
      Self.regexCache.setObject(compiled, forKey: regexKey)
      regex = compiled
    } else {
      return result
    }

    let fullRange = NSRange(sentence.startIndex..<sentence.endIndex, in: sentence)
    let matches = regex.matches(in: sentence, options: [], range: fullRange)

    if let firstContentIndex = sentence.firstIndex(where: { $0.isLetter || $0.isNumber }),
       let lastContentIndex = sentence.lastIndex(where: { $0.isLetter || $0.isNumber }) {
      for match in matches {
        // 采集时可能去掉句末标点。匹配覆盖整句正文时无需高亮。
        guard let stringRange = Range(match.range, in: sentence),
              stringRange.lowerBound > firstContentIndex || stringRange.upperBound <= lastContentIndex,
              let attrRange = Range(stringRange, in: result) else {
          continue
        }
        result[attrRange].foregroundColor = accent
        result[attrRange].backgroundColor = accent.opacity(0.14)
        result[attrRange].font = font.weight(.semibold)
      }
    }

    Self.attributedCache.setObject(CachedAttributedStringBox(result), forKey: cacheKey)
    return result
  }

  private static func buildRegexPatterns(targetWord: String, surfaceForm: String?) -> [String] {
    var rawCandidates: [String] = []
    if let surfaceForm {
      let trimmed = surfaceForm.trimmingCharacters(in: .whitespacesAndNewlines)
      if !trimmed.isEmpty { rawCandidates.append(trimmed) }
    }
    let head = targetWord.trimmingCharacters(in: .whitespacesAndNewlines)
    if !head.isEmpty { rawCandidates.append(head) }

    var patterns: [String] = []
    var seen = Set<String>()

    func appendUnique(_ pattern: String) {
      let key = pattern.lowercased()
      if seen.insert(key).inserted {
        patterns.append(pattern)
      }
    }

    for candidate in rawCandidates.sorted(by: { $0.count > $1.count }) {
      appendUnique(NSRegularExpression.escapedPattern(for: candidate))
    }

    for candidate in rawCandidates {
      let lower = candidate.lowercased()
      guard lower.count >= 4,
            !lower.contains(" "),
            lower.allSatisfy({ $0.isASCII && $0.isLetter }) else {
        continue
      }
      let escaped = NSRegularExpression.escapedPattern(for: lower)
      appendUnique("\(escaped)(?:s|es|ed|d|ing|er|est|ly)?")

      if lower.hasSuffix("e"), lower.count >= 4 {
        let stem = NSRegularExpression.escapedPattern(for: String(lower.dropLast()))
        appendUnique("\(stem)(?:ing|ed|er|est)")
      } else if lower.hasSuffix("y"), lower.count >= 4 {
        let stem = NSRegularExpression.escapedPattern(for: String(lower.dropLast()))
        appendUnique("\(stem)(?:ies|ied|ier|iest|ily)")
      }
    }

    return patterns
  }
}

// MARK: - Formatted Meaning Text

/// 释义排版组件：在纯阅读态下对常见词性前缀（`n.` / `v.` / `vt.` / `vi.` / `adj.` / `adv.` 等）做轻度视觉层次区分。
struct FormattedMeaningText: View {
  @Environment(\.learningVisualStyle) private var visualStyle
  let meaning: String
  var font: Font = .body
  var lineSpacing: CGFloat = 5

  private static let posPrefixRegex: NSRegularExpression? = {
    let pattern = "^((?:adj|adv|vt|vi|prep|conj|pron|interj|art|num|aux|pl|abbr|n|v|a)\\.(?:\\s*/\\s*(?:adj|adv|vt|vi|prep|conj|pron|interj|art|num|aux|pl|abbr|n|v|a)\\.)*|n&v|v&n|n&vt|vt&n|vi&n|n&a|a&n|vt&vi|vi&vt|a&ad|ad&a|n&a&vt)\\s+"
    return try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
  }()

  private var lines: [String] {
    meaning
      .replacingOccurrences(of: "\\n", with: "\n")
      .components(separatedBy: .newlines)
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }
  }

  var body: some View {
    let posTint = LearningTheme.adaptiveSlate(for: visualStyle)
    VStack(alignment: .leading, spacing: 6) {
      ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
        if let parsed = splitPOSPrefix(line) {
          HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(parsed.pos)
              .font(.caption.weight(.semibold).monospaced())
              .foregroundStyle(posTint)
              .padding(.horizontal, 6)
              .padding(.vertical, 1.5)
              .background(
                posTint.opacity(LearningTheme.prefersLightBackdropText(for: visualStyle) ? 0.11 : 0.16),
                in: RoundedRectangle(cornerRadius: LearningTheme.microCornerRadius, style: .continuous)
              )
              .fixedSize()

            Text(parsed.body)
              .font(font)
              .lineSpacing(lineSpacing)
              .foregroundStyle(LearningTheme.primaryText(for: visualStyle))
              .textSelection(.enabled)
              .fixedSize(horizontal: false, vertical: true)
          }
        } else {
          Text(line)
            .font(font)
            .lineSpacing(lineSpacing)
            .foregroundStyle(LearningTheme.primaryText(for: visualStyle))
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
        }
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  private func splitPOSPrefix(_ line: String) -> (pos: String, body: String)? {
    guard let regex = Self.posPrefixRegex else { return nil }
    let fullRange = NSRange(line.startIndex..<line.endIndex, in: line)
    guard let match = regex.firstMatch(in: line, options: [], range: fullRange),
          match.numberOfRanges >= 2,
          let posRange = Range(match.range(at: 1), in: line),
          let wholeRange = Range(match.range(at: 0), in: line) else {
      return nil
    }
    let pos = String(line[posRange])
    let rest = String(line[wholeRange.upperBound...]).trimmingCharacters(in: .whitespaces)
    guard !rest.isEmpty else { return nil }
    return (pos, rest)
  }
}

#Preview("Design System") {
  VStack(alignment: .leading, spacing: 14) {
    HStack(spacing: 8) {
      Button("Action Buttons") {}
        .buttonStyle(LearningGlassPillButtonStyle())
      Button("Primary Action") {}
        .buttonStyle(LearningPrimaryCTAButtonStyle())
    }

    HStack(spacing: 8) {
      KeycapBadge("Space")
      KeycapBadge("⌘R")
      KeycapBadge("Tab")
      KeycapBadge("M")
      SubtleTagPill("IELTS", tint: LearningTheme.softBlue)
      SubtleTagPill("Mastered", tint: LearningTheme.accent, systemImage: "checkmark.circle.fill")
    }

    HighlightedSentenceText(
      sentence: "The beauty of cherry blossoms is notoriously ephemeral in spring, reminding us how ephemerally moments pass.",
      targetWord: "ephemeral",
      surfaceForm: "ephemeral"
    )
    .arcGlassCard()
  }
  .padding(20)
  .frame(width: 560)
}
