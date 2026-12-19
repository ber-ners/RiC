<div align="center">

# RiC

**RiC (Recall in Context) — local-first macOS menu bar app for learning English vocabulary in context.**

**English** · [简体中文](README.zh-CN.md)

[![CI](https://github.com/ber-ners/RiC/actions/workflows/ci.yml/badge.svg?branch=master)](https://github.com/ber-ners/RiC/actions/workflows/ci.yml)
[![Latest Release](https://img.shields.io/github/v/release/ber-ners/RiC?style=flat-square&color=6366F1)](https://github.com/ber-ners/RiC/releases/latest)
![macOS 14+](https://img.shields.io/badge/macOS-14%2B-111827?style=flat-square&logo=apple&logoColor=white)
![Swift 6](https://img.shields.io/badge/Swift-6-F05138?style=flat-square&logo=swift&logoColor=white)
![FSRS](https://img.shields.io/badge/Spaced%20Repetition-FSRS-EC4899?style=flat-square)
![Local SQLite](https://img.shields.io/badge/Storage-Local%20SQLite-10B981?style=flat-square)
[![License: MIT](https://img.shields.io/badge/License-MIT-3B82F6?style=flat-square)](LICENSE)

<br/>

<img src="docs/images/vocabulary-workbench.png" alt="RiC Vocabulary Library in Aurora Pink Glass theme" width="880"/>

<br/><sub><i>Capture in context → look up offline → review with FSRS</i></sub>

<p align="center">
  <a href="https://github.com/ber-ners/RiC/releases/latest">Watch the full video demo on GitHub Releases / the project site</a>
  · lightweight screenshots are kept in-repo so cloning stays small
</p>

</div>

<br/>

RiC lets you capture English words, phrases, or full sentences right as you read in any macOS app, match them instantly against offline lexicons, and review them later with FSRS spaced repetition. Whenever the source app exposes surrounding text, RiC preserves the original sentence and source app alongside your entry.

## Using RiC and Maccy together

This repository contains two independent macOS menu bar apps. You can launch either app on its own or run both at the same time.

| App | What it handles | Default shortcuts |
| --- | --- | --- |
| **RiC** | Captures English vocabulary in context, looks up definitions in local lexicons, and schedules reviews. | `⌘⇧L` captures selected text. `⌘⇧E` opens the learning window. |
| **Original Maccy 2.8.0** | Manages clipboard history, including search, pinning, and Paste Stack. | `⌘⇧C` opens clipboard history. |

Both apps can read the macOS clipboard. When you copy an English phrase, Maccy can add it to clipboard history, and RiC can save it to your vocabulary library if **Clipboard Monitoring** is enabled and it matches your capture rules (or when you select text and press `⌘⇧L`). They store their records and settings separately. To temporarily stop RiC from capturing, Option-click its menu bar icon; Maccy can continue recording clipboard history.

---

## Quick start

<table>
<tr>
<td width="58%" valign="top">

1. **Download or build** — grab the latest `.dmg` / `.zip` from [GitHub Releases](https://github.com/ber-ners/RiC/releases/latest), or build RiC from Xcode (see [Build from source](#build-from-source)). Release archives include `SHA256SUMS.txt`; run `shasum -a 256 -c SHA256SUMS.txt` in the download folder to verify them.
2. **Install a lexicon** — click the menu bar icon or press `⌘⇧E` to open the learning window, go to **Lexicons** (词库管理), and enable a bundled ECDICT lexicon or import your own.
3. **Capture as you read** — select English text in any app and press `⌘⇧L` (requires **System Settings → Privacy & Security → Accessibility**), or copy with `⌘C` when **Clipboard Monitoring** is enabled to capture clipboard text matching your filters.
4. **Look up & review** — open the menu bar popover for instant offline lookup, inspect saved context in **Vocabulary** (词汇库), or practice due cards in **Review** (原句复习). Option-click (`⌥`-click) the menu bar icon to pause or resume capture.

RiC keeps captured phrases and sentences intact by default. Preferences open as a standalone two-column Settings window (`⌘,`) with seven sections — **Appearance**, **Shortcuts**, **Capture**, **Lexicons**, **Review Plan**, **Integrations**, and **About** (with an embedded fallback layout inside the main window). Use **Appearance** for tone/glass/solid/accent customization, **Capture** for automatic word extraction, collection rules, app allowlists/blocklists, custom regular expressions, built-in content filters and sensitive clipboard-type exemptions, **Integrations** for the local `ric` CLI diagnostics card, and **About** for version checks and updates.

</td>
<td width="42%" align="center" valign="middle">
<img src="docs/images/menubar-popover.png" alt="RiC Menu Bar Popover" width="330"/>
<br/><sub><i>Menu bar popover: instant lookup, capture toggle, today's overview, and recent captures</i></sub>
</td>
</tr>
</table>

### Release integrity and signing

Releases are built by the [`release.yml`](.github/workflows/release.yml) GitHub Action on `macos-26` (Apple Silicon / `arm64`; Intel Macs can build from source): it verifies the tag against the project's `MARKETING_VERSION`, runs the full test suites and localization checks, logs the app's designated requirement, and publishes `.zip`, `.dmg`, and `SHA256SUMS.txt`. By design, RiC uses a **stable self-signed certificate (`RiC Code Signing`)** rather than a paid Apple Developer ID / notarization, keeping the app's signing identity stable across updates so macOS preserves Accessibility authorization and in-app update signature checks. On first launch, Gatekeeper may prompt because the app is not notarized — right-click `RiC.app` → **Open** (or allow it in **System Settings → Privacy & Security → Open Anyway**), or clear quarantine with:

```sh
xattr -d com.apple.quarantine /Applications/RiC.app
```

Manual runs on master default to a signed rehearsal. Publishing requires the certificate used for v0.2.4. See [SECURITY.md](SECURITY.md) for the security boundary and [PRIVACY.md](PRIVACY.md) for data handling.

### In-app updates

**Settings → Version & Update** (设置 → 版本与更新) lets you check for new releases manually; optional automatic checking is off by default and can run at launch, daily or weekly with a local cooldown that honours GitHub rate limits. When a newer release is found, RiC offers **Download & Verify** (下载并校验) or **Auto Install** (自动安装): the archive is capped at 256 MB and verified against the SHA-256 digest published on the GitHub Release, then the extracted app must pass macOS code-signature validation before it can replace the running copy (staged replacement with rollback). If the install folder is not writable, RiC falls back to a manual download path and never asks for an administrator password.

### Agent CLI (`ric`)

For agents and shell workflows, the repository also builds a native, local-first CLI (`ric`) with structured JSON output and no third-party dependencies. It reuses the app's own matching, capture, FSRS, statistics and export logic, works offline without the app running, and supports lookup, context-preserving captures, filtering, reviews, mastery/statistics, exports, verified backups, lexicon management and JSON/NDJSON batching.

```sh
scripts/install-ric-cli.sh          # local install under ~/.local, no sudo
export PATH="$HOME/.local/bin:$PATH"
ric version && ric doctor
ric lexicon lookup ephemeral
ric vocab capture ephemeral --context "Cherry blossoms are ephemeral." --source-app Safari
ric review queue --limit 10 --fields cardCount,dueTotal,cards
ric schema                          # machine-readable command/option/error contract
```

Reads and dry-runs open stores read-only as standalone commands and in all-read/dry-run batches; a mixed batch containing any real write uses one read-write session for all items. Writes are schema-preflighted, serialized with a local lock, rolled back on failure, and notify a running app. See [`SKILL.md`](SKILL.md) for agent instructions, [`docs/CLI.md`](docs/CLI.md) for the command/JSON reference, and [`docs/INSTALL_AND_UPDATE.md`](docs/INSTALL_AND_UPDATE.md) for install, update, uninstall and App/CLI compatibility. The separate read-only [`ric-mcp`](ric-mcp/README.md) server remains available for MCP clients that only need read access.

---

## Features

### Vocabulary library & context capture
- Search captured words, definitions, and original sentences by day or across your entire history.
- View US/UK pronunciation controls, collocations, macOS Dictionary entries, and personal notes in one place.
- Look up and add entries directly from the menu bar popover, or extract individual words from saved phrases on demand.

### FSRS spaced repetition & sentence review
- FSRS schedules reviews across four recall ratings (`Again`, `Hard`, `Good`, `Easy`) with live interval previews and keyboard shortcuts (`Space`, `1`–`4`, `Tab`, `M`).
- Review words inside their original captured sentences with source-app context and audio playback, or study a daily wordbook queue alongside your own captures.

<p align="center">
  <img src="docs/images/review-session.png" alt="RiC FSRS Review Session" width="840"/>
</p>

### Local lexicons & daily wordbook
- Choose from **13 bundled ECDICT-based lexicons** covering middle/high school exams, CET-4, CET-6, postgraduate entrance exams (`考研`), IELTS, TOEFL, GRE, Oxford 3000, Collins high-frequency words, BNC/COCA 10k common words, medical English, and computing English.
- Import ECDICT CSV, custom CSV/TSV (with interactive column mapping), JSON, or plain-text word lists, rerun matching on existing entries, and upgrade legacy bundled lexicons to ECDICT without losing review history.
- Pin any installed lexicon as your **Daily Wordbook** with a configurable daily target.

<p align="center">
  <img src="docs/images/lexicon-management.png" alt="RiC Local Lexicons Management" width="840"/>
</p>

### Learning statistics & activity heatmap
- Track daily new words, completed reviews, active study duration, and monthly study totals.
- Inspect 5-day learning trends, source app & lexicon breakdowns, and a GitHub-style activity heatmap.

<p align="center">
  <img src="docs/images/statistics-dashboard.png" alt="RiC Learning Statistics Dashboard" width="840"/>
</p>

### Three workbench themes
Switch seamlessly at the bottom of the sidebar between **Frosted Glass** (window vibrancy + slate tint, shown at the top), **Obsidian Dark** (charcoal canvas, cool-white text and teal accents), and the light **Paper Light** theme (clean white canvas with deep-teal accents).

<table>
<tr>
<td align="center" width="50%">
  <img src="docs/images/theme-dark-pink.png" alt="Obsidian Dark Theme"/>
  <br/><sub><b>Obsidian Dark (曜石深色)</b></sub>
</td>
<td align="center" width="50%">
  <img src="docs/images/theme-light-reading.png" alt="Paper Light Theme"/>
  <br/><sub><b>Paper Light (纸感浅色)</b></sub>
</td>
</tr>
</table>

### What's new since v0.2.2
- **Verified self-update**: manual or optional automatic update checking (off by default), SHA-256 plus code-signature verification, staged replacement with rollback, and no privilege escalation.
- **Vertical settings & UI polish**: a four-tab icon rail with independently scrolling pages, daily wordbook progress on its own tab with a consolidated settings menu, a whole-row-tappable learning profile header, and a monthly chart built from full vocabulary history.
- **Faster storage & capture**: a bounded, cost-capped icon cache, cheaper backup validation and pruning, plus a bounded regex cache and precomputed sort keys across capture filtering, lexicon matching, daily wordbook selection and analytics.
- **Smoother UI**: review saves deferred and coalesced until after the card-transition animation, a persistent menu-bar popover host, unified animation signatures with cheaper compositing, and Reduce Motion respected throughout.

### What's new in v0.2.0
- **Faster & lighter runtime**: early clipboard preflight before Accessibility probes, batched SQLite lexicon lookups, paged review/wordbook queries, domain-scoped analytics/workbench invalidation, and deferred menu bar popover initialization.
- **Stronger data consistency**: explicit SwiftData commit boundaries for batch phrase extraction and rematching, coordinated SQLite/SwiftData lexicon updates with startup reconciliation, and unified AI enrichment request ownership with cancellation-aware backoff.
- **Refreshed UI & settings**: updated app icon, modularized settings pages, and expanded FSRS/core test coverage.

---

## Data and privacy

- **Local by default.** Capture, lexicon matching, and FSRS review work without an account or API key. RiC stores learning records in `Learning.sqlite` and the lexicon index in `Lexicon.sqlite` under `~/Library/Application Support/LexiContext/`.
- **Optional DeepSeek integration.** Automatic enrichment is off by default. When you trigger AI enrichment or word extraction, only the relevant text and supplied context are sent to your configured endpoint. If you enable automatic enrichment, newly captured words without a local dictionary match and their available source sentences may also be sent automatically. API keys are stored in the **macOS Keychain** (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`), with automatic migration from legacy local key files on first launch.
- **Clipboard handling.** When **Clipboard Monitoring** is enabled, RiC polls the clipboard for new plain-text copies matching your capture rules without storing clipboard history. When macOS cannot expose selected text directly via Accessibility during `⌘⇧L`, RiC can also simulate a copy and restore the previous clipboard. It skips this fallback if the clipboard cannot be saved or exceeds 64 MiB, and verifies that no intervening clipboard changes occurred before restoring.

---

## Build from source

RiC targets **macOS 14 (Sonoma)** and later. Building requires **Xcode and the macOS 26 SDK or newer**.

Open the project for the app you want to build. In either project, select the **Maccy** scheme and **My Mac**, then press `⌘R`.

| Xcode project | Built app | Bundle ID |
| --- | --- | --- |
| [Maccy.xcodeproj](Maccy.xcodeproj) at the repository root | `RiC.app` | `com.lexicontext.app` |
| [OriginalMaccy/Maccy.xcodeproj](OriginalMaccy/Maccy.xcodeproj) | `Maccy.app` | `org.p0deje.Maccy` |

See the [OriginalMaccy README](OriginalMaccy/README.md) for the upstream source revision and command-line build instructions for Maccy.

> For RiC Debug builds, set your own Apple Development **Team** (`DEVELOPMENT_TEAM`) under **Signing & Capabilities** for the root project's `Maccy` target. A consistent signature across rebuilds prevents repeated macOS Keychain authorization prompts.

<details>
<summary>RiC command-line build and tests</summary>

Run from the repository root.

```sh
# Build the macOS app
xcodebuild -project Maccy.xcodeproj -scheme Maccy -configuration Debug -destination 'platform=macOS' build

# Run Xcode unit tests
xcodebuild -project Maccy.xcodeproj -scheme Maccy -destination 'platform=macOS' -only-testing:MaccyTests test

# Run SwiftPM core + CLI tests (swift-testing)
swift test

# Build the Agent CLI (or install it locally with scripts/install-ric-cli.sh)
swift build -c release --product ric

# Run menu bar UI tests from an active macOS desktop session
xcodebuild -project Maccy.xcodeproj -scheme Maccy -destination 'platform=macOS' -only-testing:MaccyUITests -parallel-testing-enabled NO test
```

</details>

---

## License and credits

RiC is based on Maccy by Alexey Rodionov and contributors and is distributed under the MIT License.
[MIT License](LICENSE) · [Third-party notices](THIRD_PARTY_NOTICES.txt) · [Maccy upstream](https://github.com/p0deje/Maccy) · [Original English README](README.upstream.md) · [Original Chinese README](README.upstream.zh-CN.md)

The bundled lexicons use entries selected from ECDICT, deduplicated by headword while retaining available definitions, phonetics, and parts of speech.
[ECDICT](https://github.com/skywind3000/ECDICT) · [ECDICT license](Maccy/Resources/Lexicons/ECDICT-LICENSE.txt)
