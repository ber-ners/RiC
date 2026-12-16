import Foundation
import LexiContextCore

struct CLIOptionSchema: Encodable {
  let name: String
  let kind: String
  let help: String
  let valueName: String?
  let defaultValue: String?
  let repeatable: Bool
  let allowedValues: [String]?
}

struct CLIPositionalSchema: Encodable {
  let name: String
  let required: Bool
  let variadic: Bool
  let help: String
}

struct CLICommandSchema: Encodable {
  let name: String
  let path: [String]
  let aliases: [[String]]
  let summary: String
  let description: String
  let usage: String
  let mutating: Bool
  let destructive: Bool
  let supportsDryRun: Bool
  let positionals: [CLIPositionalSchema]
  let options: [CLIOptionSchema]
  let examples: [String]
  let notes: [String]
}

struct CLIExitCodeSchema: Encodable {
  let code: Int32
  let meaning: String
}

struct CLIBatchSchema: Encodable {
  let inputFormats: [String]
  let itemShape: String
  let itemFields: [String]
  let examples: [String]
  let notes: [String]
}

struct CLISchemaDocument: Encodable {
  let cliVersion: String
  let commandSchemaVersion: Int
  let bundleIdentifier: String
  let dataDirectoryName: String
  let supportedLearningSchemaVersion: String
  let supportedLexiconSchemaVersion: Int
  let outputEnvelope: String
  let errorEnvelope: String
  let fieldProjection: String
  let dateFormats: [String]
  let globalOptions: [CLIOptionSchema]
  let exitCodes: [CLIExitCodeSchema]
  let batch: CLIBatchSchema
  let commands: [CLICommandSchema]
}

enum CLIHelp {
  static func optionSchema(_ option: CLIOptionSpec) -> CLIOptionSchema {
    CLIOptionSchema(
      name: option.name,
      kind: option.schemaKind,
      help: option.help,
      valueName: option.valueName,
      defaultValue: option.defaultValue,
      repeatable: option.repeatable,
      allowedValues: option.allowedValues
    )
  }

  static func commandSchema(_ command: CLICommandSpec) -> CLICommandSchema {
    CLICommandSchema(
      name: command.name,
      path: command.path,
      aliases: command.aliases,
      summary: command.summary,
      description: command.description,
      usage: command.usage,
      mutating: command.mutating,
      destructive: command.destructive,
      supportsDryRun: command.supportsDryRun,
      positionals: command.positionals.map {
        CLIPositionalSchema(name: $0.name, required: $0.required, variadic: $0.variadic, help: $0.help)
      },
      options: command.options.map(optionSchema),
      examples: command.examples,
      notes: command.notes
    )
  }

