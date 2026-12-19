import AppKit
import Defaults
import SwiftUI
import UniformTypeIdentifiers

/// 设置页面 3：学习（学习来源、今日学习计划、选词优先级、释义与 AI）。
struct LearningSettingsPage: View {
  var onStartWordbook: (() -> Void)? = nil
  var dailyReviewPlan: DailyReviewPlan? = nil

  @Environment(\.learningVisualStyle) private var visualStyle
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  // A. 学习来源
  @Default(.learningSourceCapturedEnabled) private var learningSourceCapturedEnabled
  @Default(.learningSourceWordbookEnabled) private var learningSourceWordbookEnabled
  @Default(.learningSourceManualEnabled) private var learningSourceManualEnabled
  @Default(.activeWordbookId) private var activeWordbookId

  // B. 今日学习计划（新词上限与每日学习时长目标统一收口在本页）
  @Default(.dailyWordbookWordLimit) private var dailyWordbookWordLimit
  @Default(.dailyNewWordLimit) private var dailyNewWordLimit
  @Default(.dailyStudyMinutesGoal) private var dailyStudyMinutesGoal

  // C. 选词优先级
  @Default(.wordSelectionPriorities) private var wordSelectionPriorities
  @Default(.wordbookSelectionMode) private var wordbookSelectionMode

  // D. 释义与 AI
  @Default(.localDictionaryFallbackEnabled) private var localDictionaryFallbackEnabled
  @Default(.deepSeekBaseURL) private var deepSeekBaseURL
  @Default(.deepSeekModel) private var deepSeekModel
  @Default(.autoEnrichUnmatchedWithAI) private var autoEnrichUnmatchedWithAI

  @State private var repository = LearningRepository.shared
  @State private var apiKeyStore = DeepSeekAPIKeyStore.shared
  @State private var draggedPriority: WordSelectionPriority? = nil
  @State private var isTestingDeepSeek = false
  @State private var deepSeekTestStatus: (ok: Bool, message: String)? = nil

  var body: some View {
    SettingsPageScrollContainer {
      learningSourcesSection
      dailyPlanSection
      selectionPrioritySection
      definitionAndAISection
    }
    .onAppear {
      let normalized = WordSelectionPriority.normalized(wordSelectionPriorities)
      if normalized != wordSelectionPriorities {
        wordSelectionPriorities = normalized
      }
    }
  }

  // MARK: - A. 学习来源

  private var learningSourcesSection: some View {
    let books = repository.lexiconSourceRepository.fetchLexiconSources()
    let selectedBookID = books.first { $0.id.uuidString == activeWordbookId }?.id

    return SettingsSectionCard(
      NSLocalizedString("Study Sources", comment: "")
    ) {
      SettingsToggleRow(
        title: NSLocalizedString("Words Captured While Reading", comment: ""),
        isOn: $learningSourceCapturedEnabled
      )

      SettingsRowDivider()

      SettingsToggleRow(
        title: NSLocalizedString("Preset Wordbooks", comment: ""),
        isOn: $learningSourceWordbookEnabled
      )

      if learningSourceWordbookEnabled {
        SettingsRow(
          title: NSLocalizedString("Current Wordbook", comment: ""),
          indentLevel: 1
        ) {
          Picker("Current Wordbook", selection: Binding(
            get: { selectedBookID },
            set: { id in repository.wordbookService.setActiveWordbook(books.first { $0.id == id }) }
          )) {
            Text("No Wordbook Selected").tag(nil as UUID?)
            ForEach(books) { book in
              Text(book.name).tag(Optional(book.id))
            }
          }
          .labelsHidden()
          .frame(width: 210)
        }
      }

      SettingsRowDivider()

      SettingsToggleRow(
        title: NSLocalizedString("Manually Added Words", comment: ""),
        isOn: $learningSourceManualEnabled
      )
    }
  }

  // MARK: - B. 今日学习计划

