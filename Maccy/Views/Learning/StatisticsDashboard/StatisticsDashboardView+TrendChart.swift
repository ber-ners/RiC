import Charts
import Defaults
import SwiftUI

/// 合并图表平移 / 聚焦 / 置顶状态为单一动画签名，避免多个 .animation(value:) 互相覆盖。
private struct TrendFocusSignature: Hashable {
  let offset: Int
  let focusedDate: Date?
  let pinned: Bool
}

private struct TrendMarkerSignature: Hashable {
  let focused: Bool
  let pulse: Bool
}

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
    guard let earliest = snapshot.heatmapDays.map(\.date).min() else { return 0 }
    let earliestStart = calendar.startOfDay(for: earliest)
    let totalSpan = calendar.dateComponents([.day], from: earliestStart, to: todayStart).day ?? 0
    return max(0, totalSpan - (Self.trendDays - 1))
  }

  func buildTrendSeries(offset: Int) -> (visible: [DailyLearningMetric], padded: [DailyLearningMetric]) {
    let todayStart = calendar.startOfDay(for: .now)
    let clampedOffset = min(max(0, offset), maxTrendDayOffset)
    let endDay = calendar.date(byAdding: .day, value: -clampedOffset, to: todayStart) ?? todayStart
    let startDay = calendar.date(byAdding: .day, value: -(Self.trendDays - 1), to: endDay) ?? endDay

    var metricByDay: [Date: DailyLearningMetric] = [:]
    for day in snapshot.heatmapDays {
      let key = calendar.startOfDay(for: day.date)
      metricByDay[key] = DailyLearningMetric(
        date: key,
        capturesCount: day.capturesCount,
        newWordsCount: day.newWordsCount,
        reviewsCount: day.reviewsCount,
        studyDurationSeconds: day.studyDurationSeconds
      )
    }
    for item in snapshot.dailyTrend {
      let key = calendar.startOfDay(for: item.date)
      metricByDay[key] = DailyLearningMetric(
        date: key,
        capturesCount: item.capturesCount,
        newWordsCount: item.newWordsCount,
        reviewsCount: item.reviewsCount,
        studyDurationSeconds: item.studyDurationSeconds,
        cumulativeVocabulary: item.cumulativeVocabulary,
        cumulativeMastered: item.cumulativeMastered
      )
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
    withAnimation(LearningMotion.resolve(LearningMotion.reflow, reduceMotion: reduceMotion)) {
      trendDayOffset = next
      selectStatisticsDate(target)
    }
  }

  func triggerTrendClickPulse() {
    trendPulseTask?.cancel()
    guard !reduceMotion else {
      trendClickPulse = false
      return
    }
    withAnimation(LearningMotion.resolve(LearningMotion.hover, reduceMotion: reduceMotion)) {
      trendClickPulse = true
    }
    trendPulseTask = Task { @MainActor in
      try? await Task.sleep(for: .milliseconds(200))
      guard !Task.isCancelled else { return }
      withAnimation(LearningMotion.resolve(LearningMotion.hover, reduceMotion: reduceMotion)) {
        trendClickPulse = false
      }
    }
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

    let activeTrendDate = selectedTrendDate ?? metricsDate.map { _ in displayedMetricsDate }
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

    let canPanEarlier = clampedOffset < maxTrendDayOffset
    let canPanLater = clampedOffset > 0
    let titleText: String = {
      if clampedOffset == 0 {
        return NSLocalizedString("5-Day Study Trend", comment: "")
      }
      if let first = visibleDays.first, let last = visibleDays.last {
        return String(format: "Study Trend · %@–%@", String(describing: Self.shortDateFormatter.string(from: first)), String(describing: Self.shortDateFormatter.string(from: last)))
      }
      return NSLocalizedString("5-Day Study Trend", comment: "")
    }()

    return elevatedCard(padding: 16) {
      VStack(alignment: .leading, spacing: 12) {
        HStack(alignment: .top, spacing: 8) {
          VStack(alignment: .leading, spacing: 4) {
            Text(titleText)
              .font(.headline)
              .foregroundStyle(.primary)
              .lineLimit(1)
              .contentTransition(.numericText())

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
                .font(.system(size: 10, weight: .semibold))
                .frame(width: 22, height: 22)
                .background(
                  LearningTheme.controlSurfaceFill(for: visualStyle),
                  in: RoundedRectangle(cornerRadius: LearningTheme.smallCornerRadius, style: .continuous)
                )
            }
            .buttonStyle(MarginPressButtonStyle(scale: 0.94))
            .foregroundStyle(canPanEarlier ? .secondary : .quaternary)
            .disabled(!canPanEarlier)
            .accessibilityLabel("Move One Day Back")

            if clampedOffset > 0 {
              Button {
                withAnimation(LearningMotion.resolve(LearningMotion.reflow, reduceMotion: reduceMotion)) {
                  selectStatisticsDate(.now)
                }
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
                .font(.system(size: 10, weight: .semibold))
                .frame(width: 22, height: 22)
                .background(
                  LearningTheme.controlSurfaceFill(for: visualStyle),
                  in: RoundedRectangle(cornerRadius: LearningTheme.smallCornerRadius, style: .continuous)
                )
            }
            .buttonStyle(MarginPressButtonStyle(scale: 0.94))
            .foregroundStyle(canPanLater ? .secondary : .quaternary)
            .disabled(!canPanLater)
            .accessibilityLabel("Move One Day Forward")
          }
        }

        Chart {
          if let guideDate {
            RuleMark(x: .value(NSLocalizedString("Reference Line", comment: ""), guideDate))
              .foregroundStyle(Color.primary.opacity(focusedItem == nil ? 0.06 : 0.18))
              .lineStyle(StrokeStyle(lineWidth: 1))
          }

          ForEach(paddedTrend) { item in
            let words = Double(item.newWordsCount + item.reviewsCount)
            let minutes = item.studyMinutes
            let displayWords = words * trendRevealProgress
            let displayMinutes = minutes * trendRevealProgress

            AreaMark(
              x: .value(NSLocalizedString("Date", comment: ""), item.date),
              y: .value(NSLocalizedString("Duration", comment: ""), displayMinutes),
              series: .value(NSLocalizedString("Metrics", comment: ""), NSLocalizedString("Duration (min)", comment: "")),
              stacking: .unstacked
            )
            .foregroundStyle(
              LinearGradient(
                colors: [
                  trendDurationColor.opacity(visualStyle.isDarkCanvas ? 0.26 : 0.20),
                  trendDurationColor.opacity(0.01)
                ],
                startPoint: .top,
                endPoint: .bottom
              )
            )
            .interpolationMethod(.monotone)

            AreaMark(
              x: .value(NSLocalizedString("Date", comment: ""), item.date),
              y: .value(NSLocalizedString("Word Count", comment: ""), displayWords),
              series: .value(NSLocalizedString("Metrics", comment: ""), NSLocalizedString("Word Count", comment: "")),
              stacking: .unstacked
            )
            .foregroundStyle(
              LinearGradient(
                colors: [
                  trendWordColor.opacity(visualStyle.isDarkCanvas ? 0.24 : 0.17),
                  trendWordColor.opacity(0.01)
                ],
                startPoint: .top,
                endPoint: .bottom
              )
            )
            .interpolationMethod(.monotone)

            LineMark(
              x: .value(NSLocalizedString("Date", comment: ""), item.date),
              y: .value(NSLocalizedString("Duration", comment: ""), displayMinutes),
              series: .value(NSLocalizedString("Metrics", comment: ""), NSLocalizedString("Duration (min)", comment: ""))
            )
            .foregroundStyle(trendDurationColor)
            .lineStyle(StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
            .interpolationMethod(.monotone)

            LineMark(
              x: .value(NSLocalizedString("Date", comment: ""), item.date),
              y: .value(NSLocalizedString("Word Count", comment: ""), displayWords),
              series: .value(NSLocalizedString("Metrics", comment: ""), NSLocalizedString("Word Count", comment: ""))
            )
            .foregroundStyle(trendWordColor)
            .lineStyle(StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
            .interpolationMethod(.monotone)
          }

          if let target = highlightedDurationItem,
             (focusedItem != nil || target.studyMinutes > 0) {
            let minutes = target.studyMinutes
            let displayMinutes = minutes * trendRevealProgress
            PointMark(
              x: .value(NSLocalizedString("Date", comment: ""), target.date),
              y: .value(NSLocalizedString("Duration", comment: ""), displayMinutes)
            )
            .symbol {
              trendNodeMarker(color: trendDurationColor, isFocused: focusedItem != nil)
                .scaleEffect(0.6 + 0.4 * trendRevealProgress)
                .opacity(trendRevealProgress)
            }
            .annotation(position: .top, spacing: 5) {
              Text(formatTrendMinuteLabel(minutes))
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(.primary)
                .contentTransition(.numericText())
                .opacity(trendRevealProgress)
            }
          }

          if let target = highlightedWordItem {
            let words = Double(target.newWordsCount + target.reviewsCount)
            if focusedItem != nil || words > 0 {
              let displayWords = words * trendRevealProgress
              let overlapsDuration =
                highlightedDurationItem.map {
                  calendar.isDate($0.date, inSameDayAs: target.date) &&
                  abs($0.studyMinutes - words) < upperBound * 0.14
                } == true
              PointMark(
                x: .value(NSLocalizedString("Date", comment: ""), target.date),
                y: .value(NSLocalizedString("Word Count", comment: ""), displayWords)
              )
              .symbol {
                trendNodeMarker(color: trendWordColor, isFocused: focusedItem != nil)
                  .scaleEffect(0.6 + 0.4 * trendRevealProgress)
                  .opacity(trendRevealProgress)
              }
              .annotation(position: overlapsDuration ? .bottom : .top, spacing: 5) {
                Text("\(Int(words))")
                  .font(.caption.weight(.semibold).monospacedDigit())
                  .foregroundStyle(.primary)
                  .contentTransition(.numericText())
                  .opacity(trendRevealProgress)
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
                  if selectedTrendDate != nearest.date {
                    withAnimation(LearningMotion.resolve(LearningMotion.hover, reduceMotion: reduceMotion)) {
                      selectedTrendDate = nearest.date
                    }
                  }
                case .ended:
                  withAnimation(LearningMotion.resolve(LearningMotion.hover, reduceMotion: reduceMotion)) {
                    selectedTrendDate = nil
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
                      selectStatisticsDate(nearest.date, pinInTrend: !isUnpinning)
                    }
                    if !isUnpinning {
                      triggerTrendClickPulse()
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
                Text(Self.shortDateFormatter.string(from: date))
                  .font(.caption2.weight(isActiveDate ? .semibold : .regular).monospacedDigit())
                  .foregroundStyle(isActiveDate ? Color.primary : Color.primary.opacity(0.62))
              }
            }
          }
        }
        .animation(
          LearningMotion.resolve(LearningMotion.reflow, reduceMotion: reduceMotion),
          value: TrendFocusSignature(offset: clampedOffset, focusedDate: focusedItem?.date, pinned: isFocusedPinned)
        )
        .frame(height: 196)
        .overlay {
          if !hasData {
            Text(clampedOffset == 0 ? "No study records in the last 5 days" : "No study records for this period")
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
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(trendWordColor)
                    .transition(.scale.combined(with: .opacity))
                }
                Text(String(format: NSLocalizedString("%@ · %@ words · %@", comment: ""), String(describing: Self.shortDateFormatter.string(from: item.date)), String(describing: wordCount), String(describing: formatDuration(seconds: item.studyDurationSeconds))))
                  .font(.caption.weight(.medium).monospacedDigit())
                  .foregroundStyle(.primary)
                  .contentTransition(.numericText())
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
              .shadow(color: LearningTheme.cardShadowColor(for: visualStyle), radius: 4, x: 0, y: 1)
              .scaleEffect(trendClickPulse ? 1.03 : 1.0)
              .onTapGesture {
                guard isFocusedPinned else { return }
                withAnimation(LearningMotion.resolve(LearningMotion.selection, reduceMotion: reduceMotion)) {
                  pinnedTrendDate = nil
                }
              }
              .transition(.opacity.combined(with: .scale(scale: 0.94, anchor: .topLeading)))
            }
          }
          // 聚焦动画由图表容器的单一签名动画统一驱动。
        }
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

  func trendNodeMarker(color: Color, isFocused: Bool) -> some View {
    ZStack {
      Circle()
        .fill(color.opacity(isFocused ? (trendClickPulse ? 0.34 : 0.22) : 0))
        .frame(width: isFocused ? 16 : 8, height: isFocused ? 16 : 8)
        .scaleEffect(trendClickPulse && isFocused ? 1.5 : 1.0)
      Circle()
        .fill(color)
        .frame(width: isFocused ? 9 : 8, height: isFocused ? 9 : 8)
        .scaleEffect(trendClickPulse && isFocused ? 1.22 : 1.0)
        .overlay(
          Circle()
            .strokeBorder(elevatedCardBackground, lineWidth: 2)
        )
        .shadow(color: LearningTheme.cardShadowColor(for: visualStyle), radius: 2, x: 0, y: 1)
    }
    .animation(
      LearningMotion.resolve(LearningMotion.hover, reduceMotion: reduceMotion),
      value: TrendMarkerSignature(focused: isFocused, pulse: trendClickPulse)
    )
  }

  func formatTrendMinuteLabel(_ minutes: Double) -> String {
    if minutes < 1 && minutes > 0 {
      return String(format: "%.1f", minutes)
    }
    return "\(Int(minutes.rounded()))"
  }

  /// 来源应用（真实 macOS 图标 + 渐变进度条）与词库标签（默认显示当日，支持按天切换）
}
