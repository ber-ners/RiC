# Privacy Policy / 隐私政策

RiC is a local-first macOS menu bar app. This document describes exactly what data it reads, where it is stored, when it leaves the device, and how to turn each capability off. It applies to the releases built by this repository (v0.2.2 and later). RiC has no account system and no bundled telemetry.

RiC 是一款本地优先的 macOS 菜单栏应用。本文逐项说明它读取哪些数据、存放在哪里、何时会离开本机，以及如何关闭每一项能力。适用于本仓库构建的发布版本（v0.2.2 及以后）。RiC 没有账号体系，也不内置遥测。

## Data inventory / 数据清单

| Data / 数据 | Source / 来源 | Storage / 存储位置 | Leaves device? / 是否外发 |
| --- | --- | --- | --- |
| Selected text and surrounding sentence / 选中的文本与所在原句 | macOS Accessibility (read-only) / 辅助功能（只读） | `Learning.sqlite` | Only if AI enrichment is triggered or enabled / 仅在触发或开启 AI 释义时 |
| Clipboard content / 剪贴板内容 | Transiently read only in the selection-capture `⌘C` fallback / 仅在划词捕获的 `⌘C` 降级路径中临时读取 | Not kept as clipboard history; the selected text is saved as a capture / 不作为剪贴板历史保存；选中的文本会作为收录项保存 | No / 否 |
| Source app name / 来源应用名称 | Accessibility focused-element PID / 辅助功能焦点元素 | `Learning.sqlite` | Only with the enrichment request / 仅随释义请求 |
| Lexicon entries, definitions, phonetics / 词条、释义、音标 | Bundled ECDICT or files you import / 内置 ECDICT 或你导入的文件 | `Lexicon.sqlite` | No / 否 |
| FSRS state, review history, study time / FSRS 状态、复习记录、学习时长 | Generated locally / 本地生成 | `Learning.sqlite` | No / 否 |
| DeepSeek API key / API 密钥 | Entered by you in Settings / 你在设置中输入 | macOS Keychain | Only as an `Authorization` header to your configured endpoint / 仅作为请求头发往你配置的接口 |
| User preferences / 用户偏好 | Settings / 设置 | `UserDefaults` (local suite) / 本地偏好域 | No / 否 |
| Saved words, context and study data returned to a configured MCP client / 向已配置的 MCP 客户端返回收录词、语境与学习数据 | Optional local `ric-mcp` server reads the two SQLite files / 可选的本地 `ric-mcp` 服务读取这两个 SQLite 文件 | Not stored by `ric-mcp`; tool results are returned over stdio only / `ric-mcp` 不保存数据，工具结果仅通过 stdio 返回 | Only if the MCP client sends tool results to a model provider / 仅当 MCP 客户端把工具结果发给模型服务时 |

> The interface layout preference (standard vs. compact) has been removed; RiC now always uses the standard layout. It was a local `UserDefaults` setting only — no data flow or permission changed.
> 界面布局偏好（标准 / 紧凑）已移除，RiC 现固定使用标准布局。该设置原本仅保存在本地 `UserDefaults`，不涉及任何数据流或权限变化。

## 1. No passive clipboard monitoring / 不做被动剪贴板监听

- RiC does **not** poll the pasteboard and does not capture text just because you copied it. Capture only starts when you select text and press `⌘⇧L`.
  RiC **不会**轮询剪贴板，也不会因为你复制了文本就自动收录。只有选中文本并按下 `⌘⇧L` 才会触发捕获。
- The clipboard is touched only in the fallback described in section 2, where RiC temporarily copies the selection and restores the previous clipboard snapshot. No clipboard history is stored.
  剪贴板仅在下一节的降级路径中被临时读写：RiC 临时复制选区并原样还原之前的剪贴板内容，不保存任何剪贴板历史。

## 2. Accessibility selection reading / 辅助功能选区读取

- **Trigger:** only when you select text and invoke `⌘⇧L`. macOS first requires you to grant RiC **System Settings → Privacy & Security → Accessibility**.
  **触发条件：** 仅在选中文本并按下 `⌘⇧L` 时触发。需先在「系统设置 → 隐私与安全性 → 辅助功能」中授权 RiC。
