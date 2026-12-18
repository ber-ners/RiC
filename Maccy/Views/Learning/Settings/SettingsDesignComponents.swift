import SwiftUI

// MARK: - Settings V2 Unified Layout & Card Components

/// 统一设置页滚动容器：统一标准布局与窗口宽度自适应。
struct SettingsPageScrollContainer<Content: View>: View {
  @Environment(\.learningVisualStyle) private var visualStyle
  @ViewBuilder let content: () -> Content

  var body: some View {
    ScrollView(.vertical) {
      VStack(alignment: .leading, spacing: 16) {
        content()
      }
      .frame(maxWidth: 820, alignment: .leading)
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, 24)
      .padding(.top, 12)
      .padding(.bottom, 28)
    }
    .scrollIndicators(.hidden)
    .tint(LearningTheme.primaryAccent(for: visualStyle))
  }
}

/// 统一设置分组卡片：Margin 表面 + 细线描边，避免多层卡片嵌套。
struct SettingsSectionCard<Trailing: View, Content: View>: View {
  @Environment(\.learningVisualStyle) private var visualStyle

  let title: String
  var subtitle: String? = nil
  var infoText: String? = nil
  @ViewBuilder let trailing: () -> Trailing
  @ViewBuilder let content: () -> Content

  @State private var showInfoPopover = false

  init(
    _ title: String,
    subtitle: String? = nil,
    infoText: String? = nil,
    @ViewBuilder trailing: @escaping () -> Trailing,
    @ViewBuilder content: @escaping () -> Content
  ) {
    self.title = title
    self.subtitle = subtitle
    self.infoText = infoText
    self.trailing = trailing
    self.content = content
  }

  init(
    _ title: String,
    subtitle: String? = nil,
    infoText: String? = nil,
    @ViewBuilder content: @escaping () -> Content
  ) where Trailing == EmptyView {
    self.title = title
    self.subtitle = subtitle
    self.infoText = infoText
    self.trailing = { EmptyView() }
    self.content = content
  }

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: LearningTheme.cardCornerRadius, style: .continuous)

    VStack(alignment: .leading, spacing: 0) {
      HStack(alignment: .firstTextBaseline, spacing: 8) {
        VStack(alignment: .leading, spacing: 3) {
          HStack(spacing: 6) {
            Text(title)
              .font(LearningFont.pt13p5Semibold)
              .foregroundStyle(LearningTheme.primaryText(for: visualStyle))

            if let infoText, !infoText.isEmpty {
              SettingsInfoPopoverButton(text: infoText)
            }
          }

          if let subtitle, !subtitle.isEmpty {
            Text(subtitle)
              .font(.caption)
              .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
              .fixedSize(horizontal: false, vertical: true)
          }
        }

        Spacer(minLength: 8)
        trailing()
      }
      .padding(.horizontal, 16)
      .padding(.top, 16)
      .padding(.bottom, 10)

      SettingsCardDivider()

      VStack(alignment: .leading, spacing: 0) {
        content()
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 8)
    }
    .background {
      shape.fill(LearningTheme.surfaceCardFill(for: visualStyle))
    }
    .overlay(
      shape.strokeBorder(
        LearningTheme.hairline(for: visualStyle, elevated: true),
        lineWidth: LearningTheme.thinBorderWidth
      )
    )
  }
}

/// 卡片内极细分割线。
struct SettingsCardDivider: View {
  @Environment(\.learningVisualStyle) private var visualStyle

  var body: some View {
    Rectangle()
      .fill(LearningTheme.hairline(for: visualStyle))
      .frame(height: 0.75)
  }
}

/// 卡片内行间细分割线（带轻微留白，视觉更轻盈）。
struct SettingsRowDivider: View {
  @Environment(\.learningVisualStyle) private var visualStyle

  var body: some View {
    Rectangle()
      .fill(LearningTheme.hairline(for: visualStyle).opacity(0.72))
      .frame(height: 0.5)
  }
}

/// 通用设置行容器：左侧标题+副标题（可选 Popover 说明），右侧自定义控件。
struct SettingsRow<Control: View>: View {
  @Environment(\.learningVisualStyle) private var visualStyle
  let title: String
  var subtitle: String? = nil
  var infoText: String? = nil
  @ViewBuilder let control: () -> Control

  var body: some View {
    HStack(alignment: .center, spacing: 14) {
      VStack(alignment: .leading, spacing: 2.5) {
        HStack(spacing: 5) {
          Text(title)
            .font(LearningFont.pt13Medium)
            .foregroundStyle(LearningTheme.primaryText(for: visualStyle))
          if let infoText, !infoText.isEmpty {
            SettingsInfoPopoverButton(text: infoText)
          }
        }
        if let subtitle, !subtitle.isEmpty {
          Text(subtitle)
            .font(.caption)
            .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
            .fixedSize(horizontal: false, vertical: true)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)

      control()
    }
    .padding(.vertical, 8)
  }
}

/// 独立开关行：始终使用 macOS 原生 Switch。
struct SettingsToggleRow: View {
  let title: String
  var subtitle: String? = nil
  var infoText: String? = nil
  @Binding var isOn: Bool
  var isDisabled: Bool = false

