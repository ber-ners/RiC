import AppKit
import Defaults
import KeyboardShortcuts
import LaunchAtLogin
import SwiftUI

/// 独立设置窗口中的分组范围：将通用设置拆成外观 / 快捷键 / 系统集成与通知 / 关于更新四个入口。
enum GeneralSettingsScope {
  case all
  case appearance
  case shortcuts
  case integrations
  case about
}

/// 设置页面 1：通用（外观与界面、全局快捷键、系统集成、通知与反馈）。
struct GeneralSettingsPage: View {
  var scope: GeneralSettingsScope = .all

  @Environment(\.learningVisualStyle) private var currentStyle
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  @Default(.learningVisualStyle) private var visualStyle
  @Default(.learningGlassUsesLightAppearance) private var glassUsesLightAppearance
  @Default(.learningWindowSurface) private var windowSurface
  @Default(.learningBackgroundBlur) private var backgroundBlur
  @Default(.learningBackgroundTintOpacity) private var backgroundTintOpacity
  @Default(.learningBackgroundTintHex) private var tintHex
  @Default(.learningBackgroundCustomTintEnabled) private var customTintEnabled
  @Default(.learningAccentHex) private var accentHex
  @Default(.learningCustomAccentEnabled) private var customAccentEnabled
  @Default(.sidebarBottomWidgets) private var sidebarBottomWidgets
  @Default(.silentNotificationsEnabled) private var silentNotificationsEnabled
  @Default(.captureSoundEnabled) private var captureSoundEnabled

  @State private var isAccessibilityTrusted = Accessibility.isTrusted
  @State private var permissionCheckFeedback: String? = nil
  @State private var shortcutConflictMessage: String? = nil

