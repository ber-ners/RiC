import AppKit
import Defaults

nonisolated extension CaptureIntakeMode: Defaults.Serializable {}
nonisolated extension CapturePolicyMode: Defaults.Serializable {}
nonisolated extension CustomRegexFilterRule: Defaults.Serializable {}
nonisolated extension DailyWordbookPlanSnapshot: Defaults.Serializable {}
nonisolated extension LearningVisualStyle: Defaults.Serializable {}
nonisolated extension LearningWindowSurface: Defaults.Serializable {}
nonisolated extension LearningGlassMaterial: Defaults.Serializable {}
nonisolated extension ReviewIntensity: Defaults.Serializable {}
nonisolated extension WordSelectionPriority: Defaults.Serializable {}
nonisolated extension WordbookSelectionMode: Defaults.Serializable {}

/// 自动检查更新的频率。默认关闭，保持「不主动联网」的隐私承诺。
nonisolated enum AppUpdateCheckFrequency: String, CaseIterable {
  case off
  case onLaunch
  case daily
  case weekly
}

nonisolated extension AppUpdateCheckFrequency: Defaults.Serializable {}

nonisolated extension Defaults.Keys {
#if DEBUG
  static let testingSuiteName = "\(Bundle.main.bundleIdentifier ?? "com.lexicontext.app").uitests"

  /// 当前偏好持久化域名称，供判断键是否真实保存过时使用。
  nonisolated static let preferencesSuiteName: String = AppDelegate.isTesting
    ? testingSuiteName
    : (Bundle.main.bundleIdentifier ?? "com.lexicontext.app")

  nonisolated(unsafe) private static let preferencesSuite: UserDefaults = AppDelegate.isTesting
    ? (UserDefaults(suiteName: testingSuiteName) ?? .standard)
    : .standard
#else
  nonisolated static let preferencesSuiteName: String = Bundle.main.bundleIdentifier ?? "com.lexicontext.app"
  nonisolated(unsafe) private static let preferencesSuite: UserDefaults = .standard
#endif

  // MARK: - 捕获方式、应用范围与过滤配置
  static let clipboardCheckInterval = Key<Double>("clipboardCheckInterval", default: 0.5, suite: preferencesSuite)
  static let ignoreEvents = Key<Bool>("ignoreEvents", default: false, suite: preferencesSuite)
  static let ignoreOnlyNextEvent = Key<Bool>("ignoreOnlyNextEvent", default: false, suite: preferencesSuite)
  static let activeSelectionCaptureEnabled = Key<Bool>("activeSelectionCaptureEnabled", default: true, suite: preferencesSuite)
  static let passiveClipboardCaptureEnabled = Key<Bool>("passiveClipboardCaptureEnabled", default: true, suite: preferencesSuite)
  static let ignoreAllAppsExceptListed = Key<Bool>("ignoreAllAppsExceptListed", default: false, suite: preferencesSuite)
  /// 黑名单应用列表（兼容旧版 `ignoredApps` 存储键）
  static let ignoredApps = Key<[String]>("ignoredApps", default: [], suite: preferencesSuite)
  /// 白名单应用列表（与黑名单独立存储，切换模式不丢失配置）
  static let whitelistedApps = Key<[String]>("whitelistedApps", default: [], suite: preferencesSuite)
  /// 生效中的自定义正则模式列表（与 `customRegexRules` 启用项保持同步以兼容旧调用方）
  static let ignoreRegexp = Key<[String]>("ignoreRegexp", default: [], suite: preferencesSuite)
  /// 结构化自定义正则规则列表（支持独立启用/停用与备注名）
  static let customRegexRules = Key<[CustomRegexFilterRule]>("customRegexRules", default: [], suite: preferencesSuite)
  static let ignoredPasteboardTypes = Key<Set<String>>(
    "ignoredPasteboardTypes",
    default: Set([
      "Pasteboard generator type",
      "com.agilebits.onepassword",
      "com.typeit4me.clipping",
      "de.petermaurer.TransientPasteboardType",
      "net.antelle.keeweb"
    ]),
    suite: preferencesSuite
  )

  // MARK: - 收录规则与内置内容过滤
  static let captureIntakeMode = Key<CaptureIntakeMode>("captureIntakeMode", default: .smart, suite: preferencesSuite)
  static let capturePolicyMode = Key<CapturePolicyMode>("capturePolicyMode", default: .allEnglishWords, suite: preferencesSuite)
  static let filterURLsAndEmails = Key<Bool>("filterURLsAndEmails", default: true, suite: preferencesSuite)
  static let filterFilePaths = Key<Bool>("filterFilePaths", default: true, suite: preferencesSuite)
  static let filterTerminalCommands = Key<Bool>("filterTerminalCommands", default: true, suite: preferencesSuite)
  static let filterCodeTokens = Key<Bool>("filterCodeTokens", default: true, suite: preferencesSuite)
  static let filterSensitiveInfo = Key<Bool>("filterSensitiveInfo", default: true, suite: preferencesSuite)
  static let captureWholeSentenceOnTier2 = Key<Bool>("captureWholeSentenceOnTier2", default: true, suite: preferencesSuite)
  static let autoExtractWordsFromPhrases = Key<Bool>("autoExtractWordsFromPhrases", default: false, suite: preferencesSuite)

  // MARK: - 通知与外观
  static let silentNotificationsEnabled = Key<Bool>("silentNotificationsEnabled", default: true, suite: preferencesSuite)
  static let captureSoundEnabled = Key<Bool>("captureSoundEnabled", default: false, suite: preferencesSuite)
  static let showInStatusBar = Key<Bool>("showInStatusBar", default: true, suite: preferencesSuite)
  static let isMainSidebarVisible = Key<Bool>("isMainSidebarVisible", default: true, suite: preferencesSuite)
  static let learningVisualStyle = Key<LearningVisualStyle>("learningVisualStyle", default: .darkPink, suite: preferencesSuite)
  static let learningWindowSurface = Key<LearningWindowSurface>("learningWindowSurface", default: .glass, suite: preferencesSuite)
  static let learningBackgroundBlur = Key<Double>("learningBackgroundBlur", default: 0.80, suite: preferencesSuite)
  static let learningGlassUsesLightAppearance = Key<Bool>("learningGlassUsesLightAppearance", default: false, suite: preferencesSuite)
  static let learningBackgroundOpacity = Key<Double>("learningBackgroundOpacity", default: 0.35, suite: preferencesSuite)
  /// 玻璃模式背景不透明度（0...1），语义与 Margin 的「背景不透明度」一致。
  /// 未设置时沿用 `learningBackgroundOpacity`，避免老用户升级后背景突变。
  nonisolated static let learningBackgroundTintOpacityStorageKey = "learningBackgroundTintOpacity"
  static let learningBackgroundTintOpacity = Key<Double>(
    learningBackgroundTintOpacityStorageKey,
    default: 0.95,
    suite: preferencesSuite
  )
  static let learningBackgroundTintHex = Key<String>("learningBackgroundTintHex", default: "#1E2124", suite: preferencesSuite)
  static let learningGlassMaterial = Key<LearningGlassMaterial>("learningGlassMaterial", default: .frosted, suite: preferencesSuite)
  static let learningBackgroundCustomTintEnabled = Key<Bool>("learningBackgroundCustomTintEnabled", default: false, suite: preferencesSuite)
  static let learningAccentHex = Key<String>("learningAccentHex", default: "#49A3B0", suite: preferencesSuite)
  static let learningCustomAccentEnabled = Key<Bool>("learningCustomAccentEnabled", default: false, suite: preferencesSuite)

  // MARK: - 学习来源、计划与选词优先级
  static let learningSourceCapturedEnabled = Key<Bool>("learningSourceCapturedEnabled", default: true, suite: preferencesSuite)
  static let learningSourceWordbookEnabled = Key<Bool>("learningSourceWordbookEnabled", default: true, suite: preferencesSuite)
  static let learningSourceManualEnabled = Key<Bool>("learningSourceManualEnabled", default: true, suite: preferencesSuite)
  static let dailyNewWordLimit = Key<Int>("dailyNewWordLimit", default: 30, suite: preferencesSuite)
  static let dailyWordbookWordLimit = Key<Int>("dailyWordbookWordLimit", default: 50, suite: preferencesSuite)
  static let activeWordbookId = Key<String?>("activeWordbookId", default: nil, suite: preferencesSuite)
  static let wordbookSelectionMode = Key<WordbookSelectionMode>("wordbookSelectionMode", default: .contextWithAI, suite: preferencesSuite)
  static let wordSelectionPriorities = Key<[WordSelectionPriority]>(
    "wordSelectionPriorities",
    default: WordSelectionPriority.defaultOrder,
    suite: preferencesSuite
  )
  static let cachedDailyWordbookPlan = Key<DailyWordbookPlanSnapshot?>("cachedDailyWordbookPlan", default: nil, suite: preferencesSuite)
  static let uninstalledLexiconOrder = Key<[String]>("uninstalledLexiconOrder", default: [], suite: preferencesSuite)
  static let dailyStudyMinutesGoal = Key<Int>("dailyStudyMinutesGoal", default: 20, suite: preferencesSuite)

  // MARK: - 复习计划、计时与备份
  static let dailyReviewLimit = Key<Int>("dailyReviewLimit", default: 150, suite: preferencesSuite)
  static let reviewIntensity = Key<ReviewIntensity>("reviewIntensity", default: .standard, suite: preferencesSuite)
  static let autoTrackInAppStudyTime = Key<Bool>("autoTrackInAppStudyTime", default: true, suite: preferencesSuite)
  static let autoStudyIdleThresholdSeconds = Key<Int>("autoStudyIdleThresholdSeconds", default: 90, suite: preferencesSuite)
  static let autoSpeakOnReviewCard = Key<Bool>("autoSpeakOnReviewCard", default: false, suite: preferencesSuite)
  static let lastBackupDate = Key<Date?>("lastBackupDate", default: nil, suite: preferencesSuite)

  // MARK: - 释义与 DeepSeek AI 配置
  static let localDictionaryFallbackEnabled = Key<Bool>("localDictionaryFallbackEnabled", default: true, suite: preferencesSuite)
  static let deepSeekAPIKey = Key<String>("deepSeekAPIKey", default: "", suite: preferencesSuite)
  static let deepSeekBaseURL = Key<String>("deepSeekBaseURL", default: "https://api.deepseek.com", suite: preferencesSuite)
  static let deepSeekModel = Key<String>("deepSeekModel", default: "deepseek-chat", suite: preferencesSuite)
  static let autoEnrichUnmatchedWithAI = Key<Bool>("autoEnrichUnmatchedWithAI", default: false, suite: preferencesSuite)

  // MARK: - 自动更新
  static let updateCheckFrequency = Key<AppUpdateCheckFrequency>(
    "updateCheckFrequency", default: .off, suite: preferencesSuite
  )
  static let lastUpdateCheckDate = Key<Date?>("lastUpdateCheckDate", default: nil, suite: preferencesSuite)
  /// GitHub 403 / 限流后的冷却截止时间，冷却期内自动检查直接跳过。
  static let updateCheckCooldownUntil = Key<Date?>("updateCheckCooldownUntil", default: nil, suite: preferencesSuite)

  // MARK: - 设置迁移标记
  static let settingsSchemaVersion = Key<Int>("settingsSchemaVersion", default: 1, suite: preferencesSuite)
}

