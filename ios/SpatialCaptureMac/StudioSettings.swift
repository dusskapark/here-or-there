import SwiftUI

enum StudioSettingsPage: Hashable {
    case plugins, setup(PluginHost), diagnostics, about, data, privacy, licenses

    var path: [Self] {
        switch self {
        case .data, .privacy, .licenses: [.about, self]
        case .setup: [.plugins, self]
        default: [self]
        }
    }
}

/// The editor and Settings share one AIControl and preserve the selected client.
struct StudioSettings: View {
    @Bindable var studio: Studio
    @AppStorage("studio.ai.language") private var language = L10n.language
    @State private var confirmStop = false
    private var ai: AIControl { studio.ai }
    private let text = AIText.pick

    var body: some View {
        NavigationStack(path: $studio.settingsPath) {
            preferences
                .navigationTitle(L10n.text("설정"))
                .navigationDestination(for: StudioSettingsPage.self) { page in
                    switch page {
                    case .plugins:
                        PluginSettings(studio: studio).id(language).navigationTitle(L10n.text("플러그인 관리"))
                    case .setup(let client):
                        PluginSetupGuide(studio:studio,target:client)
                            .navigationTitle(text("설치 방법","Setup Guide") + " · " + client.title)
                    case .diagnostics:
                        MCPDiagnostics(studio: studio).id(language).navigationTitle(L10n.text("연결 상태 및 테스트"))
                    case .about:
                        AppInformation().navigationTitle(L10n.text("앱 정보 및 지원"))
                    case .data:
                        PrivacySupportView().navigationTitle(L10n.text("자료 보관 및 삭제"))
                    case .privacy:
                        PrivacyPolicyDocument().navigationTitle(L10n.text("개인정보 처리방침"))
                    case .licenses:
                        OpenSourceSettings().navigationTitle(L10n.text("오픈 소스 라이선스"))
                    }
                }
        }
        .frame(width: 604, height: pageHeight)
        .background(SettingsTitlebar())
        .onAppear { ai.poll() }
        .onDisappear { studio.settingsPath = [] }
        .alert(text("작업을 완료하지 못했습니다", "Could not complete the action"),
               isPresented: Binding(get: { ai.issue != nil }, set: { if !$0 { ai.issue = nil } })) {
            Button(text("확인", "OK"), role: .cancel) {}
        } message: { Text(ai.issue ?? "") }
        .alert(text("MCP 서버를 끌까요?", "Stop the MCP server?"), isPresented: $confirmStop) {
            Button(text("서버 끄기", "Stop server"), role: .destructive) { Task { await ai.power(false) } }
            Button(text("취소", "Cancel"), role: .cancel) {}
        } message: {
            Text(text("연결된 AI 앱의 작업과 로컬 미리보기가 중단됩니다. 공간과 복원 결과는 유지됩니다.",
                      "This closes connected AI sessions and local previews. Spaces and scan results stay on this Mac."))
        }
    }

    private var pageHeight: CGFloat {
        switch studio.settingsPath.last {
        case .about: 332
        case .diagnostics: 272
        case .plugins, .setup, .data, .privacy: 486
        case .licenses: 368
        case nil: 574
        }
    }

