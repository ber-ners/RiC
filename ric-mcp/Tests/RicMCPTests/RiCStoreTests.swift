import XCTest
@testable import RicMCP

final class RiCStoreTests: XCTestCase {
  func testCoreDataDateAndUUIDConversion() throws {
    let fixture = try makeFixture()
    defer { cleanup(fixture) }
    let store = try RiCStore(
      learningDBURL: fixture.learningURL,
      lexiconDBURL: fixture.lexiconURL,
      now: fixture.now
    )

    let words = try store.searchVocabulary(query: "serendipity")
    XCTAssertEqual(words.count, 1)
    let word = try XCTUnwrap(words.first)
    XCTAssertEqual(word.dueAt, 799_913_500, accuracy: 0.001)
    XCTAssertEqual(CoreDataDate.date(from: word.dueAt).timeIntervalSinceReferenceDate, 799_913_500, accuracy: 0.001)
    let formatter = ISO8601DateFormatter()
    formatter.timeZone = TimeZone(secondsFromGMT: 0)
    let expectedDate = Date(timeIntervalSince1970: 978_307_200 + 799_913_500)
    XCTAssertEqual(CoreDataDate.iso8601(word.dueAt), formatter.string(from: expectedDate))
    XCTAssertEqual(word.id?.count, 36) // canonical 8-4-4-4-12 UUID from the 16-byte blob
    XCTAssertEqual(word.jsonObject()["phonetic"] as? String, "/ˌserənˈdɪpɪti/")
    XCTAssertEqual(word.jsonObject()["captureCount"] as? Int, 3)
  }

  func testSearchVocabularyFilters() throws {
    let fixture = try makeFixture()
    defer { cleanup(fixture) }
    let store = try RiCStore(
      learningDBURL: fixture.learningURL,
      lexiconDBURL: fixture.lexiconURL,
      now: fixture.now
    )

    XCTAssertEqual(try store.searchVocabulary().count, 4)
    XCTAssertEqual(try store.searchVocabulary(query: "lucid").map(\.word), ["lucid"])
    XCTAssertEqual(try store.searchVocabulary(status: "unmatched").count, 2)
    XCTAssertEqual(try store.searchVocabulary(mastery: "mastered").map(\.word), ["serendipity"])
    XCTAssertEqual(try store.searchVocabulary(mastery: "lapsed").map(\.word), ["ephemeral"])
    XCTAssertEqual(try store.searchVocabulary(limit: 2).count, 2)
    XCTAssertThrowsError(try store.searchVocabulary(status: "bogus"))
    XCTAssertThrowsError(try store.searchVocabulary(mastery: "bogus"))
  }

  func testSearchEscapesLikeWildcards() throws {
    let fixture = try makeFixture()
    defer { cleanup(fixture) }
    let store = try RiCStore(
      learningDBURL: fixture.learningURL,
      lexiconDBURL: fixture.lexiconURL,
      now: fixture.now
    )
    XCTAssertTrue(try store.searchVocabulary(query: "%").isEmpty)
    XCTAssertTrue(try store.searchVocabulary(query: "_").isEmpty)
  }

  func testWordContextIncludesCaptures() throws {
    let fixture = try makeFixture()
    defer { cleanup(fixture) }
    let store = try RiCStore(
      learningDBURL: fixture.learningURL,
      lexiconDBURL: fixture.lexiconURL,
      now: fixture.now
    )

    let (word, captures) = try store.wordDetail(word: "SERENDIPITY")
    XCTAssertEqual(word?.displayWord, "Serendipity")
    XCTAssertEqual(captures.count, 2)
    XCTAssertEqual(captures.first?.sourceAppName, "Google Chrome")
    XCTAssertEqual(captures.first?.contextSentence, "A moment of serendipity changed everything.")
    XCTAssertEqual(captures.first?.jsonObject["contextStatus"] as? String, "fullSentence")
    XCTAssertNotNil(captures.first?.jsonObject["capturedAt"] as? String)

    let missing = try store.wordDetail(word: "not-saved")
    XCTAssertNil(missing.0)
    XCTAssertTrue(missing.1.isEmpty)
  }

