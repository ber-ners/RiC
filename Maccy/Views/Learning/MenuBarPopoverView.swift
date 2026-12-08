import Defaults
import SwiftUI

/// 菜单栏的查词、捕获概览和学习入口。
struct MenuBarPopoverView: View {
  private static let panelWidth: CGFloat = 392
  private static let horizontalInset: CGFloat = 14

  let onOpenMainWindow: () -> Void
  let onOpenReview: () -> Void
  let onOpenLexicons: () -> Void
  let onOpenPreferences: () -> Void
  let onSelectVocabulary: (UUID) -> Void
  let onQuit: () -> Void

  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  @State private var coordinator = CaptureCoordinator.shared
  @State private var repository = LearningRepository.shared
  @Default(.ignoreEvents) private var capturePaused
  @Default(.learningVisualStyle) private var visualStyle

  @State private var lookupQuery: String = ""
  @State private var lookupResults: [(entry: LexiconEntry, sourceName: String)] = []
  @State private var optionalSentence: String = ""
  @State private var showSentenceField: Bool = false
  @State private var statusMessage: String?
  @State private var lookupTask: Task<Void, Never>?
  @State private var isLookingUp = false
  @State private var statusClearTask: Task<Void, Never>?
  @State private var reloadTask: Task<Void, Never>?

  init(
    onOpenMainWindow: @escaping () -> Void,
    onOpenReview: @escaping () -> Void,
    onOpenLexicons: @escaping () -> Void,
    onOpenPreferences: @escaping () -> Void,
    onSelectVocabulary: @escaping (UUID) -> Void = { _ in },
    onQuit: @escaping () -> Void
  ) {
    self.onOpenMainWindow = onOpenMainWindow
    self.onOpenReview = onOpenReview
    self.onOpenLexicons = onOpenLexicons
    self.onOpenPreferences = onOpenPreferences
    self.onSelectVocabulary = onSelectVocabulary
    self.onQuit = onQuit
  }

  @State private var stats = StatisticsService.MenuCounts(captures: 0, due: 0, vocabulary: 0)
  @State private var recentCaptures: [Capture] = []
  @State private var hasEnabledLexicons: Bool = true

  /// 合并短窗口内的多次失效通知，避免连续提交时重复执行有界读取。
  private func schedulePopoverReload() {
    reloadTask?.cancel()
    reloadTask = Task { @MainActor in
      try? await Task.sleep(for: .milliseconds(50))
      guard !Task.isCancelled else { return }
      stats = repository.statisticsService.menuCounts()
      recentCaptures = repository.vocabularyRepository.fetchRecentCaptures(limit: 8)
      hasEnabledLexicons = repository.lexiconSourceRepository.fetchLexiconSources().contains(where: \.isEnabled)
      reloadTask = nil
    }
  }

