import SwiftUI

@MainActor private final class StudioLifetime: NSObject, NSApplicationDelegate {
    weak var owner: AIControl?
    func applicationWillTerminate(_ notification: Notification) { owner?.shutdown() }
}

// The system open panel checks the caller's user-selected file entitlement.
// Serve external MCP sessions in the sandboxed app without opening the editor.
@main
enum StudioEntry {
    @MainActor static func main() {
        #if HOT_STORE
        if Array(CommandLine.arguments.dropFirst()) == ["--mcp-stdio"] {
            serveMCP()
            return
        }
        #endif
        SpatialStudioApp.main()
    }
}

struct SpatialStudioApp: App {
    @NSApplicationDelegateAdaptor(StudioLifetime.self) private var lifetime
    static let appName = Bundle.main.object(forInfoDictionaryKey:"CFBundleDisplayName") as? String ?? "Here or There"
    static let testing = NSClassFromString("XCTestCase") != nil ||
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil ||
        ProcessInfo.processInfo.environment["XCTestBundlePath"] != nil
    @State private var studio = Studio()
    @Environment(\.openSettings) private var openSettings
    @AppStorage("studio.ai.language") private var language = L10n.language

    private func showSettings(_ page: StudioSettingsPage? = nil) {
        studio.settingsPath = page?.path ?? []
        openSettings()
    }

    var body: some Scene {
        Window(Text(verbatim: Self.appName), id: "studio") {
            StudioViewRoot(studio:studio)
                .frame(minWidth:960,minHeight:620).preferredColorScheme(.dark)
                .task {
                    guard !studio.started else {return}
                    studio.started = true
                    if !Self.testing {
                        FirebaseUsage.connect()
                        UsageAnalytics.track(.appOpen)
                    }
                    await studio.restore()
                    studio.restored = true
                    await studio.processPendingFiles()
                }
                .task {
                    guard !Self.testing else {return}
                    lifetime.owner = studio.ai
                    await studio.ai.launch()
                    while !Task.isCancelled {
                        do {try await Task.sleep(for:.seconds(2))} catch {return}
                        studio.ai.poll()
                        UsageAnalytics.flush()
                    }
                }
                .task {
                    guard !Self.testing else {return}
                    while !Task.isCancelled {
                        if studio.restored && MCPAccess.enabled {
                            MCPAccess.receiveMirror { studio.mirror.start(in: studio, grant: $0) }
                            MCPAccess.receiveFurniture { studio.receiveFurniture($0) }
                            await MCPAccess.receiveProject { id, active in
                                await studio.receiveProject(id, active:active)
                            }
                        }
                        studio.mirror.checkSession()
                        do { try await Task.sleep(for:.milliseconds(400)) } catch {return}
                    }
                }
                .onOpenURL { url in
                    guard !UsageAnalytics.acceptCampaign(url), url.isFileURL else {return}
                    studio.pendingFiles.append(url)
                    Task {await studio.processPendingFiles()}
                }
        }
        .defaultSize(width:1360,height:860)
        .windowToolbarStyle(.unified(showsTitle:false))
        .commands {
            SidebarCommands()
            CommandGroup(replacing: .help) {
                Button(L10n.text("개인정보 및 지원…")) { showSettings(.about) }
                Button(L10n.text("오픈 소스 라이선스…")) { showSettings(.licenses) }
            }
            CommandGroup(after:.sidebar) {
                Button(studio.showInspector ? L10n.text("속성 가리기") : L10n.text("속성 보기")) {studio.showInspector.toggle()}.keyboardShortcut("i")
                    .disabled(studio.space == nil || studio.busy)
            }
            CommandGroup(replacing: .newItem) {
                Button(AIText.title) {studio.sheet = .aiHome}
                    .keyboardShortcut("n",modifiers:[.command,.shift])
                    .disabled(studio.busy || studio.sheet != nil)
                Button(L10n.text("새 공간…")) {studio.sheet = .room}.keyboardShortcut("n")
                Button(L10n.text("가져오기…")) {studio.openPanel()}.keyboardShortcut("o")
                Button(studio.defaultProject.caption) {studio.savePanel(studio.defaultProject)}.keyboardShortcut("s").disabled(studio.space == nil)
                if studio.defaultProject == .archive {
                    Button(Output.project.caption) {studio.savePanel(.project)}.disabled(studio.busy)
                } else if studio.space?.candidates.isEmpty == false {
                    Button(Output.archive.caption) {studio.savePanel(.archive)}.disabled(studio.busy)
                }
                Button(L10n.text("GLB 내보내기…")) {studio.savePanel(.glb)}.keyboardShortcut("e").disabled(studio.space == nil || studio.busy)
                Button(L10n.text("USDZ 내보내기…")) {studio.savePanel(.usdz)}.disabled(studio.space == nil || studio.busy)
            }
            CommandMenu(language == "en" ? "AI Connections" : L10n.text("AI 연결")) {
                Button(AIText.pick("플러그인 및 서버 관리…","Manage plugins and server…")) {
                    studio.inspectedHost = studio.ai.preferredHost
                    showSettings(.plugins)
                }
                Divider()
                Button(studio.ai.service.running ? AIText.pick("MCP 서버 끄기…","Stop MCP server…")
                                                : AIText.pick("MCP 서버 켜기","Start MCP server")) {
                    if studio.ai.service.running {showSettings()}
                    else {Task {await studio.ai.power(true); if !studio.ai.service.running {showSettings()}}}
                }.disabled(studio.busy || studio.sheet != nil || studio.ai.service.busy)
            }
            CommandGroup(replacing: .undoRedo) {
                Button(L10n.text("실행 취소")) {studio.undo()}.keyboardShortcut("z").disabled(studio.undoStack.isEmpty || studio.layer != .edit)
                Button(L10n.text("다시 실행")) {studio.undo(true)}.keyboardShortcut("z",modifiers:[.shift,.command]).disabled(studio.redoStack.isEmpty || studio.layer != .edit)
            }
            CommandMenu(L10n.text("공간")) {
                Button(L10n.text("화면 맞춤")) {studio.fit()}.keyboardShortcut("0")
                Button(L10n.text("입체 / 평면 전환")) {studio.plan.toggle()}.keyboardShortcut("2")
                Divider()
                Button(L10n.text("상품 링크로 추가…")) {studio.sheet = .product}.keyboardShortcut("i",modifiers:[.command,.shift])
                Button(L10n.text("가구 복제")) {studio.duplicate()}.keyboardShortcut("d").disabled(studio.selected == nil)
                Button(L10n.text("오른쪽으로 회전")) {studio.edit {$0.angle -= 90}}.keyboardShortcut("r").disabled(studio.selected == nil)
                Button(L10n.text("배치에서 삭제")) {studio.delete()}.keyboardShortcut(.delete).disabled(studio.selected == nil)
            }
        }

        Settings {
            StudioSettings(studio: studio)
        }
        .windowToolbarStyle(.unifiedCompact)
    }
}

