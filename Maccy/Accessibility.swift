import AppKit
import ApplicationServices
import Foundation

/// 通过 Accessibility API 读取到的前台应用选区与原句快照。
struct AXSelectionSnapshot: Sendable {
  let selectedText: String
  let fullText: String?
  let selectedRange: NSRange?
  let contextSentence: String?
  let sourceAppBundleId: String?
  let sourceAppName: String?
  let windowTitle: String?
}

/// 辅助功能权限检测/引导模块与 `AXUIElement` 选区及原句只读读取器。
@MainActor
enum Accessibility {
  /// 当前进程是否已获得系统辅助功能权限。
  static var isTrusted: Bool {
    AXIsProcessTrustedWithOptions(nil)
  }

  /// 兼容旧调用点。
  static func check() {
    _ = isTrusted
  }

  /// 打开系统设置 → 隐私与安全性 → 辅助功能。
  static func openSystemSettings() {
    let urls = [
      "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility",
      "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
    ]
    for address in urls {
      if let url = URL(string: address), NSWorkspace.shared.open(url) {
        return
      }
    }
  }

  /// 读取当前前台聚焦 UI 元素的选区、全文与完整原句（绝不抢占前台焦点）。
  static func captureFocusedSelection(sourcePID: pid_t) async -> AXSelectionSnapshot? {
    guard isTrusted, let frontmost = NSWorkspace.shared.frontmostApplication,
          frontmost.processIdentifier == sourcePID else { return nil }

    let snapshot = await readSelection(
      sourcePID: sourcePID,
      bundleId: frontmost.bundleIdentifier,
      appName: frontmost.localizedName
    )
    guard NSWorkspace.shared.frontmostApplication?.processIdentifier == sourcePID else { return nil }
    return snapshot
  }

  @concurrent private static func readSelection(
    sourcePID: pid_t,
    bundleId: String?,
    appName: String?
  ) async -> AXSelectionSnapshot? {
    let systemWide = AXUIElementCreateSystemWide()
    AXUIElementSetMessagingTimeout(systemWide, 0.25)
    var focusedObject: CFTypeRef?
    guard AXUIElementCopyAttributeValue(systemWide, kAXFocusedUIElementAttribute as CFString, &focusedObject) == .success,
          let focusedObject else {
      return nil
    }
    // AX 属性在极少数应用中可能返回非 AXUIElement 的 CF 对象；先用 typeID 校验类型再取值，避免盲目强转崩溃。
    guard let element = Self.asAXElement(focusedObject) else { return nil }
    AXUIElementSetMessagingTimeout(element, 0.25)
    var focusedPID: pid_t = 0
    guard AXUIElementGetPid(element, &focusedPID) == .success, focusedPID == sourcePID else { return nil }

    let windowTitle = readFocusedWindowTitle(sourcePID: sourcePID)

    // 读取选区文本
    guard let selectedText = readStringAttribute(element, attribute: kAXSelectedTextAttribute as CFString),
          !selectedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      return nil
    }

    // 读取选区范围
    let selectedRange = readRangeAttribute(element, attribute: kAXSelectedTextRangeAttribute as CFString)

    // 尝试读取完整文本（kAXValueAttribute 返回 offset=0；参数化窗口截取返回 offset=windowStart）
    let contextWindow = readContextText(from: element, around: selectedRange)

    let contextSentence: String? = contextWindow.flatMap { window in
      CaptureFilterPipeline.extractSentence(
        inWindow: window.text,
        windowOffset: window.windowOffset,
        globalSelectionRange: selectedRange,
        selectedTextFallback: selectedText,
        maxLength: 400
      )
    }

