import Defaults
import Observation
import SwiftUI

/// 复习卡片专属动效调优：在 `LearningMotion` 统一 token 基础上略收紧时长，
/// 让切卡、翻面展开与撤销更轻快跟手，同时保持 Margin 的克制质感。
enum ReviewSessionMotion {
  /// 评分退场 / Again 回队列：略短响应，避免与下一张补位叠加拖尾。
  static let cardExit: Animation = LearningMotion.reviewCardExit.speed(1.25)
  /// 新卡补位：略快回位，保持原有阻尼曲线。
  static let cardEnter: Animation = LearningMotion.reviewCardEnter.speed(1.22)
  /// ⌘Z 撤销恢复卡片：更短促跟手。
  static let undo: Animation = LearningMotion.reviewCardEnter.speed(1.4)
  /// 答案分段展开：缩短淡入上移时长。
  static let answerReveal: Animation = LearningMotion.answerReveal.speed(1.2)
  /// 答案分段错峰步进（40ms），4 段累计最大延迟 120ms，保持轻快不拖尾。
  static let answerRevealStaggerStep: Double = 0.04
  /// 完成态徽章落位：收敛柔和回弹。
  static let completion: Animation = LearningMotion.softSpring.speed(1.2)
  static let morph: Animation = LearningMotion.morph.speed(1.15)
  static let reveal: Animation = LearningMotion.reveal.speed(1.15)
}

/// 复习会话的非响应式运行时状态：这些字段不参与视图渲染，
/// 放入普通引用类型避免切卡 / 防抖 / 测高记录触发整页 body 重算。
@MainActor
final class ReviewSessionRuntime {
  var protectedCardIdentity: String?
  var isCardTransitioning = false
  var pendingDailyPlan: DailyReviewPlan?
  /// 递增的切卡动画令牌：新动画或视图离场时令旧 completion 失效。
  var cardTransitionToken = 0
  var cardStartTime: Date = .now
  var syncedNoteItemId: String?
  var noteSaveTask: Task<Void, Never>?
}

/// 评分反馈胶囊状态隔离：仅反馈胶囊自身观察变化，避免显示/隐藏反馈时重算整张卡片。
@MainActor
@Observable
final class ReviewFeedbackController {
  var feedback: ReviewRatingFeedback?
  @ObservationIgnored private var dismissTask: Task<Void, Never>?
  @ObservationIgnored private var presentationToken = 0

  func show(_ feedback: ReviewRatingFeedback?, reduceMotion: Bool) {
    dismissTask?.cancel()
    dismissTask = nil
    presentationToken &+= 1
    let token = presentationToken
    let animation = LearningMotion.resolve(ReviewSessionMotion.reveal, reduceMotion: reduceMotion)
    withAnimation(animation) {
      self.feedback = feedback
    }
    guard let feedback else { return }
    let text = feedback.text
    dismissTask = Task { @MainActor [weak self] in
      try? await Task.sleep(for: .milliseconds(1400))
      guard !Task.isCancelled, let self, self.presentationToken == token else { return }
      withAnimation(animation) {
        if self.feedback?.text == text {
          self.feedback = nil
        }
      }
      self.dismissTask = nil
    }
  }

  func cancel() {
    dismissTask?.cancel()
    dismissTask = nil
    presentationToken &+= 1
    feedback = nil
  }
}

enum ReviewQueueScope {
  case dailyCapture
  case wordbook
}

enum ReviewQueueItem: Identifiable {
  case vocabulary(Vocabulary)
  case wordbook(PlannedWordbookItem)

  var id: String {
    switch self {
    case .vocabulary(let vocab):
      return "vocab:\(vocab.id.uuidString)"
    case .wordbook(let item):
      return "plan:\(item.entry.normalizedWord)"
    }
  }

  var isWordbook: Bool {
    if case .wordbook = self { return true }
    return false
  }

  var normalizedWord: String {
    switch self {
    case .vocabulary(let vocab):
      return vocab.word
    case .wordbook(let item):
      return item.entry.normalizedWord.lowercased()
    }
  }

