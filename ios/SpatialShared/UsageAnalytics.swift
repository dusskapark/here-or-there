import Foundation
import Darwin
import StoreKit

/// The editor and its bundled local MCP processes share a consent record, never projects or chat inputs.
/// No general-purpose event properties or user identity are accepted at this boundary.
enum UsageAnalytics {
    enum Event: String, CaseIterable, Codable, Sendable {
        case appOpen = "hot_app_open"
        case spaceCreated = "hot_space_created"
        case captureStarted = "hot_capture_started"
        case captureCompleted = "hot_capture_completed"
        case captureImported = "hot_capture_imported"
        case modelOpened = "hot_model_opened"
        case layoutSaved = "hot_layout_saved"
        case furnitureAdded = "hot_furniture_added"
        case modelExported = "hot_model_exported"
        case shareOpened = "hot_share_opened"
        case campaignOpen = "hot_campaign_open"
        case mcpConnected = "hot_mcp_connected"
        case mcpSampleRoom = "hot_mcp_sample_room"
        case mcpSelectCapture = "hot_mcp_select_capture"
        case mcpBuildModel = "hot_mcp_build_model"
        case mcpReconstructHome = "hot_mcp_reconstruct_home"
        case mcpCreateFurniture = "hot_mcp_create_furniture"
        case mcpPreviewModel = "hot_mcp_preview_model"

        var isMCP: Bool { rawValue.hasPrefix("hot_mcp_") }
    }

    private static var appBundle: Bundle? {
        let main = Bundle.main
        if main.bundleURL.pathExtension == "app" { return main }
        #if os(macOS)
        if let executable = main.executableURL, executable.lastPathComponent == "HereOrThereMCP" {
            let helpers = executable.deletingLastPathComponent()
            let parent = helpers.deletingLastPathComponent().deletingLastPathComponent()
            if helpers.lastPathComponent == "Helpers", parent.pathExtension == "app" {
                return Bundle(url: parent)
            }
        }
        #endif
        return nil
    }

