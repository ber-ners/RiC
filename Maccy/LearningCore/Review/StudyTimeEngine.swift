import Foundation

/// 学习时段记录类型（兼容历史 `"timer"` / `"manual"` / `"reading"` 值）。
nonisolated public enum StudySessionKind: String, Codable, Sendable, CaseIterable {
  case autoInApp = "auto_app"
  case autoReading = "auto_reading"
  case focusTimer = "timer"
  case manual = "manual"
  case legacyReading = "reading"

  public var displayName: String {
    switch self {
    case .autoInApp:
      return NSLocalizedString("Automatic In-App Tracking", comment: "")
    case .autoReading, .legacyReading:
      return NSLocalizedString("Quiet Reading Tracking", comment: "")
    case .focusTimer:
      return NSLocalizedString("Focus Timer", comment: "")
    case .manual:
      return NSLocalizedString("Manual Entry", comment: "")
    }
  }

  public static func parse(_ raw: String) -> StudySessionKind {
    StudySessionKind(rawValue: raw) ?? .focusTimer
  }
}

/// 按自然日切分后的单日学习时长片段（确保跨零点学习精确归属到各自日期）。
nonisolated public struct StudyDaySlice: Sendable, Equatable {
  public let dayStart: Date
  public let startedAt: Date
  public let endedAt: Date
  public let durationSeconds: Int

  public init(dayStart: Date, startedAt: Date, endedAt: Date, durationSeconds: Int) {
    self.dayStart = dayStart
    self.startedAt = startedAt
    self.endedAt = endedAt
    self.durationSeconds = durationSeconds
  }
}

/// 纯函数时间切分引擎。
nonisolated public enum StudyTimeEngine {
  /// 将 `[start, end]` 连续区间按本地日历零点拆分为多个 `StudyDaySlice`，总秒数严格守恒。
  public static func splitByCalendarDay(
    start: Date,
    end: Date,
    calendar: Calendar = .current
  ) -> [StudyDaySlice] {
    let totalSeconds = Int(end.timeIntervalSince(start))
    guard totalSeconds > 0 else { return [] }

    var slices: [StudyDaySlice] = []
    var cursor = start
    var remainingSeconds = totalSeconds

    while remainingSeconds > 0 {
      let dayStart = calendar.startOfDay(for: cursor)
      guard let nextMidnight = calendar.date(byAdding: .day, value: 1, to: dayStart) else {
        slices.append(StudyDaySlice(
          dayStart: dayStart,
          startedAt: cursor,
          endedAt: cursor.addingTimeInterval(TimeInterval(remainingSeconds)),
          durationSeconds: remainingSeconds
        ))
        break
      }

      let secondsUntilMidnight = max(1, Int(nextMidnight.timeIntervalSince(cursor)))
      let sliceSeconds = min(remainingSeconds, secondsUntilMidnight)
      let sliceEnd = cursor.addingTimeInterval(TimeInterval(sliceSeconds))

      slices.append(StudyDaySlice(
        dayStart: dayStart,
        startedAt: cursor,
        endedAt: sliceEnd,
        durationSeconds: sliceSeconds
      ))

      cursor = sliceEnd
      remainingSeconds -= sliceSeconds
    }

    return slices
  }
}