- **Boundaries:** RiC reads the focused element's selected text, the surrounding sentence (when the app exposes it), and the focused window title to label the source. These reads are **read-only**; RiC does not log keystrokes, record the screen, or modify other apps' content.
  **边界：** RiC 读取焦点元素的选中文本、所在原句（当应用提供时）以及窗口标题用于标注来源。这些访问是**只读**的；不记录键盘输入、不录屏、不修改其他应用内容。
- **Clipboard fallback:** if Accessibility cannot expose the text, RiC may synthesize `⌘C`, read the new clipboard, and restore the exact previous clipboard snapshot. The fallback is skipped if the previous clipboard cannot be fully preserved or exceeds 64 MiB, and restoration is aborted if another clipboard change happened in between.
  **剪贴板回退：** 若辅助功能无法读取文本，RiC 可能合成 `⌘C`、读取新剪贴板并原样恢复之前的快照。若无法完整保存旧剪贴板或其超过 64 MiB，则跳过回退；若期间检测到其他剪贴板变化，则放弃恢复。
- **Control:** Option-click the menu bar icon to pause/resume capture, or disable active selection capture in Settings. Revoking the Accessibility permission stops these reads immediately.
  **控制：** 按住 `⌥` 点击菜单栏图标可暂停/恢复捕获，也可在设置中关闭划词捕获。撤销辅助功能权限会立即停止此类读取。

## 3. Local databases / 本地数据库

Both databases live under `~/Library/Application Support/LexiContext/` and are plain local SQLite files. They are never synced to a cloud service by RiC.

两个数据库都位于 `~/Library/Application Support/LexiContext/`，是普通的本地 SQLite 文件，RiC 不会将它们同步到任何云服务。

- **`Learning.sqlite`** — captured words/phrases/sentences, original context, source app labels, personal notes, FSRS scheduling state, review history, and study-time statistics.
  **`Learning.sqlite`** — 收录的词句与原文语境、来源应用标签、个人笔记、FSRS 排期状态、复习历史和学习时长统计。
- **`Lexicon.sqlite`** — bundled and imported lexicon entries, indexes, and import/transition metadata.
  **`Lexicon.sqlite`** — 内置与导入词库的词条、索引及导入/升级元数据。

Backups created from **Settings → Review Plan** (`Learning.sqlite.manual-*`, `pre-restore-*`, `corrupted-*`) and exported vocab/review files stay on your disk. Only you decide where to move them.

「设置 → 复习计划」中生成的备份（`Learning.sqlite.manual-*`、`pre-restore-*`、`corrupted-*`）和导出的词条/复习文件同样只保存在本机，是否转移到其他位置完全由你决定。

## 4. Keychain / 钥匙串

- The optional DeepSeek API key is stored as a generic Keychain item (service `com.lexicontext.app`, account `deepseek_api_key`) with `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`: it is not available before first unlock and is **not synced to other devices or iCloud**.
  可选的 DeepSeek API 密钥以通用钥匙串条目保存（service `com.lexicontext.app`，account `deepseek_api_key`），访问级别为 `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`：首次解锁前不可用，且**不会同步到其他设备或 iCloud**。
- The key is never written to the SQLite databases or preferences. A legacy obfuscated `.deepseek_api_key` file is migrated into the Keychain on first launch and then deleted.
  密钥不会写入 SQLite 数据库或偏好设置。旧版的混淆文件 `.deepseek_api_key` 会在首次启动时迁移到钥匙串，随后删除。
- You can change or clear the key at any time in Settings. Removing the app does not automatically remove the Keychain item; delete it manually with Keychain Access if you want it gone.
  你可以随时在设置中修改或清空密钥。卸载应用不会自动删除钥匙串条目；如需彻底移除，请在「钥匙串访问」中手动删除。

## 5. Outbound network requests / 外发网络请求