    private var preferences: some View {
        @Bindable var controls = ai
        return Form {
            Section {
                Picker(selection: $controls.preferredHost) {
                    ForEach(PluginHost.allCases, id: \.self) { host in Text(host.title).tag(host) }
                } label: {
                    Label(L10n.text("기본 AI 앱"), systemImage: "bubble.left.and.text.bubble.right")
                }
                .onChange(of: ai.preferredHost) { _, host in studio.inspectedHost = host }
                Picker(selection: $language) {
                    Text("한국어").tag("ko")
                    Text("English").tag("en")
                } label: {
                    Label(L10n.text("요청문 언어"), systemImage: "globe")
                }
                NavigationLink(value: StudioSettingsPage.plugins) {
                    Label(L10n.text("플러그인 관리"), systemImage: "puzzlepiece.extension")
                }
            } header: {
                Text(L10n.text("AI 연결"))
            }
            Section {
                Toggle(isOn: Binding(get: { ai.access }, set: setAccess)) {
                    Label {
                        HStack(spacing: 8) {
                            Text(L10n.text("MCP 서버"))
                            Text(ai.serverLabel).foregroundStyle(.secondary)
                        }
                    } icon: { Image(systemName: "server.rack") }
                }
                .toggleStyle(.switch)
                .disabled(ai.switching || ai.service.busy)
                .accessibilityIdentifier("settings.mcp.power")
                if ai.access && !ai.service.running && !ai.service.busy {
                    Button(text("재시도", "Retry")) { Task { await ai.power(true) } }.disabled(ai.switching)
                }
                if let problem = ai.service.problem {
                    Text(problem).foregroundStyle(.orange).textSelection(.enabled)
                }
                Picker(selection: $controls.launchMode) {
                    ForEach(ServerLaunch.allCases, id: \.self) { mode in Text(mode.title).tag(mode) }
                } label: {
                    Label(L10n.text("앱을 열 때"), systemImage: "power")
                }
                Toggle(isOn: $controls.stopAtQuit) {
                    Label(L10n.text("여기저기 종료 시 모든 MCP 연결 끄기"), systemImage: "power.circle")
                }.toggleStyle(.switch)
                NavigationLink(value: StudioSettingsPage.diagnostics) {
                    Label(L10n.text("연결 상태 및 테스트"), systemImage: "waveform.path.ecg")
                }
            } footer: {
                Text(L10n.text("MCP는 이 Mac의 공간을 AI 앱과 연결합니다. 직접 편집할 때는 꺼 두셔도 됩니다."))
            }
            Section {
                ForEach(PluginHost.allCases,id: \.self) { host in
                    Toggle(host == .codex ? "Codex · OpenAI" : "Claude Code · Anthropic",
                           isOn: Binding(get: { ai.photoClients.contains(host) },
                                         set: { ai.sharePhotos($0,with:host) }))
                        .toggleStyle(.switch)
                        .accessibilityIdentifier("settings.photos." + host.projectHost)
                }
            } header: {
                Text(text("프로젝트 사진 공유","Project photo sharing"))
            } footer: {
                Text(text("요청문으로 공유한 프로젝트만 해당합니다. 선택한 AI가 가구 보완을 위해 실내와 사람이 보일 수 있는 축소 사진과 치수를 받아 서버에서 처리할 수 있습니다. 원본은 Mac에 남습니다. 끄면 사진 조회가 중단됩니다.",
                          "Only projects shared by prompt. The selected AI may process measurements and reduced images of interiors and people on its servers to refine furniture. Originals stay on your Mac. Turn off to stop photo access."))
            }
            UsageAnalyticsSection()
            Section {
                NavigationLink(value: StudioSettingsPage.about) {
                    Label(L10n.text("앱 정보 및 지원"), systemImage: "info.circle")
                }
            }
        }
        .formStyle(.grouped)
        .labelStyle(SettingsRowLabelStyle())
    }

    private func setAccess(_ enabled: Bool) {
        ai.poll()
        if !enabled && !ai.hosts.isEmpty { confirmStop = true }
        else { Task { await ai.power(enabled) } }
    }
}

private struct SettingsRowLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) {
            configuration.icon.frame(width: 20)
            configuration.title
        }
    }
}

private struct AppInformation: View {
    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    Image(nsImage: NSApplication.shared.applicationIconImage)
                        .resizable().frame(width: 60, height: 60).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(SpatialStudioApp.appName).font(.headline)
                        if let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
                           let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String {
                            Text(L10n.text("버전 {0} ({1})", version, build)).foregroundStyle(.secondary).textSelection(.enabled)
                        }
                    }
                }
                NavigationLink(value: StudioSettingsPage.data) {
                    Label(L10n.text("자료 보관 및 삭제"), systemImage: "internaldrive")
                }
                if let support = PrivacySupportView.support {
                    Link(destination: support) {
                        Label(L10n.text("고객 지원"), systemImage: "arrow.up.right.square")
                    }.accessibilityIdentifier("privacy.support")
                }
            }
            Section(L10n.text("법적 고지")) {
                NavigationLink(value: StudioSettingsPage.privacy) {
                    Label(L10n.text("개인정보 처리방침"), systemImage: "hand.raised")
                }
                .accessibilityIdentifier("privacy.offline")
                NavigationLink(value: StudioSettingsPage.licenses) {
                    Label(L10n.text("오픈 소스 라이선스"), systemImage: "curlybraces")
                }
            }
        }
        .formStyle(.grouped)
        .labelStyle(SettingsRowLabelStyle())
    }
}

