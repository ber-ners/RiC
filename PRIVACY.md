# Privacy Policy / 隐私政策

RiC is a local-first macOS menu bar app. This document describes exactly what data it reads, where it is stored, when it leaves the device, and how to turn each capability off. It applies to the releases built by this repository (v0.2.2 and later). RiC has no account system and no bundled telemetry.

RiC 是一款本地优先的 macOS 菜单栏应用。本文逐项说明它读取哪些数据、存放在哪里、何时会离开本机，以及如何关闭每一项能力。适用于本仓库构建的发布版本（v0.2.2 及以后）。RiC 没有账号体系，也不内置遥测。

## Data inventory / 数据清单

| Data / 数据 | Source / 来源 | Storage / 存储位置 | Leaves device? / 是否外发 |
| --- | --- | --- | --- |
| Selected text and surrounding sentence / 选中的文本与所在原句 | macOS Accessibility (read-only) / 辅助功能（只读） | `Learning.sqlite` | Only if AI enrichment is triggered or enabled / 仅在触发或开启 AI 释义时 |
| Clipboard text you copy / 你复制的剪贴板文本 | `NSPasteboard` polling (`Clipboard Monitoring`, enabled by default), plus transient read in `⌘⇧L` `⌘C` fallback / 剪贴板轮询（开启「剪贴板监听」时，默认开启），以及 `⌘⇧L` `⌘C` 降级路径的临时读取 | Not kept as clipboard history; matched English text is saved as a capture in `Learning.sqlite` / 不作为剪贴板历史保存；命中的英文文本作为收录项保存在 `Learning.sqlite` | Only if AI enrichment is triggered or enabled / 仅在触发或开启 AI 释义时 |
| Source app name / 来源应用名称 | Accessibility focused-element PID (`⌘⇧L`) or sampled foreground app (`NSWorkspace.shared.frontmostApplication`, including on app switch) for clipboard polling / 辅助功能焦点元素 PID（`⌘⇧L`）或剪贴板轮询采样到的前台应用（含应用切换边界冲刷，`NSWorkspace.shared.frontmostApplication`） | `Learning.sqlite` | Only with the enrichment request / 仅随释义请求 |
| Lexicon entries, definitions, phonetics / 词条、释义、音标 | Bundled ECDICT or files you import / 内置 ECDICT 或你导入的文件 | `Lexicon.sqlite` | No / 否 |
| FSRS state, review history, study time / FSRS 状态、复习记录、学习时长 | Generated locally / 本地生成 | `Learning.sqlite` | No / 否 |
| DeepSeek API key / API 密钥 | Entered by you in Settings / 你在设置中输入 | macOS Keychain | Only as an `Authorization` header to your configured endpoint / 仅作为请求头发往你配置的接口 |
| User preferences / 用户偏好 | Settings / 设置 | `UserDefaults` (local suite) / 本地偏好域 | No / 否 |
| Saved words, context and study data returned to a configured MCP client / 向已配置的 MCP 客户端返回收录词、语境与学习数据 | Optional local `ric-mcp` server reads the two SQLite files / 可选的本地 `ric-mcp` 服务读取这两个 SQLite 文件 | Not stored by `ric-mcp`; tool results are returned over stdio only / `ric-mcp` 不保存数据，工具结果仅通过 stdio 返回 | Only if the MCP client sends tool results to a model provider / 仅当 MCP 客户端把工具结果发给模型服务时 |
| Vocabulary, lexicon, review and statistics data read or written by the optional `ric` CLI / 可选 `ric` CLI 读取或写入的词汇、词库、复习与统计数据 | Commands you or your agent run locally via `ric` (or a `--data-dir`/`RIC_DATA_DIR` override) / 你或你的 Agent 通过 `ric` 本地执行的命令（或 `--data-dir`/`RIC_DATA_DIR` 覆盖目录） | Same `Learning.sqlite` / `Lexicon.sqlite` under `~/Library/Application Support/LexiContext/`; CLI backups (`Learning.sqlite.manual-*`) and exports stay where you write them; `.ric-write.lock` coordinates CLI writes / 仍为 `~/Library/Application Support/LexiContext/` 下的 `Learning.sqlite` / `Lexicon.sqlite`；CLI 备份（`Learning.sqlite.manual-*`）与导出文件保存在你指定的本地位置；`.ric-write.lock` 用于串行化 CLI 写入 | Only if you or your agent runtime sends CLI output to a model provider / 仅当你或你的 Agent 运行环境把 CLI 输出发送给模型服务时 |

