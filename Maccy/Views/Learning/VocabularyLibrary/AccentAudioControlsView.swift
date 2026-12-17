import AppKit
import CoreServices.DictionaryServices
import Defaults
import SwiftUI
#if canImport(Translation)
import Translation
#endif

struct AccentAudioControlsView: View {
  let vocabId: UUID
  let word: String

  @Environment(\.learningVisualStyle) var visualStyle
  @Environment(\.colorScheme) var colorScheme
  @Environment(\.accessibilityReduceMotion) var reduceMotion
  @State var speech = SpeechSynthesizerService.shared
  @State private var hoveredAccent: SpeechAccent?

  var body: some View {
    let accentColor = LearningTheme.sectionAccent(for: visualStyle)

    HStack(spacing: 6) {
      ForEach(SpeechAccent.allCases) { accent in
        let token = "word:\(vocabId.uuidString):\(accent.rawValue)"
        let playing = speech.isPlaying(token: token)
        let isPreferred = speech.preferredAccent == accent
        let isHovered = hoveredAccent == accent
        Button {
          speech.preferredAccent = accent
          speech.toggleSpeak(
            word,
            accent: accent,
            rate: SpeechSynthesizerService.normalRate,
            token: token
          )
        } label: {
          HStack(spacing: 4) {
            Image(systemName: playing ? "stop.fill" : "speaker.wave.2.fill")
              .font(.system(size: 10, weight: .semibold))
              .symbolEffect(.variableColor.iterative, isActive: playing)
            Text(accent.shortLabel)
              .font(.caption.weight(.semibold))
          }
          .foregroundStyle(
            playing
              ? LearningTheme.primaryCTAForeground(for: colorScheme)
              : (isPreferred ? LearningTheme.accentBadgeForeground(for: visualStyle) : LearningTheme.secondaryText(for: visualStyle))
          )
          .padding(.horizontal, 10)
          .padding(.vertical, 5)
          .background(
            playing
              ? accentColor
              : (isPreferred
                  ? LearningTheme.accentBadgeFill(for: visualStyle, isHovered: isHovered)
                  : LearningTheme.controlSurfaceFill(for: visualStyle, isHovered: isHovered)),
            in: Capsule()
          )
          .overlay(
            Capsule()
              .strokeBorder(
                playing || isPreferred
                  ? LearningTheme.accentBadgeBorder(for: visualStyle, isHovered: isHovered)
                  : LearningTheme.controlSurfaceBorder(for: visualStyle),
                lineWidth: LearningTheme.thinBorderWidth
              )
          )
        }
        .buttonStyle(MarginPressButtonStyle())
        .onHover { hovering in
          withAnimation(LearningMotion.resolve(LearningMotion.hover, reduceMotion: reduceMotion)) {
            if hovering {
              hoveredAccent = accent
            } else if hoveredAccent == accent {
              hoveredAccent = nil
            }
          }
        }
        .accessibilityLabel(playing ? "Stop Speaking" : String(format: "Speak %@", String(describing: accent.displayName)))
      }
    }
  }
}

