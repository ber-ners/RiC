import AppKit
import Defaults
import Foundation
import SwiftData
import SwiftUI
import Testing
@testable import Maccy

// 多个用例共享 Defaults 与 LearningRepository.shared 等进程级状态，
// 并行执行会让词书/优先级用例互相覆盖偏好设置并卡住等待中的 continuation。
@Suite("LexiContext Full MVP & Analytics Suite", .serialized)
struct LexiContextTests {
  @Test("Updater preserves a recoverable application across handoff failures",
        arguments: ["backup", "install", "launch", "timeout", "restore", "success"])
  @MainActor
  func updaterHandoff(scenario: String) throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("RiC test's " + UUID().uuidString)
    defer { try? fm.removeItem(at: root) }
    let app = root.appendingPathComponent("RiC.app")
    let stage = root.appendingPathComponent("stage")
    for name in ["RiC.app/old", "stage/new.app/new"] {
      try fm.createDirectory(at: root.appendingPathComponent(name), withIntermediateDirectories: true)
    }
    let stubs = """
    sleep() { :; }
    open() {
      if [ "$#" -gt 2 ]; then
        [ "$scenario" != launch ] || return 1
        [ "$scenario" != success ] || touch "$stage/ready"
      fi
      return 0
    }
    mv() {
      case "$scenario:$1" in
        backup:*/RiC.app|install:*/new.app|restore:*/new.app|restore:*/previous.app) return 1 ;;
      esac
      /bin/mv "$@"
    }
    """
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/bin/sh")
    process.environment = ["scenario": scenario, "PATH": "/bin:/usr/bin"]
    process.arguments = ["-c", stubs + "\n" + AppUpdateInstaller.replacementScript,
                         "test", "99999999", app.path, stage.path, root.appendingPathComponent("work").path, "token"]
    try process.run()
    process.waitUntilExit()
    #expect(process.terminationStatus == (scenario == "success" ? 0 : 1))
    let backup = stage.appendingPathComponent("previous.app/old")
    #expect(fm.fileExists(atPath: backup.path) == ["timeout", "restore"].contains(scenario))
    if scenario != "restore" {
      let expected = ["timeout", "success"].contains(scenario) ? "new" : "old"
      #expect(fm.fileExists(atPath: app.appendingPathComponent(expected).path))
    }
  }

  @Test("剪贴板恢复保留多项目和大于 8 MiB 的数据")
  @MainActor
  func pasteboardSnapshotRestoresAllTypes() throws {
    let pasteboard = NSPasteboard.withUniqueName()
    defer { pasteboard.releaseGlobally() }
    let imageType = NSPasteboard.PasteboardType("test.large-image")
    let image = Data(repeating: 0xA5, count: 8 * 1024 * 1024 + 1)
    let first = NSPasteboardItem()
    let second = NSPasteboardItem()
    try #require(first.setString("original", forType: .string))
    try #require(first.setData(image, forType: imageType))
    try #require(second.setString("second item", forType: .string))
    try #require(pasteboard.writeObjects([first, second]))
    let snapshot = try #require(PasteboardSnapshot.capture(from: pasteboard))

    pasteboard.clearContents()
    try #require(pasteboard.setString("temporary selection", forType: .string))
    try #require(snapshot.restore(to: pasteboard, ifUnchangedSince: pasteboard.changeCount))
    let restored = try #require(pasteboard.pasteboardItems)
    try #require(restored.count == 2)
    #expect(restored[0].string(forType: .string) == "original")
    #expect(restored[0].data(forType: imageType) == image)
    #expect(restored[1].string(forType: .string) == "second item")
  }

  @Test("快照超限或复制期间剪贴板更新时保留剪贴板")
  @MainActor
  func pasteboardSnapshotAvoidsOverwritingExistingData() throws {
    let pasteboard = NSPasteboard.withUniqueName()
    defer { pasteboard.releaseGlobally() }
    let marker = NSPasteboard.PasteboardType("test.marker")
    let original = NSPasteboardItem()
    try #require(original.setData(Data([1, 2]), forType: marker))
    try #require(original.setData(Data([3, 4]), forType: .string))
    try #require(pasteboard.writeObjects([original]))
    let initialChangeCount = pasteboard.changeCount
    #expect(PasteboardSnapshot.capture(from: pasteboard, maximumBytes: 3) == nil)
    #expect(pasteboard.changeCount == initialChangeCount)
    #expect(pasteboard.data(forType: marker) == Data([1, 2]))
    let snapshot = try #require(PasteboardSnapshot.capture(from: pasteboard))

    pasteboard.clearContents()
    try #require(pasteboard.setString("temporary selection", forType: .string))
    let copiedChangeCount = pasteboard.changeCount
    pasteboard.clearContents()
    try #require(pasteboard.setString("new copy", forType: .string))
    #expect(!snapshot.restore(to: pasteboard, ifUnchangedSince: copiedChangeCount))
    #expect(pasteboard.string(forType: .string) == "new copy")
  }

  private func makeTempFile(name: String, content: String) throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("LexiContextXcodeTests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let url = dir.appendingPathComponent(name)
    try content.write(to: url, atomically: true, encoding: .utf8)
    return url
  }

  @Test("ECDICT CSV 流式导入与词形还原匹配")
  func ecdictImportAndLemmaMatch() async throws {
    let store = try LexiconStore(inMemory: true)
    let importer = LexiconImporter(store: store, batchSize: 2, chunkSize: 64)
    let sourceId = UUID()

    let csv = """
    word,phonetic,definition,translation,pos,collins,oxford,tag,bnc,frq,exchange
    ephemeral,ɪˈfemərəl,"lasting for a very short time","adj. 短暂的，转瞬即逝的",a,2,0,gre toefl,12000,15000,
    run,rʌn,"move fast","v. 跑；运行",v,5,1,zk gk cet4,300,280,p:ran/d:ran/i:running/3:runs
    study,ˈstʌdi,"learn","v. 学习；研究",v,5,1,zk gk cet4,400,350,p:studied/d:studied/i:studying/3:studies
    """
    let url = try makeTempFile(name: "ecdict.csv", content: csv)
    let headerInfo = try LexiconImporter.inspectHeaders(at: url)
    #expect(headerInfo.isECDICT)

    let summary = try await importer.importFile(at: url, sourceId: sourceId)
    #expect(summary.detectedFormat == .ecdictCSV)
    #expect(summary.importedCount == 3)

    let matcher = LexiconMatcher(store: store)
    let sources = [LexiconSourceDescriptor(id: sourceId, name: "ECDICT", priority: 0, isEnabled: true)]

    let exact = try await matcher.match(surfaceForm: "Ephemeral", sources: sources)
    #expect(exact?.entry.normalizedWord == "ephemeral")

    let irregular = try await matcher.match(
      surfaceForm: "ran",
      contextSentence: "She ran across the quiet street before dawn.",
      sources: sources
    )
    #expect(irregular?.entry.normalizedWord == "run")

    let inflected = try await matcher.match(surfaceForm: "studies", sources: sources)
    #expect(inflected?.entry.normalizedWord == "study")
  }

  @Test("捕获过滤管线、Accessibility 窗口偏移原句提取与 60 秒去重")
  func captureFilterWindowOffsetAndDeduplication() async {
    let pipeline = CaptureFilterPipeline()

    func raw(_ text: String) -> RawCaptureEvent {
      RawCaptureEvent(rawText: text, contextStatus: .wordOnly, captureMode: .passiveClipboard, sourceAppBundleId: "com.apple.Safari")
    }

    #expect(pipeline.process(raw("https://example.com")) == .skipped(.urlOrEmailOrPath))
    #expect(pipeline.process(raw("open /Users/example/Library/Developer/Xcode/DerivedData/Maccy-abc/Build/Products/Debug/Maccy.app")) == .skipped(.urlOrEmailOrPath))
    #expect(pipeline.process(raw("open Maccy.app")) == .skipped(.codeToken))
    #expect(pipeline.process(raw("camelCaseVar")) == .skipped(.codeToken))
    #expect(pipeline.process(raw("snake_case_id")) == .skipped(.codeToken))
    #expect(pipeline.process(raw("中文内容")) == .skipped(.nonEnglish))

    if case .accepted(let candidate) = pipeline.process(raw("“ubiquitous.”")) {
      #expect(candidate.normalizedWord == "ubiquitous")
    } else {
      Issue.record("Expected quoted ubiquitous to pass filter pipeline")
    }
    #expect(pipeline.process(raw("学习 English")) == .skipped(.nonEnglish))
    #expect(pipeline.process(raw("hello 🚀")) == .skipped(.nonEnglish))

    if case .accepted(let candidate) = pipeline.process(raw("well-known")) {
      #expect(candidate.normalizedWord == "well-known")
    } else {
      Issue.record("Expected well-known to pass filter pipeline")
    }

    if case .accepted(let techSentence) = pipeline.process(raw("technology stack, architecture, system API, and build/release process.")) {
      #expect(techSentence.textKind == .sentence)
    } else {
      Issue.record("Expected sentence with build/release to pass filter pipeline")
    }

    if case .accepted(let slashPhrase) = pipeline.process(raw("build/release process.")) {
      #expect(slashPhrase.textKind == .phrase)
    } else {
      Issue.record("Expected phrase with build/release to pass filter pipeline")
    }

    #expect(pipeline.process(raw("src/index.ts")) == .skipped(.urlOrEmailOrPath))
    #expect(pipeline.process(raw("let x = 1;")) == .skipped(.codeToken))
    if case .accepted(let semi) = pipeline.process(raw("The architecture is modular; however, the release process remains manual.")) {
      #expect(semi.textKind == .sentence)
    } else {
      Issue.record("Expected sentence with semicolon to pass filter pipeline")
    }

    // P1-4: 验证大文档参数化窗口偏移定位
    let window = "First ephemeral note. Second sentence has the truly ephemeral blossom in spring! Trailing."
    let offset = 15_000
    let secondPos = (window as NSString).range(of: "truly ephemeral").location + 6
    let extracted = CaptureFilterPipeline.extractSentence(
      inWindow: window,
      windowOffset: offset,
      globalSelectionRange: NSRange(location: offset + secondPos, length: 9),
      selectedTextFallback: "ephemeral"
    )
    #expect(extracted == "Second sentence has the truly ephemeral blossom in spring!")
    let unrelatedWindow = "Private unrelated sentence. Alpha lives here."
    let staleRange = NSRange(location: 0, length: 7)
    #expect(CaptureFilterPipeline.extractSentence(
      inWindow: unrelatedWindow,
      windowOffset: 0,
      globalSelectionRange: staleRange,
      selectedTextFallback: "Alpha"
    ) == "Alpha lives here.")
    #expect(CaptureFilterPipeline.extractSentence(
      inWindow: unrelatedWindow,
      windowOffset: 0,
      globalSelectionRange: staleRange,
      selectedTextFallback: "Alpha",
      allowTextSearch: false
    ) == nil)
    #expect(CaptureFilterPipeline.extractSentence(
      inWindow: "The party moved inside.",
      windowOffset: 0,
      globalSelectionRange: NSRange(location: 0, length: 0),
      selectedTextFallback: "art"
    ) == nil)

    let dedup = CaptureDeduplicator(windowSeconds: 60)
    let t0 = Date(timeIntervalSince1970: 1_700_000_000)
    let first = await dedup.shouldDeduplicate(appBundleId: "com.apple.Safari", normalizedWord: "ephemeral", contextSentence: extracted, at: t0)
    let second = await dedup.shouldDeduplicate(appBundleId: "com.apple.Safari", normalizedWord: "ephemeral", contextSentence: extracted, at: t0.addingTimeInterval(20))
    let later = await dedup.shouldDeduplicate(appBundleId: "com.apple.Safari", normalizedWord: "ephemeral", contextSentence: extracted, at: t0.addingTimeInterval(65))
    #expect(!first)
    #expect(second)
    #expect(!later)
  }

  @Test("FSRS 调度与原句 Cloze 挖空")
  func fsrsAndCloze() {
    let scheduler = FSRSScheduler()
    let t0 = Date(timeIntervalSince1970: 1_700_000_000)
    let card = FSRSCardState(state: .new, dueAt: t0)

    let good = scheduler.schedule(card: card, rating: .good, at: t0)
    let easy = scheduler.schedule(card: card, rating: .easy, at: t0)
    #expect(good.card.state == .review)
    #expect(easy.card.scheduledDays > good.card.scheduledDays)

    let nextGood = scheduler.schedule(card: good.card, rating: .good, at: good.card.dueAt)
    #expect(nextGood.card.stability > good.card.stability)

    let lapsed = scheduler.schedule(card: nextGood.card, rating: .again, at: nextGood.card.dueAt)
    #expect(lapsed.card.state == .relearning)
    #expect(lapsed.card.lapses == 1)

    let cloze = ClozeGenerator.makeCloze(
      sentence: "The beauty of cherry blossoms is notoriously ephemeral in spring.",
      surfaceForm: "ephemeral",
      headword: "ephemeral"
    )
    #expect(cloze.target == "ephemeral")
    #expect(ClozeGenerator.evaluateTyping(input: "ephemeral", expectedTarget: "ephemeral", headword: "ephemeral") == .exactMatch)
  }

  @Test("整句例句使用普通文字，保留上下文中的目标词和短语高亮")
  @MainActor
  func sentenceHighlightRequiresSurroundingContext() {
    let fullSentence = "This is not only justified but also serves as a crucial incentive to explore what is currently unknown"
    let quotedSentence = "“\(fullSentence).”"
    let highlightedSentence = HighlightedSentenceText(
      sentence: quotedSentence, targetWord: fullSentence, surfaceForm: fullSentence
    ).attributedSentence
    #expect(String(highlightedSentence.characters) == quotedSentence)
    #expect(highlightedSentence.runs.allSatisfy { $0.foregroundColor == nil && $0.backgroundColor == nil })

    let wordExample = HighlightedSentenceText(
      sentence: "She cultivated a lifelong love of reading.", targetWord: "cultivate", surfaceForm: "cultivated"
    ).attributedSentence
    let phraseExample = HighlightedSentenceText(
      sentence: "The crew did not cut corners during repairs.", targetWord: "cut corners"
    ).attributedSentence
    for (example, expected) in [(wordExample, "cultivated"), (phraseExample, "cut corners")] {
      let highlighted = example.runs.filter { $0.foregroundColor != nil && $0.backgroundColor != nil }
      #expect(highlighted.map { String(example[$0.range].characters) } == [expected])
    }
  }

  @Test("学习统计中心：热力图、连续打卡、时长封顶、14 天预测与空状态零 NaN")
  func analyticsHeatmapStreaksAndForecast() {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(secondsFromGMT: 0)!
    let now = cal.date(from: DateComponents(year: 2026, month: 1, day: 15, hour: 12))!
    let dayOffset: (Int) -> Date = { offset in
      cal.date(byAdding: .day, value: offset, to: cal.startOfDay(for: now))!.addingTimeInterval(3600 * 9)
    }

    let empty = LearningAnalyticsEngine.compute(
      vocabularies: [],
      captures: [],
      reviewLogs: [],
      trendDays: 30,
      heatmapSpan: .halfYear,
      heatmapMetric: .totalActivity,
      now: now,
      calendar: cal
    )
    #expect(empty.heatmapWeeks.count == 26)
    #expect(!empty.matchRate.isNaN)
    #expect(!empty.masteryRate.isNaN)
    #expect(!empty.memoryHealth.retentionRate30d.isNaN)

    let vocabs = [
      VocabularyAnalyticsRecord(createdAt: dayOffset(-12), updatedAt: dayOffset(-10), dueAt: dayOffset(-2), fsrsState: .review, stability: 10, matchStatus: .matched, lexiconTags: ["IELTS"]),
      VocabularyAnalyticsRecord(createdAt: dayOffset(-1), updatedAt: dayOffset(-1), dueAt: dayOffset(0), fsrsState: .new, stability: 0, matchStatus: .unmatched, lexiconTags: [])
    ]
    let captures = [
      CaptureAnalyticsRecord(capturedAt: dayOffset(-1), contextStatus: .fullSentence, sourceAppName: "Safari"),
      CaptureAnalyticsRecord(capturedAt: dayOffset(-2), contextStatus: .wordOnly, sourceAppName: "VS Code")
    ]
    let logs = [
      ReviewLogAnalyticsRecord(reviewedAt: dayOffset(-1), rating: .good, durationMs: 500_000), // capped at 120_000
      ReviewLogAnalyticsRecord(reviewedAt: dayOffset(-2), rating: .easy, durationMs: 5_000),
      ReviewLogAnalyticsRecord(reviewedAt: dayOffset(-10), rating: .good, durationMs: 4_000),
      ReviewLogAnalyticsRecord(reviewedAt: dayOffset(-11), rating: .good, durationMs: 4_000),
      ReviewLogAnalyticsRecord(reviewedAt: dayOffset(-12), rating: .good, durationMs: 4_000)
    ]

    let snap = LearningAnalyticsEngine.compute(
      vocabularies: vocabs,
      captures: captures,
      reviewLogs: logs,
      trendDays: 30,
      heatmapSpan: .fullYear,
      heatmapMetric: .studyMinutes,
      now: now,
      calendar: cal
    )
    #expect(snap.heatmapWeeks.count == 52)
    #expect(!snap.streakAndFocus.isActiveToday)
    #expect(snap.streakAndFocus.currentStreakDays == 2)
    #expect(snap.streakAndFocus.longestStreakDays == 3)
    #expect(snap.upcomingDue.overdueCount == 1)
    #expect(snap.sourceAndTagInsights.fullSentenceCaptureRate == 0.5)

    let yesterdayStart = cal.startOfDay(for: dayOffset(-1))
    let yDay = snap.heatmapDays.first { cal.isDate($0.date, inSameDayAs: yesterdayStart) }
    #expect(yDay?.studyDurationSeconds == 120)

    let yTrend = snap.dailyTrend.first { cal.isDate($0.date, inSameDayAs: yesterdayStart) }
    #expect(yTrend?.studyDurationSeconds == 120)
    #expect(yTrend?.studyMinutes == 2.0)
    #expect(yTrend?.newWordsCount == 1)
    #expect(yTrend?.reviewsCount == 1)
  }

  @Test("来源应用洞察：按 bundleId 合并统计、优先保留非空 bundleId 与唯一 ID")
  @MainActor
  func sourceAppBundleIdAggregationAndCache() {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(secondsFromGMT: 0)!
    let now = cal.date(from: DateComponents(year: 2026, month: 2, day: 10, hour: 12))!

    let captures = [
      // 同一 bundleId 下不同名称应合并，取高频名称
      CaptureAnalyticsRecord(capturedAt: now, contextStatus: .fullSentence, sourceAppName: "Google Chrome", sourceAppBundleId: "com.google.Chrome"),
      CaptureAnalyticsRecord(capturedAt: now, contextStatus: .fullSentence, sourceAppName: "Google Chrome", sourceAppBundleId: "com.google.Chrome"),
      CaptureAnalyticsRecord(capturedAt: now, contextStatus: .fullSentence, sourceAppName: "Chrome", sourceAppBundleId: "com.google.Chrome"),
      // 同名历史记录缺少 bundleId 与新记录带 bundleId 应合并并优先保留非空 bundleId
      CaptureAnalyticsRecord(capturedAt: now, contextStatus: .fullSentence, sourceAppName: "Safari", sourceAppBundleId: nil),
      CaptureAnalyticsRecord(capturedAt: now, contextStatus: .fullSentence, sourceAppName: "Safari", sourceAppBundleId: "com.apple.Safari"),
      // 手动添加与未知应用应保留 nil bundleId
      CaptureAnalyticsRecord(capturedAt: now, contextStatus: .manualAdded, sourceAppName: "手动添加"),
      CaptureAnalyticsRecord(capturedAt: now, contextStatus: .wordOnly, sourceAppName: nil)
    ]

    let snap = LearningAnalyticsEngine.compute(
      vocabularies: [],
      captures: captures,
      reviewLogs: [],
      now: now,
      calendar: cal
    )

    let apps = snap.sourceAndTagInsights.topSourceApps
    #expect(apps.count == 4)

    #expect(apps[0].name == "Google Chrome")
    #expect(apps[0].count == 3)
    #expect(apps[0].bundleId == "com.google.Chrome")
    #expect(apps[0].id == "com.google.Chrome")

    #expect(apps[1].name == "Safari")
    #expect(apps[1].count == 2)
    #expect(apps[1].bundleId == "com.apple.Safari")
    #expect(apps[1].id == "com.apple.Safari")

    let manual = apps.first { $0.name == "手动添加" }
    #expect(manual?.count == 1)
    #expect(manual?.bundleId == nil)
    #expect(manual?.id == "手动添加")

    // “未知应用”由 NSLocalizedString("Unknown App") 生成，英文环境下文案不同；
    // 这里按“无 bundleId 且非手动添加”定位，避免测试依赖运行器语言。
    let unknown = apps.first { $0.bundleId == nil && $0.name != "手动添加" }
    #expect(unknown?.count == 1)
    #expect(unknown?.bundleId == nil)
    #expect(unknown?.id == unknown?.name)

    // 验证 ApplicationImageCache 通用 bundleIdentifier 缓存接口
    let cachedA = ApplicationImageCache.shared.getImage(bundleIdentifier: "com.apple.Safari")
    let cachedB = ApplicationImageCache.shared.getImage(bundleIdentifier: "com.apple.Safari")
    #expect(cachedA === cachedB)

    let emptyImg = ApplicationImageCache.shared.getImage(bundleIdentifier: nil)
    let blankImg = ApplicationImageCache.shared.getImage(bundleIdentifier: "   ")
    #expect(emptyImg === blankImg)
    #expect(emptyImg.isFallback)
  }

  @Test("应用图标缓存并发复用同一实例并按像素估算成本")
  @MainActor
  func applicationImageCacheIsThreadSafeAndCostAware() async {
    let cache = ApplicationImageCache()
    let ids = await withTaskGroup(of: ObjectIdentifier.self) { group in
      for _ in 0..<32 {
        group.addTask {
          ObjectIdentifier(cache.getImage(bundleIdentifier: "com.example.icon-cache"))
        }
      }
      var collected: [ObjectIdentifier] = []
      for await id in group { collected.append(id) }
      return collected
    }
    #expect(ids.count == 32)
    #expect(Set(ids).count == 1)

    let unloaded = ApplicationImage(bundleIdentifier: nil)
    #expect(unloaded.estimatedCacheCost == 1)
    let loaded = ApplicationImage(
      bundleIdentifier: nil,
      image: NSImage(size: NSSize(width: 64, height: 64))
    )
    #expect(loaded.estimatedCacheCost >= 64 * 64 * 4)

    let blank = cache.getImage(bundleIdentifier: "   ")
    #expect(blank.isFallback)
    #expect(blank === cache.getImage(bundleIdentifier: nil))
  }

  @Test("备份名校验与大小统计不需要枚举整库")
  @MainActor
  func backupNameValidationAndBundleSize() throws {
    #expect(Storage.isValidBackupFileName("Learning.sqlite.manual-20260101"))
    #expect(Storage.isValidBackupFileName("Learning.sqlite.corrupted-x"))
    #expect(Storage.isValidBackupFileName("Learning.sqlite.pre-restore-x"))
    #expect(!Storage.isValidBackupFileName("Learning.sqlite"))
    #expect(!Storage.isValidBackupFileName("../Learning.sqlite.manual-x"))
    #expect(!Storage.isValidBackupFileName("Learning.sqlite.manual-x/wal"))
    #expect(!Storage.isValidBackupFileName(""))

    let directory = FileManager.default.temporaryDirectory
      .appending(path: "LexiContext-BackupSizeTest-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }

    let backup = directory.appending(path: "Learning.sqlite.manual-size")
    try Data(repeating: 0x41, count: 100).write(to: backup)
    try Data(repeating: 0x42, count: 40).write(to: URL(fileURLWithPath: backup.path + "-wal"))
    try Data(repeating: 0x43, count: 16).write(to: URL(fileURLWithPath: backup.path + "-shm"))

    let listed = Storage.listBackups(in: directory)
    #expect(listed.count == 1)
    #expect(listed.first?.kind == .manual)
    #expect(listed.first?.sizeBytes == 156)
  }

  @Test("不存在的备份名不会替换学习库")
  @MainActor
  func restoreSkipsMissingBackupFile() throws {
    let fm = FileManager.default
    let directory = fm.temporaryDirectory
      .appending(path: "LexiContext-MissingBackupTest-\(UUID().uuidString)", directoryHint: .isDirectory)
    try fm.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: directory) }

    let marker = directory.appending(path: Storage.pendingRestoreMarkerFileName)
    try "Learning.sqlite.manual-missing".write(to: marker, atomically: true, encoding: .utf8)
    let learningURL = directory.appending(path: "Learning.sqlite")

    #expect(Storage.applyPendingRestoreIfNeeded(in: directory, learningURL: learningURL) != nil)
    #expect(fm.fileExists(atPath: marker.path))
    #expect(!fm.fileExists(atPath: learningURL.path))
  }

  @Test("重匹配词元合并去重与每日复习上限扣除")
  @MainActor
  func rematchMergeDeduplicationAndDailyQuota() {
    let repo = LearningRepository.shared
    let beforeCaptures = (try? Storage.shared.context.fetch(FetchDescriptor<Capture>()))?.count ?? 0
    let target = repo.vocabularyRepository.addManualVocabulary(word: "study_merge_test", contextSentence: "Sentence A.", customNote: "Note A")
    let duplicate = repo.vocabularyRepository.addManualVocabulary(word: "studied_merge_test", contextSentence: "Sentence B.", customNote: "Note B")
    let dupSentence = repo.vocabularyRepository.addManualVocabulary(word: "studying_merge_test", contextSentence: "Sentence A.", customNote: "Note A")

    repo.vocabularyRepository.mergeVocabulary(source: duplicate, into: target)
    repo.vocabularyRepository.mergeVocabulary(source: dupSentence, into: target)
    #expect(target.encounterCount == 3)
    #expect(target.captures.count == 2)
    #expect(target.customNote?.contains("Note A") == true)
    #expect(target.customNote?.contains("Note B") == true)
    #expect(repo.vocabularyRepository.findVocabulary(byKey: "studied_merge_test") == nil)
    #expect(repo.vocabularyRepository.findVocabulary(byKey: "studying_merge_test") == nil)

    // 确认重复原句在合并时被同步删除，不会留下 vocabulary == nil 的孤儿 Capture
    let allCapturesAfterMerge = (try? Storage.shared.context.fetch(FetchDescriptor<Capture>())) ?? []
    #expect(allCapturesAfterMerge.count == beforeCaptures + 2)
    #expect(allCapturesAfterMerge.allSatisfy { $0.vocabulary != nil })

    repo.vocabularyRepository.deleteVocabulary(target)
  }

  @Test("词形合并保留最近复习状态与去重后的原句关联")
  @MainActor
  func mergePreservesReviewState() throws {
    let repo = LearningRepository.shared
    let sentence = "This is the context for a merge."
    let target = repo.vocabularyRepository.addManualVocabulary(word: "merge_review_lemma", contextSentence: sentence)
    let learned = repo.vocabularyRepository.addManualVocabulary(word: "merge_review_inflection", contextSentence: sentence)
    let older = repo.vocabularyRepository.addManualVocabulary(word: "merge_review_older")
    defer { repo.vocabularyRepository.deleteVocabulary(target) }

    let recentReview = Date(timeIntervalSince1970: 1_750_000_000)
    repo.markAsMastered(learned, at: recentReview)
    repo.markAsMastered(older, at: recentReview.addingTimeInterval(-86_400))
    let expectedDueDate = learned.dueAt

    repo.vocabularyRepository.mergeVocabulary(source: learned, into: target)
    repo.vocabularyRepository.mergeVocabulary(source: older, into: target)
    repo.saveContext()

    #expect(target.isMastered)
    #expect(target.resolvedFSRSState == .review)
    #expect(target.reps == 1)
    #expect(target.lastReviewAt == recentReview)
    #expect(target.dueAt == expectedDueDate)
    #expect(target.reviewLogs.count == 2)
    #expect(target.captures.filter { $0.contextSentence == sentence }.count == 1)
    let latestLog = try #require(target.reviewLogs.first { $0.reviewedAt == recentReview })
    #expect(latestLog.contextCaptureId == target.primaryCapture?.id)
  }

  @Test("词库数据库打不开时保留原文件，学习库继续持久化")
  @MainActor
  func storagePreservesDatabaseOnOpenFailure() async throws {
    let fileManager = FileManager.default
    let directory = fileManager.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? fileManager.removeItem(at: directory) }

    let lexiconURL = directory.appending(path: "Lexicon.sqlite")
    let originalContents = Data(repeating: 0x41, count: 4_096)
    try originalContents.write(to: lexiconURL)

    let storage = Storage(directory: directory)
    #expect(storage.databaseRecoveryWarning != nil)
    #expect(try Data(contentsOf: lexiconURL) == originalContents)
    let temporaryLexiconURL = await storage.lexiconStore.databaseURL
    #expect(temporaryLexiconURL.path.hasSuffix(":memory:"))
    let temporaryWord = Vocabulary(word: "temporary_word")
    storage.context.insert(temporaryWord)
    try storage.context.save()

    try fileManager.removeItem(at: lexiconURL)
    let reopened = Storage(directory: directory)
    #expect(reopened.databaseRecoveryWarning == nil)
    #expect(try reopened.context.fetchCount(FetchDescriptor<Vocabulary>()) == 1)
  }

  @Test("只恢复经过验证的学习库备份")
  @MainActor
  func validatesBackupsBeforeReplacingLearningDatabase() throws {
    let fm = FileManager.default
    let directory = fm.temporaryDirectory.appending(path: UUID().uuidString)
    let fixture = directory.appending(path: "Fixture")
    try fm.createDirectory(at: fixture, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: directory) }

    func seed(_ folder: URL, word: String) throws {
      let storage = Storage(directory: folder)
      storage.context.insert(Vocabulary(word: word))
      try storage.context.save()
    }
    func words() throws -> [String] {
      let storage = Storage(directory: directory)
      return try storage.context.fetch(FetchDescriptor<Vocabulary>()).map(\.word)
    }

    try seed(directory, word: "current")
    try seed(fixture, word: "restored")
    let current = directory.appending(path: "Learning.sqlite")
    let badName = "Learning.sqlite.corrupted-invalid"
    let marker = directory.appending(path: Storage.pendingRestoreMarkerFileName)
    try Data("not a database".utf8).write(to: directory.appending(path: badName))
    try badName.write(to: marker, atomically: true, encoding: .utf8)

    #expect(Storage.applyPendingRestoreIfNeeded(in: directory, learningURL: current) != nil)
    #expect(fm.fileExists(atPath: marker.path))
    #expect(try words() == ["current"])

    let backupName = "Learning.sqlite.pre-restore-valid"
    for suffix in ["", "-wal", "-shm"] {
      let source = fixture.appending(path: "Learning.sqlite" + suffix)
      if fm.fileExists(atPath: source.path) {
        try fm.copyItem(at: source, to: directory.appending(path: backupName + suffix))
      }
    }
    try backupName.write(to: marker, atomically: true, encoding: .utf8)
    #expect(Storage.applyPendingRestoreIfNeeded(in: directory, learningURL: current) == nil)
    #expect(!fm.fileExists(atPath: marker.path))
    #expect(try words() == ["restored"])
    #expect(Storage.listBackups(in: directory).contains {
      $0.fileName.hasPrefix("Learning.sqlite.pre-restore-") && $0.fileName != backupName
    })
  }

  @Test("保存失败时回滚收录和评分")
  @MainActor
  func failedCaptureAndReviewLeaveSavedStateIntact() throws {
    let schema = Schema(versionedSchema: LearningSchemaV1.self)
    let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
    let container = try ModelContainer(for: schema, configurations: [config])
    let context = container.mainContext
    let original = Vocabulary(word: "original")
    context.insert(original)
    try context.save()
    let repository = LearningRepository(
      context: context, lexiconStore: try LexiconStore(inMemory: true), allowsLearningWrites: { false }
    )
    let event = RawCaptureEvent(rawText: "temporary", contextSentence: nil,
                                contextStatus: .wordOnly, captureMode: .manualInput)
    guard case .accepted(let candidate) = CaptureFilterPipeline().process(event) else {
      Issue.record("Expected a valid capture candidate")
      return
    }
    #expect(repository.vocabularyRepository.recordCapturedCandidate(candidate, matchResult: nil) == .skipped(.persistenceFailed))
    let existingEvent = RawCaptureEvent(rawText: "original", contextSentence: "This is the original text.",
                                        contextStatus: .fullSentence, captureMode: .manualInput)
    if case .accepted(let existingCandidate) = CaptureFilterPipeline().process(existingEvent) {
      #expect(repository.vocabularyRepository.recordCapturedCandidate(existingCandidate, matchResult: nil) == .skipped(.persistenceFailed))
      #expect(original.encounterCount == 1)
      #expect(original.captures.isEmpty)
    } else {
      Issue.record("Expected a valid capture for the existing word")
    }
    #expect(!repository.submitReview(
      vocabulary: original, rating: .good, reviewMode: .contextRecall, contextCaptureId: nil, durationMs: 4000
    ))
    #expect(original.reps == 0)
    #expect(original.reviewLogs.isEmpty)
    #expect(repository.dataVersion == 0)
    #expect(repository.persistenceError != nil)
    #expect(try context.fetchCount(FetchDescriptor<Vocabulary>()) == 1)
  }

  @Test("后台统计读取学习库，并刷新已提交的版本")
  @MainActor
  func backgroundStatisticsReadsCommittedRecords() async throws {
    let schema = Schema(versionedSchema: LearningSchemaV1.self)
    let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
    let container = try ModelContainer(for: schema, configurations: [config])
    let context = container.mainContext
    let now = Date.now
    let today = Calendar.current.startOfDay(for: now)
    let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: today)!
    let old = Vocabulary(word: "old", createdAt: yesterday, dueAt: yesterday)
    context.insert(old)
    context.insert(Capture(surfaceForm: "old", rawText: "old", capturedAt: yesterday, vocabulary: old))
    context.insert(Capture(surfaceForm: "old", rawText: "old", sourceAppName: "Reader", capturedAt: now, vocabulary: old))
    try context.save()
    let service = StatisticsService(context: context)
    let cache = try await service.computeAnalytics(
      dataVersion: 1, sessions: [], liveFocusIntervals: [], trendDays: 5,
      heatmapSpan: .halfYear, heatmapMetric: .totalActivity, now: now
    )
    #expect(cache.todayCaptures == 1)
    #expect(service.menuCounts(now: now).captures == 1)
    let insights = try await service.computeSourceAndTagInsights(for: now, calendar: .current)
    #expect(insights.topSourceApps.map(\.name) == ["Reader"])

    context.insert(Vocabulary(word: "new", createdAt: now, dueAt: now))
    try context.save()
    let updated = try await service.computeAnalytics(
      dataVersion: 2, sessions: [], liveFocusIntervals: [], trendDays: 5,
      heatmapSpan: .halfYear, heatmapMetric: .totalActivity, now: now
    )
    #expect(updated.totalVocabulary == 2)
    #expect(service.menuCounts(now: now).due == 2)
  }

  @Test("学习时长迁移写入失败后保留原文件，重试不重复导入")
  @MainActor
  func legacyStudySessionsCanRetryAfterSaveFailure() throws {
    let fileManager = FileManager.default
    let directory = fileManager.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? fileManager.removeItem(at: directory) }

    let schema = Schema([StudySession.self])
    let readOnlyStoreURL = directory.appending(path: "ReadOnly.sqlite")
    let writableConfig = ModelConfiguration(schema: schema, url: readOnlyStoreURL)
    _ = try ModelContainer(for: schema, configurations: [writableConfig])
    let readOnlyConfig = ModelConfiguration(schema: schema, url: readOnlyStoreURL, allowsSave: false)
    let readOnlyContainer = try ModelContainer(for: schema, configurations: [readOnlyConfig])
    let start = Date(timeIntervalSince1970: 1_750_000_000)
    let record = StudySessionAnalyticsRecord(date: start, durationSeconds: 60, kind: "manual")
    let legacyURL = directory.appending(path: "study_sessions.json")
    let data = try JSONEncoder().encode([record, record])
    try data.write(to: legacyURL)

    #expect(throws: (any Error).self) {
      try StudyTimeTracker.migrateLegacyStudySessions(at: legacyURL, into: readOnlyContainer)
    }
    #expect(try Data(contentsOf: legacyURL) == data)

    let storage = Storage(directory: directory)
    try StudyTimeTracker.migrateLegacyStudySessions(at: legacyURL, into: storage.container)
    let backupURL = directory.appending(path: "study_sessions.migrated.json")
    #expect(try Data(contentsOf: backupURL) == data)
    #expect(!fileManager.fileExists(atPath: legacyURL.path))

    try data.write(to: legacyURL)
    try StudyTimeTracker.migrateLegacyStudySessions(at: legacyURL, into: storage.container)
    #expect(!fileManager.fileExists(atPath: legacyURL.path))
    let sessions = try storage.context.fetch(FetchDescriptor<StudySession>())
    #expect(sessions.map(\.id) == [record.id])
    #expect(sessions.first?.durationSeconds == 60)
  }

  @Test("内置六级与雅思词库打包、按需启用与匹配校验")
  @MainActor
  func builtinCET6AndIELTSLexicons() async throws {
    let repo = LearningRepository.shared
    let preAdded = repo.vocabularyRepository.addManualVocabulary(word: "abandon", contextSentence: "Never abandon your curiosity.")

    for info in BuiltinLexiconCatalog.all {
      let url = BuiltinLexiconCatalog.bundleURL(for: info)
      #expect(url != nil, "Built-in lexicon \(info.resourceName) should exist in app bundle")
    }
    #expect(Bundle.main.url(forResource: "ECDICT-LICENSE", withExtension: "txt") != nil)
    #expect(Bundle.main.url(forResource: "THIRD_PARTY_NOTICES", withExtension: "txt") != nil)

    let cet6Res = try await repo.enableBuiltinLexicon(BuiltinLexiconCatalog.cet6)
    #expect(cet6Res.importedCount == BuiltinLexiconCatalog.cet6.approximateWordCount)

    let ieltsRes = try await repo.enableBuiltinLexicon(BuiltinLexiconCatalog.ielts)
    #expect(ieltsRes.importedCount == BuiltinLexiconCatalog.ielts.approximateWordCount)

    // 验证已有未匹配词已被自动补全
    #expect(preAdded.resolvedMatchStatus != .unmatched)
    #expect(preAdded.meaning?.isEmpty == false)

    let matcher = LexiconMatcher(store: Storage.shared.lexiconStore)
    let sources = repo.lexiconSourceRepository.enabledLexiconDescriptors()
    let cet6Lookup = try await matcher.match(surfaceForm: "abandon", sources: sources.filter { $0.id == BuiltinLexiconCatalog.cet6.id })
    #expect(cet6Lookup?.entry.meaning?.isEmpty == false)
    let ieltsLookup = try await matcher.match(surfaceForm: "abolish", sources: sources.filter { $0.id == BuiltinLexiconCatalog.ielts.id })
    #expect(ieltsLookup?.entry.meaning?.isEmpty == false)

    let existing = try #require(repo.lexiconSourceRepository.installedBuiltinLexiconSource(BuiltinLexiconCatalog.cet6))
    let priority = existing.priority
    existing.resolvedFormat = .customCSV
    let refreshed = try await repo.enableBuiltinLexicon(BuiltinLexiconCatalog.cet6)
    #expect(refreshed.importedCount == BuiltinLexiconCatalog.cet6.approximateWordCount)
    #expect(repo.lexiconSourceRepository.installedBuiltinLexiconSource(BuiltinLexiconCatalog.cet6) === existing)
    #expect(existing.resolvedFormat == .ecdictCSV)
    #expect(existing.priority == priority)
    #expect(repo.vocabularyRepository.findVocabulary(byKey: preAdded.word)?.id == preAdded.id)

    // 清理测试状态
    try await repo.removeBuiltinLexicon(BuiltinLexiconCatalog.cet6)
    try await repo.removeBuiltinLexicon(BuiltinLexiconCatalog.ielts)
    repo.vocabularyRepository.deleteVocabulary(preAdded)
  }

  @Test("一键标记已掌握：写入 ReviewLog 并更新 FSRS 稳定度与到期日")
  @MainActor
  func markAsMasteredUpdatesFSRSStateAndLogs() {
    let repo = LearningRepository.shared
    let vocab = repo.vocabularyRepository.addManualVocabulary(
      word: "mastery_unit_test",
      contextSentence: "This is a mastery_unit_test sentence."
    )
    #expect(!vocab.isMastered)
    #expect(vocab.resolvedFSRSState == .new)
    #expect(vocab.reviewLogs.isEmpty)

    let now = Date(timeIntervalSince1970: 1_750_000_000)
    repo.markAsMastered(vocab, at: now)

    #expect(vocab.resolvedFSRSState == .review)
    #expect(vocab.stability >= 30.0)
    #expect(vocab.isMastered)
    #expect(vocab.scheduledDays == 30)
    #expect(vocab.reps == 1)
    #expect(vocab.dueAt >= now.addingTimeInterval(29 * 86_400))
    #expect(vocab.reviewLogs.count == 1)
    #expect(vocab.reviewLogs.first?.stabilityAfter == vocab.stability)

    repo.vocabularyRepository.deleteVocabulary(vocab)
  }

  @Test("删除单条原句：删除主例句时自动回退至最新含原句捕获")
  @MainActor
  func deleteCaptureFallsBackPrimarySentence() {
    let repo = LearningRepository.shared
    let vocab = repo.vocabularyRepository.addManualVocabulary(
      word: "capture_delete_test",
      contextSentence: "First sentence for capture_delete_test."
    )
    let firstCapture = vocab.captures.first!
    repo.vocabularyRepository.addContextSentence("Second sentence for capture_delete_test.", to: vocab)

    #expect(vocab.captures.count == 2)
    guard let secondCapture = vocab.primaryCapture else {
      Issue.record("Expected primary capture to be set")
      repo.vocabularyRepository.deleteVocabulary(vocab)
      return
    }
    #expect(secondCapture.id != firstCapture.id)
    #expect(secondCapture.contextSentence == "Second sentence for capture_delete_test.")

    // 删除当前主例句，自动回退到上一条带原句的捕获
    repo.vocabularyRepository.deleteCapture(secondCapture, from: vocab)
    #expect(vocab.captures.count == 1)
    #expect(vocab.primaryCaptureId == firstCapture.id)
    #expect(vocab.primaryCapture?.contextSentence == "First sentence for capture_delete_test.")

    // 删除最后一条捕获后，primaryCaptureId 置空
    repo.vocabularyRepository.deleteCapture(firstCapture, from: vocab)
    #expect(vocab.captures.isEmpty)
    #expect(vocab.primaryCaptureId == nil)

    repo.vocabularyRepository.deleteVocabulary(vocab)
  }

  @Test("自动学习时长追踪后端：跨零点切片与手动补录落库")
  @MainActor
  func automaticStudyTimeBackendPersistenceAndDeduplication() {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(secondsFromGMT: 0)!

    // 验证纯核心跨零点切分与状态机
    let start = cal.date(from: DateComponents(year: 2026, month: 6, day: 1, hour: 23, minute: 55, second: 0))!
    let end = cal.date(from: DateComponents(year: 2026, month: 6, day: 2, hour: 0, minute: 5, second: 0))!
    let slices = StudyTimeEngine.splitByCalendarDay(start: start, end: end, calendar: cal)
    #expect(slices.count == 2)
    #expect(slices[0].durationSeconds == 300)
    #expect(slices[1].durationSeconds == 300)

    let tracker = StudyTimeTracker.shared
    let t0 = Date.now.addingTimeInterval(-600)
    tracker.logManualSession(minutes: 10, on: t0)
    let manualSlices = tracker.recentSessions(limit: 5).filter { $0.kind == StudySessionKind.manual.rawValue }
    #expect(!manualSlices.isEmpty)
    #expect(manualSlices.allSatisfy { $0.kind == StudySessionKind.manual.rawValue })
    for slice in manualSlices where abs(slice.date.timeIntervalSince(t0)) < 1_200 {
      tracker.deleteSession(id: slice.id)
    }
  }

  @Test("短语提取单词与昨日锚点词书懒实例化升级")
  @MainActor
  func phraseWordExtractionAndWordbookLazyMaterialization() {
    let extracted = CaptureFilterPipeline.extractUniqueEnglishWords(
      from: "Free Spaced Repetition Scheduler (FSRS)"
    )
    #expect(extracted == ["Free", "Spaced", "Repetition", "Scheduler", "FSRS"])

    let repo = LearningRepository.shared
    let added = repo.vocabularyRepository.addManualVocabulary(
      word: "repetition_extract_test",
      surfaceForm: "Repetition",
      contextSentence: "Free Spaced Repetition Scheduler",
      sourceAppName: "Google Chrome",
      sourceAppBundleId: "com.google.Chrome"
    )
    #expect(added.primaryCapture?.sourceAppName == "Google Chrome")
    #expect(added.primaryCapture?.sourceAppBundleId == "com.google.Chrome")
    #expect(added.primaryCapture?.contextSentence == "Free Spaced Repetition Scheduler")
    repo.vocabularyRepository.deleteVocabulary(added)

    // 验证词书懒实例化后，后续剪贴板捕获真实原句时自动升级 primaryCaptureId
    let planEntry = LexiconEntry(
      sourceId: UUID(),
      word: "ephemeral_plan_test",
      normalizedWord: "ephemeral_plan_test",
      meaning: "短暂的",
      example: "Dictionary example sentence."
    )
    let planned = PlannedWordbookItem(
      entry: planEntry,
      sourceName: "IELTS",
      reason: .sequentialFill
    )
    let materialized = repo.wordbookService.materializeWordbookItem(planned)
    #expect(materialized.primaryCapture?.resolvedCaptureMode == .lexiconPlan)

    let realCandidate = FilteredCaptureCandidate(
      surfaceForm: "ephemeral_plan_test",
      normalizedWord: "ephemeral_plan_test",
      lemma: "ephemeral_plan_test",
      inferredPartOfSpeech: "adj.",
      textKind: .word,
      contextSentence: "Real clipboard sentence for ephemeral_plan_test.",
      contextStatus: .fullSentence,
      captureMode: .hotkeyAX,
      sourceAppBundleId: "com.apple.Safari",
      sourceAppName: "Safari"
    )
    _ = repo.vocabularyRepository.recordCapturedCandidate(realCandidate, matchResult: nil)
    #expect(materialized.primaryCapture?.resolvedCaptureMode == .hotkeyAX)
    #expect(materialized.primaryCapture?.contextSentence == "Real clipboard sentence for ephemeral_plan_test.")

    repo.vocabularyRepository.deleteVocabulary(materialized)
  }

  @Test("短语与长句捕获策略：默认保留完整句子不自动拆词，开启自动拆词开关后按需提取实词")
  @MainActor
  func autoExtractContentWordsFromPhraseOrSentence() async {
    let pipeline = CaptureFilterPipeline()
    let rawEvent = RawCaptureEvent(
      rawText: "compatibility layers or complex configurations.",
      contextStatus: .wordOnly,
      captureMode: .passiveClipboard,
      sourceAppBundleId: "com.google.Chrome",
      sourceAppName: "Google Chrome"
    )

    guard case .accepted(let candidate) = pipeline.process(rawEvent) else {
      Issue.record("Expected phrase/sentence to be accepted by CaptureFilterPipeline")
      return
    }
    #expect(candidate.textKind == .sentence)
    #expect(candidate.contextSentence == "compatibility layers or complex configurations.")

    let extracted = CaptureFilterPipeline.extractVocabularyCandidates(from: candidate, filterCodeTokens: true)
    let surfaces = extracted.map { $0.surfaceForm.lowercased() }
    #expect(surfaces == ["compatibility", "layers", "complex", "configurations"])
    #expect(!surfaces.contains("or"))
    #expect(extracted.allSatisfy { $0.contextSentence == "compatibility layers or complex configurations." })
    #expect(extracted.allSatisfy { $0.contextStatus == .fullSentence })
    #expect(extracted.allSatisfy { $0.textKind == .word })

    let repo = LearningRepository.shared
    let originalAutoExtract = Defaults[.autoExtractWordsFromPhrases]
    defer { Defaults[.autoExtractWordsFromPhrases] = originalAutoExtract }

    // 1. 默认行为（autoExtractWordsFromPhrases == false）：保留完整句子，不自动拆出多余单词
    Defaults[.autoExtractWordsFromPhrases] = false
    let keepSentenceOutcome = await CaptureCoordinator.shared.processRawEvent(rawEvent)
    switch keepSentenceOutcome {
    case .created, .appendedContext:
      break
    default:
      Issue.record("Expected CaptureCoordinator to keep whole sentence by default, got \(keepSentenceOutcome)")
    }

    let keptSentenceVocab = repo.vocabularyRepository.findVocabulary(byKey: "compatibility layers or complex configurations")
    #expect(keptSentenceVocab != nil, "Expected whole sentence to be preserved when auto-extract is off")
    #expect(keptSentenceVocab?.primaryCapture?.contextSentence == "compatibility layers or complex configurations.")
    #expect(repo.vocabularyRepository.findVocabulary(byKey: "compatibility") == nil)
    #expect(repo.vocabularyRepository.findVocabulary(byKey: "configurations") == nil)
    if let keptSentenceVocab {
      repo.vocabularyRepository.deleteVocabulary(keptSentenceVocab)
    }

    // 2. 开启自动拆词开关后：按需拆出实词并挂接原句语境
    Defaults[.autoExtractWordsFromPhrases] = true
    let autoSplitEvent = RawCaptureEvent(
      rawText: "modular layers or dynamic configurations.",
      contextStatus: .wordOnly,
      captureMode: .passiveClipboard,
      sourceAppBundleId: "com.apple.Safari",
      sourceAppName: "Safari"
    )
    let outcome = await CaptureCoordinator.shared.processRawEvent(autoSplitEvent)
    switch outcome {
    case .created, .appendedContext:
      break
    default:
      Issue.record("Expected CaptureCoordinator to create or append extracted words when enabled, got \(outcome)")
    }

    #expect(repo.vocabularyRepository.findVocabulary(byKey: "modular layers or dynamic configurations") == nil)
    for (primaryKey, fallbackKey) in [
      ("modular", "modular"),
      ("layer", "layers"),
      ("dynamic", "dynamic"),
      ("configuration", "configurations")
    ] {
      let vocab = repo.vocabularyRepository.findVocabulary(byKey: primaryKey) ?? repo.vocabularyRepository.findVocabulary(byKey: fallbackKey)
      #expect(vocab != nil, "Expected extracted word '\(primaryKey)' to be recorded")
      #expect(vocab?.captures.contains { $0.contextSentence == "modular layers or dynamic configurations." } == true)
      if let vocab {
        repo.vocabularyRepository.deleteVocabulary(vocab)
      }
    }
  }

  @Test("批量整理已有未匹配短语：一键拆词、挂接原句并清理原短语")
  @MainActor
  func batchExtractUnmatchedPhrasesAndMatchLexicon() async {
    let repo = LearningRepository.shared

    let phraseA = repo.vocabularyRepository.addManualVocabulary(
      word: "persistent storage",
      surfaceForm: "persistent storage",
      contextSentence: "persistent storage",
      sourceAppName: "Google Chrome",
      sourceAppBundleId: "com.google.Chrome"
    )
    let phraseB = repo.vocabularyRepository.addManualVocabulary(
      word: "graphics rendering",
      surfaceForm: "graphics rendering",
      contextSentence: "graphics rendering",
      sourceAppName: "Google Chrome",
      sourceAppBundleId: "com.google.Chrome"
    )
    let singleUnmatched = repo.vocabularyRepository.addManualVocabulary(
      word: "unmatchedsinglewordxyz",
      surfaceForm: "unmatchedsinglewordxyz",
      contextSentence: "A single unmatched word should not be touched."
    )

    let detected = repo.vocabularyRepository.fetchUnmatchedMultiWordVocabularies(from: [phraseA, phraseB, singleUnmatched])
    #expect(detected.count == 2)
    #expect(!detected.contains { $0.id == singleUnmatched.id })

    let result = await repo.batchExtractUnmatchedPhrases(vocabularies: detected, deleteOriginals: true)
    #expect(result.processedPhraseCount == 2)
    #expect(result.deletedOriginalCount == 2)
    #expect(result.extractedWordCount >= 4)

    #expect(repo.vocabularyRepository.findVocabulary(byKey: "persistent storage") == nil)
    #expect(repo.vocabularyRepository.findVocabulary(byKey: "graphics rendering") == nil)
    #expect(repo.vocabularyRepository.findVocabulary(byKey: "unmatchedsinglewordxyz") != nil)

    for (primary, fallback, expectedSentence) in [
      ("persistent", "persistent", "persistent storage"),
      ("storage", "storage", "persistent storage"),
      ("graphic", "graphics", "graphics rendering"),
      ("render", "rendering", "graphics rendering")
    ] {
      let vocab = repo.vocabularyRepository.findVocabulary(byKey: primary) ?? repo.vocabularyRepository.findVocabulary(byKey: fallback)
      #expect(vocab != nil, "Expected batch-extracted word '\(primary)'/'\(fallback)' to exist")
      #expect(vocab?.captures.contains { $0.contextSentence == expectedSentence } == true)
      if let vocab {
        repo.vocabularyRepository.deleteVocabulary(vocab)
      }
    }

    repo.vocabularyRepository.deleteVocabulary(singleUnmatched)
  }

  // MARK: - Phase 2: SwiftData Versioned Schema & Safe Recovery Tests

  @Test
  @MainActor
  func versionedSchemaOpensLegacySQLiteWithoutDataLoss() throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appending(path: "LexiContext-SchemaV1Test-\(UUID().uuidString)", directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: tempDir) }
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

    let learningURL = tempDir.appending(path: "Learning.sqlite")

    // 1. 使用未版本化的旧 Schema（模拟升级前已存在的线上数据库）写入 Vocabulary / Capture / ReviewLog
    do {
      let legacySchema = Schema([
        Vocabulary.self,
        Capture.self,
        ReviewLog.self,
        LexiconSource.self,
        StudySession.self
      ])
      let legacyConfig = ModelConfiguration(schema: legacySchema, url: learningURL)
      let legacyContainer = try ModelContainer(for: legacySchema, configurations: [legacyConfig])
      let ctx = legacyContainer.mainContext

      let vocab = Vocabulary(word: "resilience", displayWord: "Resilience", meaning: "n. 韧性；恢复力")
      let capture = Capture(
        surfaceForm: "resilience",
        rawText: "resilience",
        contextSentence: "Her resilience inspired the entire team.",
        contextStatus: .fullSentence,
        vocabulary: vocab
      )
      let log = ReviewLog(
        rating: .good,
        reviewMode: .contextRecall,
        contextCaptureId: capture.id,
        stabilityBefore: 0,
        stabilityAfter: 3.12,
        difficultyBefore: 0,
        difficultyAfter: 5.2,
        scheduledDays: 3,
        durationMs: 2400,
        vocabulary: vocab
      )
      ctx.insert(vocab)
      ctx.insert(capture)
      ctx.insert(log)
      try ctx.save()
    }

    // 2. 用新的 LearningSchemaV1 + LearningMigrationPlan 无损打开同一个 Learning.sqlite
    let storage = Storage(directory: tempDir, inMemory: false)
    #expect(storage.databaseRecoveryWarning == nil)
    #expect(storage.isUsingInMemoryFallback == false)

    let fetchedVocabs = try storage.context.fetch(FetchDescriptor<Vocabulary>())
    let fetchedCaptures = try storage.context.fetch(FetchDescriptor<Capture>())
    let fetchedLogs = try storage.context.fetch(FetchDescriptor<ReviewLog>())

    #expect(fetchedVocabs.count == 1)
    #expect(fetchedVocabs.first?.word == "resilience")
    #expect(fetchedCaptures.count == 1)
    #expect(fetchedCaptures.first?.contextSentence == "Her resilience inspired the entire team.")
    #expect(fetchedLogs.count == 1)
    #expect(fetchedLogs.first?.scheduledDays == 3)
  }

  @Test
  @MainActor
  func migrationIncompatibilityPreservesOriginalSQLiteUntouched() throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appending(path: "LexiContext-MigrationGuardTest-\(UUID().uuidString)", directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: tempDir) }
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

    let learningURL = tempDir.appending(path: "Learning.sqlite")
    // 先创建一个正常的 v1 数据库并记录原文件内容
    do {
      let initial = Storage(directory: tempDir, inMemory: false)
      let vocab = Vocabulary(word: "immutable", displayWord: "immutable", meaning: "adj. 不可变的")
      initial.context.insert(vocab)
      try initial.context.save()
    }
    let originalBytes = try Data(contentsOf: learningURL)

    // 验证错误分类器把迁移/Schema 不兼容错误识别为 .migrationOrSchemaIncompatible
    let migrationErr = NSError(
      domain: NSCocoaErrorDomain,
      code: 134110,
      userInfo: [NSLocalizedDescriptionKey: "Lightweight migration failed due to incompatible schema."]
    )
    #expect(Storage.classifyDatabaseOpenError(migrationErr, databaseURL: learningURL) == .migrationOrSchemaIncompatible)

    // 原文件路径和字节内容必须丝毫未动
    #expect(FileManager.default.fileExists(atPath: learningURL.path))
    let afterBytes = try Data(contentsOf: learningURL)
    #expect(afterBytes == originalBytes)
  }

  @Test
  @MainActor
  func corruptedBackupCopiesOriginalAndRetainsLatestThree() throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appending(path: "LexiContext-CorruptedBackupTest-\(UUID().uuidString)", directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: tempDir) }
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

    let learningURL = tempDir.appending(path: "Learning.sqlite")
    let junkPayload = Data("NOT_A_VALID_SQLITE_HEADER_1234567890".utf8)
    try junkPayload.write(to: learningURL)

    #expect(Storage.isSQLiteFileCorrupted(at: learningURL) == true)

    for _ in 0..<5 {
      let backup = Storage.copyCorruptedSQLiteBundle(at: learningURL, keepLatest: 3)
      #expect(backup != nil)
      // 复制语义：原文件仍存在
      #expect(FileManager.default.fileExists(atPath: learningURL.path))
      Thread.sleep(forTimeInterval: 0.015)
    }

    let backups = Storage.listBackups(in: tempDir)
    #expect(backups.count == 3)
  }

  // MARK: - Phase 3: Keychain APIKeyStoring & Migration Tests

  @Test
  @MainActor
  func apiKeyStoreMigratesLegacyObfuscatedFileAndDeletesItAfterConfirmation() throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appending(path: "LexiContext-APIKeyMigrationTest-\(UUID().uuidString)", directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: tempDir) }
    let legacyFileURL = tempDir.appending(path: ".deepseek_api_key")
    let testService = "com.lexicontext.app.test"

    try DeepSeekAPIKeyStore.writeLegacyObfuscatedKey("sk-legacy-migrated-12345", to: legacyFileURL, service: testService)
    #expect(FileManager.default.fileExists(atPath: legacyFileURL.path))

    let memoryStore = InMemoryAPIKeyStore()
    var legacyDefaults = "sk-old-defaults"
    let manager = DeepSeekAPIKeyStore(
      store: memoryStore,
      legacyEncryptedFileURL: legacyFileURL,
      legacyService: testService,
      legacyUserDefaultsReader: { legacyDefaults },
      legacyUserDefaultsClearer: { legacyDefaults = "" }
    )

    #expect(manager.apiKey == "sk-legacy-migrated-12345")
    #expect(manager.hasConfiguredKey == true)
    #expect(memoryStore.readKey() == "sk-legacy-migrated-12345")
    #expect(!FileManager.default.fileExists(atPath: legacyFileURL.path))
    #expect(legacyDefaults.isEmpty)

    // 更新与清空走 store 注入协议
    manager.apiKey = "sk-updated-67890"
    #expect(memoryStore.readKey() == "sk-updated-67890")
    manager.apiKey = ""
    #expect(memoryStore.readKey() == nil)
    #expect(manager.hasConfiguredKey == false)
  }


  // MARK: - Phase 4: Domain Service Unit Tests (In-Memory ModelContainer)

  @Test
  @MainActor
  func reviewServiceQueuesAndSubmitsReviewsWithInMemoryContainer() throws {
    let schema = Schema(versionedSchema: LearningSchemaV1.self)
    let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
    let container = try ModelContainer(for: schema, configurations: [config])
    let context = container.mainContext

    var creditedMs = 0
    let service = ReviewService(
      context: context,
      save: {
        do {
          try context.save()
          return true
        } catch {
          return false
        }
      },
      onReviewDurationCredited: { creditedMs += $0 }
    )

    let now = Date(timeIntervalSince1970: 1_750_000_000)
    let vocab = Vocabulary(
      word: "serendipity",
      displayWord: "serendipity",
      meaning: "n. 机缘巧合",
      dueAt: now.addingTimeInterval(-60)
    )
    context.insert(vocab)
    try context.save()

    #expect(service.fetchDueVocabularyCount(now: now) == 1)
    let queue = service.fetchDueReviewQueue(dailyNewLimit: 10, dailyReviewLimit: 50, now: now)
    #expect(queue.count == 1)
    #expect(queue.first?.word == "serendipity")

    service.submitReview(
      vocabulary: vocab,
      rating: .good,
      reviewMode: .contextRecall,
      contextCaptureId: nil,
      durationMs: 3200,
      at: now
    )
    #expect(vocab.reps == 1)
    #expect(vocab.resolvedFSRSState == .review)
    #expect(vocab.reviewLogs.count == 1)
    #expect(creditedMs == 3200)
    #expect(service.dailyReviewUsage(now: now).firstReviews == 1)
    #expect(service.dailyReviewUsage(now: now).repeatReviews == 0)

    context.insert(Vocabulary(word: "resilient", displayWord: "resilient", dueAt: now))
    try context.save()
    #expect(service.fetchDueReviewQueue(dailyNewLimit: 1, dailyReviewLimit: 50, now: now).isEmpty)
    #expect(service.fetchDueReviewQueue(dailyNewLimit: 2, dailyReviewLimit: 50, now: now).map(\.word) == ["resilient"])

    service.markAsMastered(vocab, at: now)
    #expect(vocab.isMastered == true)
    #expect(vocab.stability >= 30.0)
    #expect(vocab.scheduledDays == 30)
  }

  @Test("复习快照跟随评分、额度和到期时间刷新")
  @MainActor
  func dailyReviewPlanRefreshesUsageAndAvailability() throws {
    let schema = Schema(versionedSchema: LearningSchemaV1.self)
    let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
    let container = try ModelContainer(for: schema, configurations: [config])
    let context = container.mainContext
    let service = ReviewService(context: context, save: { (try? context.save()) != nil }, onReviewDurationCredited: { _ in })
    let start = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: 1_800_000_000))
    let now = start.addingTimeInterval(3_600)
    let later = now.addingTimeInterval(120)
    let midnight = try #require(Calendar.current.dateInterval(of: .day, for: now)?.end)
    let addedEarlier = Vocabulary(word: "anchor", displayWord: "anchor", dueAt: start.addingTimeInterval(-10))
    let addedToday = Vocabulary(word: "bridge", displayWord: "bridge", dueAt: start)
    let repeatLater = Vocabulary(word: "trace", displayWord: "trace", fsrsState: .review, stability: 3, dueAt: later)
    for vocabulary in [addedEarlier, addedToday, repeatLater] { context.insert(vocabulary) }
    try context.save()

    let initial = service.dailyReviewPlan(dailyNewLimit: 1, dailyReviewLimit: 1, now: now)
    #expect(initial.cards.map(\.word) == ["anchor"])
    #expect(initial.deferredCount == 1)
    #expect(initial.nextRefreshAt == later)
    #expect(initial.usage.firstReviews == 0)
    #expect(service.markAsMastered(addedEarlier, at: now))

    let capped = service.dailyReviewPlan(dailyNewLimit: 1, dailyReviewLimit: 1, now: now)
    #expect(capped.usage.firstReviews == 1)
    #expect(capped.cards.isEmpty)
    #expect(capped.deferredCount == 1)
    let increased = service.dailyReviewPlan(dailyNewLimit: 2, dailyReviewLimit: 1, now: now)
    #expect(increased.cards.map(\.word) == ["bridge"])
    #expect(increased.deferredCount == 0)
    #expect(increased.pendingCards(visitedIDs: [addedEarlier.id], retries: [addedEarlier]).map(\.word) == ["bridge", "anchor"])

    let due = service.dailyReviewPlan(dailyNewLimit: 2, dailyReviewLimit: 1, now: later)
    #expect(due.cards.map(\.word) == ["trace", "bridge"])
    #expect(due.pendingCards(visitedIDs: [addedEarlier.id], retries: [addedEarlier]).map(\.word) == ["trace", "bridge"])
    #expect(due.pendingCards(visitedIDs: [repeatLater.id], retries: [repeatLater]).map(\.word) == ["trace", "bridge"])
    #expect(due.nextRefreshAt == midnight)
    #expect(service.markAsMastered(repeatLater, at: later))
    let completed = service.dailyReviewPlan(dailyNewLimit: 2, dailyReviewLimit: 1, now: later)
    #expect(completed.usage.repeatReviews == 1)
    #expect(completed.remainingRepeatQuota == 0)

    let nextDay = service.dailyReviewPlan(dailyNewLimit: 1, dailyReviewLimit: 1, now: midnight)
    #expect(nextDay.usage == DailyReviewUsage(firstReviews: 0, repeatReviews: 0))
    #expect(nextDay.cards.map(\.word) == ["bridge"])
  }

  @Test("撤销评分恢复 FSRS 状态、更新时间与复习日志")
  @MainActor
  func undoReviewRestoresPreviousFSRSStateAndRemovesLog() throws {
    let schema = Schema(versionedSchema: LearningSchemaV1.self)
    let container = try ModelContainer(
      for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)]
    )
    let context = container.mainContext
    var creditedMs = 0
    let service = ReviewService(
      context: context,
      save: { (try? context.save()) != nil },
      onReviewDurationCredited: { creditedMs += $0 }
    )

    let now = Date(timeIntervalSince1970: 1_760_000_000)
    let previousUpdatedAt = now.addingTimeInterval(-3_600)
    let originalDueAt = now.addingTimeInterval(-120)
    let vocab = Vocabulary(
      word: "undo_restore",
      displayWord: "undo_restore",
      meaning: "撤销恢复",
      updatedAt: previousUpdatedAt,
      dueAt: originalDueAt
    )
    context.insert(vocab)
    try context.save()

    let snapshot = try #require(service.submitReviewRecordingUndo(
      vocabulary: vocab,
      rating: .good,
      reviewMode: .contextRecall,
      contextCaptureId: nil,
      durationMs: 2_500,
      at: now
    ))
    #expect(vocab.resolvedFSRSState == .review)
    #expect(vocab.reps == 1)
    #expect(vocab.stability > 0)
    #expect(vocab.reviewLogs.count == 1)
    #expect(creditedMs == 2_500)
    #expect(service.dailyReviewUsage(now: now).firstReviews == 1)

    #expect(service.undoReview(snapshot))
    #expect(vocab.resolvedFSRSState == .new)
    #expect(vocab.reps == 0)
    #expect(vocab.lapses == 0)
    #expect(vocab.stability == 0)
    #expect(vocab.difficulty == 0)
    #expect(vocab.scheduledDays == 0)
    #expect(vocab.lastReviewAt == nil)
    #expect(abs(vocab.dueAt.timeIntervalSince(originalDueAt)) < 0.001)
    #expect(abs(vocab.updatedAt.timeIntervalSince(previousUpdatedAt)) < 0.001)
    #expect(vocab.reviewLogs.isEmpty)
    #expect(try context.fetchCount(FetchDescriptor<ReviewLog>()) == 0)
    #expect(service.dailyReviewUsage(now: now).firstReviews == 0)
    // 同一快照不可重复撤销，避免重复删除或重复恢复。
    #expect(!service.undoReview(snapshot))
  }

  @Test("连续评分按 LIFO 顺序连续撤销")
  @MainActor
  func undoReviewSupportsConsecutiveRatingsInLIFOOrder() throws {
    let schema = Schema(versionedSchema: LearningSchemaV1.self)
    let container = try ModelContainer(
      for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)]
    )
    let context = container.mainContext
    let service = ReviewService(context: context, save: { (try? context.save()) != nil })
    let now = Date(timeIntervalSince1970: 1_760_000_000)
    let vocab = Vocabulary(word: "undo_lifo", displayWord: "undo_lifo", dueAt: now.addingTimeInterval(-60))
    context.insert(vocab)
    try context.save()

    let first = try #require(service.submitReviewRecordingUndo(
      vocabulary: vocab, rating: .again, reviewMode: .contextRecall,
      contextCaptureId: nil, durationMs: 800, at: now
    ))
    let stateAfterFirst = FSRSCardState(
      state: vocab.resolvedFSRSState,
      stability: vocab.stability,
      difficulty: vocab.difficulty,
      elapsedDays: vocab.elapsedDays,
      scheduledDays: vocab.scheduledDays,
      reps: vocab.reps,
      lapses: vocab.lapses,
      lastReviewAt: vocab.lastReviewAt,
      dueAt: vocab.dueAt
    )
    let second = try #require(service.submitReviewRecordingUndo(
      vocabulary: vocab, rating: .good, reviewMode: .contextRecall,
      contextCaptureId: nil, durationMs: 1_200, at: now.addingTimeInterval(60)
    ))
    #expect(vocab.reps == 2)
    #expect(vocab.reviewLogs.count == 2)

    #expect(service.undoReview(second))
    #expect(vocab.reps == 1)
    #expect(vocab.reviewLogs.count == 1)
    #expect(vocab.resolvedFSRSState == stateAfterFirst.state)
    #expect(vocab.stability == stateAfterFirst.stability)
    #expect(vocab.difficulty == stateAfterFirst.difficulty)
    #expect(vocab.lapses == stateAfterFirst.lapses)
    #expect(abs(vocab.dueAt.timeIntervalSince(stateAfterFirst.dueAt)) < 0.001)

    #expect(service.undoReview(first))
    #expect(vocab.resolvedFSRSState == .new)
    #expect(vocab.reps == 0)
    #expect(vocab.lapses == 0)
    #expect(vocab.reviewLogs.isEmpty)
    #expect(try context.fetchCount(FetchDescriptor<ReviewLog>()) == 0)
  }

  @Test("撤销评分遇到缺失词条或日志时安全失败")
  @MainActor
  func undoReviewRejectsMissingTargets() throws {
    let schema = Schema(versionedSchema: LearningSchemaV1.self)
    let container = try ModelContainer(
      for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)]
    )
    let context = container.mainContext
    let service = ReviewService(context: context, save: { (try? context.save()) != nil })
    let now = Date(timeIntervalSince1970: 1_760_000_000)
    let vocab = Vocabulary(word: "undo_missing", displayWord: "undo_missing", dueAt: now.addingTimeInterval(-60))
    context.insert(vocab)
    try context.save()

    let missingVocabulary = ReviewUndoSnapshot(
      vocabularyID: UUID(),
      logID: UUID(),
      previousState: FSRSCardState(),
      previousUpdatedAt: now,
      rating: .good,
      durationMs: 0
    )
    #expect(!service.undoReview(missingVocabulary))

    let snapshot = try #require(service.submitReviewRecordingUndo(
      vocabulary: vocab, rating: .good, reviewMode: .contextRecall,
      contextCaptureId: nil, durationMs: 1_000, at: now
    ))
    let logs = vocab.reviewLogs
    vocab.reviewLogs.removeAll()
    for log in logs { context.delete(log) }
    try context.save()

    #expect(!service.undoReview(snapshot))
    #expect(vocab.reps == 1)
    #expect(vocab.resolvedFSRSState == .review)
  }

  @Test("撤销一键掌握恢复掌握前的 FSRS 状态")
  @MainActor
  func undoMarkAsMasteredRestoresPreviousState() throws {
    let schema = Schema(versionedSchema: LearningSchemaV1.self)
    let container = try ModelContainer(
      for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)]
    )
    let context = container.mainContext
    let service = ReviewService(context: context, save: { (try? context.save()) != nil })
    let now = Date(timeIntervalSince1970: 1_760_000_000)
    let vocab = Vocabulary(
      word: "undo_mastered",
      displayWord: "undo_mastered",
      fsrsState: .review,
      stability: 5,
      difficulty: 4.2,
      scheduledDays: 3,
      reps: 2,
      lastReviewAt: now.addingTimeInterval(-86_400),
      dueAt: now.addingTimeInterval(-30)
    )
    context.insert(vocab)
    try context.save()

    let snapshot = try #require(service.markAsMasteredRecordingUndo(vocab, at: now))
    #expect(vocab.isMastered)
    #expect(vocab.stability >= 30)
    #expect(vocab.scheduledDays == 30)
    #expect(vocab.reps == 3)
    #expect(vocab.reviewLogs.count == 1)

    #expect(service.undoReview(snapshot))
    #expect(!vocab.isMastered)
    #expect(vocab.resolvedFSRSState == .review)
    #expect(vocab.stability == 5)
    #expect(vocab.difficulty == 4.2)
    #expect(vocab.scheduledDays == 3)
    #expect(vocab.reps == 2)
    #expect(abs(vocab.dueAt.timeIntervalSince(now.addingTimeInterval(-30))) < 0.001)
    #expect(vocab.reviewLogs.isEmpty)
  }

  @Test("撤销评分保存失败时保留评分后的状态与日志")
  @MainActor
  func undoReviewSaveFailureKeepsCommittedState() throws {
    let schema = Schema(versionedSchema: LearningSchemaV1.self)
    let container = try ModelContainer(
      for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)]
    )
    let context = container.mainContext
    var failNextSave = false
    let service = ReviewService(context: context, save: {
      if failNextSave {
        failNextSave = false
        return false
      }
      return (try? context.save()) != nil
    })
    let now = Date(timeIntervalSince1970: 1_760_000_000)
    let vocab = Vocabulary(word: "undo_save_fail", displayWord: "undo_save_fail", dueAt: now.addingTimeInterval(-60))
    context.insert(vocab)
    try context.save()

    let snapshot = try #require(service.submitReviewRecordingUndo(
      vocabulary: vocab, rating: .good, reviewMode: .contextRecall,
      contextCaptureId: nil, durationMs: 1_000, at: now
    ))
    let afterState = vocab.resolvedFSRSState
    let afterReps = vocab.reps
    let afterStability = vocab.stability
    let afterDueAt = vocab.dueAt
    #expect(afterState == .review)

    failNextSave = true
    #expect(!service.undoReview(snapshot))
    #expect(vocab.resolvedFSRSState == afterState)
    #expect(vocab.reps == afterReps)
    #expect(vocab.stability == afterStability)
    #expect(abs(vocab.dueAt.timeIntervalSince(afterDueAt)) < 0.001)
    #expect(vocab.reviewLogs.count == 1)
    #expect(try context.fetchCount(FetchDescriptor<ReviewLog>()) == 1)
  }

  @Test("延迟撤销评分后统一落盘并取消待记学习时长")
  @MainActor
  func deferredUndoReviewPersistsAndCancelsPendingDurationCredit() async throws {
    let schema = Schema(versionedSchema: LearningSchemaV1.self)
    let container = try ModelContainer(
      for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)]
    )
    let context = container.mainContext
    var creditedMs = 0
    let service = ReviewService(
      context: context,
      save: { (try? context.save()) != nil },
      onReviewDurationCredited: { creditedMs += $0 }
    )
    let now = Date(timeIntervalSince1970: 1_760_000_000)
    let vocab = Vocabulary(word: "undo_deferred", displayWord: "undo_deferred", dueAt: now.addingTimeInterval(-60))
    context.insert(vocab)
    try context.save()

    let snapshot = try #require(service.submitReviewRecordingUndo(
      vocabulary: vocab, rating: .good, reviewMode: .contextRecall,
      contextCaptureId: nil, durationMs: 5_000, at: now, deferSave: true
    ))
    #expect(vocab.reps == 1)
    #expect(vocab.reviewLogs.count == 1)
    #expect(creditedMs == 0)

    #expect(service.undoReview(snapshot, deferSave: true))
    #expect(vocab.reps == 0)
    #expect(vocab.resolvedFSRSState == .new)
    #expect(vocab.reviewLogs.isEmpty)

    try await Task.sleep(for: .milliseconds(260))
    #expect(creditedMs == 0)

    try context.save()
    let persistedVocab = try context.fetch(FetchDescriptor<Vocabulary>()).first
    #expect(persistedVocab?.reps == 0)
    #expect(persistedVocab?.resolvedFSRSState == .new)
    #expect(try context.fetchCount(FetchDescriptor<ReviewLog>()) == 0)
  }

  @Test("仓库层延迟撤销评分并落盘后刷新复习领域版本")
  @MainActor
  func repositoryUndoReviewPersistsAndBumpsReviewDomain() throws {
    let schema = Schema(versionedSchema: LearningSchemaV1.self)
    let container = try ModelContainer(
      for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)]
    )
    let context = container.mainContext
    let repository = LearningRepository(
      context: context,
      lexiconStore: try LexiconStore(inMemory: true)
    )
    let now = Date(timeIntervalSince1970: 1_760_000_000)
    let vocab = Vocabulary(word: "undo_repo", displayWord: "undo_repo", dueAt: now.addingTimeInterval(-60))
    context.insert(vocab)
    try context.save()
    let reviewStart = repository.reviewVersion

    let snapshot = try #require(repository.submitReviewRecordingUndo(
      vocabulary: vocab, rating: .good, reviewMode: .contextRecall,
      contextCaptureId: nil, durationMs: 1_500, at: now, deferSave: true
    ))
    #expect(repository.undoReview(snapshot, deferSave: true))
    #expect(vocab.reps == 0)
    #expect(vocab.reviewLogs.isEmpty)

    #expect(repository.saveContext(marking: .review))
    #expect(repository.reviewVersion == reviewStart + 1)
    #expect(try context.fetchCount(FetchDescriptor<ReviewLog>()) == 0)
    #expect(try context.fetch(FetchDescriptor<Vocabulary>()).first?.reps == 0)
  }

  @Test("词书 Again 重试撤销只移除重试项并保留词书原卡片")
  @MainActor
  func reviewQueueUndoPlannerRemovesWordbookAgainRetryWithoutLeavingVocabularyCard() throws {
    let now = Date(timeIntervalSince1970: 1_760_000_000)
    let entry = LexiconEntry(
      sourceId: UUID(),
      word: "retry_undo_word",
      normalizedWord: "retry_undo_word",
      meaning: "重试撤销",
      example: "A retry undo sentence."
    )
    let planned = PlannedWordbookItem(entry: entry, sourceName: "IELTS", reason: .sequentialFill)
    let wordbookItem = ReviewQueueItem.wordbook(planned)
    let target = Vocabulary(
      word: "retry_undo_word",
      displayWord: "retry_undo_word",
      dueAt: now
    )
    let snapshot = ReviewUndoSnapshot(
      vocabularyID: target.id,
      logID: UUID(),
      previousState: FSRSCardState(dueAt: now),
      previousUpdatedAt: now,
      rating: .again,
      durationMs: 1_000
    )
    let wordbookEntry = ReviewUndoEntry(
      snapshot: snapshot,
      item: wordbookItem,
      cardIndex: 0,
      wasRevealed: true,
      didInsertRetry: true,
      wasWordbook: true,
      wasMastered: false,
      didMaterializeVocabulary: true
    )

    // 评分 Again 后队列为 [wordbook 原卡片, vocabulary 重试项]；撤销应同时移除重试项并把原卡片放回当前位。
    let wordbookPlan = ReviewQueueUndoPlanner.plan(
      queue: [wordbookItem, .vocabulary(target)],
      entry: wordbookEntry
    )
    #expect(wordbookPlan.queue.map(\.id) == [wordbookItem.id])
    #expect(wordbookPlan.targetIndex == 0)

    // 普通词条 Again 撤销同样只移除末尾重试项，保留原卡片。
    let vocabItem = ReviewQueueItem.vocabulary(target)
    let other = Vocabulary(word: "other_retry_word", displayWord: "other_retry_word", dueAt: now)
    let vocabEntry = ReviewUndoEntry(
      snapshot: snapshot,
      item: vocabItem,
      cardIndex: 0,
      wasRevealed: true,
      didInsertRetry: true,
      wasWordbook: false,
      wasMastered: false,
      didMaterializeVocabulary: false
    )
    let vocabPlan = ReviewQueueUndoPlanner.plan(
      queue: [vocabItem, .vocabulary(other), .vocabulary(target)],
      entry: vocabEntry
    )
    #expect(vocabPlan.queue.map(\.id) == [vocabItem.id, "vocab:\(other.id.uuidString)"])
    #expect(vocabPlan.targetIndex == 0)

    // 队列完成后再撤销：已从队列移除的卡片按原索引补回。
    let completedEntry = ReviewUndoEntry(
      snapshot: snapshot,
      item: wordbookItem,
      cardIndex: 1,
      wasRevealed: false,
      didInsertRetry: false,
      wasWordbook: true,
      wasMastered: true,
      didMaterializeVocabulary: true
    )
    let completedPlan = ReviewQueueUndoPlanner.plan(
      queue: [.vocabulary(target)],
      entry: completedEntry
    )
    #expect(completedPlan.queue.map(\.id) == ["vocab:\(target.id.uuidString)", wordbookItem.id])
    #expect(completedPlan.targetIndex == 1)
  }

  @Test("撤销词书首次评分时回滚新建词条并刷新词汇领域版本")
  @MainActor
  func discardNewlyMaterializedWordbookVocabularyDeletesAndMarksVocabularyDomain() throws {
    let schema = Schema(versionedSchema: LearningSchemaV1.self)
    let container = try ModelContainer(
      for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)]
    )
    let context = container.mainContext
    let repository = LearningRepository(
      context: context,
      lexiconStore: try LexiconStore(inMemory: true)
    )
    let now = Date(timeIntervalSince1970: 1_760_000_000)
    let entry = LexiconEntry(
      sourceId: UUID(),
      word: "materialize_undo",
      normalizedWord: "materialize_undo",
      meaning: "实例化撤销"
    )
    let planned = PlannedWordbookItem(entry: entry, sourceName: "IELTS", reason: .sequentialFill)
    let materialized = repository.wordbookService.materializeWordbookItem(planned, at: now, deferSave: true)
    #expect(repository.saveContext(marking: .review))
    let vocabularyStart = repository.vocabularyVersion

    repository.discardNewlyMaterializedWordbookVocabulary(id: materialized.id)
    #expect(repository.saveContext(marking: .review))
    #expect(repository.vocabularyVersion == vocabularyStart + 1)
    #expect(try context.fetchCount(FetchDescriptor<Vocabulary>()) == 0)
    #expect(try context.fetchCount(FetchDescriptor<Capture>()) == 0)
  }

  @Test("每日词书选词、离线缓存与首次复习")
  @MainActor
  func dailyWordbookQueueFromCaptureToReview() async throws {
    try #require(AppDelegate.isTesting, "每日词书测试需要 Xcode 测试计划提供独立的偏好设置域")
    let previousBook = Defaults[.activeWordbookId]
    let previousLimit = Defaults[.dailyWordbookWordLimit]
    let previousSelectionMode = Defaults[.wordbookSelectionMode]
    let previousPlan = Defaults[.cachedDailyWordbookPlan]
    defer {
      Defaults[.activeWordbookId] = previousBook
      Defaults[.dailyWordbookWordLimit] = previousLimit
      Defaults[.wordbookSelectionMode] = previousSelectionMode
      Defaults[.cachedDailyWordbookPlan] = previousPlan
    }

    let schema = Schema(versionedSchema: LearningSchemaV1.self)
    let container = try ModelContainer(
      for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)]
    )
    let context = container.mainContext
    let store = try LexiconStore(inMemory: true)
    let vocabulary = VocabularyRepository(
      context: context, lexiconStore: store, enabledLexiconDescriptorsProvider: { [] }, save: { true }
    )
    let lexicons = LexiconSourceRepository(context: context, lexiconStore: store, save: { true }, saveSilently: {})
    let sessionConfiguration = URLSessionConfiguration.ephemeral
    sessionConfiguration.protocolClasses = [WordbookTestURLProtocol.self]
    let session = URLSession(configuration: sessionConfiguration)
    defer { session.invalidateAndCancel() }
    let provider = WordbookTestProviderConfiguration()
    let service = WordbookService(
      context: context, lexiconStore: store, lexiconSourceRepository: lexicons,
      vocabularyRepository: vocabulary, dataVersionProvider: { 0 }, bumpDataVersion: {}, save: {},
      aiPlannerProviderFactory: {
        provider.checks += 1
        guard let providerURL = provider.url else { return nil }
        return DeepSeekEnrichmentProvider(
          configuration: DeepSeekEnrichmentConfiguration(apiKey: "fixture", baseURL: providerURL), session: session
        )
      }
    )
    Defaults[.wordbookSelectionMode] = .contextWithAI
    let words = ["latency", "queue", "cascade", "mitigate", "retry", "dispatch", "throughput"]
    let book = try #require(lexicons.registerLexiconSource(
      id: UUID(), name: "测试词书", format: .ecdictCSV, entryCount: words.count
    ))
    book.isEnabled = false
    let otherSourceId = UUID()
    try await store.insertBatch(words.map {
      LexiconEntry(sourceId: book.id, word: $0, normalizedWord: $0, meaning: "测试释义")
    } + [LexiconEntry(sourceId: otherSourceId, word: "outside", normalizedWord: "outside", meaning: "另一本书")])

    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let calendar = Calendar(identifier: .gregorian)
    let yesterday = try #require(calendar.date(byAdding: .day, value: -1, to: now))
    let captured = Vocabulary(word: "latency", displayWord: "latency", dueAt: now)
    context.insert(captured)
    context.insert(Capture(
      surfaceForm: "latency", rawText: "latency", contextSentence: "This can cascade before latency becomes visible.",
      contextStatus: .fullSentence, captureMode: .passiveClipboard, sourceAppName: "Test Reader",
      capturedAt: yesterday, vocabulary: captured
    ))
    context.insert(Capture(
      surfaceForm: "latency", rawText: "latency", contextSentence: "A long queue increases latency.",
      contextStatus: .fullSentence, captureMode: .manualInput, capturedAt: yesterday, vocabulary: captured
    ))
    try context.save()
    #expect(service.fetchYesterdayAnchors(now: now, calendar: calendar).first?.contextSentences == [
      "This can cascade before latency becomes visible."
    ])

    service.setActiveWordbook(book)
    service.updateDailyWordbookLimit(5)
    #expect(service.activeWordbookSource()?.id == book.id)
    #expect(!book.isEnabled)
    let local = try #require(await service.loadTodayWordbookQueue(now: now, calendar: calendar))
    let localWords = local.remainingItems.map(\.entry.normalizedWord)
    #expect(localWords.count == 5)
    #expect(localWords.first == "cascade")
    #expect(!localWords.contains("latency"))
    #expect(local.yesterdayAnchorCount == 1)

    provider.url = "https://wordbook.test"
    let cachedLocal = try #require(await service.loadTodayWordbookQueue(now: now, calendar: calendar))
    #expect(cachedLocal.remainingItems.map(\.entry.normalizedWord) == localWords)
    #expect(provider.checks == 1)

    let ai = try #require(await service.loadTodayWordbookQueue(forceRefresh: true, now: now, calendar: calendar))
    #expect(ai.yesterdayTopicSummary == "网络重试与延迟")
    let aiWords = ai.remainingItems.map(\.entry.normalizedWord)
    #expect(aiWords.first == "mitigate")
    #expect(aiWords.count == 5)
    #expect(Set(aiWords).count == 5)
    #expect(Set(aiWords).isSubset(of: Set(words).subtracting(["latency"])))
    let pick = try #require(ai.remainingItems.first)
    #expect(pick.reasonText == "昨天读到重试延迟，今天学缓解")
    #expect(pick.entry.example == nil)
    #expect(pick.personalizedExample == "The team adjusted its retry policy to mitigate delays during peak traffic.")
    #expect(pick.copiedSentence == "This can cascade before latency becomes visible.")

    let learned = service.materializeWordbookItem(pick, at: now, deferSave: true)
    #expect(learned.primaryCapture?.contextSentence == pick.personalizedExample)
    let reviewService = ReviewService(
      context: context, save: { (try? context.save()) != nil }, onReviewDurationCredited: { _ in }
    )
    #expect(reviewService.submitReview(
      vocabulary: learned, rating: .good, reviewMode: .contextRecall, contextCaptureId: nil,
      durationMs: 1_000, at: now
    ))
    #expect(learned.reps == 1)
    #expect(learned.dueAt > now)
    let remaining = try #require(await service.loadTodayWordbookQueue(now: now, calendar: calendar))
    #expect(remaining.completedToday == 1)
    #expect(remaining.remainingItems.count == 4)
    #expect(provider.checks == 2)

    provider.url = "https://offline.wordbook.test"
    let fallback = try #require(await service.loadTodayWordbookQueue(forceRefresh: true, now: now, calendar: calendar))
    #expect(fallback.completedToday == 1)
    #expect(fallback.remainingItems.count == 4)
    #expect(!fallback.remainingItems.contains { $0.entry.normalizedWord == learned.word })
    #expect(fallback.yesterdayTopicSummary == nil)
    #expect(Defaults[.cachedDailyWordbookPlan]?.usedAI == false)
    let cachedFallback = try #require(await service.loadTodayWordbookQueue(now: now, calendar: calendar))
    #expect(cachedFallback.remainingItems.map(\.entry.normalizedWord) == fallback.remainingItems.map(\.entry.normalizedWord))
    #expect(provider.checks == 3)

    Defaults[.wordbookSelectionMode] = .wordbookOrder
    let ordered = try #require(await service.loadTodayWordbookQueue(now: now, calendar: calendar))
    #expect(ordered.completedToday == 1)
    #expect(ordered.yesterdayAnchorCount == 0)
    #expect(ordered.remainingItems.map(\.entry.normalizedWord) == ["queue", "cascade", "retry", "dispatch"])
    #expect(Defaults[.cachedDailyWordbookPlan]?.selectionMode == .wordbookOrder)
    #expect(provider.checks == 3)

    Defaults[.wordbookSelectionMode] = .contextOnDevice
    let onDevice = try #require(await service.loadTodayWordbookQueue(now: now, calendar: calendar))
    #expect(onDevice.completedToday == 1)
    #expect(onDevice.yesterdayAnchorCount == 1)
    #expect(onDevice.remainingItems.first?.entry.normalizedWord == "cascade")
    #expect(provider.checks == 3)

    service.updateDailyWordbookLimit(10)
    let newLimit = try #require(await service.loadTodayWordbookQueue(now: now, calendar: calendar))
    #expect(newLimit.completedToday == 1)
    #expect(newLimit.remainingItems.count == 5)
    #expect(provider.checks == 3)
  }

  @Test
  @MainActor
  func vocabularyRepositoryRecordsMergesAndDeletesWithInMemoryContainer() throws {
    let schema = Schema(versionedSchema: LearningSchemaV1.self)
    let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
    let container = try ModelContainer(for: schema, configurations: [config])
    let context = container.mainContext
    let store = try LexiconStore(inMemory: true)

    let repo = VocabularyRepository(
      context: context,
      lexiconStore: store,
      enabledLexiconDescriptorsProvider: { [] },
      save: {
        do {
          try context.save()
          return true
        } catch {
          return false
        }
      }
    )

    let candidate = FilteredCaptureCandidate(
      surfaceForm: "ephemeral",
      normalizedWord: "ephemeral",
      lemma: "ephemeral",
      inferredPartOfSpeech: "adj.",
      textKind: .word,
      contextSentence: "Fame can be ephemeral.",
      contextStatus: .fullSentence,
      captureMode: .passiveClipboard
    )

    let first = repo.recordCapturedCandidate(candidate, matchResult: nil)
    #expect(first == .created(word: "ephemeral", matchedLexicon: nil))

    let second = repo.recordCapturedCandidate(candidate, matchResult: nil)
    #expect(second == .appendedContext(word: "ephemeral", matchedLexicon: nil))

    let fetched = repo.findVocabulary(byKey: "ephemeral")
    #expect(fetched != nil)
    #expect(fetched?.encounterCount == 2)

    if let fetched {
      let duplicate = repo.addManualVocabulary(word: "ephemerally", contextSentence: "It faded ephemerally.")
      repo.mergeVocabulary(source: duplicate, into: fetched)
      #expect(fetched.encounterCount == 3)
      #expect(repo.findVocabulary(byKey: "ephemerally") == nil)

      repo.deleteVocabulary(fetched)
      #expect(repo.findVocabulary(byKey: "ephemeral") == nil)
    }
  }

  @Test("短语拆词保存失败时回滚且只报告已提交结果")
  @MainActor
  func failedPhraseExtractionRollsBackCommittedState() async throws {
    let schema = Schema(versionedSchema: LearningSchemaV1.self)
    let container = try ModelContainer(
      for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)]
    )
    let context = container.mainContext
    let phrase = Vocabulary(word: "cascade mitigate", displayWord: "cascade mitigate")
    context.insert(phrase)
    try context.save()

    let attempts = MutableCounter()
    let repository = VocabularyRepository(
      context: context,
      lexiconStore: try LexiconStore(inMemory: true),
      enabledLexiconDescriptorsProvider: { [] },
      save: {
        attempts.value += 1
        return false
      }
    )
    let result = await repository.batchExtractUnmatchedPhrases(vocabularies: [phrase], deleteOriginals: true)
    #expect(result.processedPhraseCount == 0)
    #expect(result.extractedWordCount == 0)
    #expect(result.deletedOriginalCount == 0)
    #expect(result.firstExtractedVocabularyId == nil)
    #expect(attempts.value == 1)
    #expect(try context.fetchCount(FetchDescriptor<Vocabulary>()) == 1)
    #expect(repository.findVocabulary(byKey: "cascade") == nil)
    #expect(repository.findVocabulary(byKey: "mitigate") == nil)
  }

  @Test("重新匹配在 await 期间被交错写入后按当前记录提交")
  @MainActor
  func rematchUsesRecordFetchedAtCommitTime() async throws {
    let schema = Schema(versionedSchema: LearningSchemaV1.self)
    let container = try ModelContainer(
      for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)]
    )
    let context = container.mainContext
    let store = try LexiconStore(inMemory: true)
    let sourceId = UUID()
    try await store.insertBatch([
      LexiconEntry(sourceId: sourceId, word: "cascade", normalizedWord: "cascade", meaning: "匹配释义")
    ])
    let vocab = Vocabulary(word: "cascade", displayWord: "cascade")
    context.insert(vocab)
    try context.save()
    let vocabID = vocab.id

    let match = LexiconMatchResult(
      entry: LexiconEntry(sourceId: sourceId, word: "cascade", normalizedWord: "cascade", meaning: "匹配释义"),
      sourceName: "测试词库", strategy: .exactSurface
    )
    let matcher = ControlledLexiconMatcher(result: match) {
      // 模拟另一流程在匹配 await 期间删除旧记录、以同一 ID 写入手工匹配结果。
      context.delete(vocab)
      try? context.save()
      let replacement = Vocabulary(
        id: vocabID, word: "cascade", displayWord: "cascade", matchStatus: MatchStatus.manualMatched
      )
      context.insert(replacement)
      try? context.save()
    }
    let repository = VocabularyRepository(
      context: context,
      lexiconStore: store,
      enabledLexiconDescriptorsProvider: {
        [LexiconSourceDescriptor(id: sourceId, name: "测试词库", priority: 0, isEnabled: true)]
      },
      save: {
        do { try context.save(); return true } catch { return false }
      },
      makeMatcher: { _ in matcher }
    )

    let count = await repository.rematchAllUnmatchedVocabularies()
    #expect(count == 0)
    #expect(repository.findVocabulary(byKey: "cascade")?.resolvedMatchStatus == MatchStatus.manualMatched)
    #expect(repository.findVocabulary(byKey: "cascade")?.meaning == nil)
  }

  @Test("过期的 AI 响应不会覆盖较新的编辑")
  @MainActor
  func lateAIResponseDoesNotOverwriteNewerEdit() async throws {
    let schema = Schema(versionedSchema: LearningSchemaV1.self)
    let container = try ModelContainer(
      for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)]
    )
    let context = container.mainContext
    let vocab = Vocabulary(word: "ephemeral", displayWord: "ephemeral")
    context.insert(vocab)
    try context.save()

    let (startedStream, startedContinuation) = AsyncStream<Void>.makeStream()
    var waitContinuation: CheckedContinuation<EnrichedVocabularyResult, Error>?
    let provider = DelayedEnrichmentProvider(
      didStart: { startedContinuation.yield() },
      captureWait: { waitContinuation = $0 }
    )
    let repository = LearningRepository(
      context: context,
      lexiconStore: try LexiconStore(inMemory: true),
      aiProviderFactory: { provider }
    )

    let task = Task { @MainActor in
      try await repository.aiEnrichmentService.enrichVocabularyWithAI(vocab)
    }
    for await _ in startedStream { break }
    vocab.meaning = "用户最新编辑"
    vocab.updatedAt = .now
    try context.save()
    waitContinuation?.resume(returning: EnrichedVocabularyResult(
      contextualMeaning: "过期释义", providerName: "Mock"
    ))

    do {
      _ = try await task.value
      Issue.record("Expected the stale AI result to be discarded")
    } catch VocabularyEnrichmentError.staleResult {
      // expected
    }
    #expect(vocab.meaning == "用户最新编辑")
  }

  @Test("优先级在 AI 计划进行中变化时丢弃旧请求并合并同键请求")
  @MainActor
  func wordbookPriorityChangeDiscardsInFlightPlan() async throws {
    try #require(AppDelegate.isTesting, "词书测试需要独立的偏好设置域")
    let previousPriorities = Defaults[.wordSelectionPriorities]
    let previousPlan = Defaults[.cachedDailyWordbookPlan]
    let previousBook = Defaults[.activeWordbookId]
    let previousMode = Defaults[.wordbookSelectionMode]
    let previousLimit = Defaults[.dailyWordbookWordLimit]
    defer {
      Defaults[.wordSelectionPriorities] = previousPriorities
      Defaults[.cachedDailyWordbookPlan] = previousPlan
      Defaults[.activeWordbookId] = previousBook
      Defaults[.wordbookSelectionMode] = previousMode
      Defaults[.dailyWordbookWordLimit] = previousLimit
    }

    let schema = Schema(versionedSchema: LearningSchemaV1.self)
    let container = try ModelContainer(
      for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)]
    )
    let context = container.mainContext
    let store = try LexiconStore(inMemory: true)
    let vocabulary = VocabularyRepository(
      context: context, lexiconStore: store, enabledLexiconDescriptorsProvider: { [] }, save: { true }
    )
    let lexicons = LexiconSourceRepository(context: context, lexiconStore: store, save: { true }, saveSilently: {})
    let words = ["alpha", "beta", "gamma", "delta", "epsilon", "zeta"]
    let book = try #require(lexicons.registerLexiconSource(
      id: UUID(), name: "优先级测试", format: .ecdictCSV, entryCount: words.count
    ))
    try await store.insertBatch(words.map {
      LexiconEntry(sourceId: book.id, word: $0, normalizedWord: $0, meaning: "释义")
    })

    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let calendar = Calendar(identifier: .gregorian)
    Defaults[.wordbookSelectionMode] = .contextWithAI
    Defaults[.dailyWordbookWordLimit] = 5
    Defaults[.activeWordbookId] = book.id.uuidString

    let (startedStream, startedContinuation) = AsyncStream<Void>.makeStream()
    var waitContinuation: CheckedContinuation<DailyWordbookAIPlan, Error>?
    let planCalls = MutableCounter()
    let provider = DelayedPlanProvider(
      didStart: { startedContinuation.yield() },
      captureWait: { waitContinuation = $0 },
      calls: planCalls
    )
    let providerBox = AIProviderBox()
    let service = WordbookService(
      context: context, lexiconStore: store, lexiconSourceRepository: lexicons,
      vocabularyRepository: vocabulary, dataVersionProvider: { 0 }, bumpDataVersion: {}, save: {},
      aiPlannerProviderFactory: { providerBox.provider }
    )

    let local = try #require(await service.loadTodayWordbookQueue(now: now, calendar: calendar))
    #expect(!local.remainingItems.isEmpty)
    let cachedBefore = Defaults[.cachedDailyWordbookPlan]
    #expect(cachedBefore != nil)

    providerBox.provider = provider
    let first = Task { @MainActor in
      await service.loadTodayWordbookQueue(forceRefresh: true, now: now, calendar: calendar)
    }
    let second = Task { @MainActor in
      await service.loadTodayWordbookQueue(forceRefresh: true, now: now, calendar: calendar)
    }
    for await _ in startedStream { break }
    Defaults[.wordSelectionPriorities] = WordSelectionPriority.normalized([
      .aiRanking, .readingRelevance, .wordFrequency, .recentCaptureTime
    ])
    waitContinuation?.resume(returning: DailyWordbookAIPlan(
      selectedWords: words.reversed().map { DailyWordbookAIPick(word: $0, reasonType: "high_value") }
    ))

    let firstState = await first.value
    let secondState = await second.value
    #expect(firstState == nil)
    #expect(secondState == nil)
    #expect(planCalls.value == 1)
    #expect(Defaults[.cachedDailyWordbookPlan] == cachedBefore)
  }

  // MARK: - 词库跨存储操作协调

  @Test("已有词库重建元数据保存失败时恢复旧代并清除协调记录")
  @MainActor
  func failedExistingSourceReindexRestoresRowsAndMetadata() async throws {
    let fixture = try makeLexiconCoordinatorFixture(newWordCount: 2)
    defer { try? FileManager.default.removeItem(at: fixture.directory) }
    let repo = fixture.repository
    let info = fixture.info
    let store = fixture.store

    let source = try #require(repo.registerLexiconSource(
      id: info.id, name: info.name, format: .ecdictCSV, entryCount: 2
    ))
    source.resolvedFormat = .customCSV
    try fixture.context.save()
    try await store.insertBatch([
      LexiconEntry(sourceId: info.id, word: "alpha", normalizedWord: "alpha", meaning: "旧释义"),
      LexiconEntry(sourceId: info.id, word: "beta", normalizedWord: "beta", meaning: "旧释义")
    ])

    let bundle = try makeTestLexiconBundle(in: fixture.directory, words: ["gamma", "delta"])
    fixture.saveGate.failNext = true
    do {
      _ = try await repo.enableBuiltinLexicon(
        info, in: bundle, forceReindex: true, rematchUnmatched: { 0 }
      )
      Issue.record("Expected metadata save failure to abort reindex")
    } catch {
      // expected
    }

    let pending = try? await store.pendingLexiconTransitions()
    #expect(pending?.isEmpty == true)
    let liveCount = try await store.entryCount(forSourceId: info.id)
    #expect(liveCount == 2)
    #expect(try await store.findExact(normalizedWord: "alpha", sourceId: info.id)?.meaning == "旧释义")
    #expect(try await store.findExact(normalizedWord: "gamma", sourceId: info.id) == nil)
    let restored = try #require(repo.installedBuiltinLexiconSource(info))
    #expect(restored.resolvedFormat == .customCSV)
    #expect(restored.entryCount == 2)
  }

  @Test("词库重建在导入期间取消时不留下暂存行与协调记录")
  @MainActor
  func cancelledReindexLeavesNoStagedRows() async throws {
    let fixture = try makeLexiconCoordinatorFixture(newWordCount: 3)
    defer { try? FileManager.default.removeItem(at: fixture.directory) }
    let repo = fixture.repository
    let info = fixture.info
    let store = fixture.store

    _ = try #require(repo.registerLexiconSource(
      id: info.id, name: info.name, format: .ecdictCSV, entryCount: 2
    ))
    try await store.insertBatch([
      LexiconEntry(sourceId: info.id, word: "alpha", normalizedWord: "alpha", meaning: "旧释义"),
      LexiconEntry(sourceId: info.id, word: "beta", normalizedWord: "beta", meaning: "旧释义")
    ])

    let bundle = try makeTestLexiconBundle(in: fixture.directory, words: ["gamma", "delta", "epsilon"])
    // 在进度回调里就地取消：回调与导入同处 MainActor，等测试恢复再取消时导入早已越过检查点。
    let taskBox = LexiconTaskBox()
    let task = Task { @MainActor in
      try await repo.enableBuiltinLexicon(
        info, in: bundle, forceReindex: true, rematchUnmatched: { 0 },
        onProgress: { _ in taskBox.task?.cancel() }
      )
    }
    taskBox.task = task

    do {
      _ = try await task.value
      Issue.record("Expected cancellation to abort reindex")
    } catch is CancellationError {
      // expected
    }

    let pending = try? await store.pendingLexiconTransitions()
    #expect(pending?.isEmpty == true)
    let liveCount = try await store.entryCount(forSourceId: info.id)
    #expect(liveCount == 2)
    #expect(try await store.findExact(normalizedWord: "gamma", sourceId: info.id) == nil)
    #expect(repo.installedBuiltinLexiconSource(info) != nil)
  }

  @Test("同词库重建与删除交错时串行执行且不残留协调记录")
  @MainActor
  func reindexAndRemoveInterleaveSerially() async throws {
    let fixture = try makeLexiconCoordinatorFixture(newWordCount: 3)
    defer { try? FileManager.default.removeItem(at: fixture.directory) }
    let repo = fixture.repository
    let info = fixture.info
    let store = fixture.store

    let source = try #require(repo.registerLexiconSource(
      id: info.id, name: info.name, format: .ecdictCSV, entryCount: 2
    ))
    try await store.insertBatch([
      LexiconEntry(sourceId: info.id, word: "alpha", normalizedWord: "alpha", meaning: "旧释义"),
      LexiconEntry(sourceId: info.id, word: "beta", normalizedWord: "beta", meaning: "旧释义")
    ])

    let bundle = try makeTestLexiconBundle(in: fixture.directory, words: ["gamma", "delta", "epsilon"])
    let (progressStream, progressContinuation) = AsyncStream<Void>.makeStream()
    let state = LexiconInterleaveState()
    let reindex = Task { @MainActor in
      try await repo.enableBuiltinLexicon(
        info, in: bundle, forceReindex: true,
        rematchUnmatched: {
          state.reindexSawSource = repo.installedBuiltinLexiconSource(info) != nil
          state.rematchCount += 1
          return 0
        },
        onProgress: { _ in progressContinuation.yield() }
      )
    }
    for await _ in progressStream { break }
    let remove = Task { @MainActor in
      try await repo.deleteLexiconSource(source)
    }

    _ = try await reindex.value
    try await remove.value

    #expect(state.reindexSawSource)
    #expect(state.rematchCount == 1)
    #expect(repo.installedBuiltinLexiconSource(info) == nil)
    let liveCount = try await store.entryCount(forSourceId: info.id)
    #expect(liveCount == 0)
    let pending = try? await store.pendingLexiconTransitions()
    #expect(pending?.isEmpty == true)
  }

  @Test("启动时重建已发布但未提交元数据时按 importedAt 判定回滚")
  @MainActor
  func publishedReindexReconcilesByMetadataCommitMarker() async throws {
    let fixture = try makeLexiconCoordinatorFixture(newWordCount: 2)
    defer { try? FileManager.default.removeItem(at: fixture.directory) }
    let repo = fixture.repository
    let info = fixture.info
    let store = fixture.store

    let source = try #require(repo.registerLexiconSource(
      id: info.id, name: info.name, format: .ecdictCSV, entryCount: 2
    ))
    let oldImportedAt = Date(timeIntervalSince1970: 1_700_000_000)
    source.importedAt = oldImportedAt
    try fixture.context.save()
    try await store.insertBatch([
      LexiconEntry(sourceId: info.id, word: "alpha", normalizedWord: "alpha", meaning: "旧释义"),
      LexiconEntry(sourceId: info.id, word: "beta", normalizedWord: "beta", meaning: "旧释义")
    ])

    let stagedId = UUID()
    let backupId = UUID()
    let committedImportedAt = Date(timeIntervalSince1970: 1_800_000_000)
    try await store.insertBatch([
      LexiconEntry(sourceId: stagedId, word: "gamma", normalizedWord: "gamma", meaning: "新释义"),
      LexiconEntry(sourceId: stagedId, word: "delta", normalizedWord: "delta", meaning: "新释义")
    ])
    try await store.beginLexiconTransition(
      sourceId: info.id, kind: .reindex, backupId: backupId, stagedId: stagedId,
      expectedCount: 2, expectedImportedAt: committedImportedAt.timeIntervalSince1970
    )
    try await store.moveEntries(from: info.id, to: backupId)
    try await store.moveEntries(from: stagedId, to: info.id)
    try await store.updateLexiconTransitionPhase(sourceId: info.id, phase: .published)

    // 元数据仍停留在旧 importedAt，模拟 SwiftData 保存失败后重启。
    await repo.reconcilePendingLexiconOperations()

    #expect(source.importedAt == oldImportedAt)
    #expect(try await store.findExact(normalizedWord: "alpha", sourceId: info.id)?.meaning == "旧释义")
    #expect(try await store.findExact(normalizedWord: "gamma", sourceId: info.id) == nil)
    let liveCount = try await store.entryCount(forSourceId: info.id)
    #expect(liveCount == 2)
    #expect(try await store.entryCount(forSourceId: backupId) == 0)
    #expect(try await store.entryCount(forSourceId: stagedId) == 0)
    let pending = try? await store.pendingLexiconTransitions()
    #expect(pending?.isEmpty == true)
  }

  @Test("领域版本独立失效：词汇、复习与词库提交互不影响")
  @MainActor
  func domainVersionsInvalidateIndependently() throws {
    let schema = Schema(versionedSchema: LearningSchemaV1.self)
    let container = try ModelContainer(
      for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)]
    )
    let repository = LearningRepository(
      context: container.mainContext,
      lexiconStore: try LexiconStore(inMemory: true)
    )
    let vocabularyStart = repository.vocabularyVersion
    let reviewStart = repository.reviewVersion
    let lexiconStart = repository.lexiconVersion

    let word = repository.vocabularyRepository.addManualVocabulary(
      word: "domain_probe", contextSentence: "A domain probe sentence."
    )
    #expect(repository.vocabularyVersion == vocabularyStart + 1)
    #expect(repository.reviewVersion == reviewStart)
    #expect(repository.lexiconVersion == lexiconStart)
    #expect(repository.vocabularyRepository.existingWordKeys(among: ["domain_probe", "absent"]) == ["domain_probe"])

    #expect(repository.submitReview(
      vocabulary: word, rating: .good, reviewMode: .contextRecall,
      contextCaptureId: nil, durationMs: 100
    ))
    #expect(repository.reviewVersion == reviewStart + 1)
    #expect(repository.vocabularyVersion == vocabularyStart + 1)
    #expect(repository.lexiconVersion == lexiconStart)

    _ = repository.registerLexiconSource(
      id: UUID(), name: "领域测试", format: .ecdictCSV, entryCount: 0
    )
    #expect(repository.lexiconVersion == lexiconStart + 1)
    #expect(repository.vocabularyVersion == vocabularyStart + 1)
    #expect(repository.reviewVersion == reviewStart + 1)

    // 详情页等直接 saveContext() 的调用方也必须触发词汇失效。
    word.meaning = "手动修改后的释义"
    #expect(repository.saveContext())
    #expect(repository.vocabularyVersion == vocabularyStart + 2)
    #expect(repository.lexiconVersion == lexiconStart + 1)

    // 静默保存也发布领域失效，但不改变聚合版本。
    let aggregateBeforeSilent = repository.dataVersion
    word.customNote = "静默保存的备注"
    #expect(repository.saveContextSilently())
    #expect(repository.vocabularyVersion == vocabularyStart + 3)
    #expect(repository.dataVersion == aggregateBeforeSilent)
  }

  @Test("来源过滤时复习队列仍受每日额度限制")
  @MainActor
  func sourceFilteredReviewQueueRespectsQuota() throws {
    try #require(AppDelegate.isTesting)
    let previousCaptured = Defaults[.learningSourceCapturedEnabled]
    let previousWordbook = Defaults[.learningSourceWordbookEnabled]
    let previousManual = Defaults[.learningSourceManualEnabled]
    defer {
      Defaults[.learningSourceCapturedEnabled] = previousCaptured
      Defaults[.learningSourceWordbookEnabled] = previousWordbook
      Defaults[.learningSourceManualEnabled] = previousManual
    }
    Defaults[.learningSourceCapturedEnabled] = false
    Defaults[.learningSourceWordbookEnabled] = true
    Defaults[.learningSourceManualEnabled] = true

    let schema = Schema(versionedSchema: LearningSchemaV1.self)
    let container = try ModelContainer(
      for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)]
    )
    let context = container.mainContext
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    for index in 0..<8 {
      let word = Vocabulary(word: "paged\(index)", displayWord: "paged\(index)", dueAt: now.addingTimeInterval(-60))
      context.insert(word)
      context.insert(Capture(
        surfaceForm: "paged\(index)", rawText: "paged\(index)",
        contextStatus: .wordOnly, captureMode: .manualInput,
        capturedAt: now, vocabulary: word
      ))
    }
    try context.save()

    let service = ReviewService(context: context, save: { (try? context.save()) != nil })
    let plan = service.dailyReviewPlan(dailyNewLimit: 2, dailyReviewLimit: 2, now: now)
    #expect(plan.cards.count <= 2)
    #expect(plan.cards.allSatisfy { $0.word.hasPrefix("paged") })
    #expect(plan.deferredCount >= 6)
  }

  @Test("按日有界投影只加载当天相关词条")
  @MainActor
  func todayProjectionLoadsOnlyActiveVocabularies() throws {
    let schema = Schema(versionedSchema: LearningSchemaV1.self)
    let container = try ModelContainer(
      for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)]
    )
    let context = container.mainContext
    let calendar = Calendar(identifier: .gregorian)
    let today = calendar.startOfDay(for: Date(timeIntervalSince1970: 1_800_000_000))
    let older = calendar.date(byAdding: .day, value: -1, to: today)!

    for index in 0..<30 {
      let word = Vocabulary(word: "proj\(index)", displayWord: "proj\(index)", createdAt: older, dueAt: older)
      context.insert(word)
      context.insert(Capture(
        surfaceForm: "proj\(index)", rawText: "proj\(index)",
        contextStatus: .wordOnly, captureMode: .manualInput,
        capturedAt: index < 3 ? today.addingTimeInterval(Double(index) * 60) : older,
        vocabulary: word
      ))
    }
    try context.save()

    let repository = VocabularyRepository(
      context: context, lexiconStore: try LexiconStore(inMemory: true),
      enabledLexiconDescriptorsProvider: { [] }, save: { true }
    )
    let active = repository.activityIDs(on: today, calendar: calendar)
    #expect(active.count == 3)
    let scoped = repository.fetchVocabularies(ids: Set(active.keys))
    #expect(scoped.count == 3)
    #expect(Set(scoped.map(\.word)) == ["proj0", "proj1", "proj2"])
  }

  @Test("被动捕获关闭时暂停轮询并在重新开启时恢复")
  @MainActor
  func passiveCapturePollingPauseAndResume() {
    let pasteboard = NSPasteboard.withUniqueName()
    defer { pasteboard.releaseGlobally() }
    let clipboard = Clipboard(pasteboard: pasteboard)
    defer { clipboard.stop() }
    clipboard.syncPolling(enabled: true)
    #expect(clipboard.isPollingActive)
    clipboard.syncPolling(enabled: false)
    #expect(!clipboard.isPollingActive)
    clipboard.syncPolling(enabled: true)
    #expect(clipboard.isPollingActive)
  }

  @Test("被动捕获监听复制、隔离内部回退且不误吞正常复制")
  @MainActor
  func passiveCaptureIsolatesFallbackWithoutSwallowingGenuineCopies() throws {
    let pasteboard = NSPasteboard.withUniqueName()
    defer { pasteboard.releaseGlobally() }

    let prevIgnoreEvents = Defaults[.ignoreEvents]
    let prevPassive = Defaults[.passiveClipboardCaptureEnabled]
    let prevSensitive = Defaults[.filterSensitiveInfo]
    let prevWhitelist = Defaults[.ignoreAllAppsExceptListed]
    let prevIgnoredApps = Defaults[.ignoredApps]
    Defaults[.ignoreEvents] = false
    Defaults[.passiveClipboardCaptureEnabled] = true
    Defaults[.filterSensitiveInfo] = true
    Defaults[.ignoreAllAppsExceptListed] = false
    Defaults[.ignoredApps] = []
    defer {
      Defaults[.ignoreEvents] = prevIgnoreEvents
      Defaults[.passiveClipboardCaptureEnabled] = prevPassive
      Defaults[.filterSensitiveInfo] = prevSensitive
      Defaults[.ignoreAllAppsExceptListed] = prevWhitelist
      Defaults[.ignoredApps] = prevIgnoredApps
    }

    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let activeApp = ClipboardSourceApp(bundleId: "com.apple.Safari", name: "Safari", pid: 101)
    let clipboard = Clipboard(
      pasteboard: pasteboard,
      sourceAppProvider: { activeApp },
      nowProvider: { now }
    )
    var events: [ClipboardTextEvent] = []
    clipboard.onNewCopy { events.append($0) }

    // 1. 普通复制会被捕获并归因到前台应用
    pasteboard.clearContents()
    try #require(pasteboard.setString("serendipity", forType: .string))
    clipboard.checkForChangesInPasteboard()
    #expect(events.map(\.text) == ["serendipity"])
    #expect(events.first?.sourceAppBundleId == "com.apple.Safari")

    // 2. 内部 ⌘C 回退期间写入与恢复过程不会泄漏给被动捕获；恢复后立即新复制不会被吞掉
    clipboard.isInternalCaptureInProgress = true
    pasteboard.clearContents()
    try #require(pasteboard.setString("internal-fallback", forType: .string))
    clipboard.checkForChangesInPasteboard()
    pasteboard.clearContents()
    try #require(pasteboard.setString("restored-snapshot", forType: .string))
    clipboard.syncChangeCount(to: pasteboard.changeCount)
    clipboard.isInternalCaptureInProgress = false
    clipboard.checkForChangesInPasteboard()
    #expect(events.count == 1)

    pasteboard.clearContents()
    try #require(pasteboard.setString("ephemeral", forType: .string))
    clipboard.checkForChangesInPasteboard()
    #expect(events.map(\.text) == ["serendipity", "ephemeral"])

    // 3. 若 ⌘C 回退超时且未产生任何写入，随后用户的真实复制不会被误抑制
    clipboard.isInternalCaptureInProgress = true
    clipboard.checkForChangesInPasteboard()
    clipboard.isInternalCaptureInProgress = false
    pasteboard.clearContents()
    try #require(pasteboard.setString("genuine user copy", forType: .string))
    clipboard.checkForChangesInPasteboard()
    #expect(events.map(\.text) == ["serendipity", "ephemeral", "genuine user copy"])
  }

  @Test("轮询前切换前台应用会冲刷未排除应用的复制并丢弃涉及排除应用的跨切换写入")
  @MainActor
  func passiveCaptureFlushesAllowedSwitchAndDiscardsExcludedSwitch() throws {
    let pasteboard = NSPasteboard.withUniqueName()
    defer { pasteboard.releaseGlobally() }

    let prevIgnoreEvents = Defaults[.ignoreEvents]
    let prevPassive = Defaults[.passiveClipboardCaptureEnabled]
    let prevWhitelist = Defaults[.ignoreAllAppsExceptListed]
    let prevIgnoredApps = Defaults[.ignoredApps]
    Defaults[.ignoreEvents] = false
    Defaults[.passiveClipboardCaptureEnabled] = true
    Defaults[.ignoreAllAppsExceptListed] = false
    Defaults[.ignoredApps] = ["com.apple.Notes"]
    defer {
      Defaults[.ignoreEvents] = prevIgnoreEvents
      Defaults[.passiveClipboardCaptureEnabled] = prevPassive
      Defaults[.ignoreAllAppsExceptListed] = prevWhitelist
      Defaults[.ignoredApps] = prevIgnoredApps
    }

    final class SourceAppBox {
      var app = ClipboardSourceApp(bundleId: "com.apple.Safari", name: "Safari", pid: 201)
    }
    let currentApp = SourceAppBox()
    let clipboard = Clipboard(
      pasteboard: pasteboard,
      sourceAppProvider: { currentApp.app }
    )
    var events: [ClipboardTextEvent] = []
    clipboard.onNewCopy { events.append($0) }

    // 1. 前后应用都未被排除时，快速切换前冲刷并归因到 Safari
    pasteboard.clearContents()
    try #require(pasteboard.setString("ubiquitous", forType: .string))
    currentApp.app = ClipboardSourceApp(bundleId: "com.apple.TextEdit", name: "TextEdit", pid: 202)
    clipboard.handleApplicationSwitch()
    #expect(events.count == 1)
    #expect(events.first?.text == "ubiquitous")
    #expect(events.first?.sourceAppBundleId == "com.apple.Safari")
    #expect(events.first?.sourceAppPID == 201)

    // 2. 切入已排除应用 Notes 且在切换通知滞后期间写入，绝不能借上一应用 TextEdit 身份放行
    pasteboard.clearContents()
    try #require(pasteboard.setString("copy from excluded Notes", forType: .string))
    currentApp.app = ClipboardSourceApp(bundleId: "com.apple.Notes", name: "Notes", pid: 203)
    clipboard.checkForChangesInPasteboard()
    #expect(events.count == 1)
  }

  @Test("关闭剪贴板监听后已入队的被动事件也会被跳过")
  @MainActor
  func captureCoordinatorSkipsPassiveEventWhenMonitoringDisabled() async {
    let prevIgnoreEvents = Defaults[.ignoreEvents]
    let prevPassive = Defaults[.passiveClipboardCaptureEnabled]
    Defaults[.ignoreEvents] = false
    Defaults[.passiveClipboardCaptureEnabled] = false
    defer {
      Defaults[.ignoreEvents] = prevIgnoreEvents
      Defaults[.passiveClipboardCaptureEnabled] = prevPassive
    }

    let event = RawCaptureEvent(
      rawText: "resilience",
      contextSentence: nil,
      contextStatus: .wordOnly,
      captureMode: .passiveClipboard,
      sourceAppBundleId: "com.apple.Safari",
      sourceAppName: "Safari",
      capturedAt: .now
    )
    let outcome = await CaptureCoordinator.shared.processRawEvent(event, sourcePID: nil)
    #expect(outcome == .skipped(.capturePaused))
  }

  @Test("Margin 外观工具：强调色深浅变体、hex 解析与 Margin 背景数学")
  @MainActor
  func marginAppearanceThemeHelpers() throws {
    // 强调色预设：9 色，每组深浅 variant 不同且均为合法 hex。
    #expect(LearningTheme.accentPresetSwatches.count == 9)
    #expect(Set(LearningTheme.accentPresetSwatches.map(\.id)).count == 9)
    #expect(Set(LearningTheme.accentPresetSwatches.map(\.nameKey)).count == 9)
    for swatch in LearningTheme.accentPresetSwatches {
      #expect(swatch.darkHex != swatch.lightHex)
      #expect(LearningTheme.hexString(from: LearningTheme.color(fromHex: swatch.darkHex)) == swatch.darkHex.uppercased())
      #expect(LearningTheme.hexString(from: LearningTheme.color(fromHex: swatch.lightHex)) == swatch.lightHex.uppercased())
    }

    // 预设强调色按画布明暗自动切换 variant；自定义颜色保持不变；空值回落默认。
    #expect(LearningTheme.resolvedAccentHex(requestedHex: "#49A3B0", isDarkCanvas: true) == "#49A3B0")
    #expect(LearningTheme.resolvedAccentHex(requestedHex: "#49A3B0", isDarkCanvas: false) == "#2F7F8C")
    #expect(LearningTheme.resolvedAccentHex(requestedHex: "#2F7F8C", isDarkCanvas: true) == "#49A3B0")
    #expect(LearningTheme.resolvedAccentHex(requestedHex: " #D4A359 ", isDarkCanvas: false) == "#9E6E24")
    #expect(LearningTheme.resolvedAccentHex(requestedHex: "#123456", isDarkCanvas: true) == "#123456")
    #expect(LearningTheme.resolvedAccentHex(requestedHex: "#123456", isDarkCanvas: false) == "#123456")
    #expect(LearningTheme.resolvedAccentHex(requestedHex: "  ", isDarkCanvas: false) == LearningTheme.defaultAccentHex)

    // 表面感知明暗：玻璃取独立明暗偏好，纯色取皮肤是否为浅色。
    #expect(LearningTheme.isLightBackdrop(surface: .glass, style: .darkPink, glassUsesLightAppearance: false) == false)
    #expect(LearningTheme.isLightBackdrop(surface: .glass, style: .darkPink, glassUsesLightAppearance: true) == true)
    #expect(LearningTheme.isLightBackdrop(surface: .solid, style: .darkPink, glassUsesLightAppearance: true) == false)
    #expect(LearningTheme.isLightBackdrop(surface: .solid, style: .integratedReading, glassUsesLightAppearance: false) == true)

    // hex 解析：6/8 位、缺省 #、大小写、非法回退。
    #expect(LearningTheme.hexString(from: LearningTheme.color(fromHex: "#49A3B0")) == "#49A3B0")
    #expect(LearningTheme.hexString(from: LearningTheme.color(fromHex: "49a3b0")) == "#49A3B0")
    #expect(LearningTheme.hexString(from: LearningTheme.color(fromHex: "#49A3B080")) == "#49A3B0")
    let translucent = LearningTheme.nsColor(fromHex: "#49A3B080")
    #expect(abs(translucent.redComponent - 73.0 / 255) < 0.001)
    #expect(abs(translucent.greenComponent - 163.0 / 255) < 0.001)
    #expect(abs(translucent.blueComponent - 176.0 / 255) < 0.001)
    #expect(abs(translucent.alphaComponent - 128.0 / 255) < 0.001)
    let invalid = LearningTheme.nsColor(fromHex: "#12ZZ")
    #expect(abs(invalid.redComponent - 30.0 / 255) < 0.001)
    #expect(abs(invalid.alphaComponent - 1.0) < 0.001)
    #expect(LearningTheme.hexString(from: LearningTheme.color(fromHex: "not-a-color")) == LearningTheme.defaultBackgroundTintHex)
    #expect(abs(LearningTheme.relativeLuminance(ofHex: "#FFFFFF") - 1.0) < 0.0001)
    #expect(abs(LearningTheme.relativeLuminance(ofHex: "#000000")) < 0.0001)
    #expect(abs(LearningTheme.relativeLuminance(ofHex: "bad", fallback: 0.42) - 0.42) < 0.0001)

    // Margin 背景默认值（Defaults 与 Theme 常量保持一致）。
    #expect(LearningTheme.defaultBackgroundBlur == 0.80)
    #expect(LearningTheme.defaultBackgroundOpacity == 0.35)
    #expect(LearningTheme.defaultBackgroundTintOpacity == 0.95)
    #expect(LearningTheme.marginDefaultWindowAlpha == 0.95)
    #expect(Defaults.Keys.learningWindowSurface.defaultValue == .glass)
    #expect(Defaults.Keys.learningBackgroundBlur.defaultValue == 0.80)
    #expect(Defaults.Keys.learningBackgroundOpacity.defaultValue == 0.35)
    #expect(Defaults.Keys.learningBackgroundTintOpacity.defaultValue == 0.95)
    #expect(LearningTheme.defaultAccentHex == "#49A3B0")
    #expect(LearningTheme.effectiveBackgroundTintOpacity(defaultOpacity: 0.95, newOpacity: 0.70) == 0.70)
    #expect(LearningTheme.effectiveBackgroundTintOpacity(defaultOpacity: 0.95, newOpacity: 1.5) == 1.0)
    #expect(LearningTheme.effectiveBackgroundTintOpacity(defaultOpacity: 0.95, newOpacity: -0.5) == 0.0)
    #expect(LearningTheme.effectiveBackgroundTintOpacity(defaultOpacity: 0.95, newOpacity: .nan) == 0.95)

    // 有效背景不透明度持久化回落：新键真实写入优先；否则旧键真实写入时沿用旧值；
    // 两键都未写入时回落到 0.95，而不是旧键注册默认值 0.35。
    let tintKey = Defaults.Keys.learningBackgroundTintOpacity
    let legacyKey = Defaults.Keys.learningBackgroundOpacity
    let preferencesSuite = tintKey.suite
    let preferencesSuiteName = Defaults.Keys.preferencesSuiteName
    let previousTint = preferencesSuite.persistentDomain(forName: preferencesSuiteName)?[tintKey.name]
    let previousLegacy = preferencesSuite.persistentDomain(forName: preferencesSuiteName)?[legacyKey.name]
    defer {
      if let previousTint {
        preferencesSuite.set(previousTint, forKey: tintKey.name)
      } else {
        tintKey.reset()
      }
      if let previousLegacy {
        preferencesSuite.set(previousLegacy, forKey: legacyKey.name)
      } else {
        legacyKey.reset()
      }
    }
    func isPersisted(_ key: Defaults._AnyKey) -> Bool {
      preferencesSuite.persistentDomain(forName: preferencesSuiteName)?[key.name] != nil
    }

    // 新键与旧键都真实写入：新键优先。
    Defaults[.learningBackgroundTintOpacity] = 0.72
    Defaults[.learningBackgroundOpacity] = 0.25
    #expect(isPersisted(tintKey))
    #expect(isPersisted(legacyKey))
    #expect(LearningTheme.effectiveBackgroundTintOpacity(newOpacity: nil) == 0.72)

    // 新键未写入、旧键已写入：沿用旧值。
    tintKey.reset()
    Defaults[.learningBackgroundOpacity] = 0.25
    #expect(!isPersisted(tintKey))
    #expect(isPersisted(legacyKey))
    #expect(LearningTheme.effectiveBackgroundTintOpacity(defaultOpacity: 0.95, newOpacity: nil) == 0.25)

    // 两键都未写入：回落默认 95%，不是旧键默认 35%。
    tintKey.reset()
    legacyKey.reset()
    #expect(!isPersisted(tintKey))
    #expect(!isPersisted(legacyKey))
    #expect(LearningTheme.effectiveBackgroundTintOpacity(defaultOpacity: 0.95, newOpacity: nil) == LearningTheme.defaultBackgroundTintOpacity)
    #expect(LearningTheme.effectiveBackgroundTintOpacity(newOpacity: nil) == LearningTheme.defaultBackgroundTintOpacity)
    #expect(LearningTheme.effectiveBackgroundTintOpacity(newOpacity: nil) != LearningTheme.defaultBackgroundOpacity)

    // 新键写入非有限值：若 UserDefaults 接受并持久化，则回落默认 95%。
    tintKey.reset()
    legacyKey.reset()
    Defaults[.learningBackgroundTintOpacity] = .nan
    if let storedNaN = preferencesSuite.persistentDomain(forName: preferencesSuiteName)?[tintKey.name] as? NSNumber,
       storedNaN.doubleValue.isNaN {
      #expect(LearningTheme.effectiveBackgroundTintOpacity(defaultOpacity: 0.95, newOpacity: nil) == LearningTheme.defaultBackgroundTintOpacity)
    }

    // 显式 newOpacity 覆盖仍优先于任一已写入键。
    Defaults[.learningBackgroundTintOpacity] = 0.72
    Defaults[.learningBackgroundOpacity] = 0.25
    #expect(isPersisted(tintKey))
    #expect(isPersisted(legacyKey))
    #expect(LearningTheme.effectiveBackgroundTintOpacity(defaultOpacity: 0.95, newOpacity: 0.60) == 0.60)

    // 连续滑块：模糊 / 不透明度裁剪到 0...1。
    #expect(LearningTheme.clampedBackgroundBlur(-0.5) == 0)
    #expect(LearningTheme.clampedBackgroundBlur(0.4) == 0.4)
    #expect(LearningTheme.clampedBackgroundBlur(1.5) == 1)
    #expect(LearningTheme.clampedBackgroundOpacity(-0.5) == 0)
    #expect(LearningTheme.clampedBackgroundOpacity(0.35) == 0.35)
    #expect(LearningTheme.clampedBackgroundOpacity(1.5) == 1)

    // 模糊强度线性映射 0...1。
    #expect(LearningTheme.glassBlurAlpha(-1) == 0)
    #expect(LearningTheme.glassBlurAlpha(0) == 0)
    #expect(abs(LearningTheme.glassBlurAlpha(0.5) - 0.5) < 0.0001)
    #expect(abs(LearningTheme.glassBlurAlpha(0.8) - 0.8) < 0.0001)
    #expect(LearningTheme.glassBlurAlpha(1.5) == 1)

    // 背后模糊仅在玻璃材质且模糊 > 0 时显示；背景色调深度不再隐藏毛玻璃本身。
    #expect(LearningTheme.shouldShowGlassBackdrop(surface: .glass, blur: 0.8, opacity: 0.35))
    #expect(LearningTheme.shouldShowGlassBackdrop(surface: .glass, blur: 0.2, opacity: 0))
    #expect(LearningTheme.shouldShowGlassBackdrop(surface: .glass, blur: 0.8, opacity: 1.0))
    #expect(!LearningTheme.shouldShowGlassBackdrop(surface: .solid, blur: 0.8, opacity: 0.35))
    #expect(!LearningTheme.shouldShowGlassBackdrop(surface: .glass, blur: 0, opacity: 0.35))
    #expect(!LearningTheme.shouldShowGlassBackdrop(surface: .glass, blur: -0.2, opacity: 0.35))

    // 背景色调层随不透明度联动：0% 完全透明，100% 为不透明画布底色。
    let clearGlassTint = try #require(NSColor(LearningTheme.backgroundGlassTintFill(isDark: true, opacity: 0)).usingColorSpace(.sRGB))
    #expect(abs(clearGlassTint.alphaComponent) < 0.001)
    let deepGlassTint = try #require(NSColor(LearningTheme.backgroundGlassTintFill(isDark: true, opacity: 0.7)).usingColorSpace(.sRGB))
    #expect(abs(deepGlassTint.alphaComponent - 0.7) < 0.001)
    let deepLightGlassTint = try #require(NSColor(LearningTheme.backgroundGlassTintFill(isDark: false, opacity: 1.5)).usingColorSpace(.sRGB))
    #expect(abs(deepLightGlassTint.alphaComponent - 1.0) < 0.001)

    // 自定义背景色启用时使用用户 hex，否则用明暗中性色。
    let customBase = LearningTheme.glassTintBaseColor(isDark: true, tintHex: "#1E2124", customTintEnabled: true)
    #expect(LearningTheme.hexString(from: customBase) == "#1E2124")
    let neutralBase = LearningTheme.glassTintBaseColor(isDark: true, tintHex: "#1E2124", customTintEnabled: false)
    #expect(LearningTheme.hexString(from: neutralBase) == "#252729")

    // Margin 只有一层着色：窗口 backgroundColor 始终透明，避免双层叠加。
    #expect(LearningTheme.glassCanvasNSColor(isDark: true, opacity: 0.7).alphaComponent == 0)
    #expect(LearningTheme.glassCanvasNSColor(isDark: false, opacity: 0).alphaComponent == 0)

    // 窗口模糊材质映射：深色 .hudWindow / 浅色 .contentBackground。
    #expect(LearningTheme.workspaceMaterial(isDark: true) == .hudWindow)
    #expect(LearningTheme.workspaceMaterial(isDark: false) == .contentBackground)

    // 纯色表面：Margin 精确颜色（深 #252729 / 浅 #FCFCFD；侧栏 #303437 / #F4F6F8），不透明。
    let solidDarkCanvas = try #require(NSColor(LearningTheme.solidCanvasBackground(isDark: true)).usingColorSpace(.sRGB))
    #expect(LearningTheme.hexString(from: LearningTheme.solidCanvasBackground(isDark: true)) == "#252729")
    #expect(abs(solidDarkCanvas.alphaComponent - 1.0) < 0.001)
    let solidLightCanvas = try #require(NSColor(LearningTheme.solidCanvasBackground(isDark: false)).usingColorSpace(.sRGB))
    #expect(LearningTheme.hexString(from: LearningTheme.solidCanvasBackground(isDark: false)) == "#FCFCFD")
    #expect(abs(solidLightCanvas.alphaComponent - 1.0) < 0.001)
    let solidDarkSidebar = try #require(NSColor(LearningTheme.solidSidebarBackground(isDark: true)).usingColorSpace(.sRGB))
    #expect(LearningTheme.hexString(from: LearningTheme.solidSidebarBackground(isDark: true)) == "#303437")
    #expect(abs(solidDarkSidebar.alphaComponent - 1.0) < 0.001)
    let solidLightSidebar = try #require(NSColor(LearningTheme.solidSidebarBackground(isDark: false)).usingColorSpace(.sRGB))
    #expect(LearningTheme.hexString(from: LearningTheme.solidSidebarBackground(isDark: false)) == "#F4F6F8")
    #expect(abs(solidLightSidebar.alphaComponent - 1.0) < 0.001)

    // 玻璃画布着色：深 #242628 / 浅 #FCFCFD，alpha 为裁剪后的不透明度。
    #expect(LearningTheme.hexString(from: LearningTheme.canvasGlassTint(isDark: true, opacity: 0.35)) == "#242628")
    #expect(LearningTheme.hexString(from: LearningTheme.canvasGlassTint(isDark: false, opacity: 0.35)) == "#FCFCFD")
    let canvasTint = try #require(NSColor(LearningTheme.canvasGlassTint(isDark: true, opacity: 0.35)).usingColorSpace(.sRGB))
    #expect(abs(canvasTint.alphaComponent - 0.35) < 0.001)
    let canvasTintClampedLow = try #require(NSColor(LearningTheme.canvasGlassTint(isDark: false, opacity: -0.5)).usingColorSpace(.sRGB))
    #expect(abs(canvasTintClampedLow.alphaComponent) < 0.001)
    let canvasTintClampedHigh = try #require(NSColor(LearningTheme.canvasGlassTint(isDark: true, opacity: 1.5)).usingColorSpace(.sRGB))
    #expect(abs(canvasTintClampedHigh.alphaComponent - 1.0) < 0.001)

    // 玻璃侧栏着色：深 #303437 / 浅 #F4F6F8，alpha = opacity <= 0 ? 0 : min(1, opacity + 0.04)。
    #expect(LearningTheme.hexString(from: LearningTheme.sidebarGlassTint(isDark: true, opacity: 0.35)) == "#303437")
    #expect(LearningTheme.hexString(from: LearningTheme.sidebarGlassTint(isDark: false, opacity: 0.35)) == "#F4F6F8")
    let sidebarTint = try #require(NSColor(LearningTheme.sidebarGlassTint(isDark: true, opacity: 0.35)).usingColorSpace(.sRGB))
    #expect(abs(sidebarTint.alphaComponent - 0.39) < 0.001)
    let sidebarTintZero = try #require(NSColor(LearningTheme.sidebarGlassTint(isDark: false, opacity: 0)).usingColorSpace(.sRGB))
    #expect(abs(sidebarTintZero.alphaComponent) < 0.001)
    let sidebarTintNegative = try #require(NSColor(LearningTheme.sidebarGlassTint(isDark: true, opacity: -0.2)).usingColorSpace(.sRGB))
    #expect(abs(sidebarTintNegative.alphaComponent) < 0.001)
    let sidebarTintNearOne = try #require(NSColor(LearningTheme.sidebarGlassTint(isDark: true, opacity: 0.98)).usingColorSpace(.sRGB))
    #expect(abs(sidebarTintNearOne.alphaComponent - 1.0) < 0.001)
    let sidebarTintClampedHigh = try #require(NSColor(LearningTheme.sidebarGlassTint(isDark: false, opacity: 1.5)).usingColorSpace(.sRGB))
    #expect(abs(sidebarTintClampedHigh.alphaComponent - 1.0) < 0.001)

    // 表面令牌：玻璃模式使用克制的半透明微明度差浮层（既有填充但不实底）；纯色模式保留实色与分层。
    let previousSurface = Defaults[.learningWindowSurface]
    let previousStyle = Defaults[.learningVisualStyle]
    defer {
      Defaults[.learningWindowSurface] = previousSurface
      Defaults[.learningVisualStyle] = previousStyle
    }

    Defaults[.learningWindowSurface] = .glass
    Defaults[.learningVisualStyle] = .darkPink
    #expect(!LearningTheme.hasOpaqueSurface(.glass))
    #expect(!LearningTheme.hasOpaqueWindow(.glass))
    for color in [
      LearningTheme.surfaceFill(for: .darkPink),
      LearningTheme.sidebarSurfaceFill,
      LearningTheme.surfaceCardFill(for: .darkPink),
      LearningTheme.cardSurfaceFill(for: .darkPink),
      LearningTheme.controlSurfaceFill(for: .darkPink),
      LearningTheme.controlSurfaceFill(for: .darkPink, isHovered: true),
      LearningTheme.glassCardFill(for: .darkPink),
      LearningTheme.glassControlFill(for: .darkPink, isHovered: true),
      LearningTheme.nestedSurfaceFill(for: .darkPink),
      LearningTheme.nestedSurfaceFill(for: .darkPink, isHovered: true)
    ] {
      let resolved = try #require(NSColor(color).usingColorSpace(.sRGB))
      #expect(resolved.alphaComponent > 0.02 && resolved.alphaComponent < 0.12)
    }

    Defaults[.learningWindowSurface] = .solid
    Defaults[.learningVisualStyle] = .darkPink
    #expect(LearningTheme.hasOpaqueSurface(.solid))
    #expect(LearningTheme.hasOpaqueWindow(.solid))
    let solidCanvas = try #require(NSColor(LearningTheme.surfaceFill(for: .darkPink)).usingColorSpace(.sRGB))
    #expect(abs(solidCanvas.alphaComponent - 1.0) < 0.001)
    let solidSidebar = try #require(NSColor(LearningTheme.sidebarSurfaceFill).usingColorSpace(.sRGB))
    #expect(abs(solidSidebar.alphaComponent - 1.0) < 0.001)
    let solidCard = try #require(NSColor(LearningTheme.cardSurfaceFill(for: .darkPink)).usingColorSpace(.sRGB))
    #expect(abs(solidCard.alphaComponent - 1.0) < 0.001)
    let solidControl = try #require(NSColor(LearningTheme.controlSurfaceFill(for: .darkPink, isHovered: true)).usingColorSpace(.sRGB))
    #expect(solidControl.alphaComponent > 0.05)
    let solidNested = try #require(NSColor(LearningTheme.nestedSurfaceFill(for: .darkPink, isHovered: true)).usingColorSpace(.sRGB))
    #expect(solidNested.alphaComponent > 0.05)

    // 统一画布背景：玻璃模式侧栏/列表/详情均透明透出根部唯一背景，纯色模式全部与主画布同色。
    func alpha(_ color: Color) throws -> CGFloat {
      try #require(NSColor(color).usingColorSpace(.sRGB)).alphaComponent
    }
    #expect(
      LearningTheme.hexString(from: LearningTheme.sidebarBackground(for: .darkPink))
        == LearningTheme.hexString(from: LearningTheme.detailCanvasBackground(for: .darkPink))
    )
    Defaults[.learningWindowSurface] = .glass
    Defaults[.learningVisualStyle] = .darkPink
    #expect(abs(try alpha(LearningTheme.sidebarBackground(for: .darkPink))) < 0.001)
    #expect(abs(try alpha(LearningTheme.listColumnBackground(for: .darkPink))) < 0.001)
    #expect(abs(try alpha(LearningTheme.detailCanvasBackground(for: .darkPink))) < 0.001)

    Defaults[.learningWindowSurface] = .solid
    let expectedSolidHexes: [(LearningVisualStyle, String)] = [
      (LearningVisualStyle.darkPink, "#252729"),
      (LearningVisualStyle.integratedReading, "#FCFCFD")
    ]
    for (style, expectedHex) in expectedSolidHexes {
      Defaults[.learningVisualStyle] = style
      let sidebarHex = LearningTheme.hexString(from: LearningTheme.sidebarBackground(for: style))
      #expect(sidebarHex == expectedHex)
      #expect(LearningTheme.hexString(from: LearningTheme.listColumnBackground(for: style)) == expectedHex)
      #expect(LearningTheme.hexString(from: LearningTheme.detailCanvasBackground(for: style)) == expectedHex)
      #expect(abs(try alpha(LearningTheme.sidebarBackground(for: style)) - 1.0) < 0.001)
    }
  }

  @Test("自定义强调色按当前皮肤解析并随深浅背景切换 variant")
  @MainActor
  func customAccentResolvesPerStyle() {
    let previousHex = Defaults[.learningAccentHex]
    let previousEnabled = Defaults[.learningCustomAccentEnabled]
    let previousSurface = Defaults[.learningWindowSurface]
    defer {
      Defaults[.learningAccentHex] = previousHex
      Defaults[.learningCustomAccentEnabled] = previousEnabled
      Defaults[.learningWindowSurface] = previousSurface
    }

    // 纯色材质下明暗基调由皮肤决定（.darkPink → 深色，.integratedReading → 浅色）。
    Defaults[.learningWindowSurface] = .solid

    Defaults[.learningCustomAccentEnabled] = false
    Defaults[.learningAccentHex] = "#123456"
    #expect(LearningTheme.activeAccentHex(for: .darkPink) == nil)
    #expect(LearningTheme.hexString(from: LearningTheme.primaryAccent(for: .darkPink)) == "#49A3B0")
    #expect(LearningTheme.hexString(from: LearningTheme.primaryAccent(for: .integratedReading)) == "#2F7F8C")

    Defaults[.learningCustomAccentEnabled] = true
    Defaults[.learningAccentHex] = "#49A3B0"
    #expect(LearningTheme.activeAccentHex(for: .darkPink) == "#49A3B0")
    #expect(LearningTheme.activeAccentHex(for: .integratedReading) == "#2F7F8C")
    #expect(LearningTheme.hexString(from: LearningTheme.primaryAccent(for: .darkPink)) == "#49A3B0")
    #expect(LearningTheme.hexString(from: LearningTheme.primaryAccent(for: .integratedReading)) == "#2F7F8C")

    Defaults[.learningAccentHex] = "#123456"
    #expect(LearningTheme.activeAccentHex(for: .darkPink) == "#123456")
    #expect(LearningTheme.activeAccentHex(for: .integratedReading) == "#123456")
    #expect(LearningTheme.hexString(from: LearningTheme.primaryAccent(for: .integratedReading)) == "#123456")
  }

  @Test("枚举 rawValue 保持英文稳定值，导航顺序与快捷键编号固定")
  @MainActor
  func enumRawValuesAndNavigationOrderingAreStable() {
    #expect(SettingsV2Tab.allCases.map(\.rawValue) == ["general", "capture", "learning", "reviewAndData"])
    #expect(VocabularyFilter.allCases.map(\.rawValue) == ["all", "unmatched", "due", "matched", "mastered"])
    #expect(VocabularySortOption.allCases.map(\.rawValue) == ["recent", "encounters", "dueDate", "alphabetical"])
    #expect(VocabularyDateMode.allCases.map(\.rawValue) == ["byDay", "all"])
    #expect(IntegratedReadingDetailTab.allCases.map(\.rawValue) == ["words", "examples", "archive"])
    #expect(BatchExtractScope.allCases.map(\.rawValue) == ["currentScope", "allHistory"])
    #expect(StatisticsActivityPeriod.allCases.map(\.rawValue) == ["today", "month", "lastSevenDays"])
    #expect(SpeechAccent.allCases.map(\.rawValue) == ["us", "uk"])
    #expect(LearningVisualStyle.allCases.map(\.rawValue) == ["obsidianJade", "auroraPinkGlass", "integratedReading"])
    #expect(Set(LearningWindowSurface.allCases.map(\.rawValue)) == ["glass", "solid"])
    #expect(LearningWindowSurface.allCases.count == 2)
    #expect(
      SidebarBottomWidget.allCases.map(\.rawValue)
        == ["dailyStudyGoal", "streak", "reviewSummary", "currentWordbook"]
    )
    #expect(Defaults.Keys.sidebarBottomWidgets.defaultValue == [.dailyStudyGoal])
    #expect(SidebarBottomWidget.dailyStudyGoal.displayName == NSLocalizedString("Today's Goal", comment: ""))
    #expect(SidebarBottomWidget.streak.displayName == NSLocalizedString("Study Streak", comment: ""))
    #expect(SidebarBottomWidget.reviewSummary.displayName == NSLocalizedString("Today's To-Do", comment: ""))
    #expect(SidebarBottomWidget.currentWordbook.displayName == NSLocalizedString("Current Wordbook", comment: ""))

    #expect(MainNavigationSection.allCases.map(\.rawValue) == ["vocabulary", "newWords", "dailyReview", "lexicons", "statistics", "settings"])
    #expect(MainNavigationSection.allCases.map(\.shortcutNumber) == [1, 2, 3, 4, 5, 6])
    #expect(MainNavigationSection.allCases.map(\.studyTrackingIdentifier) == ["词汇库", "今日新词", "日常复习", "词库管理", "学习统计", "偏好设置"])
    #expect(MainNavigationSection.SidebarGroup.learningFlow.sections == [.vocabulary, .wordbook, .review])
    #expect(MainNavigationSection.SidebarGroup.resources.sections == [.lexicons])

    #expect(SpeechAccent.resolve("us") == .us)
    #expect(SpeechAccent.resolve("uk") == .uk)
    #expect(SpeechAccent.resolve("en-US") == .us)
    #expect(SpeechAccent.resolve("en-gb") == .uk)
    #expect(SpeechAccent.resolve("fr-FR") == nil)
    #expect(SpeechAccent.us.languageCode == "en-US")
    #expect(SpeechAccent.uk.languageCode == "en-GB")
  }

  @Test("侧栏底部组件偏好支持多选、按固定顺序规范化并在本地持久化")
  @MainActor
  func sidebarBottomWidgetPreferencePersistsLocally() {
    let key = Defaults.Keys.sidebarBottomWidgets
    let preferencesSuite = key.suite
    let preferencesSuiteName = Defaults.Keys.preferencesSuiteName
    let previousStored = preferencesSuite.persistentDomain(forName: preferencesSuiteName)?[key.name]
    let previousLegacy = preferencesSuite.string(forKey: "sidebarBottomWidget")
    defer {
      if let previousStored {
        preferencesSuite.set(previousStored, forKey: key.name)
      } else {
        key.reset()
      }
      if let previousLegacy {
        preferencesSuite.set(previousLegacy, forKey: "sidebarBottomWidget")
      } else {
        preferencesSuite.removeObject(forKey: "sidebarBottomWidget")
      }
    }

    key.reset()
    #expect(Defaults[.sidebarBottomWidgets] == [.dailyStudyGoal])
    #expect(Defaults[.sidebarBottomWidgets] == key.defaultValue)

    // 一次可勾选多张卡片，展示顺序始终按枚举固定顺序，与勾选先后无关。
    Defaults[.sidebarBottomWidgets] = [.currentWordbook, .reviewSummary, .dailyStudyGoal, .reviewSummary]
    let stored = preferencesSuite.persistentDomain(forName: preferencesSuiteName)?[key.name] as? [String]
    #expect(stored == ["currentWordbook", "reviewSummary", "dailyStudyGoal", "reviewSummary"])
    #expect(
      SidebarBottomWidget.normalized(Defaults[.sidebarBottomWidgets])
        == [.dailyStudyGoal, .reviewSummary, .currentWordbook]
    )

    // 空数组表示不显示任何卡片（隐藏侧栏底部组件）。
    Defaults[.sidebarBottomWidgets] = []
    #expect(SidebarBottomWidget.normalized(Defaults[.sidebarBottomWidgets]).isEmpty)
    key.reset()
    #expect(Defaults[.sidebarBottomWidgets] == [.dailyStudyGoal])

    // 旧版单选键迁移：隐藏 -> 空数组，单卡 -> 对应数组，未知值回落默认。
    preferencesSuite.removeObject(forKey: key.name)
    preferencesSuite.set("hidden", forKey: "sidebarBottomWidget")
    Defaults.Keys.migrateLegacySidebarBottomWidgetIfNeeded()
    #expect(Defaults[.sidebarBottomWidgets].isEmpty)
    #expect(preferencesSuite.object(forKey: "sidebarBottomWidget") == nil)

    preferencesSuite.removeObject(forKey: key.name)
    preferencesSuite.set("reviewSummary", forKey: "sidebarBottomWidget")
    Defaults.Keys.migrateLegacySidebarBottomWidgetIfNeeded()
    #expect(Defaults[.sidebarBottomWidgets] == [.reviewSummary])

    #expect(SidebarBottomWidget.migratedSelection(fromLegacyRawValue: nil) == [.dailyStudyGoal])
    #expect(SidebarBottomWidget.migratedSelection(fromLegacyRawValue: "unknown-widget") == [.dailyStudyGoal])
    #expect(SidebarBottomWidget(rawValue: "hidden") == nil)
    #expect(SidebarBottomWidget(rawValue: "unknown-widget") == nil)
  }

  @Test("语音偏好在本地持久化并随系统语音切换同步口音")
  @MainActor
  func speechPreferencesPersistLocally() {
    let service = SpeechSynthesizerService.shared
    defer {
      service.setPreferredAccent(.us)
      service.setPreferredVoice(nil)
    }

    service.setPreferredAccent(.us)
    service.setPreferredVoice(nil)
    #expect(Defaults[.speechAccent] == .us)
    #expect(Defaults[.speechVoiceIdentifier] == nil)

    service.setPreferredAccent(.uk)
    #expect(Defaults[.speechAccent] == .uk)
    #expect(service.preferredAccent == .uk)

    if let voice = SpeechSynthesizerService.availableVoices().first(where: { $0.language.hasPrefix("en-US") }) {
      service.setPreferredVoice(voice.identifier)
      #expect(Defaults[.speechVoiceIdentifier] == voice.identifier)
      #expect(service.preferredAccent == .us)

      service.setPreferredAccent(.uk)
      #expect(service.preferredVoiceIdentifier == nil)
      #expect(Defaults[.speechVoiceIdentifier] == nil)
    }

    let names = ["Daniel", "Samantha", "Karen", "Moira", "Rishi", "Tessa", "Fred"]
    let isKnownSystemVoice = SpeechSynthesizerService.availableVoices().allSatisfy { voice in
      voice.language.hasPrefix("en") && !names.isEmpty
    }
    #expect(isKnownSystemVoice)
  }

  @Test("CLI INSTALL.json 解析完整与可选字段")
  func cliInstallMetadataParsesValidAndOptionalFields() throws {
    let full = Data("""
    {
      "name": "ric",
      "version": "0.2.4",
      "prefix": "/Users/test/.local",
      "binary": "ric",
      "resourceBundle": "ric_RiC.bundle",
      "installedAt": "2026-12-19T00:00:00Z"
    }
    """.utf8)
    let parsed = try #require(CLIInstallMetadata.parse(full))
    #expect(parsed.name == "ric")
    #expect(parsed.version == "0.2.4")
    #expect(parsed.prefix == "/Users/test/.local")
    #expect(parsed.binary == "ric")
    #expect(parsed.resourceBundle == "ric_RiC.bundle")
    #expect(parsed.installedAt == "2026-12-19T00:00:00Z")

    let minimal = Data("""
    {"name":"ric","version":"0.2.4","prefix":"/tmp/ric"}
    """.utf8)
    let minimalParsed = try #require(CLIInstallMetadata.parse(minimal))
    #expect(minimalParsed.name == "ric")
    #expect(minimalParsed.version == "0.2.4")
    #expect(minimalParsed.prefix == "/tmp/ric")
    #expect(minimalParsed.binary == nil)
    #expect(minimalParsed.resourceBundle == nil)
    #expect(minimalParsed.installedAt == nil)
  }

  @Test("CLI INSTALL.json 拒绝缺失字段、错误名称与损坏 JSON")
  func cliInstallMetadataRejectsInvalidInput() {
    #expect(CLIInstallMetadata.parse(Data("{\"name\":\"ric\",\"prefix\":\"/tmp/ric\"}".utf8)) == nil)
    #expect(CLIInstallMetadata.parse(Data("{\"name\":\"ric\",\"version\":\"\",\"prefix\":\"/tmp/ric\"}".utf8)) == nil)
    let invalidNameJSON = Data(
      "{\"name\":\"other\",\"version\":\"0.2.4\",\"prefix\":\"/tmp/ric\"}".utf8
    )
    #expect(CLIInstallMetadata.parse(invalidNameJSON) == nil)
    #expect(CLIInstallMetadata.parse(Data("{not json".utf8)) == nil)
    #expect(CLIInstallMetadata.parse(Data("[]".utf8)) == nil)
  }

  @Test("CLI 推导受管与未受管安装状态")
  func cliInstallationDerivesManagedAndUnmanagedState() throws {
    let metadata = Data("""
    {
      "name": "ric",
      "version": "0.2.4",
      "prefix": "/Users/test/.local",
      "binary": "ric",
      "resourceBundle": "ric_RiC.bundle",
      "installedAt": "2026-12-19T00:00:00Z"
    }
    """.utf8)

    let managed = CLIIntegration.deriveInstallation(
      executablePath: "/Users/test/.local/bin/ric",
      resolvedBinaryPath: "/Users/test/.local/bin/ric",
      metadataPath: "/Users/test/.local/share/ric/INSTALL.json",
      metadataData: metadata,
      observedVersion: "0.2.3",
      skillPath: nil,
      skillExists: true,
      appVersion: "0.2.4"
    )
    #expect(managed.kind == .managed)
    #expect(managed.prefix == "/Users/test/.local")
    #expect(managed.version == "0.2.4")
    #expect(managed.installedAt == "2026-12-19T00:00:00Z")
    #expect(managed.resolvedBinaryPath == "/Users/test/.local/bin/ric")
    #expect(managed.metadataPath == "/Users/test/.local/share/ric/INSTALL.json")
    #expect(managed.skillPath == "/Users/test/.local/share/ric/SKILL.md")
    #expect(managed.skillExists)
    #expect(managed.versionComparison == .matches)

    let customSkill = CLIIntegration.deriveInstallation(
      executablePath: "/Users/test/.local/bin/ric",
      resolvedBinaryPath: "/Users/test/.local/bin/ric",
      metadataPath: "/Users/test/.local/share/ric/INSTALL.json",
      metadataData: metadata,
      observedVersion: "0.2.4",
      skillPath: "/custom/ric/SKILL.md",
      skillExists: false,
      appVersion: "0.2.4"
    )
    #expect(customSkill.kind == .managed)
    #expect(customSkill.skillPath == "/custom/ric/SKILL.md")
    #expect(!customSkill.skillExists)

    let unmanaged = CLIIntegration.deriveInstallation(
      executablePath: "/opt/homebrew/bin/ric",
      resolvedBinaryPath: "/opt/homebrew/bin/ric",
      metadataPath: nil,
      metadataData: nil,
      observedVersion: "0.2.4",
      skillPath: nil,
      skillExists: false,
      appVersion: "0.2.4"
    )
    #expect(unmanaged.kind == .unmanaged)
    #expect(unmanaged.prefix == "/opt/homebrew")
    #expect(unmanaged.version == "0.2.4")
    #expect(unmanaged.installedAt == nil)
    #expect(unmanaged.metadataPath == nil)
    #expect(unmanaged.versionComparison == .matches)

    let corruptMetadata = CLIIntegration.deriveInstallation(
      executablePath: "/Users/test/.local/bin/ric",
      resolvedBinaryPath: "/Users/test/.local/bin/ric",
      metadataPath: nil,
      metadataData: Data("{not json".utf8),
      observedVersion: "0.2.3",
      skillPath: nil,
      skillExists: false,
      appVersion: "0.2.4"
    )
    #expect(corruptMetadata.kind == .unmanaged)
    #expect(corruptMetadata.prefix == "/Users/test/.local")
    #expect(corruptMetadata.version == "0.2.3")
    #expect(corruptMetadata.installedAt == nil)
    #expect(corruptMetadata.versionComparison == .differs(installed: "0.2.3", app: "0.2.4"))
  }

  @Test("CLI 版本比较识别一致、差异与未知")
  func cliVersionComparisonHandlesMatchesDiffersUnknown() {
    #expect(CLIIntegration.deriveVersionComparison(installed: "0.2.4", appVersion: "0.2.4") == .matches)
    #expect(
      CLIIntegration.deriveVersionComparison(installed: "0.2.3", appVersion: "0.2.4")
        == .differs(installed: "0.2.3", app: "0.2.4")
    )
    #expect(CLIIntegration.deriveVersionComparison(installed: nil, appVersion: "0.2.4") == .unknown)
    #expect(CLIIntegration.deriveVersionComparison(installed: "0.2.4", appVersion: nil) == .unknown)
    #expect(CLIIntegration.deriveVersionComparison(installed: "not-a-version", appVersion: "0.2.4") == .unknown)
  }

  @Test("CLI doctor 信封解析成功、失败与非法输入")
  func cliDoctorEnvelopeParsesSuccessFailureAndInvalid() {
    let successJSON = Data("""
    {"ok":true,"command":"doctor","data":{"initialized":true,"valid":true,"learningValid":true,\
    "lexiconValid":true,"learningSchemaVersion":"1.0.0","lexiconSchemaVersion":1,\
    "vocabularyCount":12,"warnings":["lock held"],"writeLockHeld":true}}
    """.utf8)
    switch CLIIntegration.parseDoctorEnvelope(successJSON) {
    case .success(let envelope):
      #expect(envelope.ok)
      #expect(envelope.command == "doctor")
      let data = envelope.data
      #expect(data?.initialized == true)
      #expect(data?.valid == true)
      #expect(data?.learningValid == true)
      #expect(data?.lexiconValid == true)
      #expect(data?.learningSchemaVersion == "1.0.0")
      #expect(data?.lexiconSchemaVersion == 1)
      #expect(data?.vocabularyCount == 12)
      #expect(data?.warnings == ["lock held"])
      #expect(data?.writeLockHeld == true)
      #expect(data?.dataDirectory == nil)
      #expect(data?.learningDatabasePath == nil)
      #expect(data?.captureCount == nil)
      #expect(data?.learningProblem == nil)
      #expect(data?.lexiconProblem == nil)
      #expect(data?.dataDirectoryExists == nil)
      #expect(data?.pendingLexiconTransitions == nil)
      #expect(envelope.error == nil)
    case .invalid(let message):
      Issue.record("合法 doctor 信封不应解析失败：\(message)")
    }

    let failureJSON = Data("""
    {"ok":false,"command":"doctor","error":{"code":"DATABASE_NOT_INITIALIZED",\
    "message":"Database is not initialized","hint":"Run ric init"}}
    """.utf8)
    switch CLIIntegration.parseDoctorEnvelope(failureJSON) {
    case .success(let envelope):
      #expect(!envelope.ok)
      #expect(envelope.command == "doctor")
      #expect(envelope.data == nil)
      #expect(envelope.error?.code == "DATABASE_NOT_INITIALIZED")
      #expect(envelope.error?.message == "Database is not initialized")
      #expect(envelope.error?.hint == "Run ric init")
    case .invalid(let message):
      Issue.record("失败 doctor 信封仍应是可解析的信封：\(message)")
    }

    let invalidPayloads = [
      "not json",
      "[]",
      "{\"command\":\"doctor\",\"data\":{}}"
    ]
    for raw in invalidPayloads {
      switch CLIIntegration.parseDoctorEnvelope(Data(raw.utf8)) {
      case .invalid:
        break
      case .success(let envelope):
        Issue.record("非法 doctor 输出不应解析成功：\(raw) -> \(envelope)")
      }
    }
  }

  @Test("CLI PATH 辅助函数去重、展开与目录匹配")
  func cliPathHelpersDeduplicateExpandAndMatch() {
    #expect(CLIIntegration.deduplicatedPathEntries("/a:/b::/a:/c/") == ["/a", "/b", "/c/"])
    #expect(CLIIntegration.deduplicatedPathEntries(" /a : /b :/a: ") == ["/a", "/b"])
    #expect(CLIIntegration.expandPathEntry("~/.local/bin", homeDirectory: "/Users/test") == "/Users/test/.local/bin")
    #expect(
      CLIIntegration.isDirectoryOnPath(
        "/Users/test/.local/bin",
        pathValue: "/usr/bin:/Users/test/.local/bin/:/bin",
        homeDirectory: "/Users/test"
      )
    )
    #expect(
      CLIIntegration.isDirectoryOnPath(
        "~/.local/bin",
        pathValue: "/opt/homebrew/bin:~/.local/bin",
        homeDirectory: "/Users/test"
      )
    )
    #expect(
      !CLIIntegration.isDirectoryOnPath(
        "/Users/test/.local/bin",
        pathValue: "/usr/bin:/bin",
        homeDirectory: "/Users/test"
      )
    )
    #expect(
      !CLIIntegration.isDirectoryOnPath(
        "/Users/test/.local/bin",
        pathValue: "/usr/bin:/Users/test/.local/bin-extra",
        homeDirectory: "/Users/test"
      )
    )
  }

  @Test("CLI 候选可执行路径保持顺序且不重复")
  func cliCandidateExecutablePathsRespectOrderAndUniqueness() {
    let candidates = CLIIntegration.candidateExecutablePaths(
      homeDirectory: "/Users/test",
      pathValue: "/usr/bin:/Users/test/.local/bin:/usr/bin:/opt/homebrew/bin"
    )
    #expect(
      Array(candidates.prefix(3)) == [
        "/Users/test/.local/bin/ric",
        "/opt/homebrew/bin/ric",
        "/usr/local/bin/ric"
      ]
    )
    #expect(candidates.contains("/usr/bin/ric"))
    #expect(Set(candidates).count == candidates.count)
    #expect(candidates.allSatisfy { $0.hasSuffix("/ric") })
  }

  @Test("CLI 二进制版本解析与前缀推断")
  func cliBinaryVersionParsingAndPrefixInference() {
    #expect(CLIIntegration.parseBinaryVersion("ric 0.2.4\n") == "0.2.4")
    #expect(CLIIntegration.parseBinaryVersion("0.2.4") == "0.2.4")
    #expect(CLIIntegration.parseBinaryVersion("ric version unknown") == nil)
    #expect(CLIIntegration.parseBinaryVersion("") == nil)

    #expect(CLIIntegration.inferPrefix(fromExecutablePath: "/Users/test/.local/bin/ric") == "/Users/test/.local")
    #expect(CLIIntegration.inferPrefix(fromExecutablePath: "/opt/homebrew/bin/ric") == "/opt/homebrew")
    #expect(CLIIntegration.inferPrefix(fromExecutablePath: "/Applications/ric") == nil)
  }

  @Test("CLI 安装、升级、卸载、诊断与 PATH 导出命令模板")
  func cliCommandTemplatesMatchScriptsAndFlags() {
    #expect(CLIIntegration.installCommand() == "scripts/install-ric-cli.sh")
    #expect(CLIIntegration.upgradeCommand() == "scripts/install-ric-cli.sh")
    #expect(CLIIntegration.uninstallCommand() == "scripts/uninstall-ric-cli.sh")

    let doctor = CLIIntegration.doctorCommand(executablePath: "/Users/test/.local/bin/ric")
    #expect(doctor.contains("doctor --json"))

    let exportCommand = CLIIntegration.pathExportCommand(
      binDirectory: "$HOME/.local/bin",
      homeDirectory: "/Users/test"
    )
    #expect(exportCommand.contains("export PATH="))
    #expect(exportCommand.contains("$HOME/.local/bin"))
  }

  @Test("菜单栏最近捕获：来源去重与副标题优先级")
  func recentCapturePresentationDeduplicatesSourceAndPrioritizesSubtitle() {
    // 来源应用与命中词库同名（中英/大小写/首尾空白差异）时只显示一处。
    let sameSource = RecentCapturePresentation(
      word: "ambiguous",
      sourceAppName: "  大学英语六级 (CET-6) ",
      matchedLexiconName: "大学英语六级 (CET-6)",
      meaning: "adj. 模棱两可的",
      contextSentence: "The clause remained ambiguous."
    )
    #expect(sameSource.word == "ambiguous")
    #expect(sameSource.lexiconName == "大学英语六级 (CET-6)")
    #expect(sameSource.sourceAppName == nil)
    #expect(sameSource.subtitle == "adj. 模棱两可的")
    #expect(sameSource.isPlaceholderSubtitle == false)

    let caseInsensitive = RecentCapturePresentation(
      word: "resilient",
      sourceAppName: "cet-6 (college english test band 6)",
      matchedLexiconName: "CET-6 (College English Test Band 6)",
      meaning: nil,
      contextSentence: "Local ecosystems proved resilient."
    )
    #expect(caseInsensitive.lexiconName == "CET-6 (College English Test Band 6)")
    #expect(caseInsensitive.sourceAppName == nil)

    // 应用与词库不同：只展示一个优先级来源徽章；副标题释义优先于原句，清理换行。
    let meaningFirst = RecentCapturePresentation(
      word: "ephemeral",
      sourceAppName: "Safari",
      matchedLexiconName: "IELTS Core Vocabulary (IELTS)",
      meaning: "adj. 短暂的，\n转瞬即逝的",
      contextSentence: "The beauty of cherry blossoms is ephemeral."
    )
    #expect(meaningFirst.lexiconName == "IELTS Core Vocabulary (IELTS)")
    #expect(meaningFirst.sourceAppName == "Safari")
    #expect(meaningFirst.subtitle == "adj. 短暂的， 转瞬即逝的")
    #expect(meaningFirst.isPlaceholderSubtitle == false)

    // 释义缺失：回退到原句；空释义不视为有效释义。
    let sentenceFallback = RecentCapturePresentation(
      word: "serendipity",
      sourceAppName: "Safari",
      matchedLexiconName: nil,
      meaning: "   \n  ",
      contextSentence: "Finding that edition was pure\nserendipity."
    )
    #expect(sentenceFallback.lexiconName == nil)
    #expect(sentenceFallback.sourceAppName == "Safari")
    #expect(sentenceFallback.subtitle == "Finding that edition was pure serendipity.")
    #expect(sentenceFallback.isPlaceholderSubtitle == false)

    // 均缺失：使用弱化占位文案；空白来源不生成徽章。
    let placeholder = RecentCapturePresentation(
      word: "verisimilitude",
      sourceAppName: "  ",
      matchedLexiconName: nil,
      meaning: nil,
      contextSentence: "  "
    )
    #expect(placeholder.lexiconName == nil)
    #expect(placeholder.sourceAppName == nil)
    #expect(placeholder.subtitle == NSLocalizedString("No definition yet", comment: ""))
    #expect(placeholder.isPlaceholderSubtitle == true)
  }

  @Test("菜单栏最近捕获：内置词库折叠为短徽章且不改变既有字段")
  func recentCaptureShortLexiconBadge() {
    let presentation = RecentCapturePresentation(
      word: "frequency",
      sourceAppName: "Safari",
      matchedLexiconName: "CET-6 (College English Test Band 6)",
      meaning: "n. 频率，频数",
      contextSentence: nil
    )
    // 既有 lexiconName 语义保持不变，短名仅在展示层派生。
    #expect(presentation.lexiconName == "CET-6 (College English Test Band 6)")
    #expect(presentation.lexiconBadge == "CET-6")
    #expect(RecentCapturePresentation.shortLexiconBadge(for: "大学英语六级 (CET-6)") == "CET-6")
    #expect(RecentCapturePresentation.shortLexiconBadge(for: "  CET4 ") == "CET-4")
    #expect(RecentCapturePresentation.shortLexiconBadge(for: "My Local Deck (Custom)") == "Custom")
    #expect(RecentCapturePresentation.shortLexiconBadge(for: "My Local Deck") == "My Local Deck")
    #expect(RecentCapturePresentation.shortLexiconBadge(for: "   ") == "   ")
  }

  @Test("菜单栏今日待复习与侧栏角标同一 DailyReviewPlan 口径")
  @MainActor
  func menuBarTodayDueMatchesDailyReviewPlan() throws {
    let schema = Schema(versionedSchema: LearningSchemaV1.self)
    let container = try ModelContainer(
      for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)]
    )
    let context = container.mainContext
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    for index in 0..<6 {
      context.insert(Vocabulary(
        word: "due\(index)",
        displayWord: "due\(index)",
        fsrsState: index < 4 ? .review : .new,
        dueAt: now.addingTimeInterval(-60)
      ))
    }
    try context.save()

    let service = ReviewService(context: context, save: { (try? context.save()) != nil })
    let statistics = StatisticsService(context: context)
    // 全库到期 6 个；今日计划受每日额度限制只排 3 个（与侧栏角标一致）。
    #expect(statistics.menuCounts(now: now).due == 6)
    let plan = service.dailyReviewPlan(dailyNewLimit: 1, dailyReviewLimit: 2, now: now)
    #expect(plan.cards.count == 3)
    #expect(plan.deferredCount == 3)
    // 额度全部用完后今日待复习归零，但全库到期数不变。
    let exhausted = service.dailyReviewPlan(dailyNewLimit: 0, dailyReviewLimit: 0, now: now)
    #expect(exhausted.cards.isEmpty)
    #expect(statistics.menuCounts(now: now).due == 6)
  }

  @Test("主 CTA 前景按强调色线性亮度自动选择高对比黑白")
  func primaryCTAForegroundChoosesHighContrastColor() throws {
    // 玫瑰雾浅亮底：深墨文字；深玫红与深青：白字。
    #expect(LearningTheme.prefersDarkForeground(onHex: "#D982B5") == true)
    #expect(LearningTheme.hexString(from: LearningTheme.primaryCTAForeground(forAccentHex: "#D982B5")) == "#0A1214")
    #expect(LearningTheme.prefersDarkForeground(onHex: "#A64D83") == false)
    #expect(LearningTheme.hexString(from: LearningTheme.primaryCTAForeground(forAccentHex: "#A64D83")) == "#FFFFFF")
    #expect(LearningTheme.prefersDarkForeground(onHex: "#49A3B0") == true)
    #expect(LearningTheme.prefersDarkForeground(onHex: "#2F7F8C") == false)
    // 线性亮度与近感知亮度在中间调上应有可验证差异（#49A3B0 线性化后低于 sRGB 均值）。
    #expect(LearningTheme.linearRelativeLuminance(ofHex: "#49A3B0") < LearningTheme.relativeLuminance(ofHex: "#49A3B0"))
    #expect(abs(LearningTheme.linearRelativeLuminance(ofHex: "#FFFFFF") - 1.0) < 0.0001)
    #expect(abs(LearningTheme.linearRelativeLuminance(ofHex: "#000000")) < 0.0001)
  }

  @Test("动效统一遵循减弱动态效果：动画解析与过渡缩放/位移退化")
  @MainActor
  func motionRespectsReduceMotion() throws {
    #expect(LearningMotion.resolve(LearningMotion.reflow, reduceMotion: true) == nil)
    #expect(LearningMotion.resolve(LearningMotion.reflow, reduceMotion: false) != nil)
    #expect(LearningMotion.resolve(ReviewSessionMotion.answerReveal, reduceMotion: true) == nil)
    #expect(LearningMotion.resolve(ReviewSessionMotion.answerReveal, reduceMotion: false) != nil)

    #expect(LearningMotion.transitionScale(0.94, reduceMotion: true) == 1)
    #expect(LearningMotion.transitionScale(0.94, reduceMotion: false) == 0.94)
    #expect(LearningMotion.transitionOffsetY(6, reduceMotion: true) == 0)
    #expect(LearningMotion.transitionOffsetY(6, reduceMotion: false) == 6)

    // 过渡辅助函数在两种无障碍设置下都可安全构造。
    _ = LearningMotion.scaleFadeTransition(reduceMotion: true)
    _ = LearningMotion.scaleFadeTransition(reduceMotion: false)
    _ = LearningMotion.scaleFadeTransition(scale: 0.985, reduceMotion: true)
    _ = LearningMotion.scaleFadeTransition(scale: 0.985, reduceMotion: false)
    _ = LearningMotion.offsetFadeTransition(offsetY: 6, reduceMotion: true)
    _ = LearningMotion.offsetFadeTransition(offsetY: 6, reduceMotion: false)
    _ = LearningMotion.edgeFadeTransition(edge: .top, reduceMotion: true)
    _ = LearningMotion.edgeFadeTransition(edge: .top, reduceMotion: false)
  }

  @Test("词汇库点击不滚动，方向键只保证可见，外部跳转等待列表加载后居中")
  @MainActor
  func vocabularyScrollFollowsSelectionSource() {
    let navigation = VocabularyListNavigation()
    let a = UUID(), b = UUID()
    let indices = [a: 0, b: 1]
    navigation.selectRow(a, usingKeyboard: false)
    #expect(!navigation.requiresExternalSync(a))
    #expect(navigation.ready(in: indices) == nil)

    navigation.selectRow(b, usingKeyboard: true)
    #expect(!navigation.requiresExternalSync(b))
    #expect(navigation.ready(in: indices) == .reveal(b))

    #expect(navigation.requiresExternalSync(a))
    navigation.center(a)
    #expect(navigation.ready(in: [b: 0]) == nil)
    #expect(navigation.ready(in: indices) == .center(a))
    navigation.complete(.center(a))
    #expect(navigation.ready(in: indices) == nil)
  }

  @Test("快速切词只响应最后一次定位，点击能取消旧请求")
  @MainActor
  func rapidVocabularySelectionDiscardsOldScroll() {
    let navigation = VocabularyListNavigation()
    let a = UUID(), b = UUID()
    let indices = [a: 0, b: 1]
    navigation.center(a)
    navigation.selectRow(b, usingKeyboard: true)
    navigation.complete(.center(a))
    #expect(navigation.ready(in: indices) == .reveal(b))
    navigation.selectRow(a, usingKeyboard: false)
    #expect(navigation.ready(in: indices) == nil)
    #expect(navigation.requiresExternalSync(b))
    #expect(navigation.requiresExternalSync(a))
  }

  @Test("词汇库详情不复用上一词的例句、词典结果和搭配")
  @MainActor
  func vocabularyReferencesAreScopedToSelection() {
    let id = UUID()
    let loaded = VocabularyReferences(
      vocabularyID: id, examples: [("Sample", "Example")],
      dictionaryLines: ["a solution"], collocations: ["problem solving"]
    )
    #expect(loaded.matching(id)?.examples.first?.sentence == "Example")
    #expect(loaded.matching(UUID()) == nil)
  }

  @Test("跨天跳转与无 Capture 词条的日期归属、筛选匹配保持一致")
  @MainActor
  func externalVocabularyNavigationResolvesScopeAndFilters() throws {
    let schema = Schema(versionedSchema: LearningSchemaV1.self)
    let container = try ModelContainer(
      for: schema,
      configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)]
    )
    let context = container.mainContext
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    let today = calendar.startOfDay(for: Date(timeIntervalSince1970: 1_760_000_000))
    let threeDaysAgo = calendar.date(byAdding: .day, value: -3, to: today)!

    // 1. 有 Capture 的历史词条（updatedAt 是今天，但捕获在 3 天前）
    let capturedOlder = Vocabulary(
      word: "resilient",
      displayWord: "resilient",
      meaning: "有韧性的",
      createdAt: threeDaysAgo,
      updatedAt: today,
      dueAt: today
    )
    capturedOlder.matchStatus = MatchStatus.matched.rawValue
    context.insert(capturedOlder)
    context.insert(Capture(
      surfaceForm: "resilient",
      rawText: "resilient",
      contextStatus: .wordOnly,
      captureMode: .manualInput,
      capturedAt: threeDaysAgo.addingTimeInterval(3600),
      vocabulary: capturedOlder
    ))

    // 2. 无 Capture 的历史词条（updatedAt 是今天，但 createdAt 在 3 天前）
    let uncapturedOlder = Vocabulary(
      word: "mitigate",
      displayWord: "mitigate",
      meaning: "缓解",
      createdAt: threeDaysAgo.addingTimeInterval(1800),
      updatedAt: today,
      dueAt: today
    )
    uncapturedOlder.matchStatus = MatchStatus.matched.rawValue
    context.insert(uncapturedOlder)

    // 3. 无 Capture 的今日词条（应出现在今天的 activityIDs(on:) 中）
    let uncapturedToday = Vocabulary(
      word: "candid",
      displayWord: "candid",
      meaning: "坦率的",
      createdAt: today.addingTimeInterval(900),
      updatedAt: today.addingTimeInterval(900),
      dueAt: today
    )
    context.insert(uncapturedToday)
    try context.save()

    let repository = VocabularyRepository(
      context: context,
      lexiconStore: try LexiconStore(inMemory: true),
      enabledLexiconDescriptorsProvider: { [] },
      save: { true }
    )

    let todayActive = repository.activityIDs(on: today, calendar: calendar)
    #expect(todayActive[uncapturedToday.id] != nil)
    #expect(todayActive[uncapturedOlder.id] == nil)
    #expect(todayActive[capturedOlder.id] == nil)

    let olderActive = repository.activityIDs(on: threeDaysAgo, calendar: calendar)
    #expect(olderActive[capturedOlder.id] != nil)
    #expect(olderActive[uncapturedOlder.id] != nil)

    // 跨天跳转应切到 captureDays 对应的日期（而非 updatedAt 所在日）
    #expect(
      VocabularyLibraryView.resolveDateScopeForExternalSelection(
        target: capturedOlder,
        currentScope: .day(today),
        repository: repository,
        calendar: calendar
      ) == .day(threeDaysAgo)
    )
    #expect(
      VocabularyLibraryView.resolveDateScopeForExternalSelection(
        target: uncapturedOlder,
        currentScope: .day(today),
        repository: repository,
        calendar: calendar
      ) == .day(threeDaysAgo)
    )
    #expect(
      VocabularyLibraryView.resolveDateScopeForExternalSelection(
        target: uncapturedToday,
        currentScope: .day(today),
        repository: repository,
        calendar: calendar
      ) == .day(today)
    )

    // 筛选/搜索匹配判定：selectedFilter == .all 时仍需检测 searchText 是否排除目标词
    #expect(VocabularyLibraryView.matchesExternalSelection(capturedOlder, query: "resil", filter: .all, now: today))
    #expect(!VocabularyLibraryView.matchesExternalSelection(capturedOlder, query: "zzz", filter: .all, now: today))
    #expect(!VocabularyLibraryView.matchesExternalSelection(capturedOlder, query: "", filter: .unmatched, now: today))
    #expect(VocabularyLibraryView.matchesExternalSelection(capturedOlder, query: "", filter: .matched, now: today))
  }

}

