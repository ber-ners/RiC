import AppKit
import Defaults
import Foundation

extension AppUpdateCheckFrequency {
  var displayName: String {
    switch self {
    case .off: return NSLocalizedString("Off (manual only)", comment: "Update check frequency")
    case .onLaunch: return NSLocalizedString("On launch", comment: "Update check frequency")
    case .daily: return NSLocalizedString("Daily", comment: "Update check frequency")
    case .weekly: return NSLocalizedString("Weekly", comment: "Update check frequency")
    }
  }
}

/// 检查状态与请求节奏的唯一持有者：AppDelegate 的启动检查和设置卡片共享同一份状态。
@MainActor
final class AppUpdateCoordinator: ObservableObject {
  static let shared = AppUpdateCoordinator()
  private init() {}

  enum State: Equatable {
    case idle
    case checking
    case upToDate
    case installedNewer
    case updateAvailable(UpdateTrust)
    case noDigest(UpdateTrust)
    case checkFailed(String)
    case rateLimited(until: Date)
    case downloading
    case downloadFailed(String)
    case verified(UpdateTrust)
    case shaMismatch(expected: String, actual: String)
    case installing
    case installFailed(String)
    case notWritable(String)
  }

  static let installedVersion: SemanticVersion = SemanticVersion.parse(
    Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
  ) ?? SemanticVersion(major: 0, minor: 0, patch: 0)

  @Published private(set) var state: State = .idle
  @Published private(set) var isChecking = false
  @Published private(set) var isDownloading = false
  @Published private(set) var isInstalling = false
  @Published private(set) var downloadedFileURL: URL?

  @Default(.updateCheckFrequency) private var checkFrequency

  private var checkTimer: Timer?
  private var didCheckThisLaunch = false
  private static let minimumAutomaticInterval: TimeInterval = 60 * 60

  var statusMessage: String {
    switch state {
    case .idle:
      return NSLocalizedString("No update check yet.", comment: "Update status")
    case .checking:
      return NSLocalizedString("Checking for updates…", comment: "Update status")
    case .upToDate:
      return String(format: NSLocalizedString("You are up to date (%@).", comment: "Update status"), Self.installedVersion.displayString)
    case .installedNewer:
      return String(format: NSLocalizedString("Installed version %@ is newer than the released version.", comment: "Update status"), Self.installedVersion.displayString)
    case .updateAvailable(let trust):
      return String(format: NSLocalizedString("Version %@ is available (you have %@). A verified GitHub digest is available for automatic install.", comment: "Update status"), trust.tag, Self.installedVersion.displayString)
    case .noDigest(let trust):
      return String(format: NSLocalizedString("Version %@ is available, but GitHub published no trusted digest. Open the Release page to download manually.", comment: "Update status"), trust.tag)
    case .checkFailed(let message):
      return String(format: NSLocalizedString("Update check failed: %@", comment: "Update status"), message)
    case .rateLimited(let until):
      return String(format: NSLocalizedString("GitHub API rate limited; retry after %@. No requests will be repeated in the meantime.", comment: "Update status"), Self.timeFormatter.string(from: until))
    case .downloading:
      return NSLocalizedString("Downloading installer and verifying digest…", comment: "Update status")
    case .downloadFailed(let message):
      return String(format: NSLocalizedString("Download failed: %@", comment: "Update status"), message)
    case .verified(let trust):
      return String(format: NSLocalizedString("SHA-256 verified (%@…); installer saved to Downloads.", comment: "Update status"), String(trust.sha256?.prefix(12) ?? ""))
    case .shaMismatch(let expected, let actual):
      return String(format: NSLocalizedString("SHA-256 mismatch: expected %@…, got %@…. Installation aborted.", comment: "Update status"), String(expected.prefix(12)), String(actual.prefix(12)))
    case .installing:
      return NSLocalizedString("Installing update and restarting…", comment: "Update status")
    case .installFailed(let message):
      return String(format: NSLocalizedString("Installation failed: %@ You can open the download page to replace manually.", comment: "Update status"), message)
    case .notWritable(let path):
      return String(format: NSLocalizedString("No permission to write to %@. An administrator password will not be requested; open the download page to replace manually.", comment: "Update status"), path)
    }
  }