    private static let live: Engine = {
        let bundle = appBundle
        let info = bundle?.infoDictionary
        let productionID = info?["HOTProductionBundleID"] as? String ?? ""
        let root: URL
        var build = ""
        let helper = Bundle.main.bundleURL.pathExtension != "app" || CommandLine.arguments.contains("--mcp-stdio")
        #if os(macOS)
        root = MCPAccess.supportDirectory
        // Local-only key for the actual containing app. A replaced build must verify again.
        var metadata = stat()
        if let path = bundle?.executableURL?.path, let number = info?["CFBundleVersion"] as? String,
           lstat(path,&metadata) == 0 {
            build = number + "-" + String(metadata.st_ino)
        }
        #else
        root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        #endif
        let test = ProcessInfo.processInfo.environment
        let isolated = test["XCTestConfigurationFilePath"] != nil || test["XCTestBundlePath"] != nil ||
            test["HERE_OR_THERE_TEST_ROOT"] != nil || NSClassFromString("XCTestCase") != nil ||
            CommandLine.arguments.contains("-LibraryUITest") || CommandLine.arguments.contains("-AnalyticsUITest")
        let directory = isolated ? FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString) : root
        var configured = bundle?.url(forResource:"GoogleService-Info",withExtension:"plist") != nil
        #if DEBUG
        if CommandLine.arguments.contains("-AnalyticsUITest") { configured = true }
        #endif
        #if HOT_STORE && !DEBUG && !targetEnvironment(simulator)
        let production = !isolated && !productionID.isEmpty && bundle?.bundleIdentifier == productionID
        #else
        let production = false
        #endif
        return Engine(root:directory, configured:configured, production:production,
                      version:info?["CFBundleShortVersionString"] as? String ?? "",
                      extraCodes:info?["HOTAnalyticsCampaigns"] as? String ?? "",
                      build:build, helper:helper, verify:{
            guard !helper, production, let result = try? await AppTransaction.shared,
                  case .verified(let transaction) = result,
                  transaction.bundleID == productionID, transaction.environment == .production
            else { return false }
            return true
        })
    }()

    typealias Sink = @MainActor @Sendable (Event, [String:String]) -> Void
    typealias Revoke = @MainActor @Sendable () -> Void
    @MainActor static func setSink(_ sink: @escaping Sink, revoke: @escaping Revoke) {
        live.setSink(sink,revoke:revoke)
    }
    @MainActor static func flush() { live.flush() }
    static var isConfigured: Bool { live.configured }
    static var isEnabled: Bool { live.isEnabled }
    @MainActor @discardableResult static func setEnabled(_ enabled: Bool) -> Bool { live.setEnabled(enabled) }
    static func track(_ event: Event, host: String? = nil) { live.track(event, host: host) }
    @discardableResult static func acceptCampaign(_ url: URL) -> Bool { live.acceptCampaign(url) }
    @discardableResult static func applyCode(_ code: String) -> Bool { live.applyCode(code) }

    struct Campaign: Codable, Equatable, Sendable {
        let code: String
        let source: String
        let medium: String

        static let codes: Set<String> = ["astra","launch","room","furniture","share","tutorial","community","appstore","v1_1"]
        static let sources: Set<String> = ["chatgpt","codex","claude","opencode","cursor","vscode","github","youtube",
            "instagram","reddit","threads","x","naver","google","blog","newsletter","website","appstore","direct"]
        static let media: Set<String> = ["plugin","mcp","social","organic","video","referral","email","qr","share",
            "community","link","bio","direct"]

        static func validCode(_ value: String) -> Bool {
            value.range(of: #"^[a-z][a-z0-9_-]{0,31}\z"#, options: .regularExpression) != nil
        }

        func allowed(_ codes: Set<String>) -> Bool {
            codes.contains(code) && Self.sources.contains(source) && Self.media.contains(medium)
        }

        static func route(_ url: URL) -> Bool {
            guard url.user == nil, url.password == nil, url.port == nil else { return false }
            switch (url.scheme?.lowercased(), url.host?.lowercased()) {
            #if DEBUG
            case ("hereorthere-debug","campaign"): return ["","/"].contains(url.path)
            #endif
            case ("hereorthere","campaign"): return ["","/"].contains(url.path)
            case ("https","hot.metadata.co.kr"): return ["/campaign","/campaign/"].contains(url.path)
            default: return false
            }
        }

        init?(_ url: URL, codes: Set<String>) {
            guard url.absoluteString.utf8.count <= 2048,
                  let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return nil }
            var fields = [String:String]()
            for item in items {
                let key = item.name == "utm_campaign" ? "code" : item.name
                guard ["code","utm_source","utm_medium"].contains(key) else { continue }
                guard fields[key] == nil, let value = item.value else { return nil }
                fields[key] = value.lowercased()
            }
            guard let code = fields["code"] else { return nil }
            self.code = code
            source = fields["utm_source"] ?? "direct"
            medium = fields["utm_medium"] ?? "direct"
            guard allowed(codes) else { return nil }
        }
    }

    // File contents are local only. Never generate a second analytics identity or session.
    private struct Consent: Codable {
        let schema: Int
        let enabledAt: TimeInterval
        var campaign: Campaign?
        var campaignTime: Int64 = 0
        var verifiedBuild: String?
        var pending: [Pending] = []

        func activeCampaign(at stamp: Int64) -> Campaign? {
            guard stamp >= campaignTime, stamp - campaignTime < 30 * 86400 else { return nil }
            return campaign
        }
    }

    private struct Pending: Codable, Sendable {
        let event: String
        let host: String
        let campaign: Campaign?
        let time: Int64
    }

    /// The app and both stdio entry points synchronise access to one private grant and bounded queue.
    /// Only the foreground app owns the SDK. Callbacks and revocation run on the main actor.
    final class Engine: Sendable {
        private let directory: URL
        private let codes: Set<String>
        private let version: String
        private let build: String
        private let helper: Bool
        private let production: Bool
        private let now: @Sendable () -> Int64
        private let verify: @Sendable () async -> Bool
        @MainActor private var verification: Task<Bool,Never>?
        @MainActor private var sink: Sink?
        @MainActor private var revoke: Revoke?
        let configured: Bool
        private static let hosts = ["codex","chatgpt","claude","opencode","cursor","vscode"]
        private static let limit = 100
        private static let ttl: Int64 = 7 * 86400

        init(root: URL, configured: Bool, production: Bool, version: String, extraCodes: String = "",
             build: String = "", helper: Bool = false,
             now: @escaping @Sendable () -> Int64 = { Int64(Date().timeIntervalSince1970) },
             verify: @escaping @Sendable () async -> Bool) {
            directory = root.appendingPathComponent("UsageAnalytics", isDirectory:true)
            self.configured = configured
            self.production = production
            self.version = version
            self.build = build
            self.helper = helper
            codes = Campaign.codes.union(extraCodes.split(separator:",").map {
                $0.trimmingCharacters(in:.whitespaces).lowercased()
            }.filter(Campaign.validCode))
            self.verify = verify
            self.now = now
        }

        private var file: URL { directory.appendingPathComponent("consent.json") }

        private func locked(create: Bool = false, _ body: () throws -> Void) -> Bool {
            do {
                if create {
                    try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true,
                                                            attributes:[.posixPermissions:0o700])
                }
                var info = stat()
                guard lstat(directory.path,&info) == 0, info.st_mode & S_IFMT == S_IFDIR,
                      info.st_uid == geteuid(), info.st_mode & 0o077 == 0 else { return false }
                let flags = O_RDWR | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK | O_CREAT
                let fd = open(directory.appendingPathComponent(".lock").path, flags, 0o600)
                guard fd >= 0 else { return false }
                defer { close(fd) }
                guard fstat(fd,&info) == 0, info.st_mode & S_IFMT == S_IFREG,
                      info.st_uid == geteuid(), info.st_mode & 0o077 == 0, info.st_nlink == 1,
                      flock(fd, LOCK_EX) == 0 else { return false }
                try body()
                return true
            } catch { return false }
        }

        private func read() -> Consent? {
            var info = stat()
            let fd = open(file.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
            guard fd >= 0 else { return nil }
            defer { close(fd) }
            guard fstat(fd,&info) == 0, info.st_mode & S_IFMT == S_IFREG,
                  info.st_uid == geteuid(), info.st_nlink == 1, (1...65536).contains(info.st_size) else { return nil }
            var data = Data(count:Int(info.st_size))
            let count = data.withUnsafeMutableBytes { Darwin.read(fd,$0.baseAddress,$0.count) }
            guard count == data.count, var grant = try? JSONDecoder().decode(Consent.self,from:data),
                  grant.schema == 2, grant.campaignTime >= 0, grant.enabledAt > 0 else { return nil }
            if grant.campaign?.allowed(codes) == false { grant.campaign = nil }
            grant.pending = Array(grant.pending.suffix(Self.limit))
            return grant
        }

        private func write(_ grant: Consent) throws {
            try JSONEncoder().encode(grant).write(to:file,options:.atomic)
        }

        var isEnabled: Bool { read() != nil }

        @MainActor func setSink(_ sink: @escaping Sink, revoke: @escaping Revoke) {
            guard !helper else { return }
            self.sink = sink
            self.revoke = revoke
            flush()
        }

        @MainActor @discardableResult func setEnabled(_ enabled: Bool) -> Bool {
            guard !helper, !enabled || configured else { return false }
            if !enabled {
                verification?.cancel()
                verification = nil
                revoke?()
                if !FileManager.default.fileExists(atPath:directory.path) { return true }
            }
            let success = locked(create:enabled) {
                if enabled {
                    guard read() == nil else { return }
                    var path = directory, attributes = URLResourceValues()
                    attributes.isExcludedFromBackup = true
                    try path.setResourceValues(attributes)
                    try write(Consent(schema:2,enabledAt:Date().timeIntervalSince1970))
                } else if unlink(file.path) != 0 && errno != ENOENT {
                    throw CocoaError(.fileWriteUnknown)
                }
            }
            if success && enabled { flush() }
            return success && isEnabled == enabled
        }

        /// Recognise a supported deep link regardless of consent. Ignore all unapproved fields and codes.
        @discardableResult func acceptCampaign(_ url: URL) -> Bool {
            guard Campaign.route(url) else { return false }
            if isEnabled, let campaign = Campaign(url,codes:codes) { _ = saveCampaign(campaign) }
            return true
        }

        @discardableResult func applyCode(_ code: String) -> Bool {
            let value = code.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
            guard Campaign.validCode(value), codes.contains(value),
                  let url = URL(string:"hereorthere://campaign?code="+value),
                  let campaign = Campaign(url,codes:codes) else { return false }
            return saveCampaign(campaign)
        }

        private func saveCampaign(_ campaign: Campaign) -> Bool {
            guard configured, !helper, let grant = read() else { return false }
            let changed = locked {
                guard var current = read(), current.enabledAt == grant.enabledAt else { throw CocoaError(.userCancelled) }
                current.campaign = campaign
                current.campaignTime = now()
                try write(current)
            }
            if changed { schedule(.campaignOpen,grant:grant,campaign:campaign) }
            return changed
        }

        private func category(_ raw: String?) -> String? {
            let name = (raw ?? "").prefix(100).lowercased()
            if ["mac","here-or-there-studio","here-or-there-probe"].contains(name) || name.contains("test") { return nil }
            for host in Self.hosts where name.contains(host) {
                return host
            }
            return name.contains("visual studio code") || name == "vs code" ? "vscode" : "other"
        }

        func track(_ event: Event, host: String? = nil) {
            guard configured, production, event != .campaignOpen, let grant = read() else { return }
            if helper {
                guard event.isMCP, !build.isEmpty, let host = category(host) else { return }
                _ = locked {
                    guard var current = read(), current.enabledAt == grant.enabledAt,
                          current.verifiedBuild == build else { return }
                    let stamp = now()
                    current.pending = current.pending.filter { valid($0,at:stamp) }
                    current.pending.append(Pending(event:event.rawValue,host:host,
                                                   campaign:current.activeCampaign(at:stamp),time:stamp))
                    if current.pending.count > Self.limit { current.pending.removeFirst() }
                    try write(current)
                }
            } else if !event.isMCP {
                schedule(event,grant:grant,campaign:grant.activeCampaign(at:now()))
            }
        }

        private func valid(_ item: Pending, at stamp: Int64) -> Bool {
            item.time > 0 && item.time <= stamp && stamp - item.time < Self.ttl &&
                Event(rawValue:item.event)?.isMCP == true &&
                (Self.hosts.contains(item.host) || item.host == "other") &&
                (item.campaign?.allowed(codes) ?? true)
        }

        @MainActor func flush() {
            guard !helper, configured, production, sink != nil, let grant = read(),
                  !grant.pending.isEmpty || grant.verifiedBuild != build else { return }
            schedule(nil,grant:grant,campaign:nil)
        }

        private func parameters(host: String, campaign: Campaign?, queued: Bool) -> [String:String] {
            #if os(macOS)
            let platform = "macos"
            #else
            let platform = "ios"
            #endif
            var result = ["hot_client":host, "hot_surface":queued ? "mcp":"app", "hot_platform":platform,
                          "hot_version":version, "hot_delivery":queued ? "queued":"live"]
            if let campaign, campaign.allowed(codes) {
                result["hot_campaign"] = campaign.code
                result["hot_source"] = campaign.source
                result["hot_medium"] = campaign.medium
            }
            return result
        }

        /// Verify only in the GUI process. A generation check after the await prevents replay after opt-out.
        private func schedule(_ event: Event?, grant: Consent, campaign: Campaign?) {
            guard production, !helper else { return }
            let generation = grant.enabledAt
            Task { @MainActor in
                guard sink != nil, read()?.enabledAt == generation else { return }
                if verification == nil { verification = Task { await verify() } }
                guard let verification, await verification.value, !verification.isCancelled, let sink else { return }
                var batch = [Pending]()
                let ready = locked {
                    guard var current = read(), current.enabledAt == generation else { throw CocoaError(.userCancelled) }
                    let stamp = now()
                    if current.verifiedBuild == build {
                        batch = current.pending.filter { valid($0,at:stamp) }
                    }
                    let expired = current.campaign != nil && current.activeCampaign(at:stamp) == nil
                    if !current.pending.isEmpty || current.verifiedBuild != build || expired {
                        current.verifiedBuild = build
                        current.pending = []
                        if expired { current.campaign = nil; current.campaignTime = 0 }
                        try write(current)
                    }
                }
                // Drain atomically before handing events to the SDK so another GUI cannot replay the batch.
                guard ready else { return }
                if let event { sink(event,parameters(host:"native",campaign:campaign,queued:false)) }
                for item in batch {
                    guard let name = Event(rawValue:item.event) else { continue }
                    sink(name,parameters(host:item.host,campaign:item.campaign,queued:true))
                }
            }
        }
    }
}