  private var dailyPlanSection: some View {
    let books = repository.lexiconSourceRepository.fetchLexiconSources()
    let hasSelectedBook = learningSourceWordbookEnabled
      && books.contains { $0.id.uuidString == activeWordbookId }
    let usage = dailyReviewPlan?.usage ?? repository.dailyReviewUsage()
    let remainingFirstNew = max(0, dailyNewWordLimit - usage.firstReviews)

    return SettingsSectionCard(
      NSLocalizedString("Today's Study Plan", comment: "")
    ) {
      if let onStartWordbook {
        Button("Learn New Words", action: onStartWordbook)
          .buttonStyle(LearningPrimaryCTAButtonStyle(cornerRadius: 8))
          .disabled(!hasSelectedBook)
      }
    } content: {
      SettingsStepperRow(
        title: NSLocalizedString("Daily New Word Limit", comment: ""),
        value: Binding(
          get: { dailyWordbookWordLimit },
          set: { repository.wordbookService.updateDailyWordbookLimit($0) }
        ),
        range: 5...200,
        step: 5,
        unit: NSLocalizedString("Word", comment: ""),
        isDisabled: !learningSourceWordbookEnabled
      )

      SettingsRowDivider()

      SettingsStepperRow(
        title: NSLocalizedString("Daily First-Learn Limit", comment: ""),
        subtitle: String(format: "%@ studied today · %@ left", String(describing: usage.firstReviews), String(describing: remainingFirstNew)),
        value: $dailyNewWordLimit,
        range: 5...200,
        step: 5,
        unit: NSLocalizedString("Word", comment: "")
      )

      SettingsRowDivider()

      SettingsStepperRow(
        title: NSLocalizedString("Daily Study Time Goal", comment: ""),
        value: $dailyStudyMinutesGoal,
        range: 5...180,
        step: 5,
        unit: NSLocalizedString("minutes", comment: "")
      )
    }
  }

  // MARK: - C. 选词优先级

