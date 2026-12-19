# RiC Launch Posts / RiC 发布文案

Ready-to-adapt drafts for community launch. Replace `<...>` placeholders and attach one or two screenshots from `docs/images/` before posting.

社区发布用草稿。发帖前替换 `<...>` 占位符，并附上 `docs/images/` 中的一两张截图。

- Project / 项目主页：https://github.com/ber-ners/RiC
- Download / 下载：https://github.com/ber-ners/RiC/releases/latest

> These are drafts only — posting to external communities is intentionally left to the maintainer.
> 这些只是草稿，发布到外部社区由维护者本人完成。

---

## 中文版 · V2EX

**标题：做了个本地优先的 macOS 菜单栏英语学习工具 RiC，划词即收录原句，FSRS 复习**

正文：

最近把一个自用工具开源了，叫 **RiC（Recall in Context）**，macOS 14+，Swift 6 写的，菜单栏常驻。

痛点很简单：以前用 Anki 背单词，卡片上只有孤零零一个词和释义，遇到这个词在真实文章里的用法还是记不牢。所以 RiC 的思路是——**收录的时候把原句一起存下来**：

- 在任意 App 里选中英文词/短语/整句，按 `⌘⇧L` 收录；来源 App 能提供上下文时，原句和来源应用会一起保存。
- 菜单栏点一下就能离线查词，不用切窗口、不联网。
- 复习按 **FSRS** 排程，四档评分（Again / Hard / Good / Easy），直接在你自己收录的原句里回忆，而不是看脱离语境的卡片。
- 内置 **13 套 ECDICT 词库**（中考/高考/CET-4/6/考研/雅思/托福/GRE/牛津 3000/Collins 高频/BNC-COCA 10k/医学/计算机），也支持导入自定义 CSV/TSV/JSON。
- 数据默认全在本地：`~/Library/Application Support/LexiContext/` 下的 SQLite，无需账号、无需 API Key。需要 Anki 的话可以导出 Anki 兼容 TSV 或 Markdown 复习笔记。
- AI 增强（DeepSeek）是可选且默认关闭的，密钥存 Keychain。

GitHub：https://github.com/ber-ners/RiC
Release：https://github.com/ber-ners/RiC/releases/latest

MIT 协议，欢迎 issue / PR。我自己是开发者，第一次发，轻拍。

---

## 中文版 · 少数派

**标题：不联网、不建卡：我用菜单栏工具 RiC 把「读到的句子」变成复习卡片**

正文：

背单词最尴尬的地方，往往是「这个词我认识，但放到句子里就反应不过来」。问题不在词表，而在收录时把语境丢掉了。

**RiC（Recall in Context）** 是我为此做的一个本地优先的 macOS 菜单栏应用，现在开源了。它的工作流只有三步：

1. **划词收录**：在任何 App 里读英文，选中词、短语或整句，按 `⌘⇧L`。RiC 会尽可能把原句和来源应用一起留下来——你以后复习的不是「resilience / 韧性」，而是你当时真正读到的那句话。
2. **本地查词**：点菜单栏图标即可离线匹配词库，支持 **13 套内置 ECDICT 词库**（从中学考试到 GRE、雅思托福，再到医学与计算机英语），也能导入自己的 CSV/TSV/JSON 词表。
3. **原句复习**：用 **FSRS** 间隔重复算法排程，四档评分带下次间隔预览；复习界面直接显示原句、来源和发音，快捷键 `1`–`4` / 空格即可完成一轮。

几个我比较在意的细节：

- **本地优先**：收录、查词、复习都不需要账号和网络，学习记录在 `Learning.sqlite`，词库索引在 `Lexicon.sqlite`，都在 `~/Library/Application Support/LexiContext/`。
- **不绑架数据**：随时可以导出 **Anki 兼容 TSV** 或结构化 Markdown 笔记，标签、FSRS 状态、复习次数、原句都会带上。想搬家随时搬。
- **不偷偷联网**：可选的 DeepSeek 增强默认关闭；开启后密钥只存系统 Keychain，只发送你主动触发的相关文本。
- **菜单栏体验**：`⌘⇧L` 收录，`⌘⇧E` 打开学习窗口；`⌥`-点击图标可临时暂停收录。还有热力图统计和几套主题可换。

