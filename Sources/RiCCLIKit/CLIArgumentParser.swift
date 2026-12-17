import Foundation

enum CLIOptionKind: Sendable, Equatable {
  case boolean
  case string
  case integer
  case enumeration([String])
  case list
}

struct CLIOptionSpec: Sendable {
  let name: String
  let kind: CLIOptionKind
  let help: String
  let valueName: String?
  let defaultValue: String?
  let repeatable: Bool

  init(
    _ name: String,
    kind: CLIOptionKind,
    help: String,
    valueName: String? = nil,
    defaultValue: String? = nil,
    repeatable: Bool = false
  ) {
    self.name = name
    self.kind = kind
    self.help = help
    self.valueName = valueName
    self.defaultValue = defaultValue
    self.repeatable = repeatable
  }

  var schemaKind: String {
    switch kind {
    case .boolean: return "boolean"
    case .string: return "string"
    case .integer: return "integer"
    case .enumeration: return "enum"
    case .list: return "string-list"
    }
  }

  var allowedValues: [String]? {
    if case .enumeration(let values) = kind { return values }
    return nil
  }
}

struct CLIPositionalSpec: Sendable {
  let name: String
  let required: Bool
  let variadic: Bool
  let help: String
}

struct CLICommandSpec: Sendable {
  let name: String
  let path: [String]
  let summary: String
  let description: String
  let usage: String
  let mutating: Bool
  let destructive: Bool
  let supportsDryRun: Bool
  let positionals: [CLIPositionalSpec]
  let options: [CLIOptionSpec]
  let examples: [String]
  let notes: [String]
  let aliases: [[String]]

  init(
    name: String,
    path: [String]? = nil,
    aliases: [[String]] = [],
    summary: String,
    description: String? = nil,
    usage: String? = nil,
    mutating: Bool = false,
    destructive: Bool = false,
    supportsDryRun: Bool = false,
    positionals: [CLIPositionalSpec] = [],
    options: [CLIOptionSpec] = [],
    examples: [String] = [],
    notes: [String] = []
  ) {
    self.name = name
    self.path = path ?? name.split(separator: ".").map(String.init)
    self.aliases = aliases
    self.summary = summary
    self.description = description ?? summary
    self.usage = usage ?? ("ric " + (path ?? name.split(separator: ".").map(String.init)).joined(separator: " ") + " [options]")
    self.mutating = mutating
    self.destructive = destructive
    self.supportsDryRun = supportsDryRun
    self.positionals = positionals
    self.options = options
    self.examples = examples
    self.notes = notes
  }
}

enum CLIGlobalOptions {
  static let specs: [CLIOptionSpec] = [
    CLIOptionSpec("data-dir", kind: .string, help: "Override the RiC data directory (default: ~/Library/Application Support/LexiContext or RIC_DATA_DIR).", valueName: "path"),
    CLIOptionSpec("pretty", kind: .boolean, help: "Pretty-print JSON output."),
    CLIOptionSpec("compact", kind: .boolean, help: "Force compact single-line JSON output (default when not attached to a TTY)."),
    CLIOptionSpec("json", kind: .boolean, help: "Accepted for compatibility; output is always JSON."),
    CLIOptionSpec("fields", kind: .list, help: "Comma-separated field projection for output data. Shorthand keys project items in collection responses.", valueName: "a,b,c"),
    CLIOptionSpec("help", kind: .boolean, help: "Show help for this command.")
  ]

  static let byName: [String: CLIOptionSpec] = Dictionary(uniqueKeysWithValues: specs.map { ($0.name, $0) })
  static let names: Set<String> = Set(specs.map(\.name))
}

struct ParsedCLIArguments {
  let spec: CLICommandSpec
  let positionals: [String]
  private let values: [String: [String]]
  private let flags: [String: Bool]
  let provided: Set<String>

  init(spec: CLICommandSpec, positionals: [String], values: [String: [String]], flags: [String: Bool], provided: Set<String>) {
    self.spec = spec
    self.positionals = positionals
    self.values = values
    self.flags = flags
    self.provided = provided
  }

  var helpRequested: Bool { flags["help"] ?? false }

  var dataDirOverride: String? { values["data-dir"]?.last }

  var fields: [String]? {
    guard let raw = values["fields"] else { return nil }
    let parts = raw.flatMap { $0.split(separator: ",", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) } }
      .filter { !$0.isEmpty }
    return parts.isEmpty ? nil : parts
  }

  func has(_ name: String) -> Bool { provided.contains(name) }

  func optionalString(_ name: String) -> String? {
    values[name]?.last
  }

  func requiredString(_ name: String) throws -> String {
    guard let value = values[name]?.last, !value.isEmpty else {
      throw RiCCLIError.missingArgument(
        "Missing required option --\(name).",
        hint: "Run `ric help \(spec.name.replacingOccurrences(of: ".", with: " "))` for usage."
      )
    }
    return value
  }

  func bool(_ name: String, default fallback: Bool = false) -> Bool {
    flags[name] ?? fallback
  }

  func boolIfProvided(_ name: String) -> Bool? {
    guard provided.contains(name) else { return nil }
    return flags[name] ?? false
  }

  func optionalInt(_ name: String) -> Int? {
    guard let raw = values[name]?.last else { return nil }
    return Int(raw)
  }

  func requiredInt(_ name: String) throws -> Int {
    guard let value = optionalInt(name) else {
      throw RiCCLIError.missingArgument("Missing required option --\(name).")
    }
    return value
  }

  func optionalList(_ name: String) -> [String]? {
    guard let raw = values[name] else { return nil }
    return raw.flatMap { $0.split(separator: ",", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) } }
  }
}

