import CryptoKit
import Foundation

// MARK: - Semantic Version

/// 轻量语义化版本：支持 `v0.2.1`、`0.3.0`、`1.2` 及 `-beta.1` 预发布后缀。
nonisolated public struct SemanticVersion: Sendable, Equatable, Comparable {
  public let major: Int
  public let minor: Int
  public let patch: Int
  public let prerelease: String?

  public init(major: Int, minor: Int = 0, patch: Int = 0, prerelease: String? = nil) {
    self.major = max(0, major)
    self.minor = max(0, minor)
    self.patch = max(0, patch)
    let trimmed = prerelease?.trimmingCharacters(in: .whitespacesAndNewlines)
    self.prerelease = (trimmed?.isEmpty == false) ? trimmed : nil
  }

  public var displayString: String {
    let base = "\(major).\(minor).\(patch)"
    return prerelease.map { "\(base)-\($0)" } ?? base
  }

  public static func parse(_ raw: String) -> SemanticVersion? {
    var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { return nil }
    if text.hasPrefix("v") || text.hasPrefix("V") {
      text.removeFirst()
    }
    // 构建元数据（+build）不参与版本先后比较。
    if let plus = text.firstIndex(of: "+") {
      text = String(text[..<plus])
    }
    var prerelease: String? = nil
    if let dash = text.firstIndex(of: "-") {
      prerelease = String(text[text.index(after: dash)...])
      text = String(text[..<dash])
    }
    let parts = text.split(separator: ".", omittingEmptySubsequences: false)
    guard (1...3).contains(parts.count) else { return nil }
    let numbers = parts.compactMap { Int($0) }
    guard numbers.count == parts.count, numbers.allSatisfy({ $0 >= 0 }) else { return nil }
    return SemanticVersion(
      major: numbers[0],
      minor: numbers.count > 1 ? numbers[1] : 0,
      patch: numbers.count > 2 ? numbers[2] : 0,
      prerelease: prerelease
    )
  }

  public static func < (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
    let left = (lhs.major, lhs.minor, lhs.patch)
    let right = (rhs.major, rhs.minor, rhs.patch)
    if left != right { return left < right }
    switch (lhs.prerelease, rhs.prerelease) {
    case (nil, nil):
      return false
    case (nil, .some):
      return false // 正式版高于同版本号的预发布版
    case (.some, nil):
      return true
    case let (.some(a), .some(b)):
      return a.compare(b, options: .numeric) == .orderedAscending
    }
  }
}

// MARK: - GitHub Release Model

nonisolated public struct AppReleaseAsset: Sendable, Equatable {
  public let name: String
  public let downloadURL: URL
  public let sizeBytes: Int64?
  public let mediaType: String?
  /// GitHub REST API 公布的摘要，形如 `sha256:<64 hex>`；JSON 内的下载 URL 一律不信任。
  public let digest: String?

  public init(
    name: String,
    downloadURL: URL,
    sizeBytes: Int64? = nil,
    mediaType: String? = nil,
    digest: String? = nil
  ) {
    self.name = name
    self.downloadURL = downloadURL
    self.sizeBytes = sizeBytes
    self.mediaType = mediaType
    self.digest = digest
  }
}

nonisolated public struct AppRelease: Sendable, Equatable {
  public let tagName: String
  public let version: SemanticVersion?
  public let notes: String?
  public let htmlURL: URL?
  public let publishedAt: Date?
  public let assets: [AppReleaseAsset]

  public init(
    tagName: String,
    version: SemanticVersion? = nil,
    notes: String? = nil,
    htmlURL: URL? = nil,
    publishedAt: Date? = nil,
    assets: [AppReleaseAsset] = []
  ) {
    self.tagName = tagName
    self.version = version ?? SemanticVersion.parse(tagName)
    self.notes = notes
    self.htmlURL = htmlURL
    self.publishedAt = publishedAt
    self.assets = assets
  }

  /// 设置卡片展示用的纯文本更新说明：已去掉 Markdown 标记与 GitHub 自动生成的变更段落。
  public var displayNotes: String {
    ReleaseNotesFormatter.plainText(from: notes)
  }

  /// 发布页附带校验清单时的资源（大小写不敏感）。
  public var checksumsAsset: AppReleaseAsset? {
    assets.first { $0.name.lowercased().hasSuffix("sha256sums.txt") }
  }

  /// 可供下载的安装包，优先 .dmg，其次 .zip。
  public var preferredInstallerAsset: AppReleaseAsset? {
    let installers = assets.filter {
      let lower = $0.name.lowercased()
      return lower.hasSuffix(".dmg") || lower.hasSuffix(".zip")
    }
    return installers.first { $0.name.lowercased().hasSuffix(".dmg") } ?? installers.first
  }
}

