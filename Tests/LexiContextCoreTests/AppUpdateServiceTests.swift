import Foundation
import Testing
@testable import LexiContextCore

@Suite("App Update Service Tests")
struct AppUpdateServiceTests {
  @Test func semanticVersionParsingAndComparison() {
    #expect(SemanticVersion.parse("v0.2.1") == SemanticVersion(major: 0, minor: 2, patch: 1))
    #expect(SemanticVersion.parse("0.3.0") == SemanticVersion(major: 0, minor: 3, patch: 0))
    #expect(SemanticVersion.parse("1.2") == SemanticVersion(major: 1, minor: 2, patch: 0))
    #expect(SemanticVersion.parse("V1.2.3-beta.2")?.prerelease == "beta.2")
    #expect(SemanticVersion.parse("1.0.0+build.5") == SemanticVersion(major: 1))
    #expect(SemanticVersion.parse("v0.2.1")?.displayString == "0.2.1")
    #expect(SemanticVersion.parse("abc") == nil)
    #expect(SemanticVersion.parse("") == nil)
    #expect(SemanticVersion.parse("1..2") == nil)
    #expect(SemanticVersion.parse("v1.-2.0") == nil)

    #expect(SemanticVersion(major: 0, minor: 2, patch: 1) < SemanticVersion(major: 0, minor: 3, patch: 0))
    #expect(SemanticVersion(major: 1) > SemanticVersion(major: 0, minor: 9, patch: 9))
    #expect(SemanticVersion(major: 1, minor: 0, patch: 0, prerelease: "beta.1") < SemanticVersion(major: 1))
    #expect((SemanticVersion(major: 1, minor: 0, patch: 0, prerelease: "beta.2")
      > SemanticVersion(major: 1, minor: 0, patch: 0, prerelease: "beta.10")) == false)
    #expect(SemanticVersion(major: 1, minor: 0, patch: 0, prerelease: "beta.2")
      < SemanticVersion(major: 1, minor: 0, patch: 0, prerelease: "beta.10"))
  }

  @Test func releaseParsingHandlesGitHubPayload() throws {
    let json = """
    {
      "tag_name": "v0.3.0",
      "body": "## 新增\\n- 应用内更新检查",
      "html_url": "https://github.com/ber-ners/LexiContext/releases/tag/v0.3.0",
      "published_at": "2026-11-20T08:00:00Z",
      "assets": [
        {
          "name": "RiC-0.3.0.dmg",
          "browser_download_url": "https://example.test/RiC-0.3.0.dmg",
          "size": 123,
          "content_type": "application/x-apple-diskimage"
        },
        {
          "name": "SHA256SUMS.txt",
          "browser_download_url": "https://example.test/SHA256SUMS.txt",
          "size": 100
        },
        {
          "name": "source-code.zip",
          "browser_download_url": null
        }
      ]
    }
    """
    let release = try ReleaseParser.parse(Data(json.utf8))
    #expect(release.tagName == "v0.3.0")
    #expect(release.version == SemanticVersion(major: 0, minor: 3, patch: 0))
    #expect(release.notes?.contains("应用内更新检查") == true)
    #expect(release.htmlURL?.lastPathComponent == "v0.3.0")
    #expect(release.assets.count == 2)
    #expect(release.preferredInstallerAsset?.name == "RiC-0.3.0.dmg")
    #expect(release.checksumsAsset?.name == "SHA256SUMS.txt")
  }

  @Test func releaseParsingReportsInvalidPayload() {
    #expect(throws: AppUpdateError.self) {
      try ReleaseParser.parse(Data(#"{"assets": [], "tag_name": ""}"#.utf8))
    }
    #expect(throws: AppUpdateError.self) {
      try ReleaseParser.parse(Data("not json".utf8))
    }
  }

  @Test func sha256VerificationAndChecksumManifest() {
    let data = Data("RiC installer payload".utf8)
    let digest = ChecksumVerifier.sha256Hex(data)
    #expect(digest.count == 64)
    #expect(ChecksumVerifier.isValidSHA256Hex(digest))
    #expect(ChecksumVerifier.verify(data, matches: digest.uppercased()))
    #expect(!ChecksumVerifier.verify(Data("tampered".utf8), matches: digest))
    #expect(!ChecksumVerifier.isValidSHA256Hex("abc"))
    #expect(!ChecksumVerifier.isValidSHA256Hex(String(repeating: "z", count: 64)))

    let manifestText = """
    # release checksums
    \(digest)  RiC-0.3.0.dmg
    \(digest.uppercased()) *nested/RiC-0.3.0.zip
    invalid  broken.dmg
    """
    let manifest = SHA256ChecksumManifest.parse(manifestText)
    #expect(manifest.digest(for: "RiC-0.3.0.dmg") == digest)
    #expect(manifest.digest(for: "RiC-0.3.0.zip") == digest)
    #expect(manifest.digest(for: "broken.dmg") == nil)

    #expect(
      AssetVerification.verify(assetName: "RiC-0.3.0.dmg", data: data, manifest: manifest)
        == .verified(digest: digest)
    )
    #expect(
      AssetVerification.verify(assetName: "RiC-0.3.0.dmg", data: Data("tampered".utf8), manifest: manifest)
        == .mismatch(expected: digest, actual: ChecksumVerifier.sha256Hex(Data("tampered".utf8)))
    )
    #expect(
      AssetVerification.verify(assetName: "unknown.dmg", data: data, manifest: manifest)
        == .checksumUnavailable
    )
    #expect(
      AssetVerification.verify(assetName: "RiC-0.3.0.dmg", data: data, manifest: nil)
        == .checksumUnavailable
    )
  }

  @Test func streamingFileVerificationMatchesInMemoryDigest() throws {
    let payload = Data("RiC installer payload for streaming verification".utf8)
    let expected = ChecksumVerifier.sha256Hex(payload)
    let tempURL = FileManager.default.temporaryDirectory
      .appendingPathComponent("RiCStreamingChecksum-\(UUID().uuidString).zip")
    defer { try? FileManager.default.removeItem(at: tempURL) }
    try payload.write(to: tempURL)

    #expect(try ChecksumVerifier.sha256HexOfFile(at: tempURL) == expected)
    #expect(try ChecksumVerifier.verifyFile(at: tempURL, matches: expected.uppercased()))
    #expect(try ChecksumVerifier.verifyFile(at: tempURL, matches: expected) == true)
    #expect(try ChecksumVerifier.verifyFile(at: tempURL, matches: String(repeating: "0", count: 64)) == false)
    // 非法摘要串不读文件也应返回 false。
    #expect(try ChecksumVerifier.verifyFile(at: tempURL, matches: "abc") == false)
  }

  @Test func streamingFileVerificationHandlesMultipleChunks() throws {
    // 2.5 MB 超过 1 MB 分块大小，确保 sha256HexOfFile 走多轮增量读取而非一次性读完。
    let chunk = Data((0..<65_536).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ 7) })
    var payload = Data(capacity: 2_500_000)
    for _ in 0..<38 { payload.append(chunk) }
    payload.append(chunk.prefix(2_500_000 - 38 * 65_536))
    #expect(payload.count == 2_500_000)

    let expected = ChecksumVerifier.sha256Hex(payload)
    let tempURL = FileManager.default.temporaryDirectory
      .appendingPathComponent("RiCMultiChunkChecksum-\(UUID().uuidString).zip")
    defer { try? FileManager.default.removeItem(at: tempURL) }
    try payload.write(to: tempURL)

    #expect(try ChecksumVerifier.sha256HexOfFile(at: tempURL) == expected)
    #expect(try ChecksumVerifier.verifyFile(at: tempURL, matches: expected))
  }

  @Test func strictVersionTagRejectsURLInjection() {
    #expect(UpdateTrustResolver.isSafeVersionTag("v0.3.0"))
    #expect(UpdateTrustResolver.isSafeVersionTag("1.2"))
    #expect(UpdateTrustResolver.isSafeVersionTag("v10.20.30.40"))
    #expect(!UpdateTrustResolver.isSafeVersionTag("v1.2/../evil"))
    #expect(!UpdateTrustResolver.isSafeVersionTag("v1.2?x=1"))
    #expect(!UpdateTrustResolver.isSafeVersionTag("v1.2.3-beta"))
    #expect(!UpdateTrustResolver.isSafeVersionTag("v1"))
    #expect(!UpdateTrustResolver.isSafeVersionTag(""))
    #expect(UpdateTrustResolver.installerAssetName(for: "v0.3.0") == "RiC-v0.3.0.zip")
    #expect(UpdateTrustResolver.installerAssetName(for: "v1.2/../evil") == nil)
  }

  @Test func trustResolverIgnoresJSONURLsAndNormalizesDigest() throws {
    let json = """
    {
      "tag_name": "v0.3.0",
      "body": "release notes",
      "html_url": "https://evil.example/releases/tag/v0.3.0",
      "assets": [
        {
          "name": "RiC-v0.3.0.zip",
          "browser_download_url": "https://evil.example/evil.zip",
          "digest": "SHA256:0DCE29D2B7B8145E3CEF456D70A8539F500B4A50DFD7A7389E2B6A4532E0E8BE"
        }
      ]
    }
    """
    let release = try ReleaseParser.parse(Data(json.utf8))
    let trust = try #require(UpdateTrustResolver.resolve(release: release))
    #expect(trust.canAutoInstall)
    #expect(trust.sha256 == "0dce29d2b7b8145e3cef456d70a8539f500b4a50dfd7a7389e2b6a4532e0e8be")
    #expect(trust.assetName == "RiC-v0.3.0.zip")
    #expect(trust.downloadURL?.absoluteString == "https://github.com/ber-ners/LexiContext/releases/download/v0.3.0/RiC-v0.3.0.zip")
    #expect(trust.pageURL.absoluteString == "https://github.com/ber-ners/LexiContext/releases/tag/v0.3.0")
  }

  /// 使用线上真实发布的 tag / 资产名 / digest 作为回归夹具，防止发布命名漂移。
  @Test func publishedReleaseNamingMatchesTrustResolver() throws {
    let json = """
    {
      "tag_name": "v0.2.2",
      "assets": [{
        "name": "RiC-v0.2.2.zip",
        "browser_download_url": "https://evil.example/RiC-v0.2.2.zip",
        "digest": "sha256:cb7d01aee1f2f1eb3ce218def05cba2edf935532fcfcff3cc5a2206b88b8de69"
      }]
    }
    """
    let release = try ReleaseParser.parse(Data(json.utf8))
    let trust = try #require(UpdateTrustResolver.resolve(release: release))
    #expect(trust.canAutoInstall)
    #expect(trust.assetName == "RiC-v0.2.2.zip")
    #expect(trust.downloadURL?.absoluteString == "https://github.com/ber-ners/LexiContext/releases/download/v0.2.2/RiC-v0.2.2.zip")
  }

  @Test func missingDigestIsNotifyOnly() throws {
    let json = """
    {"tag_name": "v0.3.0", "assets": [{"name": "RiC-v0.3.0.zip", "digest": null}]}
    """
    let release = try ReleaseParser.parse(Data(json.utf8))
    let trust = try #require(UpdateTrustResolver.resolve(release: release))
    #expect(!trust.canAutoInstall)
    #expect(trust.sha256 == nil)
    #expect(trust.downloadURL == nil)
    #expect(trust.tag == "v0.3.0")
  }

  @Test func unsafeTagIsRejectedEntirely() throws {
    let json = """
    {"tag_name": "v1.2/../evil", "assets": []}
    """
    let release = try ReleaseParser.parse(Data(json.utf8))
    #expect(UpdateTrustResolver.resolve(release: release) == nil)
  }

  @Test func downloadSizeBoundsAreEnforced() {
    let maxBytes: Int64 = 256 * 1024 * 1024
    #expect(!AppUpdateService.isValidDownloadSize(0, maxBytes: maxBytes))
    #expect(!AppUpdateService.isValidDownloadSize(50_000, maxBytes: maxBytes))
    #expect(AppUpdateService.isValidDownloadSize(50_001, maxBytes: maxBytes))
    #expect(AppUpdateService.isValidDownloadSize(maxBytes, maxBytes: maxBytes))
    #expect(!AppUpdateService.isValidDownloadSize(maxBytes + 1, maxBytes: maxBytes))
    // 自定义上限同样生效
    #expect(AppUpdateService.isValidDownloadSize(60_000, maxBytes: 60_000))
    #expect(!AppUpdateService.isValidDownloadSize(60_001, maxBytes: 60_000))
  }

  @Test func rateLimitErrorHasClearMessage() {
    let error = AppUpdateError.rateLimited(resetDate: nil)
    #expect(error.localizedDescription.contains("403"))
  }

  @Test func releaseNotesAreRenderedAsCleanPlainText() {
    let raw = """
    RiC v0.2.2 **自动构建产物**。

    校验方法：下载后与 `SHA256SUMS.txt` 放在同一目录，运行 `shasum -a 256 -c SHA256SUMS.txt`。

    **Full Changelog**: https://github.com/ber-ners/LexiContext/commits/v0.2.2
    """
    let notes = ReleaseNotesFormatter.plainText(from: raw)
    #expect(notes == "RiC v0.2.2 自动构建产物。\n\n校验方法：下载后与 SHA256SUMS.txt 放在同一目录，运行 shasum -a 256 -c SHA256SUMS.txt。")
    #expect(!notes.contains("**"))
    #expect(!notes.contains("`"))
    #expect(!notes.contains("Full Changelog"))
    #expect(ReleaseNotesFormatter.plainText(from: nil).isEmpty)

    let markdown = """
    ## 新增
    - 应用内**更新**检查
    - [文档](https://example.test)
    ## What's Changed
    - 已被自动生成的段落
    """
    #expect(ReleaseNotesFormatter.plainText(from: markdown) == "新增\n- 应用内更新检查\n- 文档")
  }

  @Test func updateAvailabilityAvoidsStalePrompts() {
    let installed = SemanticVersion(major: 0, minor: 2, patch: 1)
    let older = AppRelease(tagName: "v0.2.0")
    let same = AppRelease(tagName: "v0.2.1")
    let newer = AppRelease(tagName: "v0.3.0")

    #expect(UpdateAvailability.evaluate(latest: newer, installed: installed) == .updateAvailable(newer))
    #expect(UpdateAvailability.evaluate(latest: same, installed: installed) == .upToDate)
    #expect(UpdateAvailability.evaluate(latest: older, installed: installed) == .installedNewer)
    #expect(UpdateAvailability.evaluate(latest: nil, installed: installed) == .upToDate)
    #expect(UpdateAvailability.evaluate(latest: AppRelease(tagName: "invalid-tag"), installed: installed) == .upToDate)
  }
}