@MainActor
private final class MutableCounter {
  var value = 0
}

@MainActor
private final class LexiconSaveGate {
  var failNext = false
  func save() -> Bool {
    if failNext {
      failNext = false
      return false
    }
    return true
  }
}

@MainActor
private final class LexiconInterleaveState {
  var reindexSawSource = false
  var rematchCount = 0
}

private final class LexiconTaskBox: @unchecked Sendable {
  var task: Task<(importedCount: Int, rematchedCount: Int), Error>?
}

private struct LexiconCoordinatorFixture {
  let container: ModelContainer
  let context: ModelContext
  let store: LexiconStore
  let info: BuiltinLexiconInfo
  let repository: LexiconSourceRepository
  let saveGate: LexiconSaveGate
  let directory: URL
}

@MainActor
private func makeLexiconCoordinatorFixture(newWordCount: Int) throws -> LexiconCoordinatorFixture {
  let directory = FileManager.default.temporaryDirectory
    .appending(path: "LexiconCoordinator-\(UUID().uuidString)", directoryHint: .isDirectory)
  try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
  let schema = Schema(versionedSchema: LearningSchemaV1.self)
  let container = try ModelContainer(
    for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)]
  )
  let store = try LexiconStore(inMemory: true)
  let gate = LexiconSaveGate()
  let repository = LexiconSourceRepository(
    context: container.mainContext,
    lexiconStore: store,
    save: { gate.save() },
    saveSilently: {}
  )
  let info = BuiltinLexiconInfo(
    id: UUID(),
    slug: "fixture",
    tag: "FIXTURE",
    name: "协调测试词库",
    shortBadge: "测",
    description: "测试",
    resourceName: "fixture",
    resourceExtension: "csv",
    approximateWordCount: newWordCount,
    licenseNote: "测试"
  )
  return LexiconCoordinatorFixture(
    container: container,
    context: container.mainContext,
    store: store,
    info: info,
    repository: repository,
    saveGate: gate,
    directory: directory
  )
}

