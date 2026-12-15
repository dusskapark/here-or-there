import Foundation

umask(0o077)
let arguments = Array(CommandLine.arguments.dropFirst())
if arguments == ["--version"] {
    print("Here or There MCP " + bridgeVersion)
} else if arguments.count == 2, arguments.first == "--import" {
    // Explicit interactive/CLI ingestion only. This command is not exposed as an MCP tool.
    do { output(try bridgeStore.register(URL(fileURLWithPath: arguments[1]))) }
    catch { output(["error":safeError(error)]); exit(1) }
} else if arguments.isEmpty || arguments == ["--stdio"] {
    serveMCP()
} else {
    FileHandle.standardError.write(Data("Expected --stdio, --version or --import <ZIP or GLB>\n".utf8))
    exit(64)
}
