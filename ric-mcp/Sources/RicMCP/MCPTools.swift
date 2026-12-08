import Foundation

enum MCPTools {
  nonisolated(unsafe) static let definitions: [[String: Any]] = [
    tool(
      name: "search_vocabulary",
      description: "Search saved RiC vocabulary words/phrases. Returns word, phonetics, part of speech, meaning, mastery, due date and capture count. Read-only.",
      properties: [
        "query": stringProperty("Optional keyword matched against word, display word and meaning (LIKE, case-insensitive)."),
        "status": stringProperty("Optional match status: matched, manualMatched or unmatched."),
        "mastery": stringProperty("Optional mastery bucket: new, learning, review, mastered (stability >= 21 days) or lapsed."),
        "limit": intProperty("Maximum number of results (1-200, default 20).")
      ],
      required: []
    ),
    tool(
      name: "get_word_context",
      description: "Get full details for one saved word plus its most recent capture contexts (source app, window title, original text/sentence, timestamp). Read-only.",
      properties: [
        "word": stringProperty("Exact saved word or phrase (case-insensitive). Required."),
        "contextLimit": intProperty("Maximum number of recent captures to return (1-50, default 10).")
      ],
      required: ["word"]
    ),
    tool(
      name: "get_due_reviews",
      description: "List words currently due for review or recently lapsed (last 7 days), with summary counts and the next due date. Read-only.",
      properties: [
        "limit": intProperty("Maximum number of due words to return (1-200, default 50).")
      ],
      required: []
    ),
    tool(
      name: "get_study_stats",
      description: "Summarize total vocabulary, captures, review logs and study sessions, plus recent-window activity, rating distribution and latest study sessions. Read-only.",
      properties: [
        "days": intProperty("Size of the recent-activity window in days (1-365, default 30)."),
        "sessionsLimit": intProperty("Maximum number of recent study sessions to return (0-50, default 10).")
      ],
      required: []
    ),
    tool(
      name: "lookup_lexicon",
      description: "Look up a word in the local Lexicon.sqlite (lexicon_entries); returns definitions, phonetics, part of speech, tags and examples from all installed lexicons. Read-only.",
      properties: [
        "word": stringProperty("Word or lemma to look up. Required."),
        "limit": intProperty("Maximum number of entries to return (1-50, default 5).")
      ],
      required: ["word"]
    )
  ]

  static func call(name: String, arguments: [String: Any], store: RiCStore) throws -> [String: Any] {
    switch name {
    case "search_vocabulary":
      let words = try store.searchVocabulary(
        query: string(arguments, "query"),
        status: string(arguments, "status"),
        mastery: string(arguments, "mastery"),
        limit: integer(arguments, "limit", default: 20)
      )
      return result([
        "words": words.map { $0.jsonObject() },
        "count": words.count
      ])

    case "get_word_context":
      guard let word = string(arguments, "word"), !word.isEmpty else {
        throw RicMCPError.invalidArgument("word is required")
      }
      let (record, captures) = try store.wordDetail(
        word: word,
        contextLimit: integer(arguments, "contextLimit", default: 10)
      )
      guard let record else {
        return result(["word": word, "found": false, "captures": [] as [Any]])
      }
      return result([
        "word": record.word,
        "found": true,
        "vocabulary": record.jsonObject(includeDetails: true),
        "captures": captures.map(\.jsonObject),
        "captureCount": captures.count
      ])

    case "get_due_reviews":
      let report = try store.dueReviews(limit: integer(arguments, "limit", default: 50))
      return result([
        "summary": report.summary,
        "words": report.items.map { $0.jsonObject() },
        "count": report.items.count
      ])

    case "get_study_stats":
      let stats = try store.studyStats(
        days: integer(arguments, "days", default: 30),
        sessionsLimit: integer(arguments, "sessionsLimit", default: 10)
      )
      return result([
        "summary": stats.summary,
        "recentSessions": stats.recentSessions.map(\.jsonObject)
      ])

    case "lookup_lexicon":
      guard let word = string(arguments, "word"), !word.isEmpty else {
        throw RicMCPError.invalidArgument("word is required")
      }
      let entries = try store.lookupLexicon(
        word: word,
        limit: integer(arguments, "limit", default: 5)
      )
      return result([
        "word": word,
        "entries": entries.map(\.jsonObject),
        "count": entries.count
      ])

    default:
      return errorResult("Unknown tool: \(name)")
    }
  }

  static func result(_ object: [String: Any]) -> [String: Any] {
    [
      "content": [["type": "text", "text": JSONOutput.encode(object)]],
      "isError": false
    ]
  }

  static func errorResult(_ message: String) -> [String: Any] {
    [
      "content": [["type": "text", "text": message]],
      "isError": true
    ]
  }

  // MARK: - Schema helpers

  private static func tool(name: String, description: String, properties: [String: Any], required: [String]) -> [String: Any] {
    [
      "name": name,
      "description": description,
      "inputSchema": [
        "type": "object",
        "properties": properties,
        "required": required
      ]
    ]
  }

  private static func stringProperty(_ description: String) -> [String: Any] {
    ["type": "string", "description": description]
  }

  private static func intProperty(_ description: String) -> [String: Any] {
    ["type": "integer", "description": description]
  }

  private static func string(_ arguments: [String: Any], _ key: String) -> String? {
    (arguments[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private static func integer(_ arguments: [String: Any], _ key: String, default fallback: Int) -> Int {
    guard let value = arguments[key] else { return fallback }
    if let number = value as? NSNumber { return number.intValue }
    if let text = value as? String, let parsed = Int(text) { return parsed }
    return fallback
  }
}