  func testDueReviewsSummary() throws {
    let fixture = try makeFixture()
    defer { cleanup(fixture) }
    let store = try RiCStore(
      learningDBURL: fixture.learningURL,
      lexiconDBURL: fixture.lexiconURL,
      now: fixture.now
    )

    let report = try store.dueReviews()
    XCTAssertEqual(Set(report.items.map(\.word)), ["serendipity", "ephemeral"])
    XCTAssertEqual(report.summary["totalVocabulary"] as? Int, 4)
    XCTAssertEqual(report.summary["dueCount"] as? Int, 1)
    XCTAssertEqual(report.summary["recentlyLapsedCount"] as? Int, 1)
    XCTAssertEqual(report.summary["overdueMoreThanOneDay"] as? Int, 1)
    XCTAssertEqual(report.summary["newCount"] as? Int, 1)
    XCTAssertEqual(report.summary["masteredCount"] as? Int, 1)
    XCTAssertNotNil(report.summary["nextDueAt"] as? String)
  }

  func testStudyStats() throws {
    let fixture = try makeFixture()
    defer { cleanup(fixture) }
    let store = try RiCStore(
      learningDBURL: fixture.learningURL,
      lexiconDBURL: fixture.lexiconURL,
      now: fixture.now
    )

    let stats = try store.studyStats()
    XCTAssertEqual(stats.summary["totalVocabulary"] as? Int, 4)
    XCTAssertEqual(stats.summary["totalCaptures"] as? Int, 3)
    XCTAssertEqual(stats.summary["totalReviewLogs"] as? Int, 3)
    XCTAssertEqual(stats.summary["totalStudySessions"] as? Int, 2)
    XCTAssertEqual(stats.summary["matchedVocabulary"] as? Int, 2)
    XCTAssertEqual(stats.summary["reviewsInWindow"] as? Int, 3)
    XCTAssertEqual(stats.summary["studySecondsInWindow"] as? Int, 900)
    let ratings = try XCTUnwrap(stats.summary["ratingsInWindow"] as? [String: Int])
    XCTAssertEqual(ratings["again"], 1)
    XCTAssertEqual(ratings["good"], 1)
    XCTAssertEqual(ratings["easy"], 1)
    XCTAssertEqual(stats.recentSessions.count, 2)
    XCTAssertEqual(stats.recentSessions.first?.durationSeconds, 600)
  }

  func testLookupLexiconExactAndPrefix() throws {
    let fixture = try makeFixture()
    defer { cleanup(fixture) }
    let store = try RiCStore(
      learningDBURL: fixture.learningURL,
      lexiconDBURL: fixture.lexiconURL,
      now: fixture.now
    )

    let exact = try store.lookupLexicon(word: "Serendipity")
    XCTAssertEqual(exact.count, 2)
    XCTAssertEqual(exact.first?.word, "serendipity")
    XCTAssertEqual(exact.first?.tags, ["CET6"])
    XCTAssertEqual(exact.first?.jsonObject["meaning"] as? String, "意外发现珍奇事物的运气")
    let prefix = try store.lookupLexicon(word: "serend")
    XCTAssertEqual(prefix.count, 2)
    XCTAssertTrue(try store.lookupLexicon(word: "missing").isEmpty)
  }

  func testConnectionIsReadOnly() throws {
    let fixture = try makeFixture()
    defer { cleanup(fixture) }
    let database = try ReadOnlyDatabase(path: fixture.learningURL.path)
    XCTAssertThrowsError(
      try database.query("INSERT INTO ZVOCABULARY (ZWORD) VALUES ('hacked')") { _ in }
    )
  }
}
