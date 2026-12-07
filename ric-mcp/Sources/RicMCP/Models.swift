import Foundation

// MARK: - Shared JSON helpers

enum JSONOutput {
  static func encode(_ value: [String: Any]) -> String {
    guard let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]),
          let string = String(data: data, encoding: .utf8) else {
      return "{}"
    }
    return string
  }

  static func optionalString(_ value: String?) -> Any {
    if let value { return value }
    return NSNull()
  }
}

/// RiC stores UUID attributes as a 16-byte raw blob. CoreData writes the bytes in
/// canonical (network) order, so the canonical UUID string is the hex groups with dashes.
enum CoreDataUUID {
  static func string(from data: Data?) -> String? {
    guard let data, data.count == 16 else { return nil }
    let bytes = [UInt8](data)
    func hex(_ range: Range<Int>) -> String {
      bytes[range].map { String(format: "%02X", $0) }.joined()
    }
    return "\(hex(0..<4))-\(hex(4..<6))-\(hex(6..<8))-\(hex(8..<10))-\(hex(10..<16))"
  }
}

// MARK: - Vocabulary

struct VocabularyRecord: Sendable {
  let pk: Int
  let id: String?
  let word: String
  let displayWord: String
  let phonetic: String?
  let partOfSpeech: String?
  let meaning: String?
  let customNote: String?
  let matchStatus: String
  let matchedLexiconName: String?
  let encounterCount: Int
  let createdAt: Double
  let updatedAt: Double
  let fsrsState: Int
  let stability: Double
  let difficulty: Double
  let elapsedDays: Int
  let scheduledDays: Int
  let reps: Int
  let lapses: Int
  let lastReviewAt: Double?
  let dueAt: Double
  let primaryCaptureID: String?
  let aiContextExplanation: String?
  let aiMorphologyBreakdown: String?
  let aiEnrichedAt: Double?

  /// Mirrors the app's own definition of mastery in `LearningAnalyticsEngine`.
  var mastery: String {
    if stability >= 21.0 { return "mastered" }
    switch fsrsState {
    case 0: return "new"
    case 2: return "review"
    default: return "learning"
    }
  }

  static let columns = """
  Z_PK, ZID, ZWORD, ZDISPLAYWORD, ZPHONETIC, ZPARTOFSPEECH, ZMEANING, ZCUSTOMNOTE, \
  ZMATCHSTATUS, ZMATCHEDLEXICONNAME, ZENCOUNTERCOUNT, ZCREATEDAT, ZUPDATEDAT, \
  ZFSRSSTATE, ZSTABILITY, ZDIFFICULTY, ZELAPSEDDAYS, ZSCHEDULEDDAYS, ZREPS, ZLAPSES, \
  ZLASTREVIEWAT, ZDUEAT, ZPRIMARYCAPTUREID, ZAICONTEXTEXPLANATION, \
  ZAIMORPHOLOGYBREAKDOWN, ZAIENRICHEDAT
  """

  init(row: Row) {
    pk = row.int(0)
    id = CoreDataUUID.string(from: row.data(1))
    word = row.string(2)
    displayWord = row.string(3)
    phonetic = row.text(4)
    partOfSpeech = row.text(5)
    meaning = row.text(6)
    customNote = row.text(7)
    matchStatus = row.string(8)
    matchedLexiconName = row.text(9)
    encounterCount = row.int(10)
    createdAt = row.double(11)
    updatedAt = row.double(12)
    fsrsState = row.int(13)
    stability = row.double(14)
    difficulty = row.double(15)
    elapsedDays = row.int(16)
    scheduledDays = row.int(17)
    reps = row.int(18)
    lapses = row.int(19)
    lastReviewAt = row.optionalDouble(20)
    dueAt = row.double(21)
    primaryCaptureID = CoreDataUUID.string(from: row.data(22))
    aiContextExplanation = row.text(23)
    aiMorphologyBreakdown = row.text(24)
    aiEnrichedAt = row.optionalDouble(25)
  }

  func jsonObject(includeDetails: Bool = false) -> [String: Any] {
    var result: [String: Any] = [
      "word": word,
      "displayWord": displayWord,
      "phonetic": JSONOutput.optionalString(phonetic),
      "partOfSpeech": JSONOutput.optionalString(partOfSpeech),
      "meaning": JSONOutput.optionalString(meaning),
      "matchStatus": matchStatus,
      "mastery": mastery,
      "dueAt": CoreDataDate.iso8601(dueAt) ?? NSNull(),
      "captureCount": encounterCount,
      "fsrsState": fsrsState,
      "reps": reps,
      "lapses": lapses,
      "stability": stability
    ]
    guard includeDetails else { return result }
    result["id"] = JSONOutput.optionalString(id)
    result["customNote"] = JSONOutput.optionalString(customNote)
    result["matchedLexiconName"] = JSONOutput.optionalString(matchedLexiconName)
    result["difficulty"] = difficulty
    result["elapsedDays"] = elapsedDays
    result["scheduledDays"] = scheduledDays
    result["lastReviewAt"] = CoreDataDate.iso8601(lastReviewAt) ?? NSNull()
    result["createdAt"] = CoreDataDate.iso8601(createdAt) ?? NSNull()
    result["updatedAt"] = CoreDataDate.iso8601(updatedAt) ?? NSNull()
    result["primaryCaptureId"] = JSONOutput.optionalString(primaryCaptureID)
    result["aiContextExplanation"] = JSONOutput.optionalString(aiContextExplanation)
    result["aiMorphologyBreakdown"] = JSONOutput.optionalString(aiMorphologyBreakdown)
    result["aiEnrichedAt"] = CoreDataDate.iso8601(aiEnrichedAt) ?? NSNull()
    return result
  }
}