  private var hasLookupQuery: Bool {
    !lookupQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  var body: some View {
    VStack(spacing: 0) {
      VStack(spacing: 10) {
        captureControls
        lookupField
      }
      .padding(.horizontal, Self.horizontalInset)
      .padding(.vertical, 12)

      Divider().opacity(0.55)

      ScrollView {
        VStack(alignment: .leading, spacing: 10) {
          if let error = repository.persistenceError ?? StudyTimeTracker.shared.persistenceError {
            LearningBanner(kind: .warning, message: error)
          }
          if let warning = Storage.shared.databaseRecoveryWarning {
            LearningBanner(kind: .warning, message: warning)
          }

          if let feedback = statusMessage ?? (coordinator.isShowingTransientFeedback ? coordinator.lastCaptureBanner : nil) {
            LearningBanner(kind: .success, message: feedback)
          }

          if hasLookupQuery {
            lookupSection
          } else {
            overview
            if !hasEnabledLexicons {
              lexiconLink
            }
            recentSection
          }
        }
        .frame(width: Self.panelWidth - Self.horizontalInset * 2, alignment: .leading)
        .padding(.horizontal, Self.horizontalInset)
        .padding(.vertical, 14)
      }
      .scrollIndicators(.hidden)
      .frame(width: Self.panelWidth, alignment: .leading)
      .clipped()
      .id(hasLookupQuery)

      Divider().opacity(0.55)

      footer
        .padding(.horizontal, Self.horizontalInset)
        .padding(.vertical, 10)
    }
    .animation(LearningMotion.resolve(LearningMotion.snappy, reduceMotion: reduceMotion), value: statusMessage)
    .animation(LearningMotion.resolve(LearningMotion.snappy, reduceMotion: reduceMotion), value: coordinator.isShowingTransientFeedback)
    .frame(width: Self.panelWidth, height: 430)
    .background(LearningCanvasBackdrop(style: visualStyle))
    .environment(\.learningVisualStyle, visualStyle)
    .tint(visualStyle.isDarkCanvas ? LearningTheme.darkAccent : nil)
    .accentColor(visualStyle.isDarkCanvas ? LearningTheme.darkAccent : nil)
    .preferredColorScheme(visualStyle.preferredColorScheme)
    .onAppear {
      statusMessage = nil
      schedulePopoverReload()
      performLookup(lookupQuery)
      StudyTimeTracker.shared.setPopoverVisible(true)
    }
    .onChange(of: repository.vocabularyVersion) {
      schedulePopoverReload()
    }
    .onDisappear {
      lookupTask?.cancel()
      lookupTask = nil
      statusClearTask?.cancel()
      statusClearTask = nil
      reloadTask?.cancel()
      reloadTask = nil
      // 面板关闭时丢弃一次性的查词与概览快照，避免隐藏期间继续占用常驻内存。
      lookupResults = []
      recentCaptures = []
      stats = StatisticsService.MenuCounts(captures: 0, due: 0, vocabulary: 0)
      statusMessage = nil
      optionalSentence = ""
      showSentenceField = false
      StudyTimeTracker.shared.setPopoverVisible(false)
    }
    .onChange(of: lookupQuery) { _, newValue in
      performLookup(newValue)
    }
  }

  private var captureControls: some View {
    HStack(spacing: 7) {
      HStack(spacing: 6) {
        Circle()
          .fill(capturePaused ? LearningTheme.amber : LearningTheme.accent)
          .frame(width: 7, height: 7)
        Text("RiC")
          .font(.system(size: 14, weight: .bold, design: .rounded))
      }

      SubtleTagPill(
        capturePaused ? NSLocalizedString("Paused", comment: "") : NSLocalizedString("Capturing", comment: ""),
        tint: capturePaused ? LearningTheme.amber : LearningTheme.accent
      )

      Spacer()

      KeycapBadge("⌘⇧L")

      Toggle("", isOn: Binding(
        get: { !capturePaused },
        set: { capturePaused = !$0 }
      ))
      .labelsHidden()
      .toggleStyle(.switch)
      .controlSize(.mini)
      .tint(LearningTheme.accent)
      .accessibilityLabel(capturePaused ? "Resume Quiet Capture" : "Pause Quiet Capture")
      .accessibilityIdentifier("capture-pause-switch")
    }
  }

  private var lookupField: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 6) {
        LearningSearchField(
          placeholder: NSLocalizedString("Look up or collect an English word…", comment: ""),
          text: $lookupQuery,
          onSubmit: { quickAddCurrentQuery() },
          accessibilityIdentifier: "quick-add-word-field"
        )

        if hasLookupQuery {
          Button {
            withAnimation(LearningMotion.resolve(LearningMotion.snappy, reduceMotion: reduceMotion)) {
              showSentenceField.toggle()
            }
          } label: {
            Image(systemName: showSentenceField ? "text.quote" : "plus.bubble")
              .font(.caption)
          }
          .buttonStyle(LearningGlassPillButtonStyle())
          .accessibilityLabel(showSentenceField ? "Hide Sentence Input" : "Add Original Sentence")

          let isMultiWord = lookupQuery.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: \.isWhitespace).count >= 2
          let autoSplitEnabled = Defaults[.autoExtractWordsFromPhrases]
          Button(isMultiWord ? (autoSplitEnabled ? "Extract & Collect" : "Collect Full Sentence") : "Collect") {
            quickAddCurrentQuery()
          }
          .buttonStyle(LearningPrimaryCTAButtonStyle(cornerRadius: 8))
          .accessibilityIdentifier("quick-add-word-button")
        }
      }

      if showSentenceField && hasLookupQuery {
        let sentenceShape = RoundedRectangle(cornerRadius: LearningTheme.itemCornerRadius, style: .continuous)
        TextField("Add a sentence…", text: $optionalSentence)
          .textFieldStyle(.plain)
          .font(.caption)
          .padding(.horizontal, 10)
          .padding(.vertical, 6)
          .background(LearningTheme.glassControlFill(for: colorScheme), in: sentenceShape)
          .overlay(
            sentenceShape.strokeBorder(
              LearningTheme.specularRimGradient(for: colorScheme),
              lineWidth: LearningTheme.thinBorderWidth
            )
          )
          .transition(.opacity.combined(with: .move(edge: .top)))
      }
    }
  }

  private var overview: some View {
    HStack(spacing: 8) {
      miniStatCard(title: NSLocalizedString("Captured Today", comment: ""), value: "\(stats.captures)", tint: LearningTheme.softBlue)
      miniStatCard(title: NSLocalizedString("Due", comment: ""), value: "\(stats.due)", tint: stats.due > 0 ? LearningTheme.amber : LearningTheme.accent)
      miniStatCard(title: NSLocalizedString("Total Words", comment: ""), value: "\(stats.vocabulary)", tint: .primary)
    }
  }

  private var lexiconLink: some View {
    Button {
      onOpenLexicons()
    } label: {
      HStack(spacing: 6) {
        Image(systemName: "books.vertical.fill")
          .font(.caption)
          .foregroundStyle(LearningTheme.softBlue)
        Text("Enable Local Lexicon")
          .font(.caption)
        Spacer()
        Image(systemName: "chevron.right")
          .font(.caption2)
          .foregroundStyle(.secondary)
      }
      .padding(.horizontal, 10)
      .padding(.vertical, 7)
      .background(
        LearningTheme.softBlue.opacity(0.10),
        in: RoundedRectangle(cornerRadius: LearningTheme.itemCornerRadius, style: .continuous)
      )
      .overlay(
        RoundedRectangle(cornerRadius: LearningTheme.itemCornerRadius, style: .continuous)
          .strokeBorder(LearningTheme.softBlue.opacity(0.22), lineWidth: LearningTheme.thinBorderWidth)
      )
    }
    .buttonStyle(.plain)
  }

  private var lookupSection: some View {
    VStack(alignment: .leading, spacing: 6) {
      sectionTitle(NSLocalizedString("Lexicon Match", comment: ""))

      if isLookingUp {
        Text("Looking up…")
          .font(.caption)
          .foregroundStyle(.secondary)
      } else if lookupResults.isEmpty {
        Text("No match — collect directly")
          .font(.caption)
          .foregroundStyle(.secondary)
        if !hasEnabledLexicons {
          lexiconLink
        }
      } else {
        ForEach(lookupResults.prefix(5), id: \.entry.id) { item in
          HStack(alignment: .top, spacing: 6) {
            VStack(alignment: .leading, spacing: 2) {
              HStack(spacing: 5) {
                Text(item.entry.word)
                  .font(.subheadline.weight(.semibold))
                  .lineLimit(1)
                  .layoutPriority(1)
                if let phonetic = item.entry.phonetic, !phonetic.isEmpty {
                  Text("/\(phonetic)/")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                }
                Text(item.sourceName)
                  .font(.caption2.weight(.medium))
                  .foregroundStyle(.secondary)
                  .lineLimit(1)
              }
              if let meaning = item.entry.meaning {
                Text(meaning.replacingOccurrences(of: "\n", with: " "))
                  .font(.caption)
                  .foregroundStyle(.secondary)
                  .lineLimit(2)
              }
            }
            Spacer(minLength: 4)
            Button {
              addFromLookup(item.entry, sourceName: item.sourceName)
            } label: {
              Image(systemName: "plus.circle.fill")
                .font(.body)
                .foregroundStyle(LearningTheme.accent)
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(format: "Collect %@", String(describing: item.entry.word)))
          }
          .padding(.vertical, 6)
          .padding(.horizontal, 8)
          .background(
            LearningTheme.glassControlFill(for: colorScheme),
            in: RoundedRectangle(cornerRadius: LearningTheme.itemCornerRadius, style: .continuous)
          )
          .overlay(
            RoundedRectangle(cornerRadius: LearningTheme.itemCornerRadius, style: .continuous)
              .strokeBorder(
                LearningTheme.specularRimGradient(for: colorScheme),
                lineWidth: LearningTheme.thinBorderWidth
              )
          )
        }
      }
    }
  }

  private var recentSection: some View {
    VStack(alignment: .leading, spacing: 6) {
      sectionTitle(NSLocalizedString("Recent Captures", comment: ""))

      if recentCaptures.isEmpty {
        Text(capturePaused ? "Capture paused" : "Nothing captured yet")
          .font(.caption)
          .foregroundStyle(.secondary)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.vertical, 10)
      } else {
        ForEach(recentCaptures, id: \.id) { capture in
          RecentCapturePopoverRow(capture: capture) {
            if let vocabId = capture.vocabulary?.id {
              onSelectVocabulary(vocabId)
            } else {
              onOpenMainWindow()
            }
          }
        }
      }
    }
  }

  private var footer: some View {
    HStack(spacing: 8) {
      Button {
        onOpenMainWindow()
      } label: {
        Label("Open Learning Window", systemImage: "book")
          .font(.caption.weight(.semibold))
      }
      .buttonStyle(LearningPrimaryCTAButtonStyle(cornerRadius: 8))
      .accessibilityIdentifier("open-learning-window")

      if stats.due > 0 {
        Button("Start Review", action: onOpenReview)
          .buttonStyle(LearningGlassPillButtonStyle(tint: LearningTheme.accent))
          .accessibilityLabel(String(format: "Start Review — %@ words due", String(describing: stats.due)))
      }

      Spacer(minLength: 0)

      Button {
        onOpenPreferences()
      } label: {
        Image(systemName: "gearshape")
      }
      .buttonStyle(LearningGlassPillButtonStyle())
      .accessibilityLabel("Preferences")

      Button {
        onQuit()
      } label: {
        Image(systemName: "power")
      }
      .buttonStyle(LearningGlassPillButtonStyle())
      .accessibilityLabel("Quit RiC")
    }
  }

  private func sectionTitle(_ title: String) -> some View {
    Text(title)
      .font(.caption.weight(.semibold))
      .foregroundStyle(.secondary)
      .accessibilityAddTraits(.isHeader)
  }

  private func miniStatCard(title: String, value: String, tint: Color) -> some View {
    VStack(spacing: 2) {
      Text(value)
        .font(.system(size: 16, weight: .bold, design: .rounded).monospacedDigit())
        .foregroundStyle(tint)
      Text(title)
        .font(.caption2)
        .foregroundStyle(.secondary)
    }
    .frame(maxWidth: .infinity)
    .arcGlassCard(cornerRadius: LearningTheme.itemCornerRadius, padding: 8)
  }

  private func showTransientStatus(_ message: String) {
    statusMessage = message
    statusClearTask?.cancel()
    statusClearTask = Task { @MainActor in
      try? await Task.sleep(for: .seconds(2.5))
      if !Task.isCancelled {
        statusMessage = nil
      }
    }
  }

  private func performLookup(_ query: String) {
    lookupTask?.cancel()
    let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
    lookupResults = []
    isLookingUp = !trimmed.isEmpty
    guard !trimmed.isEmpty else { return }

    let sources = repository.lexiconSourceRepository.enabledLexiconDescriptors()
    lookupTask = Task {
      try? await Task.sleep(for: .milliseconds(180))
      guard !Task.isCancelled else { return }
      let matcher = LexiconMatcher(store: Storage.shared.lexiconStore)
      let results = (try? await matcher.search(query: trimmed, sources: sources, limit: 8)) ?? []
      guard !Task.isCancelled else { return }
      await MainActor.run {
        if lookupQuery.trimmingCharacters(in: .whitespacesAndNewlines) == trimmed {
          lookupResults = results
          isLookingUp = false
        }
      }
    }
  }

  private func addFromLookup(_ entry: LexiconEntry, sourceName: String) {
    let match = LexiconMatchResult(entry: entry, sourceName: sourceName, strategy: .exactSurface)
    _ = repository.vocabularyRepository.addManualVocabulary(
      word: entry.word,
      surfaceForm: lookupQuery.trimmingCharacters(in: .whitespacesAndNewlines),
      contextSentence: optionalSentence,
      matchResult: match
    )
    guard repository.persistenceError == nil else { return }
    showTransientStatus(String(format: "Collected: %@ [%@]", String(describing: entry.word), String(describing: sourceName)))
    lookupQuery = ""
    optionalSentence = ""
    lookupResults = []
    showSentenceField = false
  }

  private func quickAddCurrentQuery() {
    let trimmed = lookupQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return }

    if let first = lookupResults.first, first.entry.normalizedWord == trimmed.lowercased() {
      addFromLookup(first.entry, sourceName: first.sourceName)
      return
    }

    let sources = repository.lexiconSourceRepository.enabledLexiconDescriptors()
    let sentence = optionalSentence

    let extractWords = Defaults[.autoExtractWordsFromPhrases]
      && trimmed.split(whereSeparator: \.isWhitespace).count >= 2
    let filterCodeTokens = Defaults[.filterCodeTokens]

    Task {
      let matcher = LexiconMatcher(store: Storage.shared.lexiconStore)
      if extractWords {
        let extracted = await Self.extractWords(from: trimmed, filterCodeTokens: filterCodeTokens)
        if !extracted.isEmpty {
          var matches: [LexiconMatchResult?] = []
          for candidate in extracted {
            let match = try? await matcher.match(
              surfaceForm: candidate.surfaceForm,
              lemma: candidate.lemma,
              contextSentence: candidate.contextSentence,
              sources: sources
            )
            matches.append(match)
          }
          let saved = zip(extracted, matches).map { candidate, match in
            repository.vocabularyRepository.addManualVocabulary(
              word: match?.entry.word ?? candidate.lemma ?? candidate.surfaceForm,
              surfaceForm: candidate.surfaceForm,
              contextSentence: sentence.isEmpty ? candidate.contextSentence : sentence,
              matchResult: match,
              sourceAppName: NSLocalizedString("Dialogue Word Extraction", comment: ""),
              deferSave: true
            )
          }
          guard repository.saveContext() else { return }
          for (vocabulary, match) in zip(saved, matches) where match == nil {
            repository.aiEnrichmentService.scheduleAutoAIEnrichmentIfEnabled(for: vocabulary)
          }
          let preview = saved.prefix(3).map(\.displayWord).joined(separator: ", ")
          let more = saved.count > 3 ? NSLocalizedString(" etc.", comment: "") : ""
          showTransientStatus(String(format: "%@ words extracted and collected: %@%@", String(describing: saved.count), String(describing: preview), String(describing: more)))
          clearQuickAddInput(ifMatching: trimmed)
          return
        }
      }

      let match = try? await matcher.match(
        surfaceForm: trimmed,
        contextSentence: sentence.isEmpty ? nil : sentence,
        sources: sources
      )
      let vocabulary = repository.vocabularyRepository.addManualVocabulary(
        word: trimmed,
        surfaceForm: trimmed,
        contextSentence: sentence,
        matchResult: match
      )
      guard repository.persistenceError == nil else { return }
      let tag = match.map { " [\($0.sourceName)]" } ?? NSLocalizedString("[No lexicon match]", comment: "")
      showTransientStatus(String(format: "Collected: %@%@", String(describing: vocabulary.displayWord), String(describing: tag)))
      clearQuickAddInput(ifMatching: trimmed)
    }
  }

  @concurrent private static func extractWords(from text: String, filterCodeTokens: Bool) async -> [FilteredCaptureCandidate] {
    CaptureFilterPipeline.extractDialogueWords(from: text, filterCodeTokens: filterCodeTokens)
  }

  private func clearQuickAddInput(ifMatching query: String) {
    guard lookupQuery.trimmingCharacters(in: .whitespacesAndNewlines) == query else { return }
    lookupQuery = ""
    optionalSentence = ""
    lookupResults = []
    showSentenceField = false
  }

}

