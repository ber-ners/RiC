import Charts
import Defaults
import SwiftUI

extension StatisticsDashboardView {
  // MARK: - 3. 第 2 行并排：近 5 天单词与时间折线图 + 来源与词库

  var primaryChartsRow: some View {
    ViewThatFits(in: .horizontal) {
      HStack(alignment: .top, spacing: 14) {
        fiveDayTrendCard
          .frame(minWidth: 340, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        sourceInsightsCard
          .frame(minWidth: 320, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      }
      .fixedSize(horizontal: false, vertical: true)

      VStack(spacing: 14) {
        fiveDayTrendCard
        sourceInsightsCard
      }
    }
  }

  var trendDurationColor: Color {
    LearningTheme.slate
  }

  var trendWordColor: Color {
    LearningTheme.primaryAccent(for: visualStyle)
  }

  var maxTrendDayOffset: Int {
    let todayStart = calendar.startOfDay(for: .now)
    guard let earliest = snapshot.heatmapDays.first?.date else { return 0 }
    let earliestStart = calendar.startOfDay(for: earliest)
    let totalSpan = calendar.dateComponents([.day], from: earliestStart, to: todayStart).day ?? 0
    return max(0, totalSpan - (Self.trendDays - 1))
  }

  func buildTrendSeries(offset: Int) -> (visible: [DailyLearningMetric], padded: [DailyLearningMetric]) {
    let todayStart = calendar.startOfDay(for: .now)
    let clampedOffset = min(max(0, offset), maxTrendDayOffset)
    let endDay = calendar.date(byAdding: .day, value: -clampedOffset, to: todayStart) ?? todayStart
    let startDay = calendar.date(byAdding: .day, value: -(Self.trendDays - 1), to: endDay) ?? endDay
    let windowStart = calendar.date(byAdding: .day, value: -1, to: startDay) ?? startDay
    let windowEnd = min(todayStart, calendar.date(byAdding: .day, value: 1, to: endDay) ?? endDay)

    // heatmapDays 已按自然日连续升序覆盖全年：只对 7 天窗口做二分定位并建小字典，
    // 避免每次 body 重算都遍历整年数据构建 Dictionary。
    let days = snapshot.heatmapDays
    var lo = 0
    var hi = days.count
    while lo < hi {
      let mid = (lo + hi) / 2
      if days[mid].date < windowStart {
        lo = mid + 1
      } else {
        hi = mid
      }
    }

    var metricByDay: [Date: DailyLearningMetric] = [:]
    metricByDay.reserveCapacity(Self.trendDays + 2)
    var index = lo
    while index < days.count {
      let day = days[index]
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

    func metric(for day: Date) -> DailyLearningMetric {
      let key = calendar.startOfDay(for: day)
      return metricByDay[key] ?? DailyLearningMetric(
        date: key,
        capturesCount: 0,
        newWordsCount: 0,
        reviewsCount: 0,
        studyDurationSeconds: 0
      )
    }

    let visible: [DailyLearningMetric] = (0..<Self.trendDays).compactMap { idx in
      calendar.date(byAdding: .day, value: idx, to: startDay).map(metric(for:))
    }

    // 前后各多取 1 天用于平滑平移时边缘曲线自然滑入/滑出
    let padded: [DailyLearningMetric] = (-1...Self.trendDays).compactMap { idx in
      guard let day = calendar.date(byAdding: .day, value: idx, to: startDay), day <= todayStart else {
        return nil
      }
      return metric(for: day)
    }

    return (visible, padded)
  }

  func panTrend(by delta: Int) {
    let current = min(trendDayOffset, maxTrendDayOffset)
    let next = min(max(0, current + delta), maxTrendDayOffset)
    guard next != current,
          let target = calendar.date(byAdding: .day, value: current - next, to: displayedMetricsDate) else {
      return
    }
    // 图表平移动画由 TrendChartPlot 内部的 .animation(value: clampedOffset) 单独承担，
    // 不再用整页 reflow 事务包裹，避免带动统计指标条与来源面板重排。
    trendDayOffset = next
    selectStatisticsDate(target)
  }

  /// 近 5 天单词数与学习时长合并折线图（Apple 原生低饱和渐变面积曲线 + 按天平滑平移）
  var fiveDayTrendCard: some View {
    let clampedOffset = min(max(0, trendDayOffset), maxTrendDayOffset)
    let series = buildTrendSeries(offset: clampedOffset)
    let visibleTrend = series.visible
    let paddedTrend = series.padded
    let visibleDays = visibleTrend.map(\.date)

    let hasData = visibleTrend.contains { ($0.newWordsCount + $0.reviewsCount) > 0 || $0.studyDurationSeconds > 0 }
    let maxVal = visibleTrend.map {
      max(Double($0.newWordsCount + $0.reviewsCount), $0.studyMinutes)
    }.max() ?? 0
    let upperBound = max(5.0, ceil(maxVal * 1.25))

    let domainStart = (visibleDays.first ?? .now).addingTimeInterval(-10 * 3600)
    let domainEnd = (visibleDays.last ?? .now).addingTimeInterval(10 * 3600)

    let defaultFocusDate: Date? = metricsDate.map { _ in displayedMetricsDate }

    let canPanEarlier = clampedOffset < maxTrendDayOffset
    let canPanLater = clampedOffset > 0
    let titleText: String = {
      if clampedOffset == 0 {
        return NSLocalizedString("5-Day Study Trend", comment: "")
      }
      if let first = visibleDays.first, let last = visibleDays.last {
        return String(format: NSLocalizedString("Study Trend · %@–%@", comment: ""), String(describing: Self.shortDateFormatter.string(from: first)), String(describing: Self.shortDateFormatter.string(from: last)))
      }
      return NSLocalizedString("5-Day Study Trend", comment: "")
    }()

    return elevatedCard(padding: 16) {
      VStack(alignment: .leading, spacing: 12) {
        HStack(alignment: .top, spacing: 8) {
          VStack(alignment: .leading, spacing: 4) {
            Text(titleText)
              .font(.headline)
              .foregroundStyle(LearningTheme.primaryText(for: visualStyle))
              .lineLimit(1)

            HStack(spacing: 12) {
              trendLegendPill(label: NSLocalizedString("Duration (min)", comment: ""), color: trendDurationColor)
              trendLegendPill(label: NSLocalizedString("Word Count", comment: ""), color: trendWordColor)
            }
          }

          Spacer(minLength: 4)

          HStack(spacing: 4) {
            Button {
              panTrend(by: 1)
            } label: {
              Image(systemName: "chevron.left")
                .font(LearningFont.pt10Semibold)
                .frame(width: 22, height: 22)
                .background(
                  LearningTheme.controlSurfaceFill(for: visualStyle),
                  in: RoundedRectangle(cornerRadius: LearningTheme.smallCornerRadius, style: .continuous)
                )
            }
            .buttonStyle(MarginPressButtonStyle(scale: 0.94))
            .foregroundStyle(canPanEarlier ? .secondary : .quaternary)
            .disabled(!canPanEarlier)
            .accessibilityLabel(NSLocalizedString("Move One Day Back", comment: ""))

            if clampedOffset > 0 {
              Button {
                selectStatisticsDate(.now)
              } label: {
                Text("Today")
                  .font(.caption2.weight(.semibold))
                  .foregroundStyle(trendWordColor)
                  .padding(.horizontal, 7)
                  .frame(height: 22)
                  .background(trendWordColor.opacity(0.10), in: Capsule())
                  .overlay(
                    Capsule()
                      .strokeBorder(trendWordColor.opacity(0.26), lineWidth: LearningTheme.thinBorderWidth)
                  )
              }
              .buttonStyle(.plain)
              .transition(.opacity.combined(with: .scale(scale: 0.92)))
            }

            Button {
              panTrend(by: -1)
            } label: {
              Image(systemName: "chevron.right")
                .font(LearningFont.pt10Semibold)
                .frame(width: 22, height: 22)
                .background(
                  LearningTheme.controlSurfaceFill(for: visualStyle),
                  in: RoundedRectangle(cornerRadius: LearningTheme.smallCornerRadius, style: .continuous)
                )
            }
            .buttonStyle(MarginPressButtonStyle(scale: 0.94))
            .foregroundStyle(canPanLater ? .secondary : .quaternary)
            .disabled(!canPanLater)
            .accessibilityLabel(NSLocalizedString("Move One Day Forward", comment: ""))
          }
        }

        TrendChartPlot(
          visibleTrend: visibleTrend,
          paddedTrend: paddedTrend,
          visibleDays: visibleDays,
          upperBound: upperBound,
          domainStart: domainStart,
          domainEnd: domainEnd,
          hasData: hasData,
          clampedOffset: clampedOffset,
          defaultFocusDate: defaultFocusDate,
          pinnedTrendDate: pinnedTrendDate,
          selectionResetToken: trendSelectionResetToken,
          onSelectDate: { date, pin in
            selectStatisticsDate(date, pinInTrend: pin)
          },
          onUnpin: {
            pinnedTrendDate = nil
          }
        )
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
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

/// 独立隔离折线图 hover 状态，避免鼠标移动触发整个统计看板重算。
private struct TrendChartPlot: View {
  let visibleTrend: [DailyLearningMetric]
  let paddedTrend: [DailyLearningMetric]
  let visibleDays: [Date]
  let upperBound: Double
  let domainStart: Date
  let domainEnd: Date
  let hasData: Bool
  let clampedOffset: Int
  let defaultFocusDate: Date?
  let pinnedTrendDate: Date?
  let selectionResetToken: Int
  let onSelectDate: (Date, Bool) -> Void
  let onUnpin: () -> Void

  @Environment(\.learningVisualStyle) var visualStyle
  @Environment(\.accessibilityReduceMotion) var reduceMotion
  @State private var hoveredDate: Date?

  private var calendar: Calendar { Calendar.current }

  private var trendDurationColor: Color {
    LearningTheme.slate
  }

  private var trendWordColor: Color {
    LearningTheme.primaryAccent(for: visualStyle)
  }

  private var elevatedCardBackground: Color {
    LearningTheme.glassCardFill(for: visualStyle)
  }

  private var activeTrendDate: Date? {
    hoveredDate ?? defaultFocusDate
  }

  var body: some View {
    let focusedItem: DailyLearningMetric? = {
      guard let selected = activeTrendDate else { return nil }
      return visibleTrend.first { calendar.isDate($0.date, inSameDayAs: selected) }
    }()
    let isFocusedPinned = pinnedTrendDate.map { pinned in
      focusedItem.map { calendar.isDate($0.date, inSameDayAs: pinned) } == true
    } == true

    let peakDurationItem: DailyLearningMetric? = visibleTrend
      .filter { $0.studyMinutes > 0 }
      .max(by: { $0.studyMinutes < $1.studyMinutes })

    let peakWordItem: DailyLearningMetric? = visibleTrend
      .filter { ($0.newWordsCount + $0.reviewsCount) > 0 }
      .max(by: { ($0.newWordsCount + $0.reviewsCount) < ($1.newWordsCount + $1.reviewsCount) })

    let highlightedDurationItem = focusedItem ?? peakDurationItem
    let highlightedWordItem = focusedItem ?? peakWordItem
    let guideDate = focusedItem?.date ?? peakDurationItem?.date ?? peakWordItem?.date

    // 本地化标签在 body 顶部只解析一次，避免在每个 Mark 与每次 hover 重算时重复查表。
    let dateLabel = NSLocalizedString("Date", comment: "")
    let durationLabel = NSLocalizedString("Duration", comment: "")
    let wordCountLabel = NSLocalizedString("Word Count", comment: "")
    let durationSeriesLabel = NSLocalizedString("Duration (min)", comment: "")
    let metricsLabel = NSLocalizedString("Metrics", comment: "")
    let referenceLineLabel = NSLocalizedString("Reference Line", comment: "")

    return Chart {
      if let guideDate {
        RuleMark(x: .value(referenceLineLabel, guideDate))
          .foregroundStyle(Color.primary.opacity(focusedItem == nil ? 0.06 : 0.18))
          .lineStyle(StrokeStyle(lineWidth: 1))
      }

      ForEach(paddedTrend) { item in
        let words = Double(item.newWordsCount + item.reviewsCount)
        let minutes = item.studyMinutes

        AreaMark(
          x: .value(dateLabel, item.date),
          y: .value(durationLabel, minutes),
          series: .value(metricsLabel, durationSeriesLabel),
          stacking: .unstacked
        )
        .foregroundStyle(
          LinearGradient(
            colors: [
              trendDurationColor.opacity(LearningTheme.prefersLightBackdropText(for: visualStyle) ? 0.20 : 0.26),
              trendDurationColor.opacity(0.01)
            ],
            startPoint: .top,
            endPoint: .bottom
          )
        )
        .interpolationMethod(.monotone)

        AreaMark(
          x: .value(dateLabel, item.date),
          y: .value(wordCountLabel, words),
          series: .value(metricsLabel, wordCountLabel),
          stacking: .unstacked
        )
        .foregroundStyle(
          LinearGradient(
            colors: [
              trendWordColor.opacity(LearningTheme.prefersLightBackdropText(for: visualStyle) ? 0.17 : 0.24),
              trendWordColor.opacity(0.01)
            ],
            startPoint: .top,
            endPoint: .bottom
          )
        )
        .interpolationMethod(.monotone)

        LineMark(
          x: .value(dateLabel, item.date),
          y: .value(durationLabel, minutes),
          series: .value(metricsLabel, durationSeriesLabel)
        )
        .foregroundStyle(trendDurationColor)
        .lineStyle(StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
        .interpolationMethod(.monotone)

        LineMark(
          x: .value(dateLabel, item.date),
          y: .value(wordCountLabel, words),
          series: .value(metricsLabel, wordCountLabel)
        )
        .foregroundStyle(trendWordColor)
        .lineStyle(StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
        .interpolationMethod(.monotone)
      }

      if let target = highlightedDurationItem,
         (focusedItem != nil || target.studyMinutes > 0) {
        let minutes = target.studyMinutes
        PointMark(
          x: .value(dateLabel, target.date),
          y: .value(durationLabel, minutes)
        )
        .symbol {
          trendNodeMarker(color: trendDurationColor, isFocused: focusedItem != nil)
        }
        .annotation(position: .top, spacing: 5) {
          Text(formatTrendMinuteLabel(minutes))
            .font(.caption.weight(.semibold).monospacedDigit())
            .foregroundStyle(LearningTheme.primaryText(for: visualStyle))
        }
      }

      if let target = highlightedWordItem {
        let words = Double(target.newWordsCount + target.reviewsCount)
        if focusedItem != nil || words > 0 {
          let overlapsDuration =
            highlightedDurationItem.map {
              calendar.isDate($0.date, inSameDayAs: target.date) &&
              abs($0.studyMinutes - words) < upperBound * 0.14
            } == true
          PointMark(
            x: .value(dateLabel, target.date),
            y: .value(wordCountLabel, words)
          )
          .symbol {
            trendNodeMarker(color: trendWordColor, isFocused: focusedItem != nil)
          }
          .annotation(position: overlapsDuration ? .bottom : .top, spacing: 5) {
            Text("\(Int(words))")
              .font(.caption.weight(.semibold).monospacedDigit())
              .foregroundStyle(LearningTheme.primaryText(for: visualStyle))
          }
        }
      }
    }
    .chartLegend(.hidden)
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
                    let nearest = visibleTrend.min(by: { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }) else {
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
                      let nearest = visibleTrend.min(by: { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }) else {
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
            Text("\(Int(num.rounded()))")
              .font(.caption2.monospacedDigit())
              .foregroundStyle(Color.primary.opacity(0.48))
          }
        }
      }
    }
    .chartXAxis {
      AxisMarks(values: visibleDays) { value in
        if let date = value.as(Date.self) {
          let isActiveDate = focusedItem.map { calendar.isDate($0.date, inSameDayAs: date) } == true
          AxisValueLabel(centered: false, anchor: .top, verticalSpacing: 6) {
            Text(StatisticsDashboardView.shortDateFormatter.string(from: date))
              .font(.caption2.weight(isActiveDate ? .semibold : .regular).monospacedDigit())
              .foregroundStyle(isActiveDate ? Color.primary : Color.primary.opacity(0.62))
          }
        }
      }
    }
    // 仅平移（offset）驱动图表几何动画；hover / 置顶仅更新标记与浮层，不再触发整图 reflow。
    .animation(
      LearningMotion.resolve(LearningMotion.reflow, reduceMotion: reduceMotion),
      value: clampedOffset
    )
    .frame(height: 196)
    .overlay {
      if !hasData {
        Text(clampedOffset == 0
          ? NSLocalizedString("No study records in the last 5 days", comment: "")
          : NSLocalizedString("No study records for this period", comment: ""))
          .font(.caption)
          .foregroundStyle(.tertiary)
          .allowsHitTesting(false)
          .transition(.opacity)
      }
    }
    .overlay(alignment: .topLeading) {
      ZStack(alignment: .topLeading) {
        if let item = focusedItem {
          let wordCount = item.newWordsCount + item.reviewsCount
          HStack(spacing: 5) {
            if isFocusedPinned {
              Image(systemName: "pin.fill")
                .font(LearningFont.pt8p5Semibold)
                .foregroundStyle(trendWordColor)
                .transition(.scale.combined(with: .opacity))
            }
            Text(String(format: NSLocalizedString("%@ · %@ words · %@", comment: ""), String(describing: StatisticsDashboardView.shortDateFormatter.string(from: item.date)), String(describing: wordCount), String(describing: StatisticsDashboardView.formatDurationText(seconds: item.studyDurationSeconds))))
              .font(.caption.weight(.medium).monospacedDigit())
              .foregroundStyle(LearningTheme.primaryText(for: visualStyle))
          }
          .padding(.horizontal, 9)
          .padding(.vertical, 3.5)
          .background(elevatedCardBackground.opacity(0.95), in: Capsule())
          .overlay(
            Capsule()
              .strokeBorder(
                isFocusedPinned
                  ? trendWordColor.opacity(0.45)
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
          .transition(.opacity.combined(with: .scale(scale: 0.94, anchor: .topLeading)))
        }
      }
    }
    .onChange(of: selectionResetToken) { _, _ in
      hoveredDate = nil
    }
  }

  private func trendNodeMarker(color: Color, isFocused: Bool) -> some View {
    ZStack {
      Circle()
        .fill(color.opacity(isFocused ? 0.22 : 0))
        .frame(width: isFocused ? 16 : 8, height: isFocused ? 16 : 8)
      Circle()
        .fill(color)
        .frame(width: isFocused ? 9 : 8, height: isFocused ? 9 : 8)
        .overlay(
          Circle()
            .strokeBorder(elevatedCardBackground, lineWidth: 2)
        )
    }
    .animation(
      LearningMotion.resolve(LearningMotion.hover, reduceMotion: reduceMotion),
      value: isFocused
    )
  }

  private func formatTrendMinuteLabel(_ minutes: Double) -> String {
    if minutes < 1 && minutes > 0 {
      return String(format: "%.1f", minutes)
    }
    return "\(Int(minutes.rounded()))"
  }
}