| Request / 请求 | When / 何时触发 | Endpoint / 目标 | Payload / 内容 |
| --- | --- | --- | --- |
| AI enrichment (Chat Completions POST) / AI 释义请求 | Only when you explicitly request enrichment, or when optional automatic enrichment is enabled for new unmatched captures / 仅在你主动请求释义，或开启可选的自动补充释义后收录了未匹配词条时 | Your configured base URL, default `https://api.deepseek.com` (`/v1/chat/completions`) / 你配置的接口，默认为 `https://api.deepseek.com` | The word/phrase/sentence and available context sentence, the prompt text, model name, and the API key in the `Authorization` header / 词/短语/句子与可用原句、提示词、模型名，以及放在 `Authorization` 头中的 API 密钥 |
| Connection test / 连通性测试 | Only when you press "Test" in AI settings / 仅在设置中点击「测试」时 | Same configured endpoint / 同一配置接口 | A minimal test request with the same key and endpoint / 使用相同密钥与接口的最小测试请求 |
| Manual update check / 手动检查更新 | Only when you press "Check for Updates" in Settings → Version & Update / 仅在「设置 → 版本与更新」中点击「检查更新」时 | `https://api.github.com/repos/ber-ners/LexiContext/releases/latest` (HTTPS) | No personal data — a standard GitHub API GET with an `Accept: application/vnd.github+json` header and a `RiC-App` User-Agent / 不含个人数据：标准 GitHub API GET，带 `Accept: application/vnd.github+json` 头与 `RiC-App` User-Agent |
| Automatic update check / 自动检查更新 | Only when enabled in Settings → Version & Update (default off; on launch / daily / weekly), at least one hour apart, and never during a 403 rate-limit cooldown / 仅在「设置 → 版本与更新」中开启后（默认关闭；启动时 / 每天 / 每周），至少间隔 1 小时，且 403 限流冷却期内不会发起 | Same GitHub Releases API endpoint over HTTPS / 同一 HTTPS GitHub Releases API | Same anonymous GET as above; the check interval and cooldown deadline are kept locally in `UserDefaults` / 与手动检查相同的匿名 GET；检查间隔与冷却截止时间仅保存在本地 `UserDefaults` |
| Installer download / 安装包下载 | Only after you press "Download & Verify" or "Install Update" for a newer release / 仅在发现新版本后点击「下载并校验」或「自动安装」时 | A URL rebuilt from the fixed repository, the validated version tag and the asset name — URLs inside release JSON are never used / 由固定仓库地址、校验过的版本号与资产名重新拼接的 URL，绝不采用 Release JSON 中的下载地址 | None uploaded; the `.zip` is downloaded to a temporary file, capped at 256 MB, and verified with SHA-256 against the digest published by GitHub. A verified copy may be saved to Downloads or, after a code-signature check, used to replace the app. / 不上传任何内容：`.zip` 下载到临时文件，限制 256 MB，并按 GitHub 公布的 digest 做 SHA-256 校验。校验通过后可保存到「下载」文件夹，或在签名校验后用于替换应用 |

- Requests are not blindly retried. On HTTP 403 or `X-RateLimit-Remaining: 0`, RiC reads `Retry-After` / `X-RateLimit-Reset`, skips further automatic checks until that deadline, and never repeatedly hits the API. No request carries vocabulary, clipboard, or database content.
  请求不会被盲目重试。遇到 HTTP 403 或 `X-RateLimit-Remaining: 0` 时，RiC 读取 `Retry-After` / `X-RateLimit-Reset`，在该截止时间前跳过自动检查，绝不反复请求 API。任何请求都不携带词库、剪贴板或数据库内容。
- **RiC contains no telemetry, analytics, crash reporting, or advertising SDK.** In-app automatic update checking is off by default; with your explicit setting it runs at launch, daily or weekly, and only while no rate-limit cooldown is active. Installer download happens only after you press "Download & Verify" or "Install Update". No mirror, appcast, or third-party update server is used.
  **RiC 不包含遥测、分析、崩溃上报或广告 SDK。** 应用内自动更新检查默认关闭；只有你显式开启后才会按启动时 / 每天 / 每周运行，且限流冷却期内不运行。安装包仅在点击「下载并校验」或「自动安装」后下载。不使用镜像、Appcast 或第三方更新服务器。