/// 应用内自动计时状态机：支持前后台切换、无操作防挂机暂停、TTS 朗读免打扰与单卡复习耗时去重。
nonisolated public struct InAppStudyAccumulator: Sendable {
  public var idleThresholdSeconds: TimeInterval
  public var minimumFlushSeconds: Int
  public var checkpointIntervalSeconds: Int
  public var maxSingleStepSeconds: TimeInterval

  public var isEnabled: Bool = true
  public var isWindowActive: Bool = false
  public var isScreenAwake: Bool = true
  public var isManualFocusRunning: Bool = false
  public private(set) var activeSection: String? = nil

  public private(set) var isPausedForIdle: Bool = false
  public private(set) var activeSessionId: UUID? = nil
  public private(set) var sessionStartedAt: Date? = nil
  public private(set) var lastFlushedAt: Date? = nil
  public private(set) var lastTickAt: Date? = nil
  public private(set) var lastActiveAt: Date? = nil
  public private(set) var accumulatedSeconds: TimeInterval = 0
  public private(set) var flushedSecondsInSession: Int = 0
  public private(set) var creditedReviewSecondsInSession: Int = 0

  public init(
    idleThresholdSeconds: TimeInterval = 90,
    minimumFlushSeconds: Int = 5,
    checkpointIntervalSeconds: Int = 30,
    maxSingleStepSeconds: TimeInterval = 15
  ) {
    self.idleThresholdSeconds = max(15, idleThresholdSeconds)
    self.minimumFlushSeconds = max(1, minimumFlushSeconds)
    self.checkpointIntervalSeconds = max(10, checkpointIntervalSeconds)
    self.maxSingleStepSeconds = max(1, maxSingleStepSeconds)
  }

  public var canTrack: Bool {
    isEnabled && isWindowActive && isScreenAwake && !isManualFocusRunning && activeSection != nil
  }

  public var isActivelyRecording: Bool {
    canTrack && !isPausedForIdle
  }

  /// 当前尚未落盘的有效学习秒数（已扣除已提交复习卡计入的耗时）。
  public var unpersistedSeconds: Int {
    max(0, Int(accumulatedSeconds) - flushedSecondsInSession - creditedReviewSecondsInSession)
  }

  /// 本次连续会话累计有效秒数（用于前端实时展示）。
  public var liveSessionSeconds: Int {
    max(0, Int(accumulatedSeconds) - creditedReviewSecondsInSession)
  }

  public mutating func setActiveSection(_ section: String?) {
    activeSection = section
  }

  /// 心跳推进；达到 `checkpointIntervalSeconds` 或进入待机暂停时自动产出增量切片供持久化落盘。
  public mutating func tick(
    now: Date,
    idleSeconds: TimeInterval,
    isSpeaking: Bool,
    calendar: Calendar = .current
  ) -> (sessionId: UUID, section: String?, slices: [StudyDaySlice])? {
    guard canTrack else {
      lastTickAt = nil
      isPausedForIdle = false
      return nil
    }

    let effectiveIdle = isSpeaking ? 0 : max(0, idleSeconds)
    if effectiveIdle >= idleThresholdSeconds {
      isPausedForIdle = true
      lastTickAt = nil
      let pending = unpersistedSeconds
      if pending >= minimumFlushSeconds, let sessionId = activeSessionId {
        let sliceEnd = lastActiveAt ?? now
        let sliceStart = sliceEnd.addingTimeInterval(-TimeInterval(pending))
        let slices = StudyTimeEngine.splitByCalendarDay(start: sliceStart, end: sliceEnd, calendar: calendar)
        flushedSecondsInSession += pending
        lastFlushedAt = nil
        return (sessionId, activeSection, slices)
      }
      return nil
    }

    isPausedForIdle = false
    if sessionStartedAt == nil {
      sessionStartedAt = now
      lastFlushedAt = now
      activeSessionId = UUID()
    } else if lastFlushedAt == nil {
      lastFlushedAt = now
    }

    if let prev = lastTickAt {
      let delta = min(max(0, now.timeIntervalSince(prev)), maxSingleStepSeconds)
      accumulatedSeconds += delta
    }
    lastTickAt = now
    lastActiveAt = now

    let pending = unpersistedSeconds
    guard pending >= checkpointIntervalSeconds, let sessionId = activeSessionId else {
      return nil
    }

    let sliceEnd = now
    let sliceStart = sliceEnd.addingTimeInterval(-TimeInterval(pending))
    let slices = StudyTimeEngine.splitByCalendarDay(start: sliceStart, end: sliceEnd, calendar: calendar)
    flushedSecondsInSession += pending
    lastFlushedAt = sliceEnd
    return (sessionId, activeSection, slices)
  }

  /// 抵扣已经记录在 `ReviewLog.durationMs` 中的单卡复习耗时，防止与自动后台计时重复统计。
  /// 若单卡耗时超过 30 秒检查点导致部分秒数已提前落盘，返回需从当前会话持久化记录中扣减的秒数。
  @discardableResult
  public mutating func creditReviewDurationMs(_ durationMs: Int) -> Int {
    guard durationMs > 0 else { return 0 }
    let cappedMs = min(durationMs, LearningAnalyticsEngine.maxSingleReviewDurationMs)
    let reviewSeconds = cappedMs / 1000
    guard reviewSeconds > 0 else { return 0 }

    let deductFromUnpersisted = min(reviewSeconds, unpersistedSeconds)
    creditedReviewSecondsInSession += deductFromUnpersisted

    let remaining = reviewSeconds - deductFromUnpersisted
    let deductFromFlushed = min(remaining, flushedSecondsInSession)
    if deductFromFlushed > 0 {
      flushedSecondsInSession -= deductFromFlushed
      accumulatedSeconds = max(0, accumulatedSeconds - TimeInterval(deductFromFlushed))
    }
    return deductFromFlushed
  }

  /// 结算并重置当前应用内会话（窗口切换、失焦、休眠、退出时调用）。
  public mutating func flushAndReset(
    at now: Date,
    forceMinimum: Bool = true,
    calendar: Calendar = .current
  ) -> (sessionId: UUID, section: String?, slices: [StudyDaySlice])? {
    if isActivelyRecording, let prev = lastTickAt {
      let delta = min(max(0, now.timeIntervalSince(prev)), maxSingleStepSeconds)
      accumulatedSeconds += delta
      lastActiveAt = now
    }

    let pending = unpersistedSeconds
    let sessionId = activeSessionId ?? UUID()
    let section = activeSection
    let sliceEnd = lastActiveAt ?? now

    activeSessionId = nil
    sessionStartedAt = nil
    lastFlushedAt = nil
    lastTickAt = nil
    lastActiveAt = nil
    accumulatedSeconds = 0
    flushedSecondsInSession = 0
    creditedReviewSecondsInSession = 0
    isPausedForIdle = false

    let threshold = forceMinimum ? minimumFlushSeconds : 1
    guard pending >= threshold else {
      return nil
    }

    let sliceStart = sliceEnd.addingTimeInterval(-TimeInterval(pending))
    let slices = StudyTimeEngine.splitByCalendarDay(start: sliceStart, end: sliceEnd, calendar: calendar)
    return (sessionId, section, slices)
  }
}
