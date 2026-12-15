import Foundation
import Darwin

enum PluginHost: String, CaseIterable, Sendable {
    case codex, claude

    var installURL: URL {
        switch self {
        case .codex: URL(string:"https://developers.openai.com/codex/cli/")!
        case .claude: URL(string:"https://code.claude.com/docs/en/setup")!
        }
    }

    /// For explicit copying into Terminal only. Installation never invokes a shell.
    var fallbackCommand: String? {
        guard let folder = PluginConnection.installedFolder(home: PluginConnection.home) else { return nil }
        return fallbackCommand(folder: folder)
    }

    func fallbackCommand(folder: URL) -> String? {
        guard folder.isFileURL, folder.path.rangeOfCharacter(from:.controlCharacters) == nil else { return nil }
        let quoted = "'" + folder.path.replacingOccurrences(of:"'",with:"'\\''") + "'"
        let source = "\(rawValue) plugin marketplace add \(quoted)"
        let plugin = PluginConnection.id
        switch self {
        case .codex: return source + " && codex plugin add " + plugin
        case .claude: return source + " --scope user && claude plugin install " + plugin + " --scope user"
        }
    }
}

struct PluginStatus: Equatable, Sendable {
    enum State: Sendable { case missingCLI, missingPlugin, disabled, needsUpdate, misconfigured, ready, unknown }
    let state: State
    let detail: String
    var isReady: Bool { state == .ready }
    var canInstall: Bool { [.missingPlugin,.disabled,.needsUpdate].contains(state) }
}

enum PluginConnection {
    static let name = "here-or-there"
    #if HOT_STORE
    static let market = "here-or-there-store"
    #else
    static let market = "here-or-there-local"
    #endif
    static let id = name + "@" + market
    #if HOT_STORE
    // A sandboxed editor cannot inspect or run a host's external CLI.
    // Report a connection only after a client establishes an MCP session.
    static var home: URL { Bundle.main.bundleURL }
    static func installedFolder(home: URL) -> URL? {
        guard home.path == "/Applications/Here or There.app" else {return nil}
        return home.appendingPathComponent("Contents/Resources/StorePlugins")
    }
    static func check(_ host: PluginHost) async -> PluginStatus {
        let live = MCPAccess.externalHosts.contains(where:host.recognizes)
        return PluginStatus(state:live ? .ready : .unknown, detail:live ? "" : AIText.pick(
            "플러그인 등록 후 새 로컬 대화에서 연결을 확인하세요.",
            "After setup, check the connection in a new local chat."))
    }
    static func install(_ host: PluginHost) async throws -> PluginStatus {
        throw StudioError(AIText.pick("AI 앱에서 플러그인을 등록하세요.", "Register the plugin in the AI client."))
    }
    #else
    static var home: URL {
        if let path = ProcessInfo.processInfo.environment["HOME"], path.hasPrefix("/") {
            return URL(fileURLWithPath:path, isDirectory:true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
    }

    // Match the search order of the shipped .mcp.json. A marketplace inside
    // DerivedData, a disk image, or Downloads won't survive a move or reinstall.
    static func installedFolder(home: URL) -> URL? {
        let debug = home.appendingPathComponent("Library/Caches/HereOrThere-LocalDebug/Build/Products/Debug/Here or There Debug.app/Contents")
        if executable(debug.appendingPathComponent("Helpers/HereOrThereMCP")) {
            return debug.appendingPathComponent("Resources/AIPlugins")
        }
        for root in [home.appendingPathComponent("Applications"),URL(fileURLWithPath:"/Applications")] {
            let contents = root.appendingPathComponent("Here or There.app/Contents")
            if executable(contents.appendingPathComponent("Helpers/HereOrThereMCP")) {
                return contents.appendingPathComponent("Resources/AIPlugins")
            }
        }
        return nil
    }

    private static func executable(_ file: URL) -> Bool {
        let resolved = file.resolvingSymlinksInPath()
        return FileManager.default.isExecutableFile(atPath:resolved.path)
            && (try? resolved.resourceValues(forKeys:[.isRegularFileKey]).isRegularFile) == true
    }

    static func cli(_ host: PluginHost, home: URL) -> URL? {
        let roots = [URL(fileURLWithPath:"/Applications"),home.appendingPathComponent("Applications")]
        var options = host == .codex ? roots.flatMap { root in
            ["ChatGPT.app/Contents/Resources/codex-cli/bin/codex", "Codex.app/Contents/Resources/codex"]
                .map { root.appendingPathComponent($0) }
        } : []
        options += ["/opt/homebrew/bin","/usr/local/bin",home.appendingPathComponent(".local/bin").path,
                    home.appendingPathComponent(".npm-global/bin").path]
            .map { URL(fileURLWithPath:$0).appendingPathComponent(host.rawValue) }
        return options.first(where:executable)
    }

    static func check(_ host: PluginHost) async -> PluginStatus {
        // A cold launch of the host CLI can exceed its first deadline. Only
        // retry read-only discovery. Never repeat an installation on timeout.
        do {
            do { return try await perform(host, install:false) }
            catch Issue.timedOut {
                try Task.checkCancellation()
                return try await perform(host, install:false)
            }
        } catch { return issue(error) }
    }

    static func install(_ host: PluginHost) async throws -> PluginStatus {
        do { return try await perform(host, install:true) }
        catch { throw Failure(errorDescription:issue(error).detail) }
    }

    private struct Failure: LocalizedError { let errorDescription: String? }
    private enum Issue: Error { case unreadable, timedOut, command }
    private static func issue(_ error: Error) -> PluginStatus {
        let pick = AIText.pick
        let text: String
        switch error {
        case Issue.timedOut: text = pick("명령 응답이 늦습니다. 잠시 후 다시 확인하세요.", "The CLI timed out. Check again shortly.")
        case Issue.command: text = pick("명령을 완료하지 못했습니다. CLI 버전과 설정 권한을 확인하세요.",
                                        "The command failed. Check the CLI version and configuration permissions.")
        default: text = pick("연결 상태를 읽지 못했습니다. CLI를 업데이트하고 다시 확인하세요.",
                              "Could not read the connection status. Update the CLI and check again.")
        }
        return PluginStatus(state:.unknown,detail:text)
    }

    // Process and file checks run on a worker, never on the main actor.
    private static func perform(_ host: PluginHost, install: Bool) async throws -> PluginStatus {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos:.userInitiated).async {
                continuation.resume(with:Result {
                    let home = home
                    guard let binary = cli(host,home:home) else {
                        return PluginStatus(state:.missingCLI,detail:AIText.pick(
                            "이 Mac에서 \(host.rawValue) 명령을 찾지 못했습니다.",
                            "The \(host.rawValue) CLI was not found on this Mac."))
                    }
                    guard let folder = installedFolder(home:home),
                          let bundled = Bundle.main.resourceURL?.appendingPathComponent("AIPlugins"),
                          let current = try? Definition(host,folder:bundled),
                          let installed = try? Definition(host,folder:folder), installed == current else {
                        return PluginStatus(state:.misconfigured,detail:AIText.pick(
                            "이 버전의 여기저기를 응용 프로그램 폴더에 설치하고 다시 확인하세요.",
                            "Install this version of Here or There in Applications, then check again."))
                    }
                    let cli = CLI(executable:binary,home:home,environment:ProcessInfo.processInfo.environment)
                    return try Session(host:host,folder:folder,cli:cli).run(install:install)
                })
            }
        }
    }

