import AppKit
import Defaults
import SwiftUI
import UniformTypeIdentifiers

/// 设置页面 4：复习计划（复习计划、学习计时、本地数据与备份）。
struct ReviewDataSettingsPage: View {
  var onStartReview: (() -> Void)? = nil
  var dailyReviewPlan: DailyReviewPlan? = nil
  var onRefreshDailyReview: (() -> Void)? = nil

  @Environment(\.learningVisualStyle) private var visualStyle
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  // A. 复习计划（不重复配置每日新词上限，该项仅在「学习」页）
  @Default(.dailyReviewLimit) private var dailyReviewLimit
  @Default(.dailyNewWordLimit) private var dailyNewWordLimit
  @Default(.reviewIntensity) private var reviewIntensity
  @Default(.autoSpeakOnReviewCard) private var autoSpeakOnReviewCard

  // B. 学习计时
  @Default(.autoTrackInAppStudyTime) private var autoTrackInAppStudyTime
  @Default(.autoStudyIdleThresholdSeconds) private var autoStudyIdleThresholdSeconds
  @Default(.dailyStudyMinutesGoal) private var dailyStudyMinutesGoal

  // C. 备份元数据
  @Default(.lastBackupDate) private var lastBackupDate

  @State private var repository = LearningRepository.shared
  @State private var studyTracker = StudyTimeTracker.shared

  @State private var availableBackups: [DatabaseBackupInfo] = []
  @State private var isBackupListExpanded = false
  @State private var restoreTargetBackup: DatabaseBackupInfo? = nil
  @State private var showRestoreConfirmAlert = false
  @State private var pendingRestoreName: String? = Storage.shared.pendingRestoreBackupName
  @State private var backupStatus: (ok: Bool, message: String)? = nil
  @State private var isCreatingBackup = false

  @State private var exportFormat: LearningExportFormat = .json
  @State private var exportStatus: (ok: Bool, message: String, exportedURL: URL?)? = nil

  // D. 语音与发音
  @State private var speech = SpeechSynthesizerService.shared
  @State private var availableVoices: [SpeechVoiceOption] = SpeechSynthesizerService.availableVoices()
  @State private var previewCounter: Int = 0

