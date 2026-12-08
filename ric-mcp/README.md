# ric-mcp

A macOS-native, **read-only** MCP server for RiC / LexiContext. It speaks MCP's
stdio transport (newline-delimited JSON-RPC 2.0) and exposes your saved
vocabulary, review state, study history and local lexicon to MCP clients.

No third-party packages: Foundation + SQLite3 only. Both databases are opened
with `SQLITE_OPEN_READONLY`; the server never writes, migrates or creates data.

## Tools

| Tool | What it returns |
| --- | --- |
| `search_vocabulary` | Words matching an optional keyword, `status` (matched / manualMatched / unmatched) and `mastery` (new / learning / review / mastered / lapsed) filter: phonetics, part of speech, meaning, mastery, due date, capture count. |
| `get_word_context` | Full details for one word plus recent captures: source app, window title, captured text/sentence and timestamp. |
| `get_due_reviews` | Words due now or lapsed in the last 7 days, with due/overdue/lapsed/mastered summary counts and next due date. |
| `get_study_stats` | Totals for vocabulary, captures, review logs and study sessions, plus a recent-window activity summary, rating distribution and latest sessions. |
| `lookup_lexicon` | Definitions from `Lexicon.sqlite` (`lexicon_entries`), with phonetics, POS, tags and examples; exact match first, then prefix. |

## Build and test

Requires macOS 13+ and Swift 6 (Xcode command-line tools). From the repository root:

```sh
swift build -c release --package-path ric-mcp
swift test --package-path ric-mcp
```

The binary is at:

```
ric-mcp/.build/release/ric-mcp
```

Use an absolute path in client configs — `~` and relative paths are not expanded
inside JSON. You may copy the binary somewhere stable (for example
`/usr/local/bin/ric-mcp`) and use that path instead.

## Configure MCP clients

Add a stdio server entry named `ric-mcp` using the **absolute** binary path.
Replace `/path/to/ric-mcp/.build/release/ric-mcp` below with your real path.

### Gemini Desktop / Gemini CLI (local MCP)

Add the entry to `~/.gemini/settings.json` (all projects) or
`<project>/.gemini/settings.json` (Project settings for Gemini Code Assist):

```json
{
  "mcpServers": {
    "ric-mcp": {
      "command": "/path/to/ric-mcp/.build/release/ric-mcp",
      "args": []
    }
  }
}
```

Equivalent CLI form: `gemini mcp add --scope user ric-mcp /path/to/ric-mcp/.build/release/ric-mcp`.
Check with `/mcp list` inside Gemini, then `/mcp reload` after config changes.

### Claude Desktop

Edit `~/Library/Application Support/Claude/claude_desktop_config.json`
(create it if missing), preserving any existing `mcpServers` entries:

```json
{
  "mcpServers": {
    "ric-mcp": {
      "command": "/path/to/ric-mcp/.build/release/ric-mcp",
      "args": []
    }
  }
}
```

Fully quit and reopen Claude Desktop — closing the window is not enough.

### Cursor

Add the same entry to `~/.cursor/mcp.json` (global) or `<project>/.cursor/mcp.json`
(project), or use Settings → MCP → Add new MCP Server with Transport `stdio`:

```json
{
  "mcpServers": {
    "ric-mcp": {
      "command": "/path/to/ric-mcp/.build/release/ric-mcp",
      "args": []
    }
  }
}
```

Reload the MCP panel; the indicator should be green. Tools are called by the
Agent, not plain Chat.

### File access permission

When a client asks for file-system permission, grant **Allow full file access**
(or allow access to `~/Library/Application Support/LexiContext/`) so the
server can read:

- `~/Library/Application Support/LexiContext/Learning.sqlite`
- `~/Library/Application Support/LexiContext/Lexicon.sqlite`

macOS TCC can otherwise block a client-launched child process from seeing the
Application Support directory. This permission only enables reads: the server
itself always opens the databases read-only. The databases are created by RiC
on first launch, so start the app at least once before configuring the server.

## Protocol

Newline-delimited JSON-RPC 2.0 over stdin/stdout. Supported methods:
`initialize`, `notifications/initialized` (no reply), `ping`, `tools/list`,
`tools/call`. Diagnostics go to stderr only; stdout carries responses only.
Dates are ISO-8601 UTC, converted from CoreData's 2001-01-01 reference epoch.
