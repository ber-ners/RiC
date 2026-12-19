import Charts
import Defaults
import SwiftUI

enum StatisticsActivityPeriod: String, CaseIterable, Identifiable {
  case today = "today"
  case month = "month"
  case lastSevenDays = "lastSevenDays"

  var id: String { rawValue }

  var displayName: String {
    switch self {
    case .today: return NSLocalizedString("Today", comment: "")
    case .month: return NSLocalizedString("Month", comment: "")
    case .lastSevenDays: return NSLocalizedString("7 Days", comment: "")
    }
  }

  func startDate(through today: Date, calendar: Calendar) -> Date {
    switch self {
    case .today: return today
    case .month: return calendar.dateInterval(of: .month, for: today)?.start ?? today
    case .lastSevenDays:
      return calendar.date(byAdding: .day, value: -6, to: today).map { calendar.startOfDay(for: $0) } ?? today
    }
  }

  func studySeconds(in metrics: StreakAndFocusMetrics) -> Int {
    switch self {
    case .today: return metrics.todayStudySeconds
    case .month: return metrics.monthStudySeconds
    case .lastSevenDays: return metrics.weekStudySeconds
    }
  }
}

struct RingSlice: Identifiable {
  let id: String
  let label: String
  let count: Int
  let color: Color
  let gradientStart: Color
  let gradientEnd: Color
}

nonisolated struct StatisticsRingSectorShape: Shape {
  var start: Double
  var end: Double
  var outerRadius: CGFloat = StatisticsRingData.defaultOuterRadius
  var innerRadius: CGFloat = StatisticsRingData.defaultInnerRadius

  var animatableData: AnimatablePair<Double, Double> {
    get { AnimatablePair(start, end) }
    set {
      start = newValue.first
      end = newValue.second
    }
  }

  func path(in rect: CGRect) -> Path {
    let span = end - start
    guard span > 0 else { return Path() }

    let center = CGPoint(x: rect.midX, y: rect.midY)
    if span >= 2 * .pi - 0.0001 {
      var path = Path()
      for radius in [outerRadius, innerRadius] {
        path.addEllipse(in: CGRect(
          x: center.x - radius, y: center.y - radius,
          width: radius * 2, height: radius * 2
        ))
      }
      return path
    }

    return StatisticsRingData.sectorPath(
      center: center,
      start: start,
      end: end,
      outerRadius: outerRadius,
      innerRadius: innerRadius
    )
  }
}

nonisolated struct StatisticsRingData {
  static let defaultDiameter: CGFloat = 132
  static let referenceDiameter: CGFloat = 146
  static let outerRatio: CGFloat = 65 / referenceDiameter
  static let innerRatio: CGFloat = 43 / referenceDiameter
  static let defaultOuterRadius: CGFloat = defaultDiameter * outerRatio
  static let defaultInnerRadius: CGFloat = defaultDiameter * innerRatio

  let slices: [RingSlice]
  let sectors: [Sector]
  let totalCount: Int
  let diameter: CGFloat
  let outerRadius: CGFloat
  let innerRadius: CGFloat

  var ringWidth: CGFloat { outerRadius - innerRadius }

  struct Sector: Identifiable {
    let slice: RingSlice
    let shape: StatisticsRingSectorShape

    var id: String { slice.id }
  }

  init(slices: [RingSlice], diameter: CGFloat = StatisticsRingData.defaultDiameter) {
    self.slices = slices
    let clampedDiameter = max(48, diameter)
    self.diameter = clampedDiameter
    let outer = clampedDiameter * Self.outerRatio
    let inner = clampedDiameter * Self.innerRatio
    self.outerRadius = outer
    self.innerRadius = inner

    let positiveSlices = slices.filter { $0.count > 0 }
    let total = positiveSlices.reduce(0) { $0 + $1.count }
    totalCount = total

    // Keep zero-count sectors in place so they can expand from their neighbors.
    let smallestCount = positiveSlices.map(\.count).min() ?? 0
    let halfGap = positiveSlices.count > 1
      ? min(0.023, .pi * Double(smallestCount) / Double(total) * 0.32)
      : 0
    var angle = -Double.pi / 2
    sectors = slices.map { slice in
      let nextAngle = angle + 2 * .pi * Double(slice.count) / Double(max(1, total))
      let gap = slice.count > 0 ? halfGap : 0
      let shape = StatisticsRingSectorShape(
        start: angle + gap,
        end: nextAngle - gap,
        outerRadius: outer,
        innerRadius: inner
      )
      angle = nextAngle
      return Sector(slice: slice, shape: shape)
    }
  }

  func sliceID(at point: CGPoint) -> String? {
    let dx = point.x - diameter / 2
    let dy = point.y - diameter / 2
    let distanceSquared = dx * dx + dy * dy
    guard distanceSquared >= innerRadius * innerRadius,
          distanceSquared <= outerRadius * outerRadius else { return nil }
    let bounds = CGRect(x: 0, y: 0, width: diameter, height: diameter)
    return sectors.first { $0.shape.path(in: bounds).contains(point, eoFill: true) }?.id
  }

  static func sectorPath(
    center: CGPoint,
    start: Double,
    end: Double,
    outerRadius: CGFloat,
    innerRadius: CGFloat
  ) -> Path {
    let outer = outerRadius
    let inner = innerRadius
    let corner = min(3, inner * (end - start) * 0.21)
    let outerInset = corner / outer
    let innerInset = corner / inner

    func point(_ radius: CGFloat, _ angle: Double) -> CGPoint {
      CGPoint(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle))
    }

    var path = Path()
    path.move(to: point(outer, start + outerInset))
    path.addArc(
      center: center, radius: outer,
      startAngle: .radians(start + outerInset), endAngle: .radians(end - outerInset), clockwise: false
    )
    path.addQuadCurve(to: point(outer - corner, end), control: point(outer, end))
    path.addLine(to: point(inner + corner, end))
    path.addQuadCurve(to: point(inner, end - innerInset), control: point(inner, end))
    path.addArc(
      center: center, radius: inner,
      startAngle: .radians(end - innerInset), endAngle: .radians(start + innerInset), clockwise: true
    )
    path.addQuadCurve(to: point(inner + corner, start), control: point(inner, start))
    path.addLine(to: point(outer - corner, start))
    path.addQuadCurve(to: point(outer, start + outerInset), control: point(outer, start))
    path.closeSubpath()
    return path
  }
}

