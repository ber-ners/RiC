import AppKit
import Defaults
import KeyboardShortcuts
import LaunchAtLogin
import SwiftUI

/// 设置页面 1：通用（外观与界面、全局快捷键、系统集成、通知与反馈）。
struct GeneralSettingsPage: View {
  @Environment(\.learningVisualStyle) private var currentStyle
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  @Default(.learningVisualStyle) private var visualStyle
  @Default(.learningBackgroundOpacity) private var backgroundOpacity
  @Default(.learningBackgroundTintHex) private var backgroundTintHex
  @Default(.learningGlassMaterial) private var glassMaterial
  @Default(.learningBackgroundCustomTintEnabled) private var customTintEnabled
  @Default(.learningAccentHex) private var accentHex
  @Default(.learningCustomAccentEnabled) private var customAccentEnabled
  @Default(.silentNotificationsEnabled) private var silentNotificationsEnabled
  @Default(.captureSoundEnabled) private var captureSoundEnabled

  @State private var isAccessibilityTrusted = Accessibility.isTrusted
  @State private var permissionCheckFeedback: String? = nil
  @State private var shortcutConflictMessage: String? = nil

  var body: some View {
    SettingsPageScrollContainer {
      appearanceSection
      shortcutsSection
      systemIntegrationSection
      notificationsSection
      updateSection
    }
    .onAppear {
      isAccessibilityTrusted = Accessibility.isTrusted
      refreshShortcutConflict()
    }
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
      isAccessibilityTrusted = Accessibility.isTrusted
    }
  }

  // MARK: - A. 外观与界面

  private var appearanceSection: some View {
    SettingsSectionCard(
      NSLocalizedString("Appearance & Interface", comment: "")
    ) {
      VStack(alignment: .leading, spacing: 10) {
        Text("Appearance Theme")
          .font(LearningFont.pt13Medium)
          .foregroundStyle(LearningTheme.primaryText(for: visualStyle))

        HStack(spacing: 10) {
          ForEach(LearningVisualStyle.allCases) { style in
            themeCard(for: style)
          }
        }

        SettingsRowDivider()
          .padding(.vertical, 2)

        backgroundPersonalizationSection
      }
      .padding(.vertical, 8)
    }
  }

  // MARK: - A.1 背景个性化（Margin 风格）

  private var backgroundPersonalizationSection: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(alignment: .firstTextBaseline, spacing: 8) {
        Text(NSLocalizedString("Background Personalization", comment: ""))
          .font(LearningFont.pt13Medium)
          .foregroundStyle(LearningTheme.primaryText(for: visualStyle))

        Spacer(minLength: 8)

        Button(NSLocalizedString("Reset", comment: "")) {
          resetBackgroundAppearance()
        }
        .buttonStyle(.link)
        .font(.caption)
        .help(NSLocalizedString("Restore default background transparency, color, and material.", comment: ""))
      }

      if visualStyle != .auroraPinkGlass {
        enableGlassNotice
      }

      backgroundOpacityControl

      HStack(alignment: .center, spacing: 12) {
        Text(NSLocalizedString("Glass Material", comment: ""))
          .font(LearningFont.pt12p5Medium)
          .foregroundStyle(LearningTheme.primaryText(for: visualStyle))

        Spacer(minLength: 8)

        LearningSegmentedControl(
          options: LearningGlassMaterial.allCases,
          selection: glassMaterialSelectionBinding,
          title: glassMaterialTitle
        )
      }

      backgroundTintControl

      SettingsRowDivider()
        .padding(.vertical, 2)

      accentPersonalizationSection
    }
    .padding(.top, 2)
    .padding(.bottom, 2)
  }

  // MARK: - A.2 主题强调色（Margin 语义色板）

  private var accentPersonalizationSection: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(alignment: .center, spacing: 12) {
        VStack(alignment: .leading, spacing: 2.5) {
          Text(NSLocalizedString("Theme Accent", comment: ""))
            .font(LearningFont.pt13Medium)
            .foregroundStyle(LearningTheme.primaryText(for: visualStyle))
          Text(NSLocalizedString("Automatically matches a high-contrast variant for dark and light themes.", comment: ""))
            .font(.caption)
            .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
            .fixedSize(horizontal: false, vertical: true)
        }

        Spacer(minLength: 8)

        ColorPicker(
          "",
          selection: accentColorBinding,
          supportsOpacity: false
        )
        .labelsHidden()
        .help(NSLocalizedString("Custom Accent Color", comment: ""))
        .accessibilityLabel(Text(NSLocalizedString("Custom Accent Color", comment: "")))
      }

      LazyVGrid(
        columns: Array(repeating: GridItem(.fixed(28), spacing: 10), count: 9),
        alignment: .leading,
        spacing: 10
      ) {
        ForEach(LearningTheme.accentPresetSwatches, id: \.id) { swatch in
          accentPresetSwatchButton(for: swatch)
        }
      }
    }
  }

  private func accentPresetSwatchButton(for swatch: LearningTheme.AccentPresetSwatch) -> some View {
    let resolvedHex = currentStyle.isDarkCanvas ? swatch.darkHex : swatch.lightHex
    let isSelected = customAccentEnabled
      && LearningTheme.resolvedAccentHex(
        requestedHex: accentHex,
        isDarkCanvas: currentStyle.isDarkCanvas
      ).caseInsensitiveCompare(resolvedHex) == .orderedSame
    let accent = LearningTheme.primaryAccent(for: currentStyle)
    let label = NSLocalizedString(swatch.nameKey, comment: "")

    return Button {
      withAnimation(LearningMotion.resolve(LearningMotion.selection, reduceMotion: reduceMotion)) {
        accentHex = swatch.darkHex
        customAccentEnabled = true
      }
    } label: {
      ZStack {
        Circle()
          .fill(LearningTheme.color(fromHex: resolvedHex))
          .frame(width: 22, height: 22)
          .overlay(
            Circle().strokeBorder(Color.white.opacity(0.22), lineWidth: 0.5)
          )
          .overlay {
            if isSelected {
              Image(systemName: "checkmark")
                .font(LearningFont.pt10Bold)
                .foregroundStyle(accentContrastForeground(forHex: resolvedHex))
            }
          }
          .padding(3)
          .background {
            if isSelected {
              Circle().fill(LearningTheme.accentBadgeFill(for: currentStyle))
            }
          }
          .overlay(
            Circle().strokeBorder(
              isSelected ? accent : LearningTheme.hairline(for: currentStyle, elevated: true),
              lineWidth: isSelected ? 2 : 0.75
            )
          )
      }
      .contentShape(Circle())
    }
    .buttonStyle(.plain)
    .help(label)
    .accessibilityLabel(label)
    .accessibilityAddTraits(isSelected ? .isSelected : [])
  }

  /// 色板上勾选符号的对比前景色：亮色底用深墨，暗色底用白。
  private func accentContrastForeground(forHex hex: String) -> Color {
    LearningTheme.relativeLuminance(ofHex: hex) > 0.56
      ? Color(red: 24.0 / 255, green: 26.0 / 255, blue: 28.0 / 255)
      : Color.white
  }

  private var accentColorBinding: Binding<Color> {
    Binding(
      get: {
        let resolved = LearningTheme.resolvedAccentHex(
          requestedHex: accentHex,
          isDarkCanvas: currentStyle.isDarkCanvas
        )
        return LearningTheme.color(fromHex: resolved)
      },
      set: { newColor in
        accentHex = LearningTheme.hexString(from: newColor)
        customAccentEnabled = true
      }
    )
  }

  private var enableGlassNotice: some View {
    let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
    return HStack(alignment: .center, spacing: 8) {
      Image(systemName: "sparkles")
        .font(LearningFont.pt11Semibold)
        .foregroundStyle(LearningTheme.primaryAccent(for: currentStyle))

      Text(NSLocalizedString("Background effects are visible in Frosted Glass. Adjusting them will switch to that theme automatically.", comment: ""))
        .font(.caption)
        .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
        .fixedSize(horizontal: false, vertical: true)

      Spacer(minLength: 8)

      Button(NSLocalizedString("Enable Transparency", comment: "")) {
        activateGlassIfNeeded()
      }
      .buttonStyle(LearningGlassPillButtonStyle())
    }
    .padding(.horizontal, 10)
    .padding(.vertical, 7)
    .background(shape.fill(LearningTheme.nestedSurfaceFill(for: currentStyle)))
    .overlay(
      shape.strokeBorder(
        LearningTheme.nestedSurfaceBorder(for: currentStyle),
        lineWidth: 0.75
      )
    )
  }

  private var backgroundOpacityControl: some View {
    let percentage = Int((backgroundOpacity * 100).rounded())
    return VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 8) {
        Text(NSLocalizedString("Background Opacity", comment: ""))
          .font(LearningFont.pt12p5Medium)
          .foregroundStyle(LearningTheme.primaryText(for: visualStyle))

        Spacer(minLength: 8)

        Text("\(percentage)%")
          .font(LearningFont.pt12Semibold.monospacedDigit())
          .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
      }

      Slider(
        value: $backgroundOpacity,
        in: 0.08...0.92,
        onEditingChanged: { isEditing in
          if isEditing {
            activateGlassIfNeeded()
          }
        }
      )
      .controlSize(.small)
      .accessibilityLabel(Text(NSLocalizedString("Background Opacity", comment: "")))
      .accessibilityValue(Text("\(percentage)%"))
    }
  }

  private var backgroundTintControl: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(alignment: .center, spacing: 12) {
        Text(NSLocalizedString("Background Color", comment: ""))
          .font(LearningFont.pt12p5Medium)
          .foregroundStyle(LearningTheme.primaryText(for: visualStyle))

        Spacer(minLength: 8)

        ColorPicker(
          "",
          selection: backgroundTintColorBinding,
          supportsOpacity: false
        )
        .labelsHidden()
        .help(NSLocalizedString("Custom Color", comment: ""))
        .accessibilityLabel(Text(NSLocalizedString("Custom Color", comment: "")))
      }

      LazyVGrid(
        columns: Array(repeating: GridItem(.fixed(28), spacing: 10), count: 8),
        alignment: .leading,
        spacing: 10
      ) {
        ForEach(LearningTheme.backgroundPresetSwatches, id: \.id) { swatch in
          backgroundPresetSwatchButton(for: swatch)
        }
      }
    }
  }

  private func backgroundPresetSwatchButton(for swatch: LearningTheme.BackgroundPresetSwatch) -> some View {
    let isSelected = customTintEnabled
      && backgroundTintHex.caseInsensitiveCompare(swatch.hex) == .orderedSame
    let accent = LearningTheme.primaryAccent(for: currentStyle)
    let label = NSLocalizedString(swatch.nameKey, comment: "")

    return Button {
      withAnimation(LearningMotion.resolve(LearningMotion.selection, reduceMotion: reduceMotion)) {
        backgroundTintHex = swatch.hex
        customTintEnabled = true
        activateGlassIfNeeded()
      }
    } label: {
      Circle()
        .fill(LearningTheme.color(fromHex: swatch.hex))
        .frame(width: 20, height: 20)
        .overlay(
          Circle()
            .strokeBorder(Color.white.opacity(0.22), lineWidth: 0.5)
        )
        .padding(3)
        .background {
          if isSelected {
            Circle().fill(LearningTheme.accentBadgeFill(for: currentStyle))
          }
        }
        .overlay(
          Circle()
            .strokeBorder(
              isSelected ? accent : LearningTheme.hairline(for: currentStyle, elevated: true),
              lineWidth: isSelected ? 2 : 0.75
            )
        )
        .contentShape(Circle())
    }
    .buttonStyle(.plain)
    .help(label)
    .accessibilityLabel(label)
    .accessibilityAddTraits(isSelected ? .isSelected : [])
  }

  private var glassMaterialSelectionBinding: Binding<LearningGlassMaterial> {
    Binding(
      get: { glassMaterial },
      set: { newMaterial in
        withAnimation(LearningMotion.resolve(LearningMotion.selection, reduceMotion: reduceMotion)) {
          glassMaterial = newMaterial
          activateGlassIfNeeded()
        }
      }
    )
  }

  private func glassMaterialTitle(_ material: LearningGlassMaterial) -> String {
    switch material {
    case .subtle:
      return NSLocalizedString("Subtle", comment: "")
    case .frosted:
      return NSLocalizedString("Frosted", comment: "")
    case .clear:
      return NSLocalizedString("Clear", comment: "")
    }
  }

  private var backgroundTintColorBinding: Binding<Color> {
    Binding(
      get: { LearningTheme.color(fromHex: backgroundTintHex) },
      set: { newColor in
        backgroundTintHex = LearningTheme.hexString(from: newColor)
        customTintEnabled = true
        activateGlassIfNeeded()
      }
    )
  }

  private func activateGlassIfNeeded() {
    guard visualStyle != .auroraPinkGlass else { return }
    withAnimation(LearningMotion.resolve(LearningMotion.selection, reduceMotion: reduceMotion)) {
      visualStyle = .auroraPinkGlass
    }
  }

  private func resetBackgroundAppearance() {
    withAnimation(LearningMotion.resolve(LearningMotion.selection, reduceMotion: reduceMotion)) {
      backgroundOpacity = LearningTheme.defaultBackgroundOpacity
      backgroundTintHex = LearningTheme.defaultBackgroundTintHex
      customTintEnabled = false
      glassMaterial = Defaults.Keys.learningGlassMaterial.defaultValue
      accentHex = LearningTheme.defaultAccentHex
      customAccentEnabled = false
    }
  }

  private func themeCard(for style: LearningVisualStyle) -> some View {
    let isSelected = visualStyle == style
    let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
    let accent = LearningTheme.primaryAccent(for: style)

    return Button {
      withAnimation(LearningMotion.resolve(LearningMotion.selection, reduceMotion: reduceMotion)) {
        visualStyle = style
      }
    } label: {
      themeSwatch(for: style)
        .frame(height: 46)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
          RoundedRectangle(cornerRadius: 8, style: .continuous)
            .strokeBorder(LearningTheme.hairline(for: style, elevated: isSelected), lineWidth: 0.75)
        )
        .overlay(alignment: .topTrailing) {
          if isSelected {
            Image(systemName: "checkmark.circle.fill")
              .font(LearningFont.pt13)
              .foregroundStyle(accent)
              .shadow(radius: 1)
              .padding(5)
          }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
          shape.fill(
            isSelected
              ? LearningTheme.accentBadgeFill(for: currentStyle)
              : LearningTheme.nestedSurfaceFill(for: currentStyle)
          )
        )
        .overlay(
          shape.strokeBorder(
            isSelected
              ? accent.opacity(0.65)
              : LearningTheme.nestedSurfaceBorder(for: currentStyle),
            lineWidth: isSelected ? 1.25 : 0.75
          )
        )
        .contentShape(shape)
    }
    .buttonStyle(.plain)
    .help(style.displayName)
    .accessibilityLabel(style.displayName)
  }

  @ViewBuilder
  private func themeSwatch(for style: LearningVisualStyle) -> some View {
    switch style {
    case .darkPink:
      HStack(spacing: 0) {
        Color(red: 48.0 / 255, green: 52.0 / 255, blue: 55.0 / 255).frame(width: 26)
        ZStack(alignment: .bottomTrailing) {
          Color(red: 36.0 / 255, green: 38.0 / 255, blue: 40.0 / 255)
          Circle()
            .fill(LearningTheme.darkAccent.opacity(0.9))
            .frame(width: 10, height: 10)
            .padding(6)
        }
      }
    case .auroraPinkGlass:
      ZStack(alignment: .bottomTrailing) {
        LinearGradient(
          colors: [
            Color(red: 0.14, green: 0.15, blue: 0.17),
            Color(red: 0.19, green: 0.21, blue: 0.23),
            Color(red: 0.12, green: 0.13, blue: 0.15)
          ],
          startPoint: .topLeading,
          endPoint: .bottomTrailing
        )
        RoundedRectangle(cornerRadius: 4, style: .continuous)
          .fill(Color.white.opacity(0.14))
          .overlay(
            RoundedRectangle(cornerRadius: 4, style: .continuous)
              .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.5)
          )
          .frame(width: 34, height: 14)
          .padding(6)
      }
    case .integratedReading:
      HStack(spacing: 0) {
        Color(red: 244.0 / 255, green: 246.0 / 255, blue: 248.0 / 255).frame(width: 26)
        ZStack(alignment: .bottomTrailing) {
          Color(red: 252.0 / 255, green: 252.0 / 255, blue: 253.0 / 255)
          Circle()
            .fill(LearningTheme.deepJade.opacity(0.9))
            .frame(width: 10, height: 10)
            .padding(6)
        }
      }
    }
  }

  // MARK: - B. 全局快捷键

  private var shortcutsSection: some View {
    SettingsSectionCard(
      NSLocalizedString("Global Shortcut", comment: "")
    ) {
      SettingsRow(
        title: NSLocalizedString("Quiet Selection Capture", comment: "")
      ) {
        KeyboardShortcuts.Recorder(for: .captureSelection) { _ in
          refreshShortcutConflict()
        }
        .frame(minWidth: 164, alignment: .trailing)
      }

      SettingsRowDivider()

      SettingsRow(
        title: NSLocalizedString("Open Main Learning Window", comment: "")
      ) {
        KeyboardShortcuts.Recorder(for: .openLearningWindow) { _ in
          refreshShortcutConflict()
        }
        .frame(minWidth: 164, alignment: .trailing)
      }

      if let shortcutConflictMessage {
        LearningBanner(kind: .warning, message: shortcutConflictMessage)
          .padding(.top, 6)
          .padding(.bottom, 4)
      }
    }
  }

  private func refreshShortcutConflict() {
    let capture = KeyboardShortcuts.getShortcut(for: .captureSelection)
    let openWindow = KeyboardShortcuts.getShortcut(for: .openLearningWindow)
    if let capture, let openWindow, capture == openWindow {
      shortcutConflictMessage = NSLocalizedString("“Quiet Selection Capture” and “Open Main Learning Window” use the same shortcut. Change one of them to avoid a conflict.", comment: "")
    } else {
      shortcutConflictMessage = nil
    }
  }

  // MARK: - C. 系统集成

  private var systemIntegrationSection: some View {
    SettingsSectionCard(
      NSLocalizedString("System Integration", comment: "")
    ) {
      SettingsRow(
        title: NSLocalizedString("macOS Accessibility Permission", comment: "")
      ) {
        HStack(spacing: 8) {
          SettingsStatusPill(
            text: isAccessibilityTrusted ? NSLocalizedString("Authorized", comment: "") : NSLocalizedString("Not Authorized", comment: ""),
            tone: isAccessibilityTrusted ? .positive : .warning,
            systemImage: isAccessibilityTrusted ? "checkmark.shield.fill" : "exclamationmark.shield.fill"
          )

          Button("Check Permission") {
            let trusted = Accessibility.isTrusted
            isAccessibilityTrusted = trusted
            permissionCheckFeedback = trusted
              ? NSLocalizedString("Check passed: Accessibility permission is active.", comment: "")
              : NSLocalizedString("Permission still not detected. Enable it in System Settings and check again.", comment: "")
          }
          .buttonStyle(LearningGlassPillButtonStyle())

          if !isAccessibilityTrusted {
            Button("Open System Settings") {
              Accessibility.openSystemSettings()
            }
            .buttonStyle(LearningPrimaryCTAButtonStyle(cornerRadius: 8))
          }
        }
      }

      if let permissionCheckFeedback {
        Text(permissionCheckFeedback)
          .font(.caption)
          .foregroundStyle(isAccessibilityTrusted ? LearningTheme.pomodoroGreen : LearningTheme.warningOrange)
          .padding(.bottom, 6)
      }

      SettingsRowDivider()

      SettingsRow(
        title: NSLocalizedString("Launch at Login", comment: "")
      ) {
        LaunchAtLogin.Toggle("")
          .labelsHidden()
          .toggleStyle(.switch)
          .controlSize(.small)
      }
    }
  }

  // MARK: - D. 通知与反馈

  private var notificationsSection: some View {
    SettingsSectionCard(
      NSLocalizedString("Notifications & Feedback", comment: "")
    ) {
      SettingsToggleRow(
        title: NSLocalizedString("Capture Success Notifications", comment: ""),
        isOn: $silentNotificationsEnabled
      )

      SettingsRowDivider()

      SettingsToggleRow(
        title: NSLocalizedString("Capture Sound", comment: ""),
        isOn: $captureSoundEnabled,
        isDisabled: !silentNotificationsEnabled
      )
    }
  }

  // MARK: - E. 版本与更新

  private var updateSection: some View {
    SettingsSectionCard(NSLocalizedString("Version & Updates", comment: "")) {
      AppUpdateSettingsSection()
    }
  }
}
