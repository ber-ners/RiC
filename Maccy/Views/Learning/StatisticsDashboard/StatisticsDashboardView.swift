import Charts
import Defaults
import SwiftUI

/// 学习统计中心（极简零重复三行布局）：
/// - 顶栏：标题 + 统一时间控制胶囊（「计时与记录」，支持专注计时暂停/继续、自动记录开关、快捷补录、近期明细删除）
/// - 第 1 行：学习指标横条（今日新词 / 今日复习 / 今日时长 / 本月学习时间 / 今日待复习）
/// - 第 2 行并排：左「近 5 天学习趋势」（单词数 + 时长单折线图）+ 右「来源与词库」（真实应用图标 + 词库标签）
/// - 第 3 行（最下方）：全宽「GitHub 风格学习活动热力图」（左侧贡献网格 + 右侧活跃摘要与单日详情）
struct StatisticsDashboardView: View {
  static let dayDetailFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "zh_CN")
    formatter.dateFormat = "yyyy-MM-dd（EEE）"
    return formatter
  }()

  static let shortDateFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "zh_CN")
    formatter.dateFormat = "M/d"
    return formatter
  }()

  static let sameYearDayFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "zh_CN")
    formatter.dateFormat = NSLocalizedString("MMM d", comment: "")
    return formatter
  }()

  static let otherYearDayFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "zh_CN")
    formatter.dateFormat = "yyyy/M/d"
    return formatter
  }()


  static let weekdaySymbols = [NSLocalizedString("Sunday", comment: ""), NSLocalizedString("Monday", comment: ""), NSLocalizedString("Tuesday", comment: ""), NSLocalizedString("Wednesday", comment: ""), NSLocalizedString("Thursday", comment: ""), NSLocalizedString("Friday", comment: ""), NSLocalizedString("Saturday", comment: "")]

  // 复用全局设计系统低饱和度色板
  static let activityAccent = LearningTheme.accent
  static let slateAccent = LearningTheme.slate
  static let amberAccent = LearningTheme.amber

  static let trendDays: Int = 5
  static let visibleHeatmapWeeks: Int = 26
  static let weeksPerMonthStep: Int = 4

  /// 跨视图切换保留最近一次全量投影，重新打开统计页时不闪 ProgressView。
  private static var lastSnapshot: LearningAnalyticsSnapshot?

  var onNavigateToVocabularyDay: ((Date) -> Void)? = nil

  @Environment(\.learningVisualStyle) var visualStyle
  @Environment(\.colorScheme) var colorScheme
  @Environment(\.accessibilityReduceMotion) var reduceMotion
  @State var repository = LearningRepository.shared
  @State var studyTracker = StudyTimeTracker.shared
  @Default(.dailyReviewLimit) var dailyReviewLimit
  @Default(.dailyNewWordLimit) var dailyNewWordLimit

  @State var heatmapMonthOffset: Int = 0
  @State var heatmapMetric: HeatmapMetricKind = .totalActivity
  @State var hoveredDay: HeatmapDayMetric?
  @State var pinnedDay: HeatmapDayMetric?
  @State var activityPeriod: StatisticsActivityPeriod = .today
  @State var selectedTrendDate: Date?
  @State var pinnedTrendDate: Date?
  @State var trendClickPulse: Bool = false
  @State var trendPulseTask: Task<Void, Never>?
  @State var trendDayOffset: Int = 0
  @State var trendRevealProgress: Double = 0
  @State var metricsDate: Date?
  @State var sourceInsightsDate: Date = Calendar.current.startOfDay(for: .now)
  @State var showSourceDatePopover: Bool = false
  @State var sourceDirectionRef = SourceTransitionDirectionRef()
  @State var sourceContentHeight: CGFloat?
  @State var lastMeasuredSourceDate: Date?

  @State var cachedSnapshot: LearningAnalyticsSnapshot? = StatisticsDashboardView.lastSnapshot
  @State private var analyticsDay = Calendar.current.startOfDay(for: .now)
  @State private var analyticsError: String?
  @State var cachedSourceInsights: SourceAndTagInsights?
  @State private var loadedSourceDay: Date?

  var calendar: Calendar { Calendar.current }

  var currentCacheKey: String {
    let today = analyticsDay.timeIntervalSinceReferenceDate
    return "\(repository.statisticsVersion)-\(studyTracker.studyTimeVersion)-\(today)-\(heatmapMetric.rawValue)"
  }

  var sourceInsightsCacheKey: String {
    "\(repository.statisticsVersion)-\(calendar.startOfDay(for: sourceInsightsDate).timeIntervalSinceReferenceDate)"
  }

  private static let emptySnapshot = LearningAnalyticsEngine.compute(
    vocabularies: [],
    captures: [],
    reviewLogs: [],
    heatmapSpan: .fullYear
  )

  var snapshot: LearningAnalyticsSnapshot { cachedSnapshot ?? Self.emptySnapshot }

  var dailySourceInsights: SourceAndTagInsights {
    if loadedSourceDay == sourceInsightsDate, let cachedSourceInsights {
      return cachedSourceInsights
    }
    return SourceAndTagInsights(topSourceApps: [], fullSentenceCaptureRate: 0, topLexiconTags: [])
  }

  var elevatedCardBackground: Color {
    visualStyle.isGlassAmbient
      ? LearningTheme.surfaceCardFill(for: visualStyle)
      : LearningTheme.glassCardFill(for: colorScheme)
  }

  var orderedWeekdaySymbols: [String] {
    let shift = max(0, (calendar.firstWeekday - 1) % 7)
    return (0..<7).map { Self.weekdaySymbols[($0 + shift) % 7] }
  }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 14) {
        UnifiedStudyTimeControlView()
          .frame(maxWidth: .infinity, alignment: .trailing)
        if let analyticsError {
          LearningBanner(kind: .warning, message: analyticsError)
        }
        if cachedSnapshot == nil && analyticsError == nil {
          ProgressView(NSLocalizedString("Loading Study Statistics", comment: ""))
            .frame(maxWidth: .infinity, minHeight: 180)
        } else if cachedSnapshot != nil {
          metricsStrip
          primaryChartsRow
          activityHeatmapCard
        }
      }
      .padding(22)
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .scrollIndicators(.hidden)
    .onAppear {
      analyticsDay = calendar.startOfDay(for: .now)
      if trendRevealProgress < 1 {
        withAnimation(LearningMotion.resolve(.spring(duration: 0.62, bounce: 0.08), reduceMotion: reduceMotion)) {
          trendRevealProgress = 1
        }
      }
    }
    .onDisappear {
      trendPulseTask?.cancel()
      trendPulseTask = nil
      // 保留统计服务与投影缓存，避免每次切换标签都重新全量计算并闪 ProgressView。
    }
    .task(id: currentCacheKey) {
      let key = currentCacheKey
      do {
        let updated = try await repository.computeAnalytics(
          trendDays: Self.trendDays,
          heatmapSpan: .fullYear,
          heatmapMetric: heatmapMetric
        )
        guard !Task.isCancelled, key == currentCacheKey else { return }
        cachedSnapshot = updated
        Self.lastSnapshot = updated
        analyticsError = nil
        if let pinned = pinnedDay {
          pinnedDay = updated.heatmapDays.first(where: { $0.date == pinned.date })
        }
      } catch {
        guard !Task.isCancelled else { return }
        analyticsError = NSLocalizedString("Study statistics are temporarily unavailable.", comment: "")
      }
    }
    .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
      analyticsDay = calendar.startOfDay(for: .now)
    }
    .task(id: sourceInsightsCacheKey) {
      let day = sourceInsightsDate
      let key = sourceInsightsCacheKey
      do {
        let updated = try await repository.statisticsService.computeSourceAndTagInsights(for: day, calendar: calendar)
        guard !Task.isCancelled, key == sourceInsightsCacheKey else { return }
        withAnimation(LearningMotion.resolve(LearningMotion.smooth, reduceMotion: reduceMotion)) {
          cachedSourceInsights = updated
          loadedSourceDay = day
        }
      } catch {
        guard !Task.isCancelled, key == sourceInsightsCacheKey else { return }
        cachedSourceInsights = nil
      }
    }
  }

  func setSourceInsightsDate(_ newDate: Date) {
    let todayStart = calendar.startOfDay(for: .now)
    let targetDate = min(calendar.startOfDay(for: newDate), todayStart)
    guard !calendar.isDate(targetDate, inSameDayAs: sourceInsightsDate) else { return }

    sourceDirectionRef.direction = targetDate < sourceInsightsDate ? -1 : 1
    withAnimation(LearningMotion.resolve(LearningMotion.smooth, reduceMotion: reduceMotion)) {
      sourceInsightsDate = targetDate
    }
  }

  func elevatedCard<Content: View>(
    padding: CGFloat = 16,
    @ViewBuilder content: () -> Content
  ) -> some View {
    content()
      .arcGlassCard(padding: padding)
  }

  // MARK: - 2. 第 1 行：学习指标横条

  var metricsStrip: some View {
    let s = snapshot
    let today = calendar.startOfDay(for: .now)
    let firstDay = s.heatmapDays.first?.date ?? today
    let day = displayedMetricsDate
    let isToday = day == today
    let daily = s.heatmapDays.first { calendar.isDate($0.date, inSameDayAs: day) }
    let monthStart = calendar.dateInterval(of: .month, for: today)?.start

    return elevatedCard(padding: 14) {
      HStack(spacing: 0) {
        DayChevronButton(systemImage: "chevron.left", accessibilityLabel: "Previous Day", isEnabled: day > firstDay) {
          shiftMetricsDate(from: day, by: -1, firstDay: firstDay, today: today)
        }

        HStack(spacing: 0) {
            dailyMetricCell(
              label: NSLocalizedString("New Words", comment: ""),
              value: "\(isToday ? s.todayNewWords : daily?.newWordsCount ?? 0)",
              suffix: isToday ? "/ \(dailyNewWordLimit)" : nil
            )

            metricVerticalDivider

            dailyMetricCell(
              label: NSLocalizedString("Review", comment: ""),
              value: "\(isToday ? s.todayReviews : daily?.reviewsCount ?? 0)",
              suffix: isToday ? "/ \(dailyReviewLimit)" : nil
            )

            metricVerticalDivider

            StudyDurationCell(
              label: NSLocalizedString("Study Duration", comment: ""),
              baseSeconds: isToday ? s.streakAndFocus.todayStudySeconds : daily?.studyDurationSeconds ?? 0,
              includesLiveTime: isToday
            )

            metricVerticalDivider

            StudyDurationCell(
              label: NSLocalizedString("Study Time This Month", comment: ""),
              baseSeconds: s.streakAndFocus.monthStudySeconds,
              liveSince: monthStart
            )

            metricVerticalDivider

            VStack(alignment: .leading, spacing: 4) {
              Text("Due for Review Today")
                .font(.caption)
                .foregroundStyle(.secondary)
              Text(s.dueCount > 0 ? String(format: "%@ W", String(describing: s.dueCount)) : "Reset to Zero")
                .font(.system(size: 20, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(s.dueCount > 0 ? .primary : Self.activityAccent)
                .contentTransition(.numericText())
                .animation(LearningMotion.resolve(LearningMotion.snappy, reduceMotion: reduceMotion), value: s.dueCount)
                .lineLimit(1)
            }
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity)

        DayChevronButton(systemImage: "chevron.right", accessibilityLabel: "Next Day", isEnabled: !isToday) {
          shiftMetricsDate(from: day, by: 1, firstDay: firstDay, today: today)
        }
      }
    }
  }

  var displayedMetricsDate: Date {
    let today = calendar.startOfDay(for: .now)
    let firstDay = snapshot.heatmapDays.first?.date ?? today
    return max(firstDay, min(metricsDate ?? today, today))
  }

  func selectStatisticsDate(_ date: Date, pinInTrend: Bool = false) {
    let today = calendar.startOfDay(for: .now)
    let firstDay = snapshot.heatmapDays.first?.date ?? today
    let day = max(firstDay, min(calendar.startOfDay(for: date), today))
    let daysAgo = calendar.dateComponents([.day], from: day, to: today).day ?? 0
    let earliestOffset = max(0, daysAgo - (Self.trendDays - 1))
    trendDayOffset = min(max(trendDayOffset, earliestOffset), min(daysAgo, maxTrendDayOffset))
    metricsDate = day
    selectedTrendDate = nil
    pinnedTrendDate = pinInTrend ? day : nil
  }

  func shiftMetricsDate(from day: Date, by offset: Int, firstDay: Date, today: Date) {
    guard let target = calendar.date(byAdding: .day, value: offset, to: day),
          target >= firstDay, target <= today else { return }
    withAnimation(LearningMotion.resolve(LearningMotion.smooth, reduceMotion: reduceMotion)) {
      selectStatisticsDate(target)
    }
  }

  func dailyMetricCell(label: String, value: String, suffix: String?) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(label)
        .font(.caption)
        .foregroundStyle(.secondary)

      HStack(alignment: .firstTextBaseline, spacing: 3) {
        Text(value)
          .font(.system(size: 20, weight: .bold, design: .rounded).monospacedDigit())
          .foregroundStyle(.primary)
          .contentTransition(.numericText())
          .animation(LearningMotion.resolve(LearningMotion.snappy, reduceMotion: reduceMotion), value: value)
          .lineLimit(1)
        if let suffix {
          Text(suffix)
            .font(.caption.monospacedDigit())
            .foregroundStyle(.tertiary)
            .lineLimit(1)
        }
      }
    }
    .padding(.horizontal, 14)
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  var metricVerticalDivider: some View {
    Rectangle()
      .fill(LearningTheme.hairlineBorder)
      .frame(width: 1, height: 34)
  }

}
