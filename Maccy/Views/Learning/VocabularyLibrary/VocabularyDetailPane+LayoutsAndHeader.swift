import AppKit
import CoreServices.DictionaryServices
import Defaults
import SwiftUI
#if canImport(Translation)
import Translation
#endif

extension VocabularyDetailPane {
  // MARK: - Dual-Style Detail Layouts

  /// 风格 1：Margin 深色工作台（炭灰卡片 + 细线分隔 + teal 强调）
  func obsidianCardsLayout(collocations: [String], dictLines: [String]) -> some View {
    VStack(alignment: .leading, spacing: 14) {
      // Card 1: 词头 + 音标发音 + 核心释义 + AI 解析 + 个人笔记
      VStack(alignment: .leading, spacing: 16) {
        headerSection

        Rectangle()
          .fill(LearningTheme.hairline(for: visualStyle, elevated: true))
          .frame(height: LearningTheme.thinBorderWidth)

        meaningAndNoteSection
      }
      .arcGlassCard(cornerRadius: LearningTheme.bookCornerRadius, padding: 20)

      // Card 2: 多词短语/对话的单词提取与逐词解释卡
      if hasExtractedWordsContent {
        extractedWordsSection(showTitleHeader: true)
          .arcGlassCard(cornerRadius: LearningTheme.bookCornerRadius, padding: 18)
      }

      // Card 3: 语境例句与常用搭配卡
      VStack(alignment: .leading, spacing: 14) {
        contextSentencesSection

        if !collocations.isEmpty {
          Rectangle()
            .fill(LearningTheme.hairline(for: visualStyle, elevated: true))
            .frame(height: LearningTheme.thinBorderWidth)
          collocationsSection(phrases: collocations)
        }
      }
      .arcGlassCard(cornerRadius: LearningTheme.bookCornerRadius, padding: 18)

      // Card 4: 同族关联词、系统词典参考与学习档案
      VStack(alignment: .leading, spacing: 14) {
        if !relatedWords.isEmpty {
          relatedWordsSection
          Rectangle()
            .fill(LearningTheme.hairline(for: visualStyle, elevated: true))
            .frame(height: LearningTheme.thinBorderWidth)
        }

        if !dictLines.isEmpty {
          systemDictionarySection(formattedLines: dictLines)
          Rectangle()
            .fill(LearningTheme.hairline(for: visualStyle, elevated: true))
            .frame(height: LearningTheme.thinBorderWidth)
        }

        learningArchiveDisclosure
      }
      .arcGlassCard(cornerRadius: LearningTheme.bookCornerRadius, padding: 18)
    }
    .frame(maxWidth: 780, alignment: .leading)
    .padding(.horizontal, 24)
    .padding(.vertical, 20)
    .frame(maxWidth: .infinity, alignment: .center)
  }

  /// 风格 2：Margin 纸感精读工作台（纯净白单面板阅读面 + 轻量下划线标签切换「逐词解释 / 语境例句 / 词族与档案」）
  func integratedReadingLayout(collocations: [String], dictLines: [String]) -> some View {
    let activeTab = resolvedIntegratedTab
    let hairline = LearningTheme.hairline(for: .integratedReading)

    return VStack(alignment: .leading, spacing: 18) {
      headerSection

      Rectangle()
        .fill(hairline)
        .frame(height: LearningTheme.thinBorderWidth)

      meaningAndNoteSection

      // 轻量标签切换栏
      integratedReadingTabBar(activeTab: activeTab)
        .padding(.top, 4)

      // 标签内容区（直接铺在纯净白阅读面上，无多层嵌套卡片割裂感）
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

  func integratedReadingTabBar(activeTab: IntegratedReadingDetailTab) -> some View {
    let tabs = availableIntegratedTabs
    let accent = LearningTheme.sectionAccent(for: .integratedReading)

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
              Text(integratedTabTitle(for: tab))
                .font(.system(size: 13.5, weight: isSelected ? .semibold : .medium))
                .foregroundStyle(isSelected ? LearningTheme.primaryText(for: .integratedReading) : LearningTheme.secondaryText(for: .integratedReading))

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
        .fill(LearningTheme.hairline(for: .integratedReading))
        .frame(height: LearningTheme.thinBorderWidth)
    }
  }

  func integratedTabTitle(for tab: IntegratedReadingDetailTab) -> String {
    switch tab {
    case .words:
      let count = phraseBreakdowns.count
      return count > 0 ? String(format: "Word-by-Word Explanations (%@)", String(describing: count)) : NSLocalizedString("Word-by-Word Explanation", comment: "")
    case .examples:
      let count = vocabulary.captures.count + lexiconExamples.count
      return count > 0 ? String(format: "Contextual Examples (%@)", String(describing: count)) : NSLocalizedString("Contextual Example", comment: "")
    case .archive:
      return NSLocalizedString("Word Family & Profile", comment: "")
    }
  }

  // MARK: - 1. Word Header (Dual Style: Margin Dark / Paper Light)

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
              .font(.system(size: 11.5, weight: .medium))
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
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundStyle(
              visualStyle.isDarkCanvas
                ? LearningTheme.primaryCTAForeground(for: visualStyle.preferredColorScheme)
                : LearningTheme.accentBadgeForeground(for: visualStyle)
            )
            .padding(.horizontal, 13)
            .padding(.vertical, 6.5)
            .background(
              RoundedRectangle(cornerRadius: LearningTheme.itemCornerRadius, style: .continuous)
                .fill(
                  visualStyle.isDarkCanvas
                    ? LearningTheme.primaryCTAFill(for: visualStyle.preferredColorScheme)
                    : LearningTheme.accentBadgeFill(for: visualStyle)
                )
            )
            .overlay(
              RoundedRectangle(cornerRadius: LearningTheme.itemCornerRadius, style: .continuous)
                .strokeBorder(
                  visualStyle.isDarkCanvas
                    ? LearningTheme.hairline(for: visualStyle, elevated: true)
                    : LearningTheme.accentBadgeBorder(for: visualStyle),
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
              saveDebounceTask?.cancel()
              onDelete()
            }
          } label: {
            Image(systemName: "ellipsis")
              .font(.system(size: 11.5, weight: .semibold))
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
            ? LearningTheme.sectionAccent(for: visualStyle).opacity(0.45)
            : LearningTheme.controlSurfaceBorder(for: visualStyle),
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
