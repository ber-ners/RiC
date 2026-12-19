---
name: ric
description: Use the local `ric` agent-first CLI to query, capture, edit, review, and export RiC English vocabulary and local lexicon data. Invoke when the user asks to look up words offline, save words with their original context, manage vocabulary/lexicon sources, plan or record FSRS reviews, inspect mastery/statistics, back up or export RiC data, or batch vocabulary operations. Never fabricate captures, study sessions, or review ratings.
---

# RiC Agent CLI (`ric`)

`ric` is the native, local-first command-line interface for **RiC (Recall in Context)**, a macOS English vocabulary learning app. It talks directly to the local RiC stores through the app's own business layer (`LearningCore` / repositories), so matching, canonical-key deduplication, context merging, FSRS scheduling, phrase extraction, statistics, and exports behave the same as in the app.

Everything stays on this Mac. The CLI makes no network requests, uses no API keys, and never modifies SwiftData/SQLite tables directly.

## When to invoke

Use `ric` when the user wants to:

- Look up an English word/phrase offline against installed local lexicons.
- Capture a word/phrase **with its real surrounding sentence and source app**.
- Query, filter, page, update, or delete vocabulary records.
- Work with the review queue, submit a review after a real recall attempt, inspect review history, or summarize mastery.
- Inspect learning statistics, streak/focus, retention, upcoming due counts, or source/tag insights.
- Export vocabulary/study data as JSON, CSV, Anki TSV, or Markdown.
- Install/enable/disable/reorder/import/delete local lexicon sources.
- Run batch capture/query/update/review/import tasks from JSON or NDJSON.
- Initialize or diagnose local stores (`ric init`, `ric doctor`, `ric version`, `ric schema`).

Do **not** use it to invent study records, backdate reviews, or create fake context. Do not shell out to `sqlite3` to edit RiC databases; use `ric` commands.

## Start with self-discovery

Output is always structured JSON on stdout (except `--help` and `--version`, which print plain text). Errors are JSON with a nonzero exit code. Discover the current contract before relying on assumptions:

```sh
ric --help
ric help vocab capture          # human-readable help for one command
ric schema                      # full machine-readable command/option/error schema
ric schema vocab.capture        # one command's schema
ric version                     # CLI version + supported database schema versions
ric doctor                      # read-only store health, schema, row counts
```

`ric schema` is the authoritative list of commands, options, defaults, enum values, aliases, batch item shape, and exit codes.

## Mental model

- **Success envelope:** `{"ok":true,"command":"vocab.capture","data":{...}}`
- **Error envelope:** `{"ok":false,"command":"vocab.capture","error":{"code":"...","message":"...","hint":"...","details":"..."}}` (errors go to stdout as JSON).
- **Exit codes:** `0` success; `1` unexpected internal; `2` invalid/missing arguments or confirmation required; `3` resource not found; `4` data unavailable (missing/corrupt/schema-incompatible/lexicon bundle missing); `5` locked/conflict; `6` write failed and was rolled back.
- **Stores:** by default `~/Library/Application Support/LexiContext/` (`Learning.sqlite` and `Lexicon.sqlite`). Override with `--data-dir <path>` (before or after the command) or `RIC_DATA_DIR`. Never change the app bundle ID or data directory for normal use.
- **Dates:** ISO-8601 (`2026-12-17T09:30:00Z`), `YYYY-MM-DD` (local midnight), epoch seconds, or `now`.
- **Projection:** `--fields a,b,c` on any command projects the `data` payload; unknown keys are omitted rather than returning the full payload. For list responses it keeps pagination metadata and projects each item when none of the requested keys match top-level metadata (e.g. `ric vocab list --fields word,meaning,dueAt,primaryContextSentence`).
- **Output size:** compact JSON is default when stdout is not a TTY; pass `--pretty` for readable output. Filter and project instead of dumping full records.

## Core capabilities and commands

### Lexicon (offline, local)