extension View {
    @ViewBuilder func studioButton(prominent: Bool = false) -> some View {
        if #available(macOS 26.0, *) {
            if prominent {self.buttonStyle(.glassProminent).buttonBorderShape(.capsule)} else {self.buttonStyle(.glass).buttonBorderShape(.capsule)}
        } else {
            if prominent {self.buttonStyle(.borderedProminent)} else {self.buttonStyle(.bordered)}
        }
    }
    @ViewBuilder func studioGroup(spacing: CGFloat = 10) -> some View {
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing:spacing) { self }
        } else { self }
    }

    @ViewBuilder func photoControl() -> some View {
        if #available(macOS 26.0, *) {
            self.buttonStyle(.glass).buttonBorderShape(.circle).controlSize(.large)
        } else {
            self.buttonStyle(.bordered).buttonBorderShape(.circle).controlSize(.large)
        }
    }
    @ViewBuilder func reviewSurface() -> some View {
        if #available(macOS 26.0, *) {
            self.glassEffect(.regular.interactive(),in:.rect(cornerRadius:17))
        } else {
            self.background(.regularMaterial,in:RoundedRectangle(cornerRadius:14))
        }
    }
    @ViewBuilder func floatingSurface(radius: CGFloat = 16) -> some View {
        if #available(macOS 26.0, *) {
            self.glassEffect(.regular,in:.rect(cornerRadius:radius))
        } else {
            self.background(.regularMaterial,in:RoundedRectangle(cornerRadius:radius))
                .shadow(color:.black.opacity(0.08),radius:8,y:3)
        }
    }
}