private func makeTestLexiconBundle(in directory: URL, words: [String]) throws -> Bundle {
  let csv = "word,translation\n" + words.map { "\($0),n. \($0)释义" }.joined(separator: "\n") + "\n"
  try csv.write(to: directory.appending(path: "fixture.csv"), atomically: true, encoding: .utf8)
  guard let bundle = Bundle(path: directory.path) else {
    throw CocoaError(.fileReadNoSuchFile)
  }
  return bundle
}

private final class ControlledLexiconMatcher: LexiconMatching, @unchecked Sendable {
  let result: LexiconMatchResult
  let hook: @MainActor () -> Void

  init(result: LexiconMatchResult, hook: @escaping @MainActor () -> Void) {
    self.result = result
    self.hook = hook
  }

  func match(
    surfaceForm: String,
    lemma: String?,
    contextSentence: String?,
    sources: [LexiconSourceDescriptor]
  ) async throws -> LexiconMatchResult? {
    await MainActor.run { hook() }
    return result
  }
}

private final class DelayedEnrichmentProvider: VocabularyEnrichmentProvider, @unchecked Sendable {
  let didStart: @MainActor () -> Void
  let captureWait: @MainActor (CheckedContinuation<EnrichedVocabularyResult, Error>) -> Void

  init(
    didStart: @escaping @MainActor () -> Void,
    captureWait: @escaping @MainActor (CheckedContinuation<EnrichedVocabularyResult, Error>) -> Void
  ) {
    self.didStart = didStart
    self.captureWait = captureWait
  }