struct StatisticsRingSidebar: View {
  @Binding var period: StatisticsActivityPeriod
  let data: StatisticsRingData
  let studySeconds: Int
  let periodStart: Date
  /// 由全局周期驱动时为 false：隐藏独立分段控件，仅展示当前周期标题，避免重复冲突。
  var showsPeriodControl: Bool = true
  var periodTitle: String? = nil
  var includesLiveStudyTime: Bool = true

  @Environment(\.learningVisualStyle) var visualStyle
  @Environment(\.accessibilityReduceMotion) var reduceMotion
  @State var chartHoverID: String?
  @State var legendHoverID: String?
  @State var pinnedID: String?

  var activeSlice: RingSlice? {
    guard let id = legendHoverID ?? chartHoverID ?? pinnedID else { return nil }
    return data.slices.first { $0.id == id }
  }

  var body: some View {
    let active = activeSlice

    VStack(alignment: .leading, spacing: 5) {
      if showsPeriodControl {
        LearningSegmentedControl(options: StatisticsActivityPeriod.allCases, selection: $period, title: \.displayName)
      } else if let periodTitle {
        Text(periodTitle)
          .font(.caption.weight(.semibold))
          .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
          .frame(maxWidth: .infinity, alignment: .leading)
          .lineLimit(1)
      }
      ring(active: active)
        .frame(maxWidth: .infinity, alignment: .center)

      LazyVGrid(
        columns: [
          GridItem(.flexible(), spacing: 5, alignment: .leading),
          GridItem(.flexible(), spacing: 5, alignment: .leading)
        ],
        alignment: .leading,
        spacing: 4
      ) {
        ForEach(data.slices) { slice in
          legendButton(slice, isSelected: active?.id == slice.id)
        }
      }

      StatisticsRingStudyDuration(
        baseSeconds: studySeconds,
        periodStart: periodStart,
        includesLiveTime: includesLiveStudyTime
      )
    }
    .padding(.horizontal, 10)
    .padding(.vertical, 8)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .onChange(of: period) { _, _ in
      chartHoverID = nil
      legendHoverID = nil
      pinnedID = nil
    }
    .onChange(of: periodStart) { _, _ in
      chartHoverID = nil
      legendHoverID = nil
      pinnedID = nil
    }
  }

  func ring(active: RingSlice?) -> some View {
    let totalValue = active?.count ?? data.totalCount
    return ZStack {
      Circle()
        .strokeBorder(LearningTheme.nestedOverlay(for: visualStyle, alpha: 0.07), lineWidth: data.ringWidth)
        .frame(width: data.outerRadius * 2, height: data.outerRadius * 2)
        .opacity(data.totalCount == 0 ? 1 : 0)

      ForEach(data.sectors) { sector in
        let dimmed = active.map { $0.count > 0 && $0.id != sector.id } ?? false
        sector.shape
          .fill(
            LinearGradient(
              colors: [sector.slice.gradientStart, sector.slice.gradientEnd],
              startPoint: .topLeading, endPoint: .bottomTrailing
            ),
            style: FillStyle(eoFill: true)
          )
          .opacity(dimmed ? 0.34 : 1)
      }

      VStack(spacing: 1) {
        // 环心数字随 hover 频繁切换，直接刷新文本不做数字翻牌动画，避免悬停期间持续离屏合成。
        Text("\(totalValue)")
          .font(LearningFont.metricMedium.monospacedDigit())
          .foregroundStyle(LearningTheme.primaryText(for: visualStyle))
          .lineLimit(1)
          .minimumScaleFactor(0.8)
        if let active {
          Text(active.label)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(active.color)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
          if data.totalCount > 0 {
            Text((Double(active.count) / Double(data.totalCount)).formatted(.percent.precision(.fractionLength(0))))
              .font(LearningFont.pt10Medium.monospacedDigit())
              .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
          }
        }
      }
      .padding(.horizontal, 6)
      .allowsHitTesting(false)
      .accessibilityElement(children: .combine)
    }
    .frame(width: data.diameter, height: data.diameter)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("statistics-activity-ring")
    .contentShape(Rectangle())
    .onContinuousHover { phase in
      let hit: String?
      switch phase {
      case .active(let point): hit = data.sliceID(at: point)
      case .ended: hit = nil
      }
      if chartHoverID != hit {
        withAnimation(LearningMotion.resolve(LearningMotion.hover, reduceMotion: reduceMotion)) {
          chartHoverID = hit
        }
      }
    }
    .gesture(SpatialTapGesture().onEnded { value in
      togglePin(data.sliceID(at: value.location))
    })
  }

