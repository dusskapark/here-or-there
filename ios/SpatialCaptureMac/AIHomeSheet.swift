import SwiftUI
import UniformTypeIdentifiers

/// Keep setup, work, and completed results independently reachable. Going to
/// setup from a task preserves that task and its prepared local copy.
struct AIHomeSheet: View {
    enum Page: Equatable {
        case home, models, connection(PluginHost), server, work(Work)
    }
    enum Work {case capture, current, sample}
    enum Confirm: Identifiable {
        case stop, install(PluginHost)
        var id: String {switch self {case .stop: "stop"; case .install(let host): host.rawValue}}
    }

    let studio: Studio
    let text = AIText.pick
    let sampleURL = Bundle.main.url(forResource:"LivingRoom", withExtension:"glb")
    @Environment(\.dismiss) var dismiss
    @AppStorage("studio.ai.language") var language = "ko"
    @State var page: Page
    @State var pending: Work?
    @State var jobs: [LocalModelJob] = []
    @State var prepared: LocalModelJob?
    @State var working = false
    @State var confirmation: Confirm?
    @State var notice: String?
    @State var failure: String?
    @State var expanded = false
    @State var noticeID = UUID()
    var ai: AIControl { studio.ai }
    var host: PluginHost { ai.preferredHost }

    init(studio:Studio, current:Bool = false, settings:Bool = false) {
        self.studio = studio
        _page = State(initialValue:settings ? .server : current ? .work(.current) : .home)
    }

    var body: some View {
        HStack(spacing:0) {
            sidebar
                .frame(width:208)
                .floatingSurface(radius:20)
                .padding(10)
            VStack(alignment:.leading,spacing:0) {
                titlebar
                Group {
                    switch page {
                    case .home: home
                    case .work(let work): workflow(work)
                    case .models: savedModels
                    case .connection(let h): connection(h)
                    case .server: server
                    }
                }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
            }
            .padding(.leading,14).padding(.trailing,26).padding(.bottom,24)
        }
        .id(language)
        .frame(width:824,height:550)
        .background(Color(red:0.135,green:0.132,blue:0.148))
        .overlay(alignment:.bottom) {
            if let notice {
                Label(notice,systemImage:"checkmark.circle.fill")
                    .font(.callout.weight(.medium)).padding(.horizontal,16).padding(.vertical,10)
                    .background(.thickMaterial,in:Capsule()).shadow(radius:8)
                    .padding(.bottom,12).allowsHitTesting(false)
                    .task(id:noticeID) {
                        do { try await Task.sleep(for:.seconds(2)); self.notice = nil } catch {}
                    }
            }
        }
        .interactiveDismissDisabled(working || ai.installing != nil)
        .task {
            refresh()
            ai.poll()
            await ai.checkAll()
        }
        .task {
            while !Task.isCancelled {
                do {try await Task.sleep(for:.seconds(2))} catch {return}
                if page == .models || page == .work(.capture) { refresh() }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)) { _ in
            refresh()
            Task {await ai.checkAll()}
        }
        .onChange(of:page) { _, next in
            expanded = false
            notice = nil
            if next == .models { refresh() }
        }
        .alert(item:$confirmation) { value in
            switch value {
            case .stop:
                Alert(title:Text(text("MCP 서버를 끌까요?","Stop the MCP server?")),
                      message:Text(text("연결된 AI 앱의 작업과 로컬 미리보기가 중단됩니다. 저장한 모델은 유지됩니다.",
                                       "This closes connected AI sessions and local previews. Saved models stay on this Mac.")),
                      primaryButton:.destructive(Text(text("서버 끄기","Stop server"))) {Task {await ai.power(false)}},
                      secondaryButton:.cancel(Text(text("취소","Cancel"))))
            case .install(let target):
                Alert(title:Text(ai.status[target]?.action ?? target.title),
                      message:Text(text("\(target.title)의 사용자 설정에 이 Mac의 여기저기 플러그인을 등록합니다. 새 로컬 대화에서 선택한 파일을 처리할 수 있습니다. 지금 파일을 보내지는 않습니다.",
                                        "Register the bundled Here or There plugin in your \(target.title) settings. A new local session can process files you choose. Setup does not send any files.")),
                      primaryButton:.default(Text(text("계속","Continue"))) {Task {
                          await ai.install(target)
                          if ai.status[target]?.isReady == true {show(text("플러그인이 준비되었습니다.","Your plugin is ready."))}
                      }}, secondaryButton:.cancel(Text(text("취소","Cancel"))))
            }
        }
        .alert(text("작업을 완료하지 못했습니다","Could not complete the action"),
               isPresented: Binding(get:{failure != nil || ai.issue != nil},set:{if !$0 {failure = nil;ai.issue = nil}})) {
            Button(text("확인","OK"),role:.cancel){}
        } message: {Text(failure ?? ai.issue ?? "")}
    }