  func enrich(word: String, surfaceForm: String, contextSentence: String?) async throws -> EnrichedVocabularyResult {
    try await withCheckedThrowingContinuation { continuation in
      Task { @MainActor in
        captureWait(continuation)
        didStart()
      }
    }
  }
}

@MainActor
private final class AIProviderBox {
  var provider: (any DailyWordbookAIPlanningProvider)?
}

private final class DelayedPlanProvider: DailyWordbookAIPlanningProvider, @unchecked Sendable {
  let didStart: @MainActor () -> Void
  let captureWait: @MainActor (CheckedContinuation<DailyWordbookAIPlan, Error>) -> Void
  let calls: MutableCounter

  init(
    didStart: @escaping @MainActor () -> Void,
    captureWait: @escaping @MainActor (CheckedContinuation<DailyWordbookAIPlan, Error>) -> Void,
    calls: MutableCounter
  ) {
    self.didStart = didStart
    self.captureWait = captureWait
    self.calls = calls
  }

  func planDailyWords(
    wordbookName: String,
    yesterdayDate: String,
    anchors: [WordbookAnchor],
    candidates: [LexiconEntry],
    targetCount: Int
  ) async throws -> DailyWordbookAIPlan {
    try await withCheckedThrowingContinuation { continuation in
      Task { @MainActor in
        calls.value += 1
        captureWait(continuation)
        didStart()
      }
    }
  }
}