private struct RecentCapturePopoverRow: View {
  let capture: Capture
  let onTap: () -> Void

  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var isHovered = false

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: LearningTheme.itemCornerRadius, style: .continuous)
    Button(action: onTap) {
      VStack(alignment: .leading, spacing: 3) {
        HStack(spacing: 6) {
          Text(capture.vocabulary?.displayWord ?? capture.surfaceForm)
            .font(.subheadline.weight(.medium))
            .foregroundStyle(.primary)
            .lineLimit(1)
            .layoutPriority(1)
          if let lexicon = capture.vocabulary?.matchedLexiconName {
            Text(lexicon)
              .font(.caption2)
              .foregroundStyle(.secondary)
              .lineLimit(1)
          }
          Spacer(minLength: 4)
          if let app = capture.sourceAppName {
            Text(app)
              .font(.caption2)
              .foregroundStyle(.secondary)
              .lineLimit(1)
              .frame(maxWidth: 96, alignment: .trailing)
          }
          Image(systemName: "chevron.right")
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(.tertiary)
        }
        if let sentence = capture.contextSentence, !sentence.isEmpty {
          Text(sentence)
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        } else if let meaning = capture.vocabulary?.meaning {
          Text(meaning.replacingOccurrences(of: "\n", with: " "))
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.vertical, 7)
      .padding(.horizontal, 9)
      .background(
        shape.fill(LearningTheme.glassControlFill(for: colorScheme, isHovered: isHovered))
      )
      .overlay(
        shape.strokeBorder(
          LearningTheme.specularRimGradient(for: colorScheme, isHovered: isHovered),
          lineWidth: LearningTheme.thinBorderWidth
        )
      )
      .contentShape(shape)
    }
    .buttonStyle(.plain)
    .onHover { hovering in
      withAnimation(LearningMotion.resolve(LearningMotion.hover, reduceMotion: reduceMotion)) {
        isHovered = hovering
      }
    }
  }
}

#if DEBUG
#Preview(NSLocalizedString("Menu Bar Popover", comment: "")) {
  LearningRepository.shared.seedPreviewDataIfNeeded()
  return MenuBarPopoverView(
    onOpenMainWindow: {},
    onOpenReview: {},
    onOpenLexicons: {},
    onOpenPreferences: {},
    onSelectVocabulary: { _ in },
    onQuit: {}
  )
}
#endif
