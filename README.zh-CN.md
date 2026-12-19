<div align="center">

# RiC

**RiC（Recall in Context）— 本地优先的 macOS 菜单栏情境英语学习工具，在阅读中收录词句并结合原句上下文记忆。**

[English](README.md) · **简体中文**

[![CI](https://github.com/ber-ners/RiC/actions/workflows/ci.yml/badge.svg?branch=master)](https://github.com/ber-ners/RiC/actions/workflows/ci.yml)
[![Latest Release](https://img.shields.io/github/v/release/ber-ners/RiC?style=flat-square&color=6366F1)](https://github.com/ber-ners/RiC/releases/latest)
![macOS 14+](https://img.shields.io/badge/macOS-14%2B-111827?style=flat-square&logo=apple&logoColor=white)
![Swift 6](https://img.shields.io/badge/Swift-6-F05138?style=flat-square&logo=swift&logoColor=white)
![FSRS](https://img.shields.io/badge/间隔重复-FSRS-EC4899?style=flat-square)
![Local SQLite](https://img.shields.io/badge/本地存储-SQLite-10B981?style=flat-square)
[![License: MIT](https://img.shields.io/badge/License-MIT-3B82F6?style=flat-square)](LICENSE)

<br/>

<img src="docs/images/vocabulary-workbench.png" alt="RiC 词汇库界面（磨砂玻璃主题）" width="880"/>

<br/><sub><i>划词收录 → 本地查词 → FSRS 原句复习</i></sub>

<p align="center">
  <a href="https://github.com/ber-ners/RiC/releases/latest">在 GitHub Releases / 项目官网观看完整演示视频</a>
  · 仓库仅保留轻量截图，避免克隆体积膨胀
</p>

</div>

<br/>

RiC 是一款本地优先的 macOS 菜单栏英语学习工具。阅读时遇到想记的单词、短语或句子，可以直接划词或复制收录、即时匹配本地词库释义，再按 FSRS 间隔重复计划复习。当来源应用提供上下文时，RiC 会连同原句和来源应用一并保存。

## 同时使用 RiC 和 Maccy

这个仓库包含两个独立的 macOS 菜单栏应用。可以单独启动任意一个，也可以同时运行。

| 应用 | 用途 | 默认快捷键 |
| --- | --- | --- |
| **RiC** | 收录带语境的英文词句，匹配本地词库，安排间隔复习。 | `⌘⇧L` 收录选中的文本，`⌘⇧E` 打开学习窗口。 |
| **原版 Maccy 2.8.0** | 管理剪贴板历史，支持搜索、置顶和 Paste Stack。 | `⌘⇧C` 打开剪贴板历史。 |

两个应用都可以读取 macOS 系统剪贴板。复制一段英文时，Maccy 可以把它加入剪贴板历史；开启「剪贴板监听」后，如果文本符合收录规则，RiC 也会自动把它存入词汇库（也可以选中文本直接按 `⌘⇧L` 划词捕获）。两个应用各自保存记录和设置。按住 `⌥` 点击 RiC 的菜单栏图标，可以暂停词句收录，Maccy 仍可继续记录剪贴板历史。

---

## 快速开始

<table>
<tr>
<td width="58%" valign="top">

1. **下载安装或源码构建**：从 [GitHub Releases](https://github.com/ber-ners/RiC/releases/latest) 下载最新 `.dmg` / `.zip` 安装包，或在 Xcode 中自行构建运行（参见[从源码构建](#从源码构建)）。Release 附带 `SHA256SUMS.txt`，可在下载目录运行 `shasum -a 256 -c SHA256SUMS.txt` 校验。
2. **安装词库**：点击菜单栏图标或按 `⌘⇧E` 打开学习窗口，进入「词库管理」启用内置 ECDICT 词库或导入自定义词库。
3. **阅读中捕获**：在其他应用中选中英文并按 `⌘⇧L` 划词收录（需在「系统设置 → 隐私与安全性 → 辅助功能」中授权 RiC）；开启「剪贴板监听」后，也可直接按 `⌘C` 复制，符合过滤规则的文本会自动收录。
4. **查词与复习**：从菜单栏弹窗随时快速查词，在「词汇库」查看释义与原句，或进入「原句复习」练习到期词条。按住 `⌥` 点击菜单栏图标可一键暂停或恢复捕获。

收录短语和句子时默认保留整段文本。设置现为独立双栏浮动窗口（`⌘,`），左侧图标导航包含「外观 / 快捷键 / 捕获 / 词库 / 复习计划 / 集成 / 关于」七个分组（并保留主窗口内嵌回退）。可在「外观」定制明暗基调、玻璃/纯色与强调色；在「捕获」开启自动拆词、调整收录规则、配置应用黑白名单、自定义正则表达式、内置内容过滤与敏感剪贴板类型（UTI）豁免；在「集成」查看本地 `ric` CLI 状态与诊断；在「关于」检查更新。

</td>
<td width="42%" align="center" valign="middle">
<img src="docs/images/menubar-popover.png" alt="RiC 菜单栏弹窗" width="330"/>
<br/><sub><i>菜单栏弹窗：即时查词录入、捕获状态开关、今日概览与最近收录</i></sub>
</td>
</tr>
</table>

### 发布完整性与签名

Release 由 [`release.yml`](.github/workflows/release.yml) 在 `macos-26` 上自动构建（预构建产物面向 Apple Silicon / `arm64`，Intel Mac 请从源码构建）：先校验 tag 与工程 `MARKETING_VERSION` 一致、跑完测试与本地化校验、打印应用签名 `designated requirement`，再发布 `.zip`、`.dmg` 与 `SHA256SUMS.txt`。本项目有意采用**稳定的自签证书（`RiC Code Signing`）**而非付费 Apple Developer ID / 公证，既保持开源零门槛，又保证跨版本签名身份不变，使 macOS 保留已授予的「辅助功能」权限并支持应用内更新签名校验。首次打开时因未公证可能触发 Gatekeeper 提示——请右键 `RiC.app` → **打开**（或在「系统设置 → 隐私与安全性 → 仍要打开」放行），或在终端执行：

```sh
xattr -d com.apple.quarantine /Applications/RiC.app
```

从 master 手动运行时默认仅演练签名和打包。发布须使用 v0.2.4 的签名证书。安全边界见 [SECURITY.md](SECURITY.md)，数据处理见 [PRIVACY.md](PRIVACY.md)。

### 应用内更新

「设置 → 版本与更新」可手动检查新版本；可选的自动检查默认关闭，开启后按启动时 / 每天 / 每周运行，并在 GitHub 限流时按本地冷却间隔跳过检查。发现新版本后可选择「下载并校验」或「自动安装」：安装包限制 256 MB，按 GitHub Release 公布的 SHA-256 摘要校验，解压后的 app 还必须通过 macOS 代码签名校验才会分步替换当前版本（支持回滚）。若安装目录不可写，RiC 会转为提供手动下载方案，绝不请求管理员密码。

### Agent CLI（`ric`）

仓库还提供原生、本地优先的 Agent CLI（`ric`），输出结构化 JSON、无第三方依赖。它复用应用自身的匹配、收录、FSRS、统计与导出逻辑，无需应用运行即可离线使用，支持查词、保留语境的收录、筛选、复习、掌握度/统计、导出、校验备份、词库管理与 JSON/NDJSON 批处理。

```sh
scripts/install-ric-cli.sh          # 本地安装到 ~/.local，无需 sudo
export PATH="$HOME/.local/bin:$PATH"
ric version && ric doctor
ric lexicon lookup ephemeral
ric vocab capture ephemeral --context "Cherry blossoms are ephemeral." --source-app Safari
ric review queue --limit 10 --fields cardCount,dueTotal,cards
ric schema                          # 机器可读的命令/选项/错误契约
```

读取与 dry-run 单独执行、以及全部为读取/dry-run 的批次以只读方式打开数据库；含真实写入的混合批次则整批使用单一读写会话。写入前做 schema 预检、使用本地锁串行化、失败回滚，并在成功后通知运行中的应用刷新。Agent 使用说明见 [`SKILL.md`](SKILL.md)，命令与 JSON 参考见 [`docs/CLI.md`](docs/CLI.md)，安装、更新、卸载与 App/CLI 版本兼容见 [`docs/INSTALL_AND_UPDATE.md`](docs/INSTALL_AND_UPDATE.md)。独立的只读 [`ric-mcp`](ric-mcp/README.md) 服务仍可用于只需只读访问的 MCP 客户端。

---

## 主要功能

### 词汇库与原句语境
- 支持按日期或全局搜索已收录的单词、释义与原句上下文，按来源应用与时间归档整理。
- 详情页集成美式/英式发音朗读、助记笔记、情境例句、高频搭配与 macOS 系统词典详释。
- 可从菜单栏快速查词并手动收录，也可对已保存的短语或长句按需提取单词。

### FSRS 间隔重复与原句复习
- 基于 FSRS 算法按「忘记 / 困难 / 记得 / 简单」四档评分动态安排复习间隔，提供键盘快捷键（`Space`、`1`–`4`、`Tab`、`M`）高效刷卡。
- 卡片直接呈现词条所在原句、来源应用标签与发音控制；可将任意已安装词库设为「每日词书」，与阅读时收录的生词合并练习。

<p align="center">
  <img src="docs/images/review-session.png" alt="RiC FSRS 原句复习界面" width="840"/>
</p>

### 13 套内置本地词库与自定义导入
- 应用内置 **13 套 ECDICT 词库**，覆盖中考、高考、四级（CET-4）、六级（CET-6）、考研、雅思（IELTS）、托福（TOEFL）、GRE、牛津 3000、柯林斯高频词、BNC/COCA 万词高频、医学英语与计算机英语。
- 支持导入 ECDICT CSV、自定义 CSV/TSV（交互式列映射）、JSON 与纯文本词表，支持拖拽文件导入、重新匹配已有未匹配词条，以及将旧版内置词库无损更新为 ECDICT（保留全部词汇与复习历史）。
- 支持将任意词库设为「每日词书」并自定义每日新学词数上限。

<p align="center">
  <img src="docs/images/lexicon-management.png" alt="RiC 本地词库管理界面" width="840"/>
</p>

### 学习统计与活动热力图
- 实时追踪今日新词、今日复习、今日与本月有效学习时长，以及待复习队列余量。
- 提供近 5 天学习趋势折线图、按来源应用（含真实应用图标）与词库标签分布洞察，以及 GitHub 风格学习活动热力图。

<p align="center">
  <img src="docs/images/statistics-dashboard.png" alt="RiC 学习统计中心界面" width="840"/>
</p>

### 三套工作台视觉主题
可在左侧导航栏底部随时切换：**磨砂玻璃**（窗口级背景模糊 + 冷灰着色，顶部主图）、**曜石深色**（炭灰画布、冷白文字与青色强调）与浅色的**纸感浅色**（纯净白画布配深青强调）。

<table>
<tr>
<td align="center" width="50%">
  <img src="docs/images/theme-dark-pink.png" alt="曜石深色主题"/>
  <br/><sub><b>曜石深色（炭灰高对比）</b></sub>
</td>
<td align="center" width="50%">
  <img src="docs/images/theme-light-reading.png" alt="纸感浅色主题"/>
  <br/><sub><b>纸感浅色（浅色专注阅读）</b></sub>
</td>
</tr>
</table>

### v0.2.2 之后更新亮点
- **经过校验的自更新**：手动或可选自动检查更新（默认关闭），SHA-256 与代码签名双重校验、分步替换并支持回滚，全程不提权。
- **纵向设置与界面打磨**：四页签图标导航、各页独立滚动；每日词书进度移至独立页并统一收进「词书设置」菜单；学习档案标题栏整行可点；月度柱状图基于完整词汇历史统计。
- **存储与捕获提速**：有上限并按内存成本回收的图标缓存、更轻量的备份校验与清理、有界正则缓存及预计算排序键，覆盖划词过滤、词库匹配、每日词书选词与学习统计。
- **更流畅的界面**：复习评分延迟到切卡动画后合并落盘、菜单栏弹窗复用宿主视图、统一动画签名与更轻量的合成方式，并全程遵循「减弱动态效果」。

### v0.2.0 更新亮点
- **更低内存占用与更快响应**：剪贴板大文本前置截断、Accessibility 探测前先做无上下文预过滤、SQLite 批量词库匹配、复习队列与每日词书分页查询、工作台与统计按域失效刷新，以及菜单栏弹窗按需延迟初始化。
- **更可靠的数据一致性**：短语拆词与重匹配改用显式 SwiftData 提交边界，词库管理增加 SQLite/SwiftData 双存储协调与启动对账，AI 释义补充统一请求归属与可取消退避重试。
- **界面与工程完善**：更新应用图标、拆分模块化偏好设置页面，并补充 FSRS 跨时区/夏令时与并发边界回归测试。

---

## 数据与隐私

- **默认本地运行。** 收录、词库匹配与 FSRS 复习无需账号或 API 密钥。学习记录与词库索引分别保存在 `~/Library/Application Support/LexiContext/` 下的 `Learning.sqlite` 和 `Lexicon.sqlite` 中。
- **可选接入 DeepSeek。** 自动补充释义默认关闭。主动触发 AI 释义或拆词时，待处理文本及可用上下文会发送到你配置的接口。开启自动补充释义后，新收录且未匹配本地词库的词条及其可用原句也会自动发送。API 密钥存储在 **macOS 钥匙串**中（`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`），旧版本用户升级后首次启动会自动无损迁移。
- **剪贴板处理。** 开启「剪贴板监听」后，RiC 会轮询系统剪贴板并自动收录符合规则的纯文本复制（不保存剪贴板历史）。在 `⌘⇧L` 划词时若无法通过辅助功能直接读取选中文本，应用也会通过模拟复制取词再还原剪贴板；若剪贴板内容无法完整保存或超过 64 MiB，则跳过模拟复制，且还原前会检查剪贴板是否发生了新的变化。

---

## 从源码构建

RiC 支持 **macOS 14（Sonoma）**及以上版本。构建需要 **Xcode 和 macOS 26 或更新版本的 SDK**。

打开要构建的应用对应的工程。两个工程都使用 **Maccy** 方案，选择 **My Mac** 后按 `⌘R` 即可启动。

| Xcode 工程 | 构建产物 | Bundle ID |
| --- | --- | --- |
| 仓库根目录的 [Maccy.xcodeproj](Maccy.xcodeproj) | `RiC.app` | `com.lexicontext.app` |
| [OriginalMaccy/Maccy.xcodeproj](OriginalMaccy/Maccy.xcodeproj) | `Maccy.app` | `org.p0deje.Maccy` |

原版的上游源码版本及命令行构建方式见 [OriginalMaccy README](OriginalMaccy/README.md)。

> 构建 RiC 的 Debug 版本时，可在根目录工程的 `Maccy` target 的 **Signing & Capabilities** 中设置自己的 Apple Development **Team**（`DEVELOPMENT_TEAM`）。重新构建时保持签名一致，可以避免反复弹出 macOS 钥匙串授权提示。

<details>
<summary>RiC 命令行构建与测试</summary>

在仓库根目录运行。

```sh
# 构建 macOS 应用
xcodebuild -project Maccy.xcodeproj -scheme Maccy -configuration Debug -destination 'platform=macOS' build

# 运行 Xcode 单元测试
xcodebuild -project Maccy.xcodeproj -scheme Maccy -destination 'platform=macOS' -only-testing:MaccyTests test

# 运行 SwiftPM 核心与 CLI 测试（swift-testing）
swift test

# 构建 Agent CLI（或使用 scripts/install-ric-cli.sh 本地安装）
swift build -c release --product ric

# 在已登录的 macOS 桌面会话中运行菜单栏 UI 测试
xcodebuild -project Maccy.xcodeproj -scheme Maccy -destination 'platform=macOS' -only-testing:MaccyUITests -parallel-testing-enabled NO test
```

</details>

---

## 许可证与致谢

RiC 基于 Alexey Rodionov 和贡献者开发的 Maccy，按 MIT 许可证发布。
[MIT 许可证](LICENSE) · [第三方组件声明](THIRD_PARTY_NOTICES.txt) · [Maccy 上游](https://github.com/p0deje/Maccy) · [上游英文 README](README.upstream.md) · [上游中文 README](README.upstream.zh-CN.md)

内置词库选自 ECDICT，每套词库按词头去重，并保留可用的原始释义、音标和词性。
[ECDICT 仓库](https://github.com/skywind3000/ECDICT) · [ECDICT 许可证](Maccy/Resources/Lexicons/ECDICT-LICENSE.txt)