    typealias Object = [String:Any]
    private static func json(_ data: Data) throws -> Any { try JSONSerialization.jsonObject(with:data) }
    private static func read(_ url: URL) throws -> Object {
        let info = try url.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey,.isSymbolicLinkKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true, (info.fileSize ?? Int.max) <= 128*1024,
              let object = try json(Data(contentsOf:url)) as? Object else { throw Issue.unreadable }
        return object
    }

    private struct Definition: Equatable {
        let version: String
        let command: String
        let args: [String]
        init(_ host: PluginHost,folder: URL) throws {
            let plugin = folder.appendingPathComponent("plugins/" + name)
            let versionFile = plugin.appendingPathComponent(".\(host.rawValue)-plugin/plugin.json")
            let info = try read(versionFile)
            guard info["name"] as? String == name, let version = info["version"] as? String, !version.isEmpty,
                  let servers = try read(plugin.appendingPathComponent(".mcp.json"))["mcpServers"] as? Object,
                  let server = servers[name] as? Object, let command = server["command"] as? String,
                  let args = server["args"] as? [String], args.contains(where:{$0.contains("HereOrThereMCP")}) else {
                throw Issue.unreadable
            }
            self.version = version
            self.command = command
            self.args = args
        }

        func matches(_ server: Object, version old: String) -> Bool {
            let actual = server["args"] as? [String]
            // In 0.4.0 the launcher's error message mentions the old minimum version.
            let previous = args.map { $0.replacingOccurrences(of:version,with:old) }
            return server["command"] as? String == command && (actual == args || actual == previous)
                && (server["type"] as? String ?? "stdio") == "stdio"
                && (server["env"] as? Object ?? [:]).isEmpty && (server["env_vars"] as? [String] ?? []).isEmpty
                && server["cwd"] as? String == nil
        }
    }