  var body: some View {
    SettingsRow(title: title, subtitle: subtitle, infoText: infoText) {
      Toggle("", isOn: $isOn)
        .labelsHidden()
        .toggleStyle(.switch)
        .controlSize(.small)
        .disabled(isDisabled)
    }
    .opacity(isDisabled ? 0.58 : 1.0)
  }
}

/// 数值调整行：始终使用 Stepper + 等宽数值单位显示。
struct SettingsStepperRow: View {
  @Environment(\.learningVisualStyle) private var visualStyle
  let title: String
  var subtitle: String? = nil
  var infoText: String? = nil
  @Binding var value: Int
  let range: ClosedRange<Int>
  let step: Int
  let unit: String
  var isDisabled: Bool = false

  var body: some View {
    SettingsRow(title: title, subtitle: subtitle, infoText: infoText) {
      HStack(spacing: 8) {
        Text("\(value) \(unit)")
          .font(LearningFont.pt12p5Semibold.monospacedDigit())
          .foregroundStyle(LearningTheme.primaryText(for: visualStyle))
          .frame(minWidth: 56, alignment: .trailing)

        Stepper("", value: $value, in: range, step: step)
          .labelsHidden()
          .controlSize(.small)
      }
      .disabled(isDisabled)
    }
    .opacity(isDisabled ? 0.58 : 1.0)
  }
}

/// 简短补充说明 Popover 按钮。
struct SettingsInfoPopoverButton: View {
  let text: String
  @Environment(\.learningVisualStyle) private var visualStyle
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var isPresented = false
  @State private var isHovered = false

  var body: some View {
    Button {
      isPresented.toggle()
    } label: {
      Image(systemName: "info.circle")
        .font(LearningFont.pt11p5)
        .foregroundStyle(
          isPresented
            ? LearningTheme.primaryAccent(for: visualStyle)
            : (isHovered ? LearningTheme.sectionAccent(for: visualStyle) : Color.secondary)
        )
        .frame(width: 18, height: 18)
        .background(
          Circle().fill(
            isHovered || isPresented
              ? LearningTheme.controlSurfaceFill(for: visualStyle, isHovered: true)
              : Color.clear
          )
        )
        .overlay(
          Circle().strokeBorder(
            isPresented
              ? LearningTheme.controlSurfaceBorder(for: visualStyle, isFocused: true)
              : Color.clear,
            lineWidth: LearningTheme.thinBorderWidth
          )
        )
        .contentShape(Circle())
    }
    .buttonStyle(.plain)
    .help("View Details")
    .animation(LearningMotion.resolve(LearningMotion.hover, reduceMotion: reduceMotion), value: isHovered)
    .animation(LearningMotion.resolve(LearningMotion.focus, reduceMotion: reduceMotion), value: isPresented)
    .onHover { isHovered = $0 }
    .popover(isPresented: $isPresented, arrowEdge: .top) {
      Text(text)
        .font(.callout)
        .foregroundStyle(LearningTheme.primaryText(for: visualStyle))
        .fixedSize(horizontal: false, vertical: true)
        .padding(12)
        .frame(width: 280, alignment: .leading)
    }
  }
}

/// 低饱和语义状态指示徽章（成功/警告/中性/错误）。
struct SettingsStatusPill: View {
  enum Tone {
    case positive
    case warning
    case error
    case neutral
    case accent

    var color: Color {
      switch self {
      case .positive: return LearningTheme.pomodoroGreen
      case .warning: return LearningTheme.warningOrange
      case .error: return LearningTheme.coral
      case .neutral: return .secondary
      case .accent: return LearningTheme.accent
      }
    }
  }

  let text: String
  let tone: Tone
  var systemImage: String? = nil

  var body: some View {
    HStack(spacing: 5) {
      if let systemImage {
        Image(systemName: systemImage)
          .font(LearningFont.pt10Semibold)
      } else {
        Circle()
          .fill(tone.color)
          .frame(width: 6, height: 6)
      }
      Text(text)
        .font(.caption.weight(.medium))
    }
    .foregroundStyle(tone.color)
    .padding(.horizontal, 9)
    .padding(.vertical, 3.5)
    .background(tone.color.opacity(0.12), in: Capsule())
    .overlay(
      Capsule()
        .strokeBorder(tone.color.opacity(0.24), lineWidth: 0.75)
    )
    .fixedSize()
  }
}