/// 设置系统 V2 幂等迁移器：无损兼容旧版 `ignoredApps` 白名单与 `ignoreRegexp` 字符串列表。
enum SettingsMigrationV2 {
  static let currentVersion = 2

  @MainActor
  static func migrateIfNeeded() {
    guard Defaults[.settingsSchemaVersion] < currentVersion else { return }

    // 1. 若旧版处于白名单模式且有列表，将旧列表无损迁移到独立白名单键，防止切换模式丢失
    if Defaults[.ignoreAllAppsExceptListed]
      && Defaults[.whitelistedApps].isEmpty
      && !Defaults[.ignoredApps].isEmpty {
      Defaults[.whitelistedApps] = Defaults[.ignoredApps]
      Defaults[.ignoredApps] = []
    }

    // 2. 将旧版 `[String]` 正则列表迁移为支持独立启停的结构化 `CustomRegexFilterRule`
    if Defaults[.customRegexRules].isEmpty && !Defaults[.ignoreRegexp].isEmpty {
      let migrated = Defaults[.ignoreRegexp]
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty }
        .map { CustomRegexFilterRule(name: "", pattern: $0, isEnabled: true) }
      Defaults[.customRegexRules] = migrated
    }

    // 3. 规范化选词优先级，确保四项完整
    Defaults[.wordSelectionPriorities] = WordSelectionPriority.normalized(Defaults[.wordSelectionPriorities])

    Defaults[.settingsSchemaVersion] = currentVersion
  }

  /// 将结构化自定义正则规则的启用项同步回 `Defaults[.ignoreRegexp]`，保证所有读取方行为一致。
  @MainActor
  static func syncEnabledRegexRules(_ rules: [CustomRegexFilterRule]) {
    let activePatterns = rules
      .filter(\.isEnabled)
      .map { $0.pattern.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }
    if Defaults[.ignoreRegexp] != activePatterns {
      Defaults[.ignoreRegexp] = activePatterns
    }
  }
}
