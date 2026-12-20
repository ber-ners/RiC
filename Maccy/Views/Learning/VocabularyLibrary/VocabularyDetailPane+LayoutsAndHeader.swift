import AppKit
import CoreServices.DictionaryServices
import Defaults
import SwiftUI
#if canImport(Translation)
import Translation
#endif

extension VocabularyDetailPane {
  // MARK: - Unified Margin Reading Layout (All 3 Skins)

  /// 统一 Margin 阅读工作台：纸面式单面板结构 + 轻量下划线标签切换「逐词解释 / 语境例句 / 词族与档案」。
  /// 全部颜色、细线、表面与强调色均由 `LearningTheme.*(for: visualStyle)` 驱动。
  func detailReadingLayout(collocations: [String], dictLines: [String]) -> some View {
    let activeTab = resolvedIntegratedTab
    let hairline = LearningTheme.nestedOverlay(for: visualStyle, alpha: 0.06)

    return VStack(alignment: .leading, spacing: 18) {
      headerSection

      Rectangle()
        .fill(hairline)
        .frame(height: LearningTheme.thinBorderWidth)

      meaningAndNoteSection

      // 轻量标签切换栏
      detailTabBar(activeTab: activeTab)
        .padding(.top, 4)

      // 标签内容区：直接铺在单一阅读画布上，无多层嵌套卡片割裂感
      Group {
        switch activeTab {
        case .words:
          extractedWordsSection(showTitleHeader: false)
        case .examples:
          VStack(alignment: .leading, spacing: 18) {
            contextSentencesSection
            if !collocations.isEmpty {
              Rectangle()
                .fill(hairline)
                .frame(height: LearningTheme.thinBorderWidth)
              collocationsSection(phrases: collocations)
            }
          }
        case .archive:
          VStack(alignment: .leading, spacing: 18) {
            if !relatedWords.isEmpty {
              relatedWordsSection
              Rectangle()
                .fill(hairline)
                .frame(height: LearningTheme.thinBorderWidth)
            }
            if !dictLines.isEmpty {
              systemDictionarySection(formattedLines: dictLines)
              Rectangle()
                .fill(hairline)
                .frame(height: LearningTheme.thinBorderWidth)
            }
            learningArchiveExpandedContent(showHeader: true)
          }
        }
      }
      .transition(.opacity)
      .animation(LearningMotion.resolve(LearningMotion.disclosure, reduceMotion: reduceMotion), value: activeTab)
    }
    .frame(maxWidth: 760, alignment: .leading)
    .padding(.horizontal, 32)
    .padding(.vertical, 26)
    .frame(maxWidth: .infinity, alignment: .center)
  }

  func detailTabBar(activeTab: IntegratedReadingDetailTab) -> some View {
    let tabs = availableIntegratedTabs
    let accent = LearningTheme.sectionAccent(for: visualStyle)
    let hairline = LearningTheme.nestedOverlay(for: visualStyle, alpha: 0.055)

    return VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 22) {
        ForEach(tabs) { tab in
          let isSelected = activeTab == tab
          Button {
            withAnimation(LearningMotion.resolve(LearningMotion.selection, reduceMotion: reduceMotion)) {
              integratedTab = tab
            }
          } label: {
            VStack(spacing: 9) {
              Text(detailTabTitle(for: tab))
                .font(.system(size: 13.5, weight: isSelected ? .semibold : .medium))
                .foregroundStyle(
                  isSelected
                    ? LearningTheme.primaryText(for: visualStyle)
                    : LearningTheme.secondaryText(for: visualStyle)
                )

              ZStack {
                Color.clear.frame(height: 2.5)
                if isSelected {
                  Capsule()
                    .fill(accent)
                    .frame(height: 2.5)
                    .matchedGeometryEffect(id: "IntegratedReadingTabUnderline", in: integratedTabNamespace)
                }
              }
            }
            .fixedSize()
            .contentShape(Rectangle())
          }
          .buttonStyle(MarginPressButtonStyle())
        }
        Spacer(minLength: 8)
      }

