import Charts
import Defaults
import SwiftUI

extension StatisticsDashboardView {
  // MARK: - 4. 第 3 行（最下方）：GitHub 风格热力图 + 右侧交互式环状图

  var activityHeatmapCard: some View {
    StatisticsActivityHeatmapCard(
      snapshot: snapshot,
      heatmapMetric: $heatmapMetric,
      onNavigateToVocabularyDay: onNavigateToVocabularyDay
    )
  }

  static func formatPercent(_ value: Double) -> String {
    guard value.isFinite && !value.isNaN else { return "0%" }
    return String(format: "%.0f%%", max(0, min(1, value)) * 100)
  }

  static func formatDurationText(seconds: Int) -> String {
    if seconds < 60 {
      return String(format: NSLocalizedString("%@ sec", comment: ""), String(describing: seconds))
    }
    let minutes = seconds / 60
    if minutes < 60 {
      return String(format: NSLocalizedString("%@ min", comment: ""), String(describing: minutes))
    }
    let hours = minutes / 60
    let rem = minutes % 60
    return rem > 0
      ? String(format: NSLocalizedString("%@ hr %@ min", comment: ""), String(describing: hours), String(describing: rem))
      : String(format: NSLocalizedString("%@ hr", comment: ""), String(describing: hours))
  }
}

/// 独立的热力图与环状图卡片：把置顶日期 / 月份偏移 / 周期切换收敛在卡片内部，
/// 点击单日或翻月时不再触发整页统计看板（趋势图、来源面板）重算。
private struct StatisticsActivityHeatmapCard: View {
  let snapshot: LearningAnalyticsSnapshot
  @Binding var heatmapMetric: HeatmapMetricKind
  let onNavigateToVocabularyDay: ((Date) -> Void)?

  @Environment(\.learningVisualStyle) private var visualStyle
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var heatmapMonthOffset: Int = 0
  @State private var pinnedDate: Date?
  @State private var activityPeriod: StatisticsActivityPeriod = .today

  private var calendar: Calendar { Calendar.current }

  private var maxHeatmapMonthOffset: Int {
    let extraWeeks = max(0, snapshot.heatmapWeeks.count - StatisticsDashboardView.visibleHeatmapWeeks)
    return Int(ceil(Double(extraWeeks) / Double(StatisticsDashboardView.weeksPerMonthStep)))
  }

  private var orderedWeekdaySymbols: [String] {
    let shift = max(0, (calendar.firstWeekday - 1) % 7)
    return (0..<7).map { StatisticsDashboardView.weekdaySymbols[($0 + shift) % 7] }
  }

  private func visibleHeatmapWindow(offset: Int) -> [HeatmapWeekColumn] {
    let allWeeks = snapshot.heatmapWeeks
    guard allWeeks.count > StatisticsDashboardView.visibleHeatmapWeeks else { return allWeeks }
    let clampedOffset = min(max(0, offset), maxHeatmapMonthOffset)
    let endIndex = max(
      StatisticsDashboardView.visibleHeatmapWeeks,
      allWeeks.count - clampedOffset * StatisticsDashboardView.weeksPerMonthStep
    )
    let startIndex = max(0, endIndex - StatisticsDashboardView.visibleHeatmapWeeks)
    return Array(allWeeks[startIndex..<endIndex])
  }

  private func panHeatmapMonth(by delta: Int) {
    let next = min(max(0, heatmapMonthOffset + delta), maxHeatmapMonthOffset)
    guard next != heatmapMonthOffset else { return }
    // 翻月直接替换窗口内容，不再用 reflow 动画包裹整块 26×7 网格，避免大面积布局动画掉帧。
    pinnedDate = nil
    heatmapMonthOffset = next
  }

  var body: some View {
    let clampedOffset = min(max(0, heatmapMonthOffset), maxHeatmapMonthOffset)
    let visibleWeeks = visibleHeatmapWindow(offset: clampedOffset)
    let today = calendar.startOfDay(for: .now)
    let periodStart = activityPeriod.startDate(through: today, calendar: calendar)
    let summary = snapshot.heatmapPeriodSummary(in: periodStart...today)
    let cardShape = RoundedRectangle(cornerRadius: LearningTheme.cardCornerRadius, style: .continuous)

    return HStack(alignment: .top, spacing: 0) {
      VStack(alignment: .leading, spacing: 12) {
        githubHeatmapHeader(clampedOffset: clampedOffset, weeks: visibleWeeks)
        githubContributionMatrix(weeks: visibleWeeks)
        githubHeatmapFooter
      }
      .padding(.horizontal, 18)
      .padding(.vertical, 16)
      .frame(maxWidth: .infinity, alignment: .topLeading)

      Rectangle()
        .fill(LearningTheme.hairline(for: visualStyle))
        .frame(width: 1)

      StatisticsRingSidebar(
        period: $activityPeriod,
        data: StatisticsRingData(slices: buildActivityRingSlices(summary)),
        studySeconds: activityPeriod.studySeconds(in: snapshot.streakAndFocus),
        periodStart: periodStart
      )
      .frame(width: 224, alignment: .topLeading)
    }
    .fixedSize(horizontal: false, vertical: true)
    .clipShape(cardShape)
    .arcGlassCard(cornerRadius: LearningTheme.cardCornerRadius, padding: 0)
  }

