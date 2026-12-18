import AppKit
import Defaults
import KeyboardShortcuts
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
  nonisolated static let isTesting = CommandLine.arguments.contains("enable-testing")

  private var statusItem: NSStatusItem!
  private var externalDataChangeObserver: NSObjectProtocol?
  /// 首次展示菜单栏面板时才构建，避免启动阶段创建 SwiftUI 视图树与学习数据库。
  private var popover: NSPopover?
  private var mainWindow: NSWindow?
  private var navigationModel = MainWindowNavigationModel()

  private var captureHotKey: GlobalHotKey?
  private var openWindowHotKey: GlobalHotKey?
  private var statusItemVisibilityObserver: NSKeyValueObservation?
  /// KeyboardShortcuts.Recorder 录制快捷键期间为 true，此时不应吞掉 ⌘, 等按键。
  private var shortcutRecorderActive = false

  @objc
  private func keyboardShortcutRecorderStatusDidChange(_ notification: Notification) {
    shortcutRecorderActive = (notification.userInfo?["isActive"] as? Bool) ?? false
  }

  func applicationWillFinishLaunching(_ notification: Notification) {
    SettingsMigrationV2.migrateIfNeeded()

    #if DEBUG
    if Storage.isPreview {
      return
    }
    if Self.isTesting {
      UserDefaults.standard.removePersistentDomain(forName: Defaults.Keys.testingSuiteName)
    }
    #endif

    setupStatusItem()
    if !Self.isTesting {
      setupHotKeys()
      setupSettingsShortcut()
      CaptureCoordinator.shared.start()
      StudyTimeTracker.shared.startBackend()

      Task {
        for await _ in Defaults.updates(.clipboardCheckInterval, initial: false) {
          Clipboard.shared.restart()
        }
      }
    }

    #if DEBUG
    if Self.isTesting && CommandLine.arguments.contains("enable-study-time-preview") {
      StudyTimeTracker.shared.startBackend()
    }
    #endif

    Task {
      for await paused in Defaults.updates(.ignoreEvents) {
        statusItem.button?.appearsDisabled = paused
        updateStatusItemIcon(isPaused: paused)
      }
    }

    Task {
      for await visible in Defaults.updates(.showInStatusBar) {
        statusItem.isVisible = visible
      }
    }

    Task {
      for await style in Defaults.updates(.learningVisualStyle) {
        applyAppearance(for: style)
      }
    }

    Task {
      for await _ in Defaults.updates(.learningBackgroundTintHex, initial: false) {
        applyAppearance(for: Defaults[.learningVisualStyle])
      }
    }

    Task {
      for await _ in Defaults.updates(.learningBackgroundOpacity, initial: false) {
        applyAppearance(for: Defaults[.learningVisualStyle])
      }
    }

    Task {
      for await _ in Defaults.updates(.learningBackgroundCustomTintEnabled, initial: false) {
        applyAppearance(for: Defaults[.learningVisualStyle])
      }
    }

    observeTransientCaptureFeedback()
  }

  func applicationDidFinishLaunching(_ notification: Notification) {
    #if DEBUG
    if Storage.isPreview || Self.isTesting {
      return
    }
    #endif
    setupExternalDataObserver()
    Notifier.authorize()
    Task { @MainActor in
      await LearningRepository.shared.lexiconSourceRepository.reconcilePendingLexiconOperations()
      AppUpdateCoordinator.shared.scheduleAutomaticCheck()
    }
  }

  /// CLI 写入后通过 Darwin 分布式通知触发刷新；通知里只携带领域标记，不携带学习内容。
  private func setupExternalDataObserver() {
    externalDataChangeObserver = DistributedNotificationCenter.default().addObserver(
      forName: Notification.Name("com.lexicontext.app.dataDidChange"),
      object: nil,
      queue: .main
    ) { _ in
      Task { @MainActor in
        LearningRepository.shared.handleExternalDataChange()
      }
    }
  }

  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
    openMainWindow(section: .vocabulary)
    return true
  }

  func applicationWillTerminate(_ notification: Notification) {
    // 释放分布式通知观察者，避免进程退出阶段仍收到 SIG 之外的 IPC 通知。
    if let externalDataChangeObserver {
      DistributedNotificationCenter.default().removeObserver(externalDataChangeObserver)
      self.externalDataChangeObserver = nil
    }
  }

  // MARK: - Setup

  private func setupStatusItem() {
    statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    statusItem.behavior = .removalAllowed
    statusItem.button?.action = #selector(handleStatusItemClick)
    statusItem.button?.target = self
    statusItem.button?.imagePosition = .imageLeft
    updateStatusItemIcon(isPaused: Defaults[.ignoreEvents])
    statusItem.button?.setAccessibilityLabel("RiC – Silent English Learning Assistant")

    statusItemVisibilityObserver = statusItem.observe(\.isVisible, options: .new) { _, change in
      Task { @MainActor in
        if let newValue = change.newValue, Defaults[.showInStatusBar] != newValue {
          Defaults[.showInStatusBar] = newValue
        }
      }
    }
  }

  private func ensurePopover() {
    guard popover == nil else { return }
    let panel = NSPopover()
    panel.behavior = .transient
    panel.animates = true
    panel.delegate = self
    let style = Defaults[.learningVisualStyle]
    panel.appearance = Self.windowAppearance(for: style)
    panel.contentViewController = NSHostingController(
      rootView: MenuBarPopoverView(
        onOpenMainWindow: { [weak self] in
          self?.popover?.performClose(nil)
          self?.openMainWindow(section: .vocabulary)
        },
        onOpenReview: { [weak self] in
          self?.popover?.performClose(nil)
          self?.openMainWindow(section: .review)
        },
        onOpenLexicons: { [weak self] in
          self?.popover?.performClose(nil)
          self?.openMainWindow(section: .lexicons)
        },
        onOpenPreferences: { [weak self] in
          self?.popover?.performClose(nil)
          self?.openMainWindow(section: .settings)
        },
        onSelectVocabulary: { [weak self] vocabId in
          self?.popover?.performClose(nil)
          self?.openMainWindow(section: .vocabulary, vocabularyId: vocabId)
        },
        onQuit: {
          NSApp.terminate(nil)
        }
      )
    )
    // 必须在 contentViewController 赋值之后配置窗口：此时 view.window 才存在。
    // 磨砂玻璃皮肤透出背后模糊，纯色皮肤保持不透明避免闪白。
    if let window = panel.contentViewController?.view.window {
      window.isOpaque = !style.isGlassAmbient
      window.backgroundColor = style.isGlassAmbient ? .clear : Self.windowBackground(for: style)
      window.appearance = Self.windowAppearance(for: style)
    }
    popover = panel
  }

  private func setupHotKeys() {
    captureHotKey = GlobalHotKey(name: .captureSelection) {
      CaptureCoordinator.shared.triggerActiveSelectionCapture()
    }
    openWindowHotKey = GlobalHotKey(name: .openLearningWindow) { [weak self] in
      self?.openMainWindow(section: .vocabulary)
    }
  }

  /// 纯菜单栏（LSUIElement）应用的 `⌘,` 入口。绝不替换 `NSApp.mainMenu`，
  /// 否则会丢掉 SwiftUI 的 Edit / Quit 等标准菜单；只在已有应用菜单里补一项。
  /// 本地事件监听覆盖 `.accessory` 模式以及 SwiftUI 尚未建立主菜单的情况。
  private func setupSettingsShortcut() {
    if let appMenu = NSApp.mainMenu?.items.first?.submenu,
       !appMenu.items.contains(where: { $0.keyEquivalent == "," && $0.keyEquivalentModifierMask.contains(.command) }) {
      let settingsItem = NSMenuItem(
        title: NSLocalizedString("Settings…", comment: ""),
        action: #selector(openSettings(_:)),
        keyEquivalent: ","
      )
      settingsItem.keyEquivalentModifierMask = .command
      settingsItem.target = self
      appMenu.addItem(settingsItem)
    }

    NotificationCenter.default.addObserver(
      self,
      selector: #selector(keyboardShortcutRecorderStatusDidChange(_:)),
      name: Notification.Name("KeyboardShortcuts_recorderActiveStatusDidChange"),
      object: nil
    )

    NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
      guard event.modifierFlags.intersection([.command, .option, .control, .shift]) == [.command],
            event.charactersIgnoringModifiers == "," else { return event }
      // 文本输入（含 field editor / 预编辑 marked text）或快捷键录制中，交还事件而不吞掉，
      // 否则用户无法在输入框里输入逗号，也无法录制 ⌘, 本身。
      let shouldPassThrough = MainActor.assumeIsolated { () -> Bool in
        guard let self else { return false }
        if self.shortcutRecorderActive { return true }
        guard let window = NSApp.keyWindow, let responder = window.firstResponder else { return false }
        // NSTextField 编辑时 firstResponder 通常是 window 的 field editor（NSTextView）。
        if responder is NSTextView { return true }
        // 输入法预编辑中的 marked text 不应被拦截。
        if let client = responder as? NSTextInputClient, client.hasMarkedText() { return true }
        return false
      }
      if shouldPassThrough { return event }
      Task { @MainActor in self?.openMainWindow(section: .settings) }
      return nil
    }
  }

  @objc
  private func openSettings(_ sender: Any?) {
    openMainWindow(section: .settings)
  }

  private func updateStatusItemIcon(isPaused: Bool, highlight: Bool = false) {
    let symbolName: String
    if highlight {
      symbolName = "checkmark.circle.fill"
    } else if isPaused {
      symbolName = "book.closed"
    } else {
      symbolName = "book"
    }
    let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: "RiC")
    image?.isTemplate = true
    statusItem.button?.image = image
  }

  private func observeTransientCaptureFeedback() {
    _ = withObservationTracking {
      CaptureCoordinator.shared.isShowingTransientFeedback
    } onChange: { [weak self] in
      Task { @MainActor [weak self] in
        guard let self else { return }
        let showing = CaptureCoordinator.shared.isShowingTransientFeedback
        self.updateStatusItemIcon(isPaused: Defaults[.ignoreEvents], highlight: showing)
        self.observeTransientCaptureFeedback()
      }
    }
  }

  @objc
  private func handleStatusItemClick() {
    let modifierFlags = (NSApp.currentEvent?.modifierFlags ?? [])
      .union(NSEvent.modifierFlags)
      .intersection(.deviceIndependentFlagsMask)

    // Option + 点击快速暂停/恢复捕获
    if modifierFlags.contains(.option) {
      Defaults[.ignoreEvents].toggle()
      return
    }

    guard let button = statusItem.button else { return }
    ensurePopover()
    guard let popover else { return }
    if popover.isShown {
      popover.performClose(nil)
    } else {
      popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
      popover.contentViewController?.view.window?.makeKey()
    }
  }

  func openMainWindow(section: MainNavigationSection, vocabularyId: UUID? = nil) {
    navigationModel.selectedSection = section
    if let vocabularyId {
      navigationModel.selectedVocabularyId = vocabularyId
    }

    if let existing = mainWindow {
      NSApp.setActivationPolicy(.regular)
      existing.makeKeyAndOrderFront(nil)
      NSApp.activate(ignoringOtherApps: true)
      return
    }

    let rootView = MainLearningWindowContainer(model: navigationModel)
    let hostingController = NSHostingController(rootView: rootView)
    let window = NSWindow(contentViewController: hostingController)
    window.title = "RiC"
    window.titleVisibility = .hidden
    window.titlebarAppearsTransparent = true
    window.titlebarSeparatorStyle = .none
    let style = Defaults[.learningVisualStyle]
    window.isOpaque = !style.isGlassAmbient
    window.backgroundColor = style.isGlassAmbient ? .clear : Self.windowBackground(for: style)
    window.appearance = Self.windowAppearance(for: style)
    window.isMovableByWindowBackground = false
    window.setContentSize(NSSize(width: 1200, height: 760))
    window.minSize = NSSize(width: 980, height: 640)
    window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
    window.center()
    window.isReleasedWhenClosed = false
    window.delegate = self

    mainWindow = window
    NSApp.setActivationPolicy(.regular)
    window.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
  }

  private static func windowAppearance(for style: LearningVisualStyle) -> NSAppearance? {
    NSAppearance(named: style.isDarkCanvas ? .darkAqua : .aqua)
  }

  /// 窗口底色与皮肤对齐：玻璃皮肤透明以透出背后模糊，纯色皮肤使用画布色避免闪白。
  /// 启用自定义背景着色时，按用户颜色与透明度柔和平滑着色。
  private static func windowBackground(for style: LearningVisualStyle) -> NSColor {
    if style.isGlassAmbient { return .clear }

    let base: NSColor
    switch style {
    case .darkPink:
      base = NSColor(srgbRed: 37.0 / 255, green: 40.0 / 255, blue: 43.0 / 255, alpha: 1)
    case .integratedReading:
      base = NSColor(srgbRed: 251.0 / 255, green: 249.0 / 255, blue: 244.0 / 255, alpha: 1)
    case .auroraPinkGlass:
      base = .clear
    }

    guard Defaults[.learningBackgroundCustomTintEnabled] else { return base }
    let hex = Defaults[.learningBackgroundTintHex]
    let blend = LearningTheme.solidBackgroundTintFraction(
      for: style,
      hex: hex,
      requestedOpacity: Defaults[.learningBackgroundOpacity]
    )
    guard blend > 0 else { return base }
    let tint = LearningTheme.nsColor(fromHex: hex)
    return base.blended(withFraction: CGFloat(blend), of: tint) ?? base
  }

  private func applyAppearance(for style: LearningVisualStyle) {
    let appearance = Self.windowAppearance(for: style)
    let background = Self.windowBackground(for: style)
    mainWindow?.appearance = appearance
    mainWindow?.isOpaque = !style.isGlassAmbient
    mainWindow?.backgroundColor = background
    popover?.appearance = appearance
    if let window = popover?.contentViewController?.view.window {
      window.isOpaque = !style.isGlassAmbient
      window.backgroundColor = background
      window.appearance = appearance
    }
  }
}

