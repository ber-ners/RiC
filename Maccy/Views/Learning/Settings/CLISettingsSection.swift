import AppKit
import SwiftUI

/// 设置页「命令行工具（ric CLI）」区块：展示本地 CLI 安装状态、PATH、健康检查、SKILL.md 与本地数据目录。
/// 本视图只复制命令/路径、在访达中显示文件并调用 `CLIIntegrationService`，不执行 shell、不申请 sudo、不写入配置。
struct CLISettingsSection: View {
  @Environment(\.learningVisualStyle) private var visualStyle
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @StateObject private var service = CLIIntegrationService.shared

  @State private var copiedItem: String?
  @State private var copyFeedbackTask: Task<Void, Never>?
  @State private var doctorOutcome: CLIDoctorRunOutcome?

  private var isCLIInstalled: Bool {
    service.snapshot.installation != nil
  }

  var body: some View {
    SettingsSectionCard(
      NSLocalizedString("Command-Line Tool (ric CLI)", comment: "CLI settings section title"),
      infoText: NSLocalizedString(
        "The app only copies commands to the clipboard and runs ric doctor locally; it never requests sudo, executes shell commands, or edits shell profiles.",
        comment: "CLI settings safety note"
      )
    ) {
      HStack(spacing: 8) {
        statusPill

        Button {
          service.refresh()
        } label: {
          Label(NSLocalizedString("Re-detect", comment: "CLI settings refresh button"), systemImage: "arrow.clockwise")
        }
        .buttonStyle(LearningGlassPillButtonStyle())
        .help(NSLocalizedString("Re-detect installed CLI and PATH status", comment: "CLI settings re-detect help"))
        .accessibilityLabel(NSLocalizedString("Re-detect", comment: "CLI settings refresh button"))
      }
    } content: {
      VStack(alignment: .leading, spacing: 0) {
        installationContent

        SettingsRowDivider()

        healthCheckBlock

        SettingsRowDivider()

        agentIntegrationBlock

        SettingsRowDivider()

        localDataBlock
      }
      .padding(.vertical, 6)
    }
    .onAppear {
      service.refresh()
    }
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
      service.refresh()
    }
    .onDisappear {
      copyFeedbackTask?.cancel()
    }
  }

  // MARK: - Status Pill

  @ViewBuilder
  private var statusPill: some View {
    if let installation = service.snapshot.installation {
      switch installation.kind {
      case .managed:
        SettingsStatusPill(
          text: NSLocalizedString("Installed", comment: "CLI installation status"),
          tone: .positive,
          systemImage: "checkmark.circle.fill"
        )
      case .unmanaged:
        SettingsStatusPill(
          text: NSLocalizedString("Installed (External)", comment: "CLI installation status"),
          tone: .neutral,
          systemImage: "shippingbox.fill"
        )
      }
    } else {
      SettingsStatusPill(
        text: NSLocalizedString("Not Installed", comment: "CLI installation status"),
        tone: .warning,
        systemImage: "xmark.circle.fill"
      )
    }
  }

  // MARK: - Installation

  @ViewBuilder
  private var installationContent: some View {
    if let installation = service.snapshot.installation {
      installedContent(installation)
    } else {
      notInstalledContent
    }
  }

  private var notInstalledContent: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text(NSLocalizedString(
        "The ric CLI is built and installed locally by scripts/install-ric-cli.sh without sudo and is not bundled in the app.",
        comment: "CLI not installed guidance"
      ))
        .font(LearningFont.pt12)
        .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
        .fixedSize(horizontal: false, vertical: true)

      commandBox(
        command: CLIIntegration.installCommand(),
        copyID: "install-command",
        copyTitle: NSLocalizedString("Copy Install Command", comment: "CLI install command copy button")
      )

      SettingsRowDivider()

      pathStatusContent(alwaysShowExport: true)
    }
    .padding(.vertical, 8)
  }

  @ViewBuilder
  private func installedContent(_ installation: CLIInstallation) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      pathValueBlock(
        title: NSLocalizedString("Executable Path", comment: "CLI executable path label"),
        path: installation.executablePath
      )
      .padding(.vertical, 8)

      switch installation.kind {
      case .managed:
        SettingsRowDivider()

        SettingsRow(title: NSLocalizedString("Version", comment: "CLI version label")) {
          Text(installation.version ?? NSLocalizedString("Unknown", comment: "Unknown value fallback"))
            .font(LearningFont.pt12p5Medium.monospacedDigit())
            .foregroundStyle(LearningTheme.primaryText(for: visualStyle))
            .lineLimit(1)
        }

        if let prefix = installation.prefix, !prefix.isEmpty {
          SettingsRowDivider()
          pathValueBlock(
            title: NSLocalizedString("Install Prefix", comment: "CLI install prefix label"),
            path: prefix
          )
          .padding(.vertical, 8)
        }

        if let installedAt = installation.installedAt, !installedAt.isEmpty {
          SettingsRowDivider()
          SettingsRow(title: NSLocalizedString("Installed At", comment: "CLI installed timestamp label")) {
            Text(installedAt)
              .font(LearningFont.pt12p5Medium.monospacedDigit())
              .foregroundStyle(LearningTheme.primaryText(for: visualStyle))
              .lineLimit(1)
          }
        }

        SettingsRowDivider()

        SettingsRow(
          title: NSLocalizedString("Installation Type", comment: "CLI installation type label"),
          subtitle: NSLocalizedString(
            "Managed by this app's local installer scripts; the app only copies commands for you to run.",
            comment: "CLI managed installation note"
          )
        ) {
          SettingsStatusPill(
            text: NSLocalizedString("Managed", comment: "CLI installation kind"),
            tone: .positive,
            systemImage: "checkmark.seal.fill"
          )
        }

        if case .differs(let installed, let app) = installation.versionComparison {
          versionMismatchRow(installed: installed, app: app)
            .padding(.bottom, 6)
        }

      case .unmanaged:
        SettingsRowDivider()

        infoNote(NSLocalizedString(
          "External, unmanaged installation. The app will not overwrite or uninstall it.",
          comment: "CLI unmanaged installation note"
        ))
        .padding(.vertical, 8)
      }

      SettingsRowDivider()

      pathStatusContent(alwaysShowExport: false)

      SettingsRowDivider()

      installedActions(installation)
    }
  }

  private func versionMismatchRow(installed: String, app: String) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 6) {
      Image(systemName: "exclamationmark.triangle.fill")
        .font(LearningFont.pt10Semibold)

      Text(String(
        format: NSLocalizedString("CLI version %@ differs from app version %@", comment: "CLI version mismatch warning"),
        installed,
        app
      ))
      .font(LearningFont.pt11Medium)
      .fixedSize(horizontal: false, vertical: true)
    }
    .foregroundStyle(LearningTheme.warningOrange)
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  private func installedActions(_ installation: CLIInstallation) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      WrappingFlowLayout(horizontalSpacing: 8, verticalSpacing: 6) {
        copyButton(
          title: NSLocalizedString("Copy Path", comment: "CLI copy executable path button"),
          systemImage: "doc.on.doc",
          value: installation.executablePath,
          id: "executable-path"
        )

        showInFinderButton(path: installation.executablePath, selectsFile: true)

        copyButton(
          title: NSLocalizedString("Copy Doctor Command", comment: "CLI copy doctor command button"),
          systemImage: "terminal",
          value: CLIIntegration.doctorCommand(executablePath: installation.executablePath),
          id: "doctor-command"
        )
      }

      if case .managed = installation.kind {
        WrappingFlowLayout(horizontalSpacing: 8, verticalSpacing: 6) {
          copyButton(
            title: NSLocalizedString("Copy Upgrade Command", comment: "CLI copy upgrade command button"),
            systemImage: "arrow.up.circle",
            value: CLIIntegration.upgradeCommand(),
            id: "upgrade-command"
          )

          copyButton(
            title: NSLocalizedString("Copy Uninstall Command", comment: "CLI copy uninstall command button"),
            systemImage: "trash",
            value: CLIIntegration.uninstallCommand(),
            id: "uninstall-command"
          )
        }
      }
    }
    .padding(.vertical, 8)
  }

  // MARK: - PATH Status

  private func pathStatusContent(alwaysShowExport: Bool) -> some View {
    let pathStatus = service.snapshot.pathStatus
    let isOnPath = pathStatus.isOnPath
    let showsExport = alwaysShowExport || !isOnPath

    return VStack(alignment: .leading, spacing: 7) {
      HStack(alignment: .center, spacing: 10) {
        VStack(alignment: .leading, spacing: 2.5) {
          Text(NSLocalizedString("Current App Environment PATH", comment: "CLI PATH status label"))
            .font(LearningFont.pt13Medium)
            .foregroundStyle(LearningTheme.primaryText(for: visualStyle))

          Text(pathStatus.directory)
            .font(LearningFont.pt11Medium.monospaced())
            .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
            .lineLimit(1)
            .truncationMode(.middle)
            .textSelection(.enabled)
        }

        Spacer(minLength: 8)

        SettingsStatusPill(
          text: isOnPath
            ? NSLocalizedString("On PATH", comment: "CLI PATH status")
            : NSLocalizedString("Not on PATH", comment: "CLI PATH status"),
          tone: isOnPath ? .positive : .warning,
          systemImage: isOnPath ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
        )
      }

      if showsExport {
        Text(NSLocalizedString(
          "Add the CLI bin directory to your terminal PATH with:",
          comment: "CLI PATH export command guidance"
        ))
        .font(LearningFont.pt10p5)
        .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
        .fixedSize(horizontal: false, vertical: true)

        commandBox(
          command: pathStatus.exportCommand,
          copyID: "path-export-command",
          copyTitle: NSLocalizedString("Copy PATH Export Command", comment: "CLI copy PATH export command button")
        )
      }

      Text(NSLocalizedString(
        "This checks only the PATH visible to the app. Your terminal may use a different PATH; the app never edits ~/.zshrc or ~/.bash_profile.",
        comment: "CLI PATH environment explanation"
      ))
      .font(LearningFont.pt10p5)
      .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
      .fixedSize(horizontal: false, vertical: true)
    }
    .padding(.vertical, 8)
  }

  // MARK: - Health Check

  private var healthCheckBlock: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(alignment: .center, spacing: 10) {
        VStack(alignment: .leading, spacing: 2.5) {
          Text(NSLocalizedString("Health Check", comment: "CLI health check section title"))
            .font(LearningFont.pt13Medium)
            .foregroundStyle(LearningTheme.primaryText(for: visualStyle))

          Text(NSLocalizedString(
            "Run ric doctor --json from the installed CLI to verify local data and schema.",
            comment: "CLI health check description"
          ))
          .font(LearningFont.pt10p5)
          .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
          .fixedSize(horizontal: false, vertical: true)
        }

        Spacer(minLength: 8)

        Button {
          runHealthCheck()
        } label: {
          if service.isRunningDoctor {
            HStack(spacing: 6) {
              ProgressView()
                .controlSize(.small)
              Text(NSLocalizedString("Running…", comment: "CLI health check running state"))
            }
          } else {
            Label(NSLocalizedString("Run Health Check", comment: "CLI run health check button"), systemImage: "stethoscope")
          }
        }
        .buttonStyle(LearningGlassPillButtonStyle())
        .disabled(!isCLIInstalled || service.isRunningDoctor)
        .help(
          isCLIInstalled
            ? NSLocalizedString("Run Health Check", comment: "CLI run health check button")
            : NSLocalizedString("Install the CLI before running a health check.", comment: "CLI health check disabled help")
        )
        .accessibilityLabel(NSLocalizedString("Run Health Check", comment: "CLI run health check button"))
      }

      doctorOutcomePanel
    }
    .padding(.vertical, 8)
  }

  private func runHealthCheck() {
    guard isCLIInstalled, !service.isRunningDoctor else { return }
    Task { @MainActor in
      let outcome = await service.runDoctor()
      doctorOutcome = outcome
    }
  }

  @ViewBuilder
  private var doctorOutcomePanel: some View {
    if let outcome = doctorOutcome ?? service.lastDoctorOutcome {
      switch outcome {
      case .finished(let result):
        finishedDoctorPanel(result)
      case .failed(let detail):
        failedDoctorPanel(detail: detail)
      }
    }
  }

  private func finishedDoctorPanel(_ result: CLIDoctorRunResult) -> some View {
    let envelope = result.envelope
    let data = envelope.data
    let isHealthy = envelope.ok && data?.valid == true

    return doctorPanel {
      HStack(spacing: 8) {
        SettingsStatusPill(
          text: isHealthy
            ? NSLocalizedString("Healthy", comment: "CLI doctor status")
            : NSLocalizedString("Needs Attention", comment: "CLI doctor status"),
          tone: isHealthy ? .positive : .error,
          systemImage: isHealthy ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
        )

        Spacer(minLength: 8)

        copyButton(
          title: NSLocalizedString("Copy Diagnostic Output", comment: "CLI copy doctor diagnostic output button"),
          systemImage: "doc.on.doc",
          value: result.rawOutput,
          id: "diagnostic-output"
        )
      }

      if let error = envelope.error {
        errorRows(error)
      } else if !envelope.ok {
        Text(NSLocalizedString("Doctor reported an unsuccessful result.", comment: "CLI doctor generic failure"))
          .font(LearningFont.pt11Medium)
          .foregroundStyle(LearningTheme.coral)
          .fixedSize(horizontal: false, vertical: true)
      }

      if let data {
        doctorStatusRow(
          label: NSLocalizedString("Initialized", comment: "CLI doctor initialized field"),
          value: yesNo(data.initialized)
        )

        doctorStatusRow(
          label: NSLocalizedString("Valid", comment: "CLI doctor valid field"),
          value: yesNo(data.valid)
        )

        if let learningValid = data.learningValid {
          doctorStatusRow(
            label: NSLocalizedString("Learning Database Valid", comment: "CLI doctor learning database valid field"),
            value: yesNo(learningValid)
          )
        }

        if let lexiconValid = data.lexiconValid {
          doctorStatusRow(
            label: NSLocalizedString("Lexicon Database Valid", comment: "CLI doctor lexicon database valid field"),
            value: yesNo(lexiconValid)
          )
        }

        if let path = data.learningDatabasePath, !path.isEmpty {
          doctorPathRow(
            label: NSLocalizedString("Learning Database", comment: "CLI doctor learning database path label"),
            path: path
          )
        }

        if let path = data.lexiconDatabasePath, !path.isEmpty {
          doctorPathRow(
            label: NSLocalizedString("Lexicon Database", comment: "CLI doctor lexicon database path label"),
            path: path
          )
        }

        if let schema = data.learningSchemaVersion, !schema.isEmpty {
          doctorStatusRow(
            label: NSLocalizedString("Learning Schema", comment: "CLI doctor learning schema label"),
            value: schema
          )
        }

        if let schema = data.lexiconSchemaVersion {
          doctorStatusRow(
            label: NSLocalizedString("Lexicon Schema", comment: "CLI doctor lexicon schema label"),
            value: String(schema)
          )
        }

        if let count = data.vocabularyCount {
          doctorStatusRow(
            label: NSLocalizedString("Vocabulary Count", comment: "CLI doctor vocabulary count label"),
            value: String(count)
          )
        }

        if let count = data.captureCount {
          doctorStatusRow(
            label: NSLocalizedString("Capture Count", comment: "CLI doctor capture count label"),
            value: String(count)
          )
        }

        if let count = data.reviewLogCount {
          doctorStatusRow(
            label: NSLocalizedString("Review Log Count", comment: "CLI doctor review log count label"),
            value: String(count)
          )
        }

        if let count = data.lexiconSourceCount {
          doctorStatusRow(
            label: NSLocalizedString("Lexicon Source Count", comment: "CLI doctor lexicon source count label"),
            value: String(count)
          )
        }

        if let count = data.studySessionCount {
          doctorStatusRow(
            label: NSLocalizedString("Study Session Count", comment: "CLI doctor study session count label"),
            value: String(count)
          )
        }

        if let count = data.lexiconEntryCount {
          doctorStatusRow(
            label: NSLocalizedString("Lexicon Entry Count", comment: "CLI doctor lexicon entry count label"),
            value: String(count)
          )
        }

        if let problem = data.learningProblem, !problem.isEmpty {
          doctorMessageRow(
            label: NSLocalizedString("Learning Problem", comment: "CLI doctor learning database problem label"),
            message: problem,
            tint: LearningTheme.coral
          )
        }

        if let problem = data.lexiconProblem, !problem.isEmpty {
          doctorMessageRow(
            label: NSLocalizedString("Lexicon Problem", comment: "CLI doctor lexicon database problem label"),
            message: problem,
            tint: LearningTheme.coral
          )
        }

        if !data.warnings.isEmpty {
          warningsList(data.warnings)
        }
      }
    }
  }

  private func failedDoctorPanel(detail: String) -> some View {
    let diagnosticText = String(
      format: NSLocalizedString("Health check failed: %@", comment: "CLI doctor failed diagnostic copy text"),
      detail
    )

    return doctorPanel {
      HStack(spacing: 8) {
        SettingsStatusPill(
          text: NSLocalizedString("Health Check Failed", comment: "CLI doctor failed status"),
          tone: .error,
          systemImage: "xmark.octagon.fill"
        )

        Spacer(minLength: 8)

        copyButton(
          title: NSLocalizedString("Copy Diagnostic Output", comment: "CLI copy doctor diagnostic output button"),
          systemImage: "doc.on.doc",
          value: diagnosticText,
          id: "diagnostic-output"
        )
      }

      Text(detail)
        .font(LearningFont.pt11Medium.monospaced())
        .foregroundStyle(LearningTheme.coral)
        .textSelection(.enabled)
        .fixedSize(horizontal: false, vertical: true)
    }
  }

  @ViewBuilder
  private func errorRows(_ error: CLIDoctorErrorInfo) -> some View {
    if let code = error.code, !code.isEmpty {
      doctorStatusRow(
        label: NSLocalizedString("Error Code", comment: "CLI doctor error code label"),
        value: code
      )
    }

    if !error.message.isEmpty {
      doctorMessageRow(
        label: NSLocalizedString("Error Message", comment: "CLI doctor error message label"),
        message: error.message,
        tint: LearningTheme.coral
      )
    }

    if let hint = error.hint, !hint.isEmpty {
      doctorMessageRow(
        label: NSLocalizedString("Hint", comment: "CLI doctor error hint label"),
        message: hint,
        tint: LearningTheme.primaryText(for: visualStyle)
      )
    }
  }

  private func doctorStatusRow(label: String, value: String) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 8) {
      Text(label)
        .font(LearningFont.pt11Medium)
        .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))

      Spacer(minLength: 8)

      Text(value)
        .font(LearningFont.pt11Semibold.monospacedDigit())
        .foregroundStyle(LearningTheme.primaryText(for: visualStyle))
        .multilineTextAlignment(.trailing)
        .fixedSize(horizontal: false, vertical: true)
        .textSelection(.enabled)
        .layoutPriority(1)
    }
  }

  private func doctorPathRow(label: String, path: String) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(label)
        .font(LearningFont.pt11Medium)
        .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))

      Text(path)
        .font(LearningFont.pt10MediumMonospaced)
        .foregroundStyle(LearningTheme.primaryText(for: visualStyle))
        .lineLimit(1)
        .truncationMode(.middle)
        .textSelection(.enabled)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  private func doctorMessageRow(label: String, message: String, tint: Color) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(label)
        .font(LearningFont.pt11Medium)
        .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))

      Text(message)
        .font(LearningFont.pt11Medium)
        .foregroundStyle(tint)
        .fixedSize(horizontal: false, vertical: true)
        .textSelection(.enabled)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  private func warningsList(_ warnings: [String]) -> some View {
    VStack(alignment: .leading, spacing: 3) {
      Text(NSLocalizedString("Warnings", comment: "CLI doctor warnings label"))
        .font(LearningFont.pt11Medium)
        .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))

      ForEach(Array(warnings.enumerated()), id: \.offset) { _, warning in
        HStack(alignment: .firstTextBaseline, spacing: 5) {
          Image(systemName: "exclamationmark.triangle.fill")
            .font(LearningFont.pt9p5Semibold)
          Text(warning)
            .font(LearningFont.pt10p5)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
        }
        .foregroundStyle(LearningTheme.warningOrange)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  private func yesNo(_ value: Bool) -> String {
    value
      ? NSLocalizedString("Yes", comment: "Boolean yes value")
      : NSLocalizedString("No", comment: "Boolean no value")
  }

  private func doctorPanel<Content: View>(@ViewBuilder content: () -> Content) -> some View {
    let shape = RoundedRectangle(cornerRadius: LearningTheme.itemCornerRadius, style: .continuous)

    return VStack(alignment: .leading, spacing: 8) {
      content()
    }
    .padding(10)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(LearningTheme.nestedSurfaceFill(for: visualStyle), in: shape)
    .overlay(
      shape.strokeBorder(
        LearningTheme.nestedSurfaceBorder(for: visualStyle),
        lineWidth: LearningTheme.thinBorderWidth
      )
    )
  }

  // MARK: - Agent / MCP Integration

  private var agentIntegrationBlock: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text(NSLocalizedString("Agent & MCP Integration", comment: "CLI agent integration section title"))
        .font(LearningFont.pt13Medium)
        .foregroundStyle(LearningTheme.primaryText(for: visualStyle))

      skillFileContent

      infoNote(NSLocalizedString(
        "ric is a local read/write CLI. The repository also includes an optional read-only MCP server (ric-mcp/) that is configured separately and is never auto-started or networked by the app.",
        comment: "CLI and MCP integration note"
      ))
    }
    .padding(.vertical, 8)
  }

  @ViewBuilder
  private var skillFileContent: some View {
    let installation = service.snapshot.installation
    if service.snapshot.skillExists || installation?.skillExists == true {
      let skillPath = installation?.skillPath ?? service.snapshot.skillPath
      if !skillPath.isEmpty {
        VStack(alignment: .leading, spacing: 6) {
          pathValueBlock(
            title: NSLocalizedString("SKILL.md Path", comment: "CLI skill file path label"),
            path: skillPath
          )

          WrappingFlowLayout(horizontalSpacing: 8, verticalSpacing: 6) {
            copyButton(
              title: NSLocalizedString("Copy SKILL.md Path", comment: "CLI copy skill path button"),
              systemImage: "doc.on.doc",
              value: skillPath,
              id: "skill-path"
            )

            showInFinderButton(path: skillPath, selectsFile: true)
          }
        }
      }
    }
  }

  // MARK: - Local Data Directory

  private var localDataBlock: some View {
    let dataPath = service.snapshot.dataDirectoryPath

    return VStack(alignment: .leading, spacing: 6) {
      HStack(alignment: .center, spacing: 10) {
        VStack(alignment: .leading, spacing: 2.5) {
          Text(NSLocalizedString("Local Data Directory", comment: "CLI local data directory label"))
            .font(LearningFont.pt13Medium)
            .foregroundStyle(LearningTheme.primaryText(for: visualStyle))

          Text(dataPath)
            .font(LearningFont.pt11Medium.monospaced())
            .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
            .lineLimit(1)
            .truncationMode(.middle)
            .textSelection(.enabled)
        }

        Spacer(minLength: 8)

        Button {
          NSWorkspace.shared.open(URL(fileURLWithPath: dataPath))
        } label: {
          Label(NSLocalizedString("Show in Finder", comment: "Reveal file in Finder button"), systemImage: "folder")
        }
        .buttonStyle(LearningGlassPillButtonStyle())
        .disabled(dataPath.isEmpty)
      }

      Text(NSLocalizedString(
        "The CLI and the app share this single local data location.",
        comment: "CLI shared local data note"
      ))
      .font(LearningFont.pt10p5)
      .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
      .fixedSize(horizontal: false, vertical: true)
    }
    .padding(.vertical, 8)
  }

  // MARK: - Shared UI Helpers

  private func pathValueBlock(title: String, path: String) -> some View {
    VStack(alignment: .leading, spacing: 2.5) {
      Text(title)
        .font(LearningFont.pt13Medium)
        .foregroundStyle(LearningTheme.primaryText(for: visualStyle))

      Text(path)
        .font(LearningFont.pt11Medium.monospaced())
        .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
        .lineLimit(1)
        .truncationMode(.middle)
        .textSelection(.enabled)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  private func commandBox(command: String, copyID: String, copyTitle: String) -> some View {
    let shape = RoundedRectangle(cornerRadius: LearningTheme.itemCornerRadius, style: .continuous)

    return VStack(alignment: .leading, spacing: 6) {
      Text(command)
        .font(LearningFont.pt11Medium.monospaced())
        .foregroundStyle(LearningTheme.primaryText(for: visualStyle))
        .textSelection(.enabled)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)

      HStack {
        copyButton(
          title: copyTitle,
          systemImage: "doc.on.doc",
          value: command,
          id: copyID
        )
        Spacer(minLength: 0)
      }
    }
    .padding(9)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(LearningTheme.nestedSurfaceFill(for: visualStyle), in: shape)
    .overlay(
      shape.strokeBorder(
        LearningTheme.nestedSurfaceBorder(for: visualStyle),
        lineWidth: LearningTheme.thinBorderWidth
      )
    )
  }

  private func infoNote(_ text: String) -> some View {
    let shape = RoundedRectangle(cornerRadius: LearningTheme.itemCornerRadius, style: .continuous)

    return HStack(alignment: .top, spacing: 7) {
      Image(systemName: "info.circle.fill")
        .font(LearningFont.pt11Medium)
        .foregroundStyle(LearningTheme.primaryAccent(for: visualStyle))

      Text(text)
        .font(LearningFont.pt12)
        .foregroundStyle(LearningTheme.primaryText(for: visualStyle))
        .fixedSize(horizontal: false, vertical: true)
        .textSelection(.enabled)
    }
    .padding(9)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(LearningTheme.nestedSurfaceFill(for: visualStyle), in: shape)
    .overlay(
      shape.strokeBorder(
        LearningTheme.nestedSurfaceBorder(for: visualStyle),
        lineWidth: LearningTheme.thinBorderWidth
      )
    )
  }

  private func copyButton(
    title: String,
    systemImage: String,
    value: String,
    id: String
  ) -> some View {
    let isCopied = copiedItem == id

    return Button {
      copyToPasteboard(value, id: id)
    } label: {
      HStack(spacing: 4) {
        Image(systemName: isCopied ? "checkmark" : systemImage)
        Text(isCopied ? NSLocalizedString("Copied", comment: "Copy feedback confirmation") : title)
      }
    }
    .buttonStyle(
      LearningGlassPillButtonStyle(
        tint: isCopied ? LearningTheme.pomodoroGreen : nil
      )
    )
    .disabled(value.isEmpty)
    .accessibilityLabel(title)
    .animation(LearningMotion.resolve(LearningMotion.hover, reduceMotion: reduceMotion), value: isCopied)
  }

  private func showInFinderButton(path: String, selectsFile: Bool) -> some View {
    Button {
      let url = URL(fileURLWithPath: path)
      if selectsFile {
        NSWorkspace.shared.activateFileViewerSelecting([url])
      } else {
        NSWorkspace.shared.open(url)
      }
    } label: {
      Label(NSLocalizedString("Show in Finder", comment: "Reveal file in Finder button"), systemImage: "folder")
    }
    .buttonStyle(LearningGlassPillButtonStyle())
    .disabled(path.isEmpty)
  }

  private func copyToPasteboard(_ value: String, id: String) {
    let pasteboard = NSPasteboard.general
    pasteboard.clearContents()
    pasteboard.setString(value, forType: .string)

    copyFeedbackTask?.cancel()

    withAnimation(LearningMotion.resolve(LearningMotion.hover, reduceMotion: reduceMotion)) {
      copiedItem = id
    }

    copyFeedbackTask = Task { @MainActor in
      try? await Task.sleep(for: .milliseconds(1500))
      guard !Task.isCancelled else { return }
      withAnimation(LearningMotion.resolve(LearningMotion.hover, reduceMotion: reduceMotion)) {
        if copiedItem == id {
          copiedItem = nil
        }
      }
    }
  }
}