仓库里放了 1.2 MB 的首屏动图，30 秒看完整个流程；完整宣传视频在 GitHub Releases 和项目官网。

GitHub：https://github.com/ber-ners/RiC
下载：https://github.com/ber-ners/RiC/releases/latest

macOS 14+ / Swift 6 / MIT。数据在你的机器上，也在你手里。

---

## English · r/macapps

**Title: RiC — a local-first menu bar app for learning vocabulary from sentences you actually read (open source)**

Post:

I built a small macOS menu bar app for myself and just open-sourced it, figured some here might like it.

**RiC (Recall in Context)** captures English words, phrases, or full sentences from whatever you're reading, keeps the original sentence and source app when available, and reviews them with FSRS spaced repetition — inside that original sentence, not on a context-free flashcard.

What it does:

- Press `⌘⇧L` on selected text in any app to capture it; `⌘⇧E` opens the learning window. Option-click the menu bar icon to pause capture.
- Instant **offline** lookup from the menu bar with **13 bundled ECDICT-based lexicons** (school exams, CET-4/6, postgrad, IELTS, TOEFL, GRE, Oxford 3000, Collins, BNC/COCA, medical, computing), or import your own CSV/TSV/JSON.
- **FSRS** scheduling with four ratings and live interval previews; review with your own original sentences, source app, and audio.
- **Local by default**: no account, no API key, no cloud. Everything lives in SQLite under `~/Library/Application Support/LexiContext/`.
- Export to **Anki-compatible TSV** or Markdown review notes whenever you want to leave. Optional DeepSeek enrichment is off by default and its key is stored in the macOS Keychain.
- Activity heatmap and a few workbench themes. macOS 14+, Swift 6, MIT.

Screenshots are in the repo under `docs/images/`.

Repo: https://github.com/ber-ners/RiC
Download: https://github.com/ber-ners/RiC/releases/latest

Disclosure: I'm the developer. Happy to answer questions about the implementation — the whole thing is on GitHub.

---

## English · r/languagelearning

**Title: I stopped making isolated flashcards — this app reviews words inside the sentences I found them in (FSRS, offline, Anki export)**

Post:

Wanted to share an approach that fixed a problem I had for years: I could recognize a word on a flashcard but still froze when it showed up in a real sentence, because the card never had the sentence.

So I made **RiC (Recall in Context)**, a macOS menu bar app that saves the **original sentence and source app** alongside anything you capture, then reviews the word *inside that sentence* using FSRS spaced repetition.

The workflow is basically:

1. Read in any app, select a word/phrase/sentence, press `⌘⇧L`. RiC keeps the surrounding sentence when the source app exposes it.
2. Look it up offline from the menu bar — **13 bundled ECDICT lexicons** (CET, IELTS, TOEFL, GRE, Oxford 3000, Collins, BNC/COCA, medical, computing...) plus imports.
3. Review due cards with FSRS (Again / Hard / Good / Easy, with interval previews). You're recalling the meaning in the sentence you actually read, not a made-up example.
4. Export to **Anki TSV** or Markdown notes if you want your data elsewhere.

Why it might be useful for this sub:

- **Local-first**: capture, lookup, and review work without an account or internet. Data is SQLite on your Mac.
- **Context is the unit**: the original sentence survives capture → lookup → review → export.
- **No lock-in**: Anki-compatible TSV and Markdown export; MIT licensed and open source.
- Optional AI enrichment exists but is off by default — nothing is sent anywhere unless you trigger it.

It's free and open source: https://github.com/ber-ners/RiC
Releases: https://github.com/ber-ners/RiC/releases/latest

Disclosure: I made it. Not selling anything — just curious whether other people find the "review in the original sentence" idea as useful as I did, and happy to hear criticism about the learning workflow.
