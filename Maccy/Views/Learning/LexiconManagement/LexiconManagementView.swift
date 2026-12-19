import Defaults
import SwiftUI
import UniformTypeIdentifiers

/// 三条提示动画共用单一签名，避免多个 .animation(value:) 相互覆盖。
private struct LexiconBannerState: Hashable {
  let importing: Bool
  let status: String?
  let error: String?
}

/// 本地词库管理视图（方案 1 Arc 液态玻璃统一版）：统一顶栏 + 3 联玻璃概览条 + 液态玻璃分段卡片书。
struct LexiconManagementView: View {
  var onStartWordbook: (() -> Void)? = nil
  @Binding var focusedSourceId: UUID?
  @Binding var focusRequest: Int

  init(
    onStartWordbook: (() -> Void)? = nil,
    focusedSourceId: Binding<UUID?> = .constant(nil),
    focusRequest: Binding<Int> = .constant(0)
  ) {
    self.onStartWordbook = onStartWordbook
    self._focusedSourceId = focusedSourceId
    self._focusRequest = focusRequest
  }

  @Environment(\.learningVisualStyle) var visualStyle
  @Environment(\.accessibilityReduceMotion) var reduceMotion

  @State var repository = LearningRepository.shared
  @Default(.activeWordbookId) var activeWordbookId
  @Default(.wordbookSelectionMode) var wordbookSelectionMode
  @Default(.uninstalledLexiconOrder) var uninstalledLexiconOrder
  @State var isImporting = false
  @State var importingFileName: String?
  @State var importProgress: LexiconImportProgress?
  @State var importTask: Task<Void, Never>?
  @State var statusBanner: String?
  @State var errorBanner: String?
  @State var isRematching = false
  @State var loadingBuiltinId: UUID?
  @State var isDropTargeted = false
  @State var sourcePendingDeletion: LexiconSource?

  // 自定义 CSV/TSV 列映射弹窗状态
  @State var pendingCustomImportURL: URL?
  @State var pendingHeaders: [String] = []
  @State var showColumnMappingSheet = false

  @State var sources: [LexiconSource] = []
  @State var unmatchedVocabularyCount = 0
  @State var highlightedSourceId: UUID?
  @State var focusTask: Task<Void, Never>?

  var enabledSourcesCount: Int {
    sources.filter(\.isEnabled).count
  }

  var activeEntriesCount: Int {
    sources.filter(\.isEnabled).reduce(0) { $0 + $1.entryCount }
  }

  var totalEntriesCount: Int {
    sources.reduce(0) { $0 + $1.entryCount }
  }

  func reloadLexiconData() {
    sources = repository.lexiconSourceRepository.fetchLexiconSources()
    unmatchedVocabularyCount = repository.vocabularyRepository.countUnmatchedVocabulary()
  }

  func handleFocusRequest(proxy: ScrollViewProxy) {
    guard focusRequest > 0, let targetId = focusedSourceId else { return }
    if sources.isEmpty {
      reloadLexiconData()
    }
    // 立即消费请求，避免离开再返回时重复定位或干扰常规导航。
    focusRequest = 0
    focusedSourceId = nil
    guard sources.contains(where: { $0.id == targetId }) else { return }

    focusTask?.cancel()
    focusTask = Task { @MainActor in
      try? await Task.sleep(for: .milliseconds(40))
      guard !Task.isCancelled else { return }
      // 滚动定位不走布局动画事务，避免与切 tab 动画争抢主线程；仅高亮使用 selection 动画。
      var scrollTransaction = Transaction()
      scrollTransaction.animation = nil
      withTransaction(scrollTransaction) {
        proxy.scrollTo("installed-\(targetId.uuidString)", anchor: .center)
      }
      withAnimation(LearningMotion.resolve(LearningMotion.selection, reduceMotion: reduceMotion)) {
        highlightedSourceId = targetId
      }
      try? await Task.sleep(for: .seconds(1.6))
      guard !Task.isCancelled else { return }
      withAnimation(LearningMotion.resolve(LearningMotion.selection, reduceMotion: reduceMotion)) {
        if highlightedSourceId == targetId {
          highlightedSourceId = nil
        }
      }
    }
  }