  static func schemaDocument(for filter: CLICommandSpec?) -> CLISchemaDocument {
    let commands = filter.map { [commandSchema($0)] } ?? CLICommandRegistry.commands.map(commandSchema)
    return CLISchemaDocument(
      cliVersion: CLIVersion.current,
      commandSchemaVersion: CLIVersion.commandSchemaVersion,
      bundleIdentifier: RiCCompatibility.bundleIdentifier,
      dataDirectoryName: RiCCompatibility.dataDirectoryName,
      supportedLearningSchemaVersion: RiCCompatibility.supportedLearningSchemaVersion,
      supportedLexiconSchemaVersion: RiCCompatibility.supportedLexiconSchemaVersion,
      outputEnvelope: "Success: {\"ok\":true,\"command\":\"<canonical-name>\",\"data\":<data>}",
      errorEnvelope: "Failure: {\"ok\":false,\"command\":\"<canonical-name>\",\"error\":{\"code\":\"<CODE>\",\"message\":\"<text>\",\"hint\":\"<optional>\",\"details\":\"<optional>\"}}. Errors are written as JSON to stdout with a nonzero exit code.",
      fieldProjection: "--fields a,b.c projects data for every command. Missing keys are omitted; when no requested key exists at top level and the payload is a list envelope (records/entries/cards/backups/lexicons/sources/matches/results), scalar metadata is kept and each object in arrays is projected (e.g. `vocab list --fields word,meaning`).",
      dateFormats: ["ISO-8601 (e.g. 2026-12-17T09:30:00Z)", "YYYY-MM-DD (local midnight)", "epoch seconds", "now"],
      globalOptions: CLIGlobalOptions.specs.map(optionSchema),
      exitCodes: [
        CLIExitCodeSchema(code: 0, meaning: "Success"),
        CLIExitCodeSchema(code: 1, meaning: "Unexpected internal error"),
        CLIExitCodeSchema(code: 2, meaning: "Invalid/missing arguments or confirmation required"),
        CLIExitCodeSchema(code: 3, meaning: "Referenced resource not found"),
        CLIExitCodeSchema(code: 4, meaning: "Data store missing, corrupt, schema-incompatible, or lexicon unavailable"),
        CLIExitCodeSchema(code: 5, meaning: "Database locked or read-only conflict"),
        CLIExitCodeSchema(code: 6, meaning: "Write failed and was rolled back")
      ],
      batch: CLIBatchSchema(
        inputFormats: ["JSON array of objects", "NDJSON (one JSON object per non-empty line)"],
        itemShape: "{\"command\":\"vocab.capture\",\"args\":[\"ephemeral\",\"--context\",\"...\"]} OR {\"command\":\"vocab.capture\",\"positional\":[\"ephemeral\"],\"options\":{\"context\":\"...\",\"dry-run\":false}}",
        itemFields: ["command (required string; dot or space separated)", "args (optional string array alternative)", "positional (optional string array)", "options (optional object: string/number/bool/string[]; dryRun is shorthand for dry-run)", "dryRun (optional bool shorthand for --dry-run)"],
        examples: [
          "[{\"command\":\"vocab.capture\",\"positional\":[\"ephemeral\"],\"options\":{\"context\":\"Cherry blossoms are ephemeral.\"}}]",
          "{\"command\":\"review.submit\",\"args\":[\"ephemeral\",\"--rating\",\"good\"]}"
        ],
        notes: [
          "Batch output data: {dryRun, requested, processed, succeeded, failed, results:[{index, command, ok, exitCode, data|error}]}.",
          "Read and write items share one store session; write items are serialized behind the CLI write lock.",
          "Top-level exit code is 0 if every processed item succeeded, otherwise the first failing item's exit code.",
          "With --dry-run, mutating items must support dry-run; destructive items require yes:true in their own options unless dry-run. Non-mutating commands (e.g. export) still run and may write --output files."
        ]
      ),
      commands: commands
    )
  }

  static func globalOptionsText(indent: String = "  ") -> String {
    CLIGlobalOptions.specs.map { option -> String in
      let valueSuffix: String
      if let valueName = option.valueName { valueSuffix = " <\(valueName)>" } else { valueSuffix = "" }
      return "\(indent)--\(option.name)\(valueSuffix)\n\(indent)    \(option.help)"
    }.joined(separator: "\n")
  }

  static func commandOptionsText(_ command: CLICommandSpec, indent: String = "  ") -> String {
    let options = CLIArgumentParser.allOptions(for: command)
    return options.map { option -> String in
      let valueSuffix: String
      if let valueName = option.valueName { valueSuffix = " <\(valueName)>" } else { valueSuffix = "" }
      var line = "\(indent)--\(option.name)\(valueSuffix)"
      if let allowed = option.allowedValues {
        line += "  [\(allowed.joined(separator: "|"))]"
      }
      if let defaultValue = option.defaultValue {
        line += "  (default: \(defaultValue))"
      }
      return "\(line)\n\(indent)    \(option.help)"
    }.joined(separator: "\n")
  }

