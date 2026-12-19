# RiC Agent CLI (`ric`)

`ric` is a native, agent-first command-line interface for RiC's local learning data. It is a Swift package target in this repository (`RiCCLIKit` + thin `ric` executable) with **no third-party dependencies**. It compiles and reuses the app's existing SwiftData models, repositories, lexicon matcher, FSRS scheduler, statistics service, and exporters, so CLI operations follow the same matching, dedupe, capture, scheduling, and export rules as the macOS app.

- **Read/write offline:** vocabulary, lexicons, reviews, statistics, exports, backups.
- **Always structured:** JSON envelopes on stdout; machine-readable schema via `ric schema`.
- **Local-first:** no network requests, no API keys, no telemetry, no daemon.
- **Safe by default:** read-only preflight validation, read-only sessions for queries/dry-runs (with the mixed-batch exception documented in [Batch protocol](#batch-protocol)), explicit `ric init`, `flock`-serialized writes, rollback on save failure, explicit `--yes` for deletes.

> `ric` (this CLI, read/write through the business layer) is distinct from [`ric-mcp/`](../ric-mcp/README.md), the optional standalone read-only MCP server.

## Installation and updates

See [INSTALL_AND_UPDATE.md](INSTALL_AND_UPDATE.md) for the full App/CLI lifecycle, version compatibility, and uninstall details. Minimal CLI setup:

```sh
# Build + install locally (no sudo; defaults to ~/.local)
scripts/install-ric-cli.sh
export PATH="$HOME/.local/bin:$PATH"

ric version
ric doctor
ric --help
```

Re-run `scripts/install-ric-cli.sh` to update; pass `--skip-build` to reuse `.build/release`, or `--prefix <dir>` for another prefix. Manual build:

```sh
swift build -c release --product ric
# Run in place:
.build/release/ric --version
```

**Standalone layout matters:** SwiftPM places the bundled ECDICT lexicons in `LexiContextCore_RiCCLIKit.bundle`. If you copy `ric` elsewhere, copy that bundle next to the real executable (the installer puts both under `<prefix>/libexec/ric/` and links `<prefix>/bin/ric`). Without it, only `lexicon install` needs the bundle and returns `LEXICON_UNAVAILABLE` (exit 4) rather than crashing.

Uninstall the CLI:

```sh
scripts/uninstall-ric-cli.sh            # keeps user data
scripts/uninstall-ric-cli.sh --purge-data --yes  # also deletes the local data directory
```

## Quick start

```sh
ric init                                 # explicit first-time store creation (or launch RiC once)
ric doctor                               # read-only health/schema/counts
ric lexicon builtin                      # list bundled lexicons
ric lexicon install cet4                 # install a bundled lexicon

ric lexicon lookup ephemeral
ric vocab capture ephemeral --context "Cherry blossoms are ephemeral." --source-app Safari
ric vocab list --fields word,meaning,dueAt,primaryContextSentence
ric review queue --limit 10
ric review submit ephemeral --rating good --duration-ms 4200   # only after a real review
ric stats summary --include-trend --trend-days 7
ric export --format markdown --output ./vocab.md
```

## Output contract

### Success and error envelopes

Success:

```json
{"ok":true,"command":"vocab.capture","data":{"action":"created","word":"ephemeral","vocabularyId":"...","vocabulary":{...}}}
```

Failure (written as JSON to **stdout** with a nonzero exit code):

```json
{"ok":false,"command":"vocab.capture","error":{"code":"DATABASE_NOT_INITIALIZED","message":"Database is not initialized: ...","hint":"Run `ric init` ..."}}
```

`ric --help`, `ric help <command>`, group help (`ric vocab --help`), and `ric --version` print plain text; `ric version` prints the JSON envelope.

### Exit codes

| Code | Meaning | Typical error codes |
| --- | --- | --- |
| `0` | Success | — |
| `1` | Unexpected internal error | `INTERNAL_ERROR` |
| `2` | Invalid/missing arguments, unknown command, invalid enum/date, confirmation required | `INVALID_ARGUMENT`, `MISSING_ARGUMENT`, `UNKNOWN_COMMAND`, `CONFIRMATION_REQUIRED` |
| `3` | Referenced resource or file not found | `NOT_FOUND` |
| `4` | Data unavailable: missing/corrupt/incompatible stores, missing bundled lexicon resources | `DATABASE_NOT_INITIALIZED`, `CORRUPT_DATABASE`, `SCHEMA_INCOMPATIBLE`, `LEXICON_UNAVAILABLE` |
| `5` | Locked/conflict or read-only session | `DATABASE_LOCKED`, `READ_ONLY_SESSION` |
| `6` | Write failed and was rolled back | `WRITE_FAILED` |

Error objects carry `code`, `message`, and optional `hint`/`details`. In batch mode, per-item errors use the same shape; the top-level error summarizes the failure while `data.results` holds each item's outcome.

### Global options

| Option | Behavior |
| --- | --- |
| `--data-dir <path>` | Override the data directory. Accepted before or after the command; falls back to `RIC_DATA_DIR`, then `~/Library/Application Support/LexiContext`. |
| `--pretty` / `--compact` | Pretty-print or force single-line JSON. Compact is default when stdout is not a TTY. |
| `--json` | Accepted for compatibility; output is always JSON. |
| `--fields <a,b.c>` | Project the `data` payload. Missing keys are omitted (unknown fields yield `{}` rather than leaking the full payload). For list envelopes (`vocab.list`, `lexicon.search`, `review.history`, `backup.list`, `review.queue`, etc.) where none of the requested keys exist at top level, scalar pagination metadata is kept and each object in the arrays is projected. |
| `--help`, `-h` | Command/group/root help. `ric <command> --help` and `ric help <command>` are equivalent. |
| `--version`, `-V` | Print `ric <version>` (plain text). |

- `ric schema <command>` returns the full document with `commands` filtered to that single command (use `commands[0]`); `ric schema` returns all commands.

### Dates and numbers

Dates accept ISO-8601 (`2026-12-17T09:30:00Z` or fractional seconds), date-only `YYYY-MM-DD` (local midnight), epoch seconds, or `now`. Integer options are validated with clear ranges; invalid values exit 2.

### Parsing rules

- Long options only (`--flag`, `--flag=value`, `--flag value`); `-h` is the only short flag.
- Repeated non-list options are rejected; `--fields` and list values may be repeated or comma-separated.
- `--` ends option parsing so positional words beginning with `-` can be passed.
- Boolean flags accept optional inline values (`--dry-run=true`/`false`).
- Unknown options/commands fail with exit 2 and a hint; there is no interactive prompting.

## Store lifecycle and preflight

Both stores are validated **read-only before any SwiftData open**:

- `Learning.sqlite`: exists, SQLite `PRAGMA quick_check`, required tables (`ZVOCABULARY`, `ZCAPTURE`, `ZREVIEWLOG`, `ZLEXICONSOURCE`, `ZSTUDYSESSION`), SwiftData `Z_METADATA` plist with store type `SQLite`, model version `1.0.0`, and exactly the five `LearningSchemaV1` entities.
- `Lexicon.sqlite`: exists, `quick_check`, required tables (`lexicon_entries`, `lexicon_transitions`), `PRAGMA user_version == 1`, and required transition columns (`source_id`, `kind`, `backup_id`, `staged_id`, `phase`, `expected_count`, `expected_imported_at`).

The CLI **never creates, migrates, repairs, or deletes stores during preflight**. Missing stores produce `DATABASE_NOT_INITIALIZED` (exit 4). Only `ric init` creates missing stores, and only after validating any existing ones; existing files are never overwritten or migrated. Corrupt or incompatible stores are left untouched for recovery via the app or verified backups.

- Read commands and dry-runs open the stores **read-only** (`allowsSave: false` for SwiftData; read-only SQLite handle for `LexiconStore`), so they cannot create WAL/SHM writes or mutate data. This holds for standalone commands and for a batch whose items are all reads/dry-runs.
- Write commands open read-write, reconcile interrupted lexicon transitions once (`prepareForWrite`), perform the operation through repositories, and roll back on save failure.
- **Mixed-batch exception:** all items in a batch share one `RiCDatabase` session. A batch containing any non-dry-run write opens a single read-write session under the write lock for **every** item, including items that are themselves reads or dry-runs; those read/dry-run items therefore execute in a read-write session in that case. See [Batch protocol](#batch-protocol).

### `ric init`

Creates `Learning.sqlite` and `Lexicon.sqlite` if missing, validates existing ones, and returns `createdLearningDatabase`, `createdLexiconDatabase`, and a fresh inspection snapshot. Idempotent: re-running on a healthy store reports `false`/`false` and changes nothing. Writes take the CLI lock and notify the app if anything was created.

### `ric doctor` (alias `ric status`)

Read-only health report: paths, existence, validity, schema versions, problem codes/messages, row counts (`vocabularyCount`, `captureCount`, `reviewLogCount`, `lexiconSourceCount`, `studySessionCount`, `lexiconEntryCount`), data-directory status (`dataDirectoryExists`, `dataDirectoryWritable`), write-lock status (`writeLockPath`, `writeLockExists`, `writeLockHeld`), `pendingLexiconTransitions`, and actionable `warnings` (missing/unwritable directory, store problems, held lock, pending transitions, leftover `.ric-backup-*` staging directories). Always exits 0 when the inspection itself succeeds; check `data.valid`, `data.initialized`, problem fields, and `data.warnings`. The lock probe is read-only and immediately releases its probe lock.

### `ric version`

Returns `cliVersion`, `commandSchemaVersion`, `bundleIdentifier` (`com.lexicontext.app`), `dataDirectoryName` (`LexiContext`), `defaultDataDirectory`, supported Learning/Lexicon schema versions, the external-change notification name, and `outputFormat`.

### `ric backup list|create`

- `list` scans the data directory for `Learning.sqlite.manual-*`, `Learning.sqlite.pre-restore-*`, and `Learning.sqlite.corrupted-*` (including `-wal`/`-shm` sidecar sizes) without opening SwiftData.
- `create` validates the source, uses SQLite's online backup API into a staging file, forces `journal_mode=DELETE` on the copy, runs `quick_check(1)` and schema probes, then atomically moves the verified file to `Learning.sqlite.manual-<yyyyMMdd-HHmmss>`. It holds the CLI write lock.

## Command reference

Run `ric schema <command>` for exact current metadata; this section summarizes behavior. All commands accept the global options above.

### Lexicon

| Command | Purpose / key options |
| --- | --- |
| `ric lexicon lookup <query>` | Offline matcher lookup against enabled sources. `--limit N` (suggestions, 0–50, default 8), `--no-suggestions`. Returns `matched` (entry + `matchedStrategy` + `sourceName`), `matchStrategy`, `suggestions`. |
| `ric lexicon search <query>` | Prefix/exact search via SQLite index. `--include-disabled`, `--limit N` (1–200, default 20), `--offset N`. Returns `total` (exact when `hasMore` is false, omitted when `hasMore` is true), `count`, `hasMore`, `entries`. |
| `ric lexicon entries <source>` | Paginated entries for one source (id, name, slug, builtin tag). `--limit N` (1–500, default 50), `--offset N`. |
| `ric lexicon sources` | Installed sources ordered by priority with enablement, entry count, format, builtin metadata. |
| `ric lexicon builtin` | All 13 bundled ECDICT lexicons with slug/tag, approximate counts, license note, installed/enabled state. |
| `ric lexicon enable\|disable <source>` | Toggle enablement (idempotent). Supports `--dry-run`. |
| `ric lexicon priority <source> --delta N` | Move source within priority order; reports `changed`/`action` (`moved`, `wouldMove`, `unchanged`). Supports `--dry-run`. |
| `ric lexicon install <builtin> [--force-reindex] [--dry-run]` | Install/re-enable a bundled lexicon with staged transitions and rematch of unmatched vocabulary. Requires the resource bundle. |
| `ric lexicon import <path> [--name <name>] [--format auto\|ecdictCSV\|customCSV\|json\|txt] [--dry-run]` | Import a local lexicon file through `LexiconSourceRepository.importLexiconFile`, register a new enabled source, and publish staged rows. Dry-run validates readability/format detection and previews without writing. |
| `ric lexicon delete <source> [--yes] [--dry-run]` | Destructive. Uses the repository's transition/rollback deletion for Learning metadata + Lexicon entries. `--yes` required for real writes. |

### Vocabulary

| Command | Purpose / key options |
| --- | --- |
| `ric vocab list` | Filters: `--search`, `--state new\|learning\|review\|relearning`, `--match-status matched\|manualMatched\|unmatched`, `--mastered`, `--unmastered`, `--tag`, `--source-app`, `--due-before`, `--due-after`, `--created-after`, `--created-before`, `--has-note`, `--no-note`, `--has-context`, `--no-context`. Sorting: `--sort updatedAt\|createdAt\|dueAt\|word\|stability\|reps`, `--asc`/`--desc`. Pagination: `--limit N` (1–500, default 50), `--offset N`. Nested data omitted by default; add `--include-captures`/`--include-review-logs`. |
| `ric vocab get <ref>` | Resolve by UUID, canonical key, or display/word (case-insensitive). Includes captures and review logs by default; `--no-captures`, `--no-review-logs`. |
| `ric vocab capture <word>` | Reuses app capture pipeline: lexicon matching, canonical dedupe, context append, encounter count. Options: `--context`, `--meaning`, `--note`, `--source-app`, `--source-bundle-id`, `--source-window`, `--captured-at`, `--mode passiveClipboard\|hotkeyAX\|hotkeyFallbackCopy\|manualInput\|lexiconPlan`, `--no-match`, `--if-absent`, `--dry-run`. Returns `action` (`created`, `appendedContext`, `deduplicated`, `queued`, `skipped`, `exists`, `wouldCreate`, `wouldUpdate`) and `vocabulary`. |
| `ric vocab update <ref>` | Set `--word`, `--meaning`, `--note`, `--phonetic`, `--pos`, `--tags` (comma list; empty clears), `--append-context`; clear with `--clear-meaning`, `--clear-note`, `--clear-phonetic`, `--clear-pos`. Conflicts (set + clear same field) rejected. `--dry-run`. |
| `ric vocab delete <ref>... [--yes] [--dry-run]` | Batch delete by reference, deduplicating repeated inputs. Unknown refs reported per item as `notFound`/skipped. `--yes` required for real writes. |
| `ric vocab rematch [--dry-run]` | Rerun matcher over unmatched vocabulary; dry-run previews matches without writes. |
| `ric vocab extract-phrases [--delete-originals --yes] [--keep-originals] [--dry-run]` | Run phrase extraction pipeline over unmatched multi-word entries. Originals are kept by default; deleting originals requires `--delete-originals --yes` (unless `--dry-run`). |

### Review and mastery

| Command | Purpose / key options |
| --- | --- |
| `ric review queue` | Daily plan via `ReviewService` respecting app preferences (daily new/review limits, learning sources) or overrides `--daily-new`, `--daily-review`. `--limit N` truncates returned cards; `--no-cards` omits cards; `--now <date>`. Returns quota usage, `dueTotal`, `deferredCount`, `nextDueDate`, `nextRefreshAt`, cards. |
| `ric review submit <word> --rating again\|hard\|good\|easy` | Records a real FSRS review (`ReviewService.submitReview`). Options: `--mode contextRecall\|clozeTyping`, `--duration-ms`, `--context-capture-id`, `--at`, `--dry-run`. Dry-run previews FSRS transition (`submitted:false`, `dryRun:true`); real writes return log ID, before/after state/stability/difficulty, scheduled days, due date, interval description, and updated card. |
| `ric review history` | Newest-first review logs. `--word`, `--from`, `--to`, `--rating`, `--limit N` (1–500, default 50), `--offset N`. |
| `ric review mastery` | Total vocabulary, mastered count/rate, counts by FSRS state and match status, due now, overdue before local midnight. `--now`. |

### Statistics, export, batch, schema

| Command | Purpose / key options |
| --- | --- |
| `ric stats summary` | App `StatisticsService` snapshot: today counts, due count, totals, rates, `streakAndFocus`, `memoryHealth`, `upcomingDue`, optional `sourceAndTagInsights`. Options: `--trend-days N` (1–730, default 30), `--include-trend`, `--include-heatmap`, `--heatmap-span halfYear\|fullYear`, `--heatmap-metric totalActivity\|reviews\|newWords\|studyMinutes`, `--no-insights`, `--now`. |
| `ric export` | `--format json\|csv\|anki\|markdown` (default `json`). Anki/Markdown use app exporters; JSON/CSV serialize vocabulary + captures/review logs/study sessions. `--output <path>` validates the parent directory (and rejects an existing directory target), rejects existing files with `FILE_EXISTS` (exit 5) unless `--force` is supplied, then writes atomically and returns metadata (`outputPath`, `byteCount`, `entryCount`, `format`; `content` is omitted); otherwise returns `content` inline. `--dry-run` validates options and previews metadata (`dryRun:true`) without creating or overwriting `--output`. |
| `ric batch` | JSON array or NDJSON from `--file <path\|->` or stdin. `--format auto\|json\|ndjson`, `--dry-run`, `--stop-on-error`. See below. |
| `ric schema [command]` | Full or single-command schema document. |
| `ric version` | Version/compatibility payload. |

## Batch protocol

Input is a JSON array or NDJSON (one object per non-empty line; auto-detected by leading `[` unless `--format` is set). Up to 5000 items.

```json
[
  {"command": "vocab.capture", "args": ["lucid", "--context", "A lucid explanation."]},
  {"command": "vocab.capture", "positional": ["ephemeral"], "options": {"context": "Ephemeral fame.", "meaning": "short-lived"}},
  {"command": "review.submit", "positional": ["lucid"], "options": {"rating": "good", "dryRun": true}}
]
```

- `command` accepts dot or space paths (`vocab.capture`, `vocab capture`, aliases). Use either `args` or `positional` + `options` (not both).
- Option keys map to long flags; leading dashes are optional. Values may be strings, numbers, booleans, or string arrays. `"dry-run": false` encodes `--dry-run=false`; `dryRun: true` is shorthand for `--dry-run` (both as a top-level item field and inside `options`).
- All items share one `RiCDatabase` session. Session mode is chosen once for the whole batch: a batch whose valid items are all reads/dry-runs (including a batch run with global `--dry-run`) opens **read-only** with no write lock; a batch containing **any** non-dry-run write opens **one read-write session under the write lock** for all items. In a mixed batch, read/dry-run items therefore also run in that read-write session (no per-item session split) — they still do not write data themselves, but the stores are not opened read-only for them.
- Nested `batch` and `init`, `doctor`, `schema`, `version`, `backup.*`, `help` are rejected per item. Destructive items need their own `yes:true` unless dry-run.
- Output `data`: `{"dryRun":bool,"requested":N,"processed":N,"succeeded":N,"failed":N,"results":[{"index":0,"command":"vocab.capture","ok":true,"exitCode":0,"data":{...}}]}`. `dryRun` here reflects the top-level `batch --dry-run` flag; per-item dry-runs still report `dryRun:true` inside each item's own `data`. `batch --dry-run` forces dry-run on mutating items and on `export`, so no RiC stores are changed and `export --output` does not write files; mutating commands without dry-run support are rejected. Failures carry `error` instead of `data`. Top-level exit is 0 only if all processed items succeed; otherwise the first failing item's exit code, with an error envelope that still includes `data.results`.
- `--stop-on-error` halts after the first failure; unprocessed items are omitted from `results`.

## Concurrency, consistency, and app synchronization

- **CLI↔CLI writes:** serialized by an advisory `flock` on `<data-dir>/.ric-write.lock` (10-second timeout, then `DATABASE_LOCKED` exit 5). Lock file is created in the data directory on first write (including `init`/`backup create`).
- **Reads/dry-runs:** read-only when run as standalone commands or in a batch that contains no writes (including a `batch --dry-run`); no write lock and no side effects. In a mixed batch containing any non-dry-run write, the shared session is read-write, so read/dry-run items in that batch also run read-write (see [Batch protocol](#batch-protocol)).
- **Writes:** SwiftData changes save with rollback on failure; lexicon installs/imports/deletes use staged SQLite generations and transition records with reconciliation before writes, mirroring the app.
- **CLI↔app:** after a successful non-dry-run write (and after `init` creating stores), the CLI posts the local Darwin notification `com.lexicontext.app.dataDidChange` with no userInfo/payload. The app's `AppDelegate` observes it and calls `LearningRepository.shared.handleExternalDataChange()`, which settles pending changes, rolls back stale SwiftData state, and bumps domain data versions so views refresh. The app does not take the CLI lock; for heavy writes prefer running the CLI when the app is idle, and treat `DATABASE_LOCKED`/`WRITE_FAILED` as retryable after checking state.
- **App not running:** the CLI works standalone against the same SQLite files; the app reads current data on next launch. No background daemon is required.
- **Dry-run guarantee:** dry-runs return `would*` actions, do not mutate data, post no notification, and write no files. Standalone dry-runs and all-dry-run batches open the stores read-only; in a mixed batch containing a real write, dry-run items execute in the batch's single read-write session (under the write lock) but still perform no writes. `export --dry-run` validates options and previews metadata without writing `--output`, both standalone and inside a batch.

## Privacy and security boundaries

- All CLI operations are local; the CLI has no networking code and does not read the Keychain or DeepSeek settings.
- Preferences are read from the app's `UserDefaults` suite (`com.lexicontext.app`) without writing (daily limits, review intensity, learning sources, capture policy/filter settings).
- Captures, notes, review logs, exports, and backups can contain personal sentences, source app names, and window titles. Treat exported files and CLI output as sensitive; use `--fields`, filters, and `--no-*` options to minimize what is exposed to an agent/model.
- The CLI never edits SQLite tables directly except read-only preflight queries and verified backup copies; all data mutations go through SwiftData models/repositories or the Lexicon store's transition APIs.
- Stable identity is preserved: bundle ID `com.lexicontext.app`, data directory `~/Library/Application Support/LexiContext/`, Keychain service `com.lexicontext.app`. Nothing in the CLI changes these.

## Agent skill

[`SKILL.md`](../SKILL.md) is the companion agent skill document covering when to invoke `ric`, efficient querying/batching, context preservation, personalization via mastery, safe write/delete rules, and the prohibition on fabricating captures or review records. The installer copies it to `<prefix>/share/ric/SKILL.md`; copy it into your agent's skills directory (for example `~/.config/opencode/skills/ric/SKILL.md`) if your agent loads skills from there.

## Development and verification

```sh
swift build
swift test
.build/debug/ric --help
.build/debug/ric schema
```

The CLI tests (`Tests/LexiContextCoreTests/RiCCLITests.swift`) cover preflight/no-create behavior, explicit idempotent init, schema/help discovery, capture/update/delete/field projection, lexicon import/lookup/search/priority/delete, bundled lexicon install, FSRS review queue/submit/history/mastery, statistics/export/backup, batch session/error/dry-run behavior, schema/corruption rejection, read-only sessions, and write-lock contention.