    private var title: String {
        switch page {
        case .home: text("3D 공간 만들기","Create a 3D space")
        case .models: text("저장한 모델","Saved models")
        case .connection(let h): h.title
        case .server: text("로컬 MCP 서버","Local MCP server")
        case .work(.current): text("현재 배치 검토","Review this layout")
        case .work(.sample): text("AI로 예제 열기","Try a sample in chat")
        case .work(.capture): text("촬영본으로 집 만들기","Model an iPhone scan")
        }
    }
    private var titlebar: some View {
        HStack(spacing:12) {
            if case .work = page {
                Button(text("뒤로","Back"),systemImage:"chevron.left") {go(.home)}.labelStyle(.iconOnly).photoControl()
            }
            Text(title).font(.system(size:23,weight:.bold)).lineLimit(1).minimumScaleFactor(0.88)
            Spacer()
            Menu {
                Picker(text("언어","Language"),selection:$language) {
                    Text("한국어").tag("ko")
                    Text("English").tag("en")
                }
            } label: { Image(systemName:"globe").font(.system(size:16)).frame(width:28,height:28) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel(text("언어","Language")).help(text("언어 변경","Change language"))
            Button(text("닫기","Close"),systemImage:"xmark") {dismiss()}
                .labelStyle(.iconOnly).photoControl().keyboardShortcut(.cancelAction)
                .disabled(working || ai.installing != nil)
        }.frame(height:76)
    }

    private var sidebar: some View {
        VStack(alignment:.leading,spacing:5) {
            HStack(spacing:10) {
                Image(nsImage:NSApplication.shared.applicationIconImage).resizable().frame(width:40,height:40)
                Text("Here or There").font(.system(size:17,weight:.semibold))
            }.padding(.top,9).padding(.horizontal,6).padding(.bottom,16)
            nav(.home,"cube",text("새 작업","New project"))
            nav(.models,"square.stack.3d.up",text("저장한 모델","Saved models"))
            Text(text("AI 연결","AI connections")).font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary).padding(.leading,12).padding(.top,20).padding(.bottom,4)
            ForEach(PluginHost.allCases,id:\.self) { target in
                nav(.connection(target),target.symbol,target.title,detail:ai.label(target),
                    tint:ai.live(target) ? .green : ai.status[target]?.isReady == true ? .mint : .secondary)
            }
            Spacer()
            Divider().padding(.horizontal,6).padding(.bottom,6)
            HStack(spacing:0) {
                Button {
                    go(.server)
                } label:{
                    VStack(alignment:.leading,spacing:6) {
                        Label(text("MCP 서버","MCP server"),systemImage:"server.rack")
                            .font(.body.weight(.medium))
                        Label(ai.hosts.isEmpty ? ai.serverLabel : text("연결 \(ai.hosts.count)개","Connected · \(ai.hosts.count)"),systemImage:"circle.fill")
                            .font(.caption).foregroundStyle(!ai.hosts.isEmpty ? Color.green : ai.service.running ? .mint : .secondary)
                    }.frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
                }.buttonStyle(.plain).help(text("서버 설정","Server settings"))
                serverSwitch
            }
            .padding(.horizontal,12).padding(.vertical,10)
            .background(.white.opacity(page == .server ? 0.09 : 0),in:.rect(cornerRadius:14))
            Button {
                go(.server)
            } label:{
                HStack { Text(text("실행 설정","Startup settings"));Spacer();Image(systemName:"chevron.right").font(.caption2) }
                    .foregroundStyle(.secondary).contentShape(Rectangle())
            }.buttonStyle(.plain).padding(.horizontal,12).padding(.bottom,10)
        }.padding(10)
    }

