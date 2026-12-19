import AppKit
import Defaults
import SwiftUI

/// 设置页「版本与更新」区块：复用共享协调器的状态，保持原有卡片风格。
struct AppUpdateSettingsSection: View {
  @ObservedObject private var model = AppUpdateCoordinator.shared
  @Default(.updateCheckFrequency) private var frequency

  private var trust: UpdateTrust? {
    switch model.state {
    case .updateAvailable(let trust), .noDigest(let trust), .verified(let trust):
      return trust
    default:
      return nil
    }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      SettingsRow(title: NSLocalizedString("Current Version", comment: "Update settings")) {
        Text(AppUpdateCoordinator.installedVersion.displayString)
          .font(LearningFont.pt13Semibold.monospacedDigit())
          .foregroundStyle(LearningTheme.primaryText(for: visualStyle))
      }

      SettingsRow(title: NSLocalizedString("Auto-Check", comment: "Update settings")) {
        Picker("", selection: $frequency) {
          ForEach(AppUpdateCheckFrequency.allCases, id: \.self) { option in
            Text(option.displayName).tag(option)
          }
        }
        .pickerStyle(.menu)
        .frame(maxWidth: 150)
        .onChange(of: frequency) { _, _ in
          model.scheduleAutomaticCheck()
        }
      }

      if let trust {
        SettingsRow(title: NSLocalizedString("Latest Version", comment: "Update settings")) {
          Text(trust.tag)
            .font(LearningFont.pt13Semibold.monospacedDigit())
            .foregroundStyle(LearningTheme.primaryText(for: visualStyle))
        }

        let displayNotes = ReleaseNotesFormatter.plainText(from: trust.notes)
        if !displayNotes.isEmpty {
          VStack(alignment: .leading, spacing: 4) {
            Text(NSLocalizedString("Release Notes", comment: "Update settings"))
              .font(.caption.weight(.semibold))
              .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
            Text(displayNotes)
              .font(.caption)
              .foregroundStyle(LearningTheme.primaryText(for: visualStyle))
              .fixedSize(horizontal: false, vertical: true)
              .textSelection(.enabled)
          }
          .padding(.vertical, 4)
        }
      }

      SettingsRowDivider()

      HStack(spacing: 8) {
        Button {
          Task { await model.checkForUpdates(manual: true) }
        } label: {
          if model.isChecking {
            HStack(spacing: 6) {
              ProgressView().controlSize(.small)
              Text(NSLocalizedString("Checking…", comment: "Update settings"))
            }
          } else {
            Label(NSLocalizedString("Check for Updates", comment: "Update settings"), systemImage: "arrow.triangle.2.circlepath")
          }
        }
        .buttonStyle(LearningPrimaryCTAButtonStyle(cornerRadius: 8))
        .disabled(model.isChecking || model.isDownloading || model.isInstalling)

        if case .updateAvailable = model.state {
          Button {
            Task { await model.installUpdate() }
          } label: {
            if model.isInstalling {
              HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text(NSLocalizedString("Installing…", comment: "Update settings"))
              }
            } else {
              Label(NSLocalizedString("Auto-Install", comment: "Update settings"), systemImage: "arrow.down.circle.fill")
            }
          }
          .buttonStyle(LearningPrimaryCTAButtonStyle(cornerRadius: 8))
          .disabled(model.isChecking || model.isDownloading || model.isInstalling)

          Button {
            Task { await model.downloadAndVerify() }
          } label: {
            if model.isDownloading {
              HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text(NSLocalizedString("Verifying Download…", comment: "Update settings"))
              }
            } else {
              Label(NSLocalizedString("Download & Verify", comment: "Update settings"), systemImage: "square.and.arrow.down.on.square")
            }
          }
          .buttonStyle(LearningGlassPillButtonStyle())
          .disabled(model.isChecking || model.isDownloading || model.isInstalling)
        }

        Button(NSLocalizedString("Open Release Page", comment: "Update settings")) {
          model.openReleasePage()
        }
        .buttonStyle(LearningGlassPillButtonStyle())

        Spacer(minLength: 0)
      }
      .padding(.vertical, 4)

      if let url = model.downloadedFileURL {
        HStack(spacing: 8) {
          Label(url.lastPathComponent, systemImage: "doc.zipper")
            .font(.caption)
            .foregroundStyle(LearningTheme.secondaryText(for: visualStyle))
            .lineLimit(1)
            .truncationMode(.middle)
          Spacer(minLength: 4)
          Button(NSLocalizedString("Reveal in Finder", comment: "Update settings")) {
            model.revealDownloadedFile()
          }
          .buttonStyle(.link)
          .font(.caption)
        }
      }

      Label(model.statusMessage, systemImage: statusIcon)
        .font(.caption)
        .foregroundStyle(statusColor)
        .fixedSize(horizontal: false, vertical: true)
    }
  }

  private var statusIcon: String {
    switch model.state {
    case .verified: return "checkmark.shield.fill"
    case .shaMismatch: return "exclamationmark.shield.fill"
    case .checkFailed, .downloadFailed, .installFailed, .notWritable, .rateLimited:
      return "exclamationmark.triangle.fill"
    case .updateAvailable, .noDigest, .downloading, .installing:
      return "arrow.down.circle.fill"
    case .upToDate: return "checkmark.circle.fill"
    case .installedNewer: return "info.circle.fill"
    case .idle, .checking: return "clock.circle"
    }
  }

  private var statusColor: Color {
    switch model.state {
    case .verified: return LearningTheme.pomodoroGreen
    case .shaMismatch, .checkFailed, .downloadFailed, .installFailed, .notWritable, .rateLimited:
      return LearningTheme.coral
    case .installedNewer: return LearningTheme.warningOrange
    case .updateAvailable, .noDigest, .downloading, .installing:
      return LearningTheme.primaryAccent(for: visualStyle)
    case .idle, .checking, .upToDate: return .secondary
    }
  }

  @Environment(\.learningVisualStyle) private var visualStyle
}