- All update-related traffic goes to GitHub over HTTPS: release metadata from `api.github.com` and the installer from a URL rebuilt from the fixed GitHub repository, validated tag and asset name. Opening the Release page uses your default browser. RiC never uploads your vocabulary, clipboard, or databases as part of an update check; promotional videos are hosted on the Releases page / project site instead of in the repository.
  所有与更新相关的通信都通过 HTTPS 发往 GitHub：发布元数据来自 `api.github.com`；安装包地址由固定仓库、校验过的版本号与资产名重新拼接。打开 Release 页面会调用你的默认浏览器。RiC 不会在更新检查中上传词库、剪贴板或数据库内容；宣传视频托管在 Releases 页面/项目官网，而非仓库中。

## 6. What RiC does not do / RiC 不会做的事

- No account, login, user ID, or device fingerprint. / 不需要账号、登录、用户 ID 或设备指纹。
- No screen recording, microphone, camera, or location access. / 不申请录屏、麦克风、摄像头或定位权限。
- No background upload of your vocabulary, clipboard, or databases. / 不在后台上传词库、剪贴板或数据库内容。
- No third-party analytics or advertising trackers. / 不集成第三方分析或广告追踪。

## 7. Your controls / 你的控制权

1. Option-click the menu bar icon to pause capture, or disable selection capture in Settings.
  按住 `⌥` 点击菜单栏图标暂停捕获，或在设置中关闭划词捕获。
2. Leave the AI fields empty to keep every feature fully offline; turn off automatic enrichment if you only want on-demand requests.
  AI 设置留空即可全离线使用；若只想按需请求，请关闭自动补充释义。
3. Export your data and create local backups in **Settings → Review Plan**; revoke Accessibility in System Settings at any time.
  在「设置 → 复习计划」导出数据、创建本地备份；随时可在系统设置中撤销辅助功能权限。
4. To remove RiC completely: quit the app, delete `~/Library/Application Support/LexiContext/`, and remove the Keychain item described above.
  彻底移除：退出应用，删除 `~/Library/Application Support/LexiContext/`，并删除上述钥匙串条目。

## 8. Optional local MCP server / 可选的本地 MCP 服务

- `ric-mcp/` builds a standalone stdio MCP server that you must build and configure yourself. It is not bundled with, or launched by, the RiC app.
  `ric-mcp/` 可编译为独立的 stdio MCP 服务，需要你自行构建并配置；它不随 RiC 应用分发，也不会被应用自动启动。
- It opens `Learning.sqlite` and `Lexicon.sqlite` only with `SQLITE_OPEN_READONLY` and returns read-only query results (tools/list, tools/call). It makes no network requests, uses no Keychain item, and never writes to the databases.
  它只以 `SQLITE_OPEN_READONLY` 打开这两个数据库并返回只读查询结果（`tools/list`、`tools/call`）；不发起网络请求、不读取钥匙串，也从不写数据库。
- Tool results can contain captured sentences, source app labels, source window titles and review history. They leave the device **only if your MCP client sends them to a model provider**; that is controlled by the client, not by `ric-mcp`.
  工具结果可能包含收录原句、来源应用标签、来源窗口标题与复习历史。只有**你的 MCP 客户端将其发送给模型服务**时才会离开本机，这由客户端配置决定，而非 `ric-mcp`。
- To use it, grant the client file access to `~/Library/Application Support/LexiContext/` (some clients call this "Allow full file access"), then configure the absolute binary path as described in `ric-mcp/README.md`. Remove the client entry to stop access.
  使用时需授予客户端对 `~/Library/Application Support/LexiContext/` 的文件访问权限（部分客户端称为「允许完全文件访问」），并按 `ric-mcp/README.md` 配置二进制绝对路径；删除客户端配置即可停止访问。

Questions or a privacy concern? Open an issue in this repository. If a future version adds a new data flow, this document will be updated in the same release.

如有隐私相关问题，请在本仓库提 issue。若未来版本新增数据流，本文会在同一版本中同步更新。