@MainActor
private final class WordbookTestProviderConfiguration {
  var url: String?
  var checks = 0
}

private nonisolated final class WordbookTestURLProtocol: URLProtocol, @unchecked Sendable {
  override class func canInit(with request: URLRequest) -> Bool { true }

  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

  override func startLoading() {
    guard let url = request.url, url.host() == "wordbook.test", request.httpMethod == "POST",
          url.path().hasSuffix("/chat/completions"),
          let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil) else {
      client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
      return
    }
    let content = """
      {"yesterdayTopicSummary":"网络重试与延迟","selectedWords":[
        {"word":"mitigate","reasonType":"topic_related","anchorWord":"latency",\
        "reasonText":"昨天读到重试延迟，今天学缓解",\
        "matchedContextSentence":"This can cascade before latency becomes visible.",\
        "personalizedExample":"The team adjusted its retry policy to mitigate delays during peak traffic."},
        {"word":"outside","reasonType":"high_value"},
        {"word":"mitigate","reasonType":"high_value"}
      ]}
      """
    do {
      let data = try JSONSerialization.data(withJSONObject: [
        "choices": [["message": ["content": content], "finish_reason": "stop"]]
      ])
      client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
      client?.urlProtocol(self, didLoad: data)
      client?.urlProtocolDidFinishLoading(self)
    } catch {
      client?.urlProtocol(self, didFailWithError: error)
    }
  }

  override func stopLoading() {}
}
