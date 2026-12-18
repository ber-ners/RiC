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

  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  @State private var coordinator = CaptureCoordinator.shared
  @State private var repository = LearningRepository.shared
  @Default(.ignoreEvents) private var capturePaused
  @Default(.learningVisualStyle) private var visualStyle
  @Default(.learningAccentHex) private var accentHex
  @Default(.learningCustomAccentEnabled) private var customAccentEnabled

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

  /// 强调色环境令牌：读取偏好确保切换主题强调色时 Popover 实时刷新。
  private var currentAccentToken: LearningAccentToken {
    _ = (accentHex, customAccentEnabled)
    return LearningAccentToken(
      hex: accentHex,
      isCustomEnabled: customAccentEnabled,
      isLightCanvas: !visualStyle.isDarkCanvas
    )
  }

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
      lookupField
        .padding(.horizontal, Self.horizontalInset)
        .padding(.vertical, 12)
        .background(LearningTheme.nestedOverlay(for: visualStyle, alpha: 0.025))

      Rectangle()
        .fill(LearningTheme.hairline(for: visualStyle))
        .frame(height: 0.75)

      ScrollView {
        VStack(alignment: .leading, spacing: 10) {
          Group {
            if let error = repository.persistenceError ?? StudyTimeTracker.shared.persistenceError {
              LearningBanner(kind: .warning, message: error)
            }
            if let warning = Storage.shared.databaseRecoveryWarning {
              LearningBanner(kind: .warning, message: warning)
            }

            if let feedback = statusMessage ?? (coordinator.isShowingTransientFeedback ? coordinator.lastCaptureBanner : nil) {
              LearningBanner(kind: .success, message: feedback)
                .transition(.opacity)
            }
          }
          .animation(LearningMotion.resolve(LearningMotion.reveal, reduceMotion: reduceMotion), value: statusMessage)
          .animation(LearningMotion.resolve(LearningMotion.reveal, reduceMotion: reduceMotion), value: coordinator.isShowingTransientFeedback)

          if hasLookupQuery {
            lookupSection
          } else {
            captureStatusSection
            overview
            if !hasEnabledLexicons {
              lexiconLink
            }
            recentSection
          }
        }
        .frame(width: Self.panelWidth - Self.horizontalInset * 2, alignment: .leading)
        .padding(.horizontal, Self.horizontalInset)
        .padding(.vertical, 12)
      }
      .scrollIndicators(.hidden)
      .frame(width: Self.panelWidth, alignment: .leading)
      .clipped()

      Rectangle()
        .fill(LearningTheme.hairline(for: visualStyle))
        .frame(height: 0.75)

      footer
        .padding(.horizontal, Self.horizontalInset)
        .padding(.vertical, 10)
    }
    .frame(width: Self.panelWidth, height: 430)
    .background {
      if visualStyle.isGlassAmbient {
        // Popover 是独立窗口：仅保留单层 `.popover` 背后模糊，避免嵌套窗口级模糊掉帧。
        MarginLayeredGlassBackground(layer: .popover)
      } else {
        LearningCanvasBackdrop(style: visualStyle)
      }
    }
    .environment(\.learningVisualStyle, visualStyle)
    .environment(\.learningAccentToken, currentAccentToken)
    .tint(LearningTheme.primaryAccent(for: visualStyle))
    .accentColor(LearningTheme.primaryAccent(for: visualStyle))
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

  private var captureStatusSection: some View {
    let statusTint = capturePaused ? LearningTheme.amber : LearningTheme.pomodoroGreen
    let statusText = capturePaused
      ? NSLocalizedString("Paused", comment: "")
      : NSLocalizedString("Capturing", comment: "")
    let statusDetail = capturePaused
      ? NSLocalizedString("Selections stay untouched until you resume.", comment: "")
      : NSLocalizedString("Selected text is collected quietly.", comment: "")
    let switchLabel = capturePaused
      ? NSLocalizedString("Resume Quiet Capture", comment: "")
      : NSLocalizedString("Pause Quiet Capture", comment: "")
    let shape = RoundedRectangle(cornerRadius: LearningTheme.itemCornerRadius, style: .continuous)

    return HStack(spacing: 10) {
      ZStack {
        if !capturePaused {
          Circle()
            .stroke(statusTint.opacity(0.32), lineWidth: 1.25)
            .frame(width: 16, height: 16)
        }
        Circle()
          .fill(statusTint)
          .frame(width: 7, height: 7)
      }
      .frame(width: 16, height: 16)

      VStack(alignment: .leading, spacing: 1) {
        Text(statusText)
          .font(.caption.weight(.semibold))
          .foregroundStyle(LearningTheme.primaryText(for: visualStyle))
        Text(statusDetail)
          .font(.caption2)
          .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
          .lineLimit(1)
      }

      Spacer(minLength: 6)

      Toggle("", isOn: Binding(
        get: { !capturePaused },
        set: { capturePaused = !$0 }
      ))
      .labelsHidden()
      .toggleStyle(.switch)
      .controlSize(.mini)
      .tint(statusTint)
      .accessibilityLabel(switchLabel)
      .accessibilityValue(statusText)
      .accessibilityIdentifier("capture-pause-switch")
    }
    .padding(.horizontal, 10)
    .padding(.vertical, 8)
    .background(shape.fill(LearningTheme.nestedSurfaceFill(for: visualStyle)))
    .overlay(
      shape.strokeBorder(
        LearningTheme.nestedSurfaceBorder(for: visualStyle),
        lineWidth: LearningTheme.thinBorderWidth
      )
    )
  }

  private var lookupField: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 8) {
        LearningSearchField(
          placeholder: NSLocalizedString("Look up or collect an English word…", comment: ""),
          text: $lookupQuery,
          onSubmit: { quickAddCurrentQuery() },
          accessibilityIdentifier: "quick-add-word-field"
        )

        if hasLookupQuery {
          Button {
            withAnimation(LearningMotion.resolve(LearningMotion.disclosure, reduceMotion: reduceMotion)) {
              showSentenceField.toggle()
            }
          } label: {
            Image(systemName: showSentenceField ? "text.quote" : "plus.bubble")
              .font(.caption)
          }
          .buttonStyle(LearningGlassPillButtonStyle())
          .accessibilityLabel(NSLocalizedString(showSentenceField ? "Hide Sentence Input" : "Add Original Sentence", comment: ""))

          let isMultiWord = lookupQuery.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: \.isWhitespace).count >= 2
          let autoSplitEnabled = Defaults[.autoExtractWordsFromPhrases]
          let collectTitle = NSLocalizedString(
            isMultiWord
              ? (autoSplitEnabled ? "Extract & Collect" : "Collect Full Sentence")
              : "Collect",
            comment: ""
          )
          Button(collectTitle) {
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
          .background(LearningTheme.controlSurfaceFill(for: visualStyle), in: sentenceShape)
          .overlay(
            sentenceShape.strokeBorder(
              LearningTheme.controlSurfaceBorder(for: visualStyle),
              lineWidth: LearningTheme.thinBorderWidth
            )
          )
          .transition(.opacity)
      }
    }
    .animation(LearningMotion.resolve(LearningMotion.disclosure, reduceMotion: reduceMotion), value: showSentenceField)
  }

  private var overview: some View {
    HStack(spacing: 8) {
      miniStatCard(title: NSLocalizedString("Captured Today", comment: ""), value: stats.captures, tint: LearningTheme.softBlue)
      miniStatCard(title: NSLocalizedString("Due", comment: ""), value: stats.due, tint: stats.due > 0 ? LearningTheme.warningOrange : LearningTheme.pomodoroGreen)
      miniStatCard(title: NSLocalizedString("Total Words", comment: ""), value: stats.vocabulary, tint: LearningTheme.primaryText(for: visualStyle))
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
        Text(NSLocalizedString("Enable Local Lexicon", comment: ""))
          .font(.caption)
        Spacer()
        Image(systemName: "chevron.right")
          .font(.caption2)
          .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
      }
      .padding(.horizontal, 10)
      .padding(.vertical, 7)
      .background(
        LearningTheme.softBlue.opacity(0.10),
        in: RoundedRectangle(cornerRadius: LearningTheme.itemCornerRadius, style: .continuous)
      )
      .overlay(
        RoundedRectangle(cornerRadius: LearningTheme.itemCornerRadius, style: .continuous)
          .strokeBorder(LearningTheme.softBlue.opacity(0.24), lineWidth: LearningTheme.thinBorderWidth)
      )
    }
    .buttonStyle(MarginPressButtonStyle(scale: 0.985, opacity: 0.92))
  }

  private var lookupSection: some View {
    VStack(alignment: .leading, spacing: 6) {
      sectionTitle(NSLocalizedString("Lexicon Match", comment: ""))

      if isLookingUp {
        Text(NSLocalizedString("Looking up…", comment: ""))
          .font(.caption)
          .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
      } else if lookupResults.isEmpty {
        Text(NSLocalizedString("No match — collect directly", comment: ""))
          .font(.caption)
          .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
        if !hasEnabledLexicons {
          lexiconLink
        }
      } else {
        ForEach(lookupResults.prefix(5), id: \.entry.id) { item in
          LookupResultPopoverRow(
            entry: item.entry,
            sourceName: item.sourceName
          ) {
            addFromLookup(item.entry, sourceName: item.sourceName)
          }
        }
      }
    }
  }

  private var recentSection: some View {
    VStack(alignment: .leading, spacing: 6) {
      sectionTitle(NSLocalizedString("Recent Captures", comment: ""))

      if recentCaptures.isEmpty {
        Text(verbatim: capturePaused
          ? NSLocalizedString("Capture paused", comment: "")
          : NSLocalizedString("Nothing captured yet", comment: ""))
          .font(.caption)
          .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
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
        Label(NSLocalizedString("Open Learning Window", comment: ""), systemImage: "book")
          .font(.caption.weight(.semibold))
      }
      .buttonStyle(LearningPrimaryCTAButtonStyle(cornerRadius: 8))
      .accessibilityIdentifier("open-learning-window")

      if stats.due > 0 {
        Button {
          onOpenReview()
        } label: {
          HStack(spacing: 5) {
            Text(NSLocalizedString("Start Review", comment: ""))
            Text(verbatim: "\(stats.due)")
              .font(.caption2.weight(.semibold).monospacedDigit())
              .padding(.horizontal, 5)
              .padding(.vertical, 1)
              .background(
                Capsule().fill(LearningTheme.accent.opacity(0.16))
              )
          }
        }
        .buttonStyle(LearningGlassPillButtonStyle(tint: LearningTheme.accent))
        .accessibilityLabel(String(format: NSLocalizedString("Start Review — %@ words due", comment: ""), String(describing: stats.due)))
      }

      Spacer(minLength: 0)

      Button {
        onOpenPreferences()
      } label: {
        Image(systemName: "gearshape")
      }
      .buttonStyle(LearningGlassPillButtonStyle())
      .accessibilityLabel(NSLocalizedString("Preferences", comment: ""))

      Button {
        onQuit()
      } label: {
        Image(systemName: "power")
      }
      .buttonStyle(LearningGlassPillButtonStyle())
      .accessibilityLabel(NSLocalizedString("Quit RiC", comment: ""))
    }
  }

  private func sectionTitle(_ title: String) -> some View {
    Text(title)
      .font(.caption.weight(.semibold))
      .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
      .accessibilityAddTraits(.isHeader)
  }

  private func miniStatCard(title: String, value: Int, tint: Color) -> some View {
    let shape = RoundedRectangle(cornerRadius: LearningTheme.itemCornerRadius, style: .continuous)
    return VStack(spacing: 2) {
      MarginNumericText(
        value: value,
        font: .system(size: 16, weight: .bold, design: .rounded).monospacedDigit(),
        color: tint
      )
      Text(title)
        .font(.caption2)
        .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
    }
    .frame(maxWidth: .infinity)
    .padding(.vertical, 8)
    .padding(.horizontal, 6)
    .background(
      shape.fill(LearningTheme.nestedSurfaceFill(for: visualStyle))
    )
    .overlay(
      shape.strokeBorder(
        LearningTheme.nestedSurfaceBorder(for: visualStyle),
        lineWidth: LearningTheme.thinBorderWidth
      )
    )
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
    showTransientStatus(String(format: NSLocalizedString("Collected: %@ [%@]", comment: ""), String(describing: entry.word), String(describing: sourceName)))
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
          showTransientStatus(String(format: NSLocalizedString("%@ words extracted and collected: %@%@", comment: ""), String(describing: saved.count), String(describing: preview), String(describing: more)))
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
      showTransientStatus(String(format: NSLocalizedString("Collected: %@%@", comment: ""), String(describing: vocabulary.displayWord), String(describing: tag)))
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

  @Environment(\.learningVisualStyle) private var visualStyle
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var isHovered = false

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: LearningTheme.itemCornerRadius, style: .continuous)
    Button(action: onTap) {
      VStack(alignment: .leading, spacing: 3) {
        HStack(spacing: 6) {
          Text(capture.vocabulary?.displayWord ?? capture.surfaceForm)
            .font(.subheadline.weight(.medium))
            .foregroundStyle(LearningTheme.primaryText(for: visualStyle))
            .lineLimit(1)
            .layoutPriority(1)
          if let lexicon = capture.vocabulary?.matchedLexiconName {
            Text(lexicon)
              .font(.caption2)
              .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
              .lineLimit(1)
          }
          Spacer(minLength: 4)
          if let app = capture.sourceAppName {
            Text(app)
              .font(.caption2)
              .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
              .lineLimit(1)
              .frame(maxWidth: 96, alignment: .trailing)
          }
          Image(systemName: "chevron.right")
            .font(LearningFont.pt9Semibold)
            .foregroundStyle(LearningTheme.secondaryText(for: visualStyle).opacity(isHovered ? 0.9 : 0.55))
        }
        if let sentence = capture.contextSentence, !sentence.isEmpty {
          Text(sentence)
            .font(.caption)
            .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
            .lineLimit(1)
        } else if let meaning = capture.vocabulary?.meaning {
          Text(meaning.replacingOccurrences(of: "\n", with: " "))
            .font(.caption)
            .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
            .lineLimit(1)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.vertical, 7)
      .padding(.horizontal, 9)
      .background(
        shape.fill(LearningTheme.nestedSurfaceFill(for: visualStyle, isHovered: isHovered))
      )
      .overlay(
        shape.strokeBorder(
          isHovered
            ? LearningTheme.hairline(for: visualStyle, elevated: true)
            : LearningTheme.nestedSurfaceBorder(for: visualStyle),
          lineWidth: LearningTheme.thinBorderWidth
        )
      )
      .contentShape(shape)
    }
    .buttonStyle(MarginPressButtonStyle(scale: 0.985, opacity: 0.92))
    .onHover { hovering in
      withAnimation(LearningMotion.resolve(LearningMotion.hover, reduceMotion: reduceMotion)) {
        isHovered = hovering
      }
    }
  }
}

