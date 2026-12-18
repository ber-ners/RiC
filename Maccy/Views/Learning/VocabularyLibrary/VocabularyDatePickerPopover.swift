import AppKit
import CoreServices.DictionaryServices
import Defaults
import SwiftUI
#if canImport(Translation)
import Translation
#endif

// MARK: - Date Picker Popover

/// 日历派生的按日索引与月份统计：悬停时只改一个 Date，不应重算字典与日期网格。
private struct DatePickerCalendarCache {
  var infoByDay: [Date: ActiveVocabularyDay] = [:]
  var monthDays: [Date] = []
  var monthGridCells: [Date?] = []
  var maxMonthCount: Int = 1
  var monthTotalWords: Int = 0
  var monthActiveDaysCount: Int = 0
}

struct VocabularyDatePickerPopover: View {
  let selectedDay: Date
  let activeDays: [ActiveVocabularyDay]
  let onSelectDay: (Date) -> Void

  @Environment(\.learningVisualStyle) var visualStyle
  @Environment(\.accessibilityReduceMotion) var reduceMotion
  @State var displayedMonth: Date
  @State var hoveredDay: Date? = nil
  @State private var calendarCache = DatePickerCalendarCache()
  @State private var cacheMonth: Date?
  @State private var cacheActiveDays: [ActiveVocabularyDay] = []