  var displayWord: String {
    switch self {
    case .vocabulary(let vocab):
      return vocab.displayWord
    case .wordbook(let item):
      return item.entry.word
    }
  }

  var partOfSpeech: String? {
    switch self {
    case .vocabulary(let vocab):
      return vocab.partOfSpeech
    case .wordbook(let item):
      return item.entry.pos
    }
  }

  var phonetic: String? {
    switch self {
    case .vocabulary(let vocab):
      return vocab.phonetic
    case .wordbook(let item):
      return item.entry.phonetic
    }
  }

  var meaning: String? {
    switch self {
    case .vocabulary(let vocab):
      return vocab.meaning
    case .wordbook(let item):
      return item.entry.meaning
    }
  }

  var lexiconName: String? {
    switch self {
    case .vocabulary(let vocab):
      return vocab.matchedLexiconName
    case .wordbook(let item):
      return item.sourceName
    }
  }

  var sentenceText: String? {
    switch self {
    case .vocabulary(let vocab):
      return vocab.primaryCapture?.contextSentence?.trimmingCharacters(in: .whitespacesAndNewlines)
    case .wordbook(let item):
      return item.practiceExample?.trimmingCharacters(in: .whitespacesAndNewlines)
    }
  }

  var sentenceLabel: String {
    switch self {
    case .vocabulary(let vocab):
      guard let capture = vocab.primaryCapture else { return NSLocalizedString("Example Sentence", comment: "") }
      if capture.resolvedCaptureMode == .lexiconPlan { return NSLocalizedString("Study Example", comment: "") }
      if capture.resolvedCaptureMode == .manualInput && capture.resolvedContextStatus != .manualAdded {
        return NSLocalizedString("Collect Example", comment: "")
      }
      return NSLocalizedString("Collect Original Sentence", comment: "")
    case .wordbook(let item):
      if item.personalizedExample != nil { return NSLocalizedString("AI Practice Sentence", comment: "") }
      if item.copiedSentence != nil { return NSLocalizedString("Original Sentences Captured Yesterday", comment: "") }
      return item.hasOriginalEntry ? NSLocalizedString("Wordbook Original Example", comment: "") : NSLocalizedString("Study Example", comment: "")
    }
  }

  var surfaceForm: String? {
    switch self {
    case .vocabulary(let vocab):
      return vocab.primaryCapture?.surfaceForm
    case .wordbook(let item):
      return item.entry.word
    }
  }

  var cardState: FSRSCardState {
    switch self {
    case .vocabulary(let vocab):
      return FSRSCardState(
        state: vocab.resolvedFSRSState,
        stability: vocab.stability,
        difficulty: vocab.difficulty,
        elapsedDays: vocab.elapsedDays,
        scheduledDays: vocab.scheduledDays,
        reps: vocab.reps,
        lapses: vocab.lapses,
        lastReviewAt: vocab.lastReviewAt,
        dueAt: vocab.dueAt
      )
    case .wordbook:
      return FSRSCardState()
    }
  }
}

/// 原句主动回忆 + 每日词书 FSRS 复习视图（方案 1 Arc 液态玻璃统一版）。

/// 评分后的退场语义：决定卡片离场方向与下一张补位方式。
enum ReviewCardExitSemantic: Equatable {
  /// Again：卡片落回队列，稍后重新出现。
  case requeue
  /// Hard：轻微侧移，提示需要更快巩固。
  case hold
  /// Good：向前推进，下一张顺滑补位。
  case advance
  /// Easy：更明确地向前推进。
  case leap
  /// 标记已掌握。
  case mastered
  /// 跳过（不改动评分状态）。
  case skipped

  var animation: Animation {
    switch self {
    case .requeue, .hold:
      return ReviewSessionMotion.cardExit
    case .advance, .leap:
      return ReviewSessionMotion.cardEnter
    case .mastered:
      return ReviewSessionMotion.morph
    case .skipped:
      return ReviewSessionMotion.reveal
    }
  }

  var enterOffset: CGSize {
    switch self {
    case .requeue: return CGSize(width: 0, height: -14)
    case .hold: return CGSize(width: 14, height: 0)
    case .advance, .leap: return CGSize(width: 28, height: 0)
    case .mastered: return CGSize(width: 0, height: 12)
    case .skipped: return CGSize(width: 0, height: 12)
    }
  }

