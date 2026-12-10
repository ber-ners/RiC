import AppKit
import Defaults
import Foundation
import OSLog

private let captureLogger = Logger(
  subsystem: Bundle.main.bundleIdentifier ?? "com.lexicontext.app",
  category: "CaptureCoordinator"
)

/// 捕获层统一协调器：挂载被动剪贴板与主动快捷键捕获，驱动过滤管线、词库自动对应、SwiftData 落库与静默反馈。
@MainActor
@Observable
final class CaptureCoordinator {
  static let shared = CaptureCoordinator()

  var lastCaptureBanner: String?
  var isShowingTransientFeedback: Bool = false
  var isPaused: Bool {
    get { Defaults[.ignoreEvents] }
    set { Defaults[.ignoreEvents] = newValue }
  }

  private let activeCapture = ActiveSelectionCapture()
  private let deduplicator = CaptureDeduplicator(windowSeconds: 60)
  private var feedbackClearTask: Task<Void, Never>?
  private var isProcessing = false
  private var pendingRawEvents: [(event: RawCaptureEvent, sourcePID: pid_t?)] = []

  private init() {}

  func start() {
    Clipboard.shared.clearHooks()
    Clipboard.shared.onNewCopy { [weak self] event in
      guard let self else { return }
      Task { @MainActor in
        await self.handlePassiveClipboardEvent(event)
      }
    }
    Clipboard.shared.start()
  }

  func triggerActiveSelectionCapture() {
    guard !isPaused else {
      showTransientFeedback(NSLocalizedString("Capture Paused", comment: ""))
      return
    }
    guard Defaults[.activeSelectionCaptureEnabled] else {
      showTransientFeedback(NSLocalizedString("Global selection capture is off. Enable it in Settings → Capture.", comment: ""))
      return
    }

    Task { @MainActor in
      do {
        let rawEvent = try await activeCapture.captureSelection()
        _ = await processRawEvent(rawEvent)
      } catch ActiveCaptureError.accessibilityPermissionMissing {
        Notifier.notifyAccessibilityRequired()
        showTransientFeedback(NSLocalizedString("Grant Accessibility permission to enable selection capture", comment: ""))
      } catch ActiveCaptureError.captureInProgress {
        // 防重入：静默忽略并发触发
        return
      } catch ActiveCaptureError.clipboardCannotBePreserved {
        showTransientFeedback(NSLocalizedString("Could not complete selection capture safely. Please copy the selected text directly.", comment: ""))
      } catch ActiveCaptureError.nothingSelected {
        showTransientFeedback(NSLocalizedString("No selected English text detected", comment: ""))
      } catch {
        return
      }
    }
  }

  private func handlePassiveClipboardEvent(_ event: ClipboardTextEvent) async {
    guard !isPaused, Defaults[.passiveClipboardCaptureEnabled] else { return }

    let rawEvent = RawCaptureEvent(
      rawText: event.text,
      contextSentence: nil,
      contextStatus: .wordOnly,
      captureMode: .passiveClipboard,
      sourceAppBundleId: event.sourceAppBundleId,
      sourceAppName: event.sourceAppName,
      capturedAt: event.capturedAt
    )
    _ = await processRawEvent(rawEvent, sourcePID: event.sourceAppPID)
  }

  @discardableResult
  func processRawEvent(_ rawEvent: RawCaptureEvent, sourcePID: pid_t? = nil) async -> CaptureOutcome {
    guard isCaptureAllowed(for: rawEvent.captureMode) else {
      if isPaused {
        pendingRawEvents.removeAll()
      }
      return .skipped(.capturePaused)
    }
    // 入队前截断，避免 8 个超大事件在队列里同时持有整段字符串。
    let event = boundedForQueue(rawEvent)
    if isProcessing {
      // 串行排队而非丢弃快速连复制事件（限制队列上限防突发积压）
      if pendingRawEvents.count < 8 {
        pendingRawEvents.append((event, sourcePID))
        return .queued
      }
      captureLogger.warning("Capture queue is full (\(self.pendingRawEvents.count) pending); dropping event.")
      return .skipped(.queueFull)
    }
    isProcessing = true
    let result = await performCapture(event, sourcePID: sourcePID)
    if pendingRawEvents.isEmpty {
      isProcessing = false
    } else {
      Task { @MainActor in
        while !self.pendingRawEvents.isEmpty {
          guard !self.isPaused else {
            self.pendingRawEvents.removeAll()
            break
          }
          let next = self.pendingRawEvents.removeFirst()
          guard self.isCaptureAllowed(for: next.event.captureMode) else { continue }
          _ = await self.performCapture(next.event, sourcePID: next.sourcePID)
        }
        self.isProcessing = false
      }
    }
    return result
  }

