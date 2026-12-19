import Foundation

/// Stateless JSON-RPC 2.0 / MCP dispatcher. One input line in, zero or one response lines out.
/// Keeping the protocol layer free of stdio I/O makes it directly unit-testable.
struct MCPProtocolHandler {
  let store: RiCStore
  let protocolVersion = "2025-06-18"

  func handle(line: String) -> [String] {
    let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return [] }
    guard let data = trimmed.data(using: .utf8),
          let object = try? JSONSerialization.jsonObject(with: data),
          let request = object as? [String: Any] else {
      return [encode(failureResponse(id: NSNull(), code: -32700, message: "Parse error"))]
    }

    let rawID = request["id"]
    let isNotification = rawID == nil || rawID is NSNull
    guard request["jsonrpc"] as? String == "2.0", let method = request["method"] as? String else {
      return [encode(failureResponse(id: rawID ?? NSNull(), code: -32600, message: "Invalid Request"))]
    }

    // Notifications (notably notifications/initialized) never receive a response.
    // rawID may be nil/NSNull (notification) or a concrete NSNumber/String (request).
    guard !isNotification, let id = rawID else { return [] }
    let params = request["params"] as? [String: Any]

    do {
      let result: [String: Any]
      switch method {
      case "initialize":
        let requestedVersion = params?["protocolVersion"] as? String
        let version: String
        if let requestedVersion, !requestedVersion.isEmpty {
          version = requestedVersion
        } else {
          version = protocolVersion
        }
        result = [
          "protocolVersion": version,
          "capabilities": ["tools": ["listChanged": false]],
          "serverInfo": ["name": "ric-mcp", "version": "1.0.0"]
        ]
      case "ping":
        result = [:]
      case "tools/list":
        result = ["tools": MCPTools.definitions]
      case "tools/call":
        guard let name = params?["name"] as? String, !name.isEmpty else {
          throw RicMCPError.invalidArgument("name is required")
        }
        let arguments = params?["arguments"] as? [String: Any] ?? [:]
        do {
          result = try MCPTools.call(name: name, arguments: arguments, store: store)
        } catch let error as RicMCPError {
          throw error // Bad arguments are a JSON-RPC error; runtime failures are tool errors.
        } catch {
          result = MCPTools.errorResult("Tool '\(name)' failed: \(error.localizedDescription)")
        }
      default:
        return [encode(failureResponse(id: id, code: -32601, message: "Method not found: \(method)"))]
      }
      return [encode(success(id: id, result: result))]
    } catch {
      let message = error.localizedDescription
      let code: Int = error is RicMCPError ? -32602 : -32603
      return [encode(failureResponse(id: id, code: code, message: message))]
    }
  }

  private func success(id: Any, result: [String: Any]) -> [String: Any] {
    ["jsonrpc": "2.0", "id": id, "result": result]
  }

  private func failureResponse(id: Any, code: Int, message: String) -> [String: Any] {
    [
      "jsonrpc": "2.0",
      "id": id,
      "error": ["code": code, "message": message]
    ]
  }

  private func encode(_ object: [String: Any]) -> String {
    JSONOutput.encode(object)
  }
}
