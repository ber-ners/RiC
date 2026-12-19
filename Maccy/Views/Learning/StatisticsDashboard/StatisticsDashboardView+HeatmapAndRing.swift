import Charts
import Defaults
import SwiftUI

extension StatisticsDashboardView {
  // MARK: - 4. 第 3 行（最下方）：GitHub 风格热力图 + 右侧交互式环状图

  var activityHeatmapCard: some View {
    let ringPeriod: StatisticsActivityPeriod = {
      switch dashboardPeriod {
      case .day: return .today
      case .week: return .lastSevenDays
      case .month: return .month
      }
    }()
    return StatisticsActivityHeatmapCard(
      snapshot: snapshot,
      heatmapMetric: $heatmapMetric,
      periodTitle: dashboardPeriod.localizedTitle,
      ringPeriod: ringPeriod,
      periodAnchorDate: periodAnchorDate,
      periodStart: periodStart,
      periodEnd: periodEnd,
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

private enum HeatmapDisplayMode: String, CaseIterable, Identifiable {
  case heatmap
  case line

  var id: String { rawValue }

  var displayName: String {
    switch self {
    case .heatmap: return NSLocalizedString("Heatmap", comment: "")
    case .line: return NSLocalizedString("Line", comment: "")
    }
  }
}

/// 独立的热力图与环状图卡片：把置顶日期 / 视图切换收敛在卡片内部，
/// 可见窗口与环状摘要跟随全局周期（day / week / month）与锚定日。
private struct StatisticsActivityHeatmapCard: View {
  let snapshot: LearningAnalyticsSnapshot
  @Binding var heatmapMetric: HeatmapMetricKind
  let periodTitle: String
  let ringPeriod: StatisticsActivityPeriod
  let periodAnchorDate: Date
  let periodStart: Date
  let periodEnd: Date
  let onNavigateToVocabularyDay: ((Date) -> Void)?

  @Environment(\.learningVisualStyle) private var visualStyle
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var pinnedDate: Date?
  @State private var displayMode: HeatmapDisplayMode = .heatmap

  private var calendar: Calendar { Calendar.current }

  private var orderedWeekdaySymbols: [String] {
    let shift = max(0, (calendar.firstWeekday - 1) % 7)
    return (0..<7).map { StatisticsDashboardView.weekdaySymbols[($0 + shift) % 7] }
  }

  /// 当前全局周期的起止自然日（钳制到今天，避免未来日期参与汇总）。
  private func clampedPeriodRange(through todayStart: Date) -> (start: Date, end: Date) {
    let rawStart = calendar.startOfDay(for: periodStart)
    let rawEnd = calendar.startOfDay(for: periodEnd)
    let start = min(rawStart, todayStart)
    let end = min(max(rawStart, rawEnd), todayStart)
    return (start, max(start, end))
  }

  /// 让可见热力图窗口跟随全局周期/锚定日：以周期结束日所在自然周为右端，保留 26 周窗口。
  private func visibleHeatmapWindow(through endDay: Date, todayStart: Date) -> [HeatmapWeekColumn] {
    let allWeeks = snapshot.heatmapWeeks
    guard !allWeeks.isEmpty else { return [] }
    let target = calendar.startOfDay(for: min(endDay, todayStart))
    var endIndex = 0
    for (idx, week) in allWeeks.enumerated() {
      let weekStart = calendar.startOfDay(for: week.weekStartDate)
      if weekStart <= target {
        endIndex = idx + 1
      } else {
        break
      }
    }
    endIndex = min(max(endIndex, 1), allWeeks.count)
    let startIndex = max(0, endIndex - StatisticsDashboardView.visibleHeatmapWeeks)
    return Array(allWeeks[startIndex..<endIndex])
  }

  var body: some View {
    let todayStart = calendar.startOfDay(for: .now)
    let range = clampedPeriodRange(through: todayStart)
    let visibleWeeks = visibleHeatmapWindow(through: range.end, todayStart: todayStart)
    let summary = snapshot.heatmapPeriodSummary(in: range.start...range.end)
    let includesLiveStudyTime = range.end >= todayStart
    let cardShape = RoundedRectangle(cornerRadius: LearningTheme.cardCornerRadius, style: .continuous)

    return GeometryReader { geo in
      let leftHeight = max(0, geo.size.height - 24)
      let matrixBudget = max(48, leftHeight - 88)
      let ringDiameter = min(136, max(84, geo.size.height - 132))

      HStack(alignment: .top, spacing: 0) {
        VStack(alignment: .leading, spacing: 8) {
          githubHeatmapHeader(weeks: visibleWeeks)
          if displayMode == .heatmap {
            githubContributionMatrix(
              weeks: visibleWeeks,
              periodRange: range,
              availableHeight: matrixBudget
            )
          } else {
            activityLineChart(weeks: visibleWeeks)
          }
          if displayMode == .heatmap {
            githubHeatmapFooter
          }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

        Rectangle()
          .fill(LearningTheme.hairline(for: visualStyle))
          .frame(width: 1)

        StatisticsRingSidebar(
          period: .constant(ringPeriod),
          data: StatisticsRingData(slices: buildActivityRingSlices(summary), diameter: ringDiameter),
          studySeconds: summary.totalStudySeconds,
          periodStart: range.start,
          showsPeriodControl: false,
          periodTitle: periodTitle,
          includesLiveStudyTime: includesLiveStudyTime
        )
        .frame(width: 212, alignment: .topLeading)
      }
      .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
      .clipShape(cardShape)
      .arcGlassCard(cornerRadius: LearningTheme.cardCornerRadius, padding: 0)
    }
    .onChange(of: periodAnchorDate) { _, _ in
      pinnedDate = nil
    }
    .onChange(of: periodTitle) { _, _ in
      pinnedDate = nil
    }
  }

  private func githubHeatmapHeader(weeks: [HeatmapWeekColumn]) -> some View {
    return HStack(alignment: .center, spacing: 8) {
      VStack(alignment: .leading, spacing: 2) {
        Text(NSLocalizedString("Study Activity", comment: ""))
          .font(LearningFont.sectionTitle)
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

      LearningSegmentedControl(
        options: HeatmapDisplayMode.allCases,
        selection: $displayMode,
        title: \.displayName
      )
      .accessibilityLabel(NSLocalizedString("Heatmap View", comment: ""))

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

  private func githubContributionMatrix(
    weeks: [HeatmapWeekColumn],
    periodRange: (start: Date, end: Date),
    availableHeight: CGFloat
  ) -> some View {
    let todayStart = calendar.startOfDay(for: .now)

    return ActivityCalendarLayout(weekCount: weeks.count, maxHeight: availableHeight) {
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
            let dayStart = calendar.startOfDay(for: metric.date)
            let isInPeriod = dayStart >= periodRange.start && dayStart <= periodRange.end
            heatmapTile(metric, isToday: metric.date == todayStart, isInPeriod: isInPeriod)
              .layoutValue(key: ActivityCalendarPosition.self, value: .day(column: column, row: row))
          }
        }
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
  }

  private func heatmapTile(_ metric: HeatmapDayMetric, isToday: Bool, isInPeriod: Bool) -> some View {
    let isPinned = pinnedDate == metric.date
    return HeatmapDayTile(
      metric: metric,
      isToday: isToday,
      isPinned: isPinned,
      isInPeriod: isInPeriod,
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

  // MARK: - 折线视图：可见窗口内每日活动趋势

  private func activityValue(for point: DailyLearningMetric, kind: HeatmapMetricKind) -> Double {
    switch kind {
    case .totalActivity: return Double(point.newWordsCount + point.reviewsCount)
    case .reviews: return Double(point.reviewsCount)
    case .newWords: return Double(point.newWordsCount)
    case .studyMinutes: return point.studyMinutes
    }
  }

  private func activityLineChart(weeks: [HeatmapWeekColumn]) -> some View {
    let points: [DailyLearningMetric] = weeks.flatMap { week in
      week.days.compactMap { day in
        guard let day else { return nil }
        return DailyLearningMetric(
          date: calendar.startOfDay(for: day.date),
          capturesCount: day.capturesCount,
          newWordsCount: day.newWordsCount,
          reviewsCount: day.reviewsCount,
          studyDurationSeconds: day.studyDurationSeconds
        )
      }
    }
    let metricKind = heatmapMetric
    let accent = LearningTheme.primaryAccent(for: visualStyle)
    let maxValue = points.map { activityValue(for: $0, kind: metricKind) }.max() ?? 0
    let upperBound = max(1.0, ceil(maxValue * 1.15))
    let hasData = maxValue > 0

    let dateLabel = NSLocalizedString("Date", comment: "")
    let valueLabel = metricKind.displayName

    return Chart {
      ForEach(points) { point in
        let value = activityValue(for: point, kind: metricKind)
        AreaMark(
          x: .value(dateLabel, point.date),
          y: .value(valueLabel, value)
        )
        .foregroundStyle(
          LinearGradient(
            colors: [accent.opacity(0.22), accent.opacity(0.01)],
            startPoint: .top,
            endPoint: .bottom
          )
        )
        .interpolationMethod(.monotone)

        LineMark(
          x: .value(dateLabel, point.date),
          y: .value(valueLabel, value)
        )
        .foregroundStyle(accent)
        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        .interpolationMethod(.monotone)
      }
    }
    .chartYScale(domain: 0...upperBound)
    .chartPlotStyle { plotArea in
      plotArea.clipped()
    }
    .chartYAxis {
      AxisMarks(position: .trailing, values: .automatic(desiredCount: 4)) { value in
        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
          .foregroundStyle(LearningTheme.hairline(for: visualStyle, elevated: false))
        if let num = value.as(Double.self) {
          AxisValueLabel {
            Text("\(Int(num.rounded()))")
              .font(.caption2.monospacedDigit())
              .foregroundStyle(Color.primary.opacity(0.48))
          }
        }
      }
    }
    .chartXAxis {
      AxisMarks(values: .automatic(desiredCount: 5)) { value in
        if let date = value.as(Date.self) {
          AxisValueLabel {
            Text(StatisticsDashboardView.shortDateFormatter.string(from: date))
              .font(.caption2.monospacedDigit())
              .foregroundStyle(Color.primary.opacity(0.62))
          }
        }
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .overlay {
      if !hasData {
        Text(NSLocalizedString("No study records for this period", comment: ""))
          .font(.caption)
          .foregroundStyle(.tertiary)
          .allowsHitTesting(false)
      }
    }
    .accessibilityLabel(NSLocalizedString("Study Activity", comment: ""))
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
  var isInPeriod: Bool = false
  let onTogglePin: () -> Void
  let onUnpin: () -> Void
  let popoverContent: () -> PopoverContent

  init(
    metric: HeatmapDayMetric,
    isToday: Bool,
    isPinned: Bool,
    isInPeriod: Bool = false,
    onTogglePin: @escaping () -> Void,
    onUnpin: @escaping () -> Void,
    @ViewBuilder popoverContent: @escaping () -> PopoverContent
  ) {
    self.metric = metric
    self.isToday = isToday
    self.isPinned = isPinned
    self.isInPeriod = isInPeriod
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
      : isInPeriod ? StatisticsDashboardView.activityAccent.opacity(0.32)
      : metric.intensityLevel == 0 ? LearningTheme.hairline(for: visualStyle) : .clear
    let borderWidth: CGFloat = isHovered || isPinned || isToday ? 1.3 : (isInPeriod ? 0.9 : 0.5)

    Button(action: onTogglePin) {
      tileShape
        .fill(LearningTheme.heatmapColor(level: metric.intensityLevel, style: visualStyle))
        .overlay {
          tileShape.strokeBorder(borderColor, lineWidth: borderWidth)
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