    struct Session {
        let host: PluginHost
        let folder: URL
        let cli: CLI

        private struct Step {
            let status: PluginStatus
            var command: [String]? = nil
        }

        func run(install: Bool) throws -> PluginStatus {
            let definition = try Definition(host,folder:folder)
            var step = try inspect(definition)
            guard install else { return step.status }
            var attempted = Set<[String]>()
            while let command = step.command {
                guard attempted.count < 3, attempted.insert(command).inserted else { throw Issue.command }
                _ = try cli.run(command)
                // Recheck scope and source after each change, including marketplace registration.
                step = try inspect(definition)
            }
            return step.status
        }

        private func inspect(_ expected: Definition) throws -> Step {
            let pick = AIText.pick
            let codex = host == .codex
            let conflict = Step(status:.init(state:.misconfigured,detail:pick(
                "같은 이름의 다른 출처, 설치 범위 또는 도우미가 있습니다. 기존 설정을 유지했습니다.",
                "A different source, installation scope or helper uses this name. Existing settings were preserved.")))
            let sourceList = try json(cli.run(["plugin","marketplace","list","--json"]))
            guard let sources = codex ? (sourceList as? Object)?["marketplaces"] as? [Object] : sourceList as? [Object]
                else { throw Issue.unreadable }
            let local = sources.filter { $0["name"] as? String == market }
            func same(_ path: Any?, _ target: URL) -> Bool {
                guard let path = path as? String, path.hasPrefix("/") else { return false }
                return URL(fileURLWithPath:path).resolvingSymlinksInPath().path == target.resolvingSymlinksInPath().path
            }
            if let entry = local.first {
                guard local.count == 1 else { return conflict }
                if codex {
                    guard let origin = entry["marketplaceSource"] as? Object, origin["sourceType"] as? String == "local",
                          same(origin["source"],folder), same(entry["root"],folder) else { return conflict }
                } else {
                    guard entry["source"] as? String == "directory", same(entry["path"],folder),
                          (entry["scope"] as? String ?? "user") == "user" else { return conflict }
                }
            }
            // Installed entries only. Never pass --available, upgrade or a remote URL.
            let args = codex ? ["plugin","list","--marketplace",market,"--json"] : ["plugin","list","--json"]
            let listing = try json(cli.run(args))
            guard let installed = codex ? (listing as? Object)?["installed"] as? [Object] : listing as? [Object] else {
                throw Issue.unreadable
            }
            let entries = installed.filter { $0[codex ? "pluginId":"id"] as? String == id }
            let add = ["plugin","add",id]
            let scope = ["--scope","user"]
            let register = ["plugin","marketplace","add",folder.path] + (codex ? [] : scope)
            let selected = folder.appendingPathComponent("plugins/" + name)
            let transport = codex ? try cli.codexServer() : nil
            guard let entry = entries.first else {
                guard transport == nil else { return conflict }
                return Step(status:.init(state:.missingPlugin,detail:pick(
                    "여기저기 플러그인을 설치하면 이 Mac의 도우미를 사용할 수 있습니다.",
                    "Install the Here or There plugin to use the helper on this Mac.")),
                    command:local.isEmpty ? register : (codex ? add : ["plugin","install",id] + scope))
            }
            guard entries.count == 1, local.count == 1, let enabled = entry["enabled"] as? Bool,
                  let version = (entry["folderVersion"] ?? entry["version"]) as? String,
                  !version.isEmpty else { return conflict }
            if codex {
                guard let origin = entry["marketplaceSource"] as? Object, origin["sourceType"] as? String == "local",
                      same(origin["source"],folder), let plugin = entry["source"] as? Object,
                      plugin["source"] as? String == "local", same(plugin["path"],selected) else { return conflict }
                if let transport {
                    guard let server = transport["transport"] as? Object, expected.matches(server,version:version),
                          transport["enabled"] as? Bool == true else { return conflict }
                } else if enabled {
                    return Step(status:.init(state:.needsUpdate,detail:pick(
                        "도우미 설정이 누락되었습니다. 플러그인을 다시 연결하세요.",
                        "The helper configuration is missing. Reconnect the plugin.")),command:add)
                }
            } else {
                guard entry["scope"] as? String == "user" else { return conflict }
                if let direct = entry["readFromFolder"], !same(direct,selected) { return conflict }
                if let servers = entry["mcpServers"] as? Object {
                    guard let server = servers[name] as? Object, expected.matches(server,version:version) else { return conflict }
                } else if enabled && version == expected.version {
                    let root = URL(fileURLWithPath:cli.environment["CLAUDE_CONFIG_DIR"] ?? cli.home.appendingPathComponent(".claude").path)
                    let cached = root.appendingPathComponent("plugins/cache/\(market)/\(name)/\(version)")
                    guard same(entry["installPath"],cached) || same(entry["readFromFolder"],selected),
                          let servers = try? read((entry["readFromFolder"] == nil ? cached : selected)
                            .appendingPathComponent(".mcp.json"))["mcpServers"] as? Object,
                          let server = servers[name] as? Object, expected.matches(server,version:version) else { return conflict }
                }
            }
            if version != expected.version {
                guard version.compare(expected.version,options:.numeric) == .orderedAscending else { return conflict }
                return Step(status:.init(state:.needsUpdate,detail:pick(
                    "이 앱에 포함된 플러그인으로 업데이트하세요.", "Update to the plugin included in this app.")),
                    command:codex ? add : ["plugin","update",id] + scope)
            }
            if !enabled {
                return Step(status:.init(state:.disabled,detail:pick(
                    "플러그인이 꺼져 있습니다. 활성화하면 새 대화에서 사용할 수 있습니다.",
                    "The plugin is disabled. Enable it for new chats.")),
                    command:codex ? add : ["plugin","enable",id] + scope)
            }
            return Step(status:.init(state:.ready,detail:pick(
                "플러그인과 로컬 도우미가 설정되었습니다. 새 대화에서 시작하세요.",
                "The plugin and local helper are configured. Start a new chat.")))
        }
    }