  var exitOffset: CGSize {
    switch self {
    case .requeue: return CGSize(width: 0, height: 22)
    case .hold: return CGSize(width: -16, height: 0)
    case .advance: return CGSize(width: -26, height: -3)
    case .leap: return CGSize(width: -32, height: -6)
    case .mastered: return CGSize(width: 0, height: -18)
    case .skipped: return CGSize(width: 0, height: -14)
    }
  }

  var enterScale: CGFloat {
    switch self {
    case .requeue, .hold: return 0.992
    case .advance, .leap: return 0.988
    case .mastered: return 0.992
    case .skipped: return 0.992
    }
  }

  var exitScale: CGFloat {
    switch self {
    case .requeue: return 0.975
    case .hold: return 0.988
    case .advance: return 0.988
    case .leap: return 0.98
    case .mastered: return 0.975
    case .skipped: return 0.985
    }
  }

  static func semantic(for rating: FSRSRating) -> ReviewCardExitSemantic {
    switch rating {
    case .again: return .requeue
    case .hard: return .hold
    case .good: return .advance
    case .easy: return .leap
    }
  }

  func feedback(for style: LearningVisualStyle) -> ReviewRatingFeedback? {
    switch self {
    case .requeue:
      return ReviewRatingFeedback(
        text: NSLocalizedString("Queued to practice again", comment: ""),
        tint: LearningTheme.coral,
        systemImage: "arrow.uturn.backward.circle"
      )
    case .hold:
      return ReviewRatingFeedback(
        text: NSLocalizedString("Scheduled sooner", comment: ""),
        tint: LearningTheme.warningOrange,
        systemImage: "clock.arrow.circlepath"
      )
    case .advance:
      return ReviewRatingFeedback(
        text: NSLocalizedString("Scheduled for review", comment: ""),
        tint: LearningTheme.pomodoroGreen,
        systemImage: "checkmark.circle"
      )
    case .leap:
      return ReviewRatingFeedback(
        text: NSLocalizedString("Scheduled further ahead", comment: ""),
        tint: LearningTheme.softBlue,
        systemImage: "forward.circle"
      )
    case .mastered:
      return ReviewRatingFeedback(
        text: NSLocalizedString("Marked as mastered", comment: ""),
        tint: LearningTheme.primaryAccent(for: style),
        systemImage: "checkmark.seal"
      )
    case .skipped:
      return nil
    }
  }
}

struct ReviewRatingFeedback {
  let text: String
  let tint: Color
  let systemImage: String
}

/// 评分反馈浮层：独立观察控制器，只有反馈胶囊随显示/隐藏刷新；
/// 使用静态半透明表面 + 细描边，避免实时投影离屏合成拖慢切卡。
struct ReviewRatingFeedbackOverlay: View {
  let controller: ReviewFeedbackController
  @Environment(\.learningVisualStyle) private var visualStyle
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    Group {
      if let feedback = controller.feedback {
        HStack(spacing: 6) {
          Image(systemName: feedback.systemImage)
            .font(.caption.weight(.semibold))
          Text(feedback.text)
            .font(.caption.weight(.medium))
        }
        .foregroundStyle(feedback.tint)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(
          Capsule().fill(LearningTheme.controlSurfaceFill(for: visualStyle))
        )
        .overlay(
          Capsule().strokeBorder(feedback.tint.opacity(0.08), lineWidth: LearningTheme.thinBorderWidth)
        )
        .padding(.bottom, 112)
        .allowsHitTesting(false)
        .accessibilityLabel(feedback.text)
        .transition(LearningMotion.offsetFadeTransition(offsetY: 6, reduceMotion: reduceMotion))
      }
    }
  }
}

/// 按阶段退场/补位的卡片过渡（遵守 reduceMotion）。
struct ReviewCardTransition: Transition {
  let semantic: ReviewCardExitSemantic
  let reduceMotion: Bool