// MARK: - Capture

struct CaptureRecord: Sendable {
  let pk: Int
  let id: String?
  let surfaceForm: String
  let rawText: String
  let contextSentence: String?
  let contextStatus: String
  let captureMode: String
  let sourceAppBundleID: String?
  let sourceAppName: String?
  let sourceWindowTitle: String?
  let capturedAt: Double
  let vocabularyPK: Int?

  static let columns = """
  Z_PK, ZID, ZSURFACEFORM, ZRAWTEXT, ZCONTEXTSENTENCE, ZCONTEXTSTATUS, ZCAPTUREMODE, \
  ZSOURCEAPPBUNDLEID, ZSOURCEAPPNAME, ZSOURCEWINDOWTITLE, ZCAPTUREDAT, ZVOCABULARY
  """

  init(row: Row) {
    pk = row.int(0)
    id = CoreDataUUID.string(from: row.data(1))
    surfaceForm = row.string(2)
    rawText = row.string(3)
    contextSentence = row.text(4)
    contextStatus = row.string(5)
    captureMode = row.string(6)
    sourceAppBundleID = row.text(7)
    sourceAppName = row.text(8)
    sourceWindowTitle = row.text(9)
    capturedAt = row.double(10)
    vocabularyPK = row.optionalInt(11)
  }

  var jsonObject: [String: Any] {
    [
      "id": JSONOutput.optionalString(id),
      "surfaceForm": surfaceForm,
      "rawText": rawText,
      "contextSentence": JSONOutput.optionalString(contextSentence),
      "contextStatus": contextStatus,
      "captureMode": captureMode,
      "sourceAppName": JSONOutput.optionalString(sourceAppName),
      "sourceAppBundleId": JSONOutput.optionalString(sourceAppBundleID),
      "sourceWindowTitle": JSONOutput.optionalString(sourceWindowTitle),
      "capturedAt": CoreDataDate.iso8601(capturedAt) ?? NSNull()
    ]
  }
}

// MARK: - Study session

struct StudySessionRecord: Sendable {
  let pk: Int
  let startedAt: Double?
  let endedAt: Double?
  let durationSeconds: Int
  let kind: String
  let sourceSection: String?
  let sourceAppName: String?

  static let columns = """
  Z_PK, ZSTARTEDAT, ZENDEDAT, ZDURATIONSECONDS, ZKIND, ZSOURCESECTION, ZSOURCEAPPNAME
  """

  init(row: Row) {
    pk = row.int(0)
    startedAt = row.optionalDouble(1)
    endedAt = row.optionalDouble(2)
    durationSeconds = row.int(3)
    kind = row.string(4)
    sourceSection = row.text(5)
    sourceAppName = row.text(6)
  }

  var jsonObject: [String: Any] {
    [
      "startedAt": CoreDataDate.iso8601(startedAt) ?? NSNull(),
      "endedAt": CoreDataDate.iso8601(endedAt) ?? NSNull(),
      "durationSeconds": durationSeconds,
      "kind": kind,
      "sourceSection": JSONOutput.optionalString(sourceSection),
      "sourceAppName": JSONOutput.optionalString(sourceAppName)
    ]
  }
}

// MARK: - Lexicon entry

struct LexiconEntryRecord: Sendable {
  let id: Int64
  let sourceID: String
  let word: String
  let normalizedWord: String
  let lemma: String?
  let phonetic: String?
  let partOfSpeech: String?
  let meaning: String?
  let tags: [String]
  let example: String?

  static let columns = """
  id, source_id, word, normalized_word, lemma, phonetic, pos, meaning, tags, example
  """

  init(row: Row) {
    id = row.int64(0)
    sourceID = row.string(1)
    word = row.string(2)
    normalizedWord = row.string(3)
    lemma = row.text(4)
    phonetic = row.text(5)
    partOfSpeech = row.text(6)
    meaning = row.text(7)
    tags = row.text(8)?
      .split(separator: ",")
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty } ?? []
    example = row.text(9)
  }

  var jsonObject: [String: Any] {
    [
      "word": word,
      "lemma": JSONOutput.optionalString(lemma),
      "phonetic": JSONOutput.optionalString(phonetic),
      "partOfSpeech": JSONOutput.optionalString(partOfSpeech),
      "meaning": JSONOutput.optionalString(meaning),
      "tags": tags,
      "example": JSONOutput.optionalString(example),
      "sourceId": sourceID
    ]
  }
}
