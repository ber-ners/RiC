import Foundation

enum CLICommandRegistry {
  private static func positional(
    _ name: String,
    required: Bool = true,
    variadic: Bool = false,
    help: String
  ) -> CLIPositionalSpec {
    CLIPositionalSpec(name: name, required: required, variadic: variadic, help: help)
  }

  static let commands: [CLICommandSpec] = [
    // MARK: Store lifecycle
    CLICommandSpec(
      name: "init",
      summary: "Create missing RiC stores after explicit validation.",
      description: "Initializes missing Learning.sqlite and Lexicon.sqlite files in the data directory. Existing stores are validated and never overwritten, migrated, or deleted. Equivalent to launching RiC once, but non-interactive.",
      usage: "ric init [--data-dir <path>]",
      mutating: true,
      examples: ["ric init", "ric --data-dir /tmp/ric-test init"],
      notes: ["Idempotent: an already initialized store is validated and left untouched."]
    ),
    CLICommandSpec(
      name: "doctor",
      aliases: [["status"]],
      summary: "Inspect store health, schema compatibility, and row counts without writing.",
      description: "Runs read-only preflight validation on Learning.sqlite and Lexicon.sqlite, reports schema versions and problems, and returns counts. Exits 0 with data.valid=false when a store is missing or invalid; inspect the JSON payload.",
      usage: "ric doctor [--data-dir <path>]",
      examples: ["ric doctor", "ric doctor --fields valid,initialized,learningProblem,lexiconProblem"]
    ),
    CLICommandSpec(
      name: "version",
      summary: "Show CLI version and supported database compatibility contract.",
      description: "Returns CLI version, command schema version, bundle identifier, data directory convention, and supported Learning/Lexicon schema versions. Use this to check CLI/app data compatibility.",
      usage: "ric version [--data-dir <path>]",
      examples: ["ric version"]
    ),
    CLICommandSpec(
      name: "schema",
      summary: "Return machine-readable command, option, error, and batch schemas.",
      description: "Self-discovery endpoint for agents. Returns the full CLI schema document, or the same document with commands filtered to one command when a command path is supplied.",
      usage: "ric schema [command path]",
      positionals: [positional("command", required: false, variadic: true, help: "Optional command path, e.g. `vocab list` or `vocab.list`.")],
      examples: ["ric schema", "ric schema vocab capture", "ric schema vocab.list"]
    ),
    CLICommandSpec(
      name: "batch",
      summary: "Execute JSON-array or NDJSON commands from a file or stdin.",
      description: "Reads a JSON array or newline-delimited JSON objects from --file (or stdin when omitted or `-`). Each item names a command and arguments. Commands run sequentially against one consistent store session; each item reports its own success or structured error.",
      usage: "ric batch [--file <path|->] [--format auto|json|ndjson] [--dry-run] [--stop-on-error]",
      mutating: true,
      supportsDryRun: true,
      options: [
        CLIOptionSpec("file", kind: .string, help: "Batch input file; omit or pass `-` to read stdin.", valueName: "path"),
        CLIOptionSpec("format", kind: .enumeration(["auto", "json", "ndjson"]), help: "Input format; auto detects a JSON array vs NDJSON.", valueName: "format", defaultValue: "auto"),
        CLIOptionSpec("dry-run", kind: .boolean, help: "Force dry-run for every mutating item that supports it."),
        CLIOptionSpec("stop-on-error", kind: .boolean, help: "Stop processing after the first failed item.")
      ],
      examples: [
        "printf '%s\\n' '{\"command\":\"vocab.capture\",\"args\":[\"ephemeral\",\"--context\",\"Cherry blossoms are ephemeral.\"]}' | ric batch",
        "ric batch --file captures.json"
      ],
      notes: [
        "Item shape: {\"command\":\"vocab.capture\",\"args\":[...]} or {\"command\":\"vocab.capture\",\"positional\":[...],\"options\":{\"context\":\"...\"}}.",
        "Nested batch/init/schema/version/help commands are rejected. Destructive items must carry yes:true in their own options unless dry-run.",
        "Global --dry-run forces dry-run on every mutating item and on export; mutating commands without dry-run support are rejected."
      ]
    ),

    // MARK: Backup
    CLICommandSpec(
      name: "backup.list",
      path: ["backup", "list"],
      summary: "List verified Learning.sqlite backups in the data directory.",
      description: "Lists manual, pre-restore, and corrupted backups without opening SwiftData or modifying files.",
      usage: "ric backup list [--data-dir <path>]",
      examples: ["ric backup list"]
    ),
    CLICommandSpec(
      name: "backup.create",
      path: ["backup", "create"],
      summary: "Create a verified manual backup of Learning.sqlite.",
      description: "Uses SQLite's online backup API, validates the copy with quick_check and schema probes, and moves it into place atomically as Learning.sqlite.manual-<timestamp>.",
      usage: "ric backup create [--data-dir <path>]",
      mutating: true,
      examples: ["ric backup create"],
      notes: ["Backups stay in the local data directory; copy them elsewhere yourself if needed."]
    ),

    // MARK: Lexicon
    CLICommandSpec(
      name: "lexicon.lookup",
      summary: "Look up one word or phrase against enabled local lexicons.",
      description: "Runs the same offline lexicon matcher the app uses, returning the best match plus optional suggestions.",
      usage: "ric lexicon lookup <query> [--limit N] [--no-suggestions]",
      positionals: [positional("query", help: "Word or phrase to look up.")],
      options: [
        CLIOptionSpec("limit", kind: .integer, help: "Maximum suggestions (default 8).", valueName: "N", defaultValue: "8"),
        CLIOptionSpec("no-suggestions", kind: .boolean, help: "Return only the best match.")
      ],
      examples: ["ric lexicon lookup ephemeral", "ric lexicon lookup ephemeral --no-suggestions"]
    ),
    CLICommandSpec(
      name: "lexicon.search",
      summary: "Search enabled (or all) lexicon entries by prefix or exact word.",
      description: "Returns a paginated prefix/exact search across enabled lexicon sources using the app's SQLite lexicon index.",
      usage: "ric lexicon search <query> [--include-disabled] [--limit N] [--offset N]",
      positionals: [positional("query", help: "Prefix or exact word to search.")],
      options: [
        CLIOptionSpec("include-disabled", kind: .boolean, help: "Include entries from disabled lexicon sources."),
        CLIOptionSpec("limit", kind: .integer, help: "Page size 1...200 (default 20).", valueName: "N", defaultValue: "20"),
        CLIOptionSpec("offset", kind: .integer, help: "Zero-based result offset.", valueName: "N", defaultValue: "0")
      ],
      examples: ["ric lexicon search ephem --limit 10"]
    ),
    CLICommandSpec(
      name: "lexicon.entries",
      summary: "List entries of one lexicon source with pagination.",
      description: "Returns a page of entries from a specific lexicon source identified by id, name, slug, or built-in tag.",
      usage: "ric lexicon entries <source> [--limit N] [--offset N]",
      positionals: [positional("source", help: "Lexicon source id, name, slug, or built-in tag.")],
      options: [
        CLIOptionSpec("limit", kind: .integer, help: "Page size 1...500 (default 50).", valueName: "N", defaultValue: "50"),
        CLIOptionSpec("offset", kind: .integer, help: "Zero-based entry offset.", valueName: "N", defaultValue: "0")
      ],
      examples: ["ric lexicon entries cet4 --limit 20"]
    ),
    CLICommandSpec(
      name: "lexicon.sources",
      summary: "List installed lexicon sources with priority and enablement.",
      description: "Returns installed lexicon metadata ordered by priority.",
      usage: "ric lexicon sources",
      examples: ["ric lexicon sources"]
    ),
    CLICommandSpec(
      name: "lexicon.builtin",
      summary: "List bundled built-in lexicons and installation state.",
      description: "Lists the 13 bundled ECDICT-based lexicons, approximate word counts, license notes, and whether each is installed or enabled.",
      usage: "ric lexicon builtin",
      examples: ["ric lexicon builtin"]
    ),
    CLICommandSpec(
      name: "lexicon.enable",
      summary: "Enable an installed lexicon source.",
      description: "Enables a lexicon source for matching and lookup. Idempotent; supports --dry-run.",
      usage: "ric lexicon enable <source> [--dry-run]",
      mutating: true,
      supportsDryRun: true,
      positionals: [positional("source", help: "Lexicon source id, name, slug, or built-in tag.")],
      options: [CLIOptionSpec("dry-run", kind: .boolean, help: "Preview without writing.")],
      examples: ["ric lexicon enable cet4"]
    ),
    CLICommandSpec(
      name: "lexicon.disable",
      summary: "Disable an installed lexicon source.",
      description: "Disables a lexicon source for matching and lookup. Idempotent; supports --dry-run.",
      usage: "ric lexicon disable <source> [--dry-run]",
      mutating: true,
      supportsDryRun: true,
      positionals: [positional("source", help: "Lexicon source id, name, slug, or built-in tag.")],
      options: [CLIOptionSpec("dry-run", kind: .boolean, help: "Preview without writing.")],
      examples: ["ric lexicon disable cet4"]
    ),
    CLICommandSpec(
      name: "lexicon.priority",
      summary: "Move a lexicon source up or down in matching priority.",
      description: "Swaps a lexicon source by a positive or negative delta in the priority order. Supports --dry-run.",
      usage: "ric lexicon priority <source> --delta <N> [--dry-run]",
      mutating: true,
      supportsDryRun: true,
      positionals: [positional("source", help: "Lexicon source id, name, slug, or built-in tag.")],
      options: [
        CLIOptionSpec("delta", kind: .integer, help: "Priority step; negative moves earlier, positive moves later.", valueName: "N"),
        CLIOptionSpec("dry-run", kind: .boolean, help: "Preview without writing.")
      ],
      examples: ["ric lexicon priority cet4 --delta -1"]
    ),
    CLICommandSpec(
      name: "lexicon.install",
      summary: "Install or re-enable a bundled built-in lexicon.",
      description: "Imports a bundled ECDICT lexicon into Lexicon.sqlite, registers its metadata, and rematches unmatched vocabulary. Uses staged generation transitions for consistency.",
      usage: "ric lexicon install <builtin> [--force-reindex] [--dry-run]",
      mutating: true,
      supportsDryRun: true,
      positionals: [positional("builtin", help: "Built-in slug, tag, or id (e.g. cet4, CET4).")],
      options: [
        CLIOptionSpec("force-reindex", kind: .boolean, help: "Reimport even when the built-in lexicon is already current."),
        CLIOptionSpec("dry-run", kind: .boolean, help: "Preview without writing.")
      ],
      examples: ["ric lexicon install cet4", "ric lexicon install freq10k --dry-run"]
    ),
    CLICommandSpec(
      name: "lexicon.import",
      summary: "Import a local lexicon file (ECDICT/custom CSV, JSON, or TXT).",
      description: "Imports a lexicon file into Lexicon.sqlite and registers it as a new enabled source. Format is auto-detected unless --format is supplied.",
      usage: "ric lexicon import <path> [--name <name>] [--format <format>] [--dry-run]",
      mutating: true,
      supportsDryRun: true,
      positionals: [positional("path", help: "Path to the lexicon file (relative paths resolve from the current directory).")],
      options: [
        CLIOptionSpec("name", kind: .string, help: "Display name for the imported source.", valueName: "name"),
        CLIOptionSpec("format", kind: .enumeration(["auto", "ecdictCSV", "customCSV", "json", "txt", "ecdict", "csv"]), help: "Override format detection.", valueName: "format", defaultValue: "auto"),
        CLIOptionSpec("dry-run", kind: .boolean, help: "Validate readability and preview without writing.")
      ],
      examples: ["ric lexicon import ./my-words.csv --name \"My Words\"", "ric lexicon import ./my-words.csv --dry-run"]
    ),
    CLICommandSpec(
      name: "lexicon.delete",
      summary: "Delete an installed lexicon source and its entries.",
      description: "Removes a lexicon source from Learning.sqlite and its entries from Lexicon.sqlite using the app's transition/rollback flow. Destructive; requires --yes unless --dry-run is used.",
      usage: "ric lexicon delete <source> --yes [--dry-run]",
      mutating: true,
      destructive: true,
      supportsDryRun: true,
      positionals: [positional("source", help: "Lexicon source id, name, slug, or built-in tag.")],
      options: [
        CLIOptionSpec("yes", kind: .boolean, help: "Confirm deletion."),
        CLIOptionSpec("dry-run", kind: .boolean, help: "Preview without writing.")
      ],
      examples: ["ric lexicon delete my-words --dry-run", "ric lexicon delete my-words --yes"]
    ),

    // MARK: Vocabulary
    CLICommandSpec(
      name: "vocab.list",
      summary: "Query and filter the vocabulary library with pagination.",
      description: "Lists vocabulary records with filtering, sorting, and pagination. Use --fields to project compact fields and --include-captures/--include-review-logs only when needed.",
      usage: "ric vocab list [filters] [--sort <field>] [--asc|--desc] [--limit N] [--offset N]",
      options: [
        CLIOptionSpec("search", kind: .string, help: "Case-insensitive substring search across word, meaning, note, tags, lexicon name, and primary context.", valueName: "text"),
        CLIOptionSpec("state", kind: .enumeration(["new", "learning", "review", "relearning"]), help: "Filter by FSRS state.", valueName: "state"),
        CLIOptionSpec("match-status", kind: .enumeration(["matched", "manualMatched", "unmatched"]), help: "Filter by lexicon match status.", valueName: "status"),
        CLIOptionSpec("mastered", kind: .boolean, help: "Only mastered vocabulary (stability >= 21 days)."),
        CLIOptionSpec("unmastered", kind: .boolean, help: "Only unmastered vocabulary."),
        CLIOptionSpec("tag", kind: .string, help: "Exact lexicon tag (case-insensitive).", valueName: "tag"),
        CLIOptionSpec("source-app", kind: .string, help: "Substring match on capture source app name or bundle id.", valueName: "name"),
        CLIOptionSpec("due-before", kind: .string, help: "Due at or before this date.", valueName: "date"),
        CLIOptionSpec("due-after", kind: .string, help: "Due at or after this date.", valueName: "date"),
        CLIOptionSpec("created-after", kind: .string, help: "Created at or after this date.", valueName: "date"),
        CLIOptionSpec("created-before", kind: .string, help: "Created at or before this date.", valueName: "date"),
        CLIOptionSpec("has-note", kind: .boolean, help: "Only records with a non-empty personal note."),
        CLIOptionSpec("no-note", kind: .boolean, help: "Only records without a personal note."),
        CLIOptionSpec("has-context", kind: .boolean, help: "Only records with a primary context sentence."),
        CLIOptionSpec("no-context", kind: .boolean, help: "Only records without a primary context sentence."),
        CLIOptionSpec("sort", kind: .enumeration(["updatedAt", "createdAt", "dueAt", "word", "stability", "reps"]), help: "Sort field (default updatedAt).", valueName: "field", defaultValue: "updatedAt"),
        CLIOptionSpec("asc", kind: .boolean, help: "Sort ascending."),
        CLIOptionSpec("desc", kind: .boolean, help: "Sort descending (default)."),
        CLIOptionSpec("limit", kind: .integer, help: "Page size 1...500 (default 50).", valueName: "N", defaultValue: "50"),
        CLIOptionSpec("offset", kind: .integer, help: "Zero-based offset.", valueName: "N", defaultValue: "0"),
        CLIOptionSpec("include-captures", kind: .boolean, help: "Include capture/context history for each record."),
        CLIOptionSpec("include-review-logs", kind: .boolean, help: "Include review log history for each record.")
      ],
      examples: [
        "ric vocab list --state review --sort dueAt --asc --limit 20",
        "ric vocab list --unmastered --has-context --fields word,meaning,dueAt,primaryContextSentence"
      ],
      notes: ["Default output omits capture and review-log arrays to keep responses compact."]
    ),
    CLICommandSpec(
      name: "vocab.get",
      summary: "Fetch one vocabulary record with captures and review history.",
      description: "Resolves a vocabulary record by UUID, normalized key, or display word and returns full details.",
      usage: "ric vocab get <reference> [--no-captures] [--no-review-logs]",
      positionals: [positional("reference", help: "Vocabulary UUID, normalized word/key, or display word.")],
      options: [
        CLIOptionSpec("no-captures", kind: .boolean, help: "Omit capture history."),
        CLIOptionSpec("no-review-logs", kind: .boolean, help: "Omit review log history.")
      ],
      examples: ["ric vocab get ephemeral", "ric vocab get ephemeral --no-review-logs"]
    ),
    CLICommandSpec(
      name: "vocab.capture",
      summary: "Capture a word or phrase with context, deduplicating through the app repository.",
      description: "Captures vocabulary using the same matcher, canonical-key dedupe, context merging, and capture policy as the app. Existing words append a new context capture when the sentence is new. Custom --meaning/--note override or fill metadata after capture.",
      usage: "ric vocab capture <word> [--context <sentence>] [--meaning <text>] [--note <text>] [options]",
      mutating: true,
      supportsDryRun: true,
      positionals: [positional("word", help: "English word or phrase to capture.")],
      options: [
        CLIOptionSpec("context", kind: .string, help: "Original sentence/context to preserve with the capture.", valueName: "sentence"),
        CLIOptionSpec("meaning", kind: .string, help: "Custom meaning to set on the vocabulary.", valueName: "text"),
        CLIOptionSpec("note", kind: .string, help: "Personal note/mnemonic to set on the vocabulary.", valueName: "text"),
        CLIOptionSpec("source-app", kind: .string, help: "Source application name (default `RiC CLI`).", valueName: "name"),
        CLIOptionSpec("source-bundle-id", kind: .string, help: "Source application bundle identifier.", valueName: "id"),
        CLIOptionSpec("source-window", kind: .string, help: "Source window title.", valueName: "title"),
        CLIOptionSpec("captured-at", kind: .string, help: "Capture timestamp (default now).", valueName: "date"),
        CLIOptionSpec("mode", kind: .enumeration(["passiveClipboard", "hotkeyAX", "hotkeyFallbackCopy", "manualInput", "lexiconPlan"]), help: "Capture mode recorded on the capture (default manualInput).", valueName: "mode", defaultValue: "manualInput"),
        CLIOptionSpec("no-match", kind: .boolean, help: "Skip lexicon matching."),
        CLIOptionSpec("if-absent", kind: .boolean, help: "If the word already exists, return it unchanged without appending context or metadata."),
        CLIOptionSpec("dry-run", kind: .boolean, help: "Preview without writing.")
      ],
      examples: [
        "ric vocab capture ephemeral --context \"Cherry blossoms are ephemeral.\" --source-app Safari",
        "ric vocab capture ephemeral --if-absent --dry-run"
      ],
      notes: ["Never fabricate capture context; pass the real sentence and source when available."]
    ),
    CLICommandSpec(
      name: "vocab.update",
      summary: "Edit vocabulary display word, meaning, note, phonetics, POS, tags, or append context.",
      description: "Updates editable vocabulary metadata through the repository. Nil options leave existing values unchanged; use --clear-* to remove a field. --append-context adds a new capture sentence without duplicating an existing one.",
      usage: "ric vocab update <reference> [edits] [--dry-run]",
      mutating: true,
      supportsDryRun: true,
      positionals: [positional("reference", help: "Vocabulary UUID, normalized key, or display word.")],
      options: [
        CLIOptionSpec("word", kind: .string, help: "Set display word.", valueName: "text"),
        CLIOptionSpec("meaning", kind: .string, help: "Set meaning.", valueName: "text"),
        CLIOptionSpec("note", kind: .string, help: "Set personal note (empty clears it).", valueName: "text"),
        CLIOptionSpec("phonetic", kind: .string, help: "Set phonetic transcription.", valueName: "text"),
        CLIOptionSpec("pos", kind: .string, help: "Set part of speech.", valueName: "text"),
        CLIOptionSpec("tags", kind: .list, help: "Replace lexicon tags (comma-separated). Pass an empty string to clear.", valueName: "a,b"),
        CLIOptionSpec("append-context", kind: .string, help: "Append a new context sentence capture.", valueName: "sentence"),
        CLIOptionSpec("clear-meaning", kind: .boolean, help: "Clear meaning."),
        CLIOptionSpec("clear-note", kind: .boolean, help: "Clear personal note."),
        CLIOptionSpec("clear-phonetic", kind: .boolean, help: "Clear phonetic."),
        CLIOptionSpec("clear-pos", kind: .boolean, help: "Clear part of speech."),
        CLIOptionSpec("dry-run", kind: .boolean, help: "Preview without writing.")
      ],
      examples: [
        "ric vocab update ephemeral --meaning \"lasting for a very short time\"",
        "ric vocab update ephemeral --append-context \"The ephemeral beauty faded.\"",
        "ric vocab update ephemeral --clear-note --dry-run"
      ]
    ),
    CLICommandSpec(
      name: "vocab.delete",
      summary: "Delete one or more vocabulary records and their captures/logs.",
      description: "Deletes vocabulary records by reference. Unknown references are reported per item and skipped. Destructive; requires --yes unless --dry-run is used.",
      usage: "ric vocab delete <reference>... --yes [--dry-run]",
      mutating: true,
      destructive: true,
      supportsDryRun: true,
      positionals: [positional("references", variadic: true, help: "One or more vocabulary UUIDs, keys, or display words.")],
      options: [
        CLIOptionSpec("yes", kind: .boolean, help: "Confirm deletion."),
        CLIOptionSpec("dry-run", kind: .boolean, help: "Preview without writing.")
      ],
      examples: ["ric vocab delete ephemeral --dry-run", "ric vocab delete ephemeral oldword --yes"]
    ),
    CLICommandSpec(
      name: "vocab.rematch",
      summary: "Rerun lexicon matching for all unmatched vocabulary.",
      description: "Matches unmatched vocabulary against enabled lexicons using the app repository, including merge/rename behavior. Supports --dry-run to preview matches without writing.",
      usage: "ric vocab rematch [--dry-run]",
      mutating: true,
      supportsDryRun: true,
      options: [CLIOptionSpec("dry-run", kind: .boolean, help: "Preview matches without writing.")],
      examples: ["ric vocab rematch --dry-run", "ric vocab rematch"]
    ),
    CLICommandSpec(
      name: "vocab.extract-phrases",
      aliases: [["vocab", "extractPhrases"]],
      summary: "Extract individual word entries from unmatched multi-word captures.",
      description: "Runs the app's phrase extraction pipeline over unmatched phrases. Originals are kept by default; pass --delete-originals --yes to delete originals after words are recorded. Supports --dry-run.",
      usage: "ric vocab extract-phrases [--delete-originals --yes] [--keep-originals] [--dry-run]",
      mutating: true,
      supportsDryRun: true,
      options: [
        CLIOptionSpec("delete-originals", kind: .boolean, help: "Delete original phrase entries after extraction (requires --yes unless --dry-run)."),
        CLIOptionSpec("keep-originals", kind: .boolean, help: "Keep the original phrase entries after extraction (default)."),
        CLIOptionSpec("yes", kind: .boolean, help: "Confirm deletion when --delete-originals is set."),
        CLIOptionSpec("dry-run", kind: .boolean, help: "Preview without writing.")
      ],
      examples: ["ric vocab extract-phrases --dry-run", "ric vocab extract-phrases", "ric vocab extract-phrases --delete-originals --yes"]
    ),

    // MARK: Review
    CLICommandSpec(
      name: "review.queue",
      summary: "Return today's due review queue and quota usage.",
      description: "Computes the daily review plan with the app's FSRS queue logic, respecting daily limits and enabled learning sources. Optionally returns cards.",
      usage: "ric review queue [--daily-new N] [--daily-review N] [--limit N] [--no-cards] [--now <date>]",
      options: [
        CLIOptionSpec("daily-new", kind: .integer, help: "Override daily new-card limit.", valueName: "N"),
        CLIOptionSpec("daily-review", kind: .integer, help: "Override daily review limit.", valueName: "N"),
        CLIOptionSpec("limit", kind: .integer, help: "Maximum cards returned in data (quota totals still reflect full plan).", valueName: "N"),
        CLIOptionSpec("no-cards", kind: .boolean, help: "Omit card objects and return only quota metadata."),
        CLIOptionSpec("now", kind: .string, help: "Evaluation time (default now).", valueName: "date")
      ],
      examples: ["ric review queue --limit 10", "ric review queue --no-cards"]
    ),
    CLICommandSpec(
      name: "review.submit",
      summary: "Submit a real FSRS review rating for a vocabulary item.",
      description: "Schedules the vocabulary with the app's FSRS scheduler and records a review log. Only call this when a review actually happened; never fabricate study records. Supports --dry-run for interval previews.",
      usage: "ric review submit <word> --rating again|hard|good|easy [options]",
      mutating: true,
      supportsDryRun: true,
      positionals: [positional("word", help: "Vocabulary reference being reviewed.")],
      options: [
        CLIOptionSpec("rating", kind: .enumeration(["again", "hard", "good", "easy"]), help: "FSRS recall rating (required).", valueName: "rating"),
        CLIOptionSpec("mode", kind: .enumeration(["contextRecall", "clozeTyping"]), help: "Review mode (default contextRecall).", valueName: "mode", defaultValue: "contextRecall"),
        CLIOptionSpec("duration-ms", kind: .integer, help: "Actual review duration in milliseconds (default 0).", valueName: "ms", defaultValue: "0"),
        CLIOptionSpec("context-capture-id", kind: .string, help: "Capture id used as review context.", valueName: "id"),
        CLIOptionSpec("at", kind: .string, help: "Review timestamp (default now).", valueName: "date"),
        CLIOptionSpec("dry-run", kind: .boolean, help: "Preview the FSRS transition without writing.")
      ],
      examples: ["ric review submit ephemeral --rating good --duration-ms 4200", "ric review submit ephemeral --rating hard --dry-run"]
    ),
    CLICommandSpec(
      name: "review.history",
      summary: "Query review history with filters and pagination.",
      description: "Returns review log records sorted newest first, optionally filtered by word, date range, or rating.",
      usage: "ric review history [--word <text>] [--from <date>] [--to <date>] [--rating <rating>] [--limit N] [--offset N]",
      options: [
        CLIOptionSpec("word", kind: .string, help: "Substring filter on vocabulary word/display word.", valueName: "text"),
        CLIOptionSpec("from", kind: .string, help: "Include reviews at or after this date.", valueName: "date"),
        CLIOptionSpec("to", kind: .string, help: "Include reviews at or before this date.", valueName: "date"),
        CLIOptionSpec("rating", kind: .enumeration(["again", "hard", "good", "easy"]), help: "Filter by rating.", valueName: "rating"),
        CLIOptionSpec("limit", kind: .integer, help: "Page size 1...500 (default 50).", valueName: "N", defaultValue: "50"),
        CLIOptionSpec("offset", kind: .integer, help: "Zero-based offset.", valueName: "N", defaultValue: "0")
      ],
      examples: ["ric review history --word ephemeral --limit 10"]
    ),
    CLICommandSpec(
      name: "review.mastery",
      summary: "Summarize mastery and FSRS state distribution.",
      description: "Returns total vocabulary, mastered count/rate, counts by FSRS state and match status, due now, and overdue counts.",
      usage: "ric review mastery [--now <date>]",
      options: [CLIOptionSpec("now", kind: .string, help: "Evaluation time (default now).", valueName: "date")],
      examples: ["ric review mastery"]
    ),

    // MARK: Statistics / export
    CLICommandSpec(
      name: "stats.summary",
      summary: "Compute learning statistics, streaks, memory health, and due forecast.",
      description: "Uses the app's statistics service. Optionally includes daily trend and heatmap arrays; source/tag insights are included unless --no-insights is passed.",
      usage: "ric stats summary [--trend-days N] [--include-trend] [--include-heatmap] [options]",
      options: [
        CLIOptionSpec("trend-days", kind: .integer, help: "Trend window in days (default 30).", valueName: "N", defaultValue: "30"),
        CLIOptionSpec("heatmap-span", kind: .enumeration(["halfYear", "fullYear", "half-year", "full-year", "26", "52"]), help: "Heatmap span (default halfYear).", valueName: "span", defaultValue: "halfYear"),
        CLIOptionSpec("heatmap-metric", kind: .enumeration(["totalActivity", "reviews", "newWords", "studyMinutes"]), help: "Heatmap intensity metric (default totalActivity).", valueName: "metric", defaultValue: "totalActivity"),
        CLIOptionSpec("include-trend", kind: .boolean, help: "Include daily trend array."),
        CLIOptionSpec("include-heatmap", kind: .boolean, help: "Include heatmap day array."),
        CLIOptionSpec("no-insights", kind: .boolean, help: "Omit source app and lexicon tag insights."),
        CLIOptionSpec("now", kind: .string, help: "Evaluation time (default now).", valueName: "date")
      ],
      examples: ["ric stats summary", "ric stats summary --include-trend --trend-days 7 --fields todayNewWords,todayReviews,dueCount,dailyTrend"]
    ),
    CLICommandSpec(
      name: "export",
      summary: "Export vocabulary and study data as JSON, CSV, Anki TSV, or Markdown.",
      description: "Serializes learning data using the app's exporters (Anki TSV and Markdown) plus JSON and CSV. Writes to --output when supplied (refusing to overwrite an existing file unless --force is passed); otherwise returns the content string in data.content. Supports --dry-run to validate and preview without writing.",
      usage: "ric export [--format json|csv|anki|markdown] [--output <path>] [--force] [--dry-run]",
      supportsDryRun: true,
      options: [
        CLIOptionSpec("format", kind: .enumeration(["json", "csv", "anki", "markdown"]), help: "Export format (default json).", valueName: "format", defaultValue: "json"),
        CLIOptionSpec("output", kind: .string, help: "Write exported content atomically to this file path instead of embedding it.", valueName: "path"),
        CLIOptionSpec("force", kind: .boolean, help: "Overwrite an existing file at --output."),
        CLIOptionSpec("dry-run", kind: .boolean, help: "Validate options and preview metadata without writing --output.")
      ],
      examples: ["ric export --format markdown --output ./vocab.md", "ric export --format anki --fields content"],
      notes: ["With --dry-run and --output, validates the target path and returns metadata (dryRun:true) without creating or overwriting the file."]
    )
  ]

  static let groups: Set<String> = ["vocab", "lexicon", "review", "stats", "backup"]

  static let topLevel: [CLICommandSpec] = commands.filter { $0.path.count == 1 }

  static func commands(inGroup group: String) -> [CLICommandSpec] {
    commands.filter { $0.path.count == 2 && $0.path[0] == group }
  }

  static func normalize(_ path: [String]) -> [String] {
    if path.count == 1, path[0].contains(".") {
      return path[0].split(separator: ".").map { $0.lowercased() }
    }
    return path.map { $0.lowercased() }
  }

  static func find(path: [String]) -> CLICommandSpec? {
    let normalized = normalize(path)
    for command in commands {
      if command.path.map({ $0.lowercased() }) == normalized { return command }
      for alias in command.aliases where alias.map({ $0.lowercased() }) == normalized {
        return command
      }
    }
    return nil
  }

  static func find(singleName name: String) -> CLICommandSpec? {
    find(path: name.split(whereSeparator: { $0 == "." || $0 == " " }).map(String.init))
  }
}