  let weekdaySymbols = [NSLocalizedString("d", comment: ""), NSLocalizedString("Mon", comment: ""), NSLocalizedString("Tue", comment: ""), NSLocalizedString("Wed", comment: ""), NSLocalizedString("Thu", comment: ""), NSLocalizedString("Fri", comment: ""), NSLocalizedString("Sat", comment: "")]
  let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 7)

  init(
    selectedDay: Date,
    activeDays: [ActiveVocabularyDay],
    onSelectDay: @escaping (Date) -> Void
  ) {
    self.selectedDay = selectedDay
    self.activeDays = activeDays
    self.onSelectDay = onSelectDay
    let cal = Calendar.current
    let comps = cal.dateComponents([.year, .month], from: selectedDay)
    let month = cal.date(from: comps) ?? selectedDay
    self._displayedMonth = State(initialValue: month)
    self._calendarCache = State(initialValue: Self.makeCalendarCache(month: month, activeDays: activeDays, calendar: cal))
    self._cacheMonth = State(initialValue: month)
    self._cacheActiveDays = State(initialValue: activeDays)
  }

  var calendar: Calendar { Calendar.current }

  var todayStart: Date {
    calendar.startOfDay(for: .now)
  }

  var infoByDay: [Date: ActiveVocabularyDay] { calendarCache.infoByDay }

  private static func makeCalendarCache(
    month: Date,
    activeDays: [ActiveVocabularyDay],
    calendar: Calendar
  ) -> DatePickerCalendarCache {
    var cache = DatePickerCalendarCache()
    cache.infoByDay = Dictionary(uniqueKeysWithValues: activeDays.map { (calendar.startOfDay(for: $0.date), $0) })
    guard let range = calendar.range(of: .day, in: .month, for: month),
          let firstOfMonth = calendar.date(from: calendar.dateComponents([.year, .month], from: month)) else {
      return cache
    }
    let days = range.compactMap { day in
      calendar.date(byAdding: .day, value: day - 1, to: firstOfMonth).map { calendar.startOfDay(for: $0) }
    }
    cache.monthDays = days
    if let first = days.first {
      let leadingEmpty = max(0, calendar.component(.weekday, from: first) - 1)
      cache.monthGridCells = Array(repeating: nil, count: leadingEmpty) + days.map(Optional.some)
    }
    cache.maxMonthCount = max(1, days.map { cache.infoByDay[$0]?.count ?? 0 }.max() ?? 1)
    cache.monthTotalWords = days.reduce(0) { $0 + (cache.infoByDay[$1]?.count ?? 0) }
    cache.monthActiveDaysCount = days.filter { (cache.infoByDay[$0]?.count ?? 0) > 0 }.count
    return cache
  }

  func refreshCalendarCacheIfNeeded() {
    guard cacheMonth != displayedMonth || cacheActiveDays != activeDays else { return }
    calendarCache = Self.makeCalendarCache(month: displayedMonth, activeDays: activeDays, calendar: calendar)
    cacheMonth = displayedMonth
    cacheActiveDays = activeDays
  }

  /// 月份切换时同步刷新缓存，避免用上月数据渲染一帧。
  func changeMonth(to month: Date) {
    calendarCache = Self.makeCalendarCache(month: month, activeDays: activeDays, calendar: calendar)
    cacheMonth = month
    cacheActiveDays = activeDays
    hoveredDay = nil
    displayedMonth = month
  }

  static let monthTitleFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.locale = Locale.current
    formatter.setLocalizedDateFormatFromTemplate("MMM yyyy")
    return formatter
  }()

  var monthTitle: String {
    Self.monthTitleFormatter.string(from: displayedMonth)
  }

  /// 柱状图 X 轴关键日期刻度（1 日、约 1/3、约 2/3 与月末），避免生硬缩写。
  var axisDayMarkers: [Int] {
    let count = max(monthDays.count, 1)
    let marks = [1, max(1, count / 3), max(1, count * 2 / 3), count]
    var seen: [Int] = []
    for mark in marks where !seen.contains(mark) { seen.append(mark) }
    return seen
  }

  var canGoNextMonth: Bool {
    guard let nextMonth = calendar.date(byAdding: .month, value: 1, to: displayedMonth) else {
      return false
    }
    return nextMonth <= todayStart
  }

  /// 当前展示月份的所有自然日（1...28/30/31），供顶部柱状图与底部网格共享联动。
  var monthDays: [Date] { calendarCache.monthDays }
  var monthGridCells: [Date?] { calendarCache.monthGridCells }

  private func handleBarHover(hovering: Bool, day: Date, isHoveredDay: Bool) {
    withAnimation(LearningMotion.resolve(LearningMotion.hover, reduceMotion: reduceMotion)) {
      if hovering {
        hoveredDay = day
      } else if isHoveredDay {
        hoveredDay = nil
      }
    }
  }

  private func barFill(count: Int, isSelected: Bool, isHovered: Bool, isFuture: Bool) -> Color {
    let accent = LearningTheme.sectionAccent(for: visualStyle)
    if isSelected { return accent }
    if isHovered { return accent.opacity(0.8) }
    if count > 0 { return accent.opacity(0.30) }
    return LearningTheme.nestedOverlay(for: visualStyle, alpha: isFuture ? 0.035 : 0.10)
  }

  /// 柱状图顶部的数量徽标，抽成独立 view 以减轻 body 的类型检查负担。
  private func countBadge(count: Int, isSelected: Bool) -> some View {
    let accent = LearningTheme.sectionAccent(for: visualStyle)
    let primaryText = LearningTheme.primaryText(for: visualStyle)
    return Text("\(count)")
      .font(.system(size: 8.5, weight: .semibold).monospacedDigit())
      .foregroundStyle(isSelected ? accent : primaryText)
      .lineLimit(1)
      .fixedSize()
  }

  /// 日历日号字体：将带三元权重的 `.system(...).monospacedDigit()` 拆成明确的
  /// 两个分支，语义与原来完全一致，同时避免 Xcode 对复杂表达式类型检查超时。
  private func dayNumberFont(isSelected: Bool, isToday: Bool) -> Font {
    (isSelected || isToday)
      ? .system(size: 12, weight: .semibold).monospacedDigit()
      : .system(size: 12).monospacedDigit()
  }

  /// 日历日网格（独立 view 函数，降低 body 表达式树复杂度）。
  @ViewBuilder
  private func calendarDayGrid() -> some View {
    let accent = LearningTheme.sectionAccent(for: visualStyle)
    let selectedBadgeForeground = LearningTheme.detailCanvasBackground(for: visualStyle)
    let secondaryText = LearningTheme.secondaryText(for: visualStyle)
    let primaryText = LearningTheme.primaryText(for: visualStyle)
    let unmatchedTint = visualStyle.isDarkCanvas
      ? LearningTheme.amber
      : Color(red: 0.55, green: 0.32, blue: 0.10)
    let dayMap = infoByDay

    LazyVGrid(columns: columns, spacing: 5) {
      ForEach(Array(monthGridCells.enumerated()), id: \.offset) { _, day in
        if let day {
          let dayNum = calendar.component(.day, from: day)
          let info = dayMap[day]
          let wordCount = info?.count ?? 0
          let unmatchedCount = info?.unmatchedCount ?? 0
          let isSelected = calendar.isDate(day, inSameDayAs: selectedDay)
          let isToday = calendar.isDateInToday(day)
          let isFuture = day > todayStart
          let isHovered = hoveredDay.map { calendar.isDate($0, inSameDayAs: day) } ?? false

          Button {
            guard !isFuture else { return }
            onSelectDay(day)
          } label: {
            ZStack(alignment: .topTrailing) {
              VStack(spacing: 3) {
                Text("\(dayNum)")
                  .font(dayNumberFont(isSelected: isSelected, isToday: isToday))
                  .foregroundStyle(
                    isFuture
                      ? secondaryText.opacity(0.45)
                      : (isSelected || isToday ? accent : primaryText)
                  )

                if wordCount > 0 {
                  Text(String(format: "%@ words", String(describing: wordCount)))
                    .font(.system(size: 9, weight: .semibold).monospacedDigit())
                    .foregroundStyle(isSelected ? selectedBadgeForeground : accent)
                    .padding(.horizontal, 4.5)
                    .padding(.vertical, 1)
                    .background(
                      isSelected ? accent : accent.opacity(0.14),
                      in: Capsule()
                    )
                    .lineLimit(1)
                } else {
                  Color.clear.frame(height: 13)
                }
              }
              .frame(maxWidth: .infinity)
              .frame(height: 40)
              .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                  .fill(
                    isSelected
                      ? LearningTheme.accentBadgeFill(for: visualStyle)
                      : (isHovered && !isFuture
                          ? accent.opacity(0.08)
                          : (wordCount > 0 ? LearningTheme.nestedOverlay(for: visualStyle, alpha: 0.035) : Color.clear))
                  )
              )
              .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                  .strokeBorder(
                    isSelected
                      ? accent
                      : (isHovered && !isFuture
                          ? accent.opacity(0.48)
                          : (isToday ? accent.opacity(0.35) : Color.clear)),
                    lineWidth: isSelected ? 1.4 : 1
                  )
              )

              if unmatchedCount > 0 && !isFuture {
                Circle()
                  .fill(unmatchedTint)
                  .frame(width: 5, height: 5)
                  .padding(4)
              }
            }
          }
          .buttonStyle(MarginPressButtonStyle(scale: 0.97, opacity: 0.94))
          .disabled(isFuture)
          .onHover { hovering in
            handleBarHover(hovering: hovering, day: day, isHoveredDay: isHovered)
          }
          .accessibilityLabel(
            wordCount > 0
              ? String(format: "%@ · %@ words", String(describing: VocabularyLibraryView.shortDayTitle(for: day, calendar: calendar)), String(describing: wordCount))
                + (unmatchedCount > 0 ? String(format: "(%@ unmatched)", String(describing: unmatchedCount)) : "")
              : VocabularyLibraryView.shortDayTitle(for: day, calendar: calendar)
          )
        } else {
          Color.clear
            .frame(height: 40)
        }
      }
    }
  }

  var body: some View {
    let accent = LearningTheme.sectionAccent(for: visualStyle)
    let secondaryText = LearningTheme.secondaryText(for: visualStyle)
    let primaryText = LearningTheme.primaryText(for: visualStyle)
    let hairline = LearningTheme.hairline(for: visualStyle)
    let unmatchedTint = visualStyle.isDarkCanvas
      ? LearningTheme.amber
      : Color(red: 0.55, green: 0.32, blue: 0.10)
    let dayMap = infoByDay
    let daysInMonth = monthDays
    let maxMonthCount = calendarCache.maxMonthCount
    let monthTotalWords = calendarCache.monthTotalWords
    let monthActiveDaysCount = calendarCache.monthActiveDaysCount

    // 当前聚焦日期（悬停优先，其次选中日），用于顶部柱状图实时联动读数
    let focusedDay: Date? = hoveredDay ?? (daysInMonth.contains(where: { calendar.isDate($0, inSameDayAs: selectedDay) }) ? selectedDay : nil)

    VStack(alignment: .leading, spacing: 12) {
      // 1. 顶部：月度迷你柱状图（与下方日历双向悬停 / 点击联动）
      VStack(alignment: .leading, spacing: 6) {
        HStack(alignment: .firstTextBaseline) {
          Spacer()

          if let focus = focusedDay {
            let info = dayMap[focus]
            let count = info?.count ?? 0
            let unmatched = info?.unmatchedCount ?? 0
            HStack(spacing: 5) {
              Text(VocabularyLibraryView.shortDayTitle(for: focus, calendar: calendar))
                .font(.caption2.weight(.semibold))
                .foregroundStyle(primaryText)
              Text(String(format: "%@ words", String(describing: count)))
                .font(.caption2.weight(.medium).monospacedDigit())
                .foregroundStyle(count > 0 ? accent : secondaryText)
              if unmatched > 0 {
                Text(String(format: "· %@ unmatched", String(describing: unmatched)))
                  .font(.caption2.monospacedDigit())
                  .foregroundStyle(unmatchedTint)
              }
            }
          } else {
            Text(String(format: "%@ words total · %@ days with records", String(describing: monthTotalWords), String(describing: monthActiveDaysCount)))
              .font(.caption2.monospacedDigit())
              .foregroundStyle(secondaryText.opacity(0.75))
          }
        }

        // 柱状图主体
        HStack(alignment: .bottom, spacing: 2.5) {
          ForEach(daysInMonth, id: \.self) { day in
            let info = dayMap[day]
            let count = info?.count ?? 0
            let isSelected = calendar.isDate(day, inSameDayAs: selectedDay)
            let isFuture = day > todayStart
            let isHoveredDay = hoveredDay.map { calendar.isDate($0, inSameDayAs: day) } ?? false
            let ratio = count > 0 ? CGFloat(count) / CGFloat(maxMonthCount) : 0
            let barHeight: CGFloat = count > 0 ? max(10, 38 * ratio) : 4
            let showBadge = (isHoveredDay || isSelected) && count > 0

            Button {
              guard !isFuture else { return }
              onSelectDay(day)
            } label: {
              VStack(spacing: 2) {
                if showBadge {
                  countBadge(count: count, isSelected: isSelected)
                } else {
                  Color.clear.frame(height: 11)
                }

                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                  .fill(barFill(count: count, isSelected: isSelected, isHovered: isHoveredDay, isFuture: isFuture))
                  .frame(maxWidth: .infinity)
                  .frame(height: barHeight)
              }
              .frame(height: 54, alignment: .bottom)
              .contentShape(Rectangle())
            }
            .buttonStyle(MarginPressButtonStyle(scale: 0.97, opacity: 0.94))
            .disabled(isFuture)
            .onHover { hovering in
              handleBarHover(hovering: hovering, day: day, isHoveredDay: isHoveredDay)
            }
            .accessibilityLabel(
              count > 0
                ? String(format: "%@ · %@ words", String(describing: VocabularyLibraryView.shortDayTitle(for: day, calendar: calendar)), String(describing: count))
                : VocabularyLibraryView.shortDayTitle(for: day, calendar: calendar)
            )
          }
        }

        // X 轴关键日期刻度
        HStack {
          ForEach(axisDayMarkers, id: \.self) { day in
            if day != axisDayMarkers.first { Spacer() }
            Text(String(format: NSLocalizedString("Day %@", comment: ""), String(describing: day)))
          }
        }
        .font(.system(size: 9.5).monospacedDigit())
        .foregroundStyle(secondaryText.opacity(0.75))
      }

      Rectangle()
        .fill(hairline)
        .frame(height: LearningTheme.thinBorderWidth)

      // 2. 中部：月份导航 + 7 列词数徽章日历网格（与上方柱状图双向联动）
      VStack(spacing: 8) {
        HStack(spacing: 6) {
          Text(monthTitle)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(primaryText)

          Spacer()

          Button {
            if let prev = calendar.date(byAdding: .month, value: -1, to: displayedMonth) {
              changeMonth(to: prev)
            }
          } label: {
            Image(systemName: "chevron.left")
              .font(.system(size: 10.5, weight: .semibold))
              .frame(width: 24, height: 24)
              .background(
                LearningTheme.controlSurfaceFill(for: visualStyle),
                in: RoundedRectangle(cornerRadius: LearningTheme.smallCornerRadius, style: .continuous)
              )
              .overlay(
                RoundedRectangle(cornerRadius: LearningTheme.smallCornerRadius, style: .continuous)
                  .strokeBorder(LearningTheme.controlSurfaceBorder(for: visualStyle), lineWidth: LearningTheme.thinBorderWidth)
              )
          }
          .buttonStyle(MarginPressButtonStyle())
          .foregroundStyle(secondaryText)
          .accessibilityLabel("Previous Month")

          Button {
            guard canGoNextMonth,
                  let next = calendar.date(byAdding: .month, value: 1, to: displayedMonth) else { return }
            changeMonth(to: next)
          } label: {
            Image(systemName: "chevron.right")
              .font(.system(size: 10.5, weight: .semibold))
              .frame(width: 24, height: 24)
              .background(
                LearningTheme.controlSurfaceFill(for: visualStyle, isHovered: canGoNextMonth),
                in: RoundedRectangle(cornerRadius: LearningTheme.smallCornerRadius, style: .continuous)
              )
              .overlay(
                RoundedRectangle(cornerRadius: LearningTheme.smallCornerRadius, style: .continuous)
                  .strokeBorder(LearningTheme.controlSurfaceBorder(for: visualStyle), lineWidth: LearningTheme.thinBorderWidth)
              )
          }
          .buttonStyle(MarginPressButtonStyle())
          .foregroundStyle(canGoNextMonth ? AnyShapeStyle(secondaryText) : AnyShapeStyle(secondaryText.opacity(0.35)))
          .disabled(!canGoNextMonth)
          .accessibilityLabel("Next Month")
        }

        LazyVGrid(columns: columns, spacing: 2) {
          ForEach(weekdaySymbols, id: \.self) { symbol in
            Text(symbol)
              .font(.system(size: 10.5, weight: .medium))
              .foregroundStyle(secondaryText.opacity(0.75))
              .frame(maxWidth: .infinity)
          }
        }

        calendarDayGrid()
      }

    }
    .padding(14)
    .frame(width: 344)
    .onAppear { refreshCalendarCacheIfNeeded() }
    .onChange(of: displayedMonth) { _, _ in refreshCalendarCacheIfNeeded() }
    .onChange(of: activeDays) { _, _ in refreshCalendarCacheIfNeeded() }
    .onChange(of: selectedDay) { _, newDay in
      let comps = calendar.dateComponents([.year, .month], from: newDay)
      if let targetMonth = calendar.date(from: comps),
         !calendar.isDate(targetMonth, equalTo: displayedMonth, toGranularity: .month) {
        displayedMonth = targetMonth
      }
    }
  }
}

