import Charts
import Defaults
import SwiftUI

extension StatisticsDashboardView {
  // MARK: - 3. 第 2 行并排：学习趋势（堆叠柱状图） + 来源与词库

  var primaryChartsRow: some View {
    GeometryReader { geo in
      let spacing: CGFloat = 12
      let available = max(0, geo.size.width - spacing)
      let trendWidth = available * 0.52
      let sourceWidth = available - trendWidth

      HStack(alignment: .top, spacing: spacing) {
        fiveDayTrendCard
          .frame(width: trendWidth, alignment: .topLeading)
          .frame(maxHeight: .infinity, alignment: .topLeading)
        sourceInsightsCard
          .frame(width: sourceWidth, alignment: .topLeading)
          .frame(maxHeight: .infinity, alignment: .topLeading)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
  }

  /// 新词：主强调色。
  var trendNewWordsColor: Color {
    LearningTheme.primaryAccent(for: visualStyle)
  }

  /// 复习：柔天蓝。
  var trendReviewsColor: Color {
    LearningTheme.softBlue
  }

  /// 捕获：暖琥珀。
  var trendCapturesColor: Color {
    LearningTheme.amber
  }

  // 兼容既有引用
  var trendDurationColor: Color {
    trendReviewsColor
  }

  var trendWordColor: Color {
    trendNewWordsColor
  }

  var maxTrendDayOffset: Int {
    let todayStart = calendar.startOfDay(for: .now)
    guard let earliest = snapshot.heatmapDays.first?.date else { return 0 }
    let earliestStart = calendar.startOfDay(for: earliest)
    let totalSpan = calendar.dateComponents([.day], from: earliestStart, to: todayStart).day ?? 0
    return max(0, totalSpan - (Self.trendDays - 1))
  }

  /// 根据全局周期（day / week / month）与锚定日推导趋势图可见自然日：
  /// - day：截至锚定日的近 7 天窗口；
  /// - week：锚定日所在自然周的 7 天；
  /// - month：锚定日所在自然月的全部日期。
  func trendVisibleDays() -> [Date] {
    let today = calendar.startOfDay(for: .now)
    let anchor = min(calendar.startOfDay(for: periodAnchorDate), today)
    let rawStart = calendar.startOfDay(for: periodStart)
    let rawEnd = calendar.startOfDay(for: periodEnd)

    let rangeStart: Date
    let rangeEnd: Date
    switch dashboardPeriod {
    case .day:
      let end = anchor
      rangeStart = calendar.date(byAdding: .day, value: -6, to: end) ?? end
      rangeEnd = end
    case .week:
      let start = rawStart
      let weekLastDay = calendar.date(byAdding: .day, value: 6, to: start) ?? start
      rangeStart = start
      rangeEnd = max(start, min(rawEnd, weekLastDay))
    case .month:
      let start = rawStart
      let anchorMonth = calendar.dateInterval(of: .month, for: anchor)
      let monthLastDay = anchorMonth
        .flatMap { calendar.date(byAdding: .day, value: -1, to: $0.end) }
        .map { calendar.startOfDay(for: $0) } ?? start
      rangeStart = start
      rangeEnd = max(start, min(rawEnd, monthLastDay))
    }

    guard rangeStart <= rangeEnd else { return [rangeStart] }
    var days: [Date] = []
    var cursor = rangeStart
    while cursor <= rangeEnd, days.count < 62 {
      days.append(cursor)
      guard let next = calendar.date(byAdding: .day, value: 1, to: cursor) else { break }
      cursor = next
    }
    return days
  }

  /// 为给定自然日窗口构建按天对齐的指标序列（缺失日期补零）。
  func buildTrendSeries(days: [Date]? = nil) -> [DailyLearningMetric] {
    let visibleDays = days ?? trendVisibleDays()
    guard let windowStart = visibleDays.first, let windowEnd = visibleDays.last else { return [] }

    // heatmapDays 已按自然日连续升序覆盖全年：只对窗口做二分定位并建小字典，
    // 避免每次 body 重算都遍历整年数据构建 Dictionary。
    let allDays = snapshot.heatmapDays
    var lo = 0
    var hi = allDays.count
    while lo < hi {
      let mid = (lo + hi) / 2
      if allDays[mid].date < windowStart {
        lo = mid + 1
      } else {
        hi = mid
      }
    }

    var metricByDay: [Date: DailyLearningMetric] = [:]
    metricByDay.reserveCapacity(visibleDays.count)
    var index = lo
    while index < allDays.count {
      let day = allDays[index]
      if day.date > windowEnd { break }
      let key = calendar.startOfDay(for: day.date)
      metricByDay[key] = DailyLearningMetric(
        date: key,
        capturesCount: day.capturesCount,
        newWordsCount: day.newWordsCount,
        reviewsCount: day.reviewsCount,
        studyDurationSeconds: day.studyDurationSeconds
      )
      index += 1
    }

    return visibleDays.map { day in
      let key = calendar.startOfDay(for: day)
      return metricByDay[key] ?? DailyLearningMetric(
        date: key,
        capturesCount: 0,
        newWordsCount: 0,
        reviewsCount: 0,
        studyDurationSeconds: 0
      )
    }
  }

  /// 学习趋势卡片：圆角堆叠柱状图（新词 / 复习 / 捕获），跟随全局周期与锚定日。
  var fiveDayTrendCard: some View {
    let visibleDays = trendVisibleDays()
    let series = buildTrendSeries(days: visibleDays)
    let hasData = series.contains {
      ($0.newWordsCount + $0.reviewsCount + $0.capturesCount) > 0 || $0.studyDurationSeconds > 0
    }
    let defaultFocusDate: Date? = visibleDays.contains {
      calendar.isDate($0, inSameDayAs: displayedMetricsDate)
    } ? displayedMetricsDate : nil

    let titleText: String = {
      guard let first = visibleDays.first, let last = visibleDays.last else {
        return NSLocalizedString("Study Activity", comment: "")
      }
      return String(
        format: NSLocalizedString("Study Trend · %@–%@", comment: ""),
        String(describing: Self.shortDateFormatter.string(from: first)),
        String(describing: Self.shortDateFormatter.string(from: last))
      )
    }()

    return elevatedCard(padding: 12) {
      GeometryReader { geo in
        let headerReserve: CGFloat = 40
        let plotHeight = max(72, geo.size.height - headerReserve)
        VStack(alignment: .leading, spacing: 6) {
          HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
              Text(titleText)
                .font(LearningFont.sectionTitle)
                .foregroundStyle(LearningTheme.primaryText(for: visualStyle))
                .lineLimit(1)

              HStack(spacing: 10) {
                trendLegendPill(label: NSLocalizedString("New Words", comment: ""), color: trendNewWordsColor)
                trendLegendPill(label: NSLocalizedString("Review", comment: ""), color: trendReviewsColor)
                trendLegendPill(label: NSLocalizedString("Capture", comment: ""), color: trendCapturesColor)
              }
            }
            .frame(height: headerReserve - 6, alignment: .topLeading)

            Spacer(minLength: 4)
          }

          TrendChartPlot(
            items: series,
            visibleDays: visibleDays,
            hasData: hasData,
            defaultFocusDate: defaultFocusDate,
            pinnedTrendDate: pinnedTrendDate,
            selectionResetToken: trendSelectionResetToken,
            plotHeight: plotHeight,
            onSelectDate: { date, pin in
              selectStatisticsDate(date, pinInTrend: pin)
            },
            onUnpin: {
              pinnedTrendDate = nil
            }
          )
          .frame(height: plotHeight)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      }
    }
  }

  func trendLegendPill(label: String, color: Color) -> some View {
    HStack(spacing: 5) {
      RoundedRectangle(cornerRadius: 3, style: .continuous)
        .fill(color)
        .frame(width: 9, height: 9)
      Text(label)
        .font(.caption.weight(.medium))
        .foregroundStyle(.primary.opacity(0.82))
    }
    .fixedSize()
  }

  /// 来源应用（真实 macOS 图标 + 渐变进度条）与词库标签（默认显示当日，支持按天切换）
}

/// 独立隔离堆叠柱状图 hover 状态，避免鼠标移动触发整个统计看板重算。
private struct TrendChartPlot: View {
  let items: [DailyLearningMetric]
  let visibleDays: [Date]
  let hasData: Bool
  let defaultFocusDate: Date?
  let pinnedTrendDate: Date?
  let selectionResetToken: Int
  let plotHeight: CGFloat
  let onSelectDate: (Date, Bool) -> Void
  let onUnpin: () -> Void