  private static let timeFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.timeStyle = .short
    return formatter
  }()

  // MARK: - Scheduling

  /// 启动或用户修改频率时调用。冷却期内不排队请求，自动检查始终避开 GitHub 限流窗口。
  func scheduleAutomaticCheck() {
    checkTimer?.invalidate()
    checkTimer = nil
    guard checkFrequency != .off else { return }

    let now = Date()
    if let cooldown = Defaults[.updateCheckCooldownUntil], cooldown > now {
      schedule(at: cooldown)
      return
    }
    if checkFrequency == .onLaunch, didCheckThisLaunch { return }

    let baseInterval: TimeInterval
    switch checkFrequency {
    case .daily: baseInterval = 24 * 60 * 60
    case .weekly: baseInterval = 7 * 24 * 60 * 60
    case .onLaunch, .off: baseInterval = Self.minimumAutomaticInterval
    }
    let last = Defaults[.lastUpdateCheckDate] ?? .distantPast
    let earliest = max(last.addingTimeInterval(max(baseInterval, Self.minimumAutomaticInterval)),
                       now.addingTimeInterval(2.5))
    schedule(at: earliest)
  }

  private func schedule(at date: Date) {
    checkTimer = Timer.scheduledTimer(
      withTimeInterval: max(0, date.timeIntervalSinceNow), repeats: false
    ) { [weak self] _ in
      Task { @MainActor in
        await self?.checkForUpdates(manual: false)
        self?.scheduleAutomaticCheck()
      }
    }
  }

  // MARK: - Actions

  func checkForUpdates(manual: Bool) async {
    guard !isChecking else { return }
    if !manual, let cooldown = Defaults[.updateCheckCooldownUntil], cooldown > Date() { return }
    isChecking = true
    state = .checking
    defer { isChecking = false }

    do {
      let release = try await AppUpdateService.fetchLatestRelease()
      Defaults[.lastUpdateCheckDate] = Date()
      Defaults[.updateCheckCooldownUntil] = nil
      didCheckThisLaunch = true

      guard let trust = UpdateTrustResolver.resolve(release: release) else {
        state = .checkFailed(NSLocalizedString("Release information is invalid or the tag is unsafe.", comment: "Update error"))
        return
      }
      switch UpdateAvailability.evaluate(latest: release, installed: Self.installedVersion) {
      case .updateAvailable:
        state = trust.canAutoInstall ? .updateAvailable(trust) : .noDigest(trust)
      case .upToDate:
        state = .upToDate
      case .installedNewer:
        state = .installedNewer
      }
    } catch AppUpdateError.rateLimited(let resetDate) {
      let until = resetDate ?? Date().addingTimeInterval(60 * 60)
      Defaults[.updateCheckCooldownUntil] = until
      state = .rateLimited(until: until)
      scheduleAutomaticCheck()
    } catch {
      state = .checkFailed(error.localizedDescription)
    }
  }

  /// 手动下载并校验到「下载」文件夹，不替换正在运行的应用。
  func downloadAndVerify() async {
    guard !isDownloading,
          case .updateAvailable(let trust) = state,
          trust.canAutoInstall else { return }
    isDownloading = true
    state = .downloading
    defer { isDownloading = false }

    do {
      guard let downloadURL = trust.downloadURL, let expected = trust.sha256 else {
        state = .downloadFailed(NSLocalizedString("Release information is invalid or the tag is unsafe.", comment: "Update error"))
        return
      }
      let downloaded = try await AppUpdateService.downloadInstaller(from: downloadURL)
      defer { try? FileManager.default.removeItem(at: downloaded) }
      let isValid = try ChecksumVerifier.verifyFile(at: downloaded, matches: expected)
      guard isValid else {
        state = .shaMismatch(
          expected: expected,
          actual: try ChecksumVerifier.sha256HexOfFile(at: downloaded)
        )
        return
      }
      downloadedFileURL = try saveToDownloads(from: downloaded, name: trust.assetName ?? "RiC-update.zip")
      state = .verified(trust)
    } catch {
      state = .downloadFailed(error.localizedDescription)
    }
  }

  func installUpdate() async {
    guard !isInstalling,
          case .updateAvailable(let trust) = state,
          trust.canAutoInstall else { return }
    isInstalling = true
    state = .installing
    defer { isInstalling = false }

    do {
      guard let downloadURL = trust.downloadURL,
            let expectedSHA256 = trust.sha256,
            let assetName = trust.assetName else {
        state = .installFailed(NSLocalizedString("Release information is invalid or the tag is unsafe.", comment: "Update error"))
        return
      }
      try await AppUpdateInstaller.install(
        downloadURL: downloadURL,
        expectedSHA256: expectedSHA256,
        assetName: assetName
      )
    } catch AppUpdateInstallError.notWritable(let path) {
      state = .notWritable(path)
    } catch {
      state = .installFailed(error.localizedDescription)
    }
  }

  func openReleasePage() {
    switch state {
    case .updateAvailable(let trust), .noDigest(let trust):
      NSWorkspace.shared.open(trust.pageURL)
    default:
      NSWorkspace.shared.open(UpdateTrustResolver.releasesPageURL)
    }
  }

  func revealDownloadedFile() {
    guard let downloadedFileURL else { return }
    NSWorkspace.shared.activateFileViewerSelecting([downloadedFileURL])
  }

  /// 从临时文件复制/流式落盘到「下载」文件夹，全程不构造大 `Data`。
  /// 先在同目录写入临时文件再原子改名，避免中途失败留下半成品；保留重名时追加 2,3,... 的行为。
  /// 通过「直接 move 并在目标已存在时换名重试」避免先检查再写入的 TOCTOU 竞态。
  private func saveToDownloads(from source: URL, name: String) throws -> URL {
    let fileManager = FileManager.default
    let directory = try fileManager.url(
      for: .downloadsDirectory, in: .userDomainMask, appropriateFor: nil, create: true
    )
    let stem = (name as NSString).deletingPathExtension
    let ext = (name as NSString).pathExtension
    let staging = directory.appendingPathComponent(
      ".\(name).\(UUID().uuidString).tmp"
    )
    do {
      try fileManager.copyItem(at: source, to: staging)
      let maxAttempts = 10_000
      var index = 1
      while true {
        let candidateName: String
        if index == 1 {
          candidateName = name
        } else {
          candidateName = ext.isEmpty ? "\(stem) \(index)" : "\(stem) \(index).\(ext)"
        }
        let destination = directory.appendingPathComponent(candidateName)
        do {
          try fileManager.moveItem(at: staging, to: destination)
          return destination
        } catch {
          let nsError = error as NSError
          guard nsError.domain == NSCocoaErrorDomain,
                nsError.code == NSFileWriteFileExistsError,
                index < maxAttempts else {
            throw error
          }
          index += 1
        }
      }
    } catch {
      try? fileManager.removeItem(at: staging)
      throw error
    }
  }
}