  var uninstalledBuiltins: [BuiltinLexiconInfo] {
    let installedIds = Set(sources.map(\.id))
    let remaining = BuiltinLexiconCatalog.all.filter { !installedIds.contains($0.id) }
    guard !uninstalledLexiconOrder.isEmpty else { return remaining }
    let orderMap = Dictionary(uniqueKeysWithValues: uninstalledLexiconOrder.enumerated().map { ($1, $0) })
    return remaining.sorted { lhs, rhs in
      let lIdx = orderMap[lhs.id.uuidString] ?? Int.max
      let rIdx = orderMap[rhs.id.uuidString] ?? Int.max
      if lIdx != rIdx { return lIdx < rIdx }
      let lDefault = BuiltinLexiconCatalog.all.firstIndex { $0.id == lhs.id } ?? 0
      let rDefault = BuiltinLexiconCatalog.all.firstIndex { $0.id == rhs.id } ?? 0
      return lDefault < rDefault
    }
  }

  enum ShelfBookItem: Identifiable {
    case installed(index: Int, source: LexiconSource)
    case uninstalled(BuiltinLexiconInfo)

    var id: String {
      switch self {
      case .installed(_, let source):
        return "installed-\(source.id.uuidString)"
      case .uninstalled(let info):
        return "uninstalled-\(info.id.uuidString)"
      }
    }
  }

  var shelfItems: [ShelfBookItem] {
    let installed = sources.enumerated().map { ShelfBookItem.installed(index: $0.offset, source: $0.element) }
    let uninstalled = uninstalledBuiltins.map { ShelfBookItem.uninstalled($0) }
    return installed + uninstalled
  }

  let shelfColumns = [
    GridItem(.adaptive(minimum: 176), spacing: 18, alignment: .top)
  ]

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      LearningPageHeader(
        title: NSLocalizedString("Lexicon Management", comment: ""),
        subtitle: String(
          format: NSLocalizedString("%1$@ of %2$@ lexicons enabled · %3$@ indexed entries", comment: ""),
          String(describing: enabledSourcesCount),
          String(describing: sources.count),
          String(describing: activeEntriesCount.formatted())
        )
      ) {
        lexiconActions
      }