    struct CLI {
        let executable: URL
        let home: URL
        let environment: [String:String]
        var timeout: TimeInterval = 10

        func codexServer() throws -> Object? {
            let data = try run(["mcp","get",name,"--json"],allowAbsent:true)
            if data.isEmpty {return nil}
            guard let object = try json(data) as? Object, object["name"] as? String == name else {throw Issue.unreadable}
            return object
        }

        func run(_ args: [String], allowAbsent: Bool = false) throws -> Data {
            let process = Process(), output = Pipe(), errors = Pipe()
            process.executableURL = executable
            process.arguments = args
            process.currentDirectoryURL = home
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = output
            process.standardError = errors
            var env = [
                "HOME": home.path, "PATH":"/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin:"
                    + home.appendingPathComponent(".local/bin").path,
                "LANG":"en_US.UTF-8","NO_COLOR":"1","DISABLE_AUTOUPDATER":"1",
                "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC":"1","DISABLE_TELEMETRY":"1",
                "CODEX_DISABLE_UPDATE_CHECK":"1"
            ]
            for key in ["CODEX_HOME","CLAUDE_CONFIG_DIR","TMPDIR"] {
                if let path = environment[key], path.hasPrefix("/") {env[key] = path}
            }
            process.environment = env
            let out = output.fileHandleForReading.fileDescriptor, err = errors.fileHandleForReading.fileDescriptor
            guard fcntl(out,F_SETFL,O_NONBLOCK) != -1, fcntl(err,F_SETFL,O_NONBLOCK) != -1 else {throw Issue.command}
            try process.run()
            defer {
                if process.isRunning { kill(process.processIdentifier,SIGKILL) }
            }
            let deadline = ProcessInfo.processInfo.systemUptime + timeout
            var stdout = Data(), stderr = Data()
            var buffer = [UInt8](repeating:0,count:16384)
            func drain(_ fd: Int32, into data: inout Data) throws {
                while true {
                    let count = Darwin.read(fd,&buffer,buffer.count)
                    if count <= 0 { break }
                    guard data.count + count <= 4<<20 else {throw Issue.unreadable}
                    data.append(buffer,count:count)
                }
            }
            repeat {
                try drain(out,into:&stdout)
                try drain(err,into:&stderr)
                if !process.isRunning {break}
                guard ProcessInfo.processInfo.systemUptime < deadline else {throw Issue.timedOut}
                usleep(10_000)
            } while true
            try drain(out,into:&stdout)
            try drain(err,into:&stderr)
            if process.terminationStatus != 0 {
                if allowAbsent && process.terminationStatus == 1 &&
                    String(decoding:stderr,as:UTF8.self).contains("No MCP server named '\(name)' found.") {return Data()}
                throw Issue.command
            }
            guard !allowAbsent || !stdout.isEmpty else {throw Issue.unreadable}
            return stdout
        }
    }
    #endif
}
