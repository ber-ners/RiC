import Charts
import Defaults
import SwiftUI

struct ActivityCalendarLayout: Layout {
  let weekCount: Int
  /// 可用高度约束（含月份标签行与所有日格行）；nil 表示仅按宽度自适应。
  var maxHeight: CGFloat? = nil

  let weekdayWidth: CGFloat = 24
  let weekdayGap: CGFloat = 8
  let monthHeight: CGFloat = 16
  let maxCell: CGFloat = 24

  var gridInset: CGFloat { weekdayWidth + weekdayGap }

  /// 日格间距随格子缩放，最小 2pt，避免小尺寸下过于稀疏。
  func dayGap(for cell: CGFloat) -> CGFloat {
    max(2, cell * 0.18)
  }

  private func requiredWidth(for cell: CGFloat) -> CGFloat {
    let columnCount = max(1, weekCount)
    let gap = dayGap(for: cell)
    return gridInset + CGFloat(columnCount) * cell + CGFloat(max(0, columnCount - 1)) * gap
  }

  private func requiredHeight(for cell: CGFloat) -> CGFloat {
    let gap = dayGap(for: cell)
    return monthHeight + 7 * cell + 6 * gap
  }

  func cellSize(for width: CGFloat) -> CGFloat {
    cellSize(for: width, availableHeight: maxHeight)
  }

  /// 同时受宽度与高度约束的最大单元格边长。
  func cellSize(for width: CGFloat, availableHeight: CGFloat?) -> CGFloat {
    let width = max(0, width)
    let heightLimit = availableHeight.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }

    func fits(_ cell: CGFloat) -> Bool {
      guard requiredWidth(for: cell) <= width + 0.01 else { return false }
      if let heightLimit, requiredHeight(for: cell) > heightLimit + 0.01 { return false }
      return true
    }

    // 单调约束：二分求 0...maxCell 内最大可用格子。
    var low: CGFloat = 0
    var high: CGFloat = maxCell
    if fits(high) { return high }
    for _ in 0..<18 {
      let mid = (low + high) / 2
      if fits(mid) {
        low = mid
      } else {
        high = mid
      }
    }
    return low
  }

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    let idealCell: CGFloat = 18
    let idealWidth = requiredWidth(for: idealCell)
    let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? idealWidth
    let heightLimit = proposal.height.flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? maxHeight
    let cell = cellSize(for: width, availableHeight: heightLimit)
    return CGSize(width: width, height: requiredHeight(for: cell))
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    let availableHeight = bounds.height > 0 ? bounds.height : maxHeight
    let cell = cellSize(for: bounds.width, availableHeight: availableHeight)
    let gap = dayGap(for: cell)
    let rowStep = cell + gap
    let columnStep = max(rowStep, (bounds.width - gridInset - cell) / CGFloat(max(1, weekCount - 1)))

    for subview in subviews {
      switch subview[ActivityCalendarPosition.self] {
      case .weekday(let row):
        subview.place(
          at: CGPoint(x: bounds.minX, y: bounds.minY + monthHeight + CGFloat(row) * rowStep),
          anchor: .topLeading,
          proposal: ProposedViewSize(width: weekdayWidth, height: cell)
        )
      case .month(let column):
        subview.place(
          at: CGPoint(x: bounds.minX + gridInset + CGFloat(column) * columnStep, y: bounds.minY),
          anchor: .topLeading,
          proposal: .unspecified
        )
      case .day(let column, let row):
        subview.place(
          at: CGPoint(
            x: bounds.minX + gridInset + CGFloat(column) * columnStep,
            y: bounds.minY + monthHeight + CGFloat(row) * rowStep
          ),
          anchor: .topLeading,
          proposal: ProposedViewSize(width: cell, height: cell)
        )
      }
    }
  }
}

/// 指标单元格标签：语义色圆点 + 次级文字（Margin 风格）。
struct StatisticsMetricLabel: View {
  let text: String
  var tint: Color = .secondary

  @Environment(\.learningVisualStyle) private var visualStyle

  var body: some View {
    HStack(spacing: 5) {
      Circle()
        .fill(tint)
        .frame(width: 5, height: 5)
      Text(text)
        .font(.caption)
        .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
        .lineLimit(1)
    }
  }
}

/// 指标条嵌套表面卡片：hairline 细边 + nestedOverlay 填充。
struct StatisticsMetricCardModifier: ViewModifier {
  @Environment(\.learningVisualStyle) private var visualStyle

  func body(content: Content) -> some View {
    let shape = RoundedRectangle(cornerRadius: LearningTheme.itemCornerRadius, style: .continuous)
    content
      .padding(.horizontal, 12)
      .padding(.vertical, 9)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(shape.fill(LearningTheme.nestedOverlay(for: visualStyle, alpha: 0.05)))
      .overlay(
        shape.strokeBorder(LearningTheme.hairline(for: visualStyle), lineWidth: LearningTheme.thinBorderWidth)
      )
  }
}