  private func isCaptureAllowed(for mode: CaptureMode) -> Bool {
    guard !isPaused else { return false }
    if mode == .passiveClipboard {
      return Defaults[.passiveClipboardCaptureEnabled]
    }
    return true
  }

  private func boundedForQueue(_ event: RawCaptureEvent) -> RawCaptureEvent {
    let text = CaptureTextBound.truncating(event.rawText)
    let sentence = event.contextSentence.map { CaptureTextBound.truncating($0) }
    guard text != event.rawText, sentence != event.contextSentence else { return event }
    return RawCaptureEvent(
      rawText: text,
      contextSentence: sentence,
      contextStatus: event.contextStatus,
      captureMode: event.captureMode,
      sourceAppBundleId: event.sourceAppBundleId,
      sourceAppName: event.sourceAppName,
      sourceWindowTitle: event.sourceWindowTitle,
      capturedAt: event.capturedAt
    )
  }

  func currentFilterConfig() -> CaptureFilterConfig {
    let intakeMode = Defaults[.captureIntakeMode]
    let allowLongText = Defaults[.autoExtractWordsFromPhrases]
      || Defaults[.captureWholeSentenceOnTier2]
      || intakeMode == .sentenceOnly
    let activeRegexPatterns: [String] = {
      let structured = Defaults[.customRegexRules]
      if !structured.isEmpty {
        return structured.filter(\.isEnabled).map(\.pattern)
      }
      return Defaults[.ignoreRegexp]
    }()
    return CaptureFilterConfig(
      maxLength: allowLongText ? 1500 : 300,
      maxSentenceLength: allowLongText ? 1500 : 400,
      intakeMode: intakeMode,
      filterURLsAndEmails: Defaults[.filterURLsAndEmails],
      filterFilePaths: Defaults[.filterFilePaths],
      filterTerminalCommands: Defaults[.filterTerminalCommands],
      filterCodeTokens: Defaults[.filterCodeTokens],
      filterSensitiveInfo: Defaults[.filterSensitiveInfo],
      allowWholeSentenceCapture: Defaults[.captureWholeSentenceOnTier2],
      customIgnoreRegexPatterns: activeRegexPatterns,
      deduplicationWindowSeconds: 60
    )
  }

  /// 供「设置 → 捕获 → 高级选项」实时诊断当前过滤管线的实际判定结果。
  func runFilterDiagnostic(for sampleText: String) -> CaptureFilterResult {
    let event = RawCaptureEvent(
      rawText: sampleText,
      contextSentence: nil,
      contextStatus: .wordOnly,
      captureMode: .passiveClipboard,
      capturedAt: .now
    )
    return CaptureFilterPipeline(config: currentFilterConfig()).process(event)
  }

