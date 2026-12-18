import AppKit
import CoreServices.DictionaryServices
import Defaults
import SwiftUI
#if canImport(Translation)
import Translation
#endif

extension VocabularyLibraryView {
  // MARK: - Left Column (Date Switcher + Search + Filter/Sort Menus + Word List)

  func leftListColumn(
    allSnapshot: [Vocabulary],
    scopedSnapshot: [Vocabulary],
    filtered: [Vocabulary],
    activeDays: [ActiveVocabularyDay],
    calendarActiveDays: [ActiveVocabularyDay],
    displayedVocabularyId: UUID?,
    scopedUnmatchedPhraseCount: Int,
    scopedMissingMeaningVocabs: [Vocabulary],
    hasConfiguredAI: Bool
  ) -> some View {
    let accent = LearningTheme.sectionAccent(for: visualStyle)
    let secondaryText = LearningTheme.secondaryText(for: visualStyle)

    return VStack(spacing: 6) {
      // 1. 日期范围切换控件（按天 / 全部 + 前后翻天 + 日历弹出）
      dateNavigationBar(scopedCount: scopedSnapshot.count, activeDays: activeDays, calendarActiveDays: calendarActiveDays)
        .padding(.horizontal, 12)
        .padding(.top, 8)

      // 2. 全站统一磨砂玻璃搜索框
      LearningSearchField(
        placeholder: dateScope.isAll ? NSLocalizedString("Search all words, definitions or sentences…", comment: "") : NSLocalizedString("Search today's words, definitions or sentences…", comment: ""),
        text: $searchText
      )
      .padding(.horizontal, 12)

      // 3. 紧凑状态筛选菜单 + 排序菜单（无横向截断）
      HStack(spacing: 6) {
        Menu {
          ForEach(VocabularyFilter.allCases) { filter in
            let badgeCount = cachedFilterCounts[filter] ?? 0
            Button {
              selectedFilter = filter
            } label: {
              if selectedFilter == filter {
                Label("\(filter.localizedTitle) (\(badgeCount))", systemImage: "checkmark")
              } else {
                Text("\(filter.localizedTitle) (\(badgeCount))")
              }
            }
          }
        } label: {
          HStack(spacing: 4) {
            Image(systemName: "line.3.horizontal.decrease.circle")
              .font(.caption)
              .foregroundStyle(selectedFilter == .all ? secondaryText : accent)
            Text(selectedFilter.localizedTitle)
              .font(.caption.weight(selectedFilter == .all ? .regular : .semibold))
              .foregroundStyle(selectedFilter == .all ? LearningTheme.primaryText(for: visualStyle) : accent)
            Text("\(cachedFilterCounts[selectedFilter] ?? 0)")
              .font(.caption2.monospacedDigit())
              .foregroundStyle(secondaryText)
            Image(systemName: "chevron.down")
              .font(.system(size: 8.5, weight: .semibold))
              .foregroundStyle(secondaryText.opacity(0.7))
          }
          .padding(.horizontal, 6)
          .padding(.vertical, 4)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()

        Spacer(minLength: 4)

        Menu {
          ForEach(VocabularySortOption.allCases) { option in
            Button {
              sortOption = option
            } label: {
              if sortOption == option {
                Label(option.localizedTitle, systemImage: "checkmark")
              } else {
                Text(option.localizedTitle)
              }
            }
          }
        } label: {
          HStack(spacing: 4) {
            Image(systemName: "arrow.up.arrow.down")
              .font(.system(size: 10))
              .foregroundStyle(secondaryText)
            Text(sortOption.localizedTitle)
              .font(.caption)
              .foregroundStyle(secondaryText)
            Image(systemName: "chevron.down")
              .font(.system(size: 8, weight: .semibold))
              .foregroundStyle(secondaryText.opacity(0.65))
          }
          .padding(.horizontal, 6)
          .padding(.vertical, 4)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
      }
      .padding(.horizontal, 12)

      let showBatchExtractBanner = autoExtractWordsFromPhrases && scopedUnmatchedPhraseCount > 0
      if showBatchExtractBanner || (hasConfiguredAI && !scopedMissingMeaningVocabs.isEmpty) || batchAIStatusMessage != nil {
        HStack(spacing: 6) {
          if isBatchEnrichingAI {
            ProgressView()
              .controlSize(.mini)
            Text(batchAIStatusMessage ?? "Filling in with AI…")
              .font(.caption2)
              .foregroundStyle(secondaryText)
              .lineLimit(1)
            Spacer(minLength: 4)
          } else if let statusMsg = batchAIStatusMessage {
            Image(systemName: "sparkles")
              .font(.system(size: 10, weight: .semibold))
              .foregroundStyle(accent)
            Text(statusMsg)
              .font(.caption2)
              .foregroundStyle(secondaryText)
              .lineLimit(1)
            Spacer(minLength: 4)
            Button {
              batchAIStatusMessage = nil
            } label: {
              Image(systemName: "xmark")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(secondaryText.opacity(0.75))
            }
            .buttonStyle(MarginPressButtonStyle())
          } else {
            Text(showBatchExtractBanner ? String(format: "%@ phrases ready for word extraction", String(describing: scopedUnmatchedPhraseCount)) : String(format: "%@ definitions to fill in", String(describing: scopedMissingMeaningVocabs.count)))
              .font(.caption2)
              .foregroundStyle(secondaryText)
              .lineLimit(1)
            Spacer(minLength: 4)
            if hasConfiguredAI && !scopedMissingMeaningVocabs.isEmpty {
              Button {
                startBatchAIEnrichment(for: scopedMissingMeaningVocabs)
              } label: {
                Label("AI Fill-In", systemImage: "sparkles")
              }
              .buttonStyle(LearningGlassPillButtonStyle(tint: accent))
            }
            if showBatchExtractBanner {
              Button("Sort") {
                showBatchExtractSheet = true
              }
              .buttonStyle(LearningGlassPillButtonStyle())
            }
          }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 2)
      }

      Rectangle()
        .fill(LearningTheme.nestedOverlay(for: visualStyle, alpha: 0.045))
        .frame(height: LearningTheme.thinBorderWidth)

      // 4. 词表主体或友好空状态（使用 ScrollView + LazyVStack 彻底摆脱系统蓝底框选与强行白字覆盖）
      if filtered.isEmpty {
        leftColumnEmptyState(
          allSnapshot: allSnapshot,
          scopedSnapshot: scopedSnapshot,
          activeDays: activeDays
        )
      } else if dateScope.isAll && sortOption == .recent {
        let groups = cachedDayGroups
        ScrollViewReader { scrollProxy in
          ScrollView {
            LazyVStack(alignment: .leading, spacing: 4) {
              ForEach(groups) { group in
                HStack {
                  Text(group.title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(secondaryText)
                  Spacer()
                  Text(String(format: "%@ words", String(describing: group.items.count)))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(secondaryText.opacity(0.75))
                }
                .padding(.horizontal, 12)
                .padding(.top, 8)
                .padding(.bottom, 2)

                ForEach(group.items, id: \.id) { vocab in
                  vocabularyListRow(vocab: vocab, isSelected: displayedVocabularyId == vocab.id)
                    .id(vocab.id)
                }
              }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
          }
          .scrollIndicators(.hidden)
          .onChange(of: selectedVocabularyId) { _, newId in
            guard let newId else { return }
            // 选择动画仅由行自身的选中指示驱动；scrollTo 在无动画事务中执行，避免把列表布局卷入动画。
            var transaction = Transaction()
            transaction.animation = nil
            withTransaction(transaction) {
              scrollProxy.scrollTo(newId)
            }
          }
        }
      } else {
        ScrollViewReader { scrollProxy in
          ScrollView {
            LazyVStack(alignment: .leading, spacing: 4) {
              ForEach(filtered, id: \.id) { vocab in
                vocabularyListRow(vocab: vocab, isSelected: displayedVocabularyId == vocab.id)
                  .id(vocab.id)
              }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
          }
          .scrollIndicators(.hidden)
          .onChange(of: selectedVocabularyId) { _, newId in
            guard let newId else { return }
            var transaction = Transaction()
            transaction.animation = nil
            withTransaction(transaction) {
              scrollProxy.scrollTo(newId)
            }
          }
        }
      }
    }
  }

  func dateNavigationBar(scopedCount: Int, activeDays: [ActiveVocabularyDay], calendarActiveDays: [ActiveVocabularyDay]) -> some View {
    let accent = LearningTheme.sectionAccent(for: visualStyle)
    let secondaryText = LearningTheme.secondaryText(for: visualStyle)
    let primaryText = LearningTheme.primaryText(for: visualStyle)
    let modeBinding = Binding<VocabularyDateMode>(
      get: { dateScope.isAll ? .all : .byDay },
      set: { newMode in
        switch newMode {
        case .byDay:
          if dateScope.isAll { dateScope = .day(todayStart) }
        case .all:
          dateScope = .all
        }
      }
    )
    return VStack(spacing: 6) {
      HStack(spacing: 6) {
        LearningSegmentedControl(
          options: VocabularyDateMode.allCases,
          selection: modeBinding,
          title: \.localizedTitle
        )

        Spacer(minLength: 4)

        if case .day(let selectedDay) = dateScope, !calendar.isDateInToday(selectedDay) {
          Button("Today") {
            dateScope = .day(todayStart)
          }
          .buttonStyle(LearningGlassPillButtonStyle(tint: accent))
          .accessibilityLabel("Back to Today")
        }
      }

      if case .day(let selectedDay) = dateScope {
        let isToday = calendar.isDateInToday(selectedDay)
        HStack(spacing: 4) {
          Button {
            if let prev = calendar.date(byAdding: .day, value: -1, to: selectedDay) {
              dateScope = .day(calendar.startOfDay(for: prev))
            }
          } label: {
            Image(systemName: "chevron.left")
              .font(.system(size: 11, weight: .semibold))
              .frame(width: 26, height: 26)
              .background(
                LearningTheme.controlSurfaceFill(for: visualStyle),
                in: RoundedRectangle(cornerRadius: LearningTheme.smallCornerRadius, style: .continuous)
              )
              .overlay(
                RoundedRectangle(cornerRadius: LearningTheme.smallCornerRadius, style: .continuous)
                  .strokeBorder(
                    LearningTheme.nestedOverlay(for: visualStyle, alpha: 0.06),
                    lineWidth: LearningTheme.thinBorderWidth
                  )
              )
              .contentShape(Rectangle())
          }
          .buttonStyle(MarginPressButtonStyle())
          .foregroundStyle(primaryText.opacity(0.8))
          .accessibilityLabel("Previous Day")

          Button {
            let opening = !showDatePickerPopover
            showDatePickerPopover.toggle()
            if opening { scheduleCalendarActiveDaysReloadIfNeeded() }
          } label: {
            HStack(spacing: 5) {
              Image(systemName: "calendar")
                .font(.caption2)
                .foregroundStyle(accent)
              Text(Self.shortDayTitle(for: selectedDay, calendar: calendar))
                .font(.caption.weight(.semibold))
                .foregroundStyle(primaryText)
                .lineLimit(1)
              Text(String(format: "(%@ words)", String(describing: scopedCount)))
                .font(.caption2.monospacedDigit())
                .foregroundStyle(secondaryText)
              Image(systemName: "chevron.down")
                .font(.system(size: 8.5, weight: .semibold))
                .foregroundStyle(secondaryText.opacity(0.7))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 4.5)
            .padding(.horizontal, 6)
            .background(
              LearningTheme.controlSurfaceFill(for: visualStyle, isHovered: showDatePickerPopover),
              in: RoundedRectangle(cornerRadius: LearningTheme.smallCornerRadius + 0.5, style: .continuous)
            )
            .overlay(
              RoundedRectangle(cornerRadius: LearningTheme.smallCornerRadius + 0.5, style: .continuous)
                .strokeBorder(
                  showDatePickerPopover
                    ? LearningTheme.sectionAccent(for: visualStyle).opacity(0.16)
                    : LearningTheme.nestedOverlay(for: visualStyle, alpha: 0.06),
                  lineWidth: showDatePickerPopover ? LearningTheme.hairlineWidth : LearningTheme.thinBorderWidth
                )
            )
          }
          .buttonStyle(MarginPressButtonStyle())
          .popover(isPresented: $showDatePickerPopover, arrowEdge: .bottom) {
            VocabularyDatePickerPopover(
              selectedDay: selectedDay,
              activeDays: calendarActiveDays,
              onSelectDay: { day in
                dateScope = .day(calendar.startOfDay(for: day))
              }
            )
          }

          Button {
            guard !isToday else { return }
            if let next = calendar.date(byAdding: .day, value: 1, to: selectedDay) {
              let normalized = calendar.startOfDay(for: next)
              dateScope = .day(min(normalized, todayStart))
            }
          } label: {
            Image(systemName: "chevron.right")
              .font(.system(size: 11, weight: .semibold))
              .frame(width: 26, height: 26)
              .background(
                LearningTheme.controlSurfaceFill(for: visualStyle, isHovered: !isToday),
                in: RoundedRectangle(cornerRadius: LearningTheme.smallCornerRadius, style: .continuous)
              )
              .overlay(
                RoundedRectangle(cornerRadius: LearningTheme.smallCornerRadius, style: .continuous)
                  .strokeBorder(
                    LearningTheme.nestedOverlay(for: visualStyle, alpha: 0.06),
                    lineWidth: LearningTheme.thinBorderWidth
                  )
              )
              .contentShape(Rectangle())
          }
          .buttonStyle(MarginPressButtonStyle())
          .foregroundStyle(isToday ? AnyShapeStyle(secondaryText.opacity(0.45)) : AnyShapeStyle(primaryText.opacity(0.8)))
          .disabled(isToday)
          .accessibilityLabel("Next Day")
        }
      }
    }
  }


  func vocabularyListRow(vocab: Vocabulary, isSelected: Bool) -> some View {
    let timeText = cachedTrailingMetaByVocabId[vocab.id] ?? String(format: "%@ encounters", String(describing: vocab.encounterCount))

    return Button {
      // 仅更新选中 ID；选中指示动画由 VocabularyRowView 的 isSelected 驱动，避免把详情/筛选卷入动画事务。
      selectedVocabularyId = vocab.id
    } label: {
      VocabularyRowView(
        vocabulary: vocab,
        trailingMeta: timeText,
        isSelected: isSelected,
        selectionNamespace: listSelectionNamespace
      )
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(isSelected ? .isSelected : [])
    .contextMenu {
      Button("Speak Pronunciation (⌘R)") {
        let token = "word:\(vocab.id.uuidString):\(speech.preferredAccent.rawValue)"
        speech.toggleSpeak(vocab.displayWord, accent: speech.preferredAccent, rate: SpeechSynthesizerService.normalRate, token: token)
      }
      if apiKeyStore.hasConfiguredKey {
        Button("AI-Generated Definition") {
          Task {
            _ = try? await repository.aiEnrichmentService.enrichVocabularyWithAI(vocab)
          }
        }
      }
      Button("Match / Switch Lexicon…") {
        bindingTargetVocabulary = vocab
      }
      if !vocab.isMastered {
        Button("Mark as Mastered") {
          repository.markAsMastered(vocab)
        }
      }
      Divider()
      Button("Delete Word", role: .destructive) {
        requestDeleteVocabulary(vocab)
      }
    }
  }

  // MARK: - Keyboard & Safe Delete Actions

  func speakVocabulary(_ vocab: Vocabulary) {
    let token = "word:\(vocab.id.uuidString):\(speech.preferredAccent.rawValue)"
    speech.toggleSpeak(
      vocab.displayWord,
      accent: speech.preferredAccent,
      rate: SpeechSynthesizerService.normalRate,
      token: token
    )
  }

  func moveVocabularySelection(by delta: Int, in filtered: [Vocabulary]) {
    guard !filtered.isEmpty else { return }
    let currentId = selectedVocabularyId ?? resolveSelectedVocabulary(filtered: filtered, all: cachedVocabularies)?.id
    let currentIndex = currentId.flatMap { id in filtered.firstIndex(where: { $0.id == id }) }
    let nextIndex: Int
    if let currentIndex {
      nextIndex = min(max(currentIndex + delta, 0), filtered.count - 1)
    } else {
      nextIndex = delta >= 0 ? 0 : filtered.count - 1
    }
    let target = filtered[nextIndex]
    guard target.id != selectedVocabularyId else { return }
    selectedVocabularyId = target.id
  }

  func requestDeleteVocabulary(_ vocab: Vocabulary) {
    pendingDeleteVocabulary = vocab
  }

  func performDeleteVocabulary(_ vocab: Vocabulary) {
    let wasSelected = selectedVocabularyId == vocab.id
    let ordered = cachedFilteredVocabularies
    let index = ordered.firstIndex(where: { $0.id == vocab.id })
    pendingDeleteVocabulary = nil
    if wasSelected {
      var replacementId: UUID?
      if let index {
        if index + 1 < ordered.count {
          replacementId = ordered[index + 1].id
        } else if index > 0 {
          replacementId = ordered[index - 1].id
        }
      }
      selectedVocabularyId = replacementId
    }
    guard vocab.modelContext != nil, !vocab.isDeleted else { return }
    repository.vocabularyRepository.deleteVocabulary(vocab)
  }

  @ViewBuilder
  func leftColumnEmptyState(
    allSnapshot: [Vocabulary],
    scopedSnapshot: [Vocabulary],
    activeDays: [ActiveVocabularyDay]
  ) -> some View {
    let hasSearchOrFilter = !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || selectedFilter != .all
    let secondaryText = LearningTheme.secondaryText(for: visualStyle)
    let primaryText = LearningTheme.primaryText(for: visualStyle)
    let accent = LearningTheme.sectionAccent(for: visualStyle)

    VStack(spacing: 12) {
      Spacer()

      Image(systemName: hasSearchOrFilter ? "magnifyingglass" : "calendar.badge.clock")
        .font(.system(size: 26))
        .foregroundStyle(secondaryText.opacity(0.55))

      if hasSearchOrFilter {
        Text("No Matching Words")
          .font(.subheadline.weight(.semibold))
          .foregroundStyle(primaryText)
        Button("Reset Filters") {
          searchText = ""
          selectedFilter = .all
        }
        .buttonStyle(LearningGlassPillButtonStyle(tint: accent))
      } else if case .day(let day) = dateScope {
        let dayLabel = calendar.isDateInToday(day) ? NSLocalizedString("Today", comment: "") : Self.shortDayTitle(for: day, calendar: calendar)
        Text(String(format: "%@No captured words", String(describing: dayLabel)))
          .font(.subheadline.weight(.semibold))
          .foregroundStyle(primaryText)
        Text("Select text and press ⌘⇧L to collect.")
          .font(.caption)
          .foregroundStyle(secondaryText)
          .multilineTextAlignment(.center)
          .padding(.horizontal, 12)

        VStack(spacing: 7) {
          if let nearest = repository.vocabularyRepository.mostRecentActiveDay(excluding: day, from: allSnapshot, calendar: calendar) {
            Button {
              dateScope = .day(nearest.date)
            } label: {
              Text(String(format: "Switch to %@ (%@ words)", String(describing: Self.shortDayTitle(for: nearest.date, calendar: calendar)), String(describing: nearest.count)))
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(LearningPrimaryCTAButtonStyle(cornerRadius: LearningTheme.itemCornerRadius))
          }

          if !allSnapshot.isEmpty {
            Button {
              dateScope = .all
            } label: {
              Text(String(format: "View All Historical Words (%@)", String(describing: allSnapshot.count)))
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(LearningGlassPillButtonStyle())
          }

          Button {
            showQuickCaptureSheet = true
          } label: {
            Text("+ Add Word")
              .frame(maxWidth: .infinity)
          }
          .buttonStyle(LearningGlassPillButtonStyle(tint: accent))
        }
        .padding(.horizontal, 20)
        .padding(.top, 4)
      } else {
        Text("Vocabulary is empty")
          .font(.subheadline.weight(.semibold))
          .foregroundStyle(primaryText)
        Text("Select text and press ⌘⇧L to collect.")
          .font(.caption)
          .foregroundStyle(secondaryText)
          .multilineTextAlignment(.center)
          .padding(.horizontal, 12)
        Button("+ Add Word") {
          showQuickCaptureSheet = true
        }
        .buttonStyle(LearningPrimaryCTAButtonStyle(cornerRadius: LearningTheme.itemCornerRadius))
      }

      Spacer()
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }

}

/// 词汇库列表的本地键盘监视器：↑/↓ 切换选中、Space 朗读、⌘⌫ 请求删除。
/// 文本输入控件（搜索框、文本编辑区、输入法预编辑）或其它窗口为 key window 时自动放行。
struct VocabularyKeyboardMonitor: NSViewRepresentable {
  let onMove: (Int) -> Void
  let onSpeak: () -> Bool
  let onDelete: () -> Bool

  func makeCoordinator() -> Coordinator {
    Coordinator(parent: self)
  }

  func makeNSView(context: Context) -> NSView {
    let view = NSView()
    context.coordinator.install()
    return view
  }

  func updateNSView(_ nsView: NSView, context: Context) {
    context.coordinator.parent = self
    context.coordinator.hostView = nsView
  }

  static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
    coordinator.uninstall()
  }

  @MainActor
  final class Coordinator {
    var parent: VocabularyKeyboardMonitor
    weak var hostView: NSView?
    private var monitor: Any?

    init(parent: VocabularyKeyboardMonitor) {
      self.parent = parent
    }

    func install() {
      guard monitor == nil else { return }
      monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
        let shouldConsume = MainActor.assumeIsolated { () -> Bool in
          guard let self else { return false }
          return self.handle(event) == nil
        }
        return shouldConsume ? nil : event
      }
    }

    func uninstall() {
      if let monitor {
        NSEvent.removeMonitor(monitor)
        self.monitor = nil
      }
    }

    private func handle(_ event: NSEvent) -> NSEvent? {
      guard let hostWindow = hostView?.window,
            NSApp.keyWindow === hostWindow else {
        return event
      }
      if Self.isTextInputActive(in: hostWindow) {
        return event
      }

      let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])

      switch event.keyCode {
      case 126: // ↑
        guard modifiers.isEmpty else { return event }
        parent.onMove(-1)
        return nil
      case 125: // ↓
        guard modifiers.isEmpty else { return event }
        parent.onMove(1)
        return nil
      case 49: // Space
        guard modifiers.isEmpty, !event.isARepeat else { return event }
        return parent.onSpeak() ? nil : event
      case 51, 117: // ⌫ / ⌦
        guard modifiers == [.command], !event.isARepeat else { return event }
        return parent.onDelete() ? nil : event
      default:
        return event
      }
    }

    private static func isTextInputActive(in window: NSWindow) -> Bool {
      guard let responder = window.firstResponder else { return false }
      // NSTextField / NSSearchField 编辑时 firstResponder 是窗口的 field editor（NSTextView）。
      if responder is NSTextView { return true }
      if responder is NSTextField { return true }
      if let client = responder as? NSTextInputClient, client.hasMarkedText() { return true }
      return false
    }
  }
}