    func nav(_ target:Page,_ icon:String,_ name:String,detail:String? = nil,tint:Color = .secondary) -> some View {
        let selected: Bool = {
            if case .work = page, target == .home {return true}
            return page == target
        }()
        return Button { go(target) } label:{
            HStack(spacing:10) {
                Image(systemName:icon).font(.system(size:16,weight:.medium))
                    .foregroundStyle(selected ? .primary : .secondary).frame(width:21)
                VStack(alignment:.leading,spacing:4) {
                    Text(name).font(.system(size:14,weight:selected ? .semibold : .medium)).lineLimit(1).minimumScaleFactor(0.9)
                    if let detail {
                        Text(detail).font(.caption).foregroundStyle(tint)
                    }
                }
                Spacer(minLength:0)
                if target == .models && !jobs.isEmpty {
                    Text("\(jobs.count)").monospacedDigit().font(.callout).foregroundStyle(.secondary)
                }
            }.padding(.horizontal,12).frame(maxWidth:.infinity,minHeight:detail == nil ? 41 : 55,alignment:.leading)
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
        .background {
            if selected {RoundedRectangle(cornerRadius:13).fill(.white.opacity(0.135)).overlay(RoundedRectangle(cornerRadius:13).stroke(.white.opacity(0.09)))}
        }.accessibilityAddTraits(selected ? .isSelected : [])
    }

    var serverSwitch: some View {
        Toggle(text("MCP 서버 켜기","Enable MCP server"),isOn:Binding(get:{ai.access},set:{newValue in
            ai.poll()
            if !newValue && !ai.hosts.isEmpty {confirmation = .stop}
            else {Task {await ai.power(newValue)}}
        })).toggleStyle(.switch).labelsHidden().disabled(ai.switching || ai.service.busy)
    }
    func go(_ next:Page) { pending = nil; page = next }
    func setup(_ next:Page, from task:Work) { pending = task; page = next }
    func show(_ message:String) {noticeID = UUID();notice = message}
    func copy(_ string:String) {
        NSPasteboard.general.clearContents()
        if NSPasteboard.general.setString(string,forType:.string) {
            show(text("클립보드에 복사했습니다.","Copied to clipboard."))
        } else {failure = text("복사하지 못했습니다.","Could not copy.")}
    }
    func open(_ url:URL) {
        guard (!url.isFileURL || FileManager.default.fileExists(atPath:url.path)), NSWorkspace.shared.open(url) else {
            failure = text("열 수 없습니다. 설치 안내나 복사한 명령을 확인하세요.","Unable to open. Check the setup guide or copy the command.")
            return
        }
    }
    func refresh() {
        do { let updated = try LocalModelJob.list()
            if updated.map(\.id) != jobs.map(\.id) || updated.map(\.date) != jobs.map(\.date) {jobs = updated}
        } catch { failure = error.localizedDescription }
    }
    func edit(_ url:URL) {
        dismiss()
        Task { await studio.open(url) }
    }
    func edit(_ jobs:[LocalModelJob]) {
        dismiss()
        Task { await studio.openDrafts(jobs) }
    }
}
