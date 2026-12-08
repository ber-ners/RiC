import XCTest
@testable import RicMCP

final class MCPProtocolTests: XCTestCase {
  private func handler() throws -> (MCPProtocolHandler, TestFixture) {
    let fixture = try makeFixture()
    let store = try RiCStore(
      learningDBURL: fixture.learningURL,
      lexiconDBURL: fixture.lexiconURL,
      now: fixture.now
    )
    return (MCPProtocolHandler(store: store), fixture)
  }

  private func response(_ line: String) -> [String: Any] {
    let data = Data(line.utf8)
    return try! JSONSerialization.jsonObject(with: data) as! [String: Any]
  }

  private func toolPayload(_ line: String) -> [String: Any] {
    let result = response(line)["result"] as! [String: Any]
    let content = result["content"] as! [[String: Any]]
    let text = content[0]["type"] as! String
    XCTAssertEqual(text, "text")
    let payload = content[0]["text"] as! String
    return try! JSONSerialization.jsonObject(with: Data(payload.utf8)) as! [String: Any]
  }

  func testInitializeEchoesProtocolVersion() throws {
    let (handler, fixture) = try handler()
    defer { cleanup(fixture) }
    let lines = handler.handle(line: """
    {"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-05"}}
    """)
    XCTAssertEqual(lines.count, 1)
    let object = response(lines[0])
    XCTAssertEqual(object["jsonrpc"] as? String, "2.0")
    XCTAssertEqual((object["id"] as? NSNumber)?.intValue, 1)
    let result = try XCTUnwrap(object["result"] as? [String: Any])
    XCTAssertEqual(result["protocolVersion"] as? String, "2024-11-05")
    let capabilities = try XCTUnwrap(result["capabilities"] as? [String: Any])
    XCTAssertNotNil(capabilities["tools"])
    let serverInfo = try XCTUnwrap(result["serverInfo"] as? [String: Any])
    XCTAssertEqual(serverInfo["name"] as? String, "ric-mcp")
  }

  func testInitializedNotificationGetsNoResponse() throws {
    let (handler, fixture) = try handler()
    defer { cleanup(fixture) }
    XCTAssertTrue(handler.handle(line: #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#).isEmpty)
    XCTAssertTrue(handler.handle(line: "  ").isEmpty)
  }

  func testToolsList() throws {
    let (handler, fixture) = try handler()
    defer { cleanup(fixture) }
    let lines = handler.handle(line: #"{"jsonrpc":"2.0","id":"t","method":"tools/list"}"#)
    let result = try XCTUnwrap(response(lines[0])["result"] as? [String: Any])
    let tools = try XCTUnwrap(result["tools"] as? [[String: Any]])
    XCTAssertEqual(tools.map { $0["name"] as? String }, [
      "search_vocabulary", "get_word_context", "get_due_reviews", "get_study_stats", "lookup_lexicon"
    ])
    for tool in tools {
      let schema = try XCTUnwrap(tool["inputSchema"] as? [String: Any])
      XCTAssertEqual(schema["type"] as? String, "object")
      XCTAssertNotNil(tool["description"] as? String)
    }
  }

  func testToolsCallSearchAndContext() throws {
    let (handler, fixture) = try handler()
    defer { cleanup(fixture) }

    let search = handler.handle(line: """
    {"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"search_vocabulary","arguments":{"mastery":"mastered"}}}
    """)
    let searchPayload = toolPayload(search[0])
    let words = try XCTUnwrap(searchPayload["words"] as? [[String: Any]])
    XCTAssertEqual(words.count, 1)
    XCTAssertEqual(words[0]["word"] as? String, "serendipity")
    XCTAssertEqual(words[0]["mastery"] as? String, "mastered")
    XCTAssertEqual(words[0]["captureCount"] as? Int, 3)
    XCTAssertNotNil(words[0]["dueAt"] as? String)

    let context = handler.handle(line: """
    {"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"get_word_context","arguments":{"word":"serendipity"}}}
    """)
    let contextPayload = toolPayload(context[0])
    XCTAssertEqual(contextPayload["found"] as? Bool, true)
    let captures = try XCTUnwrap(contextPayload["captures"] as? [[String: Any]])
    XCTAssertEqual(captures.count, 2)
    XCTAssertEqual(captures[0]["sourceAppName"] as? String, "Google Chrome")
  }

  func testToolsCallStatsAndLexicon() throws {
    let (handler, fixture) = try handler()
    defer { cleanup(fixture) }

    let due = handler.handle(line: #"{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"get_due_reviews"}}"#)
    let duePayload = toolPayload(due[0])
    let summary = try XCTUnwrap(duePayload["summary"] as? [String: Any])
    XCTAssertEqual(summary["dueCount"] as? Int, 1)
    XCTAssertEqual((duePayload["words"] as? [[String: Any]])?.count, 2)

    let stats = handler.handle(line: #"{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"get_study_stats"}}"#)
    let statsPayload = toolPayload(stats[0])
    XCTAssertEqual((statsPayload["summary"] as? [String: Any])?["totalVocabulary"] as? Int, 4)
    XCTAssertEqual((statsPayload["recentSessions"] as? [[String: Any]])?.count, 2)

    let lexicon = handler.handle(line: """
    {"jsonrpc":"2.0","id":6,"method":"tools/call","params":{"name":"lookup_lexicon","arguments":{"word":"serendipity"}}}
    """)
    let lexiconPayload = toolPayload(lexicon[0])
    XCTAssertEqual((lexiconPayload["entries"] as? [[String: Any]])?.count, 2)
  }

  func testProtocolErrors() throws {
    let (handler, fixture) = try handler()
    defer { cleanup(fixture) }

    let parseError = response(handler.handle(line: "not json")[0])
    XCTAssertEqual((parseError["error"] as? [String: Any])?["code"] as? Int, -32700)

    let unknownMethod = response(handler.handle(line: #"{"jsonrpc":"2.0","id":7,"method":"nope"}"#)[0])
    XCTAssertEqual((unknownMethod["error"] as? [String: Any])?["code"] as? Int, -32601)

    let badArgs = response(handler.handle(line: #"{"jsonrpc":"2.0","id":8,"method":"tools/call","params":{}}"#)[0])
    XCTAssertEqual((badArgs["error"] as? [String: Any])?["code"] as? Int, -32602)

    let unknownTool = response(handler.handle(line: """
    {"jsonrpc":"2.0","id":9,"method":"tools/call","params":{"name":"not_a_tool"}}
    """)[0])
    let toolResult = try XCTUnwrap(unknownTool["result"] as? [String: Any])
    XCTAssertEqual(toolResult["isError"] as? Bool, true)

    let ping = response(handler.handle(line: #"{"jsonrpc":"2.0","id":10,"method":"ping"}"#)[0])
    XCTAssertNotNil(ping["result"])
  }
}