  private static let backupDateFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.locale = Locale.current
    formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
    return formatter
  }()

  var body: some View {
    SettingsPageScrollContainer {
      reviewPlanSection
      voiceSection
      studyTimerSection
      localDataAndBackupSection
    }
    .onAppear {
      refreshBackups()
      availableVoices = SpeechSynthesizerService.availableVoices()
    }
    .alert("Schedule restore from this backup?", isPresented: $showRestoreConfirmAlert) {
      Button("Cancel", role: .cancel) {
        restoreTargetBackup = nil
      }
      Button("Confirm Restore", role: .destructive) {
        confirmRestore()
      }
    } message: {
      if let target = restoreTargetBackup {
        Text(String(format: "A protective pre-restore snapshot of the current database will be created, then verified and safely replaced with “%@” at the next launch. Continue?", String(describing: target.fileName)))
      }
    }
  }

  // MARK: - A. 复习计划

  private var reviewPlanSection: some View {
    let plan = dailyReviewPlan ?? repository.reviewService.dailyReviewPlan(
      dailyNewLimit: dailyNewWordLimit,
      dailyReviewLimit: dailyReviewLimit
    )
    let usedRepeat = plan.usage.repeatReviews
    let remainingRepeat = max(0, dailyReviewLimit - usedRepeat)
    let loadProgress = dailyReviewLimit > 0 ? min(1.0, Double(usedRepeat) / Double(dailyReviewLimit)) : 0

    return SettingsSectionCard(
      NSLocalizedString("Review Plan", comment: "")
    ) {
      if let onStartReview {
        Button("Review Due Words", action: onStartReview)
          .buttonStyle(LearningGlassPillButtonStyle(tint: LearningTheme.primaryAccent(for: visualStyle)))
      }
    } content: {
      SettingsStepperRow(
        title: NSLocalizedString("Daily Due Review Limit", comment: ""),
        value: $dailyReviewLimit,
        range: 20...500,
        step: 10,
        unit: NSLocalizedString("times", comment: "")
      )

      SettingsRowDivider()

      HStack {
        Text("Study Intensity")
          .font(LearningFont.pt13Medium)
        Spacer()
        Picker("Study Intensity", selection: $reviewIntensity) {
          ForEach(ReviewIntensity.allCases) { level in
            Text(level.displayName).tag(level)
          }
        }
        .labelsHidden()
        .pickerStyle(.segmented)
        .frame(width: 210)
        .help(reviewIntensity.summary)
      }
      .padding(.vertical, 8)

      SettingsRowDivider()

      // 当前复习负载 + 超出上限待复习词条数
      VStack(alignment: .leading, spacing: 10) {
        HStack(spacing: 12) {
          metricBox(
            label: NSLocalizedString("Reviews Today", comment: ""),
            value: String(format: "%@ / %@", String(describing: usedRepeat), String(describing: dailyReviewLimit)),
            detail: String(format: "%@ left", String(describing: remainingRepeat))
          )

          metricBox(
            label: NSLocalizedString("Review Queue", comment: ""),
            value: String(format: "%@ words", String(describing: plan.cards.count)),
            detail: plan.cards.isEmpty ? NSLocalizedString("Empty", comment: "") : NSLocalizedString("Ready", comment: "")
          )

          metricBox(
            label: NSLocalizedString("Over Limit", comment: ""),
            value: String(format: "%@ words", String(describing: plan.deferredCount)),
            detail: plan.deferredCount > 0 ? NSLocalizedString("Continues tomorrow", comment: "") : NSLocalizedString("None", comment: ""),
            highlightWarning: plan.deferredCount > 0
          )
        }

        HairlineProgressBar(
          progress: loadProgress,
          tint: loadProgress >= 1.0 ? LearningTheme.warningOrange : LearningTheme.primaryAccent(for: visualStyle),
          height: 4
        )
      }
      .padding(.vertical, 8)

      SettingsRowDivider()

      SettingsToggleRow(
        title: NSLocalizedString("Auto-Speak Review Cards", comment: ""),
        isOn: $autoSpeakOnReviewCard
      )
    }
  }

  private func metricBox(
    label: String,
    value: String,
    detail: String,
    highlightWarning: Bool = false
  ) -> some View {
    let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
    return VStack(alignment: .leading, spacing: 3) {
      Text(label)
        .font(.caption2)
        .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
      Text(value)
        .font(LearningFont.pt14Semibold.monospacedDigit())
        .foregroundStyle(highlightWarning ? LearningTheme.warningOrange : .primary)
      Text(detail)
        .font(.caption2)
        .foregroundStyle(.tertiary)
        .lineLimit(1)
    }
    .padding(10)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(LearningTheme.nestedSurfaceFill(for: visualStyle), in: shape)
    .overlay(
      shape.strokeBorder(LearningTheme.nestedSurfaceBorder(for: visualStyle), lineWidth: 0.75)
    )
  }

  // MARK: - A2. 语音与发音

  private var preferredVoiceBinding: Binding<String?> {
    Binding(
      get: { speech.preferredVoiceIdentifier },
      set: { newValue in
        speech.setPreferredVoice(newValue)
        previewVoice()
      }
    )
  }

  private var voiceSection: some View {
    let isPreviewing = speech.isSpeaking && (speech.activeToken?.hasPrefix("settings:voice:") ?? false)

    return SettingsSectionCard(
      NSLocalizedString("Voice & Pronunciation", comment: "")
    ) {
      SettingsStatusPill(
        text: speech.isSpeaking ? NSLocalizedString("Speaking", comment: "") : currentVoiceDisplayName,
        tone: speech.isSpeaking ? .accent : .neutral,
        systemImage: speech.isSpeaking ? "speaker.wave.2.fill" : "speaker.wave.2"
      )
    } content: {
      SettingsRow(
        title: NSLocalizedString("Default Accent", comment: ""),
        subtitle: NSLocalizedString(
          "Used for word and sentence playback when no specific voice is chosen.",
          comment: ""
        )
      ) {
        HStack(spacing: 8) {
          Picker("Default Accent", selection: Binding(
            get: { speech.preferredAccent },
            set: { newAccent in
              speech.setPreferredAccent(newAccent)
              previewVoice()
            }
          )) {
            ForEach(SpeechAccent.allCases) { accent in
              Text(accent.displayName).tag(accent)
            }
          }
          .labelsHidden()
          .pickerStyle(.segmented)
          .frame(width: 210)

          Button {
            openSpokenContentSettings()
          } label: {
            Image(systemName: "slider.horizontal.3")
              .font(LearningFont.pt11p5Medium)
              .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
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
          .help(NSLocalizedString("Open System Spoken Content Settings", comment: ""))
          .accessibilityLabel(NSLocalizedString("Open System Spoken Content Settings", comment: ""))
        }
      }

      SettingsRowDivider()

      SettingsRow(
        title: NSLocalizedString("System Voice", comment: ""),
        subtitle: NSLocalizedString(
          "Choose an English voice installed on this Mac. Additional voices can be downloaded in System Settings → Accessibility → Spoken Content.",
          comment: ""
        )
      ) {
        Picker("System Voice", selection: preferredVoiceBinding) {
          Text(defaultVoiceOptionTitle).tag(nil as String?)
          ForEach(voiceOptionsForPicker) { voice in
            Text(voicePickerTitle(voice)).tag(Optional(voice.identifier))
          }
        }
        .labelsHidden()
        .pickerStyle(.menu)
        .frame(width: 230, alignment: .trailing)
      }

      SettingsRowDivider()

      HStack(spacing: 10) {
        Button {
          withAnimation(LearningMotion.resolve(LearningMotion.press, reduceMotion: reduceMotion)) {
            togglePreviewVoice()
          }
        } label: {
          Label(
            isPreviewing
              ? NSLocalizedString("Stop Speaking", comment: "")
              : NSLocalizedString("Preview Pronunciation", comment: ""),
            systemImage: isPreviewing ? "stop.fill" : "speaker.wave.2.fill"
          )
          .fixedSize()
        }
        .buttonStyle(
          LearningGlassPillButtonStyle(
            tint: isPreviewing ? LearningTheme.sectionAccent(for: visualStyle) : nil
          )
        )

        Text(verbatim: "“\(previewSampleSentence)”")
          .font(LearningFont.pt12p5Medium)
          .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
          .lineLimit(1)
          .truncationMode(.tail)

        Spacer(minLength: 0)
      }
      .padding(.vertical, 6)
    }
  }

  private var defaultVoiceOptionTitle: String {
    String(
      format: NSLocalizedString("System Default (%@)", comment: ""),
      SpeechSynthesizerService.defaultVoiceName(for: speech.preferredAccent)
    )
  }

  private var currentVoiceDisplayName: String {
    if let identifier = speech.preferredVoiceIdentifier,
       let voice = availableVoices.first(where: { $0.identifier == identifier }) {
      return voice.name
    }
    return SpeechSynthesizerService.defaultVoiceName(for: speech.preferredAccent)
  }

  private var previewSampleSentence: String {
    "Hello, welcome to Recall in Context."
  }

  /// 当前口音下可选的系统英文语音（不含拟声/特殊效果语音），并确保系统默认语音始终在列。
  private var voiceOptionsForPicker: [SpeechVoiceOption] {
    var options = availableVoices.filter {
      $0.language.hasPrefix(speech.preferredAccent.languageCode)
    }
    if let defaultIdentifier = SpeechSynthesizerService.defaultVoiceIdentifier(for: speech.preferredAccent),
       !options.contains(where: { $0.identifier == defaultIdentifier }) {
      let defaultName = SpeechSynthesizerService.defaultVoiceName(for: speech.preferredAccent)
      options.insert(
        SpeechVoiceOption(
          identifier: defaultIdentifier,
          name: defaultName,
          language: speech.preferredAccent.languageCode,
          quality: 1
        ),
        at: 1
      )
    }
    return options
  }

  private func voicePickerTitle(_ voice: SpeechVoiceOption) -> String {
    let qualityTag: String
    switch voice.quality {
    case 3: qualityTag = NSLocalizedString("Premium", comment: "")
    case 2: qualityTag = NSLocalizedString("Enhanced", comment: "")
    default: qualityTag = NSLocalizedString("Standard", comment: "")
    }
    return "\(voice.name) · \(qualityTag)"
  }

  private func previewVoice() {
    previewCounter &+= 1
    let token = "settings:voice:\(previewCounter)"
    speech.toggleSpeak(
      previewSampleSentence,
      accent: speech.preferredAccent,
      rate: SpeechSynthesizerService.normalRate,
      token: token
    )
  }

  private func openSpokenContentSettings() {
    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.universalaccess?SpokenContent") {
      NSWorkspace.shared.open(url)
    }
  }

  private func togglePreviewVoice() {
    if speech.isSpeaking && (speech.activeToken?.hasPrefix("settings:voice:") ?? false) {
      speech.stop()
    } else {
      previewVoice()
    }
  }

  // MARK: - B. 学习计时

  private var todayStudySeconds: Int {
    let calendar = Calendar.current
    let todayStart = calendar.startOfDay(for: .now)
    let savedSeconds = studyTracker.sessions
      .filter { calendar.isDate($0.date, inSameDayAs: todayStart) }
      .reduce(0) { $0 + max(0, $1.durationSeconds) }
    let unsaved = studyTracker.liveUnsavedSeconds(since: todayStart)
    return savedSeconds + unsaved
  }

  private var studyTimerSection: some View {
    let totalSeconds = todayStudySeconds
    let goalSeconds = max(60, dailyStudyMinutesGoal * 60)
    let progress = min(1.0, Double(totalSeconds) / Double(goalSeconds))
    let percentage = Int(round(progress * 100))

    return SettingsSectionCard(
      NSLocalizedString("Study Timer", comment: "")
    ) {
      SettingsStatusPill(
        text: studyTracker.autoStatusLabel,
        tone: studyTracker.isAutoTrackingActive ? .positive : (studyTracker.isAutoPausedForIdle ? .warning : .neutral)
      )
    } content: {
      SettingsToggleRow(
        title: NSLocalizedString("Track Study Time", comment: ""),
        isOn: $autoTrackInAppStudyTime
      )

      SettingsRowDivider()

      SettingsRow(
        title: NSLocalizedString("Auto-Pause After Inactivity", comment: ""),
        indentLevel: 1
      ) {
        Picker("Auto-Pause After Inactivity", selection: $autoStudyIdleThresholdSeconds) {
          Text("60 sec").tag(60)
          Text("90 sec").tag(90)
          Text("120 sec").tag(120)
          Text("180 sec").tag(180)
        }
        .labelsHidden()
        .frame(width: 140)
        .disabled(!autoTrackInAppStudyTime)
      }
      .opacity(autoTrackInAppStudyTime ? 1.0 : 0.58)

      SettingsRowDivider()

      VStack(alignment: .leading, spacing: 8) {
        HStack(alignment: .firstTextBaseline) {
          VStack(alignment: .leading, spacing: 2) {
            Text("Study Time Today")
              .font(LearningFont.pt13Medium)
            Text(String(format: "Goal: %@ min", String(describing: dailyStudyMinutesGoal)))
              .font(.caption2)
              .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
          }

          Spacer()

          Text(formatStudyDuration(seconds: totalSeconds))
            .font(LearningFont.pt15Bold.monospacedDigit())
            .foregroundStyle(LearningTheme.primaryText(for: visualStyle))

          SubtleTagPill(
            "\(percentage)%",
            tint: progress >= 1.0 ? LearningTheme.pomodoroGreen : LearningTheme.primaryAccent(for: visualStyle)
          )
        }

        HairlineProgressBar(
          progress: progress,
          tint: progress >= 1.0 ? LearningTheme.pomodoroGreen : LearningTheme.primaryAccent(for: visualStyle),
          height: 5
        )
      }
      .padding(.vertical, 8)
    }
  }

  private func formatStudyDuration(seconds: Int) -> String {
    let clamped = max(0, seconds)
    let hours = clamped / 3600
    let minutes = (clamped % 3600) / 60
    let secs = clamped % 60
    if hours > 0 {
      return String(format: "%@ hr %@ min", String(describing: hours), String(describing: minutes))
    } else if minutes > 0 {
      return String(format: "%@ min %@ sec", String(describing: minutes), String(describing: secs))
    } else {
      return String(format: "%@ sec", String(describing: secs))
    }
  }

  // MARK: - C. 本地数据与备份

  private var latestBackupDateText: String {
    let latest = [lastBackupDate, availableBackups.first?.createdAt]
      .compactMap { $0 }
      .max()
    guard let latest else { return NSLocalizedString("No backup created yet", comment: "") }
    return Self.backupDateFormatter.string(from: latest)
  }

  private var localDataAndBackupSection: some View {
    SettingsSectionCard(
      NSLocalizedString("Local Data & Backups", comment: "")
    ) {
      SettingsRow(
        title: NSLocalizedString("Data Storage Location", comment: ""),
        subtitle: Storage.shared.dataDirectoryURL.path
      ) {
        Button("Show in Finder") {
          NSWorkspace.shared.open(Storage.shared.dataDirectoryURL)
        }
        .buttonStyle(LearningGlassPillButtonStyle())
      }

      SettingsRowDivider()

      SettingsRow(title: NSLocalizedString("Local Database Size", comment: "")) {
        Text(Storage.shared.size)
          .font(LearningFont.pt13Semibold.monospacedDigit())
          .foregroundStyle(LearningTheme.primaryText(for: visualStyle))
      }

      SettingsRowDivider()

      SettingsRow(title: NSLocalizedString("Last Backup", comment: ""), subtitle: String(format: "%@ backups", String(describing: availableBackups.count))) {
        Text(latestBackupDateText)
          .font(.caption.monospacedDigit())
          .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
      }

      SettingsRowDivider()

      // 备份与查看操作行
      HStack(spacing: 10) {
        Button {
          performManualBackup()
        } label: {
          if isCreatingBackup {
            HStack(spacing: 6) {
              ProgressView().controlSize(.small)
              Text("Backing up…")
            }
          } else {
            Label("Back Up Now", systemImage: "externaldrive.badge.plus")
          }
        }
        .buttonStyle(LearningPrimaryCTAButtonStyle(cornerRadius: 8))
        .disabled(isCreatingBackup)

        Button {
          refreshBackups()
          isBackupListExpanded.toggle()
        } label: {
          Label(
            isBackupListExpanded ? NSLocalizedString("Hide Backup List", comment: "") : String(format: "View Backups (%@)", String(describing: availableBackups.count)),
            systemImage: "clock.arrow.circlepath"
          )
        }
        .buttonStyle(LearningGlassPillButtonStyle())

        Spacer()
      }
      .padding(.vertical, 8)

      if let pendingRestoreName {
        HStack(spacing: 8) {
          Label(String(format: "Restore scheduled for next launch: %@", String(describing: pendingRestoreName)), systemImage: "arrow.uturn.backward.circle.fill")
            .font(.caption)
            .foregroundStyle(LearningTheme.warningOrange)
          Spacer()
          Button("Cancel Schedule") {
            Storage.shared.cancelScheduledRestore()
            self.pendingRestoreName = nil
            backupStatus = (true, NSLocalizedString("Scheduled backup restore cancelled.", comment: ""))
          }
          .buttonStyle(.link)
          .font(.caption)
        }
        .padding(.bottom, 6)
      }

      if let backupStatus {
        Label(
          backupStatus.message,
          systemImage: backupStatus.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
        )
        .font(.caption)
        .foregroundStyle(backupStatus.ok ? LearningTheme.pomodoroGreen : LearningTheme.coral)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.bottom, 8)
      }

      if isBackupListExpanded {
        VStack(alignment: .leading, spacing: 6) {
          if availableBackups.isEmpty {
            Text("No backups yet.")
              .font(.caption)
              .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
              .padding(.vertical, 6)
          } else {
            ForEach(availableBackups) { backup in
              backupRow(backup)
            }
          }
        }
        .padding(.bottom, 8)
      }

      SettingsRowDivider()

      // 导出词库与学习记录
      SettingsRow(
        title: NSLocalizedString("Export Lexicon & Learning History", comment: "")
      ) {
        HStack(spacing: 8) {
          Picker("Export Format", selection: $exportFormat) {
            ForEach(LearningExportFormat.allCases) { format in
              Text(format.displayName).tag(format)
            }
          }
          .labelsHidden()
          .pickerStyle(.menu)
          .frame(width: 230, alignment: .trailing)

          Button("Export…") {
            performExport()
          }
          .buttonStyle(LearningGlassPillButtonStyle())
        }
      }

      if let exportStatus {
        HStack(spacing: 8) {
          Label(
            exportStatus.message,
            systemImage: exportStatus.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
          )
          .font(.caption)
          .foregroundStyle(exportStatus.ok ? LearningTheme.pomodoroGreen : LearningTheme.coral)

          Spacer()

          if let url = exportStatus.exportedURL {
            Button("Reveal in Finder") {
              NSWorkspace.shared.activateFileViewerSelecting([url])
            }
            .buttonStyle(.link)
            .font(.caption)
          }
        }
        .padding(.bottom, 6)
      }
    }
  }

  private func backupRow(_ backup: DatabaseBackupInfo) -> some View {
    let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
    let kindTint: Color = {
      switch backup.kind {
      case .manual: return LearningTheme.primaryAccent(for: visualStyle)
      case .preRestore: return LearningTheme.softBlue
      case .corrupted: return LearningTheme.warningOrange
      }
    }()

    return HStack(spacing: 10) {
      VStack(alignment: .leading, spacing: 2) {
        HStack(spacing: 6) {
          SubtleTagPill(backup.kind.displayName, tint: kindTint)
          Text(Self.backupDateFormatter.string(from: backup.createdAt))
            .font(.caption.monospacedDigit())
            .foregroundStyle(LearningTheme.primaryText(for: visualStyle))
          Text("· \(backup.formattedSize)")
            .font(.caption2.monospacedDigit())
            .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
        }
        Text(backup.fileName)
          .font(.system(.caption2, design: .monospaced))
          .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
          .lineLimit(1)
          .truncationMode(.middle)
      }

      Spacer(minLength: 8)

      Button("Reveal") {
        NSWorkspace.shared.activateFileViewerSelecting([backup.url])
      }
      .buttonStyle(LearningGlassPillButtonStyle())

      Button("Restore from Backup") {
        restoreTargetBackup = backup
        showRestoreConfirmAlert = true
      }
      .buttonStyle(LearningGlassPillButtonStyle(tint: LearningTheme.warningOrange))
    }
    .padding(9)
    .background(LearningTheme.nestedSurfaceFill(for: visualStyle), in: shape)
    .overlay(
      shape.strokeBorder(LearningTheme.nestedSurfaceBorder(for: visualStyle), lineWidth: 0.75)
    )
  }

  // MARK: - Actions

  private func refreshBackups() {
    availableBackups = Storage.shared.listCorruptedBackups()
    pendingRestoreName = Storage.shared.pendingRestoreBackupName
  }

  private func performManualBackup() {
    isCreatingBackup = true
    backupStatus = nil
    do {
      let info = try Storage.shared.createManualBackup()
      refreshBackups()
      isBackupListExpanded = true
      backupStatus = (true, String(format: "Backup succeeded: %@ (%@), verified with SQLite integrity check.", String(describing: info.fileName), String(describing: info.formattedSize)))
    } catch {
      backupStatus = (false, String(format: "Backup failed: %@", String(describing: error.localizedDescription)))
    }
    isCreatingBackup = false
  }

  private func confirmRestore() {
    guard let target = restoreTargetBackup else { return }
    do {
      try Storage.shared.scheduleRestoreFromBackup(target.url)
      pendingRestoreName = Storage.shared.pendingRestoreBackupName
      backupStatus = (true, String(format: "Restore of “%@” is scheduled and takes effect after restarting the app (a snapshot of current data is created before replacement).", String(describing: target.fileName)))
    } catch {
      backupStatus = (false, String(format: "Failed to schedule restore: %@", String(describing: error.localizedDescription)))
    }
    restoreTargetBackup = nil
  }

  private func performExport() {
    let panel = NSSavePanel()
    panel.canCreateDirectories = true
    panel.title = NSLocalizedString("Export Lexicon & Learning History", comment: "")
    let dateStamp = Self.backupDateFormatter.string(from: .now)
      .replacingOccurrences(of: ":", with: "-")
      .replacingOccurrences(of: " ", with: "_")
    panel.nameFieldStringValue = "RiC-Export-\(dateStamp).\(exportFormat.fileExtension)"
    switch exportFormat {
    case .json:
      panel.allowedContentTypes = [.json]
    case .csv:
      panel.allowedContentTypes = [.commaSeparatedText]
    case .ankiTSV:
      panel.allowedContentTypes = [UTType("public.tab-separated-text-file") ?? .plainText]
    case .markdown:
      panel.allowedContentTypes = [UTType("net.daringfireball.markdown") ?? .plainText]
    }

    guard panel.runModal() == .OK, let destinationURL = panel.url else { return }

    do {
      let vocabs = repository.vocabularyRepository.fetchAllVocabularies()
      let count = try Storage.shared.exportLearningData(
        vocabularies: vocabs,
        sessions: studyTracker.sessions,
        to: destinationURL,
        format: exportFormat
      )
      exportStatus = (true, String(format: "Exported %@ lexicon entries and study records.", String(describing: count)), destinationURL)
    } catch {
      exportStatus = (false, String(format: "Export failed: %@", String(describing: error.localizedDescription)), nil)
    }
  }
}