struct StudioViewRoot: View {
    @Bindable var studio: Studio
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var removingDesign = false
    var body: some View {
        NavigationSplitView {
            LibraryPanel(studio:studio)
                .navigationSplitViewColumnWidth(min:284,ideal:310,max:360)
        } detail: {
            ZStack {
                if studio.space != nil {EditorCanvas(studio:studio)}
                else {welcome}
                if studio.busy {
                    HStack(spacing:12) {ProgressView().controlSize(.small);Text(L10n.text("공간을 준비하는 중…"))}
                        .padding().floatingSurface()
                }
            }
            .frame(maxWidth:.infinity,maxHeight:.infinity)
            .background(Color(red:0.14,green:0.135,blue:0.15).ignoresSafeArea())
            .toolbar {
                if studio.space != nil {
                    EditorToolbar(studio:studio,removing:$removingDesign)
                } else {
                    ToolbarItem(placement:.primaryAction) { MCPIndicator(studio:studio) }
                }
            }
            .confirmationDialog(L10n.text("이 배치안을 삭제할까요?"),isPresented:$removingDesign) {
                Button(L10n.text("배치안 삭제"),role:.destructive) {studio.removeCurrentDesign()}
            } message: {Text(L10n.text("이 배치안에 놓은 가구만 삭제됩니다. 원본과 보관함은 유지됩니다."))}
        }
        .navigationSplitViewStyle(.balanced)
        // Outside the split view so macOS owns the full-height trailing column.
        .inspector(isPresented:$studio.showInspector) {
            PropertiesPanel(studio:studio)
                // Keep the wrapping inspector content at its supported width during split-view animation.
                .frame(minWidth:280, maxWidth:.infinity, maxHeight:.infinity)
                .inspectorColumnWidth(min:280,ideal:292,max:420)
        }
        .transaction(value:studio.showInspector) { transaction in
            if reduceMotion {
                transaction.animation = nil
                transaction.disablesAnimations = true
            }
        }
        .disabled(studio.busy)
        .sheet(item:$studio.sheet) { kind in
            switch kind {
            case .aiHome: AIHomeSheet(studio:studio)
            case .aiLayout: AIHomeSheet(studio:studio, current:true)
            case .room: RoomForm(studio:studio)
            case .product,.manual,.candidate,.edit: ItemForm(studio:studio,mode:kind)
            case .review: ReviewForm(studio:studio)
            case .variants: DesignForm(studio:studio)
            }
        }
        .alert(Text(verbatim: SpatialStudioApp.appName),isPresented:Binding(get:{studio.error != nil},set:{if !$0 {studio.error = nil}})) {
            Button(L10n.text("확인"),role:.cancel) {studio.error = nil}
        } message: {Text(studio.error ?? "")}
    }

    private var welcome: some View {
        VStack(spacing:20) {
            Image(systemName:"square.3.layers.3d").font(.system(size:60,weight:.light))
            Text(AIText.pick("집을 만들고 가구를 배치하세요", "Create a home and arrange your furniture")).font(.title2.bold())
            Button(AIText.pick("새 3D 작업","Start a 3D project"),systemImage:"cube") {studio.sheet = .aiHome}
                .controlSize(.extraLarge).studioButton(prominent:true)
            Text(AIText.pick("iPhone 촬영 ZIP으로 시작하거나 가상 거실을 체험해 보세요.",
                             "Start with an iPhone capture ZIP or try the sample living room."))
                .foregroundStyle(.secondary)
            HStack(spacing:12) {
                Button(L10n.text("새 공간"),systemImage:"plus") {studio.sheet = .room}.studioButton()
                Button(L10n.text("파일 가져오기"),systemImage:"square.and.arrow.down") {studio.openPanel()}.studioButton()
            }.controlSize(.large)
            Text(L10n.text("프로젝트 ZIP   ·   촬영 ZIP   ·   JSON   ·   GLB")).foregroundStyle(.secondary).font(.caption)
        }.frame(maxWidth:.infinity,maxHeight:.infinity)
    }
}