      ScrollViewReader { proxy in
        ScrollView {
          VStack(alignment: .leading, spacing: 18) {
            summaryStrip
            feedbackBanners
            bookshelfSection
          }
          .padding(24)
          .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.never)
        .task(id: focusRequest) {
          handleFocusRequest(proxy: proxy)
        }
      }
    }
    .task(id: repository.lexiconVersion) {
      reloadLexiconData()
    }
    .onDisappear {
      focusTask?.cancel()
      focusTask = nil
      highlightedSourceId = nil
    }
    .overlay {
      if isDropTargeted {
        let dropShape = RoundedRectangle(cornerRadius: LearningTheme.bookCornerRadius, style: .continuous)
        dropShape
          .strokeBorder(
            LearningTheme.accentBadgeBorder(for: visualStyle, isHovered: true),
            style: StrokeStyle(lineWidth: 2, dash: [6, 4])
          )
          .background(
            LearningTheme.accentBadgeFill(for: visualStyle, isHovered: true),
            in: dropShape
          )
          .padding(12)
          .allowsHitTesting(false)
          .transition(.opacity)
      }
    }
    .animation(LearningMotion.resolve(LearningMotion.drop, reduceMotion: reduceMotion), value: isDropTargeted)
    .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
      handleDroppedProviders(providers)
    }
    .confirmationDialog(
      deleteDialogTitle,
      isPresented: Binding(
        get: { sourcePendingDeletion != nil },
        set: { if !$0 { sourcePendingDeletion = nil } }
      ),
      titleVisibility: .visible
    ) {
      if let target = sourcePendingDeletion {
        let isBuiltin = BuiltinLexiconCatalog.info(for: target.id) != nil
        Button(isBuiltin ? "Uninstall Lexicon" : "Delete Lexicon", role: .destructive) {
          sourcePendingDeletion = nil
          deleteSource(target)
        }
        Button("Cancel", role: .cancel) {
          sourcePendingDeletion = nil
        }
      }
    } message: {
      if let target = sourcePendingDeletion {
        let isBuiltin = BuiltinLexiconCatalog.info(for: target.id) != nil
        Text(
          isBuiltin
            ? NSLocalizedString("Uninstalling removes the local index entries but does not affect collected words. You can reinstall at any time.", comment: "")
            : String(format: NSLocalizedString("This will delete “%@” and its %@ indexed entries. Definitions of collected words are not affected.", comment: ""), String(describing: target.name), String(describing: target.entryCount.formatted()))
        )
      }
    }
    .sheet(isPresented: $showColumnMappingSheet) {
      if let url = pendingCustomImportURL {
        CSVColumnMappingSheet(
          fileName: url.lastPathComponent,
          headers: pendingHeaders,
          onConfirm: { mapping in
            showColumnMappingSheet = false
            startImport(url: url, formatOverride: .customCSV, columnMapping: mapping)
          },
          onCancel: {
            showColumnMappingSheet = false
            pendingCustomImportURL = nil
          }
        )
      }
    }
  }

  var deleteDialogTitle: String {
    guard let target = sourcePendingDeletion else { return NSLocalizedString("Remove Lexicon", comment: "") }
    let isBuiltin = BuiltinLexiconCatalog.info(for: target.id) != nil
    return isBuiltin ? String(format: NSLocalizedString("Uninstall built-in lexicon “%@”?", comment: ""), String(describing: target.name)) : String(format: NSLocalizedString("Delete lexicon “%@”?", comment: ""), String(describing: target.name))
  }

  var lexiconActions: some View {
    HStack(spacing: 8) {
      Button {
        rematchAllUnmatched()
      } label: {
        HStack(spacing: 5) {
          if isRematching {
            ProgressView()
              .controlSize(.mini)
          } else {
            Image(systemName: "arrow.triangle.2.circlepath")
          }
          Text("Rematch")
        }
      }
      .buttonStyle(LearningGlassPillButtonStyle())
      .disabled(isRematching || isImporting || enabledSourcesCount == 0)

      Button {
        chooseAndImportLexiconFile()
      } label: {
        Label("Import Lexicon…", systemImage: "square.and.arrow.down")
          .font(.caption.weight(.semibold))
      }
      .buttonStyle(LearningPrimaryCTAButtonStyle(cornerRadius: 10))
      .disabled(isImporting)
    }
  }

  // MARK: - 2. 轻量状态概览条

  var summaryStrip: some View {
    let disabledCount = sources.count - enabledSourcesCount
    return HStack(spacing: 12) {
      summaryMetricCard(
        title: NSLocalizedString("Enabled Lexicons", comment: ""),
        value: "\(enabledSourcesCount) / \(sources.count)",
        subtitle: sources.isEmpty
          ? NSLocalizedString("No lexicon installed", comment: "")
          : (disabledCount > 0 ? String(format: NSLocalizedString("%@ disabled", comment: ""), String(describing: disabledCount)) : NSLocalizedString("All enabled", comment: "")),
        icon: "books.vertical.fill",
        tint: enabledSourcesCount > 0 ? LearningTheme.softBlue : .secondary
      )

      summaryMetricCard(
        title: NSLocalizedString("Active Indexed Entries", comment: ""),
        value: activeEntriesCount.formatted(),
        subtitle: totalEntriesCount > activeEntriesCount
          ? String(format: NSLocalizedString("%@ entries installed in total", comment: ""), String(describing: totalEntriesCount.formatted()))
          : NSLocalizedString("Offline lookup ready", comment: ""),
        icon: "text.magnifyingglass",
        tint: activeEntriesCount > 0 ? LearningTheme.indigo : .secondary
      )

      HStack(alignment: .center, spacing: 10) {
        VStack(alignment: .leading, spacing: 5) {
          HStack(spacing: 6) {
            Image(systemName: unmatchedVocabularyCount > 0 ? "exclamationmark.circle.fill" : "checkmark.seal.fill")
              .font(.caption)
              .foregroundStyle(unmatchedVocabularyCount > 0 ? LearningTheme.warningOrange : LearningTheme.primaryAccent(for: visualStyle))
            Text("Unmatched New Words")
              .font(.caption)
              .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
          }
          Text("\(unmatchedVocabularyCount)")
            .font(LearningFont.metricLarge)
            .monospacedDigit()
            .foregroundStyle(unmatchedVocabularyCount > 0 ? LearningTheme.warningOrange : LearningTheme.primaryText(for: visualStyle))
          Text(unmatchedVocabularyCount > 0 ? "Enable a lexicon to fill in definitions" : "All matched")
            .font(.caption2)
            .foregroundStyle(.tertiary)
            .lineLimit(1)
        }

        Spacer(minLength: 4)

        if unmatchedVocabularyCount > 0 && enabledSourcesCount > 0 {
          Button("Fill In Now") {
            rematchAllUnmatched()
          }
          .buttonStyle(LearningGlassPillButtonStyle(tint: LearningTheme.warningOrange))
          .disabled(isRematching || isImporting)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .arcGlassCard()
      .overlay(
        RoundedRectangle(cornerRadius: LearningTheme.cardCornerRadius, style: .continuous)
          .strokeBorder(
            unmatchedVocabularyCount > 0 ? LearningTheme.warningOrange.opacity(0.32) : Color.clear,
            lineWidth: LearningTheme.hairlineWidth
          )
      )
    }
  }

  func summaryMetricCard(
    title: String,
    value: String,
    subtitle: String,
    icon: String,
    tint: Color
  ) -> some View {
    VStack(alignment: .leading, spacing: 5) {
      HStack(spacing: 6) {
        Image(systemName: icon)
          .font(.caption)
          .foregroundStyle(tint)
        Text(title)
          .font(.caption)
          .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
          .lineLimit(1)
      }
      Text(value)
        .font(LearningFont.metricLarge)
        .monospacedDigit()
      Text(subtitle)
        .font(.caption2)
        .foregroundStyle(.tertiary)
        .lineLimit(1)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .arcGlassCard()
  }

  // MARK: - 3. 进度与状态提示条

  @ViewBuilder
  var feedbackBanners: some View {
    VStack(spacing: 8) {
      if isImporting {
        HStack(spacing: 12) {
          Image(systemName: "arrow.down.doc.fill")
            .foregroundStyle(LearningTheme.softBlue)
          VStack(alignment: .leading, spacing: 5) {
            HStack {
              Text(String(format: NSLocalizedString("Indexing “%@”…", comment: ""), String(describing: importingFileName ?? NSLocalizedString("Lexicon File", comment: ""))))
                .font(.callout.weight(.medium))
              Spacer()
              Text(String(format: NSLocalizedString("Imported %@ entries", comment: ""), String(describing: (importProgress?.importedEntries ?? 0).formatted())))
                .font(.caption.monospacedDigit())
                .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
            }
            if let fraction = importProgress?.estimatedFraction {
              HairlineProgressBar(progress: fraction, tint: LearningTheme.primaryAccent(for: visualStyle), height: 4)
            } else {
              ProgressView()
                .controlSize(.small)
            }
          }
          Button("Cancel") {
            importTask?.cancel()
          }
          .buttonStyle(LearningGlassPillButtonStyle())
        }
        .arcGlassCard(cornerRadius: LearningTheme.cardCornerRadius, padding: 12)
        .transition(LearningMotion.scaleFadeTransition(scale: 0.985, reduceMotion: reduceMotion))
      }

      if let statusBanner {
        LearningBanner(kind: .success, message: statusBanner) {
          withAnimation(LearningMotion.resolve(LearningMotion.reveal, reduceMotion: reduceMotion)) {
            self.statusBanner = nil
          }
        }
      }

      if let errorBanner {
        LearningBanner(kind: .error, message: errorBanner) {
          withAnimation(LearningMotion.resolve(LearningMotion.reveal, reduceMotion: reduceMotion)) {
            self.errorBanner = nil
          }
        }
      }
    }
    .animation(
      LearningMotion.resolve(LearningMotion.reveal, reduceMotion: reduceMotion),
      value: LexiconBannerState(importing: isImporting, status: statusBanner, error: errorBanner)
    )
  }

  // MARK: - 4. 液态玻璃分段卡片书书架

  var bookshelfSection: some View {
    LazyVGrid(columns: shelfColumns, alignment: .leading, spacing: 20) {
      ForEach(shelfItems) { item in
        switch item {
        case .installed(let index, let source):
          let isDaily = activeWordbookId == source.id.uuidString
          LexiconBookCard(
            index: index,
            totalCount: sources.count,
            source: source,
            builtinInfo: BuiltinLexiconCatalog.info(for: source.id),
            isDailyWordbook: isDaily,
            isBusy: loadingBuiltinId == source.id || isImporting,
            onToggle: {
              repository.lexiconSourceRepository.toggleLexiconSource(source)
            },
            onSetDailyWordbook: {
              repository.wordbookService.setActiveWordbook(source)
            },
            onStartWordbook: onStartWordbook,
            onMovePrevious: {
              withAnimation(LearningMotion.resolve(LearningMotion.reflow, reduceMotion: reduceMotion)) {
                repository.lexiconSourceRepository.moveLexiconPriority(source, delta: -1)
              }
            },
            onMoveNext: {
              withAnimation(LearningMotion.resolve(LearningMotion.reflow, reduceMotion: reduceMotion)) {
                repository.lexiconSourceRepository.moveLexiconPriority(source, delta: 1)
              }
            },
            onRequestDelete: {
              sourcePendingDeletion = source
            },
            onUpdateBuiltin: {
              if let info = BuiltinLexiconCatalog.info(for: source.id) {
                enableBuiltin(info)
              }
            }
          )
          .overlay {
            if highlightedSourceId == source.id {
              let highlightShape = RoundedRectangle(cornerRadius: LearningTheme.bookCornerRadius, style: .continuous)
              let accent = LearningTheme.primaryAccent(for: visualStyle)
              highlightShape
                .fill(accent.opacity(0.08))
                .overlay(
                  highlightShape.strokeBorder(accent.opacity(0.78), lineWidth: 1.5)
                )
                .allowsHitTesting(false)
                .transition(.opacity)
            }
          }
          .modifier(
            LexiconCardDragModifier(
              id: source.id,
              contentType: LexiconCardDragModifier.installedType,
              isEnabled: !isImporting
            ) { draggedId in
              reorderInstalledCard(draggedId: draggedId, targetId: source.id)
            }
          )
          .id("installed-\(source.id.uuidString)")
        case .uninstalled(let info):
          UninstalledBuiltinBookCard(
            info: info,
            isLoading: loadingBuiltinId == info.id,
            isDisabled: loadingBuiltinId != nil || isImporting,
            onInstall: {
              enableBuiltin(info)
            }
          )
          .modifier(
            LexiconCardDragModifier(
              id: info.id,
              contentType: LexiconCardDragModifier.uninstalledType,
              isEnabled: !isImporting
            ) { draggedId in
              reorderUninstalledCard(draggedId: draggedId, targetId: info.id)
            }
          )
          .id("uninstalled-\(info.id.uuidString)")
        }
      }
    }
    .padding(.top, 4)
  }

  func reorderInstalledCard(draggedId: UUID, targetId: UUID) {
    guard !isImporting, draggedId != targetId,
          let fromIndex = sources.firstIndex(where: { $0.id == draggedId }),
          let toIndex = sources.firstIndex(where: { $0.id == targetId }) else {
      return
    }
    withAnimation(LearningMotion.resolve(LearningMotion.drop, reduceMotion: reduceMotion)) {
      sources.move(
        fromOffsets: IndexSet(integer: fromIndex),
        toOffset: toIndex > fromIndex ? toIndex + 1 : toIndex
      )
    }
    repository.lexiconSourceRepository.reorderLexiconSources(sources)
  }

  func reorderUninstalledCard(draggedId: UUID, targetId: UUID) {
    var orderedIds = uninstalledBuiltins.map(\.id.uuidString)
    guard !isImporting, draggedId != targetId,
          let fromIndex = orderedIds.firstIndex(of: draggedId.uuidString),
          let toIndex = orderedIds.firstIndex(of: targetId.uuidString) else {
      return
    }
    withAnimation(LearningMotion.resolve(LearningMotion.drop, reduceMotion: reduceMotion)) {
      orderedIds.move(
        fromOffsets: IndexSet(integer: fromIndex),
        toOffset: toIndex > fromIndex ? toIndex + 1 : toIndex
      )
      uninstalledLexiconOrder = orderedIds
    }
  }

}
