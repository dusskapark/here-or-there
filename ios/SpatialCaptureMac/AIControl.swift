import SwiftUI

enum ServerLaunch: String, CaseIterable {
    case remember, start, stop
    var title: String {
        switch self {
        case .remember: AIText.pick("지난 설정 유지","Keep last setting")
        case .start: AIText.pick("항상 켜기","Always start")
        case .stop: AIText.pick("항상 끄기","Always stop")
        }
    }
    func desired(previous: Bool) -> Bool {
        switch self { case .remember: previous; case .start: true; case .stop: false }
    }
}

extension PluginHost {
    var title: String { self == .codex ? "ChatGPT · Codex" : "Claude Code" }
    var projectHost: String { self == .codex ? "Codex" : "Claude" }
    var symbol: String { self == .codex ? "bubble.left.and.text.bubble.right" : "terminal" }
    var client: String { self == .codex ? "Codex" : "Claude Code" }
    func recognizes(_ name: String) -> Bool {
        self == .codex ? ["Codex","ChatGPT"].contains(name) : ["Claude","Claude Code"].contains(name)
    }
}

extension PluginStatus {
    var summary: String {
        switch state {
        case .ready: AIText.pick("플러그인 준비됨","Plugin ready")
        case .missingCLI: AIText.pick("설치 필요","Setup needed")
        case .missingPlugin: AIText.pick("플러그인 없음","No plugin")
        case .disabled: AIText.pick("비활성화됨","Disabled")
        case .needsUpdate: AIText.pick("업데이트 필요","Update available")
        case .misconfigured: AIText.pick("설정 확인 필요","Check settings")
        case .unknown: AIText.pick("확인 불가","Not verified")
        }
    }
    var action: String {
        switch state {
        case .missingCLI: AIText.pick("설치 안내 열기","View setup guide")
        case .needsUpdate: AIText.pick("플러그인 업데이트","Update plugin")
        case .disabled: AIText.pick("플러그인 켜기","Enable plugin")
        case .misconfigured: AIText.pick("연결 복구","Repair connection")
        default: AIText.pick("플러그인 설치","Install plugin")
        }
    }
}

