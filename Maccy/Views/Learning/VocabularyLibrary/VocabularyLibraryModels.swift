import AppKit
import CoreServices.DictionaryServices
import Defaults
import SwiftUI
#if canImport(Translation)
import Translation
#endif

enum VocabularyFilter: String, CaseIterable, Identifiable {
  case all = "全部"
  case unmatched = "未匹配"
  case due = "待复习"
  case matched = "已匹配"
  case mastered = "已掌握"

  var id: String { rawValue }
  var localizedTitle: String { NSLocalizedString(rawValue, comment: "") }
}

enum VocabularySortOption: String, CaseIterable, Identifiable {
  case recent = "按时间"
  case encounters = "按遇到次数"
  case dueDate = "按到期时间"
  case alphabetical = "按字母 A–Z"

  var id: String { rawValue }
  var localizedTitle: String { NSLocalizedString(rawValue, comment: "") }
}

enum VocabularyDateMode: String, CaseIterable, Identifiable {
  case byDay = "按天"
  case all = "全部"

  var id: String { rawValue }
  var localizedTitle: String { NSLocalizedString(rawValue, comment: "") }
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

