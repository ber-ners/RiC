# Changelog / 更新日志

All notable changes to RiC are documented here. Format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow semantic versioning.

RiC 的所有重要变更都记录于此。格式参考 [Keep a Changelog](https://keepachangelog.com/en/1.1.0/)，版本号遵循语义化版本规范。

## [Unreleased]

- UI/UX refinement: restored restrained layered glass surfaces (subtle 3.5–5% tone-aware fills with fine inner borders; selected/hover rows use 14–20% accent fill plus border) and a semantic `LearningFont` type scale. The main window now has a global top toolbar (sidebar toggle, current-module title, Search, Study Statistics and Settings buttons), a simplified sidebar with a quick add/look-up field that uses the local lexicon matcher and manual-add path, plus a compact "Current Wordbook" sidebar entry that opens Lexicon Management and scrolls to/highlights the selected wordbook (or opens Lexicon Management when none is selected), and a toolbar Search button plus ⌘F shortcut that focus the vocabulary search field directly through a state binding (no notification). The vocabulary list header was compacted into two rows with a low-count guidance hint, a stronger selected row, placeholder labels for undefined phrases/sentences, and an inline AI Fill-In button on hovered/selected rows missing definitions. Settings now opens as a separate two-column floating window (`⌘,`) with an icon sidebar (Appearance, Shortcuts, Capture, Lexicons, Review Plan, Integrations, About), section-specific pages, dependent sub-option indentation and no card dividers; the embedded fallback remains. In the standalone window, Learn New Words and Review Due Words open/activate the main window on the corresponding section via an AppDelegate closure. Study Statistics now uses one global Day/Week/Month period control with previous/next/current-period actions driving a Hero KPI row (one large study-duration metric plus three hairline-separated secondary metrics), a rounded stacked-bar trend chart, a horizontal segmented source-distribution bar with a two-column app list, and an activity card with a Heatmap/Line toggle and a ring summary that follows the same period. The source-and-tag query now accepts a date range; the source panel shows a loading indicator while range insights load instead of briefly flashing empty state, and failures resolve to the empty state for the selected range. Added English and Simplified Chinese strings for all new UI. These are local UI changes only: they read existing local store data and add no network request, permission, data directory, bundle identifier, Keychain service or schema change.
  UI/UX 精简优化：恢复克制的分层玻璃表面（3.5–5% 明暗感知微填充 + 细内描边；选中/悬停行使用 14–20% 强调色填充与描边），并收敛 `LearningFont` 语义字阶。主窗口新增全局顶栏（侧栏开关、当前模块标题、搜索、学习统计、设置按钮），侧栏简化为分组导航并加入基于本地词库匹配/手动添加路径的快速查词添加框、简洁的「当前学习词书」侧栏入口（点击打开词库管理并滚动/高亮该词书，未选择时仅打开词库管理），以及通过状态绑定直接聚焦词汇库搜索框的顶栏「搜索」按钮与 ⌘F 快捷键（非通知驱动）。词汇列表头部压缩为两行并附带低条目数引导提示，选中行更清晰，未释义短语/句子显示占位标签，缺失释义的行在悬停/选中时显示行内「AI 补全」按钮。设置改为独立双栏浮动窗口（`⌘,`），左侧图标导航（外观、快捷键、捕获、词库、复习计划、集成、关于），各分组独立内容页、依赖子项缩进且移除卡片分隔线，同时保留嵌入式回退布局；独立窗口中的「开始学习新词」「开始复习到期词」会通过 AppDelegate 闭包打开/激活主窗口并定位到对应分区。学习统计统一使用全局「日 / 周 / 月」周期控制与上一期/下一期/回到今天操作，驱动 Hero 指标（学习时长主指标 + 三个细线分隔次级指标）、圆角堆叠柱状趋势图、横向分段来源分布条 + 双列应用列表，以及支持「热力图 / 折线」切换且右侧环状摘要跟随同一周期的活动卡片；来源与词库查询支持日期区间，来源面板在区间洞察加载时显示加载指示而非短暂闪现空状态，加载失败则解析为所选周期的空状态。同步补充中英文本地化词条。以上均为本地界面变更：仅读取既有本地存储数据，不新增网络请求、权限、数据目录、Bundle ID、钥匙串 service 或数据库结构变更。
- Content pages now use a unified Margin-style header: a large page title with a subtitle on the left and page actions pinned on the right (no longer scrolling with content). Applied to Lexicon Management and Study Statistics via the reusable `LearningPageHeader`; the Lexicon actions (Rematch / Import Lexicon) and the Study-Time control moved into this fixed header, and new English/Simplified Chinese strings were added. No data flow or permission changed.
  内容页现采用统一的 Margin 风格页头：左侧大标题与副标题、右侧固定操作区（不再随内容滚动）。通过可复用的 `LearningPageHeader` 应用于词库管理与学习统计页：词库的「重新匹配 / 导入词库」与统计的「计时与记录」控件移入固定页头，并补充中英文本地化词条。不涉及数据流或权限变化。
- Settings → Appearance & Interface now presents an orthogonal appearance model aligned with Margin: tone (Dark / Light) × window background (Translucent glass / Solid opaque) × continuous Background Blur (0–100%, default 80%) and **Background Opacity** (0–100%, default 95%; legacy value used only until the new key is saved) × theme accent presets with custom color, plus a live preview strip and one unified Reset to Defaults action. The blur and opacity sliders are disabled in Solid mode. Solid surfaces use Margin-exact colors (dark canvas `#252729` / sidebar `#303437`, light canvas `#FCFCFD` / sidebar `#F4F6F8`); Translucent uses only a single local `NSVisualEffectView` blur (`.hudWindow` in dark, `.contentBackground` in light) with linear blur alpha, plus one window-level neutral tint layer whose color uses the custom background hex when set (otherwise the tone-neutral canvas color) and whose alpha follows Background Opacity (0% fully clear, 100% fully filled), while the sidebar, settings cards, nested sections and shared controls layer only subtle tone-aware translucent fills (white/black at a few percent) with fine inner borders over that single window backdrop (and its tint layer) so hierarchy stays legible while the backdrop shows through; primary/accent actions retain their fill. The 9 Margin accent presets, automatic dark/light variants, custom accent picker, and live refresh across the main window and menu-bar popover are retained. All appearance preferences (`learningVisualStyle`, `learningWindowSurface`, `learningBackgroundBlur`, `learningBackgroundTintOpacity`, `learningGlassUsesLightAppearance`, `learningAccentHex`, `learningCustomAccentEnabled`) are stored only in local `UserDefaults`; the legacy `learningBackgroundOpacity` value is read only as a fallback until the new opacity key has been saved, and legacy background color keys may remain stored but are unused by the background controls. The menu-bar popover retains its own legacy opacity value. No data flow or permission changed.
  设置页「外观与界面」现采用对齐 Margin 的正交外观分层：明暗基调（深色 / 浅色）× 窗口背景（半透明玻璃 / 纯色不透明）× 连续背景毛玻璃（0–100%，默认 80%）与**背景不透明度**（0–100%，默认 95%，旧值仅在新键保存前作为兜底）× 主题强调色预设与自定义颜色，并提供实时外观预览条与统一的「恢复默认」操作。纯色模式下模糊与不透明度滑块禁用。纯色表面采用 Margin 精确配色（深色画布 `#252729` / 侧栏 `#303437`，浅色画布 `#FCFCFD` / 侧栏 `#F4F6F8`）；半透明仅使用本地单层 `NSVisualEffectView` 模糊（深色 `.hudWindow`、浅色 `.contentBackground`），模糊强度线性映射，并叠加一层由「背景不透明度」联动的窗口级色调层（启用自定义背景色时用其 hex，否则用明暗基调中性色；0% 完全清透，100% 完全铺满）；侧栏、设置页面/卡片、嵌套区块与共享控件仅在该层窗口毛玻璃及色调层之上叠加少量明暗感知的半透明微填充（白/黑数个百分点）与细描边，让层级清晰同时保留背景通透感，主操作/强调操作保留填充。保留 9 种 Margin 主题强调色预设、深浅自动变体、自定义强调色取色器及主窗口/菜单栏弹窗实时刷新。所有外观偏好（`learningVisualStyle`、`learningWindowSurface`、`learningBackgroundBlur`、`learningBackgroundTintOpacity`、`learningGlassUsesLightAppearance`、`learningAccentHex`、`learningCustomAccentEnabled`）仅保存在本地 `UserDefaults`；旧版 `learningBackgroundOpacity` 仅在新键尚未保存时作为兜底读取；遗留背景颜色键可能仍保留存储，但背景控件不再使用；菜单栏弹窗保留其独立的旧版不透明度值，不改变数据流与权限。
- Removed hard full-width hairlines in favor of a borderless integrated canvas: review sessions drop the top bar divider and use a 2pt centered progress bar aligned to the flashcard width, with softened 0.06–0.08 opacity strokes on top controls, rating buttons, tags, and completion tiles; the vocabulary library weakens the column divider to an almost-invisible hint that gently reveals on hover/drag, removes the sidebar toolbar divider, and replaces selected-row and detail-pane borders with subtle luminance differences and soft low-opacity strokes. Localized all new appearance strings in English and Simplified Chinese.
  无边框一体化画布调整：复习页移除顶部通栏分割线，改用与卡片同宽居中的 2pt 进度条，并将顶部控件、评分按钮、标签与完成态小格的描边柔化至 0.06–0.08 级别；词汇库将栏间分割线弱化为近乎不可见的微弱提示并在悬停/拖拽时轻柔显现，移除侧栏工具栏通栏横线，选中行与详情区描边改为极微弱明度差与低透明度柔化描边。同步补齐中英文本地化词条。

### Fixed / 修复

- Accessibility reads now use safe `as?` casts instead of `as!`, so an unexpected AX value type can no longer crash selection capture.
  辅助功能读取改用安全的 `as?` 类型转换替代 `as!`，AX 返回值类型异常时不再导致划词捕获崩溃。
- Replaced startup `fatalError` paths in `Storage` with bounded, logged fallback chains (in-memory → temporary SQLite), so a damaged or busy lexicon index degrades gracefully instead of terminating the app. Temporary fallback database files older than 24 hours (`Lexicon-Fallback-*` / `RiC-MemoryFallback-*`) are pruned before creating a new one, preventing accumulation.
  `Storage` 启动时的 `fatalError` 路径改为有界、带日志的降级链（内存库 → 临时 SQLite 数据库），词库索引损坏或被占用时优雅降级而非终止应用。创建新的临时降级数据库前会清理超过 24 小时的陈旧残留文件（`Lexicon-Fallback-*` / `RiC-MemoryFallback-*`），避免不断累积。
- Legacy study-session JSON migration now skips files larger than 50 MB before reading them, avoiding unbounded memory use and startup stalls on a corrupt legacy file, and logs the oversized-file skip only once instead of duplicating the message.
  旧版学习时长 JSON 迁移在读取前会跳过超过 50 MB 的文件，避免损坏的旧文件导致无界内存占用与启动卡顿，并只记录一次超大文件跳过日志，不再重复输出。
- Installer downloads now stream in chunks instead of byte-by-byte async iteration and enforce the 256 MB cap **while streaming**, aborting oversized responses early instead of writing them to disk first; the archive is still downloaded to a temporary file and verified with SHA-256.
  安装包下载现改为按块流式传输而非逐字节异步迭代，并在**流式传输过程中**强制执行 256 MB 上限，超大响应会被提前中止，不再先完整写入磁盘；压缩包仍下载到临时文件并用 SHA-256 校验。
- Removed remaining force unwraps in `VocabularyRepository` (`normalizedSentence!` / `sourceAppName!`) and `CaptureFilterPipeline` (`rawLemma!`), deleted an unreachable branch in the `AppDelegate` hotkey monitor, and made `saveToDownloads` retry the move when a concurrent download causes a filename collision instead of relying on a racy existence check.
  移除了 `VocabularyRepository`（`normalizedSentence!` / `sourceAppName!`）与 `CaptureFilterPipeline`（`rawLemma!`）中剩余的强解包，删除了 `AppDelegate` 快捷键监听中不可达的分支，并让 `saveToDownloads` 在并发下载导致重名时重试移动，避免依赖有竞态的存在性检查。
- Removed force unwraps of update-trust fields in the coordinator; `⌘,` no longer swallows the key event while typing in a text field or recording a keyboard shortcut.
  移除了更新协调器中对 trust 字段的强制解包；在文本输入或录制快捷键时 `⌘,` 不再吞掉按键事件。
- CLI hardening: install/upgrade now removes the previous `bin/ric` backup (`.ric-old.*`), and a successful upgrade also cleans stale `.ric-old.*` backups left by interrupted upgrades in both `bin` and `libexec/ric`; JSON-escapes `INSTALL.json` fields; `ric backup create` copies SQLite in bounded chunks with retry on busy/locked; `review history` pushes date bounds into the fetch predicate; removed remaining `name!` force unwraps; the app now removes its Darwin-notification observer on termination and avoids double-settling on external CLI changes; mixed-batch read-write behavior is documented explicitly.
  CLI 加固：安装/升级会清理旧的 `bin/ric` 备份（`.ric-old.*`），成功升级后还会清理 `bin` 与 `libexec/ric` 目录中因升级中断遗留的陈旧 `.ric-old.*` 备份；对 `INSTALL.json` 字段做 JSON 转义；`ric backup create` 分块复制 SQLite 并在 busy/locked 时重试；`review history` 将日期范围下推到查询谓词；移除剩余的 `name!` 强解包；应用退出时移除 Darwin 通知观察者并避免外部 CLI 变更时重复 settle；混合批次的读写行为已在文档中明确说明。
- Appearance preferences now read the legacy `learningBackgroundOpacity` key only when the new `learningBackgroundTintOpacity` key has not been persisted and the legacy key was actually stored; when neither key is stored, the default 95% opacity is used (fresh installs previously could read 35%). Reset to Defaults now also resets the legacy background color keys (`learningBackgroundTintHex`, `learningBackgroundCustomTintEnabled`) to defaults. Local `UserDefaults` UI-only change; no data flow or permission changed.
  外观偏好现仅在新键 `learningBackgroundTintOpacity` 尚未持久化且旧键 `learningBackgroundOpacity` 确有存储时读取旧值；两者均未存储时使用默认 95% 不透明度（此前全新安装可能读到 35%）。「恢复默认」现也会将遗留背景颜色键（`learningBackgroundTintHex`、`learningBackgroundCustomTintEnabled`）重置为默认值。仅为本地 `UserDefaults` 界面变更，不改变数据流或权限。
- Study Statistics trend tooltip no longer duplicates the words/词 unit. Local UI-only change; no data flow or permission changed.
  学习统计趋势图提示框不再重复显示「词」单位。仅为本地界面变更，不改变数据流或权限。
- Clicking the sidebar "Current Wordbook" entry (replacing the verbose inline lexicon list with counts) now opens Lexicon Management and scrolls to/highlights the active wordbook (or opens Lexicon Management when no wordbook is selected). Main-section switches now commit content immediately while animating only the sidebar selection pill locally, avoiding sidebar/footer layout jumps and content/sidebar animation desync; embedded Settings tabs cross-fade in a stacked layout. Local UI-only change; no data flow or permission changed.
  点击侧栏「当前学习词书」入口（替换此前带条目计数的冗长词库列表）现会打开词库管理并滚动到/高亮当前词书（未选择词书时仅打开词库管理）。主窗口分区间切换现立即替换内容，仅在侧栏局部动画选中胶囊，避免侧栏/底部布局跳动与内容/侧栏动画不同步；嵌入式设置页签改为叠放交叉淡入。仅为本地界面变更，不改变数据流或权限。
- Source distribution segmented bar widths are now normalized so skewed counts no longer clip the bar. Local UI-only change; no data flow or permission changed.
  来源分布分段条宽度现会归一化，避免计数偏斜时分段条被裁剪。仅为本地界面变更，不改变数据流或权限。
- Replaced newly added hardcoded font sizes in settings, sidebar and top toolbar with `LearningFont` tokens. Local UI-only change; no data flow or permission changed.
  将设置页、侧栏与顶栏中新增的硬编码字号替换为 `LearningFont` 语义字阶。仅为本地界面变更，不改变数据流或权限。

### Added / 新增

- Margin-aligned background personalization in **Settings → Appearance & Interface**: a Translucent (glass) / Solid (opaque) window background picker, continuous Background Blur (0–100%, default 80%) and Background Opacity (0–100%, default 35%) sliders (disabled in Solid mode), and a one-click Reset. Glass uses a local `NSVisualEffectView` window blur with Margin glass tints at the chosen opacity; Solid uses Margin-exact opaque colors. Added 9 Margin theme accent presets (Margin Teal, Margin Sky, Pomodoro Mint, Margin Indigo, Margin Slate, Margin Amber, Warm Coral, Sunset Orange, Rose Mist) with automatic dark/light high-contrast variants, a custom accent `ColorPicker`, and live refresh across the main window and menu-bar popover. All appearance preferences (`learningWindowSurface`, `learningBackgroundBlur`, `learningBackgroundOpacity`, `learningAccentHex`, `learningCustomAccentEnabled`) are stored only in local `UserDefaults`; they read or write no learning data and make no network request.
  设置页「外观与界面」新增对齐 Margin 的背景个性化：半透明（玻璃）/ 纯色（不透明）窗口背景选择、连续背景毛玻璃滑块（0–100%，默认 80%）与背景不透明度滑块（0–100%，默认 35%，纯色模式下禁用），以及一键重置。玻璃模式使用本地 `NSVisualEffectView` 窗口模糊并按所设不透明度叠加 Margin 玻璃着色；纯色模式使用 Margin 精确不透明配色。新增 9 种 Margin 主题强调色（玛金青、玛金天蓝、番茄薄荷、玛金靛紫、玛金石板蓝、玛金琥珀、暖珊瑚、落日橙、玫瑰雾），自动为深浅主题匹配高对比色阶，并提供自定义强调色取色器与主窗口/菜单栏弹窗的实时刷新。所有外观偏好（`learningWindowSurface`、`learningBackgroundBlur`、`learningBackgroundOpacity`、`learningAccentHex`、`learningCustomAccentEnabled`）仅保存在本地 `UserDefaults`，不读写任何学习数据，也不发起网络请求。
- CI now runs the `ric-mcp` Swift package tests in addition to the root SwiftPM and `MaccyTests` suites.
  CI 现除根 SwiftPM 与 `MaccyTests` 测试外，还会运行 `ric-mcp` Swift 包测试。
- `LexiconStore.fetchEntries(ids:)` now chunks large id lists (500 per batch) to stay within SQLite's variable limit.
  `LexiconStore.fetchEntries(ids:)` 现对大 id 列表分批查询（每批 500），避免超出 SQLite 变量上限。
- Review sessions now support `⌘Z` undo for the latest rating or "Mark as Mastered" action (LIFO stack), restoring the prior FSRS state/`updatedAt`, removing the corresponding local `ReviewLog`, cancelling pending deferred study-time credit, discarding a wordbook entry/capture lazily created by the undone first rating, and returning to the card; the vocabulary library adds `↑`/`↓` selection navigation, Space to speak, `⌘⌫` deletion with a confirmation dialog, and the main window supports `⌘1`–`⌘6` section shortcuts.
  复习会话现支持用 `⌘Z` 撤销最近一次评分或「标记已掌握」（后进先出），恢复评分前的 FSRS 状态与 `updatedAt`、删除对应的本地 `ReviewLog`、取消待记的学习时长、丢弃被撤销的首次词书评分所懒创建的词条/捕获并回到该卡片；词汇库新增 `↑`/`↓` 切换选中、空格朗读、`⌘⌫` 删除确认，主窗口支持 `⌘1`–`⌘6` 导航快捷键。

- Native agent-first `ric` CLI (SwiftPM `LexiContextCore` + `RiCCLIKit` + `ric`, no third-party dependencies) for offline lexicon lookup/management, vocabulary capture/list/get/update/delete/rematch/phrase extraction, FSRS review queue/submit/history/mastery, statistics, JSON/CSV/Anki/Markdown export, verified backups, diagnostics/init, and JSON/NDJSON batch execution. It reuses the app's repositories, lexicon store, FSRS scheduler, statistics service and exporters through a shared `LexiContextCore` target, emits structured JSON envelopes with stable error codes/exit codes, supports `--fields` projection, `--dry-run`, stdin/pipes and `ric schema` self-discovery, and never fabricates or bypasses business-layer behavior. 新增原生、Agent 优先的 `ric` CLI（SwiftPM `LexiContextCore` + `RiCCLIKit` + `ric`，无第三方依赖），覆盖离线查词/词库管理、词汇收录/列表/详情/编辑/删除/重匹配/短语提取、FSRS 复习队列/提交/历史/掌握度、统计、JSON/CSV/Anki/Markdown 导出、校验备份、诊断/初始化与 JSON/NDJSON 批处理。它通过共享 `LexiContextCore` target 复用应用仓储、词库存储、FSRS 调度、统计服务与导出器，输出带稳定错误码/退出码的结构化 JSON 信封，支持 `--fields` 字段裁剪、`--dry-run`、stdin/管道与 `ric schema` 自描述，绝不伪造学习记录或绕过业务层。
- CLI preflight, safety and concurrency plumbing: read-only SQLite/SwiftData/Lexicon schema validation before opening (`queries`/`dry-run` stay read-only for standalone commands and all-read/dry-run batches; a mixed batch with any real write shares one read-write session under the write lock), explicit idempotent `ric init`, `flock` write lock (`.ric-write.lock`), rollback on save failure, verified online SQLite backups, and local Darwin notification `com.lexicontext.app.dataDidChange` (no payload) with an app observer that refreshes `LearningRepository` after CLI writes. `ric doctor` also reports data-directory writability, write-lock state, pending lexicon transitions, leftover backup staging directories, and actionable warnings. `export --dry-run` validates the output path and previews metadata without writing; `batch --dry-run` applies to `export` too. 新增 CLI 预检、安全与并发机制：打开前只读校验 SQLite/SwiftData/Lexicon schema（独立命令与全部为读取/dry-run 的批次保持只读；含任意真实写入的混合批次在写锁下使用单一读写会话，其中读取/dry-run 项也在读写会话中执行）、显式幂等 `ric init`、`flock` 写锁（`.ric-write.lock`）、保存失败回滚、校验过的 SQLite 在线备份，以及无载荷本地 Darwin 通知 `com.lexicontext.app.dataDidChange` 与应用侧观察者，在 CLI 写入后刷新 `LearningRepository`。`ric doctor` 还报告数据目录可写性、写锁状态、待协调词库迁移、残留备份暂存目录与可操作警告；`export --dry-run` 校验输出路径并预览元数据而不落盘，`batch --dry-run` 同样覆盖 `export`。
- `SKILL.md` (agent usage skill) and `docs/CLI.md`, `docs/INSTALL_AND_UPDATE.md` covering commands, JSON/exit-code contract, batch protocol, privacy/concurrency boundaries, minimal App/CLI install, atomic update, safe uninstall, and App/CLI schema compatibility. `scripts/install-ric-cli.sh` and `scripts/uninstall-ric-cli.sh` provide non-sudo local install/update/uninstall with bundled `LexiContextCore_RiCCLIKit.bundle` resources and backup/rollback. 新增 `SKILL.md`（Agent 使用技能）与 `docs/CLI.md`、`docs/INSTALL_AND_UPDATE.md`，覆盖命令、JSON/退出码契约、批处理协议、隐私/并发边界、最小化 App/CLI 安装、原子更新、安全卸载及 App/CLI schema 兼容性；`scripts/install-ric-cli.sh` 与 `scripts/uninstall-ric-cli.sh` 提供无需 sudo 的本地安装/更新/卸载，携带 `LexiContextCore_RiCCLIKit.bundle` 资源并支持备份/回滚。
- CLI tests in `Tests/LexiContextCoreTests/RiCCLITests.swift` covering preflight/no-create, explicit init, schema/help discovery, capture/update/delete/field projection, lexicon import/lookup/priority/delete, bundled lexicon install, FSRS review flow, statistics/export/backup, batch safety/errors, schema/corruption rejection, read-only sessions and write-lock contention. 新增 `Tests/LexiContextCoreTests/RiCCLITests.swift`，覆盖预检不落盘、显式初始化、schema/帮助自描述、收录/编辑/删除/字段裁剪、词库导入/查询/优先级/删除、内置词库安装、FSRS 复习流程、统计/导出/备份、批处理安全与错误、schema 不兼容/损坏拒绝、只读会话与写锁争用。
- README (English and Chinese), `PRIVACY.md` and `SECURITY.md` document the CLI's local data flow, lock file, Darwin notification, read-only guarantees, backup/export behavior, install/uninstall and distinction from `ric-mcp`. README（英文与中文）、`PRIVACY.md` 与 `SECURITY.md` 记录 CLI 的本地数据流、锁文件、Darwin 通知、只读保证、备份/导出行为、安装/卸载，以及与 `ric-mcp` 的区别。

### Changed / 变更

- Refactored the visual design, motion system, and backdrops toward a restrained Margin-style 4-layer palette: tone is now Dark (charcoal canvas `#252729` / sidebar `#303437`, cool-white text `#ECF0F4`, teal accent `#49A3B0`) or Light (canvas `#FCFCFD`, sidebar `#F4F6F8`, deep-teal accent `#2F7F8C`), with Translucent glass (window-level `NSVisualEffectView` blur decoupled from a Margin glass tint layer) or Solid opaque surfaces. Existing stored preference values are preserved so no migration is needed.
  视觉设计、动效体系与背景向克制的 Margin 四层色彩体系重构：明暗基调现为**深色**（炭灰画布 `#252729` / 侧栏 `#303437`、冷白文字 `#ECF0F4`、青色强调 `#49A3B0`）或**浅色**（画布 `#FCFCFD`、侧栏 `#F4F6F8`、深青强调 `#2F7F8C`），并可选半透明玻璃（窗口级 `NSVisualEffectView` 背景模糊与 Margin 玻璃着色层解耦）或纯色不透明表面。保留既有偏好存储值，无需数据迁移。
- Introduced a unified motion token scale (press `0.08s`, hover `0.12s`, focus `0.18s`, selection `0.20s`, disclosure `0.22s`, reveal `0.24s`, navigation `0.26s`, reflow `0.28s`, drop `0.30s`, morph/progress/digit-flip `0.32s`, dock unfurl `0.60s`, plus a restrained soft spring), new shared motion primitives (`MarginPressButtonStyle`, `marginHoverHighlight`, `MarginNumericText`, `MarginAnimatedProgress`), and refined hover/press/selection feedback across the main window, menu-bar popover, review session, vocabulary library, statistics dashboard, lexicon management, and settings. Reduce Motion is respected throughout; all functionality and data flows are unchanged.
  新增统一动效时长梯度（press `0.08s`、hover `0.12s`、focus `0.18s`、selection `0.20s`、disclosure `0.22s`、reveal `0.24s`、navigation `0.26s`、reflow `0.28s`、drop `0.30s`、morph/进度/数字翻牌 `0.32s`、面板展开 `0.60s` 及克制的柔和弹簧），新增共享动效原语（`MarginPressButtonStyle`、`marginHoverHighlight`、`MarginNumericText`、`MarginAnimatedProgress`），并打磨主窗口、菜单栏面板、复习会话、词汇库、学习统计、词库管理与设置页的悬停/按压/选中反馈。全程遵循「减弱动态效果」；功能与数据流保持不变。
- Updated the appearance tone names and background controls in Settings and localized strings (English + Simplified Chinese) to match the Margin-aligned Dark / Light tones and Translucent / Solid surfaces.
  更新设置页外观主题名称与色板示意，并同步中英文本地化文案。
- Main window sidebar now groups navigation into "Learning Flow" and "Resources", anchors Settings in the footer, shows shortcut hints (`⌘1`–`⌘6`), uses `MarginLayeredGlassBackground` for the Translucent glass sidebar, and presents the capture toggle as a labeled status control with explicit Paused/Capturing semantics; existing study-session identifiers are preserved for history compatibility.
  主窗口侧栏现将导航分为「学习流」与「资源库」两组，偏好设置固定在底部，悬停显示 `⌘1`–`⌘6` 快捷键提示，半透明玻璃侧栏使用 `MarginLayeredGlassBackground`，捕获开关改为带状态文字的控制并明确区分暂停/捕获语义；学习时长记录沿用旧标识以保持历史兼容。
- Vocabulary library sidebar now uses a simplified unboxed date/filter/sort toolbar, matched-geometry selection animation, cross-fading detail transitions, and a unified Margin reading layout across both tones and surfaces with de-nested surfaces; deletion is routed through a single confirmation dialog.
  词汇库侧栏改为更轻量的无边框日期/筛选/排序工具栏，选中态使用 matched-geometry 过渡，详情切换采用交叉淡入淡出；深浅基调与半透明/纯色表面统一使用去嵌套的 Margin 阅读布局，删除操作统一经过确认对话框。
- Review sessions now use stable per-card identities and semantic exit/enter transitions (Again/Hard/Good/Easy/mastered/skipped), staggered reveal sections (Core Meaning, Pronunciation & Source, Examples & Context, Personal Note), a rating-feedback capsule, a single scroll container that clamps long content to the visible height while short content shrinks naturally (no first-frame height measurement or second reflow), and a Margin completion badge with reviewed/mastered/remaining stats.
  复习会话现采用稳定的单卡身份与按评分语义驱动的退场/补位过渡（忘记/困难/良好/简单/已掌握/跳过），答案分段错峰展开（核心释义、音标与来源、例句与上下文、个人笔记），新增评分反馈胶囊、单一滚动容器（长内容封顶到可视高度并可滚动，短内容自然收缩，无需首帧测高或二次重排），以及带本轮已复习/已掌握/剩余统计的 Margin 完成态徽章。
- Statistics dashboard fixes trend reveal timing on data refresh/pan (so the chart no longer jumps straight to full on the first frame), isolates chart and heatmap hover state into child views to avoid whole-dashboard recomputation, and uses localized count/duration formats.
  学习统计修复数据刷新/平移时的趋势显现时序（首帧不再直接跳满），将折线图与热力图悬停状态隔离到子视图以避免整个看板重算，并统一使用本地化的数量/时长格式。
- Lexicon bookshelf cards now keep a fixed cover aspect ratio while letting the text/action area grow with the responsive grid column width instead of scaling the whole card, with static hover treatment and no live material sampling.
  词库管理书架卡片现保持固定封面宽高比，文字/操作区随响应式网格列宽自适应，不再整卡缩放；悬停采用静态表面处理，避免实时材质采样。
- Menu-bar popover now places lookup first, presents capture status as a dedicated section with explanatory text and a switch, and uses localized labels/accessibility strings throughout.
  菜单栏弹窗现优先展示查词输入，将捕获状态作为独立区块展示状态说明与开关，并全面使用本地化标签与辅助功能文案。
- Completed English/Simplified Chinese localization cleanup across settings, review, vocabulary, statistics, lexicon management and popover views, replacing hardcoded Chinese enum labels with stable localization keys and localizing count/duration format strings.
  完成设置、复习、词汇库、学习统计、词库管理与菜单栏弹窗的中英文本地化清理，将硬编码中文枚举标签替换为稳定本地化键，并本地化数量/时长等格式化文案。

- Update-check status, settings labels and install errors (including `AppUpdateError` messages) are now fully localized (English + Simplified Chinese) instead of hardcoded Chinese.
  更新检查状态、设置页标签与安装错误文案（含 `AppUpdateError` 错误信息）已完成中英双语本地化，不再硬编码中文。
- DeepSeek base URLs now accept only `https://` for non-local hosts; plain `http://` is limited to localhost / `127.0.0.1` / `::1` for local development, so the API key is not sent over cleartext to remote endpoints.
  DeepSeek 接口地址对非本地主机仅接受 `https://`；明文 `http://` 仅限 localhost / `127.0.0.1` / `::1` 本地开发使用，避免 API 密钥以明文发往远端。

- `VocabularyRepository`, `ReviewService`, `LexiconSourceRepository` and `LearningRepository` now accept injected preference/persistence callbacks and expose shared helpers (`updateVocabulary`, generic `importLexiconFile`, dry-run phrase extraction, external data change rollback/version bump, read-only `LexiconStore` initializer) so the CLI reuses the exact app business logic without duplicate rules; `LearningStatisticsModels` gained `Encodable` conformance. `VocabularyRepository`、`ReviewService`、`LexiconSourceRepository` 与 `LearningRepository` 现接受注入的偏好/持久化回调并暴露共享辅助方法（`updateVocabulary`、通用 `importLexiconFile`、dry-run 短语提取、外部数据变更回滚/版本递增、只读 `LexiconStore` 初始化器），使 CLI 复用应用业务逻辑而无需复制规则；`LearningStatisticsModels` 增加 `Encodable` 一致性。

### Performance / 性能

- Animation and rendering optimizations: the Translucent glass surface now uses a single window-level `behindWindow` blur layer (`MarginGlassBackdrop`) while sidebar/list/detail layers apply lightweight translucent tints instead of stacked `NSVisualEffectView`s; glass cards use a lighter shadow radius and static highlight fills instead of per-frame offscreen material sampling. Background and accent preference changes flow through the lightweight `learningVisualStyle` environment value and a shared appearance observation store (`LearningAppearanceStore`) so views refresh live without rebuilding windows, and all transitions respect the system Reduce Motion setting. No data flow or functional behavior changed.
  动画与渲染优化：半透明玻璃表面现在仅使用单一窗口级 `behindWindow` 模糊层（`MarginGlassBackdrop`），侧栏/词表列/详情区改用轻量半透明着色层，不再叠加多层 `NSVisualEffectView`；玻璃卡片采用更轻的阴影半径与静态高光填充，避免逐帧离屏材质采样。背景与强调色偏好变更通过轻量的 `learningVisualStyle` 环境值及共享外观观察存储（`LearningAppearanceStore`）驱动视图实时刷新，无需重建窗口；所有过渡均遵循系统「减弱动态效果」设置。不涉及数据流或功能变化。

## [0.2.4] - 2026-12-11

### Added

- `scripts/create-macos-signing-cert.sh` generates the self-signed `RiC Code Signing` certificate once on a local Mac, verifies it can sign, and exports the `.p12`, an auto-generated password file (`openssl rand -hex 16`), its single-line base64 and the GitHub Secrets commands. It contains no embedded private key or password, refuses to write inside the repository or overwrite an existing certificate, and keeps all artifacts outside the worktree.
  新增 `scripts/create-macos-signing-cert.sh`：在本地 Mac 一次性生成自签 `RiC Code Signing` 证书并验证其可签名，导出 `.p12`、自动生成的密码文件（`openssl rand -hex 16`）、单行 base64 与 GitHub Secrets 配置命令。脚本不内置任何私钥或密码，拒绝写入仓库或覆盖已有证书，所有产物都留在工作区之外。
- `ric-mcp/`: a self-contained macOS Swift package (Foundation + SQLite3, no external dependencies) that builds a read-only local stdio MCP server. It implements JSON-RPC 2.0 (`initialize`, `notifications/initialized`, `tools/list`, `tools/call`) and exposes five read-only tools: `search_vocabulary`, `get_word_context`, `get_due_reviews`, `get_study_stats` and `lookup_lexicon`. Both databases are opened with `SQLITE_OPEN_READONLY`; build/config instructions for Gemini, Claude Desktop and Cursor are in `ric-mcp/README.md`. PRIVACY.md and SECURITY.md document this new data flow.
  新增 `ric-mcp/`：自包含的 macOS Swift 包（仅用 Foundation + SQLite3，无外部依赖），构建只读的本地 stdio MCP 服务。它实现 JSON-RPC 2.0（`initialize`、`notifications/initialized`、`tools/list`、`tools/call`），提供五个只读工具：`search_vocabulary`、`get_word_context`、`get_due_reviews`、`get_study_stats` 与 `lookup_lexicon`。两个数据库均以 `SQLITE_OPEN_READONLY` 打开；Gemini、Claude Desktop 与 Cursor 的构建和配置说明见 `ric-mcp/README.md`。PRIVACY.md 与 SECURITY.md 已记录该数据流。
- `SIGNING_MODE` now distinguishes `developer_id`, `self_signed` and `adhoc`. Identity selection prefers `Developer ID Application:` and falls back to `RiC Code Signing`; the self-signed lookup omits `security find-identity -v`, which filters out identities not trusted by the system in the temporary keychain. `developer_id` signs the app and timestamped DMG and notarizes/staples; `self_signed` signs the app and DMG without `--timestamp` and is never submitted to notarization, even when `APPLE_NOTARY_*` are configured.
  `SIGNING_MODE` 现区分 `developer_id`、`self_signed` 与 `adhoc`：身份选择优先 `Developer ID Application:`，再回退到 `RiC Code Signing`；查找自签身份时不加 `security find-identity -v`，以免临时钥匙串中未受系统信任的自签证书被过滤掉。`developer_id` 签 App、带时间戳签 DMG 并公证/装订；`self_signed` 不带 `--timestamp` 签 App 与 DMG，即使配置了 `APPLE_NOTARY_*` 也绝不送公证。

### Changed

- Restored passive clipboard monitoring (`Clipboard Monitoring` toggle in Settings → Capture, `passiveClipboardCaptureEnabled`, `clipboardCheckInterval` poll-interval slider in Advanced Options, and `Clipboard` polling/re-entrancy guards) alongside `⌘⇧L` active selection capture, so plain `⌘C` copies of English words/phrases are captured automatically again when enabled. Updated `PRIVACY.md`, `SECURITY.md`, `README.md`, and `README.zh-CN.md`.
  恢复被动剪贴板监听功能（在「设置 → 捕获」恢复「剪贴板监听」开关、`passiveClipboardCaptureEnabled`、高级选项中的 `clipboardCheckInterval` 轮询间隔滑块以及 `Clipboard` 轮询与防重入保护），与 `⌘⇧L` 主动划词并行工作；开启时普通 `⌘C` 复制英文词句会再次自动捕获。同步更新 `PRIVACY.md`、`SECURITY.md`、`README.md` 与 `README.zh-CN.md`。
- `workflow_dispatch` uses `allow_adhoc` (default `false`) instead of `require_signed`: tag pushes and default dispatches now fail when no valid certificate is available, and ad-hoc signing requires an explicit opt-in. `SECURITY.md` documents the three signing modes and the local certificate flow.
  `workflow_dispatch` 以默认关闭的 `allow_adhoc` 取代 `require_signed`：tag push 与默认手动触发在找不到有效证书时直接失败，ad-hoc 签名必须显式开启。`SECURITY.md` 已补充三种签名模式与本地证书生成流程。

### Fixed

- Release builds now use the pink RiC app icon from the asset catalog, matching the Debug configuration and the official brand mark; the unused Icon Composer book icon is excluded from the build.
  Release 构建改用 asset catalog 中的粉色 RiC 应用图标，与 Debug 配置及官方品牌标识保持一致；不再打包未使用的 Icon Composer 书本图标。

## [0.2.3] - 2026-12-05

### Added

- Configurable automatic update checking (off by default; launch / daily / weekly) with a local cooldown that honours GitHub's `Retry-After` / `X-RateLimit-Reset` on HTTP 403, so rate-limited checks are never repeated.
  可配置的自动更新检查（默认关闭；启动时/每天/每周），并在 HTTP 403 时按 `Retry-After` / `X-RateLimit-Reset` 设置本地冷却，避免限流期间重复请求。
- Verified in-app self-update: SHA-256 against the GitHub-published asset digest plus macOS code-signature validation (pinned to the app's designated requirement for signed builds), with atomic replace and rollback. A non-writable install folder falls back to a manual download path without requesting an administrator password.
  经过校验的应用内自更新：按 GitHub 公布的资产摘要做 SHA-256 校验并进行 macOS 代码签名校验（签名版本 pin 到 designated requirement），原子替换并支持回滚；安装目录不可写时不请求管理员密码，改为提供手动下载方案。
- Standard macOS `⌘,` shortcut to open the main window directly on the Settings section (or switch to Settings when already open), wired through a hidden main-menu item plus a local key monitor for the `LSUIElement` menu-bar app.
  新增标准 macOS `⌘,` 快捷键，可直接打开主窗口的「偏好设置」页（已打开时切换到该页）；通过隐藏主菜单项与本地按键监听兼容纯菜单栏应用。
- `AGENTS.md` documenting RiC's non-negotiable identity / storage / SwiftData schema / Xcode-project-membership boundaries and the required verification commands for AI coding agents.
  新增 `AGENTS.md`，记录 RiC 的标识、存储、SwiftData schema、工程文件成员关系等不可逾越的边界及必跑验证命令。
- A `site` job in CI that builds `span-site` on pull requests (`pnpm install --frozen-lockfile` + `pnpm run build`), so broken site changes are caught before merging to `master`.
  CI 新增 `site` job，在 PR 中构建 `span-site`（`pnpm install --frozen-lockfile` + `pnpm run build`），避免站点改动合并到 `master` 后才发现失败。
- Optional Apple notarization and stapling (`APPLE_NOTARY_KEY_BASE64` / `APPLE_NOTARY_KEY_ID` / `APPLE_NOTARY_ISSUER_ID`) with `spctl` validation for stable-signed releases, plus a `require_signed` dispatch input that forbids ad-hoc releases.
  稳定签名版本现支持可选 Apple 公证与装订（`APPLE_NOTARY_KEY_BASE64` / `APPLE_NOTARY_KEY_ID` / `APPLE_NOTARY_ISSUER_ID`）并通过 `spctl` 校验；新增 `require_signed` 手动触发选项以禁止 ad-hoc 发布。

### Changed

- Update trust model follows KuroCat: only the GitHub Release is authoritative; `tag_name` is validated before URL interpolation, download URLs are rebuilt from fixed constants plus the validated tag, and JSON-provided URLs are ignored. Auto-install requires the REST `asset.digest`; `SHA256SUMS.txt` is no longer used to authorise installation. No mirror, Appcast or extra backend was introduced.
  更新信任模型对齐 KuroCat：只有 GitHub Release 是权威来源；`tag_name` 在拼进 URL 前校验，下载地址由固定常量加校验过的 tag 重建，JSON 中的地址一律忽略；自动安装要求 REST `asset.digest`，`SHA256SUMS.txt` 不再作为安装授权。未引入镜像、Appcast 或额外后端。
- `PRIVACY.md` and `SECURITY.md` now document the opt-in automatic check, 403 cooldown, digest-pinned verification, code-signature check and no-privilege-escalation fallback.
  `PRIVACY.md` 与 `SECURITY.md` 已补充可选自动检查、403 冷却、摘要绑定校验、代码签名校验与不提权的降级方案。
- The vocabulary detail pane's "Learning Profile & Memory Data" header is now tappable across the whole row (title and status text), not just the disclosure chevron.
  词条详情的「学习档案与记忆数据」标题栏现在可整行点击展开 / 折叠（标题与状态文字均可），不再只能点箭头。
- Daily wordbook progress now lives on the Daily Wordbook tab; its limit, auto-speak, wordbook switching and cancellation controls are consolidated into a single Wordbook Settings popover, with the destructive cancellation gated behind it. The Lexicon Management page no longer shows a separate daily wordbook strip.
  每日词书进度移至「每日词书」页；额度、自动朗读、换词书与取消入口统一收进「词书设置」菜单，取消操作不再直接暴露在学习界面。词库管理页不再显示独立的每日词书横条。
- Capture now starts only from `⌘⇧L` selection capture; passive clipboard monitoring (the "Clipboard Monitoring" toggle and its polling timer) was removed as redundant. The `passiveClipboardCaptureEnabled` / `clipboardCheckInterval` preferences, the poll-interval slider, and the clipboard-only polling test were dropped. The clipboard is still read transiently in the selection-capture `⌘C` fallback and restored afterwards; no clipboard history is stored.
  捕获现在仅由 `⌘⇧L` 划词触发；被动剪贴板监听（「剪贴板监听」开关及轮询定时器）因功能重复被移除。相应的 `passiveClipboardCaptureEnabled` / `clipboardCheckInterval` 偏好、轮询间隔滑块与轮询测试一并删除。划词捕获的 `⌘C` 降级路径仍会临时读取并还原剪贴板，不保存剪贴板历史。
- Removed the Interface Layout switcher (standard/compact) from Settings; RiC now always uses the standard layout. The local `learningLayoutDensity` preference was dropped along with its unused localization strings.
  移除设置中的「界面布局」切换器（标准 / 紧凑），RiC 现固定使用标准布局；同时删除本地 `learningLayoutDensity` 偏好及其不再使用的本地化字符串。
- Preferences now uses a fixed, vertically centered icon-only tab rail between the sidebar and the main content; pages scroll independently while the four tabs (设置 / 捕获 / 词库 / 复习计划) stay in place, reusing the existing segmented control with no state-logic changes.
  偏好设置改为左侧边栏与主内容区之间固定垂直居中的纯图标导航；四个页签（设置 / 捕获 / 词库 / 复习计划）始终悬浮原位、主内容独立滚动，复用现有分段控件且不改动状态与切换逻辑。
- Unified every GitHub repository link on the canonical `ber-ners/LexiContext` slug (in-app update API, both READMEs, launch posts, and the release-payload test fixture).
  统一所有 GitHub 仓库链接为规范名称 `ber-ners/LexiContext`（应用内更新 API、两份 README、发布文案与测试夹具）。
- `PRIVACY.md` and `SECURITY.md` now document the user-triggered update check and installer/checksum download against `api.github.com` and GitHub Releases over HTTPS, move version references to v0.2.2, and reiterate that RiC performs no automatic update check on launch and sends no telemetry.
  `PRIVACY.md` 与 `SECURITY.md` 补充用户主动触发的更新检查及安装包/校验清单下载（HTTPS 访问 `api.github.com` 与 GitHub Releases），版本引用更新为 v0.2.2，并再次明确 RiC 不在启动时自动检查更新、也不发送遥测。
- `LexiconStore` now stamps SQLite `PRAGMA user_version` (starting at 1) and migrates legacy unversioned databases idempotently without rewriting existing rows.
  `LexiconStore` 写入 SQLite `PRAGMA user_version`（从 1 开始），幂等迁移历史未版本化数据库且不改写既有数据。
- CI, release and Pages workflows now pin every action to a verified commit SHA and use least-privilege `permissions`; all release runs are serialized, Pages deployment is restricted to `master`, and CI cancels superseded PR runs.
  CI、发布与 Pages 工作流现将所有 action 固定到已验证的 commit SHA 并采用最小权限；发布全局串行，Pages 部署仅限 `master`，CI 会取消被取代的 PR 运行。
- `SECURITY.md` now documents tag/commit immutability, fail-closed signing, optional notarization, and the fact that same-channel checksums are a corruption check rather than an independent authenticity proof.
  `SECURITY.md` 补充说明 tag/commit 不可覆盖、签名失败即中止、可选公证，以及同通道校验和只用于发现损坏而非独立证明真实性。
- Release notes in Settings are now rendered as clean plain text: Markdown markers and GitHub's auto-generated "Full Changelog" section are stripped.
  设置中的「更新说明」改为纯文本呈现：去除 Markdown 标记与 GitHub 自动生成的 "Full Changelog" 段落。

### Performance

- The application-icon cache is now bounded by both instance count (128) and an estimated pixel-memory cost (64 MB), creates a single thread-safe instance per bundle ID, and no longer leaks a file descriptor when `open` returns descriptor `0`. Backup validation checks marker filenames and batches file-attribute reads instead of re-enumerating and stat-ing the whole backup directory on every operation, and pruning no longer performs disk reads inside a sort comparator.
  应用图标缓存现同时限制实例数量（128）与估算像素内存（64 MB），按 bundle ID 线程安全地复用单一实例，并修复 `open` 返回描述符 `0` 时文件监听句柄泄漏。备份校验改为直接校验标记文件名并批量读取文件属性，不再每次操作都枚举并 stat 整个备份目录；清理旧备份也不再在排序比较器里反复读取磁盘。
- A bounded regex cache compiles fixed patterns once instead of on every call across the capture filter pipeline, cloze generation, release-note formatting, version-tag validation and Anki export. Capture deduplication prunes expired keys in place, `LexiconMatcher` indexes lookups by source and lowercases the query once, and daily-wordbook selection, learning analytics and backup pruning precompute sort keys (using `max(by:)` where only the best item is needed) to avoid repeated allocations in sort comparators on large lexicons.
  新增有界正则缓存：划词过滤、完形填空生成、更新说明格式化、版本 tag 校验与 Anki 导出中的固定正则只编译一次，不再每次调用都重新编译。捕获去重改为就地清理过期键；`LexiconMatcher` 按词库建立索引并将查询词只小写化一次；每日词书选词、学习统计与备份清理预计算排序键（只需最优项处改用 `max(by:)`），避免大词库下排序比较器反复分配临时对象。
- Review ratings and study-time crediting are now deferred and coalesced until after the card-transition animation, with an immediate flush when leaving Review or quitting, so rapid grading stays responsive. The menu-bar popover keeps its SwiftUI host view alive after closing to avoid rebuild stutter; animations use unified signatures without stacked `.animation(value:)` modifiers, heavy backdrops use `drawingGroup` and static fills instead of per-frame offscreen material sampling, and expensive derived data (dictionary entries, collocations, calendar and analytics snapshots) is prepared off the main thread. The views added in PR #3 (lexicon cards, date picker, review and settings) were tuned for smoother animation, and Reduce Motion is honoured throughout.
  复习评分与学习时长抵扣现延迟并合并到切卡动画之后，离开复习页或退出应用时立即落盘，连续快速评分因此不再卡顿。菜单栏弹窗关闭后保留 SwiftUI 宿主视图以避免再次打开时重建卡顿；动画改用统一签名、不再叠加 `.animation(value:)`，重型背景改用 `drawingGroup` 与静态填充替代逐帧离屏材质采样，词典释义、搭配、日历与统计快照等昂贵派生数据改为在后台线程准备。PR #3 新增的视图（词库卡片、日期选择、复习与设置）也一并优化动画流畅度，并全程遵循「减弱动态效果」。

### Fixed

- The vocabulary date picker's monthly bar chart now shows the recent word-count distribution across all days instead of only the focused day. Its `activeDays` are aggregated from the full vocabulary history, independent of the `dateScope` used by the word list.
  修复词库日期选择弹层月度柱状图：现在显示最近所有日期的词数分布，而非只有聚焦当天一根柱。柱状图的 `activeDays` 从完整词汇历史聚合，不再受词表当前日期范围裁剪。
- `release.yml` now validates the pushed tag on `push` events instead of relying on the empty `inputs.tag`, rejects mismatched manual tags, checks tag ↔ `HEAD` commit alignment, refuses to overwrite published releases, reads `MARKETING_VERSION` from the app target's Release build settings, and verifies the built app's `CFBundleShortVersionString`.
  修复 `release.yml` 在 push 时未校验实际 tag、静默覆盖手动指定 tag、未核对 tag 与 `HEAD` commit、可能覆盖已发布 Release、从 pbxproj 首处文本猜测版本号以及未核对产物版本号等问题。
- LearningCore membership checks now verify normalized paths, `PBXFileReference`, `PBXBuildFile` and `PBXSourcesBuildPhase` membership (and detect stale entries) in both CI and the release workflow.
  CI 与发布工作流中的 LearningCore 成员检查现校验规范化路径、`PBXFileReference`、`PBXBuildFile` 与 `PBXSourcesBuildPhase` 成员关系，并检测陈旧引用。
- Signing now fails closed on partial credentials, failed import or a missing `Developer ID Application:` identity; the temporary `.p12` and keychain are removed and the original keychain search list is restored on every run.
  签名流程现对凭据不完整、导入失败或缺少 `Developer ID Application:` 身份直接失败；每次运行结束都会删除临时 `.p12` 与钥匙串并恢复原有钥匙串搜索列表。

## [v0.2.2] — 2026-12-03

### Added

- Bilingual community launch drafts in `docs/LAUNCH_POSTS.md`.
  新增双语社区发布草稿 `docs/LAUNCH_POSTS.md`。
- Automated [release workflow](.github/workflows/release.yml): `v*` tag / `workflow_dispatch` on `macos-26`, tag ↔ `MARKETING_VERSION` validation, SwiftPM and Xcode unit tests, optional stable signing certificate import (ad-hoc fallback with a `::warning::`), `RiC-${TAG}.zip`, `RiC-${TAG}.dmg`, `SHA256SUMS.txt`, and automatic GitHub Release publication.
  自动发布工作流：`v*` tag / `workflow_dispatch` 在 `macos-26` 上运行，校验 tag 与 `MARKETING_VERSION`，运行 SwiftPM 与 Xcode 单元测试，可选导入稳定签名证书（未配置时以 `::warning::` 回退 ad-hoc），产出 `RiC-${TAG}.zip`、`RiC-${TAG}.dmg`、`SHA256SUMS.txt` 并自动发布 GitHub Release。
- [PRIVACY.md](PRIVACY.md), [SECURITY.md](SECURITY.md), [CONTRIBUTING.md](CONTRIBUTING.md): bilingual data-flow inventory, vulnerability reporting and security boundary, local build/test and `LearningCore` ↔ `project.pbxproj` synchronization rules.
  新增双语隐私说明、漏洞报告与安全边界、本地构建/测试及 `LearningCore` ↔ `project.pbxproj` 同步规范。
- Download verification instructions in both READMEs (`shasum -a 256 -c SHA256SUMS.txt`) and a short note about signature continuity for macOS Accessibility permission.
  两份 README 增加下载校验说明和签名连续性对辅助功能权限影响的提示。

### Fixed

- `release.yml` could not be dispatched because `runner.temp` was used in job-level `env`; the staging directory is now defined at step level.
  修复 `release.yml` 因在 job 级 `env` 使用 `runner.temp` 而无法被 `workflow_dispatch` 解析的问题，暂存目录改为 step 级定义。
- `Defaults.Serializable` conformances were inferred as MainActor-isolated under Swift 6.2's `InferIsolatedConformances`, so enum-valued `Defaults.Key` defaults failed to compile on the `macos-26` runner; the conformances are now explicitly `nonisolated`.
  修复 Swift 6.2 的 `InferIsolatedConformances` 将 `Defaults.Serializable` 一致性推断为 MainActor 隔离，导致 `macos-26` runner 上枚举型 `Defaults.Key` 默认值编译失败的问题；相关一致性现显式标注 `nonisolated`。
- The source-app insight test hardcoded the Chinese “未知应用” label and failed under the English-language CI runner, triggering `retryOnFailure` on stateful tests; the assertion is now locale-independent.
  来源应用统计测试硬编码中文“未知应用”标签，在英文 CI runner 上失败并触发有状态用例重试；断言现与语言无关。

### Removed

- Removed the two in-repo 1080p60 promo MP4s (~68 MB total). The repository now keeps lightweight screenshots only; full demo videos are hosted on GitHub Releases / the project site.
  移除仓库内两段 1080p60 宣传 MP4（合计约 68 MB）。仓库仅保留轻量截图，完整演示视频改由 GitHub Releases / 项目官网托管。

## [v0.2.1] — 2026-12-03

### Changed

- Rebranded the app to **RiC (Recall in Context)** with a refreshed app icon and updated English/Chinese READMEs.
  品牌更名为 **RiC（Recall in Context）**，更新应用图标与中英文 README。
- Refreshed the project site with updated copy, statistics charts, and scroll animations, with automatic GitHub Pages deployment.
  更新项目官网文案、统计图表与滚动动效，并配置 GitHub Pages 自动部署。
- Fixed the pnpm version configuration in the GitHub Pages workflow.
  修复 GitHub Pages 工作流的 pnpm 版本配置。

## [v0.2.0] — 2026-12-03

### Added

- Expanded FSRS and core test coverage, including cross-timezone/daylight-saving and concurrency edge cases.
  扩充 FSRS 与核心测试覆盖，包含跨时区/夏令时及并发边界场景。

### Changed

- **Performance:** early clipboard preflight before Accessibility probes, batched SQLite lexicon lookups, paged review/wordbook queries, domain-scoped analytics/workbench invalidation, deferred menu bar popover initialization, and large-text clipboard truncation.
  **性能：** 剪贴板大文本前置截断、Accessibility 探测前无上下文预过滤、SQLite 批量词库匹配、复习队列与每日词书分页查询、工作台与统计按域失效刷新、菜单栏弹窗延迟初始化。
- **Data consistency:** explicit SwiftData commit boundaries for batch phrase extraction/rematching, coordinated SQLite/SwiftData lexicon updates with startup reconciliation, and unified AI enrichment request ownership with cancellation-aware backoff.
  **数据一致性：** 短语拆词与重匹配使用显式 SwiftData 提交边界，词库管理增加 SQLite/SwiftData 双存储协调与启动对账，AI 释义补充统一请求归属与可取消退避重试。
- **UI:** updated app icon, modularized settings pages, and refreshed landing page.
  **界面：** 更新应用图标、拆分模块化设置页面、改版落地页。

## [v0.1.0] — 2026-11-29

### Added

- First RiC/LexiContext release: local-first vocabulary capture from selection or clipboard, offline ECDICT-based lexicon matching, FSRS spaced repetition with original-sentence review, daily wordbook, and learning statistics.
  首个 RiC/LexiContext 版本：从划词或剪贴板本地收录生词、离线 ECDICT 词库匹配、FSRS 间隔重复与原句复习、每日词书及学习统计。
- Bundled 13 ECDICT-based lexicons plus CSV/TSV/JSON/plain-text import, per-app and regex capture filters, and three workbench themes.
  内置 13 套 ECDICT 词库，支持 CSV/TSV/JSON/纯文本导入、应用与正则过滤规则及三套工作台主题。
- Ships alongside the unmodified upstream Maccy 2.8.0 clipboard-history app.
  同时附带未修改的上游 Maccy 2.8.0 剪贴板历史应用。
