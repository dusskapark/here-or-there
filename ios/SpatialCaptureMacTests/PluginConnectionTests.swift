import Foundation
import XCTest
@testable import SpatialCaptureMac

final class PluginConnectionTests: XCTestCase {
    private let fm = FileManager.default
    private let home = FileManager.default.temporaryDirectory.appendingPathComponent("Plugin Tests " + UUID().uuidString)
    private var folder: URL { home.appendingPathComponent("Local user's $(touch unexpected) plugins") }
    private var source: URL { folder.appendingPathComponent("plugins/here-or-there") }
    private let plugin = "here-or-there@here-or-there-local"

    override func setUpWithError() throws {
        try fm.createDirectory(at:home,withIntermediateDirectories:true)
        try fm.createDirectory(at:home.appendingPathComponent(".codex"),withIntermediateDirectories:true)
        try makeSource("0.5.0")
    }
    override func tearDownWithError() throws { try fm.removeItem(at:home) }

    private func json(_ object: Any, _ file: URL) throws {
        try fm.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true)
        try JSONSerialization.data(withJSONObject:object).write(to:file)
    }
    private func server(_ version: String) -> [String:Any] {
        ["command":"/bin/echo","args":["HereOrThereMCP " + version]]
    }
    private func makeSource(_ version: String) throws {
        let name = "here-or-there"
        let manifest: [String:Any] = ["name":name,"version":version,"mcpServers":"./.mcp.json"]
        try json(manifest,source.appendingPathComponent(".codex-plugin/plugin.json"))
        try json(manifest,source.appendingPathComponent(".claude-plugin/plugin.json"))
        try json(["mcpServers":[name:server(version)]],source.appendingPathComponent(".mcp.json"))
        try json(["name":"here-or-there-local","plugins":[["name":name,"source":["source":"local","path":"./plugins/"+name],
                "policy":["installation":"AVAILABLE","authentication":"ON_INSTALL"]]]],folder.appendingPathComponent(".agents/plugins/marketplace.json"))
    }

    private func session(_ host: PluginHost, _ file: URL) -> PluginConnection.Session {
        let cli = PluginConnection.CLI(executable:file,home:home,environment:[
            "CODEX_HOME":home.appendingPathComponent(".codex").path,
            "CLAUDE_CONFIG_DIR":home.appendingPathComponent(".claude").path
        ])
        return PluginConnection.Session(host:host,folder:folder,cli:cli)
    }

    func testIsolatedCodexInstallReenableUpgradeAndConflictingMCP() throws {
        guard let cli = PluginConnection.cli(.codex,home:home) else {throw XCTSkip("Codex CLI unavailable")}
        let probe = session(.codex,cli)
        try makeSource("0.4.0")
        XCTAssertEqual(try probe.run(install:false).state,.missingPlugin)
        XCTAssertTrue(try probe.run(install:true).isReady)
        let file = home.appendingPathComponent(".codex/config.toml")
        let config = try String(contentsOf:file,encoding:.utf8)
        try config.replacingOccurrences(of:"enabled = true",with:"enabled = false").write(to:file,atomically:true,encoding:.utf8)
        XCTAssertEqual(try probe.run(install:false).state,.disabled)
        XCTAssertTrue(try probe.run(install:true).isReady)
        try makeSource("0.5.0")
        XCTAssertEqual(try probe.run(install:false).state,.needsUpdate)
        XCTAssertTrue(try probe.run(install:true).isReady)
        let conflict = try String(contentsOf:file,encoding:.utf8) + "\n[mcp_servers.here-or-there]\ncommand = '/bin/false'\n"
        try conflict.write(to:file,atomically:true,encoding:.utf8)
        XCTAssertEqual(try probe.run(install:true).state,.misconfigured)
        XCTAssertEqual(try String(contentsOf:file,encoding:.utf8),conflict)
        XCTAssertFalse(fm.fileExists(atPath:home.appendingPathComponent("unexpected").path))
    }

    private func fake(_ code: String) throws -> URL {
        let file = home.appendingPathComponent("test CLI")
        try ("#!/bin/sh\n" + code + "\n").write(to:file,atomically:true,encoding:.utf8)
        try fm.setAttributes([.posixPermissions:0o700],ofItemAtPath:file.path)
        return file
    }

    func testClaudeStatusesAndScopedUpdate() throws {
        let cli = try fake("""
        case "$*" in
          'plugin marketplace list --json') cat sources ;;
          'plugin list --json') cat installed ;;
          'plugin update \(plugin) --scope user') cp updated installed ;;
          'plugin enable \(plugin) --scope user') cp enabled installed ;;
          *) touch unexpected; exit 1 ;;
        esac
        """)
        let probe = session(.claude,cli)
        let installed = home.appendingPathComponent("installed")
        let sources = home.appendingPathComponent("sources")
        try json([["name":"here-or-there-local","source":"directory","path":folder.path]],sources)
        try json([],installed)
        XCTAssertEqual(try probe.run(install:false).state,.missingPlugin)
        func item(_ version: String,_ scope: String,_ enabled: Bool) -> [String:Any] {
            ["id":plugin, "scope":scope, "enabled":enabled, "version":version, "mcpServers":["here-or-there":server(version)]]
        }
        try json([item("0.4.0","user",true)],installed)
        try json([item("0.5.0","user",false)],home.appendingPathComponent("updated"))
        try json([item("0.5.0","user",true)],home.appendingPathComponent("enabled"))
        XCTAssertEqual(try probe.run(install:false).state,.needsUpdate)
        XCTAssertTrue(try probe.run(install:true).isReady)
        for scope in ["project","local","managed"] {
            try json([item("0.4.0",scope,true)],installed)
            let state = try probe.run(install:true)
            XCTAssertEqual(state.state,.misconfigured)
            XCTAssertFalse(state.canInstall)
        }
        try json([["name":"here-or-there-local","source":"github","repo":"someone/plugins"]],sources)
        XCTAssertEqual(try probe.run(install:true).state,.misconfigured)
        XCTAssertFalse(fm.fileExists(atPath:home.appendingPathComponent("unexpected").path))
    }

    func testTimeoutInvalidResponsesAndShellQuoting() throws {
        let cli = try fake("exec /bin/sleep 10")
        var runner = session(.claude,cli).cli
        runner.timeout=0.05
        let start = Date()
        XCTAssertThrowsError(try runner.run(["plugin","list","--json"]))
        XCTAssertLessThan(Date().timeIntervalSince(start),2)
        let broken = try fake("echo bad; echo private >&2")
        XCTAssertThrowsError(try session(.claude,broken).run(install:true))
        for host in PluginHost.allCases {
            let command = try XCTUnwrap(host.fallbackCommand(folder:folder))
            XCTAssertTrue(command.contains("user'\\''s $(touch unexpected)"))
            XCTAssertNil(host.fallbackCommand(folder:home.appendingPathComponent("invalid\npath")))
        }
    }
}