  static func rootHelp() -> String {
    var lines: [String] = []
    lines.append("ric \(CLIVersion.current) — agent-first CLI for RiC local learning data")
    lines.append("")
    lines.append("Usage:")
    lines.append("  ric <command> [options]")
    lines.append("  ric --help")
    lines.append("  ric --version")
    lines.append("  ric schema [command]")
    lines.append("")
    lines.append("Output is always structured JSON on stdout (except --help/--version); errors use a JSON envelope and nonzero exit codes.")
    lines.append("")
    lines.append("Store:")
    for command in CLICommandRegistry.topLevel where ["init", "doctor", "version", "schema", "batch", "export"].contains(command.name) {
      lines.append("  \(command.name.padding(toLength: 14, withPad: " ", startingAt: 0)) \(command.summary)")
    }
    lines.append("  backup list     List verified Learning.sqlite backups")
    lines.append("  backup create   Create a verified manual Learning.sqlite backup")
    lines.append("")
    lines.append("Lexicon:")
    for command in CLICommandRegistry.commands(inGroup: "lexicon") {
      let label = command.path.joined(separator: " ")
      lines.append("  \(label.padding(toLength: 22, withPad: " ", startingAt: 0)) \(command.summary)")
    }
    lines.append("")
    lines.append("Vocabulary:")
    for command in CLICommandRegistry.commands(inGroup: "vocab") {
      let label = command.path.joined(separator: " ")
      lines.append("  \(label.padding(toLength: 22, withPad: " ", startingAt: 0)) \(command.summary)")
    }
    lines.append("")
    lines.append("Review / learning:")
    for group in ["review", "stats"] {
      for command in CLICommandRegistry.commands(inGroup: group) {
        let label = command.path.joined(separator: " ")
        lines.append("  \(label.padding(toLength: 22, withPad: " ", startingAt: 0)) \(command.summary)")
      }
    }
    lines.append("")
    lines.append("Global options:")
    lines.append(globalOptionsText())
    lines.append("")
    lines.append("Exit codes: 0 ok, 1 internal, 2 usage/confirmation, 3 not found, 4 data unavailable, 5 locked/conflict, 6 write failed.")
    lines.append("Run `ric help <command>` or `ric schema` for machine-readable command metadata.")
    return lines.joined(separator: "\n") + "\n"
  }

  static func groupHelp(_ group: String) -> String {
    var lines: [String] = []
    lines.append("ric \(group) — RiC \(group) commands")
    lines.append("")
    lines.append("Usage:")
    lines.append("  ric \(group) <subcommand> [options]")
    lines.append("")
    lines.append("Subcommands:")
    for command in CLICommandRegistry.commands(inGroup: group) {
      let verb = command.path.dropFirst().joined(separator: " ")
      lines.append("  \(verb.padding(toLength: 18, withPad: " ", startingAt: 0)) \(command.summary)")
    }
    lines.append("")
    lines.append("Global options:")
    lines.append(globalOptionsText())
    lines.append("Run `ric help \(group) <subcommand>` for details.")
    return lines.joined(separator: "\n") + "\n"
  }

  static func commandHelp(_ command: CLICommandSpec) -> String {
    var lines: [String] = []
    lines.append("\(command.name) — \(command.summary)")
    lines.append("")
    lines.append(command.description)
    lines.append("")
    lines.append("Usage:")
    lines.append("  \(command.usage)")
    if !command.positionals.isEmpty {
      lines.append("")
      lines.append("Arguments:")
      for positional in command.positionals {
        let suffix = positional.variadic ? "..." : (positional.required ? "" : "?")
        lines.append("  \(positional.name)\(suffix)")
        lines.append("      \(positional.help)")
      }
    }
    if !command.options.isEmpty {
      lines.append("")
      lines.append("Options:")
      lines.append(commandOptionsText(command, indent: "  "))
    }
    lines.append("")
    lines.append("Global options (valid for every command; also accepted before the command):")
    lines.append(globalOptionsText())
    if !command.examples.isEmpty {
      lines.append("")
      lines.append("Examples:")
      for example in command.examples {
        lines.append("  \(example)")
      }
    }
    if !command.notes.isEmpty {
      lines.append("")
      lines.append("Notes:")
      for note in command.notes {
        lines.append("  - \(note)")
      }
    }
    if command.mutating {
      lines.append("")
      var behavior = "This command mutates local RiC data"
      if command.destructive { behavior += " (destructive: --yes required; --dry-run previews)" }
      else if command.supportsDryRun { behavior += " (--dry-run previews without writing)" }
      lines.append(behavior + ". Writes are serialized by a CLI lock and the running RiC app is notified to refresh.")
    }
    return lines.joined(separator: "\n") + "\n"
  }
}