// MARK: - Release Parsing

nonisolated public enum ReleaseParser {
  public static func parse(_ data: Data) throws -> AppRelease {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    let payload: GitHubReleasePayload
    do {
      payload = try decoder.decode(GitHubReleasePayload.self, from: data)
    } catch {
      throw AppUpdateError.invalidReleasePayload(error.localizedDescription)
    }
    guard !payload.tagName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      throw AppUpdateError.missingTagName
    }
    let assets = payload.assets.compactMap { item -> AppReleaseAsset? in
      guard !item.name.isEmpty, let urlString = item.browserDownloadURL,
            let url = URL(string: urlString) else { return nil }
      return AppReleaseAsset(
        name: item.name,
        downloadURL: url,
        sizeBytes: item.size,
        mediaType: item.contentType,
        digest: item.digest
      )
    }
    let trimmedNotes = payload.body?.trimmingCharacters(in: .whitespacesAndNewlines)
    return AppRelease(
      tagName: payload.tagName,
      version: SemanticVersion.parse(payload.tagName),
      notes: (trimmedNotes?.isEmpty == false) ? trimmedNotes : nil,
      htmlURL: payload.htmlURL.flatMap(URL.init(string:)),
      publishedAt: payload.publishedAt,
      assets: assets
    )
  }
}

