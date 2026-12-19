import Foundation
import SQLite3
import Testing
@testable import LexiContextCore
@testable import RiCCLIKit

@Suite("RiC CLI & Store Facade")
@MainActor
struct RiCCLITests {
  private func makeTempDirectory() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appending(path: "RicCLITests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
  }

  private func runCLI(
    _ arguments: [String],
    dataDirectory: URL,
    input: Data = Data()
  ) async -> (exitCode: Int32, json: [String: Any], stdout: String, stderr: String) {
    let result = await RiCCommandRunner.run(
      arguments: arguments + ["--data-dir", dataDirectory.path],
      environment: [:],
      currentDirectory: dataDirectory,
      readInput: { input }
    )
    let object = (try? JSONSerialization.jsonObject(with: Data(result.stdout.utf8))) as? [String: Any] ?? [:]
    return (result.exitCode, object, result.stdout, result.stderr)
  }

  private func dataObject(_ json: [String: Any]) -> [String: Any] {
    json["data"] as? [String: Any] ?? [:]
  }

  private func errorCode(_ json: [String: Any]) -> String? {
    (json["error"] as? [String: Any])?["code"] as? String
  }

  private func writeCustomLexicon(_ directory: URL) throws -> URL {
    let url = directory.appending(path: "custom.csv")
    let csv = """
    word,phonetic,pos,meaning,tags,example
    ephemeral,ɪˈfemərəl,adj.,lasting for a very short time,IELTS,The ephemeral beauty faded.
    elastic,ɪˈlæstɪk,adj.,able to recover quickly,IELTS,The band stayed elastic through hard times.
    """
    try csv.write(to: url, atomically: true, encoding: .utf8)
    return url
  }

