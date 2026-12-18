import AVFoundation
import Foundation
import Observation

enum SpeechAccent: String, CaseIterable, Identifiable {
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

  var preferredAccent: SpeechAccent = .us
  private(set) var isSpeaking: Bool = false
  private(set) var activeToken: String? = nil

  /// 延迟创建：只在真正发音时才分配合成器及其音频缓冲，空闲菜单栏模式不持有。
  @ObservationIgnored private var synthesizer: AVSpeechSynthesizer?
  @ObservationIgnored private var currentUtteranceId: ObjectIdentifier?

  private override init() {
    super.init()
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
    utterance.voice = AVSpeechSynthesisVoice(language: language)
    utterance.rate = rate

    currentUtteranceId = ObjectIdentifier(utterance)
    activeToken = token
    isSpeaking = true
    synthesizer.speak(utterance)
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