  private func performCapture(_ rawEvent: RawCaptureEvent, sourcePID: pid_t?) async -> CaptureOutcome {
    guard isCaptureAllowed(for: rawEvent.captureMode) else { return .skipped(.capturePaused) }
    let config = currentFilterConfig()

    // 先用纯文本预检剔除网址/代码/噪声，避免明显不合格的复制消耗 AX IPC 与超时。
    if case .skipped(let reason) = CaptureFilterPipeline(config: config).preflight(rawEvent) {
      return .skipped(reason)
    }

    let event: RawCaptureEvent
    if let sourcePID,
       await Self.isWithinLengthLimit(rawEvent.rawText, maxLength: config.maxLength) {
      guard isCaptureAllowed(for: rawEvent.captureMode) else { return .skipped(.capturePaused) }
      let context = await Accessibility.probeContextSentence(forWord: rawEvent.rawText, sourcePID: sourcePID)
      event = RawCaptureEvent(
        rawText: rawEvent.rawText,
        contextSentence: context.sentence,
        contextStatus: context.sentence == nil ? .wordOnly : .fullSentence,
        captureMode: rawEvent.captureMode,
        sourceAppBundleId: rawEvent.sourceAppBundleId,
        sourceAppName: rawEvent.sourceAppName,
        sourceWindowTitle: context.windowTitle,
        capturedAt: rawEvent.capturedAt
      )
    } else {
      event = rawEvent
    }
    guard isCaptureAllowed(for: rawEvent.captureMode) else { return .skipped(.capturePaused) }
    let filterResult = await Self.filter(event, config: config)
    guard isCaptureAllowed(for: rawEvent.captureMode) else { return .skipped(.capturePaused) }

    guard case .accepted(let candidate) = filterResult else {
      if case .skipped(let reason) = filterResult {
        return .skipped(reason)
      }
      return .skipped(.emptyOrTooShort)
    }

    // 60 秒短时间重复防抖
    if await checkDuplicate(candidate, record: false) {
      return .deduplicated(word: candidate.lemma ?? candidate.normalizedWord)
    }

    let repository = LearningRepository.shared
    let sources = repository.lexiconSourceRepository.enabledLexiconDescriptors()
    let matcher = LexiconMatcher(store: Storage.shared.lexiconStore)
    let matchResult = try? await matcher.match(
      surfaceForm: candidate.surfaceForm,
      lemma: candidate.lemma,
      contextSentence: candidate.contextSentence,
      sources: sources
    )

    let lexiconOnly = Defaults[.capturePolicyMode] == .lexiconOnly
    if (candidate.textKind == .sentence || (candidate.textKind == .phrase && matchResult == nil)),
       Defaults[.autoExtractWordsFromPhrases] {
      let extracted = await Self.extractWords(from: candidate, filterCodeTokens: config.filterCodeTokens)
      if !extracted.isEmpty {
        var batch: [(candidate: FilteredCaptureCandidate, match: LexiconMatchResult?)] = []
        var skippedByPolicy = false
        for word in extracted {
          guard isCaptureAllowed(for: event.captureMode) else { return .skipped(.capturePaused) }
          guard !(await checkDuplicate(word, record: false)) else { continue }
          let match = try? await matcher.match(
            surfaceForm: word.surfaceForm,
            lemma: word.lemma,
            contextSentence: word.contextSentence,
            sources: sources
          )
          if lexiconOnly && match == nil {
            skippedByPolicy = true
          } else {
            batch.append((word, match))
          }
        }
        guard !batch.isEmpty else {
          return skippedByPolicy ? .skipped(.notInLexiconPolicy) : .deduplicated(word: candidate.normalizedWord)
        }
        guard isCaptureAllowed(for: event.captureMode) else { return .skipped(.capturePaused) }

        // Stage lookups above so the shared SwiftData context never suspends mid-write.
        let outcomes = batch.map {
          repository.vocabularyRepository.recordCapturedCandidate($0.candidate, matchResult: $0.match, deferSave: true)
        }
        guard repository.saveContext() else { return .skipped(.persistenceFailed) }
        let recordedWords = outcomes.compactMap { outcome -> String? in
          switch outcome {
          case .created(let word, _), .appendedContext(let word, _): word
          default: nil
          }
        }
        for (entry, outcome) in zip(batch, outcomes) {
          if case .created = outcome, entry.match == nil,
             let vocabulary = repository.vocabularyRepository.findVocabulary(byKey: entry.candidate.lemma ?? entry.candidate.normalizedWord) {
            repository.aiEnrichmentService.scheduleAutoAIEnrichmentIfEnabled(for: vocabulary)
          }
        }
        _ = await checkDuplicate(candidate, record: true)
        for entry in batch {
          _ = await checkDuplicate(entry.candidate, record: true)
        }
        let preview = recordedWords.prefix(3).joined(separator: ", ")
        let suffix = recordedWords.count > 3 ? NSLocalizedString(" etc.", comment: "") : ""
        let message = String(format: "Extracted %@ words from phrase: %@%@", String(describing: recordedWords.count), String(describing: preview), String(describing: suffix))
        showTransientFeedback(message)
        notifyIfEnabled(message)
        return outcomes[0]
      }
    }

    if lexiconOnly && matchResult == nil { return .skipped(.notInLexiconPolicy) }
    guard isCaptureAllowed(for: event.captureMode) else { return .skipped(.capturePaused) }
    let outcome = repository.vocabularyRepository.recordCapturedCandidate(candidate, matchResult: matchResult)

    switch outcome {
    case .created(let word, let lexiconName):
      _ = await checkDuplicate(candidate, record: true)
      let preview = Self.truncatedPreview(word)
      let suffix = lexiconName.map { String(format: "[Matched %@]", String(describing: $0)) } ?? (candidate.textKind == .sentence ? NSLocalizedString("[Full sentence]", comment: "") : NSLocalizedString("[No lexicon match]", comment: ""))
      let message = String(format: "Collected: %@%@", String(describing: preview), String(describing: suffix))
      showTransientFeedback(message)
      notifyIfEnabled(message)
    case .appendedContext(let word, let lexiconName):
      _ = await checkDuplicate(candidate, record: true)
      let suffix = lexiconName.map { " [\($0)]" } ?? ""
      let message = String(format: "Appended original sentence: %@%@", String(describing: Self.truncatedPreview(word)), String(describing: suffix))
      showTransientFeedback(message)
      notifyIfEnabled(message)
    case .deduplicated, .queued, .skipped:
      break
    }

    return outcome
  }