  @Test func preflightRefusesMissingStoresAndNeverCreatesFiles() async throws {
    let root = try makeTempDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    let dataDirectory = root.appending(path: "not-initialized")

    let doctor = await runCLI(["doctor"], dataDirectory: dataDirectory)
    #expect(doctor.exitCode == 0)
    #expect(dataObject(doctor.json)["valid"] as? Bool == false)
    #expect(dataObject(doctor.json)["initialized"] as? Bool == false)
    #expect((dataObject(doctor.json)["learningProblemCode"] as? String) == "DATABASE_NOT_INITIALIZED")
    #expect(!FileManager.default.fileExists(atPath: dataDirectory.path))

    let capture = await runCLI(["vocab", "capture", "ephemeral"], dataDirectory: dataDirectory)
    #expect(capture.exitCode == 4)
    #expect(errorCode(capture.json) == "DATABASE_NOT_INITIALIZED")
    #expect(!FileManager.default.fileExists(atPath: dataDirectory.appending(path: "Learning.sqlite").path))
    #expect(!FileManager.default.fileExists(atPath: dataDirectory.appending(path: "Lexicon.sqlite").path))

    #expect(throws: RiCDataError.self) {
      _ = try RiCDatabase(dataDirectory: dataDirectory, access: .readOnly, stores: .both)
    }
  }

  @Test func initIsExplicitAndIdempotent() async throws {
    let dataDirectory = try makeTempDirectory()
    defer { try? FileManager.default.removeItem(at: dataDirectory) }

    let first = await runCLI(["init"], dataDirectory: dataDirectory)
    #expect(first.exitCode == 0)
    let firstData = dataObject(first.json)
    #expect(firstData["createdLearningDatabase"] as? Bool == true)
    #expect(firstData["createdLexiconDatabase"] as? Bool == true)
    #expect((firstData["inspection"] as? [String: Any])?["valid"] as? Bool == true)

    let second = await runCLI(["init"], dataDirectory: dataDirectory)
    #expect(second.exitCode == 0)
    #expect(dataObject(second.json)["createdLearningDatabase"] as? Bool == false)
    #expect(dataObject(second.json)["createdLexiconDatabase"] as? Bool == false)
    #expect(FileManager.default.fileExists(atPath: dataDirectory.appending(path: "Learning.sqlite").path))
    #expect(FileManager.default.fileExists(atPath: dataDirectory.appending(path: "Lexicon.sqlite").path))

    let doctor = await runCLI(["doctor"], dataDirectory: dataDirectory)
    #expect(dataObject(doctor.json)["valid"] as? Bool == true)
    #expect(dataObject(doctor.json)["vocabularyCount"] as? Int == 0)
    #expect(dataObject(doctor.json)["dataDirectoryExists"] as? Bool == true)
    #expect(dataObject(doctor.json)["dataDirectoryWritable"] as? Bool == true)
    #expect(dataObject(doctor.json)["writeLockHeld"] as? Bool == false)
    #expect(dataObject(doctor.json)["pendingLexiconTransitions"] as? Int == 0)
    #expect((dataObject(doctor.json)["warnings"] as? [String])?.isEmpty == true)

    let lockURL = dataDirectory.appending(path: ".ric-write.lock")
    do {
      let heldLock = try RiCFileLock(url: lockURL, timeout: 0.2)
      let lockedDoctor = await runCLI(["doctor"], dataDirectory: dataDirectory)
      let lockedData = dataObject(lockedDoctor.json)
      #expect(lockedData["writeLockHeld"] as? Bool == true)
      #expect((lockedData["warnings"] as? [String])?.contains { $0.contains("write lock") } == true)
      withExtendedLifetime(heldLock) {}
    }
    let unlockedDoctor = await runCLI(["doctor"], dataDirectory: dataDirectory)
    #expect(dataObject(unlockedDoctor.json)["writeLockHeld"] as? Bool == false)
  }

  @Test func schemaAndHelpSelfDiscoveryAreMachineReadable() async throws {
    let dataDirectory = try makeTempDirectory()
    defer { try? FileManager.default.removeItem(at: dataDirectory) }

    let schema = await runCLI(["schema"], dataDirectory: dataDirectory)
    #expect(schema.exitCode == 0)
    let schemaData = dataObject(schema.json)
    #expect(schemaData["cliVersion"] as? String == CLIVersion.current)
    let commands = schemaData["commands"] as? [[String: Any]] ?? []
    #expect(commands.count >= 25)
    let captureSpec = commands.first { ($0["name"] as? String) == "vocab.capture" }
    #expect(captureSpec?["mutating"] as? Bool == true)
    #expect(captureSpec?["supportsDryRun"] as? Bool == true)
    let options = captureSpec?["options"] as? [[String: Any]] ?? []
    #expect(options.contains { ($0["name"] as? String) == "context" })

    let single = await runCLI(["schema", "vocab.capture"], dataDirectory: dataDirectory)
    #expect((dataObject(single.json)["commands"] as? [[String: Any]])?.count == 1)

    let help = await RiCCommandRunner.run(arguments: ["vocab", "capture", "--help"], environment: [:], currentDirectory: dataDirectory)
    #expect(help.exitCode == 0)
    #expect(help.stdout.contains("vocab.capture"))
    #expect(help.stdout.contains("--context"))

    let badOption = await runCLI(["vocab", "capture", "ephemeral", "--bogus"], dataDirectory: dataDirectory)
    #expect(badOption.exitCode == 2)
    #expect(errorCode(badOption.json) == "INVALID_ARGUMENT")

    let missing = await runCLI(["vocab", "capture"], dataDirectory: dataDirectory)
    #expect(missing.exitCode == 2)
    #expect(errorCode(missing.json) == "MISSING_ARGUMENT")

    let unknown = await runCLI(["nope"], dataDirectory: dataDirectory)
    #expect(unknown.exitCode == 2)
    #expect(errorCode(unknown.json) == "UNKNOWN_COMMAND")
  }

  @Test func captureUpdateQueryAndFieldProjection() async throws {
    let dataDirectory = try makeTempDirectory()
    defer { try? FileManager.default.removeItem(at: dataDirectory) }
    _ = await runCLI(["init"], dataDirectory: dataDirectory)

    let captured = await runCLI(
      ["vocab", "capture", "ephemeral", "--context", "Cherry blossoms are ephemeral.", "--source-app", "Safari", "--meaning", "short-lived", "--note", "mnemonic"],
      dataDirectory: dataDirectory
    )
    #expect(captured.exitCode == 0)
    let captureData = dataObject(captured.json)
    #expect(captureData["action"] as? String == "created")
    let vocab = captureData["vocabulary"] as? [String: Any] ?? [:]
    #expect(vocab["displayWord"] as? String == "ephemeral")
    #expect(vocab["meaning"] as? String == "short-lived")
    #expect(vocab["customNote"] as? String == "mnemonic")
    #expect(vocab["primaryContextSentence"] as? String == "Cherry blossoms are ephemeral.")

    let duplicate = await runCLI(
      ["vocab", "capture", "ephemeral", "--context", "Another ephemeral moment.", "--if-absent"],
      dataDirectory: dataDirectory
    )
    #expect(duplicate.exitCode == 0)
    #expect(dataObject(duplicate.json)["action"] as? String == "exists")

    let appended = await runCLI(
      ["vocab", "capture", "ephemeral", "--context", "Another ephemeral moment."],
      dataDirectory: dataDirectory
    )
    #expect(appended.exitCode == 0)
    #expect(dataObject(appended.json)["action"] as? String == "appendedContext")

    let update = await runCLI(
      ["vocab", "update", "ephemeral", "--meaning", "lasting a very short time", "--clear-note", "--append-context", "Fame can be ephemeral."],
      dataDirectory: dataDirectory
    )
    #expect(update.exitCode == 0)
    let updated = dataObject(update.json)["vocabulary"] as? [String: Any] ?? [:]
    #expect(updated["meaning"] as? String == "lasting a very short time")
    #expect(updated["customNote"] == nil)

    let get = await runCLI(["vocab", "get", "ephemeral"], dataDirectory: dataDirectory)
    #expect(get.exitCode == 0)
    let getData = dataObject(get.json)
    #expect((getData["captures"] as? [[String: Any]])?.count == 3)
    #expect((getData["reviewLogs"] as? [[String: Any]])?.isEmpty == true)

    let projected = await runCLI(
      ["vocab", "list", "--search", "cherry", "--fields", "word,meaning,primaryContextSentence"],
      dataDirectory: dataDirectory
    )
    #expect(projected.exitCode == 0)
    let projectedData = dataObject(projected.json)
    #expect(projectedData["matched"] as? Int == 1)
    let record = (projectedData["records"] as? [[String: Any]])?.first ?? [:]
    #expect(Set(record.keys) == ["word", "meaning", "primaryContextSentence"])

    let topLevelProjection = await runCLI(
      ["vocab", "list", "--fields", "matched,word"],
      dataDirectory: dataDirectory
    )
    #expect(topLevelProjection.exitCode == 0)
    let topLevelData = dataObject(topLevelProjection.json)
    #expect(topLevelData["matched"] as? Int == 1)
    #expect(topLevelData["records"] == nil)

    let unknownFieldProjection = await runCLI(
      ["vocab", "get", "ephemeral", "--no-captures", "--no-review-logs", "--fields", "doesNotExist"],
      dataDirectory: dataDirectory
    )
    #expect(unknownFieldProjection.exitCode == 0)
    #expect(dataObject(unknownFieldProjection.json).isEmpty)

    let dryRunUpdate = await runCLI(
      ["vocab", "update", "ephemeral", "--meaning", "should not persist", "--dry-run"],
      dataDirectory: dataDirectory
    )
    #expect(dryRunUpdate.exitCode == 0)
    #expect(dataObject(dryRunUpdate.json)["action"] as? String == "wouldUpdate")
    let afterDryRun = await runCLI(["vocab", "get", "ephemeral", "--no-captures", "--no-review-logs"], dataDirectory: dataDirectory)
    #expect((dataObject(afterDryRun.json)["meaning"] as? String) == "lasting a very short time")

    let conflict = await runCLI(["vocab", "list", "--mastered", "--unmastered"], dataDirectory: dataDirectory)
    #expect(conflict.exitCode == 2)
    #expect(errorCode(conflict.json) == "INVALID_ARGUMENT")

    let deleteWithoutYes = await runCLI(["vocab", "delete", "ephemeral"], dataDirectory: dataDirectory)
    #expect(deleteWithoutYes.exitCode == 2)
    #expect(errorCode(deleteWithoutYes.json) == "CONFIRMATION_REQUIRED")

    let deleteDryRun = await runCLI(["vocab", "delete", "ephemeral", "--dry-run"], dataDirectory: dataDirectory)
    #expect(deleteDryRun.exitCode == 0)
    #expect(dataObject(deleteDryRun.json)["deletedCount"] as? Int == 0)

    let ephemeralID = getData["id"] as? String ?? ""
    let duplicateDeleteDryRun = await runCLI(
      ["vocab", "delete", "ephemeral", ephemeralID, "--dry-run"],
      dataDirectory: dataDirectory
    )
    #expect(duplicateDeleteDryRun.exitCode == 0)
    #expect((dataObject(duplicateDeleteDryRun.json)["results"] as? [[String: Any]])?.count == 1)

    let deleted = await runCLI(["vocab", "delete", "ephemeral", "--yes"], dataDirectory: dataDirectory)
    #expect(deleted.exitCode == 0)
    #expect(dataObject(deleted.json)["deletedCount"] as? Int == 1)

    let missing = await runCLI(["vocab", "get", "ephemeral"], dataDirectory: dataDirectory)
    #expect(missing.exitCode == 3)
    #expect(errorCode(missing.json) == "NOT_FOUND")
  }

  @Test func lexiconImportLookupSearchAndSourceManagement() async throws {
    let root = try makeTempDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    let dataDirectory = root.appending(path: "data")
    _ = await runCLI(["init"], dataDirectory: dataDirectory)
    let csvURL = try writeCustomLexicon(root)

    let builtin = await runCLI(["lexicon", "builtin"], dataDirectory: dataDirectory)
    #expect(builtin.exitCode == 0)
    #expect(dataObject(builtin.json)["count"] as? Int == 13)

    let dryImport = await runCLI(["lexicon", "import", csvURL.path, "--name", "Test Words", "--dry-run"], dataDirectory: dataDirectory)
    #expect(dryImport.exitCode == 0)
    #expect(dataObject(dryImport.json)["importedCount"] as? Int == 0)
    let sourcesAfterDry = await runCLI(["lexicon", "sources"], dataDirectory: dataDirectory)
    #expect(dataObject(sourcesAfterDry.json)["count"] as? Int == 0)

    let imported = await runCLI(["lexicon", "import", csvURL.path, "--name", "Test Words"], dataDirectory: dataDirectory)
    #expect(imported.exitCode == 0)
    let importData = dataObject(imported.json)
    #expect(importData["importedCount"] as? Int == 2)
    #expect(importData["detectedFormat"] as? String == "customCSV")
    let sourceId = (importData["source"] as? [String: Any])?["id"] as? String
    #expect(sourceId != nil)

    let lookup = await runCLI(["lexicon", "lookup", "ephemeral", "--no-suggestions"], dataDirectory: dataDirectory)
    #expect(lookup.exitCode == 0)
    let lookupData = dataObject(lookup.json)
    let matched = lookupData["matched"] as? [String: Any] ?? [:]
    #expect(matched["word"] as? String == "ephemeral")
    #expect(matched["matchedStrategy"] as? String == "exactSurface")
    #expect(matched["sourceName"] as? String == "Test Words")

    let inflection = await runCLI(["lexicon", "lookup", "ephemerally", "--no-suggestions"], dataDirectory: dataDirectory)
    #expect((dataObject(inflection.json)["matched"] as? [String: Any])?["word"] as? String == "ephemeral")

    let search = await runCLI(["lexicon", "search", "ephem", "--limit", "1"], dataDirectory: dataDirectory)
    #expect(search.exitCode == 0)
    let searchData = dataObject(search.json)
    #expect(searchData["count"] as? Int == 1)
    #expect(searchData["total"] as? Int == 1)
    #expect(searchData["hasMore"] as? Bool == false)

    let searchPage = await runCLI(["lexicon", "search", "e", "--limit", "1", "--offset", "1"], dataDirectory: dataDirectory)
    #expect(searchPage.exitCode == 0)
    let searchPageData = dataObject(searchPage.json)
    #expect(searchPageData["count"] as? Int == 1)
    #expect(searchPageData["hasMore"] as? Bool == false)
    #expect(searchPageData["total"] as? Int == 2)
    #expect((searchPageData["entries"] as? [[String: Any]])?.first?["word"] as? String == "ephemeral")

    let searchFirstPage = await runCLI(["lexicon", "search", "e", "--limit", "1"], dataDirectory: dataDirectory)
    #expect(searchFirstPage.exitCode == 0)
    let searchFirstPageData = dataObject(searchFirstPage.json)
    #expect(searchFirstPageData["count"] as? Int == 1)
    #expect(searchFirstPageData["hasMore"] as? Bool == true)
    #expect(searchFirstPageData["total"] == nil)

    let searchPastEnd = await runCLI(["lexicon", "search", "e", "--limit", "5", "--offset", "100"], dataDirectory: dataDirectory)
    #expect(searchPastEnd.exitCode == 0)
    let searchPastEndData = dataObject(searchPastEnd.json)
    #expect(searchPastEndData["count"] as? Int == 0)
    #expect(searchPastEndData["hasMore"] as? Bool == false)
    #expect(searchPastEndData["total"] as? Int == 2)

    let entries = await runCLI(["lexicon", "entries", "Test Words", "--limit", "1"], dataDirectory: dataDirectory)
    #expect(entries.exitCode == 0)
    #expect(dataObject(entries.json)["total"] as? Int == 2)
    #expect(dataObject(entries.json)["hasMore"] as? Bool == true)

    let disable = await runCLI(["lexicon", "disable", "Test Words"], dataDirectory: dataDirectory)
    #expect(disable.exitCode == 0)
    #expect(dataObject(disable.json)["changed"] as? Bool == true)
    let lookupDisabled = await runCLI(["lexicon", "lookup", "ephemeral", "--no-suggestions"], dataDirectory: dataDirectory)
    #expect(dataObject(lookupDisabled.json)["matched"] == nil)

    let enable = await runCLI(["lexicon", "enable", "Test Words"], dataDirectory: dataDirectory)
    #expect(dataObject(enable.json)["changed"] as? Bool == true)

    let priority = await runCLI(["lexicon", "priority", "Test Words", "--delta", "-1"], dataDirectory: dataDirectory)
    #expect(priority.exitCode == 0)
    #expect(dataObject(priority.json)["changed"] as? Bool == false)

    let deleteWithoutYes = await runCLI(["lexicon", "delete", "Test Words"], dataDirectory: dataDirectory)
    #expect(deleteWithoutYes.exitCode == 2)
    #expect(errorCode(deleteWithoutYes.json) == "CONFIRMATION_REQUIRED")

    let deleteDryRun = await runCLI(["lexicon", "delete", "Test Words", "--dry-run"], dataDirectory: dataDirectory)
    #expect(deleteDryRun.exitCode == 0)
    #expect(dataObject(deleteDryRun.json)["action"] as? String == "wouldDelete")

    let deleted = await runCLI(["lexicon", "delete", sourceId!, "--yes"], dataDirectory: dataDirectory)
    #expect(deleted.exitCode == 0)
    #expect(dataObject(deleted.json)["action"] as? String == "deleted")
    let sourcesAfterDelete = await runCLI(["lexicon", "sources"], dataDirectory: dataDirectory)
    #expect(dataObject(sourcesAfterDelete.json)["count"] as? Int == 0)
  }

  @Test func builtinLexiconInstallAndCaptureMatching() async throws {
    let dataDirectory = try makeTempDirectory()
    defer { try? FileManager.default.removeItem(at: dataDirectory) }
    _ = await runCLI(["init"], dataDirectory: dataDirectory)

    let dryRun = await runCLI(["lexicon", "install", "cet4", "--dry-run"], dataDirectory: dataDirectory)
    #expect(dryRun.exitCode == 0)
    let sourcesAfterDry = await runCLI(["lexicon", "sources"], dataDirectory: dataDirectory)
    #expect(dataObject(sourcesAfterDry.json)["count"] as? Int == 0)

    let installed = await runCLI(["lexicon", "install", "cet4"], dataDirectory: dataDirectory)
    #expect(installed.exitCode == 0)
    let installData = dataObject(installed.json)
    #expect((installData["importedCount"] as? Int ?? 0) > 3_000)
    #expect((installData["source"] as? [String: Any])?["slug"] as? String == "cet4")

    let captured = await runCLI(
      ["vocab", "capture", "abandoned", "--context", "The abandoned puppy waited."],
      dataDirectory: dataDirectory
    )
    #expect(captured.exitCode == 0)
    let captureData = dataObject(captured.json)
    #expect(captureData["matchedLexicon"] as? String == "CET-4 (College English Test Band 4)")
    let vocab = captureData["vocabulary"] as? [String: Any] ?? [:]
    #expect(vocab["word"] as? String == "abandon")
    #expect(vocab["matchStatus"] as? String == "matched")
    #expect((vocab["lexiconTags"] as? [String])?.contains("CET4") == true)
  }

  @Test func reviewQueueSubmitDryRunHistoryAndMastery() async throws {
    let dataDirectory = try makeTempDirectory()
    defer { try? FileManager.default.removeItem(at: dataDirectory) }
    _ = await runCLI(["init"], dataDirectory: dataDirectory)
    _ = await runCLI(
      ["vocab", "capture", "lucid", "--context", "A lucid explanation.", "--captured-at", "2026-12-17T08:00:00Z"],
      dataDirectory: dataDirectory
    )

    let queue = await runCLI(["review", "queue", "--now", "2026-12-17T09:00:00Z"], dataDirectory: dataDirectory)
    #expect(queue.exitCode == 0)
    let queueData = dataObject(queue.json)
    #expect(queueData["cardCount"] as? Int == 1)
    #expect((queueData["cards"] as? [[String: Any]])?.first?["word"] as? String == "lucid")

    let dryRun = await runCLI(
      ["review", "submit", "lucid", "--rating", "good", "--duration-ms", "4200", "--at", "2026-12-17T09:05:00Z", "--dry-run"],
      dataDirectory: dataDirectory
    )
    #expect(dryRun.exitCode == 0)
    let dryData = dataObject(dryRun.json)
    #expect(dryData["dryRun"] as? Bool == true)
    #expect(dryData["submitted"] as? Bool == false)
    #expect(dryData["newState"] as? String == "review")
    #expect((dryData["scheduledDays"] as? Int ?? 0) > 0)

    let historyBefore = await runCLI(["review", "history"], dataDirectory: dataDirectory)
    #expect(dataObject(historyBefore.json)["total"] as? Int == 0)

    let submitted = await runCLI(
      ["review", "submit", "lucid", "--rating", "good", "--duration-ms", "4200", "--at", "2026-12-17T09:05:00Z"],
      dataDirectory: dataDirectory
    )
    #expect(submitted.exitCode == 0)
    let submitData = dataObject(submitted.json)
    #expect(submitData["submitted"] as? Bool == true)
    #expect(submitData["reviewLogId"] as? String != nil)
    #expect(submitData["newState"] as? String == "review")
    #expect(submitData["stabilityAfter"] as? Double ?? 0 > 0)

    let history = await runCLI(["review", "history", "--word", "lucid", "--rating", "good"], dataDirectory: dataDirectory)
    #expect(history.exitCode == 0)
    let historyData = dataObject(history.json)
    #expect(historyData["total"] as? Int == 1)
    #expect((historyData["records"] as? [[String: Any]])?.first?["word"] as? String == "lucid")
    #expect((historyData["records"] as? [[String: Any]])?.first?["durationMs"] as? Int == 4200)

    let mastery = await runCLI(["review", "mastery", "--now", "2026-12-17T09:10:00Z"], dataDirectory: dataDirectory)
    #expect(mastery.exitCode == 0)
    let masteryData = dataObject(mastery.json)
    #expect(masteryData["totalVocabulary"] as? Int == 1)
    #expect((masteryData["byFSRSState"] as? [String: Int])?["review"] == 1)

    let invalidRating = await runCLI(["review", "submit", "lucid", "--rating", "perfect"], dataDirectory: dataDirectory)
    #expect(invalidRating.exitCode == 2)
    #expect(errorCode(invalidRating.json) == "INVALID_ARGUMENT")
  }

  @Test func statisticsExportAndBackup() async throws {
    let root = try makeTempDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    let dataDirectory = root.appending(path: "data")
    _ = await runCLI(["init"], dataDirectory: dataDirectory)
    _ = await runCLI(
      ["vocab", "capture", "lucid", "--context", "A lucid explanation.", "--source-app", "Safari", "--captured-at", "2026-12-17T08:00:00Z"],
      dataDirectory: dataDirectory
    )
    _ = await runCLI(
      ["review", "submit", "lucid", "--rating", "good", "--duration-ms", "3000", "--at", "2026-12-17T09:05:00Z"],
      dataDirectory: dataDirectory
    )

    let stats = await runCLI(
      ["stats", "summary", "--include-trend", "--trend-days", "7", "--now", "2026-12-17T09:10:00Z"],
      dataDirectory: dataDirectory
    )
    #expect(stats.exitCode == 0)
    let statsData = dataObject(stats.json)
    #expect(statsData["totalVocabulary"] as? Int == 1)
    #expect(statsData["todayReviews"] as? Int == 1)
    #expect((statsData["dailyTrend"] as? [[String: Any]])?.count == 7)

    let jsonExport = await runCLI(["export", "--format", "json"], dataDirectory: dataDirectory)
    #expect(jsonExport.exitCode == 0)
    let jsonData = dataObject(jsonExport.json)
    #expect(jsonData["entryCount"] as? Int == 1)
    let content = jsonData["content"] as? String ?? ""
    #expect(content.contains("\"vocabularies\""))
    #expect(content.contains("lucid"))

    let csvExport = await runCLI(["export", "--format", "csv"], dataDirectory: dataDirectory)
    #expect((dataObject(csvExport.json)["content"] as? String ?? "").contains("word,display_word"))

    let ankiExport = await runCLI(["export", "--format", "anki"], dataDirectory: dataDirectory)
    #expect((dataObject(ankiExport.json)["content"] as? String ?? "").contains("lucid"))

    let outputURL = root.appending(path: "export.md")
    let fileExport = await runCLI(["export", "--format", "markdown", "--output", outputURL.path], dataDirectory: dataDirectory)
    #expect(fileExport.exitCode == 0)
    #expect(dataObject(fileExport.json)["outputPath"] as? String == outputURL.path)
    #expect(FileManager.default.fileExists(atPath: outputURL.path))

    let overwriteBlocked = await runCLI(["export", "--format", "markdown", "--output", outputURL.path], dataDirectory: dataDirectory)
    #expect(overwriteBlocked.exitCode == 5)
    #expect(errorCode(overwriteBlocked.json) == "FILE_EXISTS")

    let overwriteForced = await runCLI(["export", "--format", "markdown", "--output", outputURL.path, "--force"], dataDirectory: dataDirectory)
    #expect(overwriteForced.exitCode == 0)

    let deleteOriginalsUnconfirmed = await runCLI(["vocab", "extract-phrases", "--delete-originals"], dataDirectory: dataDirectory)
    #expect(deleteOriginalsUnconfirmed.exitCode == 2)
    #expect(errorCode(deleteOriginalsUnconfirmed.json) == "CONFIRMATION_REQUIRED")

    let conflictingFlags = await runCLI(["vocab", "extract-phrases", "--delete-originals", "--keep-originals"], dataDirectory: dataDirectory)
    #expect(conflictingFlags.exitCode == 2)
    #expect(errorCode(conflictingFlags.json) == "INVALID_ARGUMENT")

    let defaultExtract = await runCLI(["vocab", "extract-phrases"], dataDirectory: dataDirectory)
    #expect(defaultExtract.exitCode == 0)

    let directoryExport = await runCLI(["export", "--format", "markdown", "--output", root.path], dataDirectory: dataDirectory)
    #expect(directoryExport.exitCode == 2)
    #expect(errorCode(directoryExport.json) == "INVALID_ARGUMENT")

    let dryRunOutputURL = root.appending(path: "dry-run-export.md")
    let dryRunExport = await runCLI(
      ["export", "--format", "markdown", "--output", dryRunOutputURL.path, "--dry-run"],
      dataDirectory: dataDirectory
    )
    #expect(dryRunExport.exitCode == 0)
    #expect(dataObject(dryRunExport.json)["dryRun"] as? Bool == true)
    #expect(!FileManager.default.fileExists(atPath: dryRunOutputURL.path))

    let backup = await runCLI(["backup", "create"], dataDirectory: dataDirectory)
    #expect(backup.exitCode == 0)
    let backupData = dataObject(backup.json)
    let backupPath = backupData["path"] as? String ?? ""
    #expect(FileManager.default.fileExists(atPath: backupPath))
    #expect((backupData["sizeBytes"] as? Int ?? 0) > 0)

    let list = await runCLI(["backup", "list"], dataDirectory: dataDirectory)
    #expect(list.exitCode == 0)
    #expect((dataObject(list.json)["backups"] as? [[String: Any]])?.count == 1)
  }

  @Test func batchExecutionSharesSessionAndReportsPerItemErrors() async throws {
    let dataDirectory = try makeTempDirectory()
    defer { try? FileManager.default.removeItem(at: dataDirectory) }
    _ = await runCLI(["init"], dataDirectory: dataDirectory)

    let ndjson = """
    {"command":"vocab.capture","args":["lucid","--context","A lucid explanation."]}
    {"command":"vocab.capture","positional":["ephemeral"],"options":{"context":"Ephemeral fame.","meaning":"short-lived"}}
    {"command":"vocab.list","options":{"fields":["word","meaning"]}}
    """
    let success = await runCLI(["batch"], dataDirectory: dataDirectory, input: Data(ndjson.utf8))
    #expect(success.exitCode == 0)
    let successData = dataObject(success.json)
    #expect(successData["requested"] as? Int == 3)
    #expect(successData["succeeded"] as? Int == 3)
    #expect(successData["failed"] as? Int == 0)
    let results = successData["results"] as? [[String: Any]] ?? []
    #expect(results.count == 3)
    let listResult = results[2]["data"] as? [String: Any] ?? [:]
    #expect(listResult["matched"] as? Int == 2)
    let firstRecord = (listResult["records"] as? [[String: Any]])?.first ?? [:]
    #expect(Set(firstRecord.keys) == ["word", "meaning"])

    let jsonArray = """
    [
      {"command":"vocab.get","args":["lucid","--no-captures","--no-review-logs"]},
      {"command":"vocab.delete","args":["lucid"]},
      {"command":"nope"}
    ]
    """
    let partial = await runCLI(["batch", "--format", "json"], dataDirectory: dataDirectory, input: Data(jsonArray.utf8))
    #expect(partial.exitCode == 2)
    #expect(partial.json["ok"] as? Bool == false)
    let partialData = dataObject(partial.json)
    #expect(partialData["succeeded"] as? Int == 1)
    #expect(partialData["failed"] as? Int == 2)
    let partialResults = partialData["results"] as? [[String: Any]] ?? []
    #expect(partialResults[1]["ok"] as? Bool == false)
    #expect((partialResults[1]["error"] as? [String: Any])?["code"] as? String == "CONFIRMATION_REQUIRED")
    #expect((partialResults[2]["error"] as? [String: Any])?["code"] as? String == "UNKNOWN_COMMAND")

    let dryRunInput = """
    {"command":"vocab.capture","args":["dryonly"]}
    {"command":"review.submit","args":["lucid","--rating","good"]}
    """
    let dryRun = await runCLI(["batch", "--dry-run"], dataDirectory: dataDirectory, input: Data(dryRunInput.utf8))
    #expect(dryRun.exitCode == 0)
    #expect(dataObject(dryRun.json)["dryRun"] as? Bool == true)
    let afterDry = await runCLI(["vocab", "list", "--search", "dryonly"], dataDirectory: dataDirectory)
    #expect(dataObject(afterDry.json)["matched"] as? Int == 0)
    let history = await runCLI(["review", "history"], dataDirectory: dataDirectory)
    #expect(dataObject(history.json)["total"] as? Int == 0)

    let itemDryRunInput = """
    [{"command":"review.submit","positional":["lucid"],"options":{"rating":"good","dryRun":true}}]
    """
    let itemDryRun = await runCLI(["batch"], dataDirectory: dataDirectory, input: Data(itemDryRunInput.utf8))
    #expect(itemDryRun.exitCode == 0)
    let itemDryRunData = dataObject(itemDryRun.json)
    let itemDryRunResult = (itemDryRunData["results"] as? [[String: Any]])?.first ?? [:]
    #expect((itemDryRunResult["data"] as? [String: Any])?["dryRun"] as? Bool == true)
    let historyAfterItemDryRun = await runCLI(["review", "history"], dataDirectory: dataDirectory)
    #expect(dataObject(historyAfterItemDryRun.json)["total"] as? Int == 0)

    let combinedDryRunInput = """
    {"command":"vocab.capture","args":["drycombined"]}
    """
    let combinedDryRun = await runCLI(["batch", "--dry-run"], dataDirectory: dataDirectory, input: Data(combinedDryRunInput.utf8))
    #expect(combinedDryRun.exitCode == 0)
    #expect(dataObject(combinedDryRun.json)["dryRun"] as? Bool == true)

    let batchDryExportURL = dataDirectory.appending(path: "batch-dry-export.md")
    let batchDryExportInput = """
    [{"command":"export","options":{"format":"markdown","output":"\(batchDryExportURL.path)"}}]
    """
    let batchDryExport = await runCLI(["batch", "--dry-run"], dataDirectory: dataDirectory, input: Data(batchDryExportInput.utf8))
    #expect(batchDryExport.exitCode == 0)
    let batchDryExportResult = ((dataObject(batchDryExport.json)["results"] as? [[String: Any]])?.first ?? [:])
    #expect((batchDryExportResult["data"] as? [String: Any])?["dryRun"] as? Bool == true)
    #expect(!FileManager.default.fileExists(atPath: batchDryExportURL.path))

    let empty = await runCLI(["batch"], dataDirectory: dataDirectory, input: Data("[]".utf8))
    #expect(empty.exitCode == 2)
    #expect(errorCode(empty.json) == "INVALID_ARGUMENT")
  }

  @Test func schemaValidationRejectsUnknownVersionsAndCorruptFiles() async throws {
    let dataDirectory = try makeTempDirectory()
    defer { try? FileManager.default.removeItem(at: dataDirectory) }
    _ = await runCLI(["init"], dataDirectory: dataDirectory)

    let lexiconURL = dataDirectory.appending(path: "Lexicon.sqlite")
    var db: OpaquePointer?
    try #require(sqlite3_open(lexiconURL.path, &db) == SQLITE_OK)
    try #require(sqlite3_exec(db, "PRAGMA user_version = 99;", nil, nil, nil) == SQLITE_OK)
    sqlite3_close(db)

    let doctor = await runCLI(["doctor"], dataDirectory: dataDirectory)
    #expect(doctor.exitCode == 0)
    let doctorData = dataObject(doctor.json)
    #expect(doctorData["lexiconValid"] as? Bool == false)
    #expect(doctorData["lexiconProblemCode"] as? String == "SCHEMA_INCOMPATIBLE")
    #expect(doctorData["valid"] as? Bool == false)

    let command = await runCLI(["vocab", "list"], dataDirectory: dataDirectory)
    #expect(command.exitCode == 4)
    #expect(errorCode(command.json) == "SCHEMA_INCOMPATIBLE")

    let corruptDirectory = try makeTempDirectory()
    defer { try? FileManager.default.removeItem(at: corruptDirectory) }
    _ = await runCLI(["init"], dataDirectory: corruptDirectory)
    try Data("not a sqlite database".utf8).write(to: corruptDirectory.appending(path: "Learning.sqlite"))
    let corruptDoctor = await runCLI(["doctor"], dataDirectory: corruptDirectory)
    let corruptData = dataObject(corruptDoctor.json)
    #expect(corruptData["learningValid"] as? Bool == false)
    #expect(corruptData["learningProblemCode"] as? String == "CORRUPT_DATABASE")
  }

  @Test func readOnlySessionsAndWriteLocksAreEnforced() async throws {
    let dataDirectory = try makeTempDirectory()
    defer { try? FileManager.default.removeItem(at: dataDirectory) }
    _ = await runCLI(["init"], dataDirectory: dataDirectory)

    let readOnly = try RiCDatabase(dataDirectory: dataDirectory, access: .readOnly, stores: .both)
    do {
      _ = try await readOnly.capture(RiCCaptureInput(word: "lucid"))
      Issue.record("Read-only session should not capture")
    } catch let error as RiCDataError {
      guard case .readOnlySession = error else {
        Issue.record("Unexpected error: \(error)")
        return
      }
    }

    let lockURL = dataDirectory.appending(path: ".ric-write.lock")
    let first = try RiCFileLock(url: lockURL, timeout: 0.2)
    do {
      _ = try RiCFileLock(url: lockURL, timeout: 0.15)
      Issue.record("Second lock should time out")
    } catch let error as RiCDataError {
      guard case .databaseLocked = error else {
        Issue.record("Unexpected lock error: \(error)")
        return
      }
    }
    _ = first
  }
}