```sh
ric lexicon builtin                       # 13 bundled built-ins + installed/enabled state
ric lexicon sources                       # installed sources, priority, enabled
ric lexicon install cet4                  # install bundled built-in (idempotent; staged transitions)
ric lexicon lookup ephemeral              # best match + suggestions from enabled sources
ric lexicon lookup ephemeral --no-suggestions --limit 3
ric lexicon search ephem --limit 10       # prefix/exact search (enabled sources by default)
ric lexicon search ephem --include-disabled
ric lexicon entries cet4 --limit 20 --offset 0
ric lexicon enable cet4 | disable cet4 | delete cet4 --yes
ric lexicon priority cet4 --delta -1
ric lexicon import ./my-words.csv --name "My Words"
```

`lexicon install` / `import` / `delete` use the app's staged SQLite transitions and reconcile interrupted operations before writing. If the bundled resource bundle is missing, `lexicon install` fails with `LEXICON_UNAVAILABLE` (exit 4) instead of crashing.

### Vocabulary capture, query, edit, delete

```sh
# Capture with real context and provenance (preferred)
ric vocab capture ephemeral \
  --context "Cherry blossoms are ephemeral." \
  --source-app Safari

# Another encounter of an existing word appends the new context capture
ric vocab capture ephemeral --context "Fame can be ephemeral."

# Safe check or dry-run before mutating
ric vocab capture ephemeral --if-absent --dry-run

# Query with filters, sorting, pagination, and projection
ric vocab list --state review --sort dueAt --asc --limit 20
ric vocab list --search "cherry" --has-context --unmastered \
  --fields word,meaning,primaryContextSentence,dueAt,stability
ric vocab list --match-status unmatched --limit 50

# One record with captures and review logs
ric vocab get ephemeral
ric vocab get ephemeral --no-captures --no-review-logs

# Edit metadata / append context / clear optional fields
ric vocab update ephemeral --meaning "lasting for a very short time" --note "mnemonic"
ric vocab update ephemeral --append-context "The ephemeral beauty faded."
ric vocab update ephemeral --clear-note --clear-phonetic

# Preview then delete (destructive commands require --yes unless --dry-run)
ric vocab delete ephemeral --dry-run
ric vocab delete ephemeral --yes

# Maintenance
ric vocab rematch --dry-run
ric vocab rematch
ric vocab extract-phrases --dry-run
ric vocab extract-phrases                          # keeps originals by default
ric vocab extract-phrases --delete-originals --yes # removes originals after extraction
```

Capture behavior comes from the app repository: canonical-key dedupe, lexicon matching and enrichment of meaning/phonetics/tags, `encounterCount` increments, context capture insertion, and source attribution. `--if-absent` returns the existing record without appending context or metadata. `--no-match` skips lexicon matching. Default source app for CLI captures is `RiC CLI`; only set `--source-app`, `--source-bundle-id`, `--source-window`, and `--captured-at` to values you actually know.

### Review, mastery, history

```sh
ric review queue --limit 10
ric review queue --no-cards                    # quota metadata only (smaller response)
ric review mastery                             # total/mastered/rate/by state/by match status/due
ric review history --word ephemeral --limit 20
ric review history --from 2026-12-01 --to 2026-12-17 --rating good

# Preview the FSRS transition only — this is NOT a review record
ric review submit ephemeral --rating good --dry-run

# Record a review only after the user actually reviewed the card
ric review submit ephemeral --rating good --mode contextRecall --duration-ms 4200
```

`review submit` uses the app's FSRS scheduler and writes a review log. Ratings: `again`, `hard`, `good`, `easy`. Modes: `contextRecall`, `clozeTyping`. **Never** call a non-dry-run `review submit` just to mark a word mastered, manipulate intervals, or satisfy a report. Mastery is derived from FSRS stability (`stability >= 21 days`), not a manual flag.

### Statistics, export, backup

```sh
ric stats summary                              # compact overview
ric stats summary --include-trend --trend-days 7 --fields todayNewWords,todayReviews,dueCount,dailyTrend
ric stats summary --include-heatmap --heatmap-span halfYear --heatmap-metric totalActivity
ric export --format markdown --output ./vocab.md
ric export --format json --fields content
ric backup list
ric backup create
```

