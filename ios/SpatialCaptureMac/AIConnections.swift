import SwiftUI

extension AIHomeSheet {
    func connection(_ target:PluginHost) -> some View {
        #if HOT_STORE
        let live = ai.live(target)
        return VStack(alignment:.leading,spacing:16) {
            Text(text("AI 앱이 여기저기를 실행해 사용자가 선택한 파일을 처리합니다. 일반 편집에는 연결이 필요 없습니다.",
                      "Your AI client launches Here or There to process files you choose. You can edit without connecting."))
                .foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            step(1,text("로컬 MCP 서버","Local MCP server"),ai.serverLabel,completed:ai.service.running) {
                serverSwitch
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
                    Button(target == .codex ? text("예제 대화 열기","Open sample draft") : text("예제 명령 복사","Copy sample command")) {
                        ai.preferredHost = target
                        if target == .codex, let url = AIRequest.sample.draftURL {open(url)}
                        else {copy(AIRequest.sample.claude)}
                    }.studioButton(prominent:true)
                }
            }
            Spacer()
            if live, let pending {
                Button(text("작업 계속","Continue project")) {
                    ai.preferredHost = target
                    go(.work(pending))
                }.studioButton(prominent:true)
            }
        }.sheet(isPresented:$expanded) { manual(target) }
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
                            Button(status.action) {confirmation = .install(target)}
                                .studioButton(prominent:true).disabled(busy)
                        }
                    }
                    Divider().padding(.leading,40)
                    step(3,text("로컬 MCP 서버","Local MCP server"),
                         localReady ? text("촬영본을 이 Mac에서 처리할 준비가 됐습니다.","Ready to process files locally on this Mac.")
                             : ai.service.problem ?? text("새 대화에서 연결하려면 서버를 켜세요.","Start the server before opening a new chat."),
                         completed:localReady) {
                        if !localReady {
                            Button(text("서버 켜기","Start server")) {Task {await ai.power(true)}}
                                .studioButton(prominent:ready).disabled(ai.switching || ai.service.busy)
                        }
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
                    if let pending {
                        Button(text("작업 계속","Continue project")) {
                            ai.preferredHost = target
                            go(.work(pending))
                        }.studioButton(prominent:true)
                    } else {
                        Button(target == .codex ? text("예제 대화 열기","Open sample draft")
                                                : text("예제 명령 복사","Copy sample command"),
                               systemImage:target == .codex ? "arrow.up.forward" : "doc.on.doc") {
                            ai.preferredHost = target
                            if target == .codex, let url = AIRequest.sample.draftURL {open(url)}
                            else {copy(AIRequest.sample.claude)}
                        }.studioButton(prominent:true)
                    }
                }
            }.controlSize(.large)
        }.sheet(isPresented:$expanded) { manual(target) }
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
        .padding(.horizontal,3).frame(maxWidth:.infinity,minHeight:81,alignment:.leading).padding(.vertical,2)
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
                    line("1",text("\(target.client) 설치","Install \(target.client)"),
                         text("이 Mac에서 공식 설치 안내를 따라 로그인까지 마치세요.",
                              "Follow the official setup guide and sign in on this Mac."))
                    Link(destination:target.installURL) {
                        Label(text("공식 설치 안내","Official installation guide"),systemImage:"arrow.up.right")
                    }.padding(.leading,40)
                    Divider()
                    if let commands {
                        line("2",text("플러그인 등록","Register the plugin"),
                             target == .claude
                                ? text("Claude Code에 다음 두 명령을 차례로 입력하세요.","Run these two commands in Claude Code in order.")
                                : text("터미널에 아래 명령을 붙여 넣고 실행하세요.","Paste this command into Terminal and run it."))
                        if target == .claude {
                            AICommand(value:commands.claudeMarketplace)
                            AICommand(value:commands.claudeInstall)
                        } else { AICommand(value:commands.codex) }
                        Divider()
                        line("3",text("새 대화 시작","Start a new session"),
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
        }.padding(24).frame(width:612,height:500)
    }

    var server: some View {
        @Bindable var controls = ai
        return VStack(alignment:.leading,spacing:16) {
            Text(text("MCP 도우미는 Codex나 Claude Code가 선택한 파일로 3D 모델을 만들고 미리 볼 때 실행됩니다. 직접 편집할 때는 꺼 두셔도 됩니다.",
                      "The MCP helper lets Codex or Claude Code build and preview 3D models from files you choose. You can turn it off for manual editing."))
                .foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            HStack(spacing:14) {
                Image(systemName:"server.rack").font(.system(size:26)).foregroundStyle(ai.service.running ? Color.mint : .secondary)
                VStack(alignment:.leading,spacing:4) {
                    Text(ai.serverLabel).font(.headline)
                    Text(ai.hosts.isEmpty ? text("연결된 외부 앱 없음","No external clients connected")
                         : text("연결 중인 앱","Connected clients") + " · " + ai.hosts.joined(separator:", "))
                         .font(.callout).foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer()
                if ai.access && !ai.service.running && !ai.service.busy {
                    Button(text("재시도","Retry")) {Task {await ai.power(true)}}.studioButton()
                }
                serverSwitch
            }.padding(16).background(.white.opacity(0.055),in:.rect(cornerRadius:16))
            if let problem = ai.service.problem {
                Text(problem).font(.callout).foregroundStyle(.orange).fixedSize(horizontal:false,vertical:true)
            }
            Picker(text("앱을 열 때","When the app opens"),selection:$controls.launchMode) {
                ForEach(ServerLaunch.allCases,id:\.self) {mode in Text(mode.title).tag(mode)}
            }.pickerStyle(.menu).controlSize(.large)
            Toggle(text("여기저기 종료 시 모든 MCP 연결 끄기","Stop all MCP connections when quitting Here or There"),
                   isOn:$controls.stopAtQuit).toggleStyle(.switch)
            Text(controls.stopAtQuit
                 ? text("앱을 종료하면 AI 연결과 미리보기도 닫힙니다. 저장된 모델은 남습니다.",
                        "Quitting closes AI connections and local previews. Your saved models stay on this Mac.")
                 : text("앱을 종료해도 서버가 켜져 있으면 AI 앱이 자체 연결을 유지할 수 있습니다.",
                        "When enabled, AI clients may keep their own connections after this app quits."))
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            Divider()
            HStack {
                VStack(alignment:.leading,spacing:5) {
                    Text(text("서버 동작 확인","Test the server")).font(.headline)
                    Text(ai.lastTest == nil ? text("개인 파일 없이 가상 거실을 만들어 저장합니다.","Save a synthetic room without accessing your files.")
                                            : text("예제 모델을 확인했습니다.","Sample model verified."))
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                if let id = ai.lastTest {
                    Button(text("미리보기","Preview")) {
                        openPreview(id)
                    }.studioButton()
                }
                Button(text("테스트","Test"),systemImage:"play.fill") {
                    Task {
                        do { ai.lastTest = try await ai.service.sample();refresh() }
                        catch { failure = error.localizedDescription }
                    }
                }.studioButton().disabled(!ai.service.running || ai.service.busy)
            }
            Spacer(minLength:0)
            HStack {
                Menu(text("고급","Advanced")) {
                    #if HOT_STORE
                    Button(text("MCP 실행 명령 복사","Copy MCP command")) {
                        if let url = Bundle.main.executableURL {
                            let path = url.path.replacingOccurrences(of:"'",with:"'\\''")
                            copy("'\(path)' --mcp-stdio")
                        }
                    }
                    #else
                    Button(text("MCP 경로 복사","Copy MCP path")) {
                        copy(Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/HereOrThereMCP").path)
                    }
                    #endif
                    Button(text("앱 내부 연결 다시 시작","Restart editor connection")) {
                        Task { ai.service.stop(); await ai.power(true) }
                    }.disabled(!ai.access || ai.service.busy)
                }.fixedSize()
                Spacer()
                if let pending {
                    Button(text("작업 계속","Continue project")) {go(.work(pending))}
                        .studioButton(prominent:true).disabled(!ai.service.running)
                } else {
                    Button(text("플러그인 설정","Set up plugins")) {go(.connection(host))}.studioButton()
                }
            }.controlSize(.large)
        }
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
        }.padding(12).background(.white.opacity(0.055),in:.rect(cornerRadius:11))
    }
}