  var body: some View {
    SettingsPageScrollContainer {
      switch scope {
      case .all:
        appearanceSection
        shortcutsSection
        systemIntegrationSection
        cliSection
        notificationsSection
        updateSection
      case .appearance:
        appearanceSection
      case .shortcuts:
        shortcutsSection
      case .integrations:
        systemIntegrationSection
        cliSection
        notificationsSection
      case .about:
        updateSection
      }
    }
    .onAppear {
      isAccessibilityTrusted = Accessibility.isTrusted
      refreshShortcutConflict()
    }
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
      isAccessibilityTrusted = Accessibility.isTrusted
    }
  }

  // MARK: - A. 外观与界面（明暗 / 窗口背景 / 强调色）

  /// 当前外观明暗基调：玻璃取独立明暗偏好，纯色皮肤取对应浅/深皮肤。
  private var isLightTone: Bool {
    isGlassSurface ? glassUsesLightAppearance : visualStyle == .integratedReading
  }

  private var isGlassSurface: Bool {
    windowSurface == .glass
  }

  private var appearanceSection: some View {
    SettingsSectionCard(
      NSLocalizedString("Appearance & Interface", comment: ""),
      trailing: {
        Button(NSLocalizedString("Reset to Defaults", comment: "")) {
          resetAllAppearanceDefaults()
        }
        .buttonStyle(LearningGlassPillButtonStyle())
        .help(NSLocalizedString("Reset all appearance settings to their defaults.", comment: ""))
        .accessibilityLabel(NSLocalizedString("Reset to Defaults", comment: ""))
      }
    ) {
      VStack(alignment: .leading, spacing: 12) {
        appearancePreviewBar

        SettingsRowDivider()
          .padding(.vertical, 2)

        appearanceToneBlock

        SettingsRowDivider()
          .padding(.vertical, 2)

        windowBackgroundBlock

        SettingsRowDivider()
          .padding(.vertical, 2)

        accentPersonalizationSection

        SettingsRowDivider()
          .padding(.vertical, 2)

        sidebarBottomWidgetBlock
      }
      .padding(.vertical, 8)
    }
  }

  private var sidebarBottomWidgetBlock: some View {
    VStack(alignment: .leading, spacing: 6) {
      VStack(alignment: .leading, spacing: 2.5) {
        Text(NSLocalizedString("Sidebar Bottom Widget", comment: ""))
          .font(LearningFont.pt13Medium)
          .foregroundStyle(LearningTheme.primaryText(for: currentStyle))
        Text(
          NSLocalizedString(
            "Choose which cards appear at the bottom of the main window sidebar; changes apply immediately. The daily minute goal can be adjusted in Review Plan.",
            comment: ""
          )
        )
          .font(.caption)
          .foregroundStyle(LearningTheme.secondaryText(for: currentStyle))
          .fixedSize(horizontal: false, vertical: true)
      }
      LazyVGrid(
        columns: [GridItem(.adaptive(minimum: 170), spacing: 12, alignment: .leading)],
        alignment: .leading,
        spacing: 8
      ) {
        ForEach(SidebarBottomWidget.allCases) { widget in
          Toggle(isOn: sidebarBottomWidgetBinding(for: widget)) {
            Label(widget.displayName, systemImage: widget.systemImage)
              .font(LearningFont.pt12p5Medium)
              .foregroundStyle(LearningTheme.primaryText(for: currentStyle))
          }
          .toggleStyle(.checkbox)
          .accessibilityIdentifier("sidebar-bottom-widget-\(widget.rawValue)")
        }
      }
    }
    .padding(.vertical, 4)
  }

  /// 多选绑定：勾选/取消后按固定顺序规范化保存；侧栏卡片本身通过 `.animation(value:)` 按 `reduceMotion` 驱动重排。
  private func sidebarBottomWidgetBinding(for widget: SidebarBottomWidget) -> Binding<Bool> {
    Binding(
      get: { sidebarBottomWidgets.contains(widget) },
      set: { isOn in
        var next = sidebarBottomWidgets
        if isOn {
          if !next.contains(widget) { next.append(widget) }
        } else {
          next.removeAll { $0 == widget }
        }
        sidebarBottomWidgets = SidebarBottomWidget.normalized(next)
      }
    )
  }

  private func dimensionTitle(_ title: String) -> some View {
    Text(title)
      .font(LearningFont.pt13Medium)
      .foregroundStyle(LearningTheme.primaryText(for: currentStyle))
  }

  // MARK: - A.0 实时外观预览条

  private var appearancePreviewBar: some View {
    let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
    let accent = previewAccentColor
    let primaryText = isLightTone
      ? Color(red: 28.0 / 255, green: 30.0 / 255, blue: 34.0 / 255)
      : Color.white
    let previewWallpaper = LearningTheme.appearancePreviewWallpaper(isLight: isLightTone)
    let glassBase = LearningTheme.glassTintBaseColor(
      isDark: !isLightTone,
      tintHex: tintHex,
      customTintEnabled: customTintEnabled
    )
    let glassTint = glassBase.opacity(effectiveBackgroundTintOpacity)

    return HStack(spacing: 0) {
      ZStack(alignment: .leading) {
        if isGlassSurface {
          previewWallpaper
          glassTint
        } else {
          previewBaseColor(sidebar: true)
        }
        VStack(alignment: .leading, spacing: 5) {
          HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
              .fill(accent)
              .frame(width: 2.5, height: 9)
            Capsule()
              .fill(accent.opacity(isLightTone ? 0.18 : 0.22))
              .frame(width: 40, height: 9)
          }
          Capsule()
            .fill(primaryText.opacity(0.16))
            .frame(width: 34, height: 6)
          Capsule()
            .fill(primaryText.opacity(0.12))
            .frame(width: 40, height: 6)
          Spacer(minLength: 0)
          Capsule()
            .fill(accent.opacity(0.28))
            .frame(width: 28, height: 10)
        }
        .padding(10)
      }
      .frame(width: 78)
      .frame(maxHeight: .infinity)

      ZStack(alignment: .leading) {
        if isGlassSurface {
          previewWallpaper
          glassTint
        } else {
          previewBaseColor(sidebar: false)
        }
        VStack(alignment: .leading, spacing: 6) {
          HStack(spacing: 6) {
            Capsule()
              .fill(primaryText.opacity(0.28))
              .frame(width: 58, height: 7)
            Spacer(minLength: 0)
            Circle()
              .fill(accent)
              .frame(width: 11, height: 11)
          }
          RoundedRectangle(cornerRadius: 5, style: .continuous)
            .fill(primaryText.opacity(isLightTone ? 0.06 : 0.08))
            .frame(height: 22)
            .overlay(alignment: .leading) {
              HStack(spacing: 4) {
                Capsule()
                  .fill(accent.opacity(0.88))
                  .frame(width: 34, height: 8)
                Capsule()
                  .fill(primaryText.opacity(0.16))
                  .frame(width: 44, height: 6)
              }
              .padding(.horizontal, 8)
            }
        }
        .padding(10)
      }
      .frame(maxWidth: .infinity)
      .frame(maxHeight: .infinity)
    }
    .frame(height: 66)
    .clipShape(shape)
    .overlay(
      shape.strokeBorder(
        LearningTheme.nestedOverlay(for: currentStyle, alpha: 0.07),
        lineWidth: 0.5
      )
    )
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(NSLocalizedString("Appearance Preview", comment: ""))
    .accessibilityValue(previewAccessibilityValue)
    .animation(LearningMotion.resolve(LearningMotion.selection, reduceMotion: reduceMotion), value: isLightTone)
    .animation(LearningMotion.resolve(LearningMotion.selection, reduceMotion: reduceMotion), value: isGlassSurface)
    .animation(LearningMotion.resolve(LearningMotion.selection, reduceMotion: reduceMotion), value: effectiveBackgroundTintOpacity)
  }

  private var previewAccentColor: Color {
    let requested = customAccentEnabled ? accentHex : LearningTheme.defaultAccentHex
    let resolved = LearningTheme.resolvedAccentHex(
      requestedHex: requested,
      isDarkCanvas: !isLightTone
    )
    return LearningTheme.color(fromHex: resolved)
  }

  private var previewAccessibilityValue: String {
    let tone = isLightTone
      ? LearningAppearanceTone.light.displayName
      : LearningAppearanceTone.dark.displayName
    let surface = isGlassSurface
      ? LearningWindowSurface.glass.displayName
      : LearningWindowSurface.solid.displayName
    let depth = Int((effectiveBackgroundTintOpacity * 100).rounded())
    return isGlassSurface ? "\(tone) · \(surface) · \(depth)%" : "\(tone) · \(surface)"
  }

  /// 纯色模式的预览底色：侧栏与主画布同源，均使用 Margin 纯色画布色。
  private func previewBaseColor(sidebar: Bool) -> Color {
    _ = sidebar
    return isLightTone
      ? LearningTheme.solidCanvasBackground(isDark: false)
      : LearningTheme.solidCanvasBackground(isDark: true)
  }

  // MARK: - A.1 维度 1：明暗（Appearance Tone）

  private var appearanceToneBinding: Binding<LearningAppearanceTone> {
    Binding(
      get: { isLightTone ? .light : .dark },
      set: { newTone in
        applyTone(isLight: newTone == .light)
      }
    )
  }

  private var appearanceToneBlock: some View {
    HStack(alignment: .center, spacing: 12) {
      dimensionTitle(NSLocalizedString("Appearance Tone", comment: ""))

      Spacer(minLength: 8)

      LearningSegmentedControl(
        options: LearningAppearanceTone.allCases,
        selection: appearanceToneBinding,
        title: { $0.displayName },
        image: { $0.systemImage }
      )
    }
  }

  private func revealWindows(changes: () -> Void) {
    let keyWindow = NSApp.keyWindow ?? NSApp.mainWindow
    let extraWindows = [NSApp.mainWindow].compactMap { $0 }
    LearningCircularReveal.perform(
      in: keyWindow,
      fallbackIsLight: isLightTone,
      alsoAnimate: extraWindows,
      reduceMotion: reduceMotion,
      changes: changes
    )
  }

  private func applyTone(isLight: Bool) {
    // 仅在明暗基调实际变化时使用圆形扩散揭示，避免重复点击已选项闪烁。
    guard isLight != isLightTone else { return }
    revealWindows {
      glassUsesLightAppearance = isLight
      visualStyle = isLight ? .integratedReading : .darkPink
    }
  }

  // MARK: - A.2 维度 2：窗口背景（Margin 风格 Translucent / Solid + Blur / Opacity）

  private var windowSurfaceBinding: Binding<LearningWindowSurface> {
    Binding(
      get: { windowSurface },
      set: { newSurface in
        applySurface(newSurface)
      }
    )
  }

  private var windowBackgroundBlock: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(alignment: .center, spacing: 12) {
        dimensionTitle(NSLocalizedString("Window Background", comment: ""))

        Spacer(minLength: 8)

        LearningSegmentedControl(
          options: LearningWindowSurface.allCases,
          selection: windowSurfaceBinding,
          title: { $0.displayName },
          image: { $0.systemImage }
        )
      }

      backgroundBlurControl
      backgroundOpacityControl
    }
  }

  private func applySurface(_ surface: LearningWindowSurface) {
    guard surface != windowSurface else { return }
    let lightTone = isLightTone
    revealWindows {
      windowSurface = surface
      if surface == .glass {
        // 遗留玻璃皮肤归一化为对应的纯色皮肤，保留当前明暗基调。
        if visualStyle == .auroraPinkGlass {
          visualStyle = lightTone ? .integratedReading : .darkPink
        }
        glassUsesLightAppearance = lightTone
      } else {
        visualStyle = lightTone ? .integratedReading : .darkPink
      }
    }
  }

  private var backgroundBlurControl: some View {
    let percentage = Int((backgroundBlur * 100).rounded())
    return VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 8) {
        Text(NSLocalizedString("Background Blur", comment: ""))
          .font(LearningFont.pt12p5Medium)
          .foregroundStyle(isGlassSurface ? .primary : .secondary)

        Spacer(minLength: 8)

        Text("\(percentage)%")
          .font(LearningFont.pt12Semibold.monospacedDigit())
          .foregroundStyle(isGlassSurface ? .secondary : .tertiary)
      }

      Slider(value: $backgroundBlur, in: 0...1)
        .controlSize(.small)
        .disabled(!isGlassSurface)
        .opacity(isGlassSurface ? 1.0 : 0.55)
        .accessibilityLabel(Text(NSLocalizedString("Background Blur", comment: "")))
        .accessibilityValue(Text("\(percentage)%"))
    }
  }

  private var effectiveBackgroundTintOpacity: Double {
    // 显式读取当前值以保持 SwiftUI 依赖；回退判断由 LearningTheme 根据真实持久化状态完成。
    _ = backgroundTintOpacity
    return LearningTheme.effectiveBackgroundTintOpacity()
  }

  /// Margin 显示的是 0–100 百分比整数（默认 95），以百分比驱动滑块步进。
  private var marginBackgroundOpacityPercentage: Int {
    Int((effectiveBackgroundTintOpacity * 100).rounded())
  }

  private var backgroundOpacityControl: some View {
    let percentage = marginBackgroundOpacityPercentage
    return VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 8) {
        Text(NSLocalizedString("Background Opacity", comment: ""))
          .font(LearningFont.pt12p5Medium)
          .foregroundStyle(isGlassSurface ? .primary : .secondary)

        Spacer(minLength: 8)

        Text("\(percentage)%")
          .font(LearningFont.pt12Semibold.monospacedDigit())
          .foregroundStyle(isGlassSurface ? .secondary : .tertiary)
      }

      Slider(value: Binding(
        get: { Double(marginBackgroundOpacityPercentage) },
        set: { backgroundTintOpacity = LearningTheme.clampedBackgroundTintOpacity($0 / 100) }
      ), in: 0...100, step: 1)
        .controlSize(.small)
        .disabled(!isGlassSurface)
        .opacity(isGlassSurface ? 1.0 : 0.55)
        .help(NSLocalizedString("Adjusts window tint opacity: 0% shows the wallpaper through, 100% fills with the background color.", comment: ""))
        .accessibilityLabel(Text(NSLocalizedString("Background Opacity", comment: "")))
        .accessibilityValue(Text("\(percentage)%"))
    }
  }

  private var accentPersonalizationSection: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(alignment: .center, spacing: 12) {
        VStack(alignment: .leading, spacing: 2.5) {
          dimensionTitle(NSLocalizedString("Theme Accent", comment: ""))
          Text(NSLocalizedString("Automatically matches a high-contrast variant for dark and light themes.", comment: ""))
            .font(.caption)
            .foregroundStyle(LearningTheme.secondaryText(for: currentStyle))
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
    let isLightBackdrop = isLightTone
    let resolvedHex = isLightBackdrop ? swatch.lightHex : swatch.darkHex
    let isSelected = customAccentEnabled
      && LearningTheme.resolvedAccentHex(
        requestedHex: accentHex,
        isDarkCanvas: !isLightBackdrop
      ).caseInsensitiveCompare(resolvedHex) == .orderedSame
    let accent = previewAccentColor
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
          isDarkCanvas: !isLightTone
        )
        return LearningTheme.color(fromHex: resolved)
      },
      set: { newColor in
        accentHex = LearningTheme.hexString(from: newColor)
        customAccentEnabled = true
      }
    )
  }

  private func resetAllAppearanceDefaults() {
    let alreadyDefault =
      visualStyle == .darkPink &&
      !glassUsesLightAppearance &&
      windowSurface == .glass &&
      backgroundBlur == LearningTheme.defaultBackgroundBlur &&
      backgroundTintOpacity == LearningTheme.defaultBackgroundTintOpacity &&
      tintHex == LearningTheme.defaultBackgroundTintHex &&
      !customTintEnabled &&
      accentHex == LearningTheme.defaultAccentHex &&
      !customAccentEnabled &&
      sidebarBottomWidgets == [.dailyStudyGoal]
    guard !alreadyDefault else { return }
    revealWindows {
      visualStyle = .darkPink
      glassUsesLightAppearance = false
      windowSurface = .glass
      backgroundBlur = LearningTheme.defaultBackgroundBlur
      backgroundTintOpacity = LearningTheme.defaultBackgroundTintOpacity
      tintHex = LearningTheme.defaultBackgroundTintHex
      customTintEnabled = false
      accentHex = LearningTheme.defaultAccentHex
      customAccentEnabled = false
      sidebarBottomWidgets = [.dailyStudyGoal]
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

  // MARK: - C.2 命令行工具（ric CLI）

  private var cliSection: some View {
    CLISettingsSection()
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
        indentLevel: 1,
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