enum CLIArgumentParser {
  static func optionSpec(named name: String, in spec: CLICommandSpec) -> CLIOptionSpec? {
    spec.options.first(where: { $0.name == name }) ?? CLIGlobalOptions.byName[name]
  }

  static func allOptions(for spec: CLICommandSpec) -> [CLIOptionSpec] {
    spec.options + CLIGlobalOptions.specs.filter { global in !spec.options.contains(where: { $0.name == global.name }) }
  }

  static func parse(tokens: [String], spec: CLICommandSpec) throws -> ParsedCLIArguments {
    var positionals: [String] = []
    var values: [String: [String]] = [:]
    var flags: [String: Bool] = [:]
    var provided = Set<String>()
    var afterTerminator = false
    var index = 0

    func setValue(_ option: CLIOptionSpec, _ rawValue: String) throws {
      if !option.repeatable, provided.contains(option.name), option.kind != .list {
        throw RiCCLIError.invalidArgument("Option --\(option.name) was provided more than once.")
      }
      switch option.kind {
      case .boolean:
        throw RiCCLIError.invalidArgument("Option --\(option.name) is a boolean flag and does not take a value.")
      case .string:
        values[option.name, default: []].append(rawValue)
      case .integer:
        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Int(trimmed) != nil else {
          throw RiCCLIError.invalidArgument("Option --\(option.name) expects an integer; got `\(rawValue)`.")
        }
        values[option.name, default: []].append(trimmed)
      case .enumeration(let allowed):
        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let match = allowed.first(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) else {
          throw RiCCLIError.invalidArgument(
            "Option --\(option.name) expects one of: \(allowed.joined(separator: ", ")); got `\(rawValue)`."
          )
        }
        values[option.name, default: []].append(match)
      case .list:
        let parts = rawValue.split(separator: ",", omittingEmptySubsequences: false).map {
          $0.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if parts.isEmpty {
          values[option.name, default: []].append("")
        } else {
          values[option.name, default: []].append(contentsOf: parts)
        }
      }
      provided.insert(option.name)
    }

    while index < tokens.count {
      let token = tokens[index]
      index += 1

      if afterTerminator {
        positionals.append(token)
        continue
      }
      if token == "--" {
        afterTerminator = true
        continue
      }
      if token == "-h" {
        if let existing = flags["help"], existing == false {
          flags["help"] = true
        } else {
          flags["help"] = true
        }
        provided.insert("help")
        continue
      }
      if token.hasPrefix("--") && token.count > 2 {
        let body = String(token.dropFirst(2))
        let pieces = body.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
        let rawName = String(pieces[0])
        let inlineValue: String? = pieces.count > 1 ? String(pieces[1]) : nil
        guard let option = optionSpec(named: rawName, in: spec) else {
          throw RiCCLIError.invalidArgument(
            "Unknown option --\(rawName) for `\(spec.name)`.",
            hint: "Run `ric help \(spec.name.replacingOccurrences(of: ".", with: " "))` to see supported options."
          )
        }
        switch option.kind {
        case .boolean:
          if let inlineValue {
            let lowered = inlineValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            switch lowered {
            case "true", "1", "yes", "on":
              flags[option.name] = true
            case "false", "0", "no", "off":
              flags[option.name] = false
            default:
              throw RiCCLIError.invalidArgument("Option --\(option.name) expects true or false; got `\(inlineValue)`.")
            }
          } else {
            flags[option.name] = true
          }
          provided.insert(option.name)
        case .string, .integer, .enumeration, .list:
          let value: String
          if let inlineValue {
            value = inlineValue
          } else {
            guard index < tokens.count else {
              throw RiCCLIError.missingArgument("Option --\(option.name) requires a value.")
            }
            value = tokens[index]
            index += 1
          }
          try setValue(option, value)
        }
        continue
      }
      if token.hasPrefix("-") && token.count > 1 {
        throw RiCCLIError.invalidArgument(
          "Unknown option \(token).",
          hint: "Only long options are supported (except -h). Use `--` before positional values that begin with `-`."
        )
      }
      positionals.append(token)
    }

    let result = ParsedCLIArguments(
      spec: spec,
      positionals: positionals,
      values: values,
      flags: flags,
      provided: provided
    )
    guard !result.helpRequested else { return result }

    let requiredCount = spec.positionals.filter { $0.required && !$0.variadic }.count
      + (spec.positionals.last?.variadic == true && spec.positionals.last?.required == true ? 1 : 0)
    let allowsVariadic = spec.positionals.last?.variadic == true
    let maximumCount = allowsVariadic ? Int.max : spec.positionals.count
    if positionals.count < requiredCount {
      let names = spec.positionals.filter(\.required).map { "<\($0.name)>" }.joined(separator: " ")
      throw RiCCLIError.missingArgument(
        "Missing required argument(s): \(names).",
        hint: "Usage: \(spec.usage)"
      )
    }
    if positionals.count > maximumCount {
      throw RiCCLIError.invalidArgument(
        "Unexpected positional argument `\(positionals[maximumCount])`.",
        hint: "Usage: \(spec.usage)"
      )
    }
    return result
  }
}