      Rectangle()
        .fill(hairline)
        .frame(height: LearningTheme.thinBorderWidth)
    }
  }

  func detailTabTitle(for tab: IntegratedReadingDetailTab) -> String {
    switch tab {
    case .words:
      let count = phraseBreakdowns.count
      return count > 0 ? String(format: NSLocalizedString("Word-by-Word Explanations (%@)", comment: ""), String(describing: count)) : NSLocalizedString("Word-by-Word Explanation", comment: "")
    case .examples:
      let count = vocabulary.captures.count + lexiconExamples.count
      return count > 0 ? String(format: NSLocalizedString("Contextual Examples (%@)", comment: ""), String(describing: count)) : NSLocalizedString("Contextual Example", comment: "")
    case .archive:
      return NSLocalizedString("Word Family & Profile", comment: "")
    }
  }

  // MARK: - 1. Word Header (Unified Margin Style)

  var headerSection: some View {
    let isLongTitle = vocabulary.displayWord.count > 24 || vocabulary.displayWord.contains(" ")
    let accent = LearningTheme.sectionAccent(for: visualStyle)

    return VStack(alignment: .leading, spacing: 12) {
      HStack(alignment: .top, spacing: 12) {
        Text(vocabulary.displayWord)
          .font(.system(size: isSentence ? 20 : (isLongTitle ? 24 : 30), weight: .bold, design: .rounded))
          .foregroundStyle(LearningTheme.primaryText(for: visualStyle))
          .lineLimit(isSentence ? nil : 3)
          .fixedSize(horizontal: false, vertical: true)
          .textSelection(.enabled)
          .layoutPriority(0)

        Spacer(minLength: 8)

        HStack(spacing: 7) {
          Button {
            copyVocabularyCard()
          } label: {
            Image(systemName: copiedFeedback ? "checkmark" : "doc.on.doc")
              .font(LearningFont.pt11p5Medium)
              .foregroundStyle(copiedFeedback ? accent : LearningTheme.secondaryText(for: visualStyle))
              .modifier(VocabularyIconButtonChrome(visualStyle: visualStyle))
          }
          .buttonStyle(MarginPressButtonStyle())
          .accessibilityLabel("Copy Entry & Primary Example")

          if vocabulary.isMastered {
            SubtleTagPill("Mastered", tint: accent, systemImage: "checkmark.circle.fill")
          } else {
            Button("Mark as Mastered") {
              repository.markAsMastered(vocabulary)
            }
            .buttonStyle(MarginPressButtonStyle())
            .font(LearningFont.pt12p5Semibold)
            .foregroundStyle(LearningTheme.accentBadgeForeground(for: visualStyle))
            .padding(.horizontal, 13)
            .padding(.vertical, 6.5)
            .background(
              RoundedRectangle(cornerRadius: LearningTheme.itemCornerRadius, style: .continuous)
                .fill(LearningTheme.accentBadgeFill(for: visualStyle))
            )
            .overlay(
              RoundedRectangle(cornerRadius: LearningTheme.itemCornerRadius, style: .continuous)
                .strokeBorder(
                  LearningTheme.primaryAccent(for: visualStyle).opacity(0.08),
                  lineWidth: LearningTheme.thinBorderWidth
                )
            )
            .fixedSize()
          }

          Menu {
            Button("Speak Word (⌘R)") {
              let token = "word:\(vocabulary.id.uuidString):\(speech.preferredAccent.rawValue)"
              speech.toggleSpeak(vocabulary.displayWord, accent: speech.preferredAccent, rate: SpeechSynthesizerService.normalRate, token: token)
            }
            if let sentence = vocabulary.primaryCapture?.contextSentence, !sentence.isEmpty {
              Button("Speak Primary Example (⌘⇧R)") {
                let capId = vocabulary.primaryCapture?.id.uuidString ?? "primary"
                speech.toggleSpeak(sentence, accent: speech.preferredAccent, rate: SpeechSynthesizerService.normalRate, token: "sentence:\(capId):normal")
              }
            }
            Divider()
            if extractableWords.count >= 2 {
              Button("Extract Words…") {
                flushDraftsImmediately()
                onRequestExtractWords()
              }
            }
            Button(vocabulary.resolvedMatchStatus == .unmatched ? "Search Lexicon Manually…" : "Switch Lexicon Match…") {
              flushDraftsImmediately()
              onRequestManualBind()
            }
            Button("Look Up in macOS Dictionary") {
              openSystemDictionaryApp()
            }
            Divider()
            Button("Delete Word", role: .destructive) {
              flushDraftsImmediately()
              onDelete()
            }
          } label: {
            Image(systemName: "ellipsis")
              .font(LearningFont.pt11p5Semibold)
              .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
              .modifier(VocabularyIconButtonChrome(visualStyle: visualStyle))
          }
          .menuStyle(.borderlessButton)
          .menuIndicator(.hidden)
          .fixedSize()
          .accessibilityLabel("More Actions")
        }
        .fixedSize()
        .layoutPriority(2)
      }

      // 第 2 行：发音控件 + 音标/词性/来源轻量元信息
      WrappingFlowLayout(horizontalSpacing: 10, verticalSpacing: 6) {
        AccentAudioControlsView(vocabId: vocabulary.id, word: vocabulary.displayWord)

        if let phonetic = vocabulary.phonetic, !phonetic.isEmpty {
          Text("/\(Self.compactPhonetic(phonetic))/")
            .font(.subheadline)
            .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
            .textSelection(.enabled)
        }

        let metaParts = buildHeaderMetaParts()
        if !metaParts.isEmpty {
          Text(metaParts.joined(separator: " · "))
            .font(.caption.weight(.medium))
            .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
            .textSelection(.enabled)
        }
      }
    }
  }

  func buildHeaderMetaParts() -> [String] {
    var parts: [String] = []
    if let pos = vocabulary.partOfSpeech, !pos.isEmpty {
      parts.append(pos)
    }
    if let source = vocabulary.matchedLexiconName,
       !source.isEmpty,
       source.caseInsensitiveCompare("DeepSeek AI") != .orderedSame {
      parts.append(source)
    }
    for tag in deduplicatedTags {
      parts.append(tag)
    }
    return parts
  }

}

/// 详情页头部的 28pt 图标按钮外观：Margin 控件表面 + 细线描边 + 悬停高亮。
private struct VocabularyIconButtonChrome: ViewModifier {
  let visualStyle: LearningVisualStyle
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var isHovered = false

  func body(content: Content) -> some View {
    let shape = RoundedRectangle(cornerRadius: LearningTheme.itemCornerRadius, style: .continuous)
    content
      .frame(width: 28, height: 28)
      .background(
        shape.fill(LearningTheme.controlSurfaceFill(for: visualStyle, isHovered: isHovered))
      )
      .overlay(
        shape.strokeBorder(
          isHovered
            ? LearningTheme.sectionAccent(for: visualStyle).opacity(0.14)
            : LearningTheme.nestedOverlay(for: visualStyle, alpha: 0.06),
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
