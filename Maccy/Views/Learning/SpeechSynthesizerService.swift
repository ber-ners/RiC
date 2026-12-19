import AVFoundation
import Defaults
import Foundation
import Observation

/// 系统已安装的英文语音选项（供设置页切换具体语音）。
nonisolated struct SpeechVoiceOption: Identifiable, Hashable, Sendable {
  let identifier: String
  let name: String
  let language: String
  let quality: Int

  var id: String { identifier }
}

nonisolated enum SpeechAccent: String, CaseIterable, Identifiable, Codable, Sendable {
  case us = "us"
  case uk = "uk"

  var id: String { rawValue }

  /// `AVSpeechSynthesisVoice` / `AVSpeechUtterance` 使用的 BCP-47 语言代码。
  var languageCode: String {
    switch self {
    case .us: return "en-US"
    case .uk: return "en-GB"
    }
  }

  /// 兼容仍传入 BCP-47 语言代码（如 `"en-US"`）的外部调用点。
  static func resolve(_ language: String) -> SpeechAccent? {
    if let accent = SpeechAccent(rawValue: language) {
      return accent
    }
    return allCases.first { $0.languageCode.caseInsensitiveCompare(language) == .orderedSame }
  }

  var shortLabel: String {
    switch self {
    case .us: return NSLocalizedString("US", comment: "")
    case .uk: return NSLocalizedString("UK", comment: "")
    }
  }

  var displayName: String {
    switch self {
    case .us: return NSLocalizedString("US Pronunciation", comment: "")
    case .uk: return NSLocalizedString("UK Pronunciation", comment: "")
    }
  }
}

/// 本地离线英文发音服务（基于系统 `AVSpeechSynthesizer`，不依赖网络，支持美/英音切换、语速控制与播放状态反馈）。
@MainActor
@Observable
final class SpeechSynthesizerService: NSObject, AVSpeechSynthesizerDelegate {
  static let shared = SpeechSynthesizerService()

  static let normalRate: Float = 0.46
  static let slowRate: Float = 0.36

  var preferredAccent: SpeechAccent = .us {
    didSet {
      guard preferredAccent != oldValue else { return }
      Defaults[.speechAccent] = preferredAccent
    }
  }
  /// 用户指定的系统语音 identifier；nil 表示按口音使用系统默认语音。
  var preferredVoiceIdentifier: String? = nil {
    didSet {
      guard preferredVoiceIdentifier != oldValue else { return }
      Defaults[.speechVoiceIdentifier] = preferredVoiceIdentifier
    }
  }
  private(set) var isSpeaking: Bool = false
  private(set) var activeToken: String? = nil

  /// 延迟创建：只在真正发音时才分配合成器及其音频缓冲，空闲菜单栏模式不持有。
  @ObservationIgnored private var synthesizer: AVSpeechSynthesizer?
  @ObservationIgnored private var currentUtteranceId: ObjectIdentifier?

  private override init() {
    preferredAccent = Defaults[.speechAccent]
    preferredVoiceIdentifier = Defaults[.speechVoiceIdentifier]
    super.init()
  }

  /// 列出系统内置的英文语音（排除拟声/特殊效果语音），供设置页选择。
  nonisolated static func availableVoices() -> [SpeechVoiceOption] {
    AVSpeechSynthesisVoice.speechVoices()
      .filter { voice in
        guard voice.language.hasPrefix("en") else { return false }
        guard !voice.voiceTraits.contains(.isNoveltyVoice) else { return false }
        return voice.identifier.hasPrefix("com.apple.voice.")
          || voice.voiceTraits.contains(.isPersonalVoice)
          || voice.quality.rawValue > 1
      }
      .map {
        SpeechVoiceOption(
          identifier: $0.identifier,
          name: $0.name,
          language: $0.language,
          quality: $0.quality.rawValue
        )
      }
      .sorted { lhs, rhs in
        if lhs.quality != rhs.quality { return lhs.quality > rhs.quality }
        if lhs.language != rhs.language { return lhs.language < rhs.language }
        return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
      }
  }

  nonisolated static func defaultVoiceName(for accent: SpeechAccent) -> String {
    AVSpeechSynthesisVoice(language: accent.languageCode)?.name ?? accent.shortLabel
  }