  func legendButton(_ slice: RingSlice, isSelected: Bool) -> some View {
    let pillShape = RoundedRectangle(cornerRadius: 7, style: .continuous)
    return Button {
      togglePin(slice.id)
    } label: {
      HStack(spacing: 4) {
        Circle()
          .fill(slice.color)
          .frame(width: 6.5, height: 6.5)
        Text(slice.label)
          .font(LearningFont.pt10p5Medium)
          .foregroundStyle(isSelected ? .primary : .secondary)
          .lineLimit(1)
          .minimumScaleFactor(0.85)
        Spacer(minLength: 2)
        Text(slice.count.formatted())
          .font(LearningFont.pt10p5SemiboldRounded.monospacedDigit())
          .foregroundStyle(LearningTheme.primaryText(for: visualStyle))
          .lineLimit(1)
      }
      .padding(.horizontal, 6)
      .padding(.vertical, 3)
      .background(
        isSelected
          ? slice.color.opacity(0.16)
          : LearningTheme.nestedOverlay(for: visualStyle, alpha: 0.035),
        in: pillShape
      )
      .overlay {
        pillShape.strokeBorder(
          isSelected
            ? slice.color.opacity(0.45)
            : LearningTheme.hairline(for: visualStyle),
          lineWidth: isSelected ? 0.9 : 0.5
        )
      }
      .contentShape(pillShape)
    }
    .buttonStyle(MarginPressButtonStyle(scale: 0.96))
    .accessibilityAddTraits(pinnedID == slice.id ? .isSelected : [])
    .onHover { hovering in
      withAnimation(LearningMotion.resolve(LearningMotion.hover, reduceMotion: reduceMotion)) {
        if hovering {
          legendHoverID = slice.id
        } else if legendHoverID == slice.id {
          legendHoverID = nil
        }
      }
    }
  }

  func togglePin(_ id: String?) {
    withAnimation(LearningMotion.resolve(LearningMotion.selection, reduceMotion: reduceMotion)) {
      pinnedID = pinnedID == id ? nil : id
    }
  }
}

struct StatisticsRingStudyDuration: View {
  let baseSeconds: Int
  let periodStart: Date
  var includesLiveTime: Bool = true

  @Environment(\.learningVisualStyle) var visualStyle
  @Default(.learningWindowSurface) private var windowSurface
  @State var studyTracker = StudyTimeTracker.shared

  var body: some View {
    let liveSeconds = includesLiveTime ? studyTracker.liveUnsavedSeconds(since: periodStart) : 0
    let total = baseSeconds + liveSeconds
    let pillShape = RoundedRectangle(cornerRadius: 7, style: .continuous)

    HStack(spacing: 4) {
      Text(NSLocalizedString("Study Duration", comment: ""))
        .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
      Spacer(minLength: 0)
      // 1Hz 实时时长直接刷新文本，不做每秒数字过渡动画。
      Text(StatisticsDashboardView.formatDurationText(seconds: total))
        .fontWeight(.semibold)
        .monospacedDigit()
    }
    .font(LearningFont.pt10p5Medium)
    .lineLimit(1)
    .minimumScaleFactor(0.85)
    .padding(.horizontal, 7)
    .padding(.vertical, 3)
    .background(
      (windowSurface == .glass ? Color.clear : LearningTheme.nestedOverlay(for: visualStyle, alpha: 0.035)),
      in: pillShape
    )
    .overlay(
      pillShape.strokeBorder(LearningTheme.hairline(for: visualStyle), lineWidth: 0.5)
    )
    .accessibilityElement(children: .combine)
  }
}

nonisolated struct ActivityCalendarPosition: LayoutValueKey {
  enum Value {
    case weekday(Int)
    case month(Int)
    case day(column: Int, row: Int)
  }

  static let defaultValue = Value.weekday(0)
}