  private var selectionPrioritySection: some View {
    let ordered = WordSelectionPriority.normalized(wordSelectionPriorities)

    return SettingsSectionCard(
      NSLocalizedString("Word Selection Priority", comment: "")
    ) {
      if ordered != WordSelectionPriority.defaultOrder {
        Button("Restore Default Order") {
          updatePriorities(WordSelectionPriority.defaultOrder)
        }
        .buttonStyle(.link)
        .font(.caption)
      }
    } content: {
      VStack(spacing: 6) {
        ForEach(Array(ordered.enumerated()), id: \.element.id) { index, item in
          priorityRow(item: item, index: index, total: ordered.count)
            .onDrag {
              draggedPriority = item
              return NSItemProvider(object: item.rawValue as NSString)
            }
            .onDrop(
              of: [UTType.text],
              delegate: PriorityReorderDropDelegate(
                targetItem: item,
                items: ordered,
                draggedItem: $draggedPriority,
                onReorder: { newOrder in
                  updatePriorities(newOrder)
                }
              )
            )
        }
      }
      .padding(.vertical, 6)

      SettingsRowDivider()

      SettingsRow(
        title: NSLocalizedString("Wordbook Ranking Engine", comment: "")
      ) {
        Picker("Wordbook Ranking Engine", selection: $wordbookSelectionMode) {
          ForEach(WordbookSelectionMode.allCases, id: \.self) { mode in
            Text(mode.title).tag(mode)
          }
        }
        .labelsHidden()
        .frame(width: 220)
        .help(wordbookSelectionDetails)
      }

      if wordbookSelectionMode == .contextWithAI {
        DisclosureGroup(NSLocalizedString("Data Sent to DeepSeek", comment: "")) {
          Text("Candidate words, definitions, yesterday's captures, sentence excerpts and source app names only — no local database files or private information.")
            .font(.caption)
            .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 4)
        }
        .font(.caption)
        .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
        .padding(.bottom, 6)
      }
    }
  }

  private func priorityRow(item: WordSelectionPriority, index: Int, total: Int) -> some View {
    let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
    let isDragging = draggedPriority == item
    let aiUnavailableNote = (item == .aiRanking && !apiKeyStore.hasConfiguredKey)

    return HStack(spacing: 10) {
      Image(systemName: "line.3.horizontal")
        .font(.caption)
        .foregroundStyle(.tertiary)
        .frame(width: 14)

      Text("\(index + 1)")
        .font(LearningFont.pt11Bold.monospacedDigit())
        .foregroundStyle(LearningTheme.primaryAccent(for: visualStyle))
        .frame(width: 20, height: 20)
        .background(
          Circle().fill(LearningTheme.accentBadgeFill(for: visualStyle))
        )

      HStack(spacing: 6) {
        Text(item.title)
          .font(LearningFont.pt13Medium)
          .foregroundStyle(LearningTheme.primaryText(for: visualStyle))
        if aiUnavailableNote {
          SubtleTagPill("No API Key", tint: LearningTheme.warningOrange)
        }
      }

      Spacer(minLength: 8)

      HStack(spacing: 2) {
        Button {
          movePriority(from: index, offset: -1)
        } label: {
          Image(systemName: "chevron.up")
            .font(LearningFont.pt10Semibold)
            .frame(width: 22, height: 22)
        }
        .buttonStyle(.plain)
        .foregroundStyle(index == 0 ? .quaternary : .secondary)
        .disabled(index == 0)
        .accessibilityLabel(String(format: "Move Up %@", String(describing: item.title)))

        Button {
          movePriority(from: index, offset: 1)
        } label: {
          Image(systemName: "chevron.down")
            .font(LearningFont.pt10Semibold)
            .frame(width: 22, height: 22)
        }
        .buttonStyle(.plain)
        .foregroundStyle(index == total - 1 ? .quaternary : .secondary)
        .disabled(index == total - 1)
        .accessibilityLabel(String(format: "Move Down %@", String(describing: item.title)))
      }
    }
    .padding(.horizontal, 10)
    .padding(.vertical, 8)
    .background(
      shape.fill(LearningTheme.nestedSurfaceFill(for: visualStyle, isHovered: isDragging))
    )
    .overlay(
      shape.strokeBorder(
        isDragging
          ? LearningTheme.primaryAccent(for: visualStyle).opacity(0.6)
          : LearningTheme.nestedSurfaceBorder(for: visualStyle),
        lineWidth: 0.75
      )
    )
    .opacity(isDragging ? 0.72 : 1.0)
  }

  private func movePriority(from index: Int, offset: Int) {
    var list = WordSelectionPriority.normalized(wordSelectionPriorities)
    let target = index + offset
    guard list.indices.contains(index), list.indices.contains(target) else { return }
    withAnimation(LearningMotion.resolve(LearningMotion.reflow, reduceMotion: reduceMotion)) {
      list.swapAt(index, target)
      updatePriorities(list)
    }
  }

  private func updatePriorities(_ newOrder: [WordSelectionPriority]) {
    let normalized = WordSelectionPriority.normalized(newOrder)
    wordSelectionPriorities = normalized
    Defaults[.cachedDailyWordbookPlan] = nil
  }

  private var wordbookSelectionDetails: String {
    switch wordbookSelectionMode {
    case .contextWithAI:
      return NSLocalizedString("Combines yesterday's reading with DeepSeek ranking; falls back to on-device priority rules when DeepSeek is unavailable.", comment: "")
    case .contextOnDevice:
      return NSLocalizedString("Selects words entirely on this Mac using the priority order above and reading context; no network access.", comment: "")
    case .wordbookOrder:
      return NSLocalizedString("Follows the original wordbook order, skipping already collected entries.", comment: "")
    }
  }

  // MARK: - D. 释义与 AI

  private var definitionAndAISection: some View {
    let aiAvailable = apiKeyStore.hasConfiguredKey

    return SettingsSectionCard(
      NSLocalizedString("Definitions & AI", comment: "")
    ) {
      SettingsStatusPill(
        text: aiAvailable ? NSLocalizedString("DeepSeek Ready", comment: "") : NSLocalizedString("Local Dictionary Only", comment: ""),
        tone: aiAvailable ? .positive : .neutral
      )
    } content: {
      SettingsToggleRow(
        title: NSLocalizedString("Enable Local Dictionary Definitions", comment: ""),
        isOn: $localDictionaryFallbackEnabled
      )

      SettingsRowDivider()

      SettingsRow(
        title: "DeepSeek API Key"
      ) {
        SecureField("", text: $apiKeyStore.apiKey, prompt: Text("sk-..."))
          .labelsHidden()
          .textFieldStyle(.roundedBorder)
          .frame(width: 260)
          .onChange(of: apiKeyStore.apiKey) { _, _ in
            deepSeekTestStatus = nil
          }
      }

      SettingsRowDivider()

      SettingsRow(
        title: NSLocalizedString("Model Selection", comment: "")
      ) {
        Picker("Model", selection: $deepSeekModel) {
          Text("deepseek-chat (Recommended)").tag("deepseek-chat")
          Text("deepseek-reasoner (Deep Reasoning)").tag("deepseek-reasoner")
        }
        .labelsHidden()
        .frame(width: 220)
        .onChange(of: deepSeekModel) { _, _ in
          deepSeekTestStatus = nil
        }
      }

      SettingsRowDivider()

      SettingsRow(
        title: "API Base URL"
      ) {
        HStack(spacing: 8) {
          TextField("", text: $deepSeekBaseURL, prompt: Text("https://api.deepseek.com"))
            .labelsHidden()
            .textFieldStyle(.roundedBorder)
            .font(.system(.callout, design: .monospaced))
            .frame(width: 240)
            .onChange(of: deepSeekBaseURL) { _, _ in
              deepSeekTestStatus = nil
            }

          if deepSeekBaseURL.trimmingCharacters(in: .whitespacesAndNewlines) != "https://api.deepseek.com" {
            Button("Restore Defaults") {
              deepSeekBaseURL = "https://api.deepseek.com"
              deepSeekTestStatus = nil
            }
            .buttonStyle(.link)
            .font(.caption)
          }
        }
      }

      SettingsRowDivider()

      SettingsToggleRow(
        title: NSLocalizedString("AI Definitions for Unmatched Words", comment: ""),
        isOn: $autoEnrichUnmatchedWithAI,
        isDisabled: !aiAvailable
      )

      SettingsRowDivider()

      HStack(spacing: 10) {
        Button {
          testDeepSeekConnection()
        } label: {
          if isTestingDeepSeek {
            HStack(spacing: 6) {
              ProgressView()
                .controlSize(.small)
              Text("Testing connection…")
            }
          } else {
            Text("Test Connection")
          }
        }
        .buttonStyle(LearningGlassPillButtonStyle())
        .disabled(isTestingDeepSeek || !aiAvailable)

        if let status = deepSeekTestStatus {
          Label(
            status.message,
            systemImage: status.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
          )
          .font(.caption)
          .foregroundStyle(status.ok ? LearningTheme.pomodoroGreen : LearningTheme.coral)
          .fixedSize(horizontal: false, vertical: true)
        }

        Spacer()
      }
      .padding(.vertical, 8)
    }
  }

  private func testDeepSeekConnection() {
    let config = DeepSeekEnrichmentConfiguration(
      apiKey: apiKeyStore.apiKey,
      baseURL: deepSeekBaseURL,
      model: deepSeekModel
    )
    isTestingDeepSeek = true
    deepSeekTestStatus = nil
    Task {
      let provider = DeepSeekEnrichmentProvider(configuration: config)
      do {
        _ = try await provider.testConnection()
        await MainActor.run {
          isTestingDeepSeek = false
          deepSeekTestStatus = (true, NSLocalizedString("Connected — DeepSeek AI is available", comment: ""))
        }
      } catch {
        await MainActor.run {
          isTestingDeepSeek = false
          deepSeekTestStatus = (false, String(format: "Connection failed (local dictionary still available): %@", String(describing: error.localizedDescription)))
        }
      }
    }
  }
}

/// 支持拖拽重排选词优先级的 DropDelegate。
private struct PriorityReorderDropDelegate: DropDelegate {
  let targetItem: WordSelectionPriority
  let items: [WordSelectionPriority]
  @Binding var draggedItem: WordSelectionPriority?
  let onReorder: ([WordSelectionPriority]) -> Void

  func dropEntered(info: DropInfo) {
    guard let draggedItem,
          draggedItem != targetItem,
          let fromIndex = items.firstIndex(of: draggedItem),
          let toIndex = items.firstIndex(of: targetItem) else {
      return
    }
    var updated = items
    updated.move(fromOffsets: IndexSet(integer: fromIndex), toOffset: toIndex > fromIndex ? toIndex + 1 : toIndex)
    onReorder(updated)
  }

  func performDrop(info: DropInfo) -> Bool {
    draggedItem = nil
    return true
  }

  func dropUpdated(info: DropInfo) -> DropProposal? {
    DropProposal(operation: .move)
  }
}
