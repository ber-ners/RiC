import Charts
import Defaults
import SwiftUI

/// 全局统计周期：日 / 周 / 月，统一驱动 Hero 指标、趋势图、来源分布与热力图。
enum StatisticsDashboardPeriod: String, CaseIterable, Identifiable {
  case day
  case week
  case month

  var id: String { rawValue }

  var localizedTitle: String {
    switch self {
    case .day: return NSLocalizedString("Day", comment: "")
    case .week: return NSLocalizedString("Week", comment: "")
    case .month: return NSLocalizedString("Month", comment: "")
    }
  }
}

/// 学习统计中心（极简零重复三行布局）：
/// - 顶栏：标题 + 统一时间控制胶囊（「计时与记录」）
/// - 周期控制条：全局「日 | 周 | 月」分段 + 上一期/下一期 + 回到今天
/// - Hero 指标：一个主指标（学习时长）+ 三个次级指标（新词 / 复习 / 捕获），细线分隔
/// - 第 2 行并排：圆角堆叠柱状图（学习趋势）+ 来源分布（横向分段条 + 双列列表）
/// - 第 3 行（最下方）：全宽学习活动卡片（热力图/折线切换 + 右侧环状图）
struct StatisticsDashboardView: View {
  static let dayDetailFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.locale = Locale.current
    formatter.dateFormat = "yyyy-MM-dd (EEE)"
    return formatter
  }()

  static let shortDateFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.locale = Locale.current
    formatter.dateFormat = "M/d"
    return formatter
  }()

  static let sameYearDayFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.locale = Locale.current
    formatter.setLocalizedDateFormatFromTemplate("MMM d")
    return formatter
  }()

  static let otherYearDayFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.locale = Locale.current
    formatter.dateFormat = "yyyy/M/d"
    return formatter
  }()

  static let monthYearFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.locale = Locale.current
    formatter.setLocalizedDateFormatFromTemplate("yMMMM")
    return formatter
  }()

  static let weekdaySymbols = [NSLocalizedString("Sunday", comment: ""), NSLocalizedString("Monday", comment: ""), NSLocalizedString("Tuesday", comment: ""), NSLocalizedString("Wednesday", comment: ""), NSLocalizedString("Thursday", comment: ""), NSLocalizedString("Friday", comment: ""), NSLocalizedString("Saturday", comment: "")]

  // 复用全局设计系统低饱和度色板
  static var activityAccent: Color {
    LearningTheme.primaryAccent(for: Defaults[.learningVisualStyle])
  }
  static let amberAccent = LearningTheme.amber

  static let trendDays: Int = 7
  static let visibleHeatmapWeeks: Int = 26
  static let weeksPerMonthStep: Int = 4

  /// 跨视图切换保留最近一次全量投影，重新打开统计页时不闪 ProgressView。
  private static var lastSnapshot: LearningAnalyticsSnapshot?

  var onNavigateToVocabularyDay: ((Date) -> Void)? = nil

  @Environment(\.learningVisualStyle) var visualStyle
  @Environment(\.accessibilityReduceMotion) var reduceMotion
  @State var repository = LearningRepository.shared
  @State var studyTracker = StudyTimeTracker.shared
  @Default(.dailyReviewLimit) var dailyReviewLimit
  @Default(.dailyNewWordLimit) var dailyNewWordLimit

  // 全局周期状态
  @State var dashboardPeriod: StatisticsDashboardPeriod = .week
  @State var periodAnchorDate: Date = Calendar.current.startOfDay(for: .now)

  @State var heatmapMetric: HeatmapMetricKind = .totalActivity
  @State var pinnedTrendDate: Date?
  @State var trendSelectionResetToken: Int = 0

  @State var cachedSnapshot: LearningAnalyticsSnapshot? = StatisticsDashboardView.lastSnapshot
  @State private var analyticsDay = Calendar.current.startOfDay(for: .now)
  @State private var analyticsError: String?
  @State var cachedSourceInsights: SourceAndTagInsights?
  @State var loadedSourceRange: ClosedRange<Date>?

  var calendar: Calendar { Calendar.current }

  var currentCacheKey: String {
    let today = analyticsDay.timeIntervalSinceReferenceDate
    return "\(repository.statisticsVersion)-\(studyTracker.studyTimeVersion)-\(today)-\(heatmapMetric.rawValue)"
  }

  var sourceInsightsCacheKey: String {
    "\(repository.statisticsVersion)-\(periodStart.timeIntervalSinceReferenceDate)-\(periodEnd.timeIntervalSinceReferenceDate)"
  }

  private static let emptySnapshot = LearningAnalyticsEngine.compute(
    vocabularies: [],
    captures: [],
    reviewLogs: [],
    heatmapSpan: .fullYear
  )

  var snapshot: LearningAnalyticsSnapshot { cachedSnapshot ?? Self.emptySnapshot }

  var periodSourceInsights: SourceAndTagInsights {
    if loadedSourceRange == periodRange, let cachedSourceInsights {
      return cachedSourceInsights
    }
    return SourceAndTagInsights(topSourceApps: [], fullSentenceCaptureRate: 0, topLexiconTags: [])
  }

  // MARK: - Global Period Range

  var todayStart: Date {
    calendar.startOfDay(for: .now)
  }

  /// 锚定自然日（钳制到今天，避免选择未来日期）。
  var clampedAnchorDate: Date {
    min(calendar.startOfDay(for: periodAnchorDate), todayStart)
  }

  /// 当前全局周期的自然日起止（周/月按自然周/自然月，结束日钳制到今天）。
  var periodStart: Date {
    let anchor = clampedAnchorDate
    switch dashboardPeriod {
    case .day:
      return anchor
    case .week:
      return calendar.dateInterval(of: .weekOfYear, for: anchor)?.start ?? anchor
    case .month:
      return calendar.dateInterval(of: .month, for: anchor)?.start ?? anchor
    }
  }

  var periodEnd: Date {
    let anchor = clampedAnchorDate
    let calendarEnd: Date
    switch dashboardPeriod {
    case .day:
      calendarEnd = anchor
    case .week:
      let start = periodStart
      calendarEnd = calendar.date(byAdding: .day, value: 6, to: start) ?? start
    case .month:
      if let month = calendar.dateInterval(of: .month, for: anchor),
         let last = calendar.date(byAdding: .day, value: -1, to: month.end) {
        calendarEnd = calendar.startOfDay(for: last)
      } else {
        calendarEnd = anchor
      }
    }
    return max(periodStart, min(calendarEnd, todayStart))
  }

  var periodRange: ClosedRange<Date> {
    periodStart...periodEnd
  }

  var earliestDataDay: Date {
    let firstHeatmapDay = snapshot.heatmapDays.first?.date ?? todayStart
    return min(calendar.startOfDay(for: firstHeatmapDay), todayStart)
  }

  var canShiftPeriodBackward: Bool {
    periodStart > earliestDataDay
  }

  var canShiftPeriodForward: Bool {
    clampedAnchorDate < todayStart
  }

  var isViewingCurrentPeriod: Bool {
    periodEnd >= todayStart
  }

  var periodRangeLabel: String {
    switch dashboardPeriod {
    case .day:
      return dashboardDayLabel(for: clampedAnchorDate)
    case .week:
      return "\(Self.shortDateFormatter.string(from: periodStart)) – \(Self.shortDateFormatter.string(from: periodEnd))"
    case .month:
      return Self.monthYearFormatter.string(from: periodStart)
    }
  }

  var periodBinding: Binding<StatisticsDashboardPeriod> {
    Binding(
      get: { dashboardPeriod },
      set: { setDashboardPeriod($0) }
    )
  }

  // MARK: - Body

  /// 低于该安全阈值时启用轻量滚动保底，避免极小窗口裁切。
  static let minimumSingleScreenHeight: CGFloat = 540
  static let scrollFallbackContentHeight: CGFloat = 600
  static let dashboardOuterHorizontalPadding: CGFloat = 14
  static let dashboardOuterVerticalPadding: CGFloat = 12
  static let dashboardVerticalSpacing: CGFloat = 8
  static let dashboardTopBarHeight: CGFloat = 34
  static let dashboardErrorBannerReserve: CGFloat = 34

  struct DashboardHeightBudget {
    let topBar: CGFloat
    let hero: CGFloat
    let charts: CGFloat
    let heatmap: CGFloat
  }

  /// 基于内容区可用高度弹性分配三行预算；第 3 行吃掉剩余高度。
  func dashboardHeightBudget(for availableHeight: CGFloat, hasError: Bool) -> DashboardHeightBudget {
    let usable = max(0, availableHeight - Self.dashboardOuterVerticalPadding * 2)
    let gapCount: CGFloat = hasError ? 4 : 3
    let errorReserve = hasError ? (Self.dashboardErrorBannerReserve + Self.dashboardVerticalSpacing) : 0
    let body = max(
      0,
      usable - Self.dashboardTopBarHeight - errorReserve - Self.dashboardVerticalSpacing * gapCount
    )

    let minHero: CGFloat = 72
    let maxHero: CGFloat = 76
    let minCharts: CGFloat = 168
    let maxCharts: CGFloat = 260

    let hero = min(maxHero, max(minHero, body * 0.12))
    let charts = min(maxCharts, max(minCharts, body * 0.40))
    let heatmap = max(0, body - hero - charts)
    return DashboardHeightBudget(
      topBar: Self.dashboardTopBarHeight,
      hero: hero,
      charts: charts,
      heatmap: heatmap
    )
  }

  var body: some View {
    GeometryReader { proxy in
      let errorReserve = analyticsError == nil
        ? 0
        : Self.dashboardErrorBannerReserve + Self.dashboardVerticalSpacing
      let usesScrollFallback = proxy.size.height < (Self.minimumSingleScreenHeight + errorReserve)
      let budgetHeight = usesScrollFallback ? Self.scrollFallbackContentHeight : proxy.size.height
      let budget = dashboardHeightBudget(for: budgetHeight, hasError: analyticsError != nil)

      Group {
        if usesScrollFallback {
          ScrollView {
            dashboardContent(budget: budget)
              .padding(.horizontal, Self.dashboardOuterHorizontalPadding)
              .padding(.vertical, Self.dashboardOuterVerticalPadding)
              .frame(height: Self.scrollFallbackContentHeight, alignment: .topLeading)
          }
          .scrollIndicators(.never)
        } else {
          dashboardContent(budget: budget)
            .padding(.horizontal, Self.dashboardOuterHorizontalPadding)
            .padding(.vertical, Self.dashboardOuterVerticalPadding)
        }
      }
      .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
    }
    .onAppear {
      analyticsDay = calendar.startOfDay(for: .now)
    }
    // 保留统计服务与投影缓存，避免每次切换标签都重新全量计算并闪 ProgressView。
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
      } catch {
        guard !Task.isCancelled else { return }
        analyticsError = NSLocalizedString("Study statistics are temporarily unavailable.", comment: "")
      }
    }
    .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
      analyticsDay = calendar.startOfDay(for: .now)
    }
    .task(id: sourceInsightsCacheKey) {
      let range = periodRange
      let key = sourceInsightsCacheKey
      do {
        let updated = try await repository.statisticsService.computeSourceAndTagInsights(
          from: range.lowerBound,
          through: range.upperBound,
          calendar: calendar
        )
        guard !Task.isCancelled, key == sourceInsightsCacheKey else { return }
        if loadedSourceRange != range || cachedSourceInsights != updated {
          cachedSourceInsights = updated
          loadedSourceRange = range
        }
      } catch {
        guard !Task.isCancelled, key == sourceInsightsCacheKey else { return }
        cachedSourceInsights = SourceAndTagInsights(topSourceApps: [], fullSentenceCaptureRate: 0, topLexiconTags: [])
        loadedSourceRange = range
      }
    }
  }

  @ViewBuilder
  func dashboardContent(budget: DashboardHeightBudget) -> some View {
    VStack(alignment: .leading, spacing: Self.dashboardVerticalSpacing) {
      periodControlBar
        .frame(height: budget.topBar)

      if let analyticsError {
        LearningBanner(kind: .warning, message: analyticsError)
      }

      if cachedSnapshot == nil && analyticsError == nil {
        ProgressView(NSLocalizedString("Loading Study Statistics", comment: ""))
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .frame(minHeight: 160)
      } else if cachedSnapshot != nil {
        metricsHeroCard
          .frame(height: budget.hero)
        primaryChartsRow
          .frame(height: budget.charts)
        activityHeatmapCard
          .frame(height: max(0, budget.heatmap))
      } else {
        VStack(spacing: 10) {
          Image(systemName: "chart.bar.xaxis")
            .font(LearningFont.metricLarge)
            .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
          Text(NSLocalizedString("Study statistics are temporarily unavailable.", comment: ""))
            .font(LearningFont.callout)
            .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
            .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
  }

  // MARK: - Period Control Bar

  var periodControlBar: some View {
    let primaryText = LearningTheme.primaryText(for: visualStyle)
    let secondaryText = LearningTheme.secondaryText(for: visualStyle)

    return HStack(spacing: 8) {
      LearningSegmentedControl(
        options: StatisticsDashboardPeriod.allCases,
        selection: periodBinding,
        title: \.localizedTitle
      )
      .accessibilityLabel(NSLocalizedString("Statistics Period", comment: ""))

      HStack(spacing: 4) {
        DayChevronButton(
          systemImage: "chevron.left",
          accessibilityLabel: NSLocalizedString("Previous Period", comment: ""),
          isEnabled: canShiftPeriodBackward
        ) {
          shiftPeriod(by: -1)
        }

        Text(periodRangeLabel)
          .font(.caption.weight(.semibold).monospacedDigit())
          .foregroundStyle(primaryText)
          .lineLimit(1)
          .frame(minWidth: 96, alignment: .center)
          .contentTransition(.numericText())
          .animation(
            LearningMotion.resolve(LearningMotion.digitFlip, reduceMotion: reduceMotion),
            value: periodRangeLabel
          )
          .accessibilityLabel(String(format: NSLocalizedString("Period: %@", comment: ""), String(describing: periodRangeLabel)))

        DayChevronButton(
          systemImage: "chevron.right",
          accessibilityLabel: NSLocalizedString("Next Period", comment: ""),
          isEnabled: canShiftPeriodForward
        ) {
          shiftPeriod(by: 1)
        }
      }

      Button {
        goToCurrentPeriod()
      } label: {
        Text(NSLocalizedString("Today", comment: ""))
          .font(.caption.weight(.semibold))
          .foregroundStyle(isViewingCurrentPeriod ? secondaryText : LearningTheme.sectionAccent(for: visualStyle))
          .padding(.horizontal, 10)
          .padding(.vertical, 4.5)
          .background(
            isViewingCurrentPeriod
              ? LearningTheme.nestedOverlay(for: visualStyle, alpha: 0.03)
              : LearningTheme.accentBadgeFill(for: visualStyle),
            in: Capsule()
          )
          .overlay(
            Capsule()
              .strokeBorder(
                isViewingCurrentPeriod
                  ? LearningTheme.hairline(for: visualStyle)
                  : LearningTheme.accentBadgeBorder(for: visualStyle),
                lineWidth: LearningTheme.thinBorderWidth
              )
          )
      }
      .buttonStyle(MarginPressButtonStyle(scale: 0.96, opacity: 0.88))
      .disabled(isViewingCurrentPeriod)
      .accessibilityLabel(NSLocalizedString("Back to Today", comment: ""))

      Spacer(minLength: 8)

      UnifiedStudyTimeControlView()
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  func setDashboardPeriod(_ newPeriod: StatisticsDashboardPeriod) {
    guard newPeriod != dashboardPeriod else { return }
    withAnimation(LearningMotion.resolve(LearningMotion.selection, reduceMotion: reduceMotion)) {
      dashboardPeriod = newPeriod
      pinnedTrendDate = nil
      trendSelectionResetToken &+= 1
    }
  }

  func shiftPeriod(by offset: Int) {
    let anchor = clampedAnchorDate
    let candidate: Date?
    switch dashboardPeriod {
    case .day:
      candidate = calendar.date(byAdding: .day, value: offset, to: anchor)
    case .week:
      candidate = calendar.date(byAdding: .day, value: offset * 7, to: anchor)
    case .month:
      candidate = calendar.date(byAdding: .month, value: offset, to: anchor)
    }
    guard let candidate else { return }
    let earliest = earliestDataDay
    let target = max(earliest, min(calendar.startOfDay(for: candidate), todayStart))
    guard !calendar.isDate(target, inSameDayAs: anchor) else { return }
    withAnimation(LearningMotion.resolve(LearningMotion.selection, reduceMotion: reduceMotion)) {
      periodAnchorDate = target
      pinnedTrendDate = nil
      trendSelectionResetToken &+= 1
    }
  }

  func goToCurrentPeriod() {
    guard !isViewingCurrentPeriod else { return }
    withAnimation(LearningMotion.resolve(LearningMotion.selection, reduceMotion: reduceMotion)) {
      periodAnchorDate = todayStart
      pinnedTrendDate = nil
      trendSelectionResetToken &+= 1
    }
  }

  /// 趋势图点击某天时：把全局锚定日移到该天（周期不变），并按需置顶。
  var displayedMetricsDate: Date {
    clampedAnchorDate
  }

  func selectStatisticsDate(_ date: Date, pinInTrend: Bool = false) {
    let earliest = earliestDataDay
    let day = max(earliest, min(calendar.startOfDay(for: date), todayStart))
    periodAnchorDate = day
    trendSelectionResetToken &+= 1
    pinnedTrendDate = pinInTrend ? day : nil
  }

  func shiftMetricsDate(from day: Date, by offset: Int, firstDay: Date, today: Date) {
    guard let target = calendar.date(byAdding: .day, value: offset, to: day),
          target >= firstDay, target <= today else { return }
    withAnimation(LearningMotion.resolve(LearningMotion.selection, reduceMotion: reduceMotion)) {
      selectStatisticsDate(target)
    }
  }

  func elevatedCard<Content: View>(
    padding: CGFloat = 16,
    @ViewBuilder content: () -> Content
  ) -> some View {
    content()
      .arcGlassCard(padding: padding)
  }

  // MARK: - Hero KPI Row

  static var metricValueFont: Font { LearningFont.metricMedium.monospacedDigit() }

  /// 当前全局周期汇总（若包含今天则叠加尚未落盘的实时学习时长）。
  var periodLiveStudySeconds: Int {
    let summary = snapshot.heatmapPeriodSummary(in: periodRange)
    let includesToday = periodStart <= todayStart && periodEnd >= todayStart
    let live = includesToday ? studyTracker.liveUnsavedSeconds(since: todayStart) : 0
    return summary.totalStudySeconds + live
  }

  var metricsHeroCard: some View {
    let summary = snapshot.heatmapPeriodSummary(in: periodRange)
    let primaryText = LearningTheme.primaryText(for: visualStyle)
    let secondaryText = LearningTheme.secondaryText(for: visualStyle)
    let hairline = LearningTheme.hairline(for: visualStyle)

    let newWordsValue = summary.totalNewWords
    let reviewsValue = summary.totalReviews
    let capturesValue = summary.totalCaptures

    return HStack(alignment: .center, spacing: 0) {
      // 主指标：学习时长
      VStack(alignment: .leading, spacing: 2) {
        HStack(spacing: 8) {
          StatisticsMetricLabel(
            text: NSLocalizedString("Study Duration", comment: ""),
            tint: Self.activityAccent
          )
          Text(periodRangeLabel)
            .font(.caption2.monospacedDigit())
            .foregroundStyle(secondaryText)
          if snapshot.dueCount > 0 {
            HStack(spacing: 4) {
              Circle()
                .fill(LearningTheme.warningOrange)
                .frame(width: 5, height: 5)
              Text(
                String(
                  format: NSLocalizedString("%@ due today", comment: ""),
                  String(describing: snapshot.dueCount)
                )
              )
                .font(.caption2.monospacedDigit())
                .foregroundStyle(LearningTheme.warningOrange)
            }
          }
        }
        .lineLimit(1)

        Text(Self.formatDurationText(seconds: periodLiveStudySeconds))
          .font(LearningFont.heroMetric.monospacedDigit())
          .foregroundStyle(primaryText)
          .lineLimit(1)
          .minimumScaleFactor(0.72)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.trailing, 12)

      Rectangle()
        .fill(hairline)
        .frame(width: 1)
        .padding(.vertical, 2)

      // 次级指标：新词 / 复习 / 捕获，细线分隔
      HStack(spacing: 0) {
        heroSecondaryMetric(
          label: NSLocalizedString("New Words", comment: ""),
          value: newWordsValue,
          tint: LearningTheme.softBlue
        )
        Rectangle()
          .fill(hairline)
          .frame(width: 1)
          .padding(.vertical, 6)
        heroSecondaryMetric(
          label: NSLocalizedString("Review", comment: ""),
          value: reviewsValue,
          tint: LearningTheme.pomodoroGreen
        )
        Rectangle()
          .fill(hairline)
          .frame(width: 1)
          .padding(.vertical, 6)
        heroSecondaryMetric(
          label: NSLocalizedString("Capture", comment: ""),
          value: capturesValue,
          tint: LearningTheme.amber
        )
      }
      .frame(maxWidth: 280)
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 10)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    .arcGlassCard(padding: 0)
  }

  func heroSecondaryMetric(label: String, value: Int, tint: Color) -> some View {
    VStack(alignment: .leading, spacing: 3) {
      StatisticsMetricLabel(text: label, tint: tint)
      MarginNumericText(
        value: value,
        font: Self.metricValueFont,
        color: LearningTheme.primaryText(for: visualStyle)
      )
      .lineLimit(1)
      .minimumScaleFactor(0.8)
    }
    .padding(.horizontal, 12)
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  func dashboardDayLabel(for day: Date) -> String {
    if calendar.isDateInToday(day) { return NSLocalizedString("Today", comment: "") }
    if calendar.isDateInYesterday(day) { return NSLocalizedString("Yesterday", comment: "") }
    let sameYear = calendar.component(.year, from: day) == calendar.component(.year, from: .now)
    return sameYear ? Self.sameYearDayFormatter.string(from: day) : Self.otherYearDayFormatter.string(from: day)
  }
}
