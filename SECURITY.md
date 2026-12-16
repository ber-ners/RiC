# Security Policy / 安全政策

## Supported versions / 支持版本

| Version | Supported / 是否支持 |
| --- | --- |
| v0.2.x (including v0.2.2) | Yes / 是 |
| v0.1.x and earlier / 更早版本 | No — please upgrade / 否，请升级 |

## Reporting a vulnerability / 报告漏洞

Please **do not open a public issue** for a security vulnerability. Instead:

请勿通过公开 issue 报告安全漏洞。请改用以下方式：

1. Use GitHub's private **"Report a vulnerability"** button on the repository's **Security** tab (a private security advisory), or contact the maintainers through the contact channel listed on the project page.
   使用仓库 **Security** 标签页中的 **"Report a vulnerability"** 私有通道提交安全公告，或通过项目页面列出的维护者联系方式联系。
2. Include: affected version/commit, a description and impact, step-by-step reproduction, and a proof of concept if available.
   请提供：受影响版本或 commit、问题描述与影响、复现步骤，如有可能请附概念验证。
3. We aim to acknowledge within 7 days and will coordinate disclosure with you before any public fix. Please give us a reasonable window to patch before publishing details.
   我们力争在 7 天内确认收到，并在公开修复前与你协调披露时间；请在发布细节前留出合理的修复窗口。

Please do not exploit a vulnerability against other users, and do not include real personal data or API keys in a report.

请不要利用漏洞攻击其他用户，也不要在报告中包含真实个人数据或 API 密钥。

## Security boundary / 安全边界

- **Local-first by design.** Capture, lexicon matching, and FSRS review run locally. RiC has no account, no server-side storage, and no bundled telemetry. See [PRIVACY.md](PRIVACY.md) for the full data inventory.
  **本地优先。** 收录、词库匹配与 FSRS 复习均在本地完成；RiC 没有账号、服务端存储或内置遥测。完整数据清单见 [PRIVACY.md](PRIVACY.md)。
