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
        if Array(CommandLine.arguments.dropFirst()) == ["--mcp-stdio"] {
            serveMCP()
            return
        }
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

    private func showSettings(_ page: StudioSettingsPage? = nil) {
        studio.openPreferences(page)
    }

    var body: some Scene {
        Window(Text(verbatim: Self.appName), id: "studio") {
            StudioViewRoot(studio:studio)
                .frame(minWidth:1000,minHeight:650)
                .onChange(of:studio.space?.id,initial:true) { _,id in
                    if id != nil && studio.panel == nil {studio.panel = .properties}
                }.preferredColorScheme(.dark)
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
        .windowToolbarStyle(.unified(showsTitle:!studio.onCanvas))
        .commands {
            SidebarCommands()
            CommandGroup(replacing: .appSettings) {
                Button(L10n.text("설정") + "…") { showSettings() }
                    .keyboardShortcut(",",modifiers:.command)
            }
            CommandGroup(replacing: .help) {
                Button(L10n.text("개인정보 및 지원…")) { showSettings(.about) }
                Button(L10n.text("오픈 소스 라이선스…")) { showSettings(.licenses) }
            }
            CommandGroup(after:.sidebar) {
                Button(studio.panel == .properties ? L10n.text("속성 가리기") : L10n.text("속성 보기")) {studio.togglePanel(.properties)}.keyboardShortcut("i")
                    .disabled(studio.space == nil || studio.busy)
            }
            CommandGroup(replacing: .newItem) {
                Button(AIText.results) {studio.togglePanel(.results)}
                    .keyboardShortcut("n",modifiers:[.command,.shift])
                    .disabled(studio.busy || studio.sheet != nil)
                if let url = AIText.sampleURL {
                    Button(AIText.example) {Task {await studio.open(url)}}
                        .disabled(studio.busy || studio.sheet != nil)
                }
                Button(L10n.text("새 공간…")) {studio.sheet = .room}.keyboardShortcut("n")
                Button(L10n.text("가져오기…")) {studio.openPanel()}.keyboardShortcut("o")
                    .disabled(studio.busy)
                Button(L10n.text("촬영 원본으로 새 공간 만들기")) {
                    Task { await studio.rebuildCapture() }
                }.disabled(!studio.hasCapture || studio.busy || studio.sheet != nil)
                Button(studio.defaultProject.caption) {studio.savePanel(studio.defaultProject)}.keyboardShortcut("s").disabled(studio.space == nil)
                if studio.defaultProject == .archive {
                    Button(Output.project.caption) {studio.savePanel(.project)}.disabled(studio.busy)
                } else if studio.space?.candidates.isEmpty == false {
                    Button(Output.archive.caption) {studio.savePanel(.archive)}.disabled(studio.busy)
                }
                Button(L10n.text("GLB 내보내기…")) {studio.savePanel(.glb)}.keyboardShortcut("e").disabled(studio.space == nil || studio.busy)
                Button(L10n.text("USDZ 내보내기…")) {studio.savePanel(.usdz)}.disabled(studio.space == nil || studio.busy)
            }
            CommandMenu("AI") {
                Button(AIText.refine) {studio.showAI(.refine)}
                    .disabled(!studio.hasCapture || studio.busy || studio.sheet != nil)
                Button(AIText.mirror) {studio.showAI(.mirror)}
                    .disabled(studio.space == nil || studio.busy || studio.sheet != nil)
                Divider()
                Button(AIText.pick("AI 연결 및 공유 설정…","AI & Sharing Settings…")) {showSettings()}
            }
            CommandGroup(replacing: .undoRedo) {
                Button(L10n.text("실행 취소")) {studio.undo()}.keyboardShortcut("z").disabled(studio.undoStack.isEmpty || !studio.editing)
                Button(L10n.text("다시 실행")) {studio.undo(true)}.keyboardShortcut("z",modifiers:[.shift,.command]).disabled(studio.redoStack.isEmpty || !studio.editing)
            }
            CommandMenu(L10n.text("공간")) {
                Button(L10n.text("공간 삭제…")) { studio.spaceToDelete = studio.space }
                    .disabled(!studio.canDeleteSpace)
                Divider()
                Button(L10n.text("화면 맞춤")) {studio.fit()}.keyboardShortcut("0").disabled(!studio.onCanvas)
                Button(L10n.text("입체 / 평면 전환")) {studio.plan.toggle()}.keyboardShortcut("2").disabled(!studio.onCanvas)
                Divider()
                Button(L10n.text("상품 링크로 추가…")) {studio.returnToCanvas();studio.sheet = .product}.keyboardShortcut("i",modifiers:[.command,.shift])
                Button(L10n.text("가구 복제")) {studio.duplicate()}.keyboardShortcut("d").disabled(!studio.canTransform)
                Button(L10n.text("오른쪽으로 회전")) {studio.edit {$0.angle -= 90}}.keyboardShortcut("r").disabled(!studio.canTransform)
                Button(L10n.text("배치에서 삭제")) {studio.delete()}.keyboardShortcut(.delete).disabled(!studio.canTransform)
            }
        }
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
        NavigationSplitView(columnVisibility:$studio.columns) {
            LibraryPanel(studio:studio)
                .navigationSplitViewColumnWidth(min:238,ideal:264,max:330)
        } detail: {
            ZStack {
                // Keep the Metal view mounted so the camera and mirror survive navigation.
                Group {
                    if studio.space != nil {EditorCanvas(studio:studio)}
                    else {StudioWelcome(studio:studio)}
                }
                .opacity(studio.onCanvas ? 1 : 0)
                .allowsHitTesting(studio.onCanvas)
                .accessibilityHidden(!studio.onCanvas)
                .disabled(!studio.onCanvas)
                if !studio.onCanvas {StudioDestination(studio:studio)}
            }
            .frame(maxWidth:.infinity,maxHeight:.infinity)
            .background(Color(red:0.14,green:0.135,blue:0.15).ignoresSafeArea())
            .navigationTitle(studio.onCanvas ? "" : studio.destinationTitle)
            .toolbar {
                if !studio.onCanvas {
                    ToolbarItem(placement:.navigation) {
                        Button(studio.settingsPath.isEmpty ? AIText.pick("캔버스로","Canvas") : AIText.pick("뒤로","Back"),
                               systemImage:"chevron.backward") { studio.navigateBack() }
                            .keyboardShortcut("[",modifiers:.command)
                            .accessibilityIdentifier("studio.canvas.back")
                    }
                } else if studio.space != nil {
                    EditorToolbar(studio:studio,removing:$removingDesign)
                } else {
                    ToolbarItem(placement:.navigation) { ResultsButton(studio:studio) }
                }
            }
            .confirmationDialog(L10n.text("이 배치안을 삭제할까요?"),isPresented:$removingDesign) {
                Button(L10n.text("배치안 삭제"),role:.destructive) {studio.removeCurrentDesign()}
            } message: {Text(L10n.text("이 배치안에 놓은 가구만 삭제됩니다. 원본과 보관함은 유지됩니다."))}
        }
        .navigationSplitViewStyle(.balanced)
        // Outside the split view so macOS owns the full-height trailing column.
        .inspector(isPresented:Binding(get:{studio.panel == .properties},set:{visible in
            if studio.onCanvas {studio.showInspector = visible}
        })) {
            PropertiesPanel(studio:studio)
                .frame(minWidth:272,maxWidth:.infinity,maxHeight:.infinity)
                .inspectorColumnWidth(min:272,ideal:304,max:410)
        }
        .transaction(value:studio.showInspector) { transaction in
            if reduceMotion {
                transaction.animation = nil
                transaction.disablesAnimations = true
            }
        }
        .disabled(studio.busy)
        // Keep the progress panel interactive while editing is locked.
        .overlay {
            if studio.busy {
                HStack(spacing:12) {
                    if let step = studio.reconstructionProgress {
                        ReconstructionProgress(step:step)
                    } else {
                        ProgressView().controlSize(.small)
                        Text(L10n.text("공간을 준비하는 중…"))
                    }
                    if let stop = studio.stopReconstruction {
                        Button(L10n.text("취소"),action:stop)
                    }
                }
                .padding().floatingSurface()
            }
        }
        .overlay(alignment:.top) {
            if !studio.busy, studio.sheet == nil, let step = studio.projectProgress {
                ReconstructionProgress(step:step)
                    .padding(.horizontal,16).padding(.vertical,12).floatingSurface()
                    .padding(.top,12).allowsHitTesting(false)
            }
        }
        .sheet(item:$studio.sheet) { kind in
            switch kind {
            case .room: RoomForm(studio:studio)
            case .product,.manual,.candidate,.edit: ItemForm(studio:studio,mode:kind)
            case .variants: DesignForm(studio:studio)
            }
        }
        .alert(L10n.text("공간을 삭제할까요?"),
               isPresented: Binding(get: { studio.spaceToDelete != nil }, set: { if !$0 { studio.spaceToDelete = nil } }),
               presenting: studio.spaceToDelete) { space in
            Button(L10n.text("취소"), role: .cancel) {}
            Button(L10n.text("공간 삭제"), role: .destructive) { Task { await studio.removeSpace(space.id) } }
        } message: { space in
            Text(L10n.text("{0}의 앱 사본, 사진 미리보기와 배치안이 삭제됩니다. 원본 파일과 등록한 가구는 유지됩니다.", space.name))
        }
        .alert(Text(verbatim: SpatialStudioApp.appName),isPresented:Binding(get:{studio.error != nil},set:{if !$0 {studio.error = nil}})) {
            Button(L10n.text("확인"),role:.cancel) {studio.error = nil}
        } message: {Text(studio.error ?? "")}
    }

}

