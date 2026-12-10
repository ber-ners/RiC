import AppKit
import Defaults
import Foundation

enum ActiveCaptureError: Error, Sendable {
  case accessibilityPermissionMissing
  case captureInProgress
  case clipboardCannotBePreserved
  case nothingSelected
}

/// 主动静默划词捕获器（全局快捷键默认 `⌘⇧L`），严格按三级降级状态机执行：
/// - Tier 1: 原生 Accessibility 精确读取选区 + 原句（`NLTokenizer` 提取）
/// - Tier 2: 部分 AX 支持（仅拿到 `kAXSelectedTextAttribute`）
/// - Tier 3: 无障碍不可读应用（PDF/Canvas/特殊 App）静默模拟 `⌘C` 降级 + 完整剪贴板无痕快照恢复
@MainActor
final class ActiveSelectionCapture {
  private var isCapturing = false

  func captureSelection() async throws -> RawCaptureEvent {
    guard !isCapturing else {
      throw ActiveCaptureError.captureInProgress
    }
    guard Accessibility.isTrusted else {
      throw ActiveCaptureError.accessibilityPermissionMissing
    }

    isCapturing = true
    defer { isCapturing = false }

    guard let frontmost = NSWorkspace.shared.frontmostApplication else {
      throw ActiveCaptureError.nothingSelected
    }
    let sourcePID = frontmost.processIdentifier
    let appBundleId = frontmost.bundleIdentifier
    let appName = frontmost.localizedName

    // 检查来源应用黑/白名单
    if Clipboard.shared.shouldIgnore(sourceAppBundle: appBundleId) {
      throw ActiveCaptureError.nothingSelected
    }

    // MARK: Tier 1 & Tier 2 — 原生 Accessibility 读取
    if let snapshot = await Accessibility.captureFocusedSelection(sourcePID: sourcePID) {
      let cleanedSelected = CaptureFilterPipeline.collapseWhitespace(snapshot.selectedText)
      if !cleanedSelected.isEmpty {
        // Tier 1: 成功拿到原句语境
        if let sentence = snapshot.contextSentence, !sentence.isEmpty {
          return RawCaptureEvent(
            rawText: cleanedSelected,
            contextSentence: sentence,
            contextStatus: .fullSentence,
            captureMode: .hotkeyAX,
            sourceAppBundleId: snapshot.sourceAppBundleId ?? appBundleId,
            sourceAppName: snapshot.sourceAppName ?? appName,
            sourceWindowTitle: snapshot.windowTitle,
            capturedAt: .now
          )
        }

        // Tier 2: 仅拿到 selectedText，未拿到完整文本或选区范围
        let wordCount = cleanedSelected.split(whereSeparator: \.isWhitespace).count
        let isSentence = wordCount > 4
        return RawCaptureEvent(
          rawText: cleanedSelected,
          contextSentence: isSentence ? cleanedSelected : nil,
          contextStatus: isSentence ? .fullSentence : .wordOnly,
          captureMode: .hotkeyAX,
          sourceAppBundleId: snapshot.sourceAppBundleId ?? appBundleId,
          sourceAppName: snapshot.sourceAppName ?? appName,
          sourceWindowTitle: snapshot.windowTitle,
          capturedAt: .now
        )
      }
    }

    // MARK: Tier 3 — 静默模拟 ⌘C 降级 + 无痕剪贴板保护
    return try await captureViaSilentCopyFallback(
      sourcePID: sourcePID,
      sourceAppBundleId: appBundleId,
      sourceAppName: appName
    )
  }

  private func captureViaSilentCopyFallback(
    sourcePID: pid_t,
    sourceAppBundleId: String?,
    sourceAppName: String?
  ) async throws -> RawCaptureEvent {
    let pasteboard = NSPasteboard.general
    let clipboard = Clipboard.shared

    guard let originalSnapshot = PasteboardSnapshot.capture(from: pasteboard) else {
      throw ActiveCaptureError.clipboardCannotBePreserved
    }
    guard pasteboard.changeCount == originalSnapshot.changeCount,
          NSWorkspace.shared.frontmostApplication?.processIdentifier == sourcePID else {
      throw ActiveCaptureError.clipboardCannotBePreserved
    }
    clipboard.isInternalCaptureInProgress = true
    defer { clipboard.isInternalCaptureInProgress = false }

    clipboard.simulateCopyKeystroke()

    var capturedText: String?
    for _ in 0..<30 {
      try await Task.sleep(for: .milliseconds(20))
      let currentChangeCount = pasteboard.changeCount
      guard currentChangeCount != originalSnapshot.changeCount else { continue }
      guard currentChangeCount == originalSnapshot.changeCount + 1 else {
        throw ActiveCaptureError.clipboardCannotBePreserved
      }
      guard NSWorkspace.shared.frontmostApplication?.processIdentifier == sourcePID else {
        if originalSnapshot.restore(to: pasteboard, ifUnchangedSince: currentChangeCount) {
          clipboard.syncChangeCount(to: pasteboard.changeCount)
        }
        throw ActiveCaptureError.clipboardCannotBePreserved
      }
      if !clipboard.shouldIgnore(types: Set(pasteboard.types ?? [])),
         let data = pasteboard.data(forType: .string) {
        // 与被动捕获一致，只解码有限前缀，防止超大剪贴板文本在降级路径整段驻留。
        let text = CaptureTextBound.decodedPrefix(from: data)
        capturedText = CaptureFilterPipeline.collapseWhitespace(text)
      }
      guard originalSnapshot.restore(to: pasteboard, ifUnchangedSince: currentChangeCount) else {
        throw ActiveCaptureError.clipboardCannotBePreserved
      }
      clipboard.syncChangeCount(to: pasteboard.changeCount)
      clipboard.isInternalCaptureInProgress = false
      break
    }

    guard let text = capturedText, !text.isEmpty else {
      throw ActiveCaptureError.nothingSelected
    }

    let wordCount = text.split(whereSeparator: \.isWhitespace).count
    let isSentence = wordCount > 4
    let probed = await Accessibility.probeContextSentence(forWord: text, sourcePID: sourcePID)

    let contextSentence = isSentence ? text : probed.sentence
    let contextStatus: ContextStatus = contextSentence != nil ? .fullSentence : .wordOnly

    return RawCaptureEvent(
      rawText: text,
      contextSentence: contextSentence,
      contextStatus: contextStatus,
      captureMode: .hotkeyFallbackCopy,
      sourceAppBundleId: sourceAppBundleId,
      sourceAppName: sourceAppName,
      sourceWindowTitle: probed.windowTitle,
      capturedAt: .now
    )
  }
}
