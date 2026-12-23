import AppKit
import CoreServices.DictionaryServices
import Defaults
import SwiftUI
#if canImport(Translation)
import Translation
#endif

/// 点击时保持指针下的行不动，键盘只滚到可见范围，跨页面跳转居中。
@MainActor
@Observable
final class VocabularyListNavigation {
  enum Scroll: Equatable {
    case reveal(UUID)
    case center(UUID)

    var id: UUID {
      switch self {
      case .reveal(let id), .center(let id): id
      }
    }
  }

  private(set) var pending: Scroll?
  @ObservationIgnored private var localSelection: UUID?

  func selectRow(_ id: UUID, usingKeyboard: Bool) {
    localSelection = id
    pending = usingKeyboard ? .reveal(id) : nil
  }

  /// 同一个绑定也接收复习页、关联词和新增词条的定位请求。
  func requiresExternalSync(_ id: UUID?) -> Bool {
    defer { localSelection = nil }
    return id == nil || localSelection != id
  }

  func center(_ id: UUID?) {
    localSelection = nil
    pending = id.map(Scroll.center)
  }

  func ready(in indices: [UUID: Int]) -> Scroll? {
    guard let pending, indices[pending.id] != nil else { return nil }
    return pending
  }

  func complete(_ request: Scroll) {
    if pending == request { pending = nil }
  }
}

enum VocabularyFilter: String, CaseIterable, Identifiable {
  case all = "all"
  case unmatched = "unmatched"
  case due = "due"
  case matched = "matched"
  case mastered = "mastered"

  var id: String { rawValue }

  var localizedTitle: String {
    switch self {
    case .all: return NSLocalizedString("All", comment: "")
    case .unmatched: return NSLocalizedString("Unmatched", comment: "")
    case .due: return NSLocalizedString("Due", comment: "")
    case .matched: return NSLocalizedString("Matched", comment: "")
    case .mastered: return NSLocalizedString("Mastered", comment: "")
    }
  }
}

enum VocabularySortOption: String, CaseIterable, Identifiable {
  case recent = "recent"
  case encounters = "encounters"
  case dueDate = "dueDate"
  case alphabetical = "alphabetical"

  var id: String { rawValue }

  var localizedTitle: String {
    switch self {
    case .recent: return NSLocalizedString("By Time", comment: "")
    case .encounters: return NSLocalizedString("By Encounter Count", comment: "")
    case .dueDate: return NSLocalizedString("By Due Date", comment: "")
    case .alphabetical: return NSLocalizedString("Alphabetical (A–Z)", comment: "")
    }
  }
}

enum VocabularyDateMode: String, CaseIterable, Identifiable {
  case byDay = "byDay"
  case all = "all"

  var id: String { rawValue }

  var localizedTitle: String {
    switch self {
    case .byDay: return NSLocalizedString("By Day", comment: "")
    case .all: return NSLocalizedString("All", comment: "")
    }
  }
}

enum VocabularyDateScope: Equatable {
  case day(Date)
  case all

  var selectedDay: Date? {
    if case .day(let date) = self { return date }
    return nil
  }

  var isAll: Bool {
    if case .all = self { return true }
    return false
  }
}

struct VocabularyDayGroup: Identifiable {
  let day: Date
  let title: String
  let items: [Vocabulary]

  var id: Date { day }
}

/// 词汇库主视图：默认按天浏览当日捕获生词、顶部独立查词收录、左栏唯一搜索与菜单筛选、右侧 720pt 阅读舞台。

