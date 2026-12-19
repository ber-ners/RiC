import AppKit
import Foundation
import Security

/// 仅负责「已验证字节 → 替换应用」。所有信任判断都在 AppUpdateService / UpdateTrustResolver 中完成。
enum AppUpdateInstaller {
  static func install(
    downloadURL: URL,
    expectedSHA256: String,
    assetName: String
  ) async throws {
    let currentAppURL = Bundle.main.bundleURL
    let installFolder = currentAppURL.deletingLastPathComponent()
    guard FileManager.default.isWritableFile(atPath: installFolder.path) else {
      // 不请求管理员密码：交给用户手动下载替换。
      throw AppUpdateInstallError.notWritable(installFolder.path)
    }

    let downloaded = try await AppUpdateService.downloadInstaller(from: downloadURL)
    defer { try? FileManager.default.removeItem(at: downloaded) }

    guard try ChecksumVerifier.verifyFile(at: downloaded, matches: expectedSHA256) else {
      throw AppUpdateInstallError.checksumMismatch(
        expected: expectedSHA256,
        actual: try ChecksumVerifier.sha256HexOfFile(at: downloaded)
      )
    }

    let fileManager = FileManager.default
    let workDir = fileManager.temporaryDirectory.appendingPathComponent("RiCUpdate-\(UUID().uuidString)")
    // 成功路径交给替换脚本清理：它在当前进程退出后才读取解压目录，提前删除会导致替换失败。
    var handoffToScript = false
    defer {
      if !handoffToScript { try? fileManager.removeItem(at: workDir) }
    }
    let extractedDir = workDir.appendingPathComponent("extracted")
    let archiveURL = workDir.appendingPathComponent(assetName)
    try fileManager.createDirectory(at: extractedDir, withIntermediateDirectories: true)
    try fileManager.moveItem(at: downloaded, to: archiveURL)

    let unzip = Process()
    unzip.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
    unzip.arguments = ["-x", "-k", archiveURL.path, extractedDir.path]
    try unzip.run()
    unzip.waitUntilExit()
    guard unzip.terminationStatus == 0 else { throw AppUpdateInstallError.badArchive }

    let appName = currentAppURL.deletingPathExtension().lastPathComponent
    let executableName = Bundle.main.object(forInfoDictionaryKey: "CFBundleExecutable") as? String ?? appName
    let newAppURL = extractedDir.appendingPathComponent("\(appName).app")
    guard fileManager.fileExists(
      atPath: newAppURL.appendingPathComponent("Contents/MacOS/\(executableName)").path
    ) else {
      throw AppUpdateInstallError.badArchive
    }
    guard verifyCodeSignature(of: newAppURL) else {
      throw AppUpdateInstallError.signatureInvalid
    }

    try replaceApp(at: currentAppURL, with: newAppURL, workDir: workDir)
    handoffToScript = true
    await MainActor.run { NSApp.terminate(nil) }
  }

  // MARK: - Code signature

  private enum SelfRequirement {
    case adHoc
    case pinned(SecRequirement)
    case unavailable
  }

  private static func runningAppRequirement() -> SelfRequirement {
    var code: SecCode?
    guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return .unavailable }
    var staticSelf: SecStaticCode?
    guard SecCodeCopyStaticCode(code, [], &staticSelf) == errSecSuccess, let staticSelf else { return .unavailable }
    var infoRef: CFDictionary?
    guard SecCodeCopySigningInformation(
      staticSelf, SecCSFlags(rawValue: kSecCSSigningInformation), &infoRef
    ) == errSecSuccess, let info = infoRef as? [String: Any] else { return .unavailable }
    let flags = (info[kSecCodeInfoFlags as String] as? NSNumber)?.uint32Value ?? 0
    if flags & SecCodeSignatureFlags.adhoc.rawValue != 0 || info[kSecCodeInfoCertificates as String] == nil {
      return .adHoc
    }
    var requirement: SecRequirement?
    guard SecCodeCopyDesignatedRequirement(staticSelf, [], &requirement) == errSecSuccess,
          let requirement else { return .unavailable }
    return .pinned(requirement)
  }

  /// ad-hoc 构建只检查完整性；稳定签名要求与当前 app 的 designated requirement 一致；读取失败则拒绝。
  private static func verifyCodeSignature(of appURL: URL) -> Bool {
    var staticCode: SecStaticCode?
    guard SecStaticCodeCreateWithPath(appURL as CFURL, [], &staticCode) == errSecSuccess,
          let staticCode else { return false }
    let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode)
    switch runningAppRequirement() {
    case .adHoc:
      return SecStaticCodeCheckValidity(staticCode, flags, nil) == errSecSuccess
    case .pinned(let requirement):
      return SecStaticCodeCheckValidity(staticCode, flags, requirement) == errSecSuccess
    case .unavailable:
      return false
    }
  }

  // MARK: - Replacement

  private static func replaceApp(at current: URL, with new: URL, workDir: URL) throws {
    func quote(_ value: String) -> String {
      "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
    let pid = ProcessInfo.processInfo.processIdentifier
    let destination = quote(current.path)
    let source = quote(new.path)
    let temporary = quote(workDir.path)
    let script = """
    while kill -0 \(pid) 2>/dev/null; do sleep 0.2; done
    rm -rf \(destination).new \(destination).bak
    if cp -R \(source) \(destination).new; then
      if mv \(destination) \(destination).bak && mv \(destination).new \(destination); then
        rm -rf \(destination).bak
        open -n \(destination)
      else
        rm -rf \(destination) \(destination).new 2>/dev/null
        if [ -d \(destination).bak ]; then
          mv \(destination).bak \(destination) 2>/dev/null
        fi
        open -n \(destination) 2>/dev/null
      fi
    else
      rm -rf \(destination).new 2>/dev/null
      open -n \(destination) 2>/dev/null
    fi
    rm -rf \(temporary)
    """
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/bin/sh")
    process.arguments = ["-c", script]
    try process.run()
  }
}

enum AppUpdateInstallError: LocalizedError {
  case notWritable(String)
  case checksumMismatch(expected: String, actual: String)
  case badArchive
  case signatureInvalid

  var errorDescription: String? {
    switch self {
    case .notWritable(let path):
      return String(format: NSLocalizedString("No permission to write to the app folder: %@. Download and replace it manually.", comment: "Update install error"), path)
    case .checksumMismatch(let expected, let actual):
      return String(format: NSLocalizedString("SHA-256 verification failed (expected %@…, got %@…); installation aborted.", comment: "Update install error"), String(expected.prefix(12)), String(actual.prefix(12)))
    case .badArchive:
      return NSLocalizedString("The installer archive could not be extracted or contains unexpected contents.", comment: "Update install error")
    case .signatureInvalid:
      return NSLocalizedString("Code signature verification failed; installation aborted.", comment: "Update install error")
    }
  }
}