private struct MCPDiagnostics: View {
    let studio: Studio
    private var ai: AIControl { studio.ai }
    private let text = AIText.pick
    @State private var copied = false

    var body: some View {
        Form {
            Section {
                LabeledContent(text("MCP 서버", "MCP server"), value: ai.serverLabel)
                LabeledContent(text("연결된 앱", "Connected apps"),
                               value: ai.hosts.isEmpty ? text("없음", "None") : ai.hosts.joined(separator: ", "))
            } footer: {
                Text(ai.stopAtQuit
                     ? text("앱을 종료하면 AI 연결과 미리보기가 닫힙니다. 공간과 복원 결과는 유지됩니다.",
                            "Quitting closes AI connections and local previews. Spaces and scan results stay on this Mac.")
                     : text("서버가 켜져 있으면 앱을 종료한 뒤에도 외부 AI 앱이 연결을 유지할 수 있습니다.",
                            "If the server is on, AI apps can stay connected after you quit Here or There."))
            }
            Section {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(text("서버 동작 확인", "Test the server"))
                        Text(ai.lastTest == nil
                            ? text("개인 파일을 사용하지 않고 예제 거실을 저장합니다.", "Save a sample room without accessing your files.")
                            : text("예제 거실을 확인했습니다.", "Sample room verified."))
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if let id = ai.lastTest {
                        Button(text("편집기에서 열기", "Open in editor")) {
                            let model = LocalModelJob.root.appendingPathComponent(id.uuidString).appendingPathComponent("model.glb")
                            Task { await studio.open(model) }
                        }.disabled(studio.busy)
                    }
                    Button(text("테스트", "Test")) {
                        Task {
                            do { ai.lastTest = try await ai.service.sample() }
                            catch { ai.issue = error.localizedDescription }
                        }
                    }
                }.disabled(!ai.service.running || ai.service.busy || ai.switching)
                HStack {
                    Button(text("플러그인 관리…", "Plugin Management…")) { studio.settingsPath = [.plugins] }
                    Spacer()
                    if copied { Text(text("복사됨", "Copied")).foregroundStyle(.secondary) }
                    advanced
                }
            }
        }
        .formStyle(.grouped)
    }

    private var advanced: some View {
        Menu(text("고급", "Advanced")) {
            #if HOT_STORE
            Button(text("MCP 실행 명령 복사", "Copy MCP command")) {
                if let url = Bundle.main.executableURL {
                    let path = url.path.replacingOccurrences(of: "'", with: "'\\''")
                    copy("'\(path)' --mcp-stdio")
                }
            }
            #else
            Button(text("MCP 경로 복사", "Copy MCP path")) {
                copy(Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/HereOrThereMCP").path)
            }
            #endif
            Button(text("앱 내부 연결 다시 시작", "Restart editor connection")) {
                Task { ai.service.stop(); await ai.power(true) }
            }.disabled(!ai.access || ai.service.busy || ai.switching)
        }.fixedSize()
    }

    private func copy(_ string: String) {
        NSPasteboard.general.clearContents()
        copied = NSPasteboard.general.setString(string, forType: .string)
        if !copied { ai.issue = text("복사하지 못했습니다.", "Could not copy.") }
    }
}

/// Settings normally places toolbar controls in a centered row for preference
/// tabs. This window uses push navigation, so keep Back beside the title.
private struct SettingsTitlebar: NSViewRepresentable {
    final class Anchor: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            window?.toolbarStyle = .unifiedCompact
        }
    }
    func makeNSView(context: Context) -> Anchor { Anchor() }
    func updateNSView(_ view: Anchor, context: Context) {
        if view.window?.toolbarStyle != .unifiedCompact { view.window?.toolbarStyle = .unifiedCompact }
    }
}
