// swift-tools-version: 6.0
import PackageDescription

let package = Package(
  name: "ric-mcp",
  platforms: [.macOS(.v13)],
  products: [
    .executable(name: "ric-mcp", targets: ["RicMCP"])
  ],
  targets: [
    .executableTarget(
      name: "RicMCP",
      path: "Sources/RicMCP",
      linkerSettings: [.linkedLibrary("sqlite3")]
    ),
    .testTarget(
      name: "RicMCPTests",
      dependencies: ["RicMCP"],
      path: "Tests/RicMCPTests"
    )
  ],
  swiftLanguageModes: [.v6]
)
