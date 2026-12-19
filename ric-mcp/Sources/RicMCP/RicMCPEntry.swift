import Foundation

@main
struct RicMCPEntry {
  static func main() {
    let store: RiCStore
    do {
      store = try RiCStore()
    } catch {
      FileHandle.standardError.write(Data("ric-mcp: \(error.localizedDescription)\n".utf8))
      exit(1)
    }

    let handler = MCPProtocolHandler(store: store)
    while let line = readLine(strippingNewline: true) {
      for response in handler.handle(line: line) {
        FileHandle.standardOutput.write(Data((response + "\n").utf8))
      }
    }
  }
}
