import AppKit
import CoreServices.DictionaryServices
import Defaults
import SwiftUI
#if canImport(Translation)
import Translation
#endif

// MARK: - Context Sentence Row (De-boxed Editorial Quote Style with Normal + 0.8x Slow Listening)

struct CaptureSentenceCardRow: View {
  let vocabulary: Vocabulary
  let capture: Capture
  let isPrimary: Bool
  let isHighlightedDay: Bool
  let onTogglePrimary: () -> Void
  let onDelete: () -> Void

  @Environment(\.learningVisualStyle) var visualStyle
  @Environment(\.colorScheme) var colorScheme
  @Environment(\.accessibilityReduceMotion) var reduceMotion
  @State var speech = SpeechSynthesizerService.shared
  @State var isHovered = false

  var hasSentence: Bool {
    !(capture.contextSentence?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
  }

  var body: some View {
    let normalToken = "sentence:\(capture.id.uuidString):normal"
    let slowToken = "sentence:\(capture.id.uuidString):slow"
    let playingNormal = speech.isPlaying(token: normalToken)
    let playingSlow = speech.isPlaying(token: slowToken)
    let slateColor = LearningTheme.adaptiveSlate(for: colorScheme)
    let secondaryText = LearningTheme.secondaryText(for: visualStyle)

    VStack(alignment: .leading, spacing: 6) {
      if let sentence = capture.contextSentence, !sentence.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        HighlightedSentenceText(
          sentence: sentence,
          targetWord: vocabulary.displayWord,
          surfaceForm: capture.surfaceForm,
          font: .body,
          lineSpacing: 4.5
        )
      } else {
        Text(capture.surfaceForm)
          .font(.body)
          .foregroundStyle(LearningTheme.primaryText(for: visualStyle))
          .textSelection(.enabled)
      }

      HStack(spacing: 7) {
        if capture.resolvedCaptureMode == .lexiconPlan {
          Text("Wordbook Study Example")
            .font(.caption2.weight(.medium))
            .foregroundStyle(secondaryText)
        }
        if isPrimary {
          Button(action: onTogglePrimary) {
            HStack(spacing: 3) {
              Image(systemName: "star.fill")
                .font(.system(size: 9))
              Text("Primary Example")
                .font(.caption2.weight(.semibold))
            }
            .foregroundStyle(LearningTheme.amber)
          }
          .buttonStyle(MarginPressButtonStyle())
          .accessibilityLabel("Clear Primary Example")
        } else if hasSentence {
          Button(action: onTogglePrimary) {
            Label("Set as Primary Example", systemImage: "star")
              .font(.caption2)
              .foregroundStyle(secondaryText)
          }
          .buttonStyle(MarginPressButtonStyle())
          .opacity(isHovered ? 1 : 0.65)
        }

        if isHighlightedDay {
          Text((isPrimary || hasSentence) ? "· Today" : "Today")
            .font(.caption2.weight(.medium))
            .foregroundStyle(slateColor)
        }

        if let app = capture.sourceAppName, !app.isEmpty {
          HStack(spacing: 4) {
            SourceAppIconView(bundleId: capture.sourceAppBundleId, appName: app, size: 12, fallbackTint: secondaryText)
            Text(app)
              .font(.caption2)
              .foregroundStyle(secondaryText.opacity(0.75))
              .lineLimit(1)
          }
        }

        Text(capture.capturedAt.formatted(date: isHighlightedDay ? .omitted : .abbreviated, time: .shortened))
          .font(.caption2.monospacedDigit())
          .foregroundStyle(secondaryText.opacity(0.75))

        Spacer()

        if hasSentence, let sentence = capture.contextSentence {
          Button {
            speech.toggleSpeak(
              sentence,
              accent: speech.preferredAccent,
              rate: SpeechSynthesizerService.normalRate,
              token: normalToken
            )
          } label: {
            Image(systemName: playingNormal ? "stop.fill" : "speaker.wave.1")
              .font(.caption2)
              .foregroundStyle(playingNormal ? slateColor : secondaryText)
          }
          .buttonStyle(MarginPressButtonStyle())
          .opacity(isHovered || playingNormal ? 1 : 0.7)
          .accessibilityLabel(playingNormal ? "Stop Speaking" : "Speak Original Sentence")

          Button {
            speech.toggleSpeak(
              sentence,
              accent: speech.preferredAccent,
              rate: SpeechSynthesizerService.slowRate,
              token: slowToken
            )
          } label: {
            Text(playingSlow ? "Stop" : "0.8×")
              .font(.system(size: 10, weight: .medium, design: .monospaced))
              .foregroundStyle(playingSlow ? slateColor : secondaryText)
              .padding(.horizontal, 5)
              .padding(.vertical, 1.5)
              .background(
                playingSlow
                  ? LearningTheme.accentBadgeFill(for: visualStyle)
                  : LearningTheme.controlSurfaceFill(for: visualStyle),
                in: RoundedRectangle(cornerRadius: LearningTheme.microCornerRadius, style: .continuous)
              )
              .overlay(
                RoundedRectangle(cornerRadius: LearningTheme.microCornerRadius, style: .continuous)
                  .strokeBorder(LearningTheme.controlSurfaceBorder(for: visualStyle), lineWidth: LearningTheme.thinBorderWidth)
              )
          }
          .buttonStyle(MarginPressButtonStyle())
          .opacity(isHovered || playingSlow ? 1 : 0.75)
          .accessibilityLabel(playingSlow ? "Stop Slow Speech" : "Slow-Read Original Sentence")
        }

        Button(role: .destructive, action: onDelete) {
          Image(systemName: "trash")
            .font(.caption2)
            .foregroundStyle(secondaryText)
        }
        .buttonStyle(MarginPressButtonStyle())
        .opacity(isHovered ? 1 : 0.35)
        .accessibilityLabel("Delete This Sentence")
      }
    }
    .padding(12)
    .background(
      RoundedRectangle(cornerRadius: 10, style: .continuous)
        .fill(LearningTheme.nestedSurfaceFill(for: visualStyle, isHovered: isHovered))
    )
    .overlay(
      RoundedRectangle(cornerRadius: 10, style: .continuous)
        .strokeBorder(
          isHovered
            ? LearningTheme.sectionAccent(for: visualStyle).opacity(0.35)
            : LearningTheme.nestedSurfaceBorder(for: visualStyle),
          lineWidth: LearningTheme.thinBorderWidth
        )
    )
    .onHover { hovering in
      withAnimation(LearningMotion.resolve(LearningMotion.hover, reduceMotion: reduceMotion)) {
        isHovered = hovering
      }
    }
    .contextMenu {
      if hasSentence {
        Button(isPrimary ? "Clear Primary Example" : "Set as Primary Example", action: onTogglePrimary)
        if let sentence = capture.contextSentence {
          Button("Speak Original Sentence at Normal Speed") {
            speech.toggleSpeak(sentence, accent: speech.preferredAccent, rate: SpeechSynthesizerService.normalRate, token: normalToken)
          }
          Button("Slow Listening (0.8×)") {
            speech.toggleSpeak(sentence, accent: speech.preferredAccent, rate: SpeechSynthesizerService.slowRate, token: slowToken)
          }
        }
      }
      Divider()
      Button("Delete This Sentence", role: .destructive, action: onDelete)
    }
  }
}