private struct LookupResultPopoverRow: View {
  let entry: LexiconEntry
  let sourceName: String
  let onCollect: () -> Void

  @Environment(\.learningVisualStyle) private var visualStyle
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var isHovered = false

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: LearningTheme.itemCornerRadius, style: .continuous)
    HStack(alignment: .top, spacing: 6) {
      VStack(alignment: .leading, spacing: 2) {
        HStack(spacing: 5) {
          Text(entry.word)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(LearningTheme.primaryText(for: visualStyle))
            .lineLimit(1)
            .layoutPriority(1)
          if let phonetic = entry.phonetic, !phonetic.isEmpty {
            Text(verbatim: "/\(phonetic)/")
              .font(.caption2)
              .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
              .lineLimit(1)
          }
          Text(sourceName)
            .font(.caption2.weight(.medium))
            .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
            .lineLimit(1)
        }
        if let meaning = entry.meaning {
          Text(meaning.replacingOccurrences(of: "\n", with: " "))
            .font(.caption)
            .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
            .lineLimit(2)
        }
      }
      Spacer(minLength: 4)
      Button(action: onCollect) {
        Image(systemName: "plus.circle.fill")
          .font(.body)
          .foregroundStyle(LearningTheme.primaryAccent(for: visualStyle))
          .frame(width: 24, height: 24)
          .contentShape(Rectangle())
      }
      .buttonStyle(MarginPressButtonStyle(scale: 0.9, opacity: 0.85))
      .accessibilityLabel(String(format: NSLocalizedString("Collect %@", comment: ""), String(describing: entry.word)))
    }
    .padding(.vertical, 6)
    .padding(.horizontal, 8)
    .background(
      shape.fill(LearningTheme.nestedSurfaceFill(for: visualStyle, isHovered: isHovered))
    )
    .overlay(
      shape.strokeBorder(
        isHovered
          ? LearningTheme.hairline(for: visualStyle, elevated: true)
          : LearningTheme.nestedSurfaceBorder(for: visualStyle),
        lineWidth: LearningTheme.thinBorderWidth
      )
    )
    .contentShape(shape)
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
