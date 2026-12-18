import AppKit
import CoreServices.DictionaryServices
import Defaults
import SwiftUI
#if canImport(Translation)
import Translation
#endif

extension VocabularyDetailPane {
  // MARK: - Helpers & Async Loaders

  var systemDictionaryPreview: String? {
    guard !cachedDictLines.isEmpty else { return nil }
    return cachedDictLines.prefix(2).joined(separator: "\n")
  }

  func triggerAIEnrichment() {
    aiEnrichTask?.cancel()
    let targetVocabId = vocabulary.id
    isEnrichingWithAI = true
    aiEnrichError = nil

    aiEnrichTask = Task {
      do {
        let result = try await repository.aiEnrichmentService.enrichVocabularyWithAI(vocabulary)
        guard !Task.isCancelled else { return }
        await MainActor.run {
          guard syncedVocabularyId == targetVocabId else { return }
          meaningDraft = result.contextualMeaning
          isEnrichingWithAI = false
          aiEnrichError = nil
          loadWordReferencesAndCandidates()
        }
      } catch {
        guard !Task.isCancelled else { return }
        await MainActor.run {
          guard syncedVocabularyId == targetVocabId else { return }
          isEnrichingWithAI = false
          aiEnrichError = error.localizedDescription
        }
      }
    }
  }