  func body(content: Content, phase: TransitionPhase) -> some View {
    let offset: CGSize
    let scale: CGFloat
    switch phase {
    case .willAppear:
      offset = reduceMotion ? .zero : semantic.enterOffset
      scale = reduceMotion ? 1 : semantic.enterScale
    case .didDisappear:
      offset = reduceMotion ? .zero : semantic.exitOffset
      scale = reduceMotion ? 1 : semantic.exitScale
    case .identity:
      offset = .zero
      scale = 1
    }
    return content
      .offset(offset)
      .scaleEffect(scale)
      .opacity(phase == .identity ? 1 : 0)
  }
}

/// 分段展开容器：出现时按延迟逐段淡入上移，reduceMotion 时直接呈现。
struct ReviewStaggeredReveal<Content: View>: View {
  var delay: Double = 0
  var animation: Animation = ReviewSessionMotion.answerReveal
  var offsetY: CGFloat = 6
  var identity: String? = nil
  let reduceMotion: Bool
  @ViewBuilder var content: () -> Content
  @State private var isVisible = false
  @State private var revealToken = 0
  @State private var revealTask: Task<Void, Never>?

  private var clampedDelay: Double {
    min(max(delay, 0), 0.12)
  }

  private var resolvedOffsetY: CGFloat {
    LearningMotion.transitionOffsetY(offsetY, reduceMotion: reduceMotion)
  }

  var body: some View {
    content()
      .opacity(isVisible || reduceMotion ? 1 : 0)
      .offset(y: isVisible || reduceMotion ? 0 : resolvedOffsetY)
      .onAppear {
        startReveal()
      }
      .onDisappear {
        revealTask?.cancel()
        revealTask = nil
        revealToken &+= 1
      }
      .onChange(of: identity) { _, _ in
        restartReveal()
      }
      .onChange(of: reduceMotion) { _, newValue in
        if newValue {
          revealTask?.cancel()
          revealTask = nil
          revealToken &+= 1
          var transaction = Transaction()
          transaction.animation = nil
          withTransaction(transaction) {
            isVisible = true
          }
        }
      }
  }

  private func startReveal() {
    guard !reduceMotion else {
      var transaction = Transaction()
      transaction.animation = nil
      withTransaction(transaction) {
        isVisible = true
      }
      return
    }
    withAnimation(LearningMotion.resolve(animation.delay(clampedDelay), reduceMotion: reduceMotion)) {
      isVisible = true
    }
  }

  private func restartReveal() {
    revealTask?.cancel()
    revealTask = nil
    revealToken &+= 1
    let token = revealToken
    var transaction = Transaction()
    transaction.animation = nil
    withTransaction(transaction) {
      isVisible = false
    }
    guard !reduceMotion else {
      startReveal()
      return
    }
    // 延后一个主线程调度片再启动入场动画，避免同帧 false -> true 被 SwiftUI 合并跳过错峰。
    revealTask = Task { @MainActor in
      await Task.yield()
      guard !Task.isCancelled, token == revealToken else { return }
      revealTask = nil
      startReveal()
    }
  }
}

/// 完成态 Margin 质感徽章：外层嵌套光环 + 强调色半透明徽章 + 完成印记。
struct ReviewCompletionBadge: View {
  @Environment(\.learningVisualStyle) private var visualStyle
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var isVisible = false

  var body: some View {
    let accent = LearningTheme.primaryAccent(for: visualStyle)
    ZStack {
      Circle()
        .fill(LearningTheme.nestedOverlay(for: visualStyle, alpha: 0.045))
        .frame(width: 86, height: 86)
      Circle()
        .strokeBorder(LearningTheme.nestedOverlay(for: visualStyle, alpha: 0.06), lineWidth: LearningTheme.thinBorderWidth)
        .frame(width: 86, height: 86)
      Circle()
        .fill(LearningTheme.accentBadgeFill(for: visualStyle))
        .frame(width: 60, height: 60)
      Circle()
        .strokeBorder(accent.opacity(0.08), lineWidth: LearningTheme.thinBorderWidth)
        .frame(width: 60, height: 60)
      Image(systemName: "checkmark.seal.fill")
        .font(LearningFont.pt26Semibold)
        .foregroundStyle(accent)
        .symbolEffect(.bounce, value: isVisible)
        .symbolEffectsRemoved(reduceMotion)
    }
    .scaleEffect(isVisible || reduceMotion ? 1 : 0.9)
    .opacity(isVisible || reduceMotion ? 1 : 0)
    .onAppear {
      guard !reduceMotion else {
        isVisible = true
        return
      }
      withAnimation(LearningMotion.resolve(ReviewSessionMotion.completion, reduceMotion: reduceMotion)) {
        isVisible = true
      }
    }
  }
}