private struct EditorCanvas: View {
    @Bindable var studio: Studio
    var body: some View {
        MetalViewport(parts:studio.visible,selected:studio.selected,warnings:Set(studio.warnings.keys),
            plan:studio.plan,reset:studio.reset,zoom:studio.zoom,floorY:studio.floorY,
            onSelect: {studio.select($0)},onMove: {studio.move($0,point:$1,final:$2)},
            onDrop: {studio.drop($0,point:$1)}, onActivate: {studio.activateOriginal($0)},
            original:studio.layer == .original, mirror:studio.mirror, spaceID:studio.space?.id)
            .ignoresSafeArea(.container,edges:.top)
            .frame(maxWidth:.infinity,maxHeight:.infinity)
            .overlay(alignment:.bottom) {footer}
    }

    private var footer: some View {
        ViewThatFits(in:.horizontal) {
            HStack(alignment:.bottom,spacing:12) {
                selectionControls
                Spacer(minLength:0)
                zoomControls
            }
            VStack(alignment:.trailing,spacing:10) {
                selectionControls
                zoomControls
            }.frame(maxWidth:.infinity,alignment:.trailing)
        }.padding(.horizontal,16).padding(.vertical,18)
    }

    @ViewBuilder private var selectionControls: some View {
        if let placement = studio.chosen {
            VStack(alignment:.leading,spacing:8) {
                if let caution = studio.warnings[placement.id] {
                    Label(caution,systemImage:"exclamationmark.triangle.fill").font(.callout)
                        .foregroundStyle(.orange).padding(.horizontal,14).padding(.vertical,7).floatingSurface()
                }
                HStack(spacing:2) {
                    Button {studio.showInspector.toggle()} label: {
                        Label(placement.item.title,systemImage:placement.item.icon)
                            .lineLimit(1).font(.body.weight(.semibold)).padding(.horizontal,9)
                    }.buttonStyle(.plain).help(L10n.text("치수와 위치 보기"))
                    Divider().frame(height:17)
                    StudioIcon(L10n.text("왼쪽으로 회전"),"rotate.left",size:15) {studio.edit {$0.angle += 90}}
                    StudioIcon(L10n.text("오른쪽으로 회전"),"rotate.right",size:15) {studio.edit {$0.angle -= 90}}
                    StudioIcon(L10n.text("복제"),"square.on.square",size:15) {studio.duplicate()}
                    StudioIcon(L10n.text("치수와 색상"),"slider.horizontal.3",size:15) {studio.sheet = .edit(placement)}
                    StudioIcon(L10n.text("삭제"),"trash",size:15) {studio.delete()}
                    StudioIcon(L10n.text("선택 해제"),"xmark",size:14) {studio.select(nil)}
                }.padding(5).floatingSurface(radius:23)
            }
        } else if let note = studio.note {
            Text(note).padding(.horizontal,16).padding(.vertical,10).floatingSurface(radius:20)
        }
    }

    private var zoomControls: some View {
        HStack(spacing:4) {
            StudioIcon(L10n.text("축소"),"minus",size:16) {studio.zoom = max(0.3,studio.zoom/1.25)}
            StudioIcon(L10n.text("화면 맞춤"),"viewfinder",size:17) {studio.fit()}
            StudioIcon(L10n.text("확대"),"plus",size:16) {studio.zoom = min(12,studio.zoom*1.25)}
        }.padding(5).floatingSurface(radius:23)
    }
}

private struct EditorToolbar: ToolbarContent {
    @Bindable var studio: Studio
    @Binding var removing: Bool
    @State private var starting = false