  func loadWordReferencesAndCandidates() {
    referenceLoadTask?.cancel()
    let targetVocabId = vocabulary.id
    let targetWord = vocabulary.displayWord
    let targetPosHint = vocabulary.partOfSpeech ?? ""
    let vocabularyPartOfSpeech = vocabulary.partOfSpeech
    let vocabularyCreatedAt = vocabulary.createdAt
    let vocabularyAIEnrichedAt = vocabulary.aiEnrichedAt
    let normalizedKey = vocabulary.word.lowercased()
    let isUnmatched = vocabulary.resolvedMatchStatus == .unmatched
    let hasMeaning = !(vocabulary.meaning?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
    let savedAIWords = vocabulary.aiExtractedWords
    let isTargetMultiWord = isMultiWord
    let isTargetSentence = isSentence
    let filterCode = Defaults[.filterCodeTokens]
    let allowLocalDict = Defaults[.localDictionaryFallbackEnabled]
    let autoEnrichConfigured = autoEnrichUnmatchedWithAI && apiKeyStore.hasConfiguredKey

    let switchingVocabulary = referenceLoadTargetVocabId != targetVocabId
    referenceLoadTargetVocabId = targetVocabId
    var initialTransaction = Transaction()
    initialTransaction.animation = nil
    withTransaction(initialTransaction) {
      if isUnmatched && !isTargetSentence {
        isLoadingCandidates = true
      } else {
        matchCandidates = []
        isLoadingCandidates = false
      }
      // 仅在切换到新词条时清空上一条词目的重内容，避免同词条刷新（匹配状态/AI 增强）闪空。
      if switchingVocabulary {
        cachedExtractableWords = []
        lexiconReferences = []
        relatedWords = []
        phraseBreakdowns = []
        systemDictionaryText = nil
        cachedDictLines = []
        cachedCollocations = []
      }
    }

    referenceLoadTask = Task {
      // 让选词与左栏滑块先完成首帧渲染，再启动系统词典 / 词库匹配等重负载。
      await Task.yield()
      guard !Task.isCancelled else { return }

      let primaryContext = vocabulary.primaryCapture?.contextSentence
      let contextSentence = primaryContext ?? targetWord
      let captureSentences = sortedCaptures.compactMap(\.contextSentence)
      let sources = repository.lexiconSourceRepository.enabledLexiconDescriptors().filter(\.isEnabled)
      let phraseTokens: [String]
      if isTargetMultiWord {
        phraseTokens = await Task.detached(priority: .userInitiated) {
          CaptureFilterPipeline.extractContentEnglishWords(
            from: targetWord,
            contextSentence: primaryContext
          )
        }.value
        guard !Task.isCancelled else { return }
      } else {
        phraseTokens = []
      }

      let dictResult: String? = (isTargetSentence || !allowLocalDict) ? nil : await Task.detached(priority: .userInitiated) {
        Self.lookupSystemDictionary(for: targetWord)
      }.value
      guard !Task.isCancelled else { return }

      let store = Storage.shared.lexiconStore
      let matcher = LexiconMatcher(store: store)
      var refs: [LexiconReferenceItem] = []
      if !isTargetSentence && !sources.isEmpty {
        let batchLookups = try? await store.findExactBatch(
          normalizedWords: [normalizedKey],
          sourceIds: sources.map(\.id)
        )
        guard !Task.isCancelled else { return }
        if let batchLookups {
          for source in sources {
            guard let exact = batchLookups.first(where: { $0.sourceId == source.id })?.entry else { continue }
            refs.append(LexiconReferenceItem(id: "\(source.id.uuidString)-\(exact.id)", sourceName: source.name, entry: exact))
          }
        }
      }

      // 离线构建「同族与关联词对照」：优先查系统词典衍生词，再查同词干词族
      var related: [RelatedWordItem] = []
      if !isTargetMultiWord && !sources.isEmpty {
        var seenRelated = Set<String>([normalizedKey])

        if let dictResult {
          let derivatives = Self.extractDictionaryDerivatives(from: dictResult)
          for deriv in derivatives {
            guard !Task.isCancelled else { return }
            let key = deriv.lowercased()
            guard seenRelated.insert(key).inserted else { continue }
            for source in sources {
              if let exact = try? await store.findExact(normalizedWord: key, sourceId: source.id),
                 let meaning = exact.meaning?.trimmingCharacters(in: .whitespacesAndNewlines),
                 !meaning.isEmpty {
                related.append(
                  RelatedWordItem(
                    id: "\(source.id.uuidString)-\(exact.id)",
                    word: exact.word,
                    pos: exact.pos,
                    meaning: meaning.replacingOccurrences(of: "\n", with: "；"),
                    sourceName: source.name,
                    entry: exact,
                    relationTag: NSLocalizedString("Derived Words", comment: "")
                  )
                )
                break
              }
            }
            if related.count >= 6 { break }
          }
        }

        if related.count < 6, let stem = Self.deriveWordFamilyStem(from: normalizedKey) {
          if let familyMatches = try? await matcher.search(query: stem, sources: sources, limit: 12) {
            for item in familyMatches {
              let key = item.entry.normalizedWord.lowercased()
              guard seenRelated.insert(key).inserted else { continue }
              guard let meaning = item.entry.meaning?.trimmingCharacters(in: .whitespacesAndNewlines),
                    !meaning.isEmpty else { continue }
              related.append(
                RelatedWordItem(
                  id: "\(item.sourceName)-\(item.entry.id)",
                  word: item.entry.word,
                  pos: item.entry.pos,
                  meaning: meaning.replacingOccurrences(of: "\n", with: "；"),
                  sourceName: item.sourceName,
                  entry: item.entry,
                  relationTag: NSLocalizedString("Same Word Family", comment: "")
                )
              )
              if related.count >= 6 { break }
            }
          }
        }
      }

      // 多词短语 / 对话：始终构建逐词提取与解释（优先融合 DeepSeek AI 语境逐词解析，并结合本地词库与系统词典）
      var breakdowns: [PhraseWordBreakdownItem] = []
      var seenBreakdownKeys = Set<String>()

      for aiWord in savedAIWords {
        guard !Task.isCancelled else { return }
        let key = aiWord.word.lowercased()
        guard seenBreakdownKeys.insert(key).inserted else { continue }
        let match = sources.isEmpty ? nil : (try? await matcher.match(
          surfaceForm: aiWord.surfaceForm,
          lemma: aiWord.word,
          contextSentence: aiWord.contextSentence ?? contextSentence,
          sources: sources
        ))
        breakdowns.append(
          PhraseWordBreakdownItem(
            id: key,
            surfaceWord: aiWord.surfaceForm,
            displayWord: aiWord.word,
            phonetic: aiWord.phonetic ?? match?.entry.phonetic,
            partOfSpeech: aiWord.partOfSpeech ?? match?.entry.pos,
            meaning: aiWord.meaning,
            usageNote: aiWord.usageNote,
            contextSentence: aiWord.contextSentence ?? contextSentence,
            sourceName: "DeepSeek AI",
            isAIExplanation: true
          )
        )
      }

      if phraseTokens.count >= 2 {
        let synthetic = FilteredCaptureCandidate(
          surfaceForm: targetWord,
          normalizedWord: normalizedKey,
          lemma: nil,
          inferredPartOfSpeech: vocabularyPartOfSpeech,
          textKind: isTargetSentence ? .sentence : .phrase,
          contextSentence: contextSentence,
          contextStatus: .fullSentence,
          captureMode: .manualInput,
          sourceAppBundleId: nil,
          sourceAppName: nil,
          sourceWindowTitle: nil,
          capturedAt: vocabularyCreatedAt
        )
        let extractedCandidates = CaptureFilterPipeline.extractVocabularyCandidates(
          from: synthetic,
          filterCodeTokens: filterCode
        )

        for wordCand in extractedCandidates.prefix(40) {
          guard !Task.isCancelled else { return }
          let loweredToken = wordCand.surfaceForm.lowercased()
          let candidateLemma = wordCand.lemma?.lowercased()
          if seenBreakdownKeys.contains(loweredToken) { continue }
          if let candidateLemma, seenBreakdownKeys.contains(candidateLemma) { continue }

          let match = sources.isEmpty ? nil : (try? await matcher.match(
            surfaceForm: wordCand.surfaceForm,
            lemma: wordCand.lemma,
            contextSentence: wordCand.contextSentence ?? contextSentence,
            sources: sources
          ))
          let fallbackDisplay = (wordCand.lemma?.isEmpty == false) ? wordCand.lemma! : wordCand.surfaceForm
          let canonicalKey = (match?.entry.normalizedWord ?? fallbackDisplay).lowercased()
          guard seenBreakdownKeys.insert(canonicalKey).inserted else { continue }
          seenBreakdownKeys.insert(loweredToken)

          if let match {
            let cleanedMeaning = match.entry.meaning?
              .replacingOccurrences(of: "\\n", with: "；")
              .replacingOccurrences(of: "\n", with: "；")
              .trimmingCharacters(in: .whitespacesAndNewlines)
            breakdowns.append(
              PhraseWordBreakdownItem(
                id: canonicalKey,
                surfaceWord: wordCand.surfaceForm,
                displayWord: match.entry.word,
                phonetic: match.entry.phonetic,
                partOfSpeech: match.entry.pos ?? wordCand.inferredPartOfSpeech,
                meaning: (cleanedMeaning?.isEmpty == false) ? cleanedMeaning : nil,
                usageNote: nil,
                contextSentence: wordCand.contextSentence ?? contextSentence,
                sourceName: match.sourceName,
                isAIExplanation: false
              )
            )
          } else {
            let lookupForm = fallbackDisplay
            let surfaceForm = wordCand.surfaceForm
            let fallbackLine: String? = await Task.detached(priority: .userInitiated) {
              if let raw = Self.lookupSystemDictionary(for: lookupForm),
                 let summary = Self.systemDictionarySummaryLine(raw, headword: lookupForm) {
                return summary
              }
              if surfaceForm.caseInsensitiveCompare(lookupForm) != .orderedSame,
                 let raw = Self.lookupSystemDictionary(for: surfaceForm) {
                return Self.systemDictionarySummaryLine(raw, headword: surfaceForm)
              }
              return nil
            }.value
            breakdowns.append(
              PhraseWordBreakdownItem(
                id: canonicalKey,
                surfaceWord: wordCand.surfaceForm,
                displayWord: fallbackDisplay,
                phonetic: nil,
                partOfSpeech: wordCand.inferredPartOfSpeech,
                meaning: fallbackLine,
                usageNote: nil,
                contextSentence: wordCand.contextSentence ?? contextSentence,
                sourceName: fallbackLine != nil ? NSLocalizedString("System Dictionary", comment: "") : nil,
                isAIExplanation: false
              )
            )
          }
        }
      }

      var candidates: [(entry: LexiconEntry, sourceName: String)] = []
      if isUnmatched && !isTargetSentence && !sources.isEmpty {
        var seen = Set<String>()
        if let direct = try? await matcher.search(query: targetWord, sources: sources, limit: 6) {
          for item in direct where seen.insert(item.entry.normalizedWord.lowercased()).inserted {
            candidates.append(item)
          }
        }
        if candidates.count < 3 && normalizedKey.count >= 4 {
          let prefix = String(normalizedKey.prefix(max(3, normalizedKey.count - 3)))
          if let fuzzy = try? await matcher.search(query: prefix, sources: sources, limit: 8) {
            for item in fuzzy where seen.insert(item.entry.normalizedWord.lowercased()).inserted {
              candidates.append(item)
              if candidates.count >= 3 { break }
            }
          }
        }
      }

      var shouldAutoTranslateOffline = false
      let shouldAutoEnrichAI = isUnmatched && !hasMeaning && vocabularyAIEnrichedAt == nil
        && autoEnrichConfigured
      #if canImport(Translation)
      if #available(macOS 15.0, *), isUnmatched && !hasMeaning && isTargetMultiWord && !shouldAutoEnrichAI {
        let availability = LanguageAvailability()
        let status = await availability.status(
          from: Locale.Language(identifier: "en"),
          to: Locale.Language(identifier: "zh-Hans")
        )
        shouldAutoTranslateOffline = (status == .installed)
      }
      #endif

      // 在后台线程预计算系统词典分条文本与高频搭配，避免主线程 body / 选择动画期间执行正则。
      let refSentences = refs.compactMap { $0.entry.example?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
      let lookupSentences = captureSentences + refSentences
      let prepared: ([String], [String]) = await Task.detached(priority: .userInitiated) {
        let lines = dictResult.map { Self.formatSystemDictionaryLines($0, headword: targetWord) } ?? []
        let collocations = Self.buildCollocations(
          dictText: dictResult,
          headword: targetWord,
          posHint: targetPosHint,
          sentences: lookupSentences
        )
        return (lines, collocations)
      }.value
      let formattedDictLines = prepared.0
      let computedCollocations = prepared.1

      guard !Task.isCancelled else { return }
      await MainActor.run {
        // 快速连续切换时丢弃过期结果，避免旧词条数据覆盖新选择。
        guard !Task.isCancelled, syncedVocabularyId == targetVocabId else { return }
        var transaction = Transaction()
        transaction.animation = nil
        withTransaction(transaction) {
          cachedExtractableWords = phraseTokens
          systemDictionaryText = dictResult
          cachedDictLines = formattedDictLines
          cachedCollocations = computedCollocations
          lexiconReferences = refs
          relatedWords = related
          phraseBreakdowns = breakdowns
          matchCandidates = Array(candidates.prefix(3))
          isLoadingCandidates = false
        }

        if shouldAutoEnrichAI, !isEnrichingWithAI {
          triggerAIEnrichment()
        } else if shouldAutoTranslateOffline, !isTranslatingOffline {
          offlineTranslationError = nil
          isAutoOfflineTranslation = true
          isTranslatingOffline = true
          offlineTranslationTriggerId = UUID()
        }
      }
    }
  }

  nonisolated private static func lookupSystemDictionary(for word: String) -> String? {
    let trimmed = word.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }
    let cfWord = trimmed as CFString
    let range = CFRange(location: 0, length: trimmed.utf16.count)
    guard let raw = DCSCopyTextDefinition(nil, cfWord, range)?.takeRetainedValue() as String? else {
      return nil
    }
    let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    return cleaned.isEmpty ? nil : cleaned
  }

}
