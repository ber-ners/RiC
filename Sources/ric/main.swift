import Foundation
import RiCCLIKit

@main
struct RiCCommand {
  static func main() async {
    let result = await RiCCommandRunner.run(arguments: Array(CommandLine.arguments.dropFirst()))
    if !result.stdout.isEmpty {
      FileHandle.standardOutput.write(Data(result.stdout.utf8))
    }
    if !result.stderr.isEmpty {
      FileHandle.standardError.write(Data(result.stderr.utf8))
    }
    exit(result.exitCode)
  }
}