  @Environment(\.learningVisualStyle) var visualStyle
  @Environment(\.accessibilityReduceMotion) var reduceMotion
  @State private var hoveredDate: Date?

  private var calendar: Calendar { Calendar.current }

  private var newWordsColor: Color {
    LearningTheme.primaryAccent(for: visualStyle)
  }

  private var reviewsColor: Color {
    LearningTheme.softBlue
  }

  private var capturesColor: Color {
    LearningTheme.amber
  }

  private var surfaceFill: Color {
    LearningTheme.surfaceFill(for: visualStyle)
  }

  private var activeTrendDate: Date? {
    hoveredDate ?? defaultFocusDate
  }

  private var focusedItem: DailyLearningMetric? {
    guard let selected = activeTrendDate else { return nil }
    return items.first { calendar.isDate($0.date, inSameDayAs: selected) }
  }

  private var axisDates: [Date] {
    let count = visibleDays.count
    if count <= 8 { return visibleDays }
    let step = count <= 14 ? 2 : 5
    return visibleDays.enumerated().compactMap { index, day in
      index % step == 0 ? day : nil
    }
  }

  private func formatAxisCount(_ value: Double) -> String {
    "\(Int(value.rounded()))"
  }

  var body: some View {
    let focused = focusedItem
    let isFocusedPinned = pinnedTrendDate.map { pinned in
      focused.map { calendar.isDate($0.date, inSameDayAs: pinned) } == true
    } == true

    let maxTotal = items.map {
      Double($0.newWordsCount + $0.reviewsCount + $0.capturesCount)
    }.max() ?? 0
    let upperBound = max(5.0, ceil(maxTotal * 1.2))

    let dayCount = max(1, visibleDays.count)
    let barWidth: CGFloat = dayCount <= 7 ? 20 : (dayCount <= 14 ? 12 : 7)
    let highlightHalfDay: TimeInterval = 0.44 * 86_400

    let domainStart = (visibleDays.first ?? .now).addingTimeInterval(-12 * 3_600)
    let domainEnd = (visibleDays.last ?? .now).addingTimeInterval(12 * 3_600)
    let activeDayStart = focused.map { calendar.startOfDay(for: $0.date) }

    // 本地化标签在 body 顶部只解析一次，避免在每个 Mark 与每次 hover 重算时重复查表。
    let dateLabel = NSLocalizedString("Date", comment: "")
    let countLabel = NSLocalizedString("Word Count", comment: "")
    let seriesLabel = NSLocalizedString("Metrics", comment: "")
    let newWordsLabel = NSLocalizedString("New Words", comment: "")
    let reviewsLabel = NSLocalizedString("Review", comment: "")
    let capturesLabel = NSLocalizedString("Capture", comment: "")

    return Chart {
      if let activeDayStart {
        RectangleMark(
          xStart: .value(dateLabel, activeDayStart.addingTimeInterval(-highlightHalfDay)),
          xEnd: .value(dateLabel, activeDayStart.addingTimeInterval(highlightHalfDay)),
          yStart: .value(countLabel, 0.0),
          yEnd: .value(countLabel, upperBound)
        )
        .foregroundStyle(newWordsColor.opacity(0.09))
        .cornerRadius(6, style: .continuous)
      }

      ForEach(items) { item in
        BarMark(
          x: .value(dateLabel, item.date),
          y: .value(countLabel, Double(item.newWordsCount)),
          width: .fixed(barWidth)
        )
        .foregroundStyle(by: .value(seriesLabel, newWordsLabel))
        .cornerRadius(3, style: .continuous)

        BarMark(
          x: .value(dateLabel, item.date),
          y: .value(countLabel, Double(item.reviewsCount)),
          width: .fixed(barWidth)
        )
        .foregroundStyle(by: .value(seriesLabel, reviewsLabel))
        .cornerRadius(3, style: .continuous)

        BarMark(
          x: .value(dateLabel, item.date),
          y: .value(countLabel, Double(item.capturesCount)),
          width: .fixed(barWidth)
        )
        .foregroundStyle(by: .value(seriesLabel, capturesLabel))
        .cornerRadius(3, style: .continuous)
      }
    }
    .chartLegend(.hidden)
    .chartForegroundStyleScale([
      newWordsLabel: newWordsColor,
      reviewsLabel: reviewsColor,
      capturesLabel: capturesColor
    ])
    .chartYScale(domain: 0...upperBound)
    .chartXScale(domain: domainStart...domainEnd)
    .chartPlotStyle { plotArea in
      plotArea.clipped()
    }
    .chartOverlay { proxy in
      GeometryReader { geo in
        Rectangle()
          .fill(.clear)
          .contentShape(Rectangle())
          .onContinuousHover { phase in
            switch phase {
            case .active(let location):
              guard let plotFrame = proxy.plotFrame else { return }
              let plotRect = geo[plotFrame]
              let xInPlot = location.x - plotRect.origin.x
              guard xInPlot >= 0, xInPlot <= plotRect.width,
                    let date: Date = proxy.value(atX: xInPlot),
                    let nearest = items.min(by: { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }) else {
                return
              }
              // hover 直接切换聚焦日期：不进入 Chart 动画事务，避免鼠标移动触发整图 reflow。
              if hoveredDate != nearest.date {
                hoveredDate = nearest.date
              }
            case .ended:
              if hoveredDate != nil {
                hoveredDate = nil
              }
            }
          }
          .gesture(
            SpatialTapGesture()
              .onEnded { value in
                guard let plotFrame = proxy.plotFrame else { return }
                let plotRect = geo[plotFrame]
                let xInPlot = min(max(0, value.location.x - plotRect.origin.x), plotRect.width)
                guard let date: Date = proxy.value(atX: xInPlot),
                      let nearest = items.min(by: { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }) else {
                  return
                }
                let isUnpinning = pinnedTrendDate.map { calendar.isDate($0, inSameDayAs: nearest.date) } == true
                withAnimation(LearningMotion.resolve(LearningMotion.selection, reduceMotion: reduceMotion)) {
                  onSelectDate(nearest.date, !isUnpinning)
                }
              }
          )
      }
    }
    .chartYAxis {
      AxisMarks(position: .trailing, values: .automatic(desiredCount: 4)) { value in
        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
          .foregroundStyle(LearningTheme.hairline(for: visualStyle, elevated: false))
        if let num = value.as(Double.self) {
          AxisValueLabel {
            Text(formatAxisCount(num))
              .font(.caption2.monospacedDigit())
              .foregroundStyle(Color.primary.opacity(0.48))
          }
        }
      }
    }
    .chartXAxis {
      AxisMarks(values: axisDates) { value in
        if let date = value.as(Date.self) {
          let isActiveDate = focused.map { calendar.isDate($0.date, inSameDayAs: date) } == true
          AxisValueLabel {
            Text(StatisticsDashboardView.shortDateFormatter.string(from: date))
              .font(.caption2.weight(isActiveDate ? .semibold : .regular).monospacedDigit())
              .foregroundStyle(isActiveDate ? Color.primary : Color.primary.opacity(0.62))
          }
        }
      }
    }
    // 仅周期/窗口变化驱动图表几何动画；hover / 置顶仅更新高亮列与浮层，不触发整图 reflow。
    .animation(
      LearningMotion.resolve(LearningMotion.reflow, reduceMotion: reduceMotion),
      value: visibleDays
    )
    .frame(height: plotHeight)
    .overlay {
      if !hasData {
        Text(NSLocalizedString("No study records for this period", comment: ""))
          .font(.caption)
          .foregroundStyle(.tertiary)
          .allowsHitTesting(false)
          .transition(.opacity)
      }
    }
    .overlay(alignment: .topLeading) {
      ZStack(alignment: .topLeading) {
        if let item = focused {
          let breakdown = String(
            format: NSLocalizedString("%@ new, %@ reviews, %@ captures", comment: ""),
            String(describing: item.newWordsCount),
            String(describing: item.reviewsCount),
            String(describing: item.capturesCount)
          )
          HStack(spacing: 5) {
            if isFocusedPinned {
              Image(systemName: "pin.fill")
                .font(LearningFont.pt8p5Semibold)
                .foregroundStyle(newWordsColor)
                .transition(LearningMotion.scaleFadeTransition(reduceMotion: reduceMotion))
            }
            Text(
              String(
                format: NSLocalizedString("%@ · %@ · %@", comment: ""),
                String(describing: StatisticsDashboardView.shortDateFormatter.string(from: item.date)),
                String(describing: breakdown),
                String(describing: StatisticsDashboardView.formatDurationText(seconds: item.studyDurationSeconds))
              )
            )
              .font(.caption.weight(.medium).monospacedDigit())
              .foregroundStyle(LearningTheme.primaryText(for: visualStyle))
          }
          .padding(.horizontal, 9)
          .padding(.vertical, 3.5)
          .background(surfaceFill.opacity(0.95), in: Capsule())
          .overlay(
            Capsule()
              .strokeBorder(
                isFocusedPinned
                  ? newWordsColor.opacity(0.45)
                  : LearningTheme.hairline(for: visualStyle, elevated: true),
                lineWidth: isFocusedPinned ? 1 : 0.75
              )
          )
          .onTapGesture {
            guard isFocusedPinned else { return }
            withAnimation(LearningMotion.resolve(LearningMotion.selection, reduceMotion: reduceMotion)) {
              onUnpin()
            }
          }
          .transition(LearningMotion.scaleFadeTransition(scale: 0.94, anchor: .topLeading, reduceMotion: reduceMotion))
        }
      }
    }
    .onChange(of: selectionResetToken) { _, _ in
      hoveredDate = nil
    }
  }
}