    return AXSelectionSnapshot(
      selectedText: selectedText,
      fullText: contextWindow?.text,
      selectedRange: selectedRange,
      contextSentence: contextSentence,
      sourceAppBundleId: bundleId,
      sourceAppName: appName,
      windowTitle: windowTitle
    )
  }

  /// 被动剪贴板捕获时，只读探测当前聚焦元素的文本上下文以尝试顺带定位该词所在原句。
  static func probeContextSentence(forWord word: String, sourcePID: pid_t?) async -> (sentence: String?, windowTitle: String?) {
    guard isTrusted, let sourcePID,
          NSWorkspace.shared.frontmostApplication?.processIdentifier == sourcePID else { return (nil, nil) }
    let result = await readContextSentence(forWord: word, sourcePID: sourcePID)
    guard NSWorkspace.shared.frontmostApplication?.processIdentifier == sourcePID else { return (nil, nil) }
    return result
  }

  @concurrent private static func readContextSentence(forWord word: String, sourcePID: pid_t) async
    -> (sentence: String?, windowTitle: String?) {
    let windowTitle = readFocusedWindowTitle(sourcePID: sourcePID)
    let systemWide = AXUIElementCreateSystemWide()
    AXUIElementSetMessagingTimeout(systemWide, 0.25)

    var focusedObject: CFTypeRef?
    guard AXUIElementCopyAttributeValue(systemWide, kAXFocusedUIElementAttribute as CFString, &focusedObject) == .success,
          let focusedObject else {
      return (nil, windowTitle)
    }
    guard let element = Self.asAXElement(focusedObject) else { return (nil, windowTitle) }
    AXUIElementSetMessagingTimeout(element, 0.25)
    var focusedPID: pid_t = 0
    guard AXUIElementGetPid(element, &focusedPID) == .success, focusedPID == sourcePID else {
      return (nil, nil)
    }
    let selectedRange = readRangeAttribute(element, attribute: kAXSelectedTextRangeAttribute as CFString)
    let selectedText = readStringAttribute(element, attribute: kAXSelectedTextAttribute as CFString)
    let selectionMatches = selectedText.map {
      CaptureFilterPipeline.collapseWhitespace($0)
        .caseInsensitiveCompare(CaptureFilterPipeline.collapseWhitespace(word)) == .orderedSame
    } ?? false

    if let window = readContextText(from: element, around: selectedRange) {
      let sentence = CaptureFilterPipeline.extractSentence(
        inWindow: window.text,
        windowOffset: window.windowOffset,
        globalSelectionRange: selectedRange,
        selectedTextFallback: word,
        maxLength: 400,
        allowTextSearch: selectionMatches
      )
      if let sentence {
        return (sentence, windowTitle)
      }
    }

    return (nil, windowTitle)
  }

  // MARK: - Private AX Helpers

  private nonisolated static func readStringAttribute(_ element: AXUIElement, attribute: CFString) -> String? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, attribute, &value) == .success,
          let str = value as? String else {
      return nil
    }
    return str
  }

  private nonisolated static func readRangeAttribute(_ element: AXUIElement, attribute: CFString) -> NSRange? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, attribute, &value) == .success,
          let value else {
      return nil
    }
    guard let axValue = Self.asAXValue(value) else { return nil }
    guard AXValueGetType(axValue) == .cfRange else { return nil }
    var cfRange = CFRange()
    guard AXValueGetValue(axValue, .cfRange, &cfRange), cfRange.location >= 0, cfRange.length >= 0 else {
      return nil
    }
    return NSRange(location: cfRange.location, length: cfRange.length)
  }

  private nonisolated static func readContextText(from element: AXUIElement, around selectedRange: NSRange?) -> (text: String, windowOffset: Int)? {
    // 1. 优先尝试直接读取 kAXValueAttribute（大文本限制 12000 字符以内，offset 为 0）
    if let value = readStringAttribute(element, attribute: kAXValueAttribute as CFString),
       !value.isEmpty, value.count <= 12_000 {
      return (value, 0)
    }

    // 2. 使用参数化属性 kAXStringForRangeParameterizedAttribute 仅读取选区前后各 350 字符窗口（记录 windowStart 偏移）
    if let range = selectedRange {
      let windowStart = max(0, range.location - 350)
      let windowLength = (range.location - windowStart) + range.length + 350
      var cfRange = CFRange(location: windowStart, length: windowLength)
      if let axRange = AXValueCreate(.cfRange, &cfRange) {
        var result: CFTypeRef?
        if AXUIElementCopyParameterizedAttributeValue(
          element,
          kAXStringForRangeParameterizedAttribute as CFString,
          axRange,
          &result
        ) == .success, let snippet = result as? String, !snippet.isEmpty {
          return (snippet, windowStart)
        }
      }
    }

    return nil
  }

  private nonisolated static func readFocusedWindowTitle(sourcePID: pid_t) -> String? {
    let appElement = AXUIElementCreateApplication(sourcePID)
    AXUIElementSetMessagingTimeout(appElement, 0.25)
    var focusedWindow: CFTypeRef?
    guard AXUIElementCopyAttributeValue(appElement, kAXFocusedWindowAttribute as CFString, &focusedWindow) == .success,
          let focusedWindow else {
      return nil
    }
    guard let window = Self.asAXElement(focusedWindow) else { return nil }
    return readStringAttribute(window, attribute: kAXTitleAttribute as CFString)
  }

  /// AX API 返回的 CFTypeRef 在类型异常时不能直接强转；先核对 typeID 再安全下转型。
  private nonisolated static func asAXElement(_ value: CFTypeRef) -> AXUIElement? {
    guard CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
    return unsafeDowncast(value, to: AXUIElement.self)
  }

  private nonisolated static func asAXValue(_ value: CFTypeRef) -> AXValue? {
    guard CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
    return unsafeDowncast(value, to: AXValue.self)
  }
}
