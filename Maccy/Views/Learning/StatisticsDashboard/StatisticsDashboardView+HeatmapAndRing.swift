import Charts
import Defaults
import SwiftUI

extension StatisticsDashboardView {
  // MARK: - 4. 第 3 行（最下方）：GitHub 风格热力图 + 右侧交互式环状图

  var maxHeatmapMonthOffset: Int {
    let extraWeeks = max(0, snapshot.heatmapWeeks.count - Self.visibleHeatmapWeeks)
    return Int(ceil(Double(extraWeeks) / Double(Self.weeksPerMonthStep)))
  }

  func visibleHeatmapWindow(offset: Int) -> [HeatmapWeekColumn] {
    let allWeeks = snapshot.heatmapWeeks
    guard allWeeks.count > Self.visibleHeatmapWeeks else { return allWeeks }
    let clampedOffset = min(max(0, offset), maxHeatmapMonthOffset)
    let endIndex = max(Self.visibleHeatmapWeeks, allWeeks.count - clampedOffset * Self.weeksPerMonthStep)
    let startIndex = max(0, endIndex - Self.visibleHeatmapWeeks)
    return Array(allWeeks[startIndex..<endIndex])
  }

  func panHeatmapMonth(by delta: Int) {
    let next = min(max(0, heatmapMonthOffset + delta), maxHeatmapMonthOffset)
    guard next != heatmapMonthOffset else { return }
    withAnimation(LearningMotion.resolve(LearningMotion.reflow, reduceMotion: reduceMotion)) {
      hoveredDay = nil
      pinnedDay = nil
      heatmapMonthOffset = next
    }
  }