extension View {
  func statisticsMetricCard() -> some View {
    modifier(StatisticsMetricCardModifier())
  }
}

/// 独立更新学习时长单元格，避免整个统计页与 Swift Charts 每秒重建。
struct StudyDurationCell: View {
  let label: String
  let baseSeconds: Int
  var liveSince: Date? = nil
  var includesLiveTime = true
  var tint: Color = LearningTheme.accent
  @Environment(\.learningVisualStyle) var visualStyle
  @State var studyTracker = StudyTimeTracker.shared

  var body: some View {
    let liveSeconds = if includesLiveTime {
      liveSince.map { studyTracker.liveUnsavedSeconds(since: $0) } ?? studyTracker.liveUnsavedSeconds
    } else {
      0
    }
    let total = baseSeconds + liveSeconds
    VStack(alignment: .leading, spacing: 4) {
      StatisticsMetricLabel(text: label, tint: tint)
      // 1Hz 实时秒数直接刷新文本，不做逐秒数字翻牌动画，避免持续离屏合成。
      Text(StatisticsDashboardView.formatDurationText(seconds: total))
        .font(StatisticsDashboardView.metricValueFont)
        .foregroundStyle(LearningTheme.primaryText(for: visualStyle))
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }
    .statisticsMetricCard()
  }
}

/// 记录「来源与词库」切日方向（非响应式引用，保证旧视图离场时也能读到最新反向/正向）。
final class SourceTransitionDirectionRef {
  var direction: Int = 0
}

struct DirectionalSlideTransition: Transition {
  let distance: CGFloat
  let reduceMotion: Bool
  let directionProvider: @MainActor () -> Int

  func body(content: Content, phase: TransitionPhase) -> some View {
    let dir = reduceMotion ? 0 : MainActor.assumeIsolated { directionProvider() }
    let sign: CGFloat = switch phase {
    case .willAppear: dir < 0 ? -1 : (dir > 0 ? 1 : 0)
    case .identity: 0
    case .didDisappear: dir < 0 ? 1 : (dir > 0 ? -1 : 0)
    }
    content
      .offset(x: sign * distance)
      .opacity(phase.isIdentity ? 1 : 0)
  }
}

struct DayChevronButton: View {
  let systemImage: String
  let accessibilityLabel: String
  let isEnabled: Bool
  let action: () -> Void

  @Environment(\.learningVisualStyle) var visualStyle
  @Environment(\.accessibilityReduceMotion) var reduceMotion
  @State var isHovered = false

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: LearningTheme.smallCornerRadius, style: .continuous)
    Button(action: action) {
      Image(systemName: systemImage)
        .font(LearningFont.pt10Semibold)
        .frame(width: 24, height: 24)
        .background(
          shape.fill(
            isEnabled
              ? LearningTheme.controlSurfaceFill(for: visualStyle, isHovered: isHovered)
              : LearningTheme.nestedOverlay(for: visualStyle, alpha: 0.03)
          )
        )
        .overlay(
          shape.strokeBorder(
            LearningTheme.hairline(for: visualStyle, elevated: isHovered && isEnabled),
            lineWidth: LearningTheme.thinBorderWidth
          )
        )
        .contentShape(shape)
    }
    .buttonStyle(DayChevronPressStyle(isEnabled: isEnabled, reduceMotion: reduceMotion))
    .foregroundStyle(isEnabled ? (isHovered ? .primary : .secondary) : .quaternary)
    .disabled(!isEnabled)
    .accessibilityLabel(accessibilityLabel)
    .onHover { hovering in
      isHovered = hovering
    }
    .animation(
      LearningMotion.resolve(LearningMotion.hover, reduceMotion: reduceMotion),
      value: DayChevronVisualState(isHovered: isHovered, isEnabled: isEnabled)
    )
  }
}

private struct DayChevronVisualState: Hashable {
  let isHovered: Bool
  let isEnabled: Bool
}

struct DayChevronPressStyle: ButtonStyle {
  let isEnabled: Bool
  let reduceMotion: Bool

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .scaleEffect(!reduceMotion && isEnabled && configuration.isPressed ? 0.92 : 1.0)
      .animation(LearningMotion.resolve(LearningMotion.press, reduceMotion: reduceMotion), value: configuration.isPressed)
  }
}

#if DEBUG
#Preview(NSLocalizedString("Study Statistics Center", comment: "")) {
  LearningRepository.shared.seedPreviewDataIfNeeded()
  return StatisticsDashboardView()
    .frame(width: 960, height: 720)
}
#endif
