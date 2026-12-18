import AppKit
import CoreServices.DictionaryServices
import Defaults
import SwiftUI
#if canImport(Translation)
import Translation
#endif

// MARK: - Batch Extract Unmatched Phrases Sheet

enum BatchExtractScope: String, CaseIterable, Identifiable {
  case currentScope = "currentScope"
  case allHistory = "allHistory"

  var id: String { rawValue }

  var localizedTitle: String {
    switch self {
    case .currentScope: return NSLocalizedString("Current Scope", comment: "")
    case .allHistory: return NSLocalizedString("All History", comment: "")
    }
  }
}

struct BatchPhraseWordPreview: Identifiable {
  let id: String
  let displayWord: String
  let isMatched: Bool
  let sourceName: String?
}

struct BatchPhraseItemPreview: Identifiable {
  let id: UUID
  let vocabulary: Vocabulary
  let words: [BatchPhraseWordPreview]
}

struct BatchExtractPhrasesSheet: View {
  let scopedPhrases: [Vocabulary]
  let allPhrases: [Vocabulary]
  let scopedLabel: String
  let onCompleted: (LearningRepository.BatchPhraseExtractionResult) -> Void

  @Environment(\.dismiss) var dismiss
  @Environment(\.learningVisualStyle) var visualStyle
  @State var repository = LearningRepository.shared

  @State var scope: BatchExtractScope
  @State var previews: [BatchPhraseItemPreview] = []
  @State var selectedIds: Set<UUID> = []
  @State var deleteOriginals: Bool = Defaults[.autoExtractWordsFromPhrases]
  @State var isLoadingPreview: Bool = true
  @State var isProcessing: Bool = false
  @State var previewLoadTask: Task<Void, Never>?

  init(
    scopedPhrases: [Vocabulary],
    allPhrases: [Vocabulary],
    scopedLabel: String,
    onCompleted: @escaping (LearningRepository.BatchPhraseExtractionResult) -> Void
  ) {
    self.scopedPhrases = scopedPhrases
    self.allPhrases = allPhrases
    self.scopedLabel = scopedLabel
    self.onCompleted = onCompleted
    self._scope = State(initialValue: scopedPhrases.isEmpty ? .allHistory : .currentScope)
  }

  var showScopeToggle: Bool {
    !scopedPhrases.isEmpty && allPhrases.count > scopedPhrases.count
  }

  var activeTargets: [Vocabulary] {
    scope == .currentScope && !scopedPhrases.isEmpty ? scopedPhrases : allPhrases
  }

  var selectedPreviews: [BatchPhraseItemPreview] {
    previews.filter { selectedIds.contains($0.id) }
  }

  var totalUniqueExtractedWordCount: Int {
    var seen = Set<String>()
    for item in selectedPreviews {
      for word in item.words {
        seen.insert(word.displayWord.lowercased())
      }
    }
    return seen.count
  }

  var totalMatchedWordCount: Int {
    var seen = Set<String>()
    for item in selectedPreviews {
      for word in item.words where word.isMatched {
        seen.insert(word.displayWord.lowercased())
      }
    }
    return seen.count
  }