  var activityHeatmapCard: some View {
    let clampedOffset = min(max(0, heatmapMonthOffset), maxHeatmapMonthOffset)
    let visibleWeeks = visibleHeatmapWindow(offset: clampedOffset)
    let today = calendar.startOfDay(for: .now)
    let periodStart = activityPeriod.startDate(through: today, calendar: calendar)
    let analytics = snapshot
    let summary = analytics.heatmapPeriodSummary(in: periodStart...today)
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
        studySeconds: activityPeriod.studySeconds(in: analytics.streakAndFocus),
        periodStart: periodStart
      )
      .frame(width: 224, alignment: .topLeading)
    }
    .fixedSize(horizontal: false, vertical: true)
    .clipShape(cardShape)
    .arcGlassCard(cornerRadius: LearningTheme.cardCornerRadius, padding: 0)
  }

  func githubHeatmapHeader(clampedOffset: Int, weeks: [HeatmapWeekColumn]) -> some View {
    let canPanEarlier = clampedOffset < maxHeatmapMonthOffset
    let canPanLater = clampedOffset > 0

    return HStack(alignment: .center, spacing: 10) {
      VStack(alignment: .leading, spacing: 4) {
        Text("Study Activity")
          .font(.headline)
        if let startDate = weeks.first?.days.compactMap({ $0?.date }).first,
           let endDate = weeks.last?.days.compactMap({ $0?.date }).last {
          let formatter = calendar.isDate(startDate, equalTo: endDate, toGranularity: .year)
            ? Self.sameYearDayFormatter : Self.otherYearDayFormatter
          Text("\(formatter.string(from: startDate)) – \(formatter.string(from: endDate))")
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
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
              .foregroundStyle(Self.activityAccent)
              .padding(.horizontal, 8)
              .padding(.vertical, 4)
              .background(Self.activityAccent.opacity(0.10), in: Capsule())
              .overlay(
                Capsule()
                  .strokeBorder(Self.activityAccent.opacity(0.26), lineWidth: LearningTheme.thinBorderWidth)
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
      .animation(LearningMotion.resolve(LearningMotion.selection, reduceMotion: reduceMotion), value: heatmapMetric)
    }
  }

  func heatmapNavigationButton(icon: String, label: String, enabled: Bool, delta: Int) -> some View {
    let shape = RoundedRectangle(cornerRadius: LearningTheme.smallCornerRadius, style: .continuous)
    return Button {
      panHeatmapMonth(by: delta)
    } label: {
      Image(systemName: icon)
        .font(.system(size: 10, weight: .semibold))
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

  func githubContributionMatrix(weeks: [HeatmapWeekColumn]) -> some View {
    let todayStart = calendar.startOfDay(for: .now)

    return ActivityCalendarLayout(weekCount: weeks.count) {
      ForEach(Array(orderedWeekdaySymbols.enumerated()), id: \.offset) { row, symbol in
        Text(symbol)
          .font(.caption2.weight(.medium))
          .foregroundStyle(.secondary)
          .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
          .layoutValue(key: ActivityCalendarPosition.self, value: .weekday(row))
          .accessibilityHidden(true)
      }

      ForEach(resolvedMonthLabels(for: weeks), id: \.weekIndex) { item in
        Text(item.label)
          .font(.caption2.weight(.semibold).monospacedDigit())
          .foregroundStyle(.secondary)
          .fixedSize()
          .layoutValue(key: ActivityCalendarPosition.self, value: .month(item.weekIndex))
          .accessibilityHidden(true)
      }

      ForEach(Array(weeks.enumerated()), id: \.element.id) { column, week in
        ForEach(Array(week.days.enumerated()), id: \.offset) { row, metric in
          if let metric {
            heatmapTile(metric, isToday: calendar.isDate(metric.date, inSameDayAs: todayStart))
              .layoutValue(key: ActivityCalendarPosition.self, value: .day(column: column, row: row))
          }
        }
      }
    }
  }

  func heatmapTile(_ metric: HeatmapDayMetric, isToday: Bool) -> some View {
    let isHovered = hoveredDay?.date == metric.date
    let isPinned = pinnedDay?.date == metric.date
    let tileShape = RoundedRectangle(cornerRadius: 3.5, style: .continuous)
    let borderColor = isPinned || isToday ? Self.activityAccent
      : isHovered ? LearningTheme.primaryText(for: visualStyle).opacity(0.85)
      : metric.intensityLevel == 0 ? LearningTheme.hairline(for: visualStyle) : .clear

    return Button {
      withAnimation(LearningMotion.resolve(LearningMotion.selection, reduceMotion: reduceMotion)) {
        pinnedDay = isPinned ? nil : metric
      }
    } label: {
      tileShape
        .fill(LearningTheme.heatmapColor(level: metric.intensityLevel, colorScheme: colorScheme))
        .overlay {
          tileShape.strokeBorder(borderColor, lineWidth: isHovered || isPinned || isToday ? 1.3 : 0.5)
        }
        .contentShape(tileShape)
        .animation(LearningMotion.resolve(LearningMotion.hover, reduceMotion: reduceMotion), value: isHovered)
    }
    .buttonStyle(MarginPressButtonStyle(scale: 0.9))
    .accessibilityLabel(Self.dayDetailFormatter.string(from: metric.date))
    .accessibilityValue(String(format: "%@ new, %@ reviews, %@ captures", String(describing: metric.newWordsCount), String(describing: metric.reviewsCount), String(describing: metric.capturesCount)))
    .onHover { hovering in
      if hovering {
        hoveredDay = metric
      } else if hoveredDay?.date == metric.date {
        hoveredDay = nil
      }
    }
    .popover(
      isPresented: Binding(
        get: { pinnedDay?.date == metric.date },
        set: { isPresented in
          if !isPresented, pinnedDay?.date == metric.date {
            pinnedDay = nil
          }
        }
      ),
      arrowEdge: .top
    ) {
      heatmapDayDetailPopover(for: metric)
    }
  }

  /// 为当前可见窗口重新计算月份标签，并过滤过近的相邻标签避免文字重叠。
  func resolvedMonthLabels(for weeks: [HeatmapWeekColumn]) -> [(weekIndex: Int, label: String)] {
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
        result.append((weekIndex: idx, label: String(format: "%@ mo", String(describing: month))))
        lastPlacedIndex = idx
      }
    }
    return result
  }

  var githubHeatmapFooter: some View {
    HStack(spacing: 4) {
      Spacer()
      Text("Few")
        .font(.caption2)
        .foregroundStyle(.secondary)
      ForEach(0...4, id: \.self) { level in
        RoundedRectangle(cornerRadius: 2.5, style: .continuous)
          .fill(LearningTheme.heatmapColor(level: level, colorScheme: colorScheme))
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
        .foregroundStyle(.secondary)
    }
  }

  func heatmapDayDetailPopover(for day: HeatmapDayMetric) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      Text(Self.dayDetailFormatter.string(from: day.date))
        .font(.caption.weight(.semibold).monospacedDigit())
        .foregroundStyle(.primary)

      VStack(alignment: .leading, spacing: 6) {
        popoverMetricRow(label: NSLocalizedString("New Words", comment: ""), value: String(format: "%@ W", String(describing: day.newWordsCount)))
        popoverMetricRow(label: NSLocalizedString("Review", comment: ""), value: String(format: "%@ reviews", String(describing: day.reviewsCount)))
        popoverMetricRow(label: NSLocalizedString("Capture", comment: ""), value: String(format: "%@ captures", String(describing: day.capturesCount)))
        popoverMetricRow(label: NSLocalizedString("Study Duration", comment: ""), value: formatDuration(seconds: day.studyDurationSeconds))
        if let retention = day.retentionRate {
          popoverMetricRow(label: NSLocalizedString("Desired Retention", comment: ""), value: formatPercent(retention))
        }
      }

      if (day.newWordsCount > 0 || day.capturesCount > 0),
         let onNavigateToVocabularyDay {
        Rectangle()
          .fill(LearningTheme.hairline(for: visualStyle))
          .frame(height: 0.75)

        Button {
          pinnedDay = nil
          onNavigateToVocabularyDay(day.date)
        } label: {
          HStack(spacing: 4) {
            Text("View Today's Words")
            Image(systemName: "arrow.right")
              .font(.system(size: 9.5, weight: .semibold))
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

  func popoverMetricRow(label: String, value: String) -> some View {
    HStack {
      Text(label)
        .font(.caption)
        .foregroundStyle(.secondary)
      Spacer(minLength: 10)
      Text(value)
        .font(.caption.weight(.semibold).monospacedDigit())
        .foregroundStyle(.primary)
    }
  }

  // MARK: - 右侧交互式环状图（Margin 语义色：teal / softBlue / indigo / amber）

  func ringGradientColors(step: Int) -> (start: Color, end: Color, accent: Color) {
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

  func buildActivityRingSlices(_ summary: HeatmapPeriodSummary) -> [RingSlice] {
    let p0 = ringGradientColors(step: 0)
    let p1 = ringGradientColors(step: 1)
    let p3 = ringGradientColors(step: 3)

    return [
      RingSlice(id: "newWords", label: NSLocalizedString("New Words", comment: ""), count: summary.totalNewWords, color: p0.accent, gradientStart: p0.start, gradientEnd: p0.end),
      RingSlice(id: "reviews", label: NSLocalizedString("Review", comment: ""), count: summary.totalReviews, color: p1.accent, gradientStart: p1.start, gradientEnd: p1.end),
      RingSlice(id: "captures", label: NSLocalizedString("Capture", comment: ""), count: summary.totalCaptures, color: p3.accent, gradientStart: p3.start, gradientEnd: p3.end)
    ]
  }

  // MARK: - Helpers

  func formatPercent(_ value: Double) -> String {
    guard value.isFinite && !value.isNaN else { return "0%" }
    return String(format: "%.0f%%", max(0, min(1, value)) * 100)
  }

  func formatDuration(seconds: Int) -> String {
    Self.formatDurationText(seconds: seconds)
  }

  static func formatDurationText(seconds: Int) -> String {
    if seconds < 60 {
      return String(format: "%@ sec", String(describing: seconds))
    }
    let minutes = seconds / 60
    if minutes < 60 {
      return String(format: "%@ m", String(describing: minutes))
    }
    let hours = minutes / 60
    let rem = minutes % 60
    return rem > 0 ? String(format: "%@ h %@ m", String(describing: hours), String(describing: rem)) : String(format: "%@ h", String(describing: hours))
  }
}

/// 独立隔离顶部专注计时与时间管理胶囊，避免 1Hz 计时刷新导致整个统计看板与 Swift Charts 重绘。