private struct ResultsButton: View {
    let studio: Studio
    var body: some View {
        Button(AIText.results,systemImage:"square.stack.3d.up") {studio.togglePanel(.results)}
            .help(AIText.results).accessibilityIdentifier("studio.results.toggle")
            .accessibilityAddTraits(studio.panel == .results ? .isSelected : [])
    }
}

private struct EditorCanvas: View {
    @Bindable var studio: Studio
    var body: some View {
        VStack(spacing:0) {
            if let link = studio.captureLink, link.comparison.count > 1 {
                CaptureComparison(studio:studio,link:link)
                Divider()
            }
            viewport
        }
    }

    private var viewport: some View {
        let link = studio.captureLink
        let comparing = (link?.comparison.count ?? 0) > 1
        return MetalViewport(parts:studio.canvasParts,selected:studio.selected,warnings:studio.canvasWarnings,
            plan:studio.plan,reset:studio.reset,framingLoft:studio.framingLoft,zoom:studio.zoom,floorY:studio.floorY,
            onSelect: {studio.select($0)},onMove: {studio.move($0,point:$1,final:$2)},
            onDrop: {studio.drop($0,point:$1)}, onActivate: {id in studio.select(id); return false},
            original:studio.layer == .original, canGrab:{studio.canGrab($0)}, mirror:studio.mirror,
            spaceID:studio.space?.id, revealRequest:studio.revealRequest,
            comparisonTarget:comparing ? link?.target.id : nil, pending:studio.pendingPlacement)
            .ignoresSafeArea(.container,edges:.top)
            .frame(maxWidth:.infinity,maxHeight:.infinity)
            .overlay(alignment:.bottom) {footer}
            .overlay(alignment:.top) {
                if let note = studio.note {
                    Text(note).multilineTextAlignment(.center)
                        .padding(.horizontal,16).padding(.vertical,10).floatingSurface(radius:20)
                        .padding(14).allowsHitTesting(false)
                }
            }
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
        if let link = studio.captureLink {
            Label(link.target.item.displayTitle,systemImage:"link")
                .font(.body.weight(.semibold)).lineLimit(1)
                .padding(.horizontal,15).padding(.vertical,10).floatingSurface(radius:20)
        } else if let item = studio.pendingPlacement {
            HStack(spacing:10) {
                Label(AIText.pick("\(item.displayTitle) 놓을 위치 클릭","Click to place \(item.displayTitle)"),
                      systemImage:"cursorarrow.click").lineLimit(1)
                Button(L10n.text("취소")) {studio.placementMode = nil}
                    .keyboardShortcut(.cancelAction).accessibilityIdentifier("studio.place.cancel")
            }.padding(.horizontal,14).padding(.vertical,10).floatingSurface(radius:20)
        } else if let preview = studio.replacementPreview {
            HStack(spacing:10) {
                Label(AIText.pick("미리보기","Preview"),systemImage:"eye")
                    .font(.callout.weight(.medium)).fixedSize()
                GlassChoice(title:AIText.pick("가구 비교","Compare furniture"),
                            selection:Binding(get:{studio.replacementPreview?.showingOriginal ?? false},
                                              set:{studio.showOriginalFurniture($0)}),
                            options:[(true,AIText.pick("원래 가구","Original"),""),
                                     (false,preview.match.item.displayTitle,"")],
                            height:34,typeSize:13)
                    .frame(width:214)
            }
            .padding(.leading,14).padding(.trailing,5).padding(.vertical,5)
            // A pale floor can fill the entire canvas when zoomed in.
            .background(.black.opacity(0.44),in:Capsule())
            .background(.regularMaterial,in:Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.2)).allowsHitTesting(false))
        } else if let placement = studio.chosen,studio.canTransform {
            VStack(alignment:.leading,spacing:8) {
                if let caution = studio.warnings[placement.id] {
                    Label(caution,systemImage:"exclamationmark.triangle.fill").font(.callout)
                        .foregroundStyle(.orange).padding(.horizontal,14).padding(.vertical,7).floatingSurface()
                }
                HStack(spacing:2) {
                    Button {studio.inspectorTab = .placement; studio.panel = .properties} label: {
                        Label(placement.item.displayTitle,systemImage:placement.item.icon)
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
            layoutMenu
            Button(L10n.text("새 배치안"),systemImage:"plus") {starting = true}
                .help(L10n.text("새 배치안"))
                .disabled(!studio.canStartDesign)
                .popover(isPresented:$starting,arrowEdge:.bottom) {StartDesign(studio:studio)}
        }
        if #available(macOS 26.0,*) {
            ToolbarItem(placement:.principal) {cameraChoice}
                .sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItem(placement:.principal) {cameraChoice}
        }
        ToolbarItemGroup(placement:.primaryAction) {
            Button(L10n.text("실행 취소"),systemImage:"arrow.uturn.backward") {studio.undo()}
                .disabled(studio.undoStack.isEmpty || !studio.editing).help(L10n.text("실행 취소"))
            Button(L10n.text("다시 실행"),systemImage:"arrow.uturn.forward") {studio.undo(true)}
                .disabled(studio.redoStack.isEmpty || !studio.editing).help(L10n.text("다시 실행"))
            Button(L10n.text("속성 보기"),systemImage:"sidebar.right") {studio.togglePanel(.properties)}
                .help(L10n.text("속성 보기"))
        }
        ToolbarItem(placement:.primaryAction) {
            Menu(L10n.text("공유 및 내보내기"),systemImage:"square.and.arrow.up") {
                Button(AIText.mirror,systemImage:"rectangle.on.rectangle") {studio.showAI(.mirror)}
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
            Section((studio.space?.name ?? "") + " · " + L10n.text("배치안")) {
                ForEach(Array((studio.space?.designs ?? []).enumerated()),id:\.element.id) { n,d in
                    Button {studio.changeDesign(n)} label: {
                        Label(d.displayName,systemImage:studio.layer == .edit && studio.space?.active == n ? "checkmark" : "square.stack")
                    }
                }
            }
            Divider()
            Button(L10n.text("새 배치안…"),systemImage:"plus") {starting = true}
                .disabled(!studio.canStartDesign)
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
            Label(studio.layoutTitle,systemImage:studio.layer == .original ? "lock" : studio.layer == .empty ? "square.dashed" : "square.stack")
                .labelStyle(.titleAndIcon).lineLimit(1).truncationMode(.middle).frame(maxWidth:148)
        }.menuIndicator(.visible)
            .accessibilityIdentifier("layout.menu")
            .help(L10n.text("현재 배치, 빈집, 저장한 배치안 전환"))
    }
}
