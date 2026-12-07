import Foundation
import SQLite3

struct TestFixture {
  let directory: URL
  let learningURL: URL
  let lexiconURL: URL
  let now: Date
}

func makeFixture() throws -> TestFixture {
  // Fixed instant near the sample data in the real store (CoreData reference seconds).
  let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
  let directory = URL(fileURLWithPath: NSTemporaryDirectory())
    .appendingPathComponent("ric-mcp-tests-\(UUID().uuidString)", isDirectory: true)
  try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
  let fixture = TestFixture(
    directory: directory,
    learningURL: directory.appendingPathComponent("Learning.sqlite"),
    lexiconURL: directory.appendingPathComponent("Lexicon.sqlite"),
    now: now
  )

  try exec("""
  CREATE TABLE ZVOCABULARY (
    Z_PK INTEGER PRIMARY KEY, Z_ENT INTEGER, Z_OPT INTEGER, ZELAPSEDDAYS INTEGER,
    ZENCOUNTERCOUNT INTEGER, ZFSRSSTATE INTEGER, ZLAPSES INTEGER, ZREPS INTEGER,
    ZSCHEDULEDDAYS INTEGER, ZAIENRICHEDAT TIMESTAMP, ZCREATEDAT TIMESTAMP,
    ZDIFFICULTY FLOAT, ZDUEAT TIMESTAMP, ZLASTREVIEWAT TIMESTAMP, ZSTABILITY FLOAT,
    ZUPDATEDAT TIMESTAMP, ZAICONTEXTEXPLANATION VARCHAR, ZAIMORPHOLOGYBREAKDOWN VARCHAR,
    ZCUSTOMNOTE VARCHAR, ZDISPLAYWORD VARCHAR, ZMATCHSTATUS VARCHAR,
    ZMATCHEDLEXICONNAME VARCHAR, ZMEANING VARCHAR, ZPARTOFSPEECH VARCHAR,
    ZPHONETIC VARCHAR, ZWORD VARCHAR, ZID BLOB, ZPRIMARYCAPTUREID BLOB,
    ZLEXICONTAGS BLOB, ZAIEXTRACTEDWORDSJSON VARCHAR);
  CREATE TABLE ZCAPTURE (
    Z_PK INTEGER PRIMARY KEY, Z_ENT INTEGER, Z_OPT INTEGER, ZVOCABULARY INTEGER,
    ZCAPTUREDAT TIMESTAMP, ZCAPTUREMODE VARCHAR, ZCONTEXTSENTENCE VARCHAR,
    ZCONTEXTSTATUS VARCHAR, ZRAWTEXT VARCHAR, ZSOURCEAPPBUNDLEID VARCHAR,
    ZSOURCEAPPNAME VARCHAR, ZSOURCEWINDOWTITLE VARCHAR, ZSURFACEFORM VARCHAR, ZID BLOB);
  CREATE TABLE ZREVIEWLOG (
    Z_PK INTEGER PRIMARY KEY, Z_ENT INTEGER, Z_OPT INTEGER, ZDURATIONMS INTEGER,
    ZRATING INTEGER, ZSCHEDULEDDAYS INTEGER, ZVOCABULARY INTEGER,
    ZDIFFICULTYAFTER FLOAT, ZDIFFICULTYBEFORE FLOAT, ZREVIEWEDAT TIMESTAMP,
    ZSTABILITYAFTER FLOAT, ZSTABILITYBEFORE FLOAT, ZREVIEWMODE VARCHAR,
    ZCONTEXTCAPTUREID BLOB, ZID BLOB);
  CREATE TABLE ZSTUDYSESSION (
    Z_PK INTEGER PRIMARY KEY, Z_ENT INTEGER, Z_OPT INTEGER, ZDURATIONSECONDS INTEGER,
    ZCREATEDAT TIMESTAMP, ZENDEDAT TIMESTAMP, ZSTARTEDAT TIMESTAMP, ZKIND VARCHAR,
    ZSOURCEAPPNAME VARCHAR, ZSOURCESECTION VARCHAR, ZID BLOB);
  """, on: fixture.learningURL.path)

  // Columns follow VocabularyRecord.columns order (minus fields unused by fixtures).
  try exec("""
  INSERT INTO ZVOCABULARY
    (Z_PK, ZID, ZWORD, ZDISPLAYWORD, ZPHONETIC, ZPARTOFSPEECH, ZMEANING, ZCUSTOMNOTE,
     ZMATCHSTATUS, ZMATCHEDLEXICONNAME, ZENCOUNTERCOUNT, ZCREATEDAT, ZUPDATEDAT,
     ZFSRSSTATE, ZSTABILITY, ZDIFFICULTY, ZELAPSEDDAYS, ZSCHEDULEDDAYS, ZREPS, ZLAPSES,
     ZLASTREVIEWAT, ZDUEAT, ZPRIMARYCAPTUREID, ZAICONTEXTEXPLANATION,
     ZAIMORPHOLOGYBREAKDOWN, ZAIENRICHEDAT)
  VALUES
    (1, randomblob(16), 'serendipity', 'Serendipity', '/ˌserənˈdɪpɪti/', 'n.',
     '意外发现美好事物的能力', NULL, 'matched', 'ECDICT', 3, 799000000, 799900000,
     2, 25.0, 8.0, 10, 20, 4, 0, 799900000, 799913500, NULL, NULL, NULL, NULL),
    (2, randomblob(16), 'ephemeral', 'ephemeral', '/ɪˈfemərəl/', 'adj.', '短暂的', NULL,
     'manualMatched', NULL, 2, 799100000, 799990000, 2, 3.0, 5.0, 3, 4, 2, 1,
     799999640, 800086400, NULL, NULL, NULL, NULL),
    (3, randomblob(16), 'lucid', 'lucid', NULL, NULL, NULL, NULL, 'unmatched', NULL, 1,
     799500000, 799500000, 0, 0, 0, 0, 0, 0, 0, NULL, 800864000, NULL, NULL, NULL, NULL),
    (4, randomblob(16), 'quixotic', 'quixotic', NULL, 'adj.', '不切实际的', NULL,
     'unmatched', NULL, 1, 799600000, 799800000, 1, 5.0, 6.0, 1, 2, 1, 0,
     799800000, 800500000, NULL, NULL, NULL, NULL);
  """, on: fixture.learningURL.path)

  try exec("""
  INSERT INTO ZCAPTURE
    (Z_PK, ZVOCABULARY, ZCAPTUREDAT, ZCAPTUREMODE, ZCONTEXTSENTENCE, ZCONTEXTSTATUS,
     ZRAWTEXT, ZSOURCEAPPBUNDLEID, ZSOURCEAPPNAME, ZSOURCEWINDOWTITLE, ZSURFACEFORM, ZID)
  VALUES
    (1, 1, 799900000, 'hotkeyAX', 'A moment of serendipity changed everything.',
     'fullSentence', 'serendipity', 'com.google.Chrome', 'Google Chrome', 'Article - Safari',
     'Serendipity', randomblob(16)),
    (2, 1, 799000000, 'passiveClipboard', NULL, 'wordOnly', 'serendipity',
     NULL, 'Notes', NULL, 'serendipity', randomblob(16)),
    (3, 2, 799990000, 'hotkeyAX', 'The ephemeral beauty of the moment.',
     'fullSentence', 'ephemeral', 'com.apple.Safari', 'Safari', 'Poems',
     'ephemeral', randomblob(16));
  """, on: fixture.learningURL.path)

  try exec("""
  INSERT INTO ZREVIEWLOG
    (Z_PK, ZDURATIONMS, ZRATING, ZSCHEDULEDDAYS, ZVOCABULARY, ZREVIEWEDAT, ZREVIEWMODE, ZID)
  VALUES
    (1, 1200, 4, 20, 1, 799900000, 'contextRecall', randomblob(16)),
    (2, 900, 3, 4, 2, 799990000, 'clozeTyping', randomblob(16)),
    (3, 2000, 1, 1, 2, 799999640, 'contextRecall', randomblob(16));
  INSERT INTO ZSTUDYSESSION
    (Z_PK, ZDURATIONSECONDS, ZCREATEDAT, ZENDEDAT, ZSTARTEDAT, ZKIND, ZSOURCEAPPNAME, ZSOURCESECTION, ZID)
  VALUES
    (1, 600, 799990600, 799990600, 799990000, 'review', 'LexiContext', 'Review', randomblob(16)),
    (2, 300, 799800300, 799800300, 799800000, 'reading', 'Safari', NULL, randomblob(16));
  """, on: fixture.learningURL.path)

  try exec("""
  CREATE TABLE lexicon_entries (
    id INTEGER PRIMARY KEY AUTOINCREMENT, source_id TEXT NOT NULL, word TEXT NOT NULL,
    normalized_word TEXT NOT NULL, lemma TEXT, phonetic TEXT, pos TEXT, meaning TEXT,
    tags TEXT, example TEXT);
  INSERT INTO lexicon_entries
    (source_id, word, normalized_word, lemma, phonetic, pos, meaning, tags, example)
  VALUES
    ('11111111-1111-4111-8111-000000000006', 'serendipity', 'serendipity', 'serendipity',
     '/ˌserənˈdɪpɪti/', 'n.', '意外发现珍奇事物的运气', 'CET6', 'A happy serendipity.'),
    ('11111111-1111-4111-8111-000000000006', 'serendipitous', 'serendipitous', 'serendipity',
     NULL, 'adj.', '意外发现的', 'CET6', NULL);
  """, on: fixture.lexiconURL.path)

  return fixture
}

private func exec(_ sql: String, on path: String) throws {
  var database: OpaquePointer?
  guard sqlite3_open(path, &database) == SQLITE_OK else {
    throw TestError.sqlite("open \(path)")
  }
  defer { sqlite3_close(database) }
  var errorMessage: UnsafeMutablePointer<CChar>?
  if sqlite3_exec(database, sql, nil, nil, &errorMessage) != SQLITE_OK {
    let message = errorMessage.map { String(cString: $0) } ?? "unknown error"
    sqlite3_free(errorMessage)
    throw TestError.sqlite(message)
  }
}

enum TestError: Error {
  case sqlite(String)
}

func cleanup(_ fixture: TestFixture) {
  try? FileManager.default.removeItem(at: fixture.directory)
}