/// One owner per editor. Closing the sheet doesn't terminate a working server.
/// A ready installation and an actual client handshake are separate states.
@MainActor @Observable final class AIControl {
    let service = StudioMCP()
    private(set) var hosts: [String] = []
    private(set) var access = MCPAccess.enabled
    private(set) var status: [PluginHost:PluginStatus] = [:]
    private(set) var checking: Set<PluginHost> = []
    private(set) var installing: PluginHost?
    private(set) var switching = false
    private var launched = false
    private let preferences: UserDefaults
    var issue: String?
    private(set) var photoClients = Set(PluginHost.allCases.filter { MCPAccess.sharesPhotos($0.projectHost) })
    func sharePhotos(_ allow: Bool, with host: PluginHost) {
        do {
            try MCPAccess.setPhotos(allow,host:host.projectHost)
            photoClients = Set(PluginHost.allCases.filter { MCPAccess.sharesPhotos($0.projectHost) })
        } catch {
            issue = AIText.pick("사진 공유 설정을 저장할 수 없습니다.", "Could not save the photo sharing setting.")
        }
    }
    var lastTest: UUID?
    var launchMode: ServerLaunch {
        didSet { preferences.set(launchMode.rawValue, forKey:"studio.ai.launch") }
    }
    var preferredHost: PluginHost {
        didSet { preferences.set(preferredHost.rawValue, forKey:"studio.ai.host") }
    }
    var stopAtQuit: Bool {
        didSet { preferences.set(stopAtQuit, forKey:"studio.ai.stopAtQuit") }
    }
    init(preferences: UserDefaults = .standard) {
        self.preferences = preferences
        launchMode = ServerLaunch(rawValue:preferences.string(forKey:"studio.ai.launch") ?? "") ?? .remember
        preferredHost = PluginHost(rawValue:preferences.string(forKey:"studio.ai.host") ?? "") ?? .codex
        stopAtQuit = preferences.bool(forKey:"studio.ai.stopAtQuit")
    }
    func launch() async {
        guard !launched else { return }
        launched = true
        let desired = launchMode.desired(previous:MCPAccess.enabled)
        if desired || MCPAccess.enabled { await power(desired) }
        poll()
    }
    func shutdown() {
        service.stop()
        if stopAtQuit { try? MCPAccess.setEnabled(false) }
    }
    func poll() {
        let current = MCPAccess.enabled
        if access != current {access = current}
        if !access && service.running { service.stop() }
        let sessions = access ? MCPAccess.externalHosts : []
        if sessions != hosts {
            hosts = sessions
            #if HOT_STORE
            for host in PluginHost.allCases {
                status[host] = PluginStatus(state:live(host) ? .ready : .unknown, detail:"")
            }
            #endif
        }
    }
    func power(_ enabled: Bool) async {
        guard !switching else { return }
        switching = true
        defer { switching = false; poll() }
        issue = nil
        lastTest = nil
        do {
            try MCPAccess.setEnabled(enabled)
            access = enabled
            if enabled { await service.start() } else { service.stop() }
        } catch {
            issue = AIText.pick("서버 설정을 저장할 수 없습니다. 이 Mac의 응용 프로그램 지원 폴더 권한을 확인하세요.",
                                "Cannot save the server setting. Check the Application Support folder permissions.")
        }
    }
    func check(_ host: PluginHost) async {
        guard !checking.contains(host), installing != host else {return}
        checking.insert(host)
        status[host] = await PluginConnection.check(host)
        checking.remove(host)
        poll()
    }
    func checkAll() async {
        async let first: Void = check(.codex)
        async let second: Void = check(.claude)
        _ = await (first,second)
    }
    func install(_ host: PluginHost) async {
        guard installing == nil, !checking.contains(host), status[host]?.canInstall == true else {return}
        installing = host
        defer {installing = nil}
        do {
            status[host] = try await PluginConnection.install(host)
        } catch {
            issue = error.localizedDescription
            status[host] = await PluginConnection.check(host)
        }
        poll()
    }
    func live(_ host:PluginHost) -> Bool { hosts.contains(where:host.recognizes) }
    func label(_ host: PluginHost) -> String {
        if installing == host {return AIText.pick("설치 중…","Installing…")}
        // A client may remain connected while its plugin is rechecked or updated.
        if live(host) {
            if status[host]?.state == .needsUpdate { return AIText.pick("연결됨 · 업데이트 필요","Connected · update") }
            return AIText.pick("MCP 연결됨","MCP connected")
        }
        #if HOT_STORE
        return AIText.pick("연결 대기 중","Waiting for connection")
        #else
        return status[host]?.summary ?? AIText.pick("확인 중…","Checking…")
        #endif
    }
    var serverLabel: String {
        if switching {return AIText.pick("변경 중…","Switching…")}
        if !access {return AIText.pick("꺼짐","Off")}
        if service.running {return AIText.pick("실행 중","Running")}
        return service.busy ? AIText.pick("시작 중…","Starting…") : AIText.pick("확인 필요","Check server")
    }
}

struct MCPIndicator: View {
    @Environment(\.openSettings) private var openSettings
    let studio: Studio
    @AppStorage("studio.ai.language") private var language = L10n.language
    private var ai:AIControl { studio.ai }
    private var label: String {
        if !ai.hosts.isEmpty {
            let clients = Set(ai.hosts)
            if clients.count == 1, let client = clients.first, client != "MCP" {
                return client + AIText.pick(" 연결됨"," connected")
            }
            return AIText.pick("연결 \(ai.hosts.count)개","\(ai.hosts.count) connected")
        }
        if ai.access && ai.service.running { return AIText.pick("연결 대기","Waiting") }
        return ai.serverLabel
    }
    var body:some View {
        Button { studio.settingsPath = []; openSettings() } label:{
            HStack(spacing:6) {
                Circle().fill(!ai.access ? Color.secondary : !ai.hosts.isEmpty ? .green : ai.service.running ? .cyan : .orange)
                    .frame(width:7,height:7)
                Text("MCP").fontWeight(.semibold)
                Text(label).foregroundStyle(.secondary)
            }.font(.callout).lineLimit(1).fixedSize().padding(.horizontal,2)
        }
        .accessibilityLabel(Text("MCP, " + label))
        .help(AIText.pick("MCP 연결 및 실행 설정","MCP connections and startup settings"))
        .disabled(studio.busy || studio.sheet != nil).layoutPriority(2).id(language)
    }
}
