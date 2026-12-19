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
    allUnmatchedPhraseCount: Int,
    scopedMissingMeaningVocabs: [Vocabulary],
    hasConfiguredAI: Bool
  ) -> some View {
    let accent = LearningTheme.sectionAccent(for: visualStyle)
    let secondaryText = LearningTheme.secondaryText(for: visualStyle)

    return VStack(spacing: 6) {
      // 1. 紧凑头部：日期范围 + 统一搜索框（筛选/排序收进搜索框右侧图标菜单）
      compactListHeader(
        scopedCount: scopedSnapshot.count,
        activeDays: activeDays,
        calendarActiveDays: calendarActiveDays,
        scopedUnmatchedPhraseCount: scopedUnmatchedPhraseCount,
        allUnmatchedPhraseCount: allUnmatchedPhraseCount,
        scopedMissingMeaningVocabs: scopedMissingMeaningVocabs,
        hasConfiguredAI: hasConfiguredAI
      )
      .padding(.horizontal, 12)
      .padding(.top, 8)

      // 仅在存在明确任务/状态时显示轻量状态条，避免常驻压缩列表高度。
      let showBatchExtractBanner = autoExtractWordsFromPhrases && scopedUnmatchedPhraseCount > 0
      if isBatchEnrichingAI || batchAIStatusMessage != nil || showBatchExtractBanner {
        HStack(spacing: 6) {
          if isBatchEnrichingAI {
            ProgressView()
              .controlSize(.mini)
            Text(batchAIStatusMessage ?? NSLocalizedString("Filling in with AI…", comment: ""))
              .font(.caption2)
              .foregroundStyle(secondaryText)
              .lineLimit(1)
            Spacer(minLength: 4)
            Button {
              batchAITask?.cancel()
              batchAITask = nil
              isBatchEnrichingAI = false
              batchAIStatusMessage = nil
            } label: {
              Image(systemName: "xmark")
                .font(LearningFont.pt10Semibold)
                .foregroundStyle(secondaryText.opacity(0.75))
            }
            .buttonStyle(MarginPressButtonStyle())
            .accessibilityLabel(NSLocalizedString("Stop AI Fill-In", comment: ""))
          } else if let statusMsg = batchAIStatusMessage {
            Image(systemName: "sparkles")
              .font(LearningFont.pt10Semibold)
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
                .font(LearningFont.pt10Semibold)
                .foregroundStyle(secondaryText.opacity(0.75))
            }
            .buttonStyle(MarginPressButtonStyle())
            .accessibilityLabel(NSLocalizedString("Dismiss", comment: ""))
          } else if showBatchExtractBanner {
            Text(String(format: "%@ phrases ready for word extraction", String(describing: scopedUnmatchedPhraseCount)))
              .font(.caption2)
              .foregroundStyle(secondaryText.opacity(0.85))
              .lineLimit(1)
            Spacer(minLength: 4)
            Button("Sort") {
              showBatchExtractSheet = true
            }
            .buttonStyle(LearningGlassPillButtonStyle())
          }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 1)
      }

      Rectangle()
        .fill(LearningTheme.columnSeparatorColor(for: visualStyle))
        .frame(height: 0.5)

      // 2. 词表主体或友好空状态（使用 ScrollView + LazyVStack 彻底摆脱系统蓝底框选与强行白字覆盖）
      if filtered.isEmpty {
        leftColumnEmptyState(
          allSnapshot: allSnapshot,
          scopedSnapshot: scopedSnapshot,
          activeDays: activeDays
        )
      } else if dateScope.isAll && sortOption == .recent {
        let groups = cachedDayGroups
        let groupItemIDs = groups.flatMap { $0.items.map(\.id) }
        GeometryReader { proxy in
          ScrollViewReader { scrollProxy in
            ScrollView {
              VStack(alignment: .leading, spacing: 0) {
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
                .background(
                  GeometryReader { rowsProxy in
                    Color.clear.preference(key: LowCountRowsHeightKey.self, value: rowsProxy.size.height)
                  }
                )

                if filtered.count < 5 {
                  lowCountGuideHint
                    .frame(
                      minHeight: max(proxy.size.height - lowCountRowsHeight - 12, 80),
                      maxHeight: .infinity,
                      alignment: .center
                    )
                }
              }
              .frame(minHeight: proxy.size.height, alignment: .top)
            }
            .scrollIndicators(.never)
            .onPreferenceChange(LowCountRowsHeightKey.self) { height in
              if abs(height - lowCountRowsHeight) > 0.5 { lowCountRowsHeight = height }
            }
            .onAppear {
              schedulePendingScrollIfReady(using: scrollProxy, visibleIDs: groupItemIDs)
            }
            .onChange(of: pendingScrollToVocabularyId) { _, _ in
              schedulePendingScrollIfReady(using: scrollProxy, visibleIDs: groupItemIDs)
            }
            .onChange(of: groupItemIDs) { _, newIDs in
              schedulePendingScrollIfReady(using: scrollProxy, visibleIDs: newIDs)
            }
          }
        }
      } else {
        let filteredIDs = filtered.map(\.id)
        GeometryReader { proxy in
          ScrollViewReader { scrollProxy in
            ScrollView {
              VStack(alignment: .leading, spacing: 0) {
                LazyVStack(alignment: .leading, spacing: 4) {
                  ForEach(filtered, id: \.id) { vocab in
                    vocabularyListRow(vocab: vocab, isSelected: displayedVocabularyId == vocab.id)
                      .id(vocab.id)
                  }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(
                  GeometryReader { rowsProxy in
                    Color.clear.preference(key: LowCountRowsHeightKey.self, value: rowsProxy.size.height)
                  }
                )

                if filtered.count < 5 {
                  lowCountGuideHint
                    .frame(
                      minHeight: max(proxy.size.height - lowCountRowsHeight - 12, 80),
                      maxHeight: .infinity,
                      alignment: .center
                    )
                }
              }
              .frame(minHeight: proxy.size.height, alignment: .top)
            }
            .scrollIndicators(.never)
            .onPreferenceChange(LowCountRowsHeightKey.self) { height in
              if abs(height - lowCountRowsHeight) > 0.5 { lowCountRowsHeight = height }
            }
            .onAppear {
              schedulePendingScrollIfReady(using: scrollProxy, visibleIDs: filteredIDs)
            }
            .onChange(of: pendingScrollToVocabularyId) { _, _ in
              schedulePendingScrollIfReady(using: scrollProxy, visibleIDs: filteredIDs)
            }
            .onChange(of: filteredIDs) { _, newIDs in
              schedulePendingScrollIfReady(using: scrollProxy, visibleIDs: newIDs)
            }
          }
        }
      }
    }
  }

  /// 复用待滚动定位逻辑：兼容首次挂载与 LazyVStack 数据切换后的布局时序，无动画居中定位并清空状态。
  private func schedulePendingScrollIfReady(
    using scrollProxy: ScrollViewProxy,
    visibleIDs: [UUID]
  ) {
    guard let targetId = pendingScrollToVocabularyId,
          visibleIDs.contains(targetId) else {
      return
    }
    pendingScrollTask?.cancel()
    pendingScrollTask = Task { @MainActor in
      await Task.yield()
      guard !Task.isCancelled, pendingScrollToVocabularyId == targetId else { return }
      var transaction = Transaction()
      transaction.animation = nil
      withTransaction(transaction) {
        scrollProxy.scrollTo(targetId, anchor: .center)
      }
      pendingScrollToVocabularyId = nil
      pendingScrollTask = nil
    }
  }

  /// 紧凑列表头部：日期分段/翻页与搜索框同层，筛选与排序收进搜索框右侧图标菜单。
  func compactListHeader(
    scopedCount: Int,
    activeDays: [ActiveVocabularyDay],
    calendarActiveDays: [ActiveVocabularyDay],
    scopedUnmatchedPhraseCount: Int,
    allUnmatchedPhraseCount: Int,
    scopedMissingMeaningVocabs: [Vocabulary],
    hasConfiguredAI: Bool
  ) -> some View {
    let accent = LearningTheme.sectionAccent(for: visualStyle)
    let secondaryText = LearningTheme.secondaryText(for: visualStyle)
    let primaryText = LearningTheme.primaryText(for: visualStyle)
    let showBatchExtractBanner = autoExtractWordsFromPhrases && scopedUnmatchedPhraseCount > 0
    let showSortPhrases = autoExtractWordsFromPhrases && allUnmatchedPhraseCount > 0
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
    let hasActiveFilter = selectedFilter != .all

    return VStack(spacing: 5) {
      HStack(spacing: 4) {
        LearningSegmentedControl(
          options: VocabularyDateMode.allCases,
          selection: modeBinding,
          title: \.localizedTitle
        )

        if case .day(let selectedDay) = dateScope {
          let isToday = calendar.isDateInToday(selectedDay)
          HStack(spacing: 2) {
            compactDayButton(systemImage: "chevron.left", label: "Previous Day") {
              if let prev = calendar.date(byAdding: .day, value: -1, to: selectedDay) {
                dateScope = .day(calendar.startOfDay(for: prev))
              }
            }

            Button {
              let opening = !showDatePickerPopover
              showDatePickerPopover.toggle()
              if opening { scheduleCalendarActiveDaysReloadIfNeeded() }
            } label: {
              HStack(spacing: 4) {
                Image(systemName: "calendar")
                  .font(.caption2)
                  .foregroundStyle(accent)
                Text(Self.shortDayTitle(for: selectedDay, calendar: calendar))
                  .font(.caption.weight(.semibold))
                  .foregroundStyle(primaryText)
                  .lineLimit(1)
                Text("(\(scopedCount))")
                  .font(.caption2.monospacedDigit())
                  .foregroundStyle(secondaryText)
              }
              .padding(.horizontal, 6)
              .padding(.vertical, 4)
              .background(
                LearningTheme.controlSurfaceFill(for: visualStyle, isHovered: showDatePickerPopover),
                in: RoundedRectangle(cornerRadius: LearningTheme.smallCornerRadius, style: .continuous)
              )
              .overlay(
                RoundedRectangle(cornerRadius: LearningTheme.smallCornerRadius, style: .continuous)
                  .strokeBorder(
                    showDatePickerPopover
                      ? accent.opacity(0.25)
                      : LearningTheme.hairline(for: visualStyle),
                    lineWidth: LearningTheme.thinBorderWidth
                  )
              )
            }
            .buttonStyle(.plain)
            .popover(isPresented: $showDatePickerPopover, arrowEdge: .bottom) {
              VocabularyDatePickerPopover(
                selectedDay: selectedDay,
                activeDays: calendarActiveDays,
                onSelectDay: { day in
                  dateScope = .day(calendar.startOfDay(for: day))
                }
              )
            }

            compactDayButton(
              systemImage: "chevron.right",
              label: "Next Day",
              isEnabled: !isToday
            ) {
              guard !isToday else { return }
              if let next = calendar.date(byAdding: .day, value: 1, to: selectedDay) {
                let normalized = calendar.startOfDay(for: next)
                dateScope = .day(min(normalized, todayStart))
              }
            }
          }

          if !isToday {
            compactDayButton(systemImage: "scope", label: "Back to Today") {
              dateScope = .day(todayStart)
            }
          }
        }

        Spacer(minLength: 0)
      }

      HStack(spacing: 6) {
        LearningSearchField(
          placeholder: dateScope.isAll ? NSLocalizedString("Search all words, definitions or sentences…", comment: "") : NSLocalizedString("Search today's words, definitions or sentences…", comment: ""),
          text: $searchText,
          accessibilityIdentifier: "vocabulary-search-field",
          focusRequestToken: searchFocusRequestToken
        )
        .frame(minWidth: 120, maxWidth: .infinity)

        Menu {
          Section(NSLocalizedString("Filter", comment: "")) {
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
          }
          Section(NSLocalizedString("Sort", comment: "")) {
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
          }
          Divider()
          if isBatchEnrichingAI {
            Button {
              batchAITask?.cancel()
              batchAITask = nil
              isBatchEnrichingAI = false
            } label: {
              Label(NSLocalizedString("Stop AI Fill-In", comment: ""), systemImage: "stop.circle")
            }
          }
          let missingMeaningCount = scopedMissingMeaningVocabs.count
          Button {
            guard !scopedMissingMeaningVocabs.isEmpty else { return }
            startBatchAIEnrichment(for: scopedMissingMeaningVocabs)
          } label: {
            Label(
              missingMeaningCount > 0
                ? String(
                  format: NSLocalizedString("AI Fill-In (%@)", comment: ""),
                  String(describing: missingMeaningCount)
                )
                : NSLocalizedString("AI Fill-In", comment: ""),
              systemImage: "sparkles"
            )
          }
          .disabled(!hasConfiguredAI || scopedMissingMeaningVocabs.isEmpty)
          if showSortPhrases {
            Button {
              showBatchExtractSheet = true
            } label: {
              Label(NSLocalizedString("Sort Phrases", comment: ""), systemImage: "wand.and.stars")
            }
          }
          Button {
            showBatchExtractSheet = true
          } label: {
            Label(NSLocalizedString("Extract Words", comment: ""), systemImage: "text.badge.plus")
          }
          .disabled(!showBatchExtractBanner)
          Divider()
          Button {
            dialogueExtractorInitialText = ""
            showDialogueExtractorSheet = true
          } label: {
            Label(NSLocalizedString("Dialogue Word Extraction", comment: ""), systemImage: "text.word.spacing")
          }
          Button {
            showQuickCaptureSheet = true
          } label: {
            Label(NSLocalizedString("+ Add Word", comment: ""), systemImage: "plus")
          }
        } label: {
          ZStack(alignment: .topTrailing) {
            Image(systemName: "line.3.horizontal.decrease.circle")
              .font(hasActiveFilter ? LearningFont.pt14Semibold : LearningFont.pt14)
              .foregroundStyle(hasActiveFilter ? accent : secondaryText)
              .frame(width: 28, height: 28)
              .background(
                LearningTheme.controlSurfaceFill(for: visualStyle, isHovered: hasActiveFilter),
                in: RoundedRectangle(cornerRadius: LearningTheme.smallCornerRadius, style: .continuous)
              )
              .overlay(
                RoundedRectangle(cornerRadius: LearningTheme.smallCornerRadius, style: .continuous)
                  .strokeBorder(
                    hasActiveFilter
                      ? LearningTheme.controlSurfaceBorder(for: visualStyle)
                      : LearningTheme.hairline(for: visualStyle),
                    lineWidth: LearningTheme.thinBorderWidth
                  )
              )
            if hasActiveFilter {
              Circle()
                .fill(accent)
                .frame(width: 5, height: 5)
                .offset(x: 1, y: -1)
            }
          }
          .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(NSLocalizedString("Filter, Sort and Batch Actions", comment: ""))
        .accessibilityLabel(NSLocalizedString("Filter and Sort", comment: ""))

        Button {
          showQuickCaptureSheet = true
        } label: {
          Image(systemName: "plus")
            .font(LearningFont.pt14)
            .foregroundStyle(secondaryText)
            .frame(width: 28, height: 28)
            .background(
              LearningTheme.controlSurfaceFill(for: visualStyle),
              in: RoundedRectangle(cornerRadius: LearningTheme.smallCornerRadius, style: .continuous)
            )
            .overlay(
              RoundedRectangle(cornerRadius: LearningTheme.smallCornerRadius, style: .continuous)
                .strokeBorder(LearningTheme.hairline(for: visualStyle), lineWidth: LearningTheme.thinBorderWidth)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(MarginPressButtonStyle())
        .keyboardShortcut("n", modifiers: .command)
        .fixedSize()
        .help(NSLocalizedString("Collect Word", comment: ""))
        .accessibilityLabel(NSLocalizedString("Collect Word", comment: ""))
      }
    }
  }

  private func compactDayButton(
    systemImage: String,
    label: String,
    isEnabled: Bool = true,
    action: @escaping () -> Void
  ) -> some View {
    let secondaryText = LearningTheme.secondaryText(for: visualStyle)
    let primaryText = LearningTheme.primaryText(for: visualStyle)
    return Button(action: action) {
      Image(systemName: systemImage)
        .font(LearningFont.pt11Semibold)
        .frame(width: 20, height: 24)
        .background(
          LearningTheme.controlSurfaceFill(for: visualStyle),
          in: RoundedRectangle(cornerRadius: LearningTheme.smallCornerRadius, style: .continuous)
        )
        .overlay(
          RoundedRectangle(cornerRadius: LearningTheme.smallCornerRadius, style: .continuous)
            .strokeBorder(LearningTheme.hairline(for: visualStyle), lineWidth: LearningTheme.thinBorderWidth)
        )
        .contentShape(Rectangle())
    }
    .buttonStyle(MarginPressButtonStyle())
    .foregroundStyle(isEnabled ? primaryText.opacity(0.8) : secondaryText.opacity(0.4))
    .disabled(!isEnabled)
    .accessibilityLabel(label)
  }

  /// 条目较少时在剩余空白区域居中显示的克制引导。
  var lowCountGuideHint: some View {
    VStack(spacing: 6) {
      Image(systemName: "text.cursor")
        .font(LearningFont.pt16)
        .foregroundStyle(LearningTheme.secondaryText(for: visualStyle).opacity(0.38))
      Text(NSLocalizedString("Select text to capture automatically, or use the shortcut to add a word.", comment: ""))
        .font(LearningFont.pt11Medium)
        .foregroundStyle(LearningTheme.secondaryText(for: visualStyle).opacity(0.55))
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 16)
    }
    .frame(maxWidth: .infinity)
    .padding(.vertical, 12)
    .allowsHitTesting(false)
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
              .font(LearningFont.pt11Semibold)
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
                .font(LearningFont.pt8p5Semibold)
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
              .font(LearningFont.pt11Semibold)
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
    var enrichAction: (() async -> Void)? = nil
    if apiKeyStore.hasConfiguredKey {
      enrichAction = {
        _ = try? await repository.aiEnrichmentService.enrichVocabularyWithAI(vocab)
      }
    }

    return VocabularyRowView(
      vocabulary: vocab,
      trailingMeta: timeText,
      isSelected: isSelected,
      selectionNamespace: listSelectionNamespace,
      canEnrichWithAI: apiKeyStore.hasConfiguredKey,
      onSelect: {
        // 仅更新选中 ID；选中指示动画由 VocabularyRowView 的 isSelected 驱动，避免把详情/筛选卷入动画事务。
        selectedVocabularyId = vocab.id
      },
      onEnrich: enrichAction
    )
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
        .font(LearningFont.pt26)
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

/// 低条目数引导提示布局用：测量词表行区域高度，让提示在剩余空白区域内居中。
struct LowCountRowsHeightKey: PreferenceKey {
  nonisolated static let defaultValue: CGFloat = 0
  nonisolated static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
    value = max(value, nextValue())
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