  private func githubHeatmapHeader(clampedOffset: Int, weeks: [HeatmapWeekColumn]) -> some View {
    let canPanEarlier = clampedOffset < maxHeatmapMonthOffset
    let canPanLater = clampedOffset > 0

    return HStack(alignment: .center, spacing: 10) {
      VStack(alignment: .leading, spacing: 4) {
        Text("Study Activity")
          .font(.headline)
        if let startDate = weeks.first?.days.compactMap({ $0?.date }).first,
           let endDate = weeks.last?.days.compactMap({ $0?.date }).last {
          let formatter = calendar.isDate(startDate, equalTo: endDate, toGranularity: .year)
            ? StatisticsDashboardView.sameYearDayFormatter : StatisticsDashboardView.otherYearDayFormatter
          Text("\(formatter.string(from: startDate)) – \(formatter.string(from: endDate))")
            .font(.caption.monospacedDigit())
            .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
            .lineLimit(1)
        }
      }
      .accessibilityElement(children: .combine)

      Spacer(minLength: 6)

      HStack(spacing: 4) {
        heatmapNavigationButton(
          icon: "chevron.left", label: NSLocalizedString("View Older 4 Weeks", comment: ""), enabled: canPanEarlier, delta: 1
        )
        heatmapNavigationButton(
          icon: "chevron.right", label: NSLocalizedString("View Newer 4 Weeks", comment: ""), enabled: canPanLater, delta: -1
        )

        if canPanLater {
          Button {
            panHeatmapMonth(by: -clampedOffset)
          } label: {
            Text("Newest")
              .font(.caption.weight(.semibold))
              .foregroundStyle(StatisticsDashboardView.activityAccent)
              .padding(.horizontal, 8)
              .padding(.vertical, 4)
              .background(StatisticsDashboardView.activityAccent.opacity(0.10), in: Capsule())
              .overlay(
                Capsule()
                  .strokeBorder(StatisticsDashboardView.activityAccent.opacity(0.26), lineWidth: LearningTheme.thinBorderWidth)
              )
          }
          .buttonStyle(MarginPressButtonStyle(scale: 0.95))
        }
      }

      Picker("Heatmap Criteria", selection: $heatmapMetric) {
        ForEach(HeatmapMetricKind.allCases) { kind in
          Text(kind.displayName).tag(kind)
        }
      }
      .labelsHidden()
      .controlSize(.small)
      .frame(width: 104)
    }
  }

  private func heatmapNavigationButton(icon: String, label: String, enabled: Bool, delta: Int) -> some View {
    let shape = RoundedRectangle(cornerRadius: LearningTheme.smallCornerRadius, style: .continuous)
    return Button {
      panHeatmapMonth(by: delta)
    } label: {
      Image(systemName: icon)
        .font(LearningFont.pt10Semibold)
        .frame(width: 24, height: 24)
        .background(
          shape.fill(
            enabled
              ? LearningTheme.controlSurfaceFill(for: visualStyle)
              : LearningTheme.nestedOverlay(for: visualStyle, alpha: 0.03)
          )
        )
        .overlay(
          shape.strokeBorder(LearningTheme.hairline(for: visualStyle), lineWidth: LearningTheme.thinBorderWidth)
        )
    }
    .buttonStyle(MarginPressButtonStyle(scale: 0.94))
    .foregroundStyle(enabled ? .secondary : .quaternary)
    .disabled(!enabled)
    .accessibilityLabel(label)
    .help(label)
  }

  private func githubContributionMatrix(weeks: [HeatmapWeekColumn]) -> some View {
    let todayStart = calendar.startOfDay(for: .now)

    return ActivityCalendarLayout(weekCount: weeks.count) {
      ForEach(Array(orderedWeekdaySymbols.enumerated()), id: \.offset) { row, symbol in
        Text(symbol)
          .font(.caption2.weight(.medium))
          .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
          .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
          .layoutValue(key: ActivityCalendarPosition.self, value: .weekday(row))
          .accessibilityHidden(true)
      }

      ForEach(resolvedMonthLabels(for: weeks), id: \.weekIndex) { item in
        Text(item.label)
          .font(.caption2.weight(.semibold).monospacedDigit())
          .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
          .fixedSize()
          .layoutValue(key: ActivityCalendarPosition.self, value: .month(item.weekIndex))
          .accessibilityHidden(true)
      }

      ForEach(Array(weeks.enumerated()), id: \.element.id) { column, week in
        ForEach(Array(week.days.enumerated()), id: \.offset) { row, metric in
          if let metric {
            heatmapTile(metric, isToday: metric.date == todayStart)
              .layoutValue(key: ActivityCalendarPosition.self, value: .day(column: column, row: row))
          }
        }
      }
    }
  }

