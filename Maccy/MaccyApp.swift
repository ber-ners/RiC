import AppKit
import SwiftUI

@main
struct LexiContextApp: App {
  @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
  @State private var hiddenMenu: Bool = false

  init() {
    // 滚动条统一交由系统 `.automatic` 行为管理，不再全局隐藏。
  }

  var body: some Scene {
    MenuBarExtra("", isInserted: $hiddenMenu) {
      EmptyView()
    }
  }
}
