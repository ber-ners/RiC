import AppKit
import CoreServices.DictionaryServices
import Defaults
import SwiftUI
#if canImport(Translation)
import Translation
#endif

extension VocabularyDetailPane {
  func openSystemDictionaryApp() {
    guard let encoded = vocabulary.displayWord.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
          let url = URL(string: "dict://\(encoded)") else {
      return
    }
    NSWorkspace.shared.open(url)
  }

  func copyVocabularyCard() {
    var lines: [String] = []
    if let phonetic = vocabulary.phonetic, !phonetic.isEmpty {
      lines.append("\(vocabulary.displayWord) /\(phonetic)/")
    } else {
      lines.append(vocabulary.displayWord)
    }
    if let meaning = vocabulary.meaning, !meaning.isEmpty {
      lines.append(meaning)
    }
    if let sentence = vocabulary.primaryCapture?.contextSentence, !sentence.isEmpty {
      lines.append(sentence)
    }
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(lines.joined(separator: "\n"), forType: .string)
    copiedFeedback = true
    Task { @MainActor in
      try? await Task.sleep(for: .seconds(1.2))
      copiedFeedback = false
    }
  }

  func submitNewSentence() {
    let trimmed = newSentenceText.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return }
    repository.vocabularyRepository.addContextSentence(trimmed, to: vocabulary)
    withAnimation(LearningMotion.resolve(LearningMotion.disclosure, reduceMotion: reduceMotion)) {
      newSentenceText = ""
      showAddSentenceField = false
    }
  }

  func syncDraftsFromVocabulary() {
    saveDebounceTask?.cancel()
    saveDebounceTask = nil
    syncedVocabularyId = vocabulary.id
    meaningDraft = vocabulary.meaning ?? ""
    noteDraft = vocabulary.customNote ?? ""
    cachedExtractableWords = CaptureFilterPipeline.extractContentEnglishWords(
      from: vocabulary.displayWord,
      contextSentence: vocabulary.primaryCapture?.contextSentence
    )
  }

  func scheduleDebouncedSave() {
    guard syncedVocabularyId == vocabulary.id else { return }
    saveDebounceTask?.cancel()
    saveDebounceTask = Task { @MainActor in
      try? await Task.sleep(for: .milliseconds(400))
      guard !Task.isCancelled else { return }
      applyDraftsAndSaveSilently()
      saveDebounceTask = nil
    }
  }

  func flushDraftsImmediately() {
    saveDebounceTask?.cancel()
    saveDebounceTask = nil
    applyDraftsAndSaveSilently()
  }

  func applyDraftsAndSaveSilently() {
    guard vocabulary.modelContext != nil, !vocabulary.isDeleted,
          syncedVocabularyId == vocabulary.id else { return }
    let normalizedMeaning = meaningDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : meaningDraft
    let normalizedNote = noteDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : noteDraft
    guard vocabulary.meaning != normalizedMeaning || vocabulary.customNote != normalizedNote else {
      return
    }
    vocabulary.meaning = normalizedMeaning
    vocabulary.customNote = normalizedNote
    vocabulary.updatedAt = .now
    repository.saveContextSilently()
  }

  func archiveStatItem(_ label: String, _ value: String) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(label)
        .font(.caption2)
        .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
      Text(value)
        .font(.caption.weight(.medium).monospacedDigit())
        .foregroundStyle(LearningTheme.primaryText(for: visualStyle))
        .lineLimit(1)
    }
  }

  func ratingTint(for rating: FSRSRating) -> Color {
    LearningTheme.fsrsRatingColor(rating)
  }
}

/// 独立隔离美/英发音控件，避免点击朗读切换播放态时触发整个 VocabularyDetailPane 重绘。
