import SwiftUI
import UniformTypeIdentifiers

/// Keep setup, work, and completed results independently reachable. Going to
/// setup from a task preserves that task.
struct AIHomeSheet: View {
    enum Page: Equatable {
        case home, models, work(Work)
    }
    enum Work {case capture, current, sample}
    let studio: Studio
    let text = AIText.pick
    let sampleURL = Bundle.main.url(forResource:"LivingRoom", withExtension:"glb")
    @Environment(\.dismiss) var dismiss
    @AppStorage("studio.ai.language") var language = L10n.language
    @State var page: Page
    @Environment(\.openSettings) private var openSettings
    @State var taskHost: PluginHost?
    @State var jobs: [LocalModelJob] = []
    @State var notice: String?
    @State var failure: String?
    @State var noticeID = UUID()
    var ai: AIControl { studio.ai }
    var host: PluginHost { taskHost ?? ai.preferredHost }

    init(studio:Studio, current:Bool = false) {
        self.studio = studio
        _page = State(initialValue:current ? .work(.current) : .home)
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
        .interactiveDismissDisabled(ai.installing != nil)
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
            notice = nil
            if next == .models { refresh() }
        }
        .alert(text("작업을 완료하지 못했습니다","Could not complete the action"),
               isPresented: Binding(get:{failure != nil},set:{if !$0 {failure = nil}})) {
            Button(text("확인","OK"),role:.cancel){}
        } message: {Text(failure ?? "")}
    }

    private var title: String {
        switch page {
        case .home: text("3D 공간 만들기","Create a 3D space")
        case .models: text("저장한 모델","Saved models")
        case .work(.current): text("현재 배치 검토","Review this layout")
        case .work(.sample): text("AI로 예제 열기","Try a sample in chat")
        case .work(.capture): text("촬영본 또는 프로젝트 열기","Open a scan or project")
        }
    }
    private var titlebar: some View {
        HStack(spacing:12) {
            if case .work = page {
                Button(text("뒤로","Back"),systemImage:"chevron.left") {go(.home)}.labelStyle(.iconOnly).photoControl()
            }
            Text(title).font(.system(size:23,weight:.bold)).lineLimit(1).minimumScaleFactor(0.88)
            Spacer()
            Button(text("설정","Settings"),systemImage:"gearshape") { settings() }
                .labelStyle(.iconOnly).photoControl().help(text("설정","Settings"))
            Button(text("닫기","Close"),systemImage:"xmark") {dismiss()}
                .labelStyle(.iconOnly).photoControl().keyboardShortcut(.cancelAction)
                .disabled(ai.installing != nil)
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
                shortcut(target.title, target.symbol, ai.label(target),
                         ai.live(target) ? .green : ai.status[target]?.isReady == true ? .mint : .secondary) {
                    settings(.plugins, target)
                }
            }
            Spacer()
            Divider().padding(.horizontal,6)
            shortcut(text("MCP 서버","MCP server"), "server.rack",
                     ai.hosts.isEmpty ? ai.serverLabel : text("연결 \(ai.hosts.count)개","Connected · \(ai.hosts.count)"),
                     !ai.hosts.isEmpty ? .green : ai.service.running ? .mint : .secondary) {
                settings()
            }
        }.padding(10)
    }

    private func shortcut(_ title: String, _ icon: String, _ detail: String, _ tint: Color,
                          action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon).frame(width: 21).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.body.weight(.medium))
                    Text(detail).font(.caption).foregroundStyle(tint)
                }
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.forward").font(.caption).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12).frame(minHeight: 55).contentShape(Rectangle())
        }.buttonStyle(.plain).help(text("설정 열기", "Open settings"))
    }

    func nav(_ target:Page,_ icon:String,_ name:String) -> some View {
        let selected: Bool = {
            if case .work = page, target == .home {return true}
            return page == target
        }()
        return Button { go(target) } label:{
            HStack(spacing:10) {
                Image(systemName:icon).font(.system(size:16,weight:.medium))
                    .foregroundStyle(selected ? .primary : .secondary).frame(width:21)
                Text(name).font(.system(size:14,weight:selected ? .semibold : .medium)).lineLimit(1).minimumScaleFactor(0.9)
                Spacer(minLength:0)
                if target == .models && !jobs.isEmpty {
                    Text("\(jobs.count)").monospacedDigit().font(.callout).foregroundStyle(.secondary)
                }
            }.padding(.horizontal,12).frame(maxWidth:.infinity,minHeight:41,alignment:.leading)
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
        .background {
            if selected {RoundedRectangle(cornerRadius:13).fill(.white.opacity(0.135)).overlay(RoundedRectangle(cornerRadius:13).stroke(.white.opacity(0.09)))}
        }.accessibilityAddTraits(selected ? .isSelected : [])
    }

    func go(_ next:Page) { page = next }
    func settings(_ page: StudioSettingsPage? = nil, _ target: PluginHost? = nil) {
        if page == .plugins { studio.inspectedHost = target ?? host }
        studio.settingsPath = page?.path ?? []
        openSettings()
    }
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