  nonisolated static func defaultVoiceIdentifier(for accent: SpeechAccent) -> String? {
    AVSpeechSynthesisVoice(language: accent.languageCode)?.identifier
  }

  /// 切换口音；若当前指定语音不属于该口音，则回到该口音的系统默认语音。
  func setPreferredAccent(_ accent: SpeechAccent) {
    preferredAccent = accent
    if let identifier = preferredVoiceIdentifier,
       let voice = AVSpeechSynthesisVoice(identifier: identifier),
       SpeechAccent.resolve(voice.language) != accent {
      preferredVoiceIdentifier = nil
    }
  }

  /// 选择具体语音；传入 nil/空字符串表示使用口音默认语音。
  func setPreferredVoice(_ identifier: String?) {
    let normalized = identifier.flatMap { $0.isEmpty ? nil : $0 }
    preferredVoiceIdentifier = normalized
    guard let normalized, let voice = AVSpeechSynthesisVoice(identifier: normalized) else { return }
    if let mappedAccent = SpeechAccent.resolve(voice.language) {
      preferredAccent = mappedAccent
    }
  }

  func isPlaying(token: String) -> Bool {
    isSpeaking && activeToken == token
  }

  func speak(
    _ text: String,
    language: String? = nil,
    rate: Float = SpeechSynthesizerService.normalRate,
    token: String? = nil
  ) {
    let resolvedLanguage: String
    if let language {
      resolvedLanguage = SpeechAccent.resolve(language)?.languageCode ?? language
    } else {
      resolvedLanguage = preferredAccent.languageCode
    }
    speakInternal(text, language: resolvedLanguage, rate: rate, token: token)
  }

  func toggleSpeak(
    _ text: String,
    accent: SpeechAccent? = nil,
    rate: Float = SpeechSynthesizerService.normalRate,
    token: String
  ) {
    if isPlaying(token: token) {
      stop()
      return
    }
    let resolvedAccent = accent ?? preferredAccent
    speakInternal(text, language: resolvedAccent.languageCode, rate: rate, token: token)
  }

  func stop() {
    currentUtteranceId = nil
    activeToken = nil
    isSpeaking = false
    if let synthesizer, synthesizer.isSpeaking {
      synthesizer.stopSpeaking(at: .immediate)
    }
  }

  private func speakInternal(_ text: String, language: String, rate: Float, token: String?) {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return }

    let synthesizer = ensureSynthesizer()
    if synthesizer.isSpeaking {
      synthesizer.stopSpeaking(at: .immediate)
    }

    let utterance = AVSpeechUtterance(string: trimmed)
    utterance.voice = resolvedVoice(for: language)
    utterance.rate = rate

    currentUtteranceId = ObjectIdentifier(utterance)
    activeToken = token
    isSpeaking = true
    synthesizer.speak(utterance)
  }

  private func resolvedVoice(for language: String) -> AVSpeechSynthesisVoice? {
    if let identifier = preferredVoiceIdentifier,
       let voice = AVSpeechSynthesisVoice(identifier: identifier),
       SpeechAccent.resolve(voice.language)?.languageCode == language {
      return voice
    }
    return AVSpeechSynthesisVoice(language: language)
  }

  private func ensureSynthesizer() -> AVSpeechSynthesizer {
    if let synthesizer { return synthesizer }
    let created = AVSpeechSynthesizer()
    created.delegate = self
    synthesizer = created
    return created
  }

  // MARK: - AVSpeechSynthesizerDelegate

  nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
    let finishedId = ObjectIdentifier(utterance)
    Task { @MainActor [weak self] in
      guard let self, self.currentUtteranceId == finishedId else { return }
      self.currentUtteranceId = nil
      self.activeToken = nil
      self.isSpeaking = false
    }
  }

  nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
    let cancelledId = ObjectIdentifier(utterance)
    Task { @MainActor [weak self] in
      guard let self, self.currentUtteranceId == cancelledId else { return }
      self.currentUtteranceId = nil
      self.activeToken = nil
      self.isSpeaking = false
    }
  }
}