  var body: some View {
    let accent = LearningTheme.sectionAccent(for: visualStyle)
    let secondaryText = LearningTheme.secondaryText(for: visualStyle)
    let primaryText = LearningTheme.primaryText(for: visualStyle)

    VStack(alignment: .leading, spacing: 14) {
      HStack(alignment: .firstTextBaseline) {
        VStack(alignment: .leading, spacing: 3) {
          Text("Batch Sort Unmatched Phrases")
            .font(.headline)
            .foregroundStyle(primaryText)
        }
        Spacer()
        Button("Close") {
          dismiss()
        }
        .buttonStyle(LearningGlassPillButtonStyle())
        .keyboardShortcut(.cancelAction)
        .disabled(isProcessing)
      }

      if showScopeToggle {
        HStack(spacing: 8) {
          LearningSegmentedControl(
            options: BatchExtractScope.allCases,
            selection: $scope,
            title: { option in
              switch option {
              case .currentScope: return "\(scopedLabel) (\(scopedPhrases.count))"
              case .allHistory: return String(format: "All History (%@)", String(describing: allPhrases.count))
              }
            }
          )
          Spacer()
        }
      }

      Group {
        if isLoadingPreview {
          HStack(spacing: 8) {
            ProgressView()
              .controlSize(.small)
            Text("Extracting words…")
              .font(.caption)
              .foregroundStyle(secondaryText)
          }
          .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if previews.isEmpty {
          ContentUnavailableView(
            NSLocalizedString("No unmatched phrases with extractable words", comment: ""),
            systemImage: "checkmark.circle"
          )
          .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
          List(previews) { item in
            HStack(alignment: .top, spacing: 10) {
              CandidateSelectionToggle(id: item.id, selection: $selectedIds, topPadding: 2)

              VStack(alignment: .leading, spacing: 6) {
                Text(item.vocabulary.displayWord)
                  .font(.subheadline.weight(.semibold))
                  .foregroundStyle(primaryText)
                  .lineLimit(2)

                if item.words.isEmpty {
                  Text("No extractable English content words detected")
                    .font(.caption)
                    .foregroundStyle(secondaryText.opacity(0.75))
                } else {
                  WrappingFlowLayout(horizontalSpacing: 6, verticalSpacing: 5) {
                    ForEach(item.words) { word in
                      HStack(spacing: 3) {
                        Text(word.displayWord)
                          .font(.caption2.weight(.medium))
                        if word.isMatched {
                          Image(systemName: "checkmark")
                            .font(.system(size: 8, weight: .bold))
                        }
                      }
                      .foregroundStyle(word.isMatched ? accent : secondaryText)
                      .padding(.horizontal, 7)
                      .padding(.vertical, 2.5)
                      .background(
                        word.isMatched
                          ? LearningTheme.accentBadgeFill(for: visualStyle)
                          : LearningTheme.controlSurfaceFill(for: visualStyle),
                        in: Capsule()
                      )
                      .overlay(
                        Capsule()
                          .strokeBorder(
                            word.isMatched
                              ? LearningTheme.accentBadgeBorder(for: visualStyle)
                              : LearningTheme.controlSurfaceBorder(for: visualStyle),
                            lineWidth: LearningTheme.thinBorderWidth
                          )
                      )
                    }
                  }
                }
              }
              .contentShape(Rectangle())
              .onTapGesture { selectedIds.toggleMember(item.id) }

              Spacer(minLength: 4)
            }
            .padding(.vertical, 5)
          }
          .insetCardList()
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)

      HStack(spacing: 12) {
        Toggle("Delete Original Unmatched Phrase After Sorting", isOn: $deleteOriginals)
          .toggleStyle(.checkbox)
          .font(.caption)
          .foregroundStyle(secondaryText)
          .disabled(isProcessing)

        Spacer()

        if !previews.isEmpty {
          let selectableIds = Set(previews.filter { !$0.words.isEmpty }.map(\.id))
          let allSelected = !selectableIds.isEmpty && selectedIds == selectableIds
          Button(allSelected ? "Deselect All" : "Select All") {
            if allSelected {
              selectedIds.removeAll()
            } else {
              selectedIds = selectableIds
            }
          }
          .buttonStyle(LearningGlassPillButtonStyle())
          .disabled(isProcessing || selectableIds.isEmpty)
        }

        Button {
          runBatchExtraction()
        } label: {
          if isProcessing {
            HStack(spacing: 6) {
              ProgressView()
                .controlSize(.mini)
              Text("Sorting…")
            }
          } else {
            Text(String(format: "One-Cleanup (%@ items → %@ words, %@ matched)", String(describing: selectedPreviews.count), String(describing: totalUniqueExtractedWordCount), String(describing: totalMatchedWordCount)))
          }
        }
        .buttonStyle(LearningPrimaryCTAButtonStyle(cornerRadius: LearningTheme.itemCornerRadius))
        .disabled(isProcessing || isLoadingPreview || selectedPreviews.isEmpty || totalUniqueExtractedWordCount == 0)
      }
    }
    .padding(18)
    .frame(width: 600, height: 500)
    .onAppear {
      loadPreviews()
    }
    .onChange(of: scope) { _, _ in
      loadPreviews()
    }
    .onDisappear {
      previewLoadTask?.cancel()
      previewLoadTask = nil
    }
  }

  func loadPreviews() {
    previewLoadTask?.cancel()
    let targets = activeTargets
    let sources = repository.lexiconSourceRepository.enabledLexiconDescriptors()
    let filterCode = Defaults[.filterCodeTokens]
    isLoadingPreview = true

    previewLoadTask = Task {
      let matcher = LexiconMatcher(store: Storage.shared.lexiconStore)
      var built: [BatchPhraseItemPreview] = []
      var defaultSelected = Set<UUID>()

      for vocab in targets {
        guard !Task.isCancelled else { return }
        let primaryCap = vocab.primaryCapture ?? vocab.captures.first
        let rawSentence = primaryCap?.contextSentence?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedSentence = (rawSentence?.isEmpty == false) ? rawSentence! : vocab.displayWord

        let synthetic = FilteredCaptureCandidate(
          surfaceForm: vocab.displayWord,
          normalizedWord: vocab.word,
          lemma: nil,
          inferredPartOfSpeech: vocab.partOfSpeech,
          textKind: .sentence,
          contextSentence: resolvedSentence,
          contextStatus: .fullSentence,
          captureMode: primaryCap?.resolvedCaptureMode ?? .passiveClipboard,
          sourceAppBundleId: primaryCap?.sourceAppBundleId,
          sourceAppName: primaryCap?.sourceAppName,
          sourceWindowTitle: primaryCap?.sourceWindowTitle,
          capturedAt: primaryCap?.capturedAt ?? vocab.createdAt
        )

        let extracted = CaptureFilterPipeline.extractVocabularyCandidates(
          from: synthetic,
          filterCodeTokens: filterCode
        )

        var wordPreviews: [BatchPhraseWordPreview] = []
        var seenWordKeys = Set<String>()
        for wordCand in extracted {
          guard !Task.isCancelled else { return }
          let match = try? await matcher.match(
            surfaceForm: wordCand.surfaceForm,
            lemma: wordCand.lemma,
            contextSentence: wordCand.contextSentence,
            sources: sources
          )
          let display = match?.entry.word ?? wordCand.lemma ?? wordCand.surfaceForm
          let key = display.lowercased()
          guard seenWordKeys.insert(key).inserted else { continue }
          wordPreviews.append(BatchPhraseWordPreview(
            id: "\(vocab.id.uuidString)-\(key)",
            displayWord: display,
            isMatched: match != nil,
            sourceName: match?.sourceName
          ))
        }

        built.append(BatchPhraseItemPreview(id: vocab.id, vocabulary: vocab, words: wordPreviews))
        if !wordPreviews.isEmpty {
          defaultSelected.insert(vocab.id)
        }
      }

      guard !Task.isCancelled else { return }
      await MainActor.run {
        guard !Task.isCancelled else { return }
        previews = built
        selectedIds = defaultSelected
        isLoadingPreview = false
      }
    }
  }

  func runBatchExtraction() {
    let pickedVocabs = selectedPreviews.map(\.vocabulary)
    guard !pickedVocabs.isEmpty else { return }
    isProcessing = true

    Task {
      let result = await repository.batchExtractUnmatchedPhrases(
        vocabularies: pickedVocabs,
        deleteOriginals: deleteOriginals
      )
      await MainActor.run {
        isProcessing = false
        onCompleted(result)
        dismiss()
      }
    }
  }
}

#if DEBUG
#Preview(NSLocalizedString("Vocabulary", comment: "")) {
  LearningRepository.shared.seedPreviewDataIfNeeded()
  return VocabularyLibraryPreviewWrapper()
}

struct VocabularyLibraryPreviewWrapper: View {
  @State var selectedId: UUID? = nil

  var body: some View {
    VocabularyLibraryView(selectedVocabularyId: $selectedId)
      .frame(width: 960, height: 660)
  }
}
#endif