  private func heatmapTile(_ metric: HeatmapDayMetric, isToday: Bool) -> some View {
    let isPinned = pinnedDate == metric.date
    return HeatmapDayTile(
      metric: metric,
      isToday: isToday,
      isPinned: isPinned,
      onTogglePin: {
        let next = isPinned ? nil : metric.date
        withAnimation(LearningMotion.resolve(LearningMotion.selection, reduceMotion: reduceMotion)) {
          pinnedDate = next
        }
      },
      onUnpin: {
        if pinnedDate == metric.date {
          pinnedDate = nil
        }
      }
    ) {
      heatmapDayDetailPopover(for: metric)
    }
  }

  /// 为当前可见窗口重新计算月份标签，并过滤过近的相邻标签避免文字重叠。
  private func resolvedMonthLabels(for weeks: [HeatmapWeekColumn]) -> [(weekIndex: Int, label: String)] {
    let minColumnGap = 2
    var result: [(weekIndex: Int, label: String)] = []
    var lastPlacedIndex = -minColumnGap
    var lastMonth: Int?
    let lastAllowedIndex = max(0, weeks.count - 2)

    for (idx, week) in weeks.enumerated() {
      let month = calendar.component(.month, from: week.weekStartDate)
      guard month != lastMonth else { continue }
      lastMonth = month
      guard idx <= lastAllowedIndex else { continue }
      if idx - lastPlacedIndex >= minColumnGap {
        result.append((weekIndex: idx, label: String(format: NSLocalizedString("%@ mo", comment: ""), String(describing: month))))
        lastPlacedIndex = idx
      }
    }
    return result
  }

  private var githubHeatmapFooter: some View {
    HStack(spacing: 4) {
      Spacer()
      Text("Few")
        .font(.caption2)
        .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
      ForEach(0...4, id: \.self) { level in
        RoundedRectangle(cornerRadius: 2.5, style: .continuous)
          .fill(LearningTheme.heatmapColor(level: level, style: visualStyle))
          .frame(width: 10, height: 10)
          .overlay(
            RoundedRectangle(cornerRadius: 2.5, style: .continuous)
              .stroke(
                level == 0 ? LearningTheme.hairline(for: visualStyle) : Color.clear,
                lineWidth: 0.5
              )
          )
      }
      Text("Many")
        .font(.caption2)
        .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
    }
  }

  private func heatmapDayDetailPopover(for day: HeatmapDayMetric) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      Text(StatisticsDashboardView.dayDetailFormatter.string(from: day.date))
        .font(.caption.weight(.semibold).monospacedDigit())
        .foregroundStyle(LearningTheme.primaryText(for: visualStyle))

      VStack(alignment: .leading, spacing: 6) {
        popoverMetricRow(label: NSLocalizedString("New Words", comment: ""), value: String(format: NSLocalizedString("%@ words", comment: ""), String(describing: day.newWordsCount)))
        popoverMetricRow(label: NSLocalizedString("Review", comment: ""), value: String(format: NSLocalizedString("%@ reviews", comment: ""), String(describing: day.reviewsCount)))
        popoverMetricRow(label: NSLocalizedString("Capture", comment: ""), value: String(format: NSLocalizedString("%@ captures", comment: ""), String(describing: day.capturesCount)))
        popoverMetricRow(label: NSLocalizedString("Study Duration", comment: ""), value: StatisticsDashboardView.formatDurationText(seconds: day.studyDurationSeconds))
        if let retention = day.retentionRate {
          popoverMetricRow(label: NSLocalizedString("Desired Retention", comment: ""), value: StatisticsDashboardView.formatPercent(retention))
        }
      }