    var body: some ToolbarContent {
        ToolbarItemGroup(placement:.navigation) {
            Button(AIText.title,systemImage:"sparkles") { studio.sheet = .aiHome }
                .help(AIText.title).disabled(studio.busy || studio.sheet != nil)
            layoutMenu
            Button(L10n.text("새 배치안"),systemImage:"plus") {starting = true}
                .help(L10n.text("새 배치안"))
                .disabled((studio.space?.designs.count ?? 0) >= 100)
                .popover(isPresented:$starting,arrowEdge:.bottom) {StartDesign(studio:studio)}
        }
        if #available(macOS 26.0,*) {
            ToolbarItem(placement:.principal) {cameraChoice}
                .sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItem(placement:.principal) {cameraChoice}
        }
        ToolbarItem(placement:.primaryAction) {
            MCPIndicator(studio:studio)
        }
        if #available(macOS 26.0,*) {
            ToolbarSpacer(.fixed,placement:.primaryAction)
        }
        ToolbarItemGroup(placement:.primaryAction) {
            Button(L10n.text("실행 취소"),systemImage:"arrow.uturn.backward") {studio.undo()}
                .disabled(studio.undoStack.isEmpty || studio.layer != .edit).help(L10n.text("실행 취소"))
            Button(L10n.text("다시 실행"),systemImage:"arrow.uturn.forward") {studio.undo(true)}
                .disabled(studio.redoStack.isEmpty || studio.layer != .edit).help(L10n.text("다시 실행"))
            Button(L10n.text("속성 및 배치 목록"),systemImage:"sidebar.right") {studio.showInspector.toggle()}
                .help(L10n.text("속성 및 배치 목록"))
        }
        ToolbarItem(placement:.primaryAction) {
            Menu(L10n.text("공유 및 내보내기"),systemImage:"square.and.arrow.up") {
                Button(AIText.pick("현재 배치 AI 검토 준비…", "Prepare layout for AI review…"),systemImage:"sparkles") {
                    studio.sheet = .aiLayout
                }
                Divider()
                Button(L10n.text("GLB 공유…"),systemImage:"cube") {studio.shareModel(.glb)}
                    .disabled(studio.busy || studio.sharing != nil)
                    .accessibilityIdentifier("layout.share.glb")
                Button(L10n.text("USDZ 공유…"),systemImage:"arkit") {studio.shareModel(.usdz)}
                    .disabled(studio.busy || studio.sharing != nil)
                    .accessibilityIdentifier("layout.share.usdz")
                Divider()
                ForEach(Output.allCases,id:\.self) {output in
                    Button(output.caption,systemImage:output.symbol) {studio.savePanel(output)}
                }
            }.help(L10n.text("공유 및 내보내기")).accessibilityIdentifier("layout.export")
        }
    }

    private var cameraChoice: some View {
        GlassChoice(title:L10n.text("시점"),selection:$studio.plan,
                    options:[(false,L10n.text("입체"),"cube"),(true,L10n.text("평면"),"square.dashed")],
                    height:38,typeSize:15)
            .frame(width:204)
    }

    private var layoutMenu: some View {
        Menu {
            if studio.supportsOriginal {
                Button {studio.layer = .original} label: {Label(L10n.text("현재 배치"),systemImage:studio.layer == .original ? "checkmark":"lock")}
            }
            Button {studio.layer = .empty} label: {Label(L10n.text("빈집"),systemImage:studio.layer == .empty ? "checkmark":"square.dashed")}
            Section(L10n.text("배치안")) {
                ForEach(Array((studio.space?.designs ?? []).enumerated()),id:\.element.id) { n,d in
                    Button {studio.changeDesign(n)} label: {
                        Label(d.name,systemImage:studio.layer == .edit && studio.space?.active == n ? "checkmark" : "square.stack")
                    }
                }
            }
            Divider()
            Button(L10n.text("새 배치안…"),systemImage:"plus") {starting = true}.disabled((studio.space?.designs.count ?? 0)>=100)
            if studio.layer == .edit {
                Button(L10n.text("이름 변경…"),systemImage:"pencil") {studio.sheet = .variants}
                Button(L10n.text("배치안 삭제…"),systemImage:"trash",role:.destructive) {removing = true}
                    .disabled((studio.space?.designs.count ?? 0)<2)
            }
            if studio.supportsLevels || studio.supportsLoft {
                Divider()
                if studio.supportsLevels {Toggle(L10n.text("전체 높이"),isOn:$studio.high)}
                if studio.supportsLoft {Toggle(L10n.text("다락"),isOn:$studio.loft)}
            }
        } label: {
            Text(studio.layoutTitle).lineLimit(1).truncationMode(.middle).frame(maxWidth:148)
        }.menuIndicator(.visible)
            .help(L10n.text("현재 배치, 빈집, 저장한 배치안 전환"))
    }
}