> The interface layout preference (standard vs. compact) has been removed; RiC now always uses the standard layout. Appearance personalization is organized as orthogonal dimensions: **appearance tone** (Dark / Light), **window background** (Translucent glass / Solid opaque) with continuous **Background Blur** (0–100%, default 80%) and **Background Opacity** (0–100%, default 95%; legacy value used only as a fallback when the new key has not been persisted and the legacy key was stored), and **theme accent** (9 presets or a custom accent), with a single Reset to Defaults action. All of these preferences (`learningVisualStyle`, `learningWindowSurface`, `learningBackgroundBlur`, `learningBackgroundTintOpacity`, `learningGlassUsesLightAppearance`, `learningAccentHex`, `learningCustomAccentEnabled`) are stored only in local `UserDefaults`; the legacy `learningBackgroundOpacity` value is read only when `learningBackgroundTintOpacity` has not been persisted and the legacy key was actually stored (when neither is stored, the default 95% is used). Reset to Defaults also resets the legacy background color keys (`learningBackgroundTintHex`, `learningBackgroundCustomTintEnabled`) to defaults; legacy keys may otherwise remain stored but are unused by the background controls. The menu-bar popover retains its own legacy opacity value. Translucent uses a single local `NSVisualEffectView` window blur plus one optional window-level neutral tint layer controlled by Background Tint Depth (0% is fully clear; higher values deepen the backdrop toward the canvas color): the sidebar, settings surfaces/cards, nested sections and shared controls layer only subtle tone-aware translucent fills (white/black at a few percent) with fine inner borders over that single window backdrop and its depth layer. The borderless integrated canvas rendering (removed hard dividers, 2pt aligned progress bars, subtle luminance differences and softened strokes) is likewise UI-only. The separate two-column Settings window (`⌘,`), the top-bar Search button/⌘F focusing the vocabulary search field via a direct state binding, statistics/settings entries, the sidebar quick-capture field, compact vocabulary list header/inline AI fill-in button, standalone Settings actions that open/activate the main window on the relevant section, and unified Day/Week/Month statistics period (including the source panel's loading indicator while range insights load and empty-state fallback on failure) are local UI behavior only: they read existing local store data already described above and add no network request or permission. These settings read no learning data and make no network request. No data flow or permission changed.
> 界面布局偏好（标准 / 紧凑）已移除，RiC 现固定使用标准布局。外观个性化按正交维度组织：**明暗基调**（深色 / 浅色）、**窗口背景**（半透明玻璃 / 纯色不透明）及连续**背景毛玻璃**（0–100%，默认 80%）与**背景不透明度**（0–100%，默认 95%，旧值仅在新键尚未持久化且旧键确有存储时作为兜底），以及**主题强调色**（9 种预设或自定义强调色），并提供统一的「恢复默认」操作。以上偏好（`learningVisualStyle`、`learningWindowSurface`、`learningBackgroundBlur`、`learningBackgroundTintOpacity`、`learningGlassUsesLightAppearance`、`learningAccentHex`、`learningCustomAccentEnabled`）仅保存在本地 `UserDefaults`；旧版 `learningBackgroundOpacity` 仅在 `learningBackgroundTintOpacity` 尚未持久化且旧键确有存储时作为兜底读取（两者均未存储时使用默认 95%）；「恢复默认」也会将遗留背景颜色键（`learningBackgroundTintHex`、`learningBackgroundCustomTintEnabled`）重置为默认值；遗留键可能仍保留存储，但背景控件不再使用；菜单栏弹窗保留其独立的旧版不透明度值。半透明仅使用本地单层 `NSVisualEffectView` 窗口模糊与一层由「背景不透明度」控制的窗口级色调层（启用自定义背景色时用其 hex，否则用明暗基调中性色；0% 完全清透，100% 完全铺满）：侧栏、设置页面/卡片、嵌套区块与共享控件仅在该层窗口背景及深度层之上叠加少量明暗感知的半透明微填充（白/黑数个百分点）与细描边，不再叠加各自实色底；无边框一体化画布渲染（移除硬分割线、2pt 对齐进度条、极微弱明度差与柔化描边）同样仅为界面行为。独立双栏设置窗口（`⌘,`）、通过状态绑定经顶栏「搜索」按钮/⌘F 聚焦词汇库搜索框、顶栏统计/设置入口、侧栏快速查词添加框、紧凑词汇列表头部与行内 AI 补全按钮、独立设置窗口中打开/激活主窗口对应分区（学习新词/复习到期词）的操作，以及统一的日/周/月统计周期（含来源面板加载区间洞察时的加载指示与失败回退空状态）均为本地界面行为：仅读取上文已说明的本地存储数据，不新增网络请求或权限。这些设置不读取任何学习数据，也不发起网络请求。不涉及任何数据流或权限变化。
>
> Review undo (`⌘Z`) in the review session operates only on local `Learning.sqlite`: it restores the pre-rating FSRS state/`updatedAt`, removes the latest `ReviewLog`, cancels any pending deferred study-time credit, and discards a wordbook entry/capture lazily created by the undone first rating. Vocabulary keyboard navigation (`↑`/`↓`, Space, `⌘⌫`), delete confirmation, capture-state labels, and `⌘1`–`⌘6` navigation are local UI behavior; they add no network request, permission, or external data flow.
> 复习会话中的评分撤销（`⌘Z`）仅作用于本地 `Learning.sqlite`：恢复评分前的 FSRS 状态与 `updatedAt`、删除最近一条 `ReviewLog`、取消待记的学习时长，并丢弃被撤销的首次词书评分所懒创建的词条/捕获。词汇库键盘导航（`↑`/`↓`、空格、`⌘⌫`）、删除确认、捕获状态文案与 `⌘1`–`⌘6` 导航均为本地界面行为，不新增网络请求、权限或外发数据流。

## 1. Clipboard listening / 剪贴板监听

- **Trigger:** **Clipboard Monitoring** (`passiveClipboardCaptureEnabled`) is **enabled by default** and can be toggled off at any time in **Settings → Capture**. When enabled, RiC polls the system pasteboard `changeCount` (at the configurable `clipboardCheckInterval`, default `0.5s`) and processes new plain-text copies. Internal fallback copies from `⌘⇧L` (guarded during the `⌘C` fallback and snapshot restore) and copies attributed to RiC itself are excluded to avoid loops.
  **触发条件：** **剪贴板监听**（`passiveClipboardCaptureEnabled`）**默认开启**，可随时在「设置 → 捕获」关闭。开启后，RiC 按可配置的轮询间隔（`clipboardCheckInterval`，默认 `0.5s`）轮询系统剪贴板的 `changeCount`，只处理新增的纯文本复制；`⌘⇧L` 降级回退期间的内部复制及快照恢复过程、以及归属于 RiC 自身的复制会被排除以防循环。
- **Attribution approximation:** macOS `NSPasteboard` does not expose which process wrote to the clipboard, so passive clipboard capture attributes each copy to the sampled foreground application (`NSWorkspace.shared.frontmostApplication`; changes spanning an app switch are flushed only when neither app is excluded, and otherwise discarded).
  **来源应用归因说明：** macOS 的 `NSPasteboard` 本身不标识写入进程，因此被动剪贴板捕获会依据轮询及应用切换边界采样到的前台应用（`NSWorkspace.shared.frontmostApplication`）进行近似归因；跨越应用切换的剪贴板变化仅在前后应用均未被排除时冲刷归因，否则直接丢弃。
- **Boundaries:** data is filtered by language/word rules, per-app allowlists/blocklists, regular expressions, and the user-configurable sensitive clipboard types (UTI) exemption list (`ignoredPasteboardTypes`, pre-populated with password-manager and transient pasteboard types). Text is bounded to a `1500`-character prefix (`CaptureTextBound.maxCharacters`) before entering the capture pipeline, and no clipboard history, screenshots, files, URLs-only copies, or non-text pasteboard flavors are stored.
  **边界：** 数据会经过语言/词条规则、应用黑白名单、正则规则以及用户在「设置 → 捕获 → 高级选项」中可自定义的敏感剪贴板类型（UTI）豁免列表（`ignoredPasteboardTypes`，内置密码管理器与临时剪贴板类型）过滤；文本进入捕获管线前会按 `1500` 字符前缀上限裁剪，不保存剪贴板历史、截图、文件、纯链接或非文本类型。
- **Control:** toggle **Clipboard Monitoring** off in **Settings → Capture**, or Option-click the menu bar icon to pause all capture.
  **控制：** 可在「设置 → 捕获」随时关闭「剪贴板监听」，或按住 `⌥` 点击菜单栏图标暂停全部捕获。

## 2. Accessibility selection reading / 辅助功能选区读取

- **Trigger:** when you select text and invoke `⌘⇧L`, **and also** as a read-only context probe (`probeContextSentence`) when a passive clipboard copy arrives while macOS **System Settings → Privacy & Security → Accessibility** is authorized (to attach the surrounding sentence and window title). If Accessibility is not authorized, passive clipboard capture still records the copied word without sentence/window context.
  **触发条件：** 当你选中文本并按下 `⌘⇧L` 时触发；此外，在已授予「系统设置 → 隐私与安全性 → 辅助功能」权限的前提下，被动剪贴板捕获收到复制词条时也会执行一次**只读**上下文探测（`probeContextSentence`），用于补全所在原句与窗口标题。若未授予辅助功能权限，被动剪贴板捕获仍可收录单词本身（不含原句与窗口标题）。
- **Boundaries:** RiC reads the focused element's selected text, the surrounding sentence (when the app exposes it), and the focused window title to label the source. These reads are **read-only**; RiC does not log keystrokes, record the screen, or modify other apps' content.
  **边界：** RiC 读取焦点元素的选中文本、所在原句（当应用提供时）以及窗口标题用于标注来源。这些访问是**只读**的；不记录键盘输入、不录屏、不修改其他应用内容。
- **Clipboard fallback:** if Accessibility cannot expose the text during `⌘⇧L`, RiC may synthesize `⌘C`, read the new clipboard, and restore the exact previous clipboard snapshot. The fallback is skipped if the previous clipboard cannot be fully preserved or exceeds 64 MiB, and restoration is aborted if another clipboard change happened in between.
  **剪贴板回退：** 在 `⌘⇧L` 划词时若辅助功能无法读取文本，RiC 可能合成 `⌘C`、读取新剪贴板并原样恢复之前的快照。若无法完整保存旧剪贴板或其超过 64 MiB，则跳过回退；若期间检测到其他剪贴板变化，则放弃恢复。
- **Control:** Option-click the menu bar icon to pause/resume capture, or disable **Clipboard Monitoring** / **Global Selection Capture** independently in **Settings → Capture**. Revoking Accessibility stops all Accessibility reads immediately.
  **控制：** 按住 `⌥` 点击菜单栏图标可暂停/恢复捕获，也可在「设置 → 捕获」独立关闭「剪贴板监听」或「全局划词捕获」。撤销辅助功能权限会立即停止一切辅助功能读取。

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
| Installer download / 安装包下载 | Only after you press "Download & Verify" or "Install Update" for a newer release / 仅在发现新版本后点击「下载并校验」或「自动安装」时 | A URL rebuilt from the fixed repository, the validated version tag and the asset name — URLs inside release JSON are never used / 由固定仓库地址、校验过的版本号与资产名重新拼接的 URL，绝不采用 Release JSON 中的下载地址 | None uploaded; the `.zip` is streamed in chunks to a temporary file with a hard 256 MB cap enforced during download, and verified with SHA-256 against the digest published by GitHub. A verified copy may be saved to Downloads or, after a code-signature check, used to replace the app. / 不上传任何内容：`.zip` 以分块流式方式下载到临时文件，下载过程中强制执行 256 MB 硬上限，并按 GitHub 公布的 digest 做 SHA-256 校验。校验通过后可保存到「下载」文件夹，或在签名校验后用于替换应用 |
| Manual update check / 手动检查更新 | Only when you press "Check for Updates" in Settings → Version & Update / 仅在「设置 → 版本与更新」中点击「检查更新」时 | `https://api.github.com/repos/ber-ners/LexiContext/releases/latest` (HTTPS) | No personal data — a standard GitHub API GET with an `Accept: application/vnd.github+json` header and a `RiC-App` User-Agent / 不含个人数据：标准 GitHub API GET，带 `Accept: application/vnd.github+json` 头与 `RiC-App` User-Agent |
| Automatic update check / 自动检查更新 | Only when enabled in Settings → Version & Update (default off; on launch / daily / weekly), at least one hour apart, and never during a 403 rate-limit cooldown / 仅在「设置 → 版本与更新」中开启后（默认关闭；启动时 / 每天 / 每周），至少间隔 1 小时，且 403 限流冷却期内不会发起 | Same GitHub Releases API endpoint over HTTPS / 同一 HTTPS GitHub Releases API | Same anonymous GET as above; the check interval and cooldown deadline are kept locally in `UserDefaults` / 与手动检查相同的匿名 GET；检查间隔与冷却截止时间仅保存在本地 `UserDefaults` |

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

1. Option-click the menu bar icon to pause capture; disable **Clipboard Monitoring** or **Global Selection Capture** independently in **Settings → Capture**.
  按住 `⌥` 点击菜单栏图标暂停捕获；也可在「设置 → 捕获」独立关闭「剪贴板监听」或「全局划词捕获」。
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

## 9. Optional local Agent CLI (`ric`) / 可选的本地 Agent CLI（`ric`）

- `ric` is a separate, native Swift command-line tool built from this repository (SwiftPM product `ric` plus `scripts/install-ric-cli.sh`). It is not bundled with, or launched by, the RiC app, and it makes **no network requests**, requires no API keys, and does not read or write the macOS Keychain.
  `ric` 是由本仓库构建的独立原生 Swift 命令行工具（SwiftPM 产品 `ric` 及 `scripts/install-ric-cli.sh`）；它不随 RiC 应用分发或由应用启动，**不发起任何网络请求**、不需要 API 密钥，也不读写 macOS 钥匙串。
- It reads and writes the same local stores as the app (`Learning.sqlite` and `Lexicon.sqlite`, or a directory passed via `--data-dir`/`RIC_DATA_DIR`) through the app's own models, repositories, lexicon store and FSRS/statistics logic. Read commands and `--dry-run` open stores read-only; write commands validate schemas read-only before opening, serialize with a local `.ric-write.lock` lock file, roll back on save failure, and post the local Darwin notification `com.lexicontext.app.dataDidChange` (no payload) so a running RiC app can refresh. Preferences in the `com.lexicontext.app` `UserDefaults` suite are read when computing review plans but never written by the CLI.
  它通过应用自身的模型、仓储、词库存储与 FSRS/统计逻辑读写与应用相同的数据文件（`Learning.sqlite` 与 `Lexicon.sqlite`，或通过 `--data-dir`/`RIC_DATA_DIR` 指定的目录）。读取命令和 `--dry-run` 以只读方式打开数据库；写入命令在打开前只读校验 schema，用本地 `.ric-write.lock` 锁文件串行化，保存失败会回滚，写入成功后发送不含载荷的本地 Darwin 通知 `com.lexicontext.app.dataDidChange` 以便运行中的 RiC 刷新。CLI 计算复习计划时会读取 `com.lexicontext.app` 偏好域，但从不写入偏好。
- `ric init` and `ric backup create` create local files in the data directory; `ric lexicon install` reads bundled ECDICT lexicons shipped next to the CLI executable. `ric export --output` writes the requested export file wherever you choose (not under `--dry-run`). `ric doctor`/`ric version` only inspect local state.
  `ric init` 与 `ric backup create` 会在数据目录创建本地文件；`ric lexicon install` 读取随 CLI 可执行文件分发的内置 ECDICT 词库。`ric export --output` 会把导出文件写入你指定的位置（`--dry-run` 时不写入）。`ric doctor`/`ric version` 只检查本地状态。
- CLI output is structured JSON and can include words, example sentences, captured context, source app labels, window titles, notes, review history and statistics. It leaves the device **only if you or your agent runtime sends it to a model provider**; that is controlled by your agent/host configuration, not by `ric`. Use filters (`--fields`, `--limit`, `--no-captures`, `--no-review-logs`, `--no-cards`) and write large exports with `--output` to reduce exposure. See `SKILL.md` and `docs/CLI.md`.
  CLI 输出为结构化 JSON，可能包含词条、例句、收录语境、来源应用标签、窗口标题、笔记、复习历史与统计。只有**你或你的 Agent 运行环境将其发送给模型服务**时才会离开本机，这由你的 Agent/宿主配置决定，而非 `ric`。可使用筛选（`--fields`、`--limit`、`--no-captures`、`--no-review-logs`、`--no-cards`）并用 `--output` 写大文件以减少暴露。详见 `SKILL.md` 与 `docs/CLI.md`。
- Remove the CLI with `scripts/uninstall-ric-cli.sh` (keeps user data; `--purge-data --yes` deletes the data directory, never the Keychain). See `docs/INSTALL_AND_UPDATE.md`.
  可使用 `scripts/uninstall-ric-cli.sh` 卸载 CLI（默认保留用户数据；`--purge-data --yes` 会删除数据目录，但绝不触碰钥匙串）。详见 `docs/INSTALL_AND_UPDATE.md`。

Questions or a privacy concern? Open an issue in this repository. If a future version adds a new data flow, this document will be updated in the same release.

如有隐私相关问题，请在本仓库提 issue。若未来版本新增数据流，本文会在同一版本中同步更新。