/// 完成态统计小格：数字翻牌 + 语义色，遵循 Margin 嵌套表面层级。
struct ReviewCompletionStatTile: View {
  @Environment(\.learningVisualStyle) private var visualStyle
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  let label: String
  let value: Int
  let tint: Color

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: LearningTheme.itemCornerRadius, style: .continuous)
    VStack(spacing: 3) {
      Text("\(value)")
        .font(LearningFont.metricMedium.monospacedDigit())
        .foregroundStyle(tint)
        .contentTransition(.numericText(value: Double(value)))
        .animation(LearningMotion.resolve(LearningMotion.digitFlip, reduceMotion: reduceMotion), value: value)
      Text(label)
        .font(.caption2.weight(.medium))
        .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
        .lineLimit(1)
    }
    .frame(maxWidth: .infinity)
    .padding(.vertical, 9)
    .padding(.horizontal, 6)
    .background(shape.fill(LearningTheme.nestedOverlay(for: visualStyle, alpha: 0.045)))
    .overlay(
      shape.strokeBorder(LearningTheme.nestedOverlay(for: visualStyle, alpha: 0.06), lineWidth: LearningTheme.thinBorderWidth)
    )
  }
}

/// 一次可撤销的评分/掌握操作：同时记录 FSRS 快照与队列/计数恢复所需上下文。
struct ReviewUndoEntry {
  let snapshot: ReviewUndoSnapshot
  let item: ReviewQueueItem
  let cardIndex: Int
  let wasRevealed: Bool
  let didInsertRetry: Bool
  let wasWordbook: Bool
  let wasMastered: Bool
  let didMaterializeVocabulary: Bool
}

/// 撤销评分后的队列恢复结果。
struct ReviewQueueUndoPlan {
  let queue: [ReviewQueueItem]
  let targetIndex: Int
}

/// 纯队列恢复规划：供撤销评分与单测复用，避免词书 Again 重试项残留。
enum ReviewQueueUndoPlanner {
  static func plan(queue: [ReviewQueueItem], entry: ReviewUndoEntry) -> ReviewQueueUndoPlan {
    var restoredQueue = queue
    if entry.didInsertRetry {
      // Again 重试项始终是带真实词条 ID 的 `.vocabulary` 项；词书原卡片 ID 是 `plan:<word>`，不能用 `entry.item.id` 匹配。
      let retryItemID = "vocab:\(entry.snapshot.vocabularyID.uuidString)"
      if let retryIndex = restoredQueue.lastIndex(where: { $0.id == retryItemID }),
         retryIndex >= entry.cardIndex {
        restoredQueue.remove(at: retryIndex)
      }
    }

    // 队列已完成或已重新排队：把撤销的词条放回原位置并回到该卡片。
    let needsRestoreItem = entry.cardIndex >= restoredQueue.count
      || restoredQueue[entry.cardIndex].id != entry.item.id
    if needsRestoreItem {
      if let existing = restoredQueue.firstIndex(where: { $0.id == entry.item.id }), existing != entry.cardIndex {
        let item = restoredQueue.remove(at: existing)
        let target = min(entry.cardIndex, restoredQueue.count)
        restoredQueue.insert(item, at: target)
      } else if !restoredQueue.contains(where: { $0.id == entry.item.id }) {
        let target = min(entry.cardIndex, restoredQueue.count)
        restoredQueue.insert(entry.item, at: target)
      }
    }

    let targetIndex = min(entry.cardIndex, max(0, restoredQueue.count - 1))
    return ReviewQueueUndoPlan(queue: restoredQueue, targetIndex: targetIndex)
  }
}
