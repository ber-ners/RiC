// swift-tools-version: 6.0
import PackageDescription

let package = Package(
  name: "LexiContextCore",
  platforms: [
    .macOS(.v14)
  ],
  products: [
    .library(
      name: "LexiContextCore",
      targets: ["LexiContextCore"]
    ),
    .library(
      name: "RiCCLIKit",
      targets: ["RiCCLIKit"]
    ),
    .executable(
      name: "ric",
      targets: ["ric"]
    )
  ],
  targets: [
    // Compiles the existing app business layer in place through symlinks under
    // Sources/LexiContextCoreData/Shared, plus the package-only public facade.
    .target(
      name: "LexiContextCore",
      path: "Sources/LexiContextCoreData",
      linkerSettings: [
        .linkedLibrary("sqlite3")
      ]
    ),
    .target(
      name: "RiCCLIKit",
      dependencies: ["LexiContextCore"],
      path: "Sources/RiCCLIKit",
      resources: [
        .copy("Resources/Lexicons")
      ],
      linkerSettings: [
        .linkedLibrary("sqlite3")
      ]
    ),
    .executableTarget(
      name: "ric",
      dependencies: ["RiCCLIKit"],
      path: "Sources/ric"
    ),
    .testTarget(
      name: "LexiContextCoreTests",
      dependencies: ["LexiContextCore", "RiCCLIKit"]
    )
  ],
  swiftLanguageModes: [.v6]
)