extension AppDelegate {
  func popoverDidClose(_ notification: Notification) {
    // 保留已构建的面板与 SwiftUI 宿主视图，避免下次点击时重建视图树造成卡顿。
    // 面板内容的时效状态由 MenuBarPopoverView 的 onAppear / onChange 刷新。
    guard (notification.object as? NSPopover) === popover else { return }
  }
}

extension AppDelegate: NSWindowDelegate {
  func windowWillClose(_ notification: Notification) {
    // 关闭主窗口后释放整棵主窗口视图树并恢复纯菜单栏静默模式，显著降低常驻内存
    if (notification.object as? NSWindow) === mainWindow {
      StudyTimeTracker.shared.setMainWindowActiveSection(nil)
      mainWindow?.delegate = nil
      mainWindow?.contentViewController = nil
      mainWindow = nil
      NSApp.setActivationPolicy(.accessory)
    }
  }
}

@MainActor
@Observable
final class MainWindowNavigationModel {
  var selectedSection: MainNavigationSection = .vocabulary
  var selectedVocabularyId: UUID? = nil
}

private struct MainLearningWindowContainer: View {
  @Bindable var model: MainWindowNavigationModel

  var body: some View {
    MainLearningWindowView(
      selectedSection: $model.selectedSection,
      selectedVocabularyId: $model.selectedVocabularyId
    )
  }
}