- `stats summary` uses the app's `StatisticsService` (today’s captures/new words/reviews, due count, totals, match/mastery rate, streak & focus, memory health, upcoming due, optional insights/trend/heatmap).
- `export` supports `json`, `csv`, `anki` (Anki TSV), and `markdown`. Prefer `--output <path>` for large exports so data stays out of the model context; `--dry-run` validates the path and previews metadata without writing. Exports can contain personal sentences and notes — handle them accordingly.
- `backup create` uses SQLite's online backup API, verifies the copy with `quick_check` and schema probes, then moves it into place atomically. Backups stay in the local data directory.

### Batch (efficient multi-step operations)

`batch` reads a JSON array or NDJSON from `--file` or stdin (default/stdin marker `-`). Items run sequentially in one store session; each item reports its own result envelope. Use this instead of spawning many CLI processes.

```sh
ric batch <<'EOF'
{"command":"vocab.capture","args":["lucid","--context","A lucid explanation."]}
{"command":"vocab.capture","positional":["ephemeral"],"options":{"context":"Ephemeral fame.","meaning":"short-lived"}}
{"command":"vocab.list","options":{"fields":["word","meaning"]}}
EOF
```

Structured item shape:

```json
{
  "command": "vocab.capture",
  "positional": ["ephemeral"],
  "options": { "context": "Cherry blossoms are ephemeral.", "dry-run": false }
}
```

- Use either `args` (argv array) **or** `positional` + `options`. Options accept strings, numbers, booleans, or string arrays; `dryRun: true` is shorthand for `--dry-run`; `"dry-run": true` also works.
- `batch --dry-run` forces every mutating item and `export` to dry-run (and rejects mutating commands that lack dry-run support); `export --output` does not write files under dry-run.
- Destructive items still require `yes: true` (or `--yes` in `args`) unless dry-run.
- `--stop-on-error` stops after the first failure. Top-level exit code is `0` only if all processed items succeeded; otherwise the first failing item's exit code. On partial failure the envelope is `{"ok":false,"data":{...per-item results...},"error":{...}}`.
- Nested `batch` and lifecycle/management commands (`init`, `doctor`, `schema`, `version`, `backup.*`, `help`) are rejected inside batch.
- Input limit is 5000 items.

## Workflows and composition

### Look up and save a word from reading

1. `ric lexicon lookup <word>` (optional; `vocab capture` also matches automatically).
2. Capture with the user's actual sentence and source:
   `ric vocab capture <word> --context "<exact sentence>" --source-app "<app>" --note "<user's note if any>"`.
3. Inspect the result's `action` (`created`, `appendedContext`, `exists`, `skipped`, `wouldCreate`, `wouldUpdate`), `matchStatus`, meaning, tags, and ID.

### Answer "what should I study now?"

1. `ric review queue --limit 20 --no-cards` for quota/due metadata, or without `--no-cards` for cards.
2. `ric review mastery` for state distribution and due counts.
3. `ric vocab list --unmastered --has-context --sort dueAt --asc --limit 20 --fields word,meaning,primaryContextSentence,dueAt,fsrsState`.
4. `ric stats summary --fields memoryHealth,streakAndFocus,todayReviews,dueCount` to adapt to retention and recent activity.
5. Present due/weak words with context; only submit reviews after the user actually recalls them.

### Personalize with mastery context

- Prefer `--state`, `--mastered`/`--unmastered`, `--due-before`/`--due-after`, `--has-note`, `--has-context`, `--match-status`, `--tag`, `--source-app`, and `--search`.
- Use `review mastery`, `review history`, and `stats summary` to prioritize due cards, lapsed/relearning words, low-retention items, and unmatched words that could benefit from a lexicon source instead of redefining every word manually.
- Remember mastery is derived from FSRS stability; never manufacture reviews to change it.

### Editing and cleanup

1. Resolve the record (`ric vocab get <ref> --no-captures --no-review-logs`).
2. Preview (`--dry-run`) if making bulk or destructive changes.
3. Apply `vocab update` with specific fields; preserve the user's wording and context.
4. For destructive deletes, show targets and get explicit intent; use `--dry-run` then `--yes`.
5. For batch maintenance, `ric backup create` first (or mention the existing backups).

