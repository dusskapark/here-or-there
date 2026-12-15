import SwiftUI

struct PluginSettings: View {
    let studio: Studio
    private var ai: AIControl { studio.ai }
    private let text = AIText.pick
    private var target: PluginHost { studio.inspectedHost ?? ai.preferredHost }
    @State private var expanded = false
    @State private var copied = false
    @State private var installing: PluginHost?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Picker(text("AI 앱", "AI client"), selection: Binding(
                get: { target }, set: { studio.inspectedHost = $0 }
            )) {
                ForEach(PluginHost.allCases, id: \.self) { host in
                    Label(host.title, systemImage: host.symbol).tag(host)
                }
            }.pickerStyle(.segmented).labelsHidden()
            .fixedSize().frame(maxWidth: .infinity, alignment: .center)
            .accessibilityIdentifier("settings.plugin.client")
            connection(target)
            Spacer(minLength: 0)
        }
        .padding(20)
        .onChange(of: target) { copied = false }
        .sheet(isPresented: $expanded) { manual(target) }
        .task(id: target) { ai.poll(); await ai.check(target) }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await ai.check(target) }
        }
        #if !HOT_STORE
        .alert(ai.status[target]?.action ?? target.title, isPresented: Binding(
            get: { installing != nil }, set: { if !$0 { installing = nil } }
        ), presenting: installing) { host in
            Button(text("계속","Continue")) { Task { await ai.install(host) } }
            Button(text("취소","Cancel"), role: .cancel) {}
        } message: { host in
            Text(text("\(host.title)의 사용자 설정에 이 Mac의 여기저기 플러그인을 등록합니다. 새 로컬 대화에서 선택한 파일을 처리할 수 있습니다. 지금 파일을 보내지는 않습니다.",
                      "Register the bundled Here or There plugin in your \(host.title) settings. A new local session can process files you choose. Setup does not send any files."))
        }
        #endif
    }

    private var serverSettings: some View {
        Button(text("서버 설정", "Server settings")) { studio.settingsPath = [] }
    }

    private func open(_ url: URL) {
        guard NSWorkspace.shared.open(url) else {
            ai.issue = text("열 수 없습니다. 설치 안내를 확인하세요.", "Unable to open. Check the setup guide.")
            return
        }
    }

    private func sampleButton(_ host: PluginHost) -> some View {
        Button(host == .codex ? text("예제 대화 열기","Open sample draft")
                              : copied ? text("복사됨","Copied") : text("예제 명령 복사","Copy sample command"),
               systemImage: host == .codex ? "arrow.up.forward" : copied ? "checkmark" : "doc.on.doc") {
            if host == .codex, let url = AIRequest.sample.draftURL { open(url) }
            else {
                NSPasteboard.general.clearContents()
                let command = host == .codex ? AIRequest.sample.codex : AIRequest.sample.claude
                copied = NSPasteboard.general.setString(command, forType: .string)
                if !copied { ai.issue = text("복사하지 못했습니다.", "Could not copy.") }
            }
        }.studioButton(prominent: true)
    }

    func connection(_ target:PluginHost) -> some View {
        #if HOT_STORE
        let live = ai.live(target)
        return VStack(alignment:.leading,spacing:16) {
            Text(text("AI 앱이 여기저기를 실행해 사용자가 선택한 파일을 처리합니다. 일반 편집에는 연결이 필요 없습니다.",
                      "Your AI client launches Here or There to process files you choose. You can edit without connecting."))
                .foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            step(1,text("로컬 MCP 서버","Local MCP server"),ai.serverLabel,completed:ai.service.running) {
                serverSettings
            }
            step(2,text("AI 앱에서 플러그인 등록","Set up the plugin in the AI client"),
                 text("여기저기는 다른 앱의 설정을 읽거나 변경하지 않습니다.",
                      "Here or There does not inspect or change other apps’ settings."),completed:live) {
                Button(text("설치 방법","Setup guide")) {expanded = true}.studioButton()
            }
            step(3,text("새 로컬 대화에서 확인","Check in a new local conversation"),
                 live ? ai.label(target) : text("플러그인으로 가상 거실을 요청하면 이곳에 연결 상태가 표시됩니다.",
                     "Ask the plugin for a sample room to verify the connection here."),completed:live) {
                if ai.access {
                    sampleButton(target)
                }
            }
        }
        #else
        let status = ai.status[target]
        let ready = status?.isReady == true
        let hasCLI = status != nil && status?.state != .missingCLI
        let live = ai.live(target)
        let localReady = ai.access && ai.service.running
        let busy = ai.checking.contains(target) || ai.installing != nil || ai.switching
        return VStack(alignment:.leading,spacing:12) {
            Text(target == .codex
                 ? text("ChatGPT Mac 앱의 Codex 로컬 대화에서 여기저기를 사용할 수 있습니다.",
                        "Use Here or There in a local Codex chat in the ChatGPT Mac app.")
                 : text("이 Mac의 Claude Code에서 플러그인을 사용합니다. 웹 채팅에서는 이 Mac에 접근할 수 없습니다.",
                        "Use the plugin in Claude Code on this Mac. A web chat cannot access this computer."))
                .fixedSize(horizontal:false,vertical:true).foregroundStyle(.secondary)
            ScrollView {
                VStack(alignment:.leading,spacing:0) {
                    step(1, target == .codex ? text("Codex 준비","Set up Codex") : text("Claude Code 설치","Install Claude Code"),
                         hasCLI ? text("\(target.client) 명령을 이 Mac에서 찾았습니다.","\(target.client) is available on this Mac.")
                            : status == nil ? text("이 Mac에서 확인 중…","Checking this Mac…")
                            : text("공식 안내에 따라 설치하고 로그인한 뒤 다시 확인하세요.",
                                   "Install and sign in using the official guide, then check again."),
                         completed:hasCLI) {
                        if status != nil && !hasCLI {
                            Button(text("설치 안내","Setup guide"),systemImage:"arrow.up.right") {open(target.installURL)}
                                .studioButton(prominent:true)
                        }
                    }
                    Divider().padding(.leading,40)
                    step(2,text("여기저기 플러그인","Here or There plugin"),
                         !hasCLI ? text("\(target.client) 설치 후 여기에서 연결할 수 있습니다.",
                                        "Once \(target.client) is installed, connect the plugin here.")
                         : ready ? text("이 Mac의 플러그인이 활성화되어 있습니다.","Enabled for your account on this Mac.")
                         : status?.detail ?? "", completed:ready) {
                        if let status, status.canInstall {
                            Button(status.action) {installing = target}
                                .studioButton(prominent:true).disabled(busy)
                        }
                    }
                    Divider().padding(.leading,40)
                    step(3,text("로컬 MCP 서버","Local MCP server"),
                         localReady ? text("촬영본을 이 Mac에서 처리할 준비가 됐습니다.","Ready to process files locally on this Mac.")
                             : ai.service.problem ?? text("새 대화에서 연결하려면 서버를 켜세요.","Start the server before opening a new chat."),
                         completed:localReady) {
                        serverSettings
                    }
                    Divider().padding(.leading,40)
                    step(4,text("새 대화에서 연결 확인","Verify in a new chat"),
                         live ? text("\(target.client)에서 서버에 연결했습니다.","A \(target.client) client is connected.")
                         : target == .codex
                            ? text("새 로컬 대화에서 예제 요청을 보내세요. 연결되면 여기에 표시됩니다.",
                                   "Send the sample prompt in a new local chat. A live connection will appear here.")
                            : text("Claude Code를 다시 열고 복사한 예제 명령을 실행하세요. /mcp에서도 확인할 수 있습니다.",
                                   "Reopen Claude Code and run the sample command. Check /mcp for the connection."),
                         completed:live) {EmptyView()}
                }
            }
            .frame(maxWidth:.infinity)
            HStack(spacing:12) {
                Button(text("다시 확인","Check again"),systemImage:"arrow.clockwise") {
                    Task {await ai.check(target)}
                }.studioButton().disabled(busy)
                Button(text("수동 설치 방법","Manual setup")) { expanded = true }.buttonStyle(.link)
                if busy {ProgressView().controlSize(.small)}
                Spacer(minLength:0)
                if ready && localReady {
                    sampleButton(target)
                }
            }.controlSize(.large)
        }
        #endif
    }

    private func step<Accessory:View>(_ number:Int,_ title:String,_ detail:String,
                                      completed:Bool,@ViewBuilder accessory:()->Accessory) -> some View {
        HStack(alignment:.center,spacing:13) {
            Group {
                if completed {Image(systemName:"checkmark.circle.fill").foregroundStyle(.mint)}
                else { Image(systemName:"\(number).circle").foregroundStyle(.secondary) }
            }.font(.system(size:21,weight:.medium)).frame(width:26)
                .accessibilityLabel(completed ? text("완료","Complete") : "\(number)")
            VStack(alignment:.leading,spacing:5) {
                Text(title).font(.system(size:14,weight:.semibold))
                Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            }
            Spacer(minLength:0)
            accessory().fixedSize()
        }
        .padding(.horizontal,3).frame(maxWidth:.infinity,minHeight:70,alignment:.leading).padding(.vertical,2)
    }

    private func manual(_ target: PluginHost) -> some View {
        let folder = PluginConnection.installedFolder(home:PluginConnection.home)
        let commands = PluginCommands(folder)
        return VStack(alignment:.leading,spacing:16) {
            HStack {
                Text(text("수동 설치","Manual setup") + " · " + target.title).font(.title2.bold())
                Spacer()
                Button(text("닫기","Close"),systemImage:"xmark") {expanded = false}
                    .labelStyle(.iconOnly).photoControl().keyboardShortcut(.cancelAction)
            }
            ScrollView {
                VStack(alignment:.leading,spacing:15) {
                    AIInstruction("1",text("\(target.client) 설치","Install \(target.client)"),
                         text("이 Mac에서 공식 설치 안내를 따라 로그인까지 마치세요.",
                              "Follow the official setup guide and sign in on this Mac."))
                    Link(destination:target.installURL) {
                        Label(text("공식 설치 안내","Official installation guide"),systemImage:"arrow.up.right")
                    }.padding(.leading,40)
                    Divider()
                    if let commands {
                        AIInstruction("2",text("플러그인 등록","Register the plugin"),
                             target == .claude
                                ? text("Claude Code에 다음 두 명령을 차례로 입력하세요.","Run these two commands in Claude Code in order.")
                                : text("터미널에 아래 명령을 붙여 넣고 실행하세요.","Paste this command into Terminal and run it."))
                        if target == .claude {
                            AICommand(value:commands.claudeMarketplace)
                            AICommand(value:commands.claudeInstall)
                        } else { AICommand(value:commands.codex) }
                        Divider()
                        AIInstruction("3",text("새 대화 시작","Start a new session"),
                             target == .codex ? text("Codex의 새 로컬 대화에서 Here or There를 선택하고 예제 거실을 요청하세요.",
                                                   "Select Here or There in a new local Codex chat and ask for a sample room.")
                                              : text("Claude Code를 다시 시작하고 /here-or-there:build 명령을 실행하세요.",
                                                     "Restart Claude Code and run /here-or-there:build."))
                        if let folder {
                            Button(text("플러그인 폴더 열기","Show plugin folder"),systemImage:"folder") {open(folder)}.studioButton()
                        }
                    } else {
                        Text(text("여기저기 앱을 응용 프로그램 폴더에 설치하고 이 화면을 다시 여세요.",
                                  "Install Here or There in Applications and reopen this screen."))
                    }
                }.frame(maxWidth:.infinity,alignment:.leading)
            }
            HStack {
                Spacer()
                Button(text("확인하고 돌아가기","Check and return")) {expanded = false;Task {await ai.check(target)}}
                    .controlSize(.large).studioButton(prominent:true)
            }
        }.padding(24).frame(width:584,height:480)
    }

}

private struct AICommand:View {
    let value:String
    @State private var copied = false
    var body:some View {
        HStack {
            Text(value).font(.system(.callout,design:.monospaced)).textSelection(.enabled)
                .fixedSize(horizontal:false,vertical:true)
            Spacer(minLength:8)
            Button(AIText.pick("복사","Copy"),systemImage:copied ? "checkmark" : "doc.on.doc") {
                NSPasteboard.general.clearContents()
                copied = NSPasteboard.general.setString(value,forType:.string)
            }.studioButton().labelStyle(.iconOnly)
        }.padding(12).background(.secondary.opacity(0.09),in:.rect(cornerRadius:11))
    }
}