- **Permissions.** RiC uses macOS Accessibility when you press `⌘⇧L`, and also performs a read-only Accessibility context probe (`probeContextSentence`) when a passive clipboard copy arrives while Accessibility is authorized, to read selected text, its surrounding sentence, and the source window title; it may synthesize `⌘C` and restore the clipboard when Accessibility cannot expose text during `⌘⇧L`. **Clipboard Monitoring** is enabled by default in **Settings → Capture** and polls `NSPasteboard` `changeCount` for plain-text copies (excluding internal fallback copies during `⌘C` fallback/restore, RiC's own copies, cross-switch changes involving excluded apps, and configurable sensitive/ignored UTI types), attributing copies to the sampled foreground app (`NSWorkspace.shared.frontmostApplication`). macOS TCC is the enforcement boundary for Accessibility — revoking permission immediately stops Accessibility reads, and disabling Clipboard Monitoring stops pasteboard polling.
  **权限。** RiC 在你按下 `⌘⇧L` 时使用辅助功能，并在已授予辅助功能权限的前提下，对到达的被动剪贴板复制执行只读上下文探测（`probeContextSentence`），以读取选中文本、所在原句和来源窗口标题；`⌘⇧L` 时若辅助功能无法读取文本，可能合成 `⌘C` 并恢复剪贴板。「剪贴板监听」在「设置 → 捕获」默认开启，轮询 `NSPasteboard` 的 `changeCount` 以捕获纯文本复制（自动排除 `⌘C` 回退/恢复期间的内部复制、RiC 自身复制、涉及已排除应用的跨切换变化及可配置的敏感/豁免 UTI 类型），并依据采样到的前台应用进行近似来源归因。macOS 的 TCC 是辅助功能的强制边界——撤销授权会立即停止辅助功能读取，关闭「剪贴板监听」会立即停止剪贴板轮询。
- **Secrets.** The optional DeepSeek API key is stored in the macOS Keychain with `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` and is sent only as an `Authorization` header to the endpoint **you configure** (default `https://api.deepseek.com`).
  **密钥。** 可选的 DeepSeek API 密钥以 `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` 级别保存在 macOS 钥匙串中，仅作为 `Authorization` 头发送至**你配置的**接口（默认 `https://api.deepseek.com`）。
- **Third-party endpoints.** Pointing the base URL at another host means your text and key are exposed to that endpoint's operator. RiC therefore accepts only `https://` URLs for non-local hosts; plain `http://` is rejected unless the host is `localhost`, `127.0.0.1` or `::1` (for local development). RiC cannot control a third-party service's retention or security practices.
  **第三方接口。** 将接口地址指向其他主机意味着你的文本与密钥会暴露给该接口运营方。因此 RiC 对非本地主机仅接受 `https://`；明文 `http://` 会被拒绝，除非主机是 `localhost`、`127.0.0.1` 或 `::1`（用于本地开发）。RiC 无法控制第三方服务的留存与安全实践。
- **Local storage.** `Learning.sqlite` and `Lexicon.sqlite` under `~/Library/Application Support/LexiContext/` are **not encrypted at rest**; anyone with access to your macOS user account or backups can read them. Use FileVault and appropriate file permissions if this matters to you.
  **本地存储。** `~/Library/Application Support/LexiContext/` 下的 `Learning.sqlite` 与 `Lexicon.sqlite` **未做静态加密**；能访问你的 macOS 账户或备份的人可以读取它们。如有需要，请启用 FileVault 并妥善设置文件权限。
- **Release integrity.** Every release is produced by [`.github/workflows/release.yml`](.github/workflows/release.yml) on `macos-26` from a validated `vX.Y.Z` tag: the tag must match the app target's Release `MARKETING_VERSION` and resolve to the exact tested commit, already-published releases are immutable, and release runs are serialized. Each ships with `SHA256SUMS.txt`; verify downloads with `shasum -a 256 -c SHA256SUMS.txt` before opening them. The checksums travel through the same HTTPS GitHub Releases channel as the artifacts, so they detect corruption rather than independently prove authenticity — authenticity rests on the HTTPS release channel and a stable signing identity (Developer ID with notarization when configured; otherwise the self-signed `RiC Code Signing` certificate, which does not satisfy Gatekeeper).
  **发布完整性。** 每个版本都由 [`release.yml`](.github/workflows/release.yml) 在 `macos-26` 上基于经过校验的 `vX.Y.Z` tag 构建：tag 必须与 app target 的 Release `MARKETING_VERSION` 一致、指向本次测试的同一 commit；已正式发布的 Release 不可覆盖，发布任务全局串行。每个版本附带 `SHA256SUMS.txt`，打开前请用 `shasum -a 256 -c SHA256SUMS.txt` 校验。校验清单与产物通过同一 HTTPS GitHub Releases 通道分发，因此它只能发现损坏，不能独立证明真实性；真实性依赖 HTTPS 发布通道与固定签名身份（配置时优先 Developer ID 签名与公证，否则使用自签 `RiC Code Signing` 证书；自签不满足 Gatekeeper 要求）。
- **Update checks.** RiC reads `https://api.github.com/repos/ber-ners/LexiContext/releases/latest` over HTTPS. Checking is off by default and runs only when you press "Check for Updates", or when you explicitly enable launch/daily/weekly checking in Settings → Version & Update. On HTTP 403 or `X-RateLimit-Remaining: 0`, RiC honours `Retry-After` / `X-RateLimit-Reset` with a local cooldown and does not repeat requests. No mirror or third-party update server exists.
  **更新检查。** RiC 通过 HTTPS 读取 `https://api.github.com/repos/ber-ners/LexiContext/releases/latest`。默认不检查；只有你点击「检查更新」，或在设置中显式开启启动时 / 每天 / 每周检查时才运行。遇到 HTTP 403 或 `X-RateLimit-Remaining: 0` 时，RiC 按 `Retry-After` / `X-RateLimit-Reset` 设置本地冷却，不会重复请求。不存在镜像或第三方更新服务器。
- **Update trust.** Only the GitHub Release is authoritative. The `tag_name` is restricted to digits and dots before being spliced into a URL; the installer name is derived from that validated tag; download URLs inside release JSON are ignored. A `.zip` is auto-installed only when its SHA-256 matches the `digest` published by that same GitHub release **and** the extracted app passes macOS code-signature validation (pinned to this app's designated requirement for stable-signed builds). Without a published digest RiC can tell you a version exists but will only open the download page. Download size is capped at 256 MB, enforced **while streaming** (so an oversized response is aborted early rather than first written to disk), and a mismatch aborts installation.
  **更新信任。** 只有 GitHub Release 是权威来源。`tag_name` 在拼进 URL 前被限制为数字和点；安装包名由校验过的 tag 推导；Release JSON 里的下载地址一律忽略。只有当 `.zip` 的 SHA-256 与同一 GitHub Release 公布的 `digest` 一致，**且**解压后的 app 通过 macOS 代码签名校验（稳定签名版本还会 pin 到当前 app 的 designated requirement）时才会自动安装。没有公布 digest 时，RiC 只会提示有新版本并打开下载页。下载大小上限 256 MB，并在**流式下载过程中**强制执行（超大响应会被提前中止，而非先完整写入磁盘）；摘要不符即中止安装。
- **No privilege escalation.** If the app's install folder is not writable, RiC offers a manual download-and-replace path instead of requesting an administrator password.
  **不提权。** 当应用所在目录不可写时，RiC 提供手动下载替换方案，不会请求管理员密码。
- **Signing, identity modes and notarization.** Releases require a usable signing certificate by default. `MACOS_SIGN_P12_BASE64` / `MACOS_SIGN_P12_PASSWORD` are imported into a temporary keychain; the workflow prefers a `Developer ID Application:` identity (`SIGNING_MODE=developer_id`) and falls back to the project self-signed `RiC Code Signing` identity (`SIGNING_MODE=self_signed`). The self-signed lookup deliberately omits `-v` from `security find-identity`, because `-v` hides identities not trusted by the system; the temporary keychain is imported with `-A` so `codesign` can use the identity. `developer_id` signs the app, signs the DMG with `--timestamp`, and notarizes / staples / validates with `spctl` when `APPLE_NOTARY_KEY_BASE64`, `APPLE_NOTARY_KEY_ID` and `APPLE_NOTARY_ISSUER_ID` are set (missing notary secrets emit a `::warning::`). `self_signed` signs the app and DMG without `--timestamp` and is **never** submitted to Apple notarization, even if notary secrets exist. Partial credentials, a failed import or no matching identity fails the release; only an explicit `allow_adhoc` dispatch input (default `false`) permits `SIGNING_MODE=adhoc` when no certificate is available — tag pushes and default dispatches never fall back silently. The temporary `.p12`, keychain and notary key are removed and the original keychain search list is restored on every run. Generate the self-signed certificate locally with `bash scripts/create-macos-signing-cert.sh`; keep its `.p12`, password and base64 out of the repository. Self-signed and ad-hoc builds do not satisfy Gatekeeper and may require re-authorizing Accessibility after an update.
  **签名、身份模式与公证。** 发布版本默认要求存在可用的签名证书。`MACOS_SIGN_P12_BASE64` / `MACOS_SIGN_P12_PASSWORD` 被导入临时钥匙串后，工作流优先选用 `Developer ID Application:` 身份（`SIGNING_MODE=developer_id`），其次回退到项目自签证书 `RiC Code Signing`（`SIGNING_MODE=self_signed`）。查找自签身份时特意不加 `security find-identity -v`，因为 `-v` 会过滤掉未被系统信任的身份；临时钥匙串以 `-A` 导入，确保 `codesign` 能使用该身份。`developer_id` 签 App、带 `--timestamp` 签 DMG，并在配置 `APPLE_NOTARY_KEY_BASE64`、`APPLE_NOTARY_KEY_ID`、`APPLE_NOTARY_ISSUER_ID` 后公证、装订并用 `spctl` 校验（缺少公证密钥时发出 `::warning::`）；`self_signed` 签 App 与 DMG 时不加 `--timestamp`，**即使配置了公证密钥也不会送 Apple 公证**。凭据只配其一、导入失败或找不到匹配身份都会直接失败；只有显式开启 `allow_adhoc`（默认 `false`）才允许在无证书时使用 `SIGNING_MODE=adhoc`，tag push 与默认手动触发绝不静默回退。每次运行结束都会删除临时 `.p12`、钥匙串与公证密钥并恢复原有钥匙串搜索列表。可用 `bash scripts/create-macos-signing-cert.sh` 在本地生成自签证书；其 `.p12`、密码与 base64 均不得提交到仓库。自签与 ad-hoc 构建不满足 Gatekeeper 要求，更新后可能需要重新授权辅助功能。
- **UI-only preferences.** The removed interface layout switcher (standard/compact) had no security impact and never left the device; RiC now always uses the standard layout.
  **仅界面偏好。** 已移除的界面布局切换器（标准 / 紧凑）不涉及安全边界，数据也从未离开本机；RiC 现固定使用标准布局。
- **Optional local MCP server.** The standalone `ric-mcp/` package is not bundled with the app. It opens `Learning.sqlite` and `Lexicon.sqlite` only with `SQLITE_OPEN_READONLY`, has no network or Keychain access, and writes nothing. Its read-only tools can return captured context and study history into the MCP client's model session, so configure it only in clients you trust and grant file access to `~/Library/Application Support/LexiContext/` only for that purpose. See `ric-mcp/README.md`.
  **可选的本地 MCP 服务。** 独立的 `ric-mcp/` 包不随应用分发；它只以 `SQLITE_OPEN_READONLY` 打开两个数据库，不访问网络或钥匙串，也不写入任何数据。其只读工具会把收录语境与学习历史返回给 MCP 客户端的模型会话，因此只应在可信客户端中配置，并仅为该用途授予对 `~/Library/Application Support/LexiContext/` 的文件访问权限。详见 `ric-mcp/README.md`。
- **Third-party components.** RiC derives from Maccy and bundles ECDICT-based lexicons; see [THIRD_PARTY_NOTICES.txt](THIRD_PARTY_NOTICES.txt) and [LICENSE](LICENSE).
  **第三方组件。** RiC 基于 Maccy，并内置基于 ECDICT 的词库；见 [THIRD_PARTY_NOTICES.txt](THIRD_PARTY_NOTICES.txt) 与 [LICENSE](LICENSE)。

## Out of scope / 不在范围内

- Vulnerabilities in macOS itself, in the upstream Maccy app, or in third-party AI providers.
  macOS 本身、上游 Maccy 或第三方 AI 服务商的漏洞。
- Issues caused by a user-configured endpoint, a compromised local machine, or sharing an account/key with untrusted parties.
  由用户自行配置的接口、本机已被入侵、或与不可信方共享账户/密钥引发的问题。
- Feature requests and non-security bugs — please use the issue templates instead.
  功能请求与非安全类 bug，请使用 issue 模板提交。