  @concurrent private static func isWithinLengthLimit(_ text: String, maxLength: Int) async -> Bool {
    CaptureFilterPipeline.collapseWhitespace(text).count <= maxLength
  }

  @concurrent private static func filter(_ event: RawCaptureEvent, config: CaptureFilterConfig) async -> CaptureFilterResult {
    CaptureFilterPipeline(config: config).process(event)
  }

  @concurrent private static func extractWords(
    from candidate: FilteredCaptureCandidate,
    filterCodeTokens: Bool
  ) async -> [FilteredCaptureCandidate] {
    CaptureFilterPipeline.extractVocabularyCandidates(from: candidate, filterCodeTokens: filterCodeTokens)
  }

  private func checkDuplicate(_ candidate: FilteredCaptureCandidate, record: Bool) async -> Bool {
    await deduplicator.shouldDeduplicate(
      appBundleId: candidate.sourceAppBundleId,
      normalizedWord: candidate.lemma ?? candidate.normalizedWord,
      contextSentence: candidate.contextSentence,
      at: candidate.capturedAt,
      record: record
    )
  }

  private static func truncatedPreview(_ text: String, maxLength: Int = 42) -> String {
    guard text.count > maxLength else { return text }
    return String(text.prefix(maxLength)).trimmingCharacters(in: .whitespacesAndNewlines) + "…"
  }

  private func showTransientFeedback(_ text: String) {
    lastCaptureBanner = text
    isShowingTransientFeedback = true
    feedbackClearTask?.cancel()
    feedbackClearTask = Task { @MainActor [weak self] in
      try? await Task.sleep(for: .seconds(3.5))
      if !Task.isCancelled {
        self?.isShowingTransientFeedback = false
      }
    }
  }

  private func notifyIfEnabled(_ message: String) {
    guard Defaults[.silentNotificationsEnabled] else { return }
    let sound: NSSound? = Defaults[.captureSoundEnabled] ? .write : nil
    Notifier.notify(body: message, sound: sound)
  }
}
