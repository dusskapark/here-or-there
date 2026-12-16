import Foundation

umask(0o077)
let arguments = Array(CommandLine.arguments.dropFirst())
#if DEBUG
// Test-only stand-in for the editor in the isolated synthetic scan suite.
// No MCP client can register a path, start a job, or opt in to photos.
if arguments.count == 2, arguments.first == "--test-project",
   ProcessInfo.processInfo.environment["HERE_OR_THERE_TEST_ROOT"]?.hasPrefix("/") == true {
    do {
        let project = try bridgeStore.prepareProject(URL(fileURLWithPath:arguments[1]),host:"Codex",includePhotos:false)
        guard let job = project.job else {exit(65)}
        output(["project_id":project.id.uuidString, "job_id":job.uuidString])
        while try bridgeStore.homeStatus(job)["status"] as? String == "running" {
            Thread.sleep(forTimeInterval:0.1)
        }
        exit(0)
    } catch { output(["error":safeError(error)]); exit(1) }
}
#endif
if arguments == ["--version"] {
    print("Here or There MCP " + bridgeVersion)
} else if arguments.count == 2, arguments.first == "--import" {
    // Explicit interactive/CLI ingestion only. This command is not exposed as an MCP tool.
    do { output(try bridgeStore.register(URL(fileURLWithPath: arguments[1]))) }
    catch { output(["error":safeError(error)]); exit(1) }
} else {
    guard arguments.isEmpty || arguments == ["--stdio"] || arguments == ["--studio"] else {exit(64)}
    serveMCP()
}