      if (day.newWordsCount > 0 || day.capturesCount > 0),
         let onNavigateToVocabularyDay {
        Rectangle()
          .fill(LearningTheme.hairline(for: visualStyle))
          .frame(height: 0.75)

        Button {
          pinnedDate = nil
          onNavigateToVocabularyDay(day.date)
        } label: {
          HStack(spacing: 4) {
            Text("View Today's Words")
            Image(systemName: "arrow.right")
              .font(LearningFont.pt9p5Semibold)
          }
          .font(.caption.weight(.semibold))
          .foregroundStyle(LearningTheme.sectionAccent(for: visualStyle))
          .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .buttonStyle(.plain)
      }
    }
    .padding(12)
    .frame(width: 210, alignment: .leading)
  }

  private func popoverMetricRow(label: String, value: String) -> some View {
    HStack {
      Text(label)
        .font(.caption)
        .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
      Spacer(minLength: 10)
      Text(value)
        .font(.caption.weight(.semibold).monospacedDigit())
        .foregroundStyle(LearningTheme.primaryText(for: visualStyle))
    }
  }

  // MARK: - 右侧交互式环状图（Margin 语义色：teal / softBlue / indigo / amber）

  private func ringGradientColors(step: Int) -> (start: Color, end: Color, accent: Color) {
    let accent = LearningTheme.primaryAccent(for: visualStyle)
    switch step {
    case 0:
      return (accent.opacity(0.92), accent.opacity(0.72), accent)
    case 1:
      return (
        LearningTheme.softBlue.opacity(0.92),
        LearningTheme.softBlue.opacity(0.68),
        LearningTheme.softBlue
      )
    case 2:
      return (
        LearningTheme.indigo.opacity(0.92),
        LearningTheme.indigo.opacity(0.68),
        LearningTheme.indigo
      )
    default:
      return (
        LearningTheme.amber.opacity(0.92),
        LearningTheme.amber.opacity(0.68),
        LearningTheme.amber
      )
    }
  }

  private func buildActivityRingSlices(_ summary: HeatmapPeriodSummary) -> [RingSlice] {
    let p0 = ringGradientColors(step: 0)
    let p1 = ringGradientColors(step: 1)
    let p3 = ringGradientColors(step: 3)

    return [
      RingSlice(id: "newWords", label: NSLocalizedString("New Words", comment: ""), count: summary.totalNewWords, color: p0.accent, gradientStart: p0.start, gradientEnd: p0.end),
      RingSlice(id: "reviews", label: NSLocalizedString("Review", comment: ""), count: summary.totalReviews, color: p1.accent, gradientStart: p1.start, gradientEnd: p1.end),
      RingSlice(id: "captures", label: NSLocalizedString("Capture", comment: ""), count: summary.totalCaptures, color: p3.accent, gradientStart: p3.start, gradientEnd: p3.end)
    ]
  }
}

private struct HeatmapDayTile<PopoverContent: View>: View {
  let metric: HeatmapDayMetric
  let isToday: Bool
  let isPinned: Bool
  let onTogglePin: () -> Void
  let onUnpin: () -> Void
  let popoverContent: () -> PopoverContent

  init(
    metric: HeatmapDayMetric,
    isToday: Bool,
    isPinned: Bool,
    onTogglePin: @escaping () -> Void,
    onUnpin: @escaping () -> Void,
    @ViewBuilder popoverContent: @escaping () -> PopoverContent
  ) {
    self.metric = metric
    self.isToday = isToday
    self.isPinned = isPinned
    self.onTogglePin = onTogglePin
    self.onUnpin = onUnpin
    self.popoverContent = popoverContent
  }

  @Environment(\.learningVisualStyle) var visualStyle
  @Environment(\.accessibilityReduceMotion) var reduceMotion
  @State private var isHovered = false

  var body: some View {
    let tileShape = RoundedRectangle(cornerRadius: 3.5, style: .continuous)
    let borderColor = isPinned || isToday ? StatisticsDashboardView.activityAccent
      : isHovered ? LearningTheme.primaryText(for: visualStyle).opacity(0.85)
      : metric.intensityLevel == 0 ? LearningTheme.hairline(for: visualStyle) : .clear

    Button(action: onTogglePin) {
      tileShape
        .fill(LearningTheme.heatmapColor(level: metric.intensityLevel, style: visualStyle))
        .overlay {
          tileShape.strokeBorder(borderColor, lineWidth: isHovered || isPinned || isToday ? 1.3 : 0.5)
        }
        .contentShape(tileShape)
        .animation(LearningMotion.resolve(LearningMotion.hover, reduceMotion: reduceMotion), value: isHovered)
    }
    .buttonStyle(MarginPressButtonStyle(scale: 0.9))
    .accessibilityLabel(StatisticsDashboardView.dayDetailFormatter.string(from: metric.date))
    .accessibilityValue(String(format: NSLocalizedString("%@ new, %@ reviews, %@ captures", comment: ""), String(describing: metric.newWordsCount), String(describing: metric.reviewsCount), String(describing: metric.capturesCount)))
    .onHover { hovering in
      // 单一动画驱动：由 label 上的 .animation(value: isHovered) 负责，避免 withAnimation 双重触发。
      isHovered = hovering
    }
    .onChange(of: metric.date) { _, _ in
      isHovered = false
    }
    .popover(
      isPresented: Binding(
        get: { isPinned },
        set: { isPresented in
          if !isPresented, isPinned {
            onUnpin()
          }
        }
      ),
      arrowEdge: .top
    ) {
      popoverContent()
    }
  }
}