## Safety rules for writes and deletes

- **Read before write:** use `vocab get`, `lexicon sources`, or a filtered `vocab list` first.
- **Preview destructive work:** `--dry-run` on capture/update/delete/import/install/rematch/extract-phrases and on `batch`.
- **Explicit confirmation:** `vocab delete` and `lexicon delete` require `--yes` for real writes. Never add `--yes` on the user's behalf without clear authorization for that specific deletion.
- **Idempotence:** `--if-absent` for capture; `lexicon enable/disable/install` are idempotent; `batch` shares one session — that session is read-only only when all items are reads/dry-runs, otherwise it is one read-write session under the write lock for every item.
- **Fail safely:** preflight validates both SQLite stores (existence, `quick_check`, SwiftData metadata/entity set, Lexicon `user_version`/tables/transition columns) without creating or migrating them. Missing stores require explicit `ric init` (or launching the app once). Incompatible schemas (`SCHEMA_INCOMPATIBLE`) and corrupt stores (`CORRUPT_DATABASE`) are never auto-migrated, rewritten, or deleted. Corrupt data: stop, tell the user, and use `ric doctor` + verified backups; do not delete files.
- **Concurrency:** CLI writes take a `flock` lock at `<data-dir>/.ric-write.lock`, open stores read-write, save through SwiftData with rollback on failure, and post the local Darwin notification `com.lexicontext.app.dataDidChange` (no payload) only after a successful non-dry-run write. The running RiC app observes it and refreshes. Reads and dry-runs open read-only as standalone commands and in all-read/dry-run batches (including `batch --dry-run`); a mixed batch containing any non-dry-run write instead uses one read-write session under the write lock for all items, so its read/dry-run items also run read-write. The app does not take the CLI lock; avoid issuing CLI writes while the user is actively editing the same data in the app, and retry `DATABASE_LOCKED` (exit 5) after a short pause.
- **Read-only violation:** `READ_ONLY_SESSION`, `WRITE_FAILED` (exit 6) mean nothing was committed; do not retry destructively until diagnosing.
- **Backups/exports:** writes are local files; don't place exports in shared/untracked repo paths without asking, and don't overwrite existing files unexpectedly (export uses atomic write to the requested path).

## Never fabricate study data

- **Never** call `ric review submit` (without `--dry-run`) unless the user has actually recalled/reviewed that word and provided or performed a rating. If they ask to "mark it learned" without a review, explain mastery is FSRS-derived; offer to show the queue or schedule a review instead.
- **Never** invent `--duration-ms`, `--at`, capture sentences, source apps, window titles, or review history. Omit unknown optional provenance rather than guessing; `--at`/`--captured-at` default to now.
- **Never** claim a dry-run changed data (`submitted:false`, `action:would*`, `deletedCount:0` in dry-run).
- **Never** claim success without checking `"ok":true` and inspecting `data`/`error`; quote real IDs/counts from output.
- If a write fails, report the structured error code/message/hint and what remains unchanged. Do not loop retries on exit 2/3/4/6.

## Installation, update, uninstall, compatibility (brief)

- Build/install locally without sudo: `scripts/install-ric-cli.sh` (defaults to `~/.local`; installs `bin/ric`, resources next to the binary under `libexec/ric`, and `SKILL.md` under `share/ric`). Re-run it to update. `scripts/uninstall-ric-cli.sh` removes the CLI and keeps user data unless `--purge-data --yes`; it never touches the Keychain.
- Distribution requires the `LexiContextCore_RiCCLIKit.bundle` directory next to the real executable (or discoverable as a bundle resource). Copying only the `ric` binary breaks `lexicon install` with `LEXICON_UNAVAILABLE`.
- `ric version` reports `cliVersion` and supported schema versions. Current contract: CLI `0.3.0`, Learning SwiftData schema `1.0.0`, Lexicon schema `user_version = 1`. If `ric doctor`/commands report `SCHEMA_INCOMPATIBLE`, update the CLI and/or the RiC app to matching versions; the CLI never migrates stores automatically. See `docs/INSTALL_AND_UPDATE.md` and `docs/CLI.md`.