/// GitHub Release 正文是 Markdown，而设置卡片以纯文本展示。
/// 去掉强调 / 链接 / 标题标记与 GitHub 自动追加的 “Full Changelog / What's Changed”
/// 段落，避免应用内出现 `**...**` 这类原始标记和无关的样例链接。
nonisolated public enum ReleaseNotesFormatter {
  private static let autoGeneratedSectionPrefixes = [
    "**full changelog**",
    "full changelog:",
    "## what's changed",
    "## 更新记录",
    "## 更新日志"
  ]

  // 发布说明按行处理，固定正则只编译一次（此前每行都会重新编译三次）。
  private static let markdownLinkRegex = RegexCache.shared.regex(for: #"\[([^\]]+)\]\([^)]+\)"#)
  private static let markdownHeadingRegex = RegexCache.shared.regex(for: #"^\s{0,3}#{1,6}\s+"#)
  private static let markdownEmphasisRegex = RegexCache.shared.regex(for: #"[*_`~]"#)

  public static func plainText(from raw: String?) -> String {
    guard let raw else { return "" }
    var lines: [String] = []
    for rawLine in raw.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
      let line = String(rawLine).trimmingCharacters(in: .whitespaces)
      let lowercased = line.lowercased()
      if autoGeneratedSectionPrefixes.contains(where: { lowercased.hasPrefix($0) }) { break }
      let cleaned = stripMarkdown(from: line)
      if cleaned.isEmpty {
        // 段落之间只保留一个空行，避免连续空行撑高设置卡片。
        if lines.last?.isEmpty == false { lines.append("") }
      } else {
        lines.append(cleaned)
      }
    }
    return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private static func stripMarkdown(from line: String) -> String {
    var text = line
    // [标题](链接) → 标题
    if let regex = markdownLinkRegex {
      text = regex.stringByReplacingMatches(
        in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "$1"
      )
    }
    // ## 新增 → 新增
    if let regex = markdownHeadingRegex {
      text = regex.stringByReplacingMatches(
        in: text, range: NSRange(text.startIndex..., in: text), withTemplate: ""
      )
    }
    // 保留文字、去掉强调 / 行内代码 / 删除线符号
    if let regex = markdownEmphasisRegex {
      text = regex.stringByReplacingMatches(
        in: text, range: NSRange(text.startIndex..., in: text), withTemplate: ""
      )
    }
    return text.trimmingCharacters(in: .whitespaces)
  }
}

nonisolated private struct GitHubReleasePayload: Decodable {
  let tagName: String
  let body: String?
  let htmlURL: String?
  let publishedAt: Date?
  let assets: [GitHubAssetPayload]

  enum CodingKeys: String, CodingKey {
    case tagName = "tag_name"
    case body
    case htmlURL = "html_url"
    case publishedAt = "published_at"
    case assets
  }
}

nonisolated private struct GitHubAssetPayload: Decodable {
  let name: String
  let browserDownloadURL: String?
  let size: Int64?
  let contentType: String?
  let digest: String?

  enum CodingKeys: String, CodingKey {
    case name
    case browserDownloadURL = "browser_download_url"
    case size
    case contentType = "content_type"
    case digest
  }
}

// MARK: - SHA-256 Verification

nonisolated public enum ChecksumVerifier {
  /// 流式分块大小（1 MB）；峰值内存与此常量相当，与安装包大小无关。
  private static let streamingChunkSize = 1024 * 1024

  /// 返回 64 位小写十六进制摘要。
  public static func sha256Hex(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
  }

  /// 流式计算文件摘要：按固定大小分块读取并增量更新 hasher，绝不把整个文件加载进内存。
  /// 文件读取失败时抛出底层错误，不崩溃。
  public static func sha256HexOfFile(at url: URL) throws -> String {
    let handle = try FileHandle(forReadingFrom: url)
    defer { try? handle.close() }
    var hasher = SHA256()
    while true {
      guard let chunk = try handle.read(upToCount: streamingChunkSize), !chunk.isEmpty else {
        break
      }
      hasher.update(data: chunk)
    }
    return hasher.finalize().map { String(format: "%02x", $0) }.joined()
  }

  /// 流式校验文件摘要是否有效；读取失败时抛出。`expected` 非法时直接返回 false。
  public static func verifyFile(at url: URL, matches expected: String) throws -> Bool {
    guard isValidSHA256Hex(expected) else { return false }
    return try sha256HexOfFile(at: url) == expected.lowercased()
  }

  public static func isValidSHA256Hex(_ value: String) -> Bool {
    guard value.count == 64 else { return false }
    return value.utf8.allSatisfy { byte in
      (byte >= 48 && byte <= 57) || (byte >= 97 && byte <= 102) || (byte >= 65 && byte <= 70)
    }
  }

  public static func verify(_ data: Data, matches expected: String) -> Bool {
    guard isValidSHA256Hex(expected) else { return false }
    return sha256Hex(data) == expected.lowercased()
  }
}

/// 解析 GNU 风格 `SHA256SUMS.txt`：`<64 位十六进制>  <文件名>`（`*` 二进制标记也可）。
nonisolated public struct SHA256ChecksumManifest: Sendable, Equatable {
  public let entries: [String: String]

  public init(entries: [String: String] = [:]) {
    self.entries = entries
  }

  public func digest(for fileName: String) -> String? {
    if let exact = entries[fileName] { return exact }
    return entries.first(where: { $0.key.caseInsensitiveCompare(fileName) == .orderedSame })?.value
  }

  public static func parse(_ text: String) -> SHA256ChecksumManifest {
    var result: [String: String] = [:]
    for rawLine in text.split(whereSeparator: \.isNewline) {
      let line = String(rawLine).trimmingCharacters(in: .whitespaces)
      guard !line.isEmpty, !line.hasPrefix("#") else { continue }
      let pieces = line.split(
        maxSplits: 1,
        omittingEmptySubsequences: false,
        whereSeparator: \.isWhitespace
      )
      guard pieces.count == 2 else { continue }
      let digest = String(pieces[0]).trimmingCharacters(in: .whitespaces)
      guard ChecksumVerifier.isValidSHA256Hex(digest) else { continue }
      var fileName = String(pieces[1]).trimmingCharacters(in: .whitespaces)
      if fileName.hasPrefix("*") { fileName.removeFirst() }
      fileName = fileName.trimmingCharacters(in: .whitespaces)
      guard !fileName.isEmpty else { continue }
      let normalizedDigest = digest.lowercased()
      result[fileName] = normalizedDigest
      if let base = fileName.split(separator: "/").last, String(base) != fileName {
        result[String(base)] = normalizedDigest
      }
    }
    return SHA256ChecksumManifest(entries: result)
  }
}

nonisolated public enum AssetVerification: Sendable, Equatable {
  case verified(digest: String)
  case checksumUnavailable
  case mismatch(expected: String, actual: String)

  /// 有校验清单则强制比对；没有清单时返回 `.checksumUnavailable`，由 UI 提示用户去 Release 页核验。
  public static func verify(
    assetName: String,
    data: Data,
    manifest: SHA256ChecksumManifest?
  ) -> AssetVerification {
    guard let expected = manifest?.digest(for: assetName) else { return .checksumUnavailable }
    let actual = ChecksumVerifier.sha256Hex(data)
    return actual == expected.lowercased()
      ? .verified(digest: actual)
      : .mismatch(expected: expected.lowercased(), actual: actual)
  }
}

// MARK: - Update Decision

nonisolated public enum UpdateAvailability: Sendable, Equatable {
  case updateAvailable(AppRelease)
  case upToDate
  case installedNewer

  /// 仅当线上版本严格高于当前版本时提示更新，避免重复提示当前或更旧版本。
  public static func evaluate(latest: AppRelease?, installed: SemanticVersion?) -> UpdateAvailability {
    guard let latest, let installed, let remote = latest.version else { return .upToDate }
    if remote > installed { return .updateAvailable(latest) }
    if remote < installed { return .installedNewer }
    return .upToDate
  }
}

// MARK: - Update Trust

/// 由 GitHub Release 派生的可安装信息。`sha256 == nil` 表示只能通知用户，不能自动安装。
nonisolated public struct UpdateTrust: Sendable, Equatable {
  public let tag: String
  public let pageURL: URL
  public let assetName: String?
  public let downloadURL: URL?
  public let sha256: String?
  public let notes: String?

  public var canAutoInstall: Bool { sha256 != nil && downloadURL != nil }
}

/// 信任规则与 KuroCat 一致：GitHub Release 是唯一权威，下载地址由常量 + 校验过的 tag 重建。
nonisolated public enum UpdateTrustResolver {
  public static let repository = "ber-ners/LexiContext"
  public static let apiURL = URL(string: "https://api.github.com/repos/ber-ners/LexiContext/releases/latest")!
  public static let releasesPageURL = URL(string: "https://github.com/ber-ners/LexiContext/releases/latest")!

  private static let safeVersionTagRegex = RegexCache.shared.regex(for: #"^[vV]?[0-9]+(\.[0-9]+){1,3}$"#)

  /// 只允许数字和点，确保可以安全拼进 URL 路径，杜绝 `../` 与 query 注入。
  public static func isSafeVersionTag(_ tag: String) -> Bool {
    guard tag.count <= 24,
          let regex = safeVersionTagRegex,
          regex.firstMatch(in: tag, range: NSRange(tag.startIndex..., in: tag)) != nil
    else { return false }
    return true
  }

  /// 发布流水线产物为 `RiC-<TAG>.zip`，由 tag 推导，不需要固定资产名或额外后端。
  public static func installerAssetName(for tag: String) -> String? {
    guard isSafeVersionTag(tag) else { return nil }
    return "RiC-\(tag).zip"
  }

  /// tag 不合法时返回 nil；tag 合法但没有可信 digest 时返回「仅通知」的 trust。
  public static func resolve(release: AppRelease) -> UpdateTrust? {
    let tag = release.tagName
    guard isSafeVersionTag(tag),
          let pageURL = URL(string: "https://github.com/\(repository)/releases/tag/\(tag)"),
          let assetName = installerAssetName(for: tag)
    else { return nil }

    guard let asset = release.assets.first(where: { $0.name == assetName }),
          let rawDigest = asset.digest?.lowercased(),
          rawDigest.hasPrefix("sha256:"),
          ChecksumVerifier.isValidSHA256Hex(String(rawDigest.dropFirst("sha256:".count))),
          let downloadURL = URL(string: "https://github.com/\(repository)/releases/download/\(tag)/\(assetName)")
    else {
      return UpdateTrust(
        tag: tag, pageURL: pageURL, assetName: nil, downloadURL: nil,
        sha256: nil, notes: release.notes
      )
    }
    return UpdateTrust(
      tag: tag,
      pageURL: pageURL,
      assetName: assetName,
      downloadURL: downloadURL,
      sha256: String(rawDigest.dropFirst("sha256:".count)),
      notes: release.notes
    )
  }
}

// MARK: - Errors

nonisolated public enum AppUpdateError: Error, LocalizedError, Sendable {
  case invalidHTTPStatus(Int)
  case rateLimited(resetDate: Date?)
  case invalidDownloadSize(Int64)
  case invalidReleasePayload(String)
  case missingTagName
  case noInstallerAsset
  case checksumMismatch(expected: String, actual: String)

  public var errorDescription: String? {
    switch self {
    case .invalidHTTPStatus(let code):
      return "网络请求失败（HTTP \(code)）。"
    case .rateLimited:
      return "GitHub API 已达到速率限制（HTTP 403），请稍后再试。"
    case .invalidDownloadSize(let size):
      return "安装包大小异常（\(size) 字节），已拒绝下载。"
    case .invalidReleasePayload(let detail):
      return "Release 数据解析失败：\(detail)"
    case .missingTagName:
      return "Release 缺少 tag_name 字段。"
    case .noInstallerAsset:
      return "该 Release 未附带 .zip 安装包。"
    case .checksumMismatch(let expected, let actual):
      return "SHA-256 校验失败：期望 \(expected)，实际 \(actual)。请勿安装该文件。"
    }
  }
}

// MARK: - Network Service

/// GitHub Releases API 与安装包下载。纯逻辑判断均在上文，便于单元测试脱离网络。
nonisolated public enum AppUpdateService {
  public static let latestReleaseURL = UpdateTrustResolver.apiURL

  public static func fetchLatestRelease(
    from url: URL = UpdateTrustResolver.apiURL
  ) async throws -> AppRelease {
    var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
    request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
    request.setValue("RiC-App", forHTTPHeaderField: "User-Agent")
    let (data, response) = try await URLSession.shared.data(for: request)
    guard let http = response as? HTTPURLResponse else {
      throw AppUpdateError.invalidHTTPStatus(-1)
    }
    if http.statusCode == 403 {
      throw AppUpdateError.rateLimited(resetDate: rateLimitResetDate(from: http))
    }
    guard (200...299).contains(http.statusCode) else {
      throw AppUpdateError.invalidHTTPStatus(http.statusCode)
    }
    return try ReleaseParser.parse(data)
  }

  /// 下载到临时文件而非直接读入内存，并在读取前限制大小。
  ///
  /// 使用 `URLSession.bytes(for:)` 逐字节流式写入临时文件：一旦累计字节数超过 `maxBytes`
  /// 或响应头声明的 `expectedContentLength` 越界，立刻中止下载，避免无界写入磁盘。
  /// 成功时返回临时文件 URL（调用方负责移动/删除）；失败时清理已写入的部分文件。
  public static func downloadInstaller(
    from url: URL,
    maxBytes: Int64 = 256 * 1024 * 1024
  ) async throws -> URL {
    var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
    request.setValue("RiC-App", forHTTPHeaderField: "User-Agent")
    let (bytes, response) = try await URLSession.shared.bytes(for: request)
    guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
      throw AppUpdateError.invalidHTTPStatus((response as? HTTPURLResponse)?.statusCode ?? -1)
    }

    // 响应头若声明了长度，先做一次早期拒绝，避免开始写入明显越界的响应。
    let expected = http.expectedContentLength
    if expected >= 0, !isValidDownloadSize(expected, maxBytes: maxBytes) {
      throw AppUpdateError.invalidDownloadSize(expected)
    }

    let tempURL = FileManager.default.temporaryDirectory
      .appendingPathComponent("RiCUpdate-\(UUID().uuidString).zip")
    do {
      // 先创建空文件，确保失败路径中 removeItem 的目标一定存在。
      try Data().write(to: tempURL)
      let handle = try FileHandle(forWritingTo: tempURL)
      defer { try? handle.close() }

      var buffer: [UInt8] = []
      buffer.reserveCapacity(64 * 1024)
      var written: Int64 = 0

      for try await byte in bytes {
        written += 1
        guard written <= maxBytes else {
          // 超出上限即中止，不再继续消费网络流。
          throw AppUpdateError.invalidDownloadSize(written)
        }
        buffer.append(byte)
        if buffer.count >= 64 * 1024 {
          try handle.write(contentsOf: Data(buffer))
          buffer.removeAll(keepingCapacity: true)
        }
      }
      if !buffer.isEmpty {
        try handle.write(contentsOf: Data(buffer))
      }

      guard written > 50_000, written <= maxBytes else {
        throw AppUpdateError.invalidDownloadSize(written)
      }
      return tempURL
    } catch {
      try? FileManager.default.removeItem(at: tempURL)
      throw error
    }
  }

  /// 安装包大小是否落在允许区间 `(50_000, maxBytes]`。纯逻辑，便于单元测试。
  internal static func isValidDownloadSize(_ size: Int64, maxBytes: Int64) -> Bool {
    size > 50_000 && size <= maxBytes
  }

  private static func header(_ name: String, in response: HTTPURLResponse) -> String? {
    response.allHeaderFields.first {
      ($0.key as? String)?.caseInsensitiveCompare(name) == .orderedSame
    }?.value as? String
  }

  private static func rateLimitResetDate(from response: HTTPURLResponse) -> Date? {
    if let retryAfter = header("Retry-After", in: response),
       let seconds = Double(retryAfter) {
      return Date().addingTimeInterval(seconds)
    }
    if header("X-RateLimit-Remaining", in: response) == "0",
       let reset = header("X-RateLimit-Reset", in: response),
       let seconds = Double(reset) {
      return Date(timeIntervalSince1970: seconds)
    }
    return nil
  }
}
