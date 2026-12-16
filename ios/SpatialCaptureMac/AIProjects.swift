import SwiftUI
import Metal

/// Only actions for the open space belong here. Connection setup lives in Settings.
struct SpaceActionsPanel: View {
    @Bindable var studio: Studio
    @Environment(\.openSettings) private var openSettings
    @State private var chosenClient: PluginHost?
    @State private var copied = false
    @State private var session = UUID()
    @AppStorage("studio.ai.language") private var language = L10n.language
    private let text = AIText.pick
    private var ai: AIControl { studio.ai }
    private var host: PluginHost { chosenClient ?? ai.preferredHost }
    private var reviewing: Bool { studio.aiAction == .refine }
    private var photos: Bool { ai.photoClients.contains(host) }
    private var ready: Bool { ai.access && ai.service.running }

    var body: some View {
        VStack(spacing:0) {
            HStack {
                Text(AIText.assistant).font(.headline).accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("studio.ai")
                Spacer()
                ClosePanelButton(studio:studio)
            }.padding(.horizontal,18).padding(.vertical,14)
            Divider()
            ScrollView {
                VStack(alignment:.leading,spacing:18) {
                    Label(studio.space?.name ?? studio.layoutTitle,systemImage:"house")
                        .lineLimit(2).font(.headline)
                    if studio.hasCapture {
                        GlassChoice(title:AIText.assistant, selection:$studio.aiAction,
                                    options:[(.refine,photos ? text("가구 보완","Furniture") : text("측정값","Measurements"),""),
                                             (.mirror,text("미러링","Mirror"),"")],
                                    height:35,typeSize:13)
                            .disabled(studio.preparingProject)
                    }
                    instructions
                    Divider()
                    Picker(text("AI 앱","AI app"),selection:Binding(get:{host},set:{chosenClient = $0})) {
                        ForEach(PluginHost.allCases,id:\.self) { target in
                            Text(target.title).tag(target)
                        }
                    }.disabled(studio.preparingProject)
                    if reviewing {
                        VStack(alignment:.leading,spacing:8) {
                            Label(photos ? text("축소 사진과 측정값 공유","Reduced photos and measurements")
                                         : text("측정 요약만 공유","Measurements only"),
                                  systemImage:photos ? "photo" : "lock")
                                .font(.callout.weight(.medium))
                            Text(photos
                                 ? text("선택한 AI가 실내와 사람이 보일 수 있는 축소 사진을 서버에서 처리할 수 있습니다. 원본은 Mac에 남습니다.",
                                        "This AI may process reduced photos of people and interiors on its servers. Originals stay on your Mac.")
                                 : text("가구를 보완하려면 설정에서 이 앱과의 사진 공유를 켜세요.",
                                        "To refine furniture, enable photo sharing for this app in Settings."))
                            Text(text("이 공간에 대한 접근은 1시간 후 만료됩니다. 새 요청문을 만들면 같은 AI의 이전 요청문은 만료됩니다.",
                                      "Access lasts one hour. A new prompt replaces the previous one for this AI app."))
                        }.font(.callout).foregroundStyle(.primary.opacity(0.8)).fixedSize(horizontal:false,vertical:true)
                    }
                    if !ready {
                        Label(text("설정에서 MCP 서버를 켜세요.","Turn on the MCP server in Settings."),systemImage:"power")
                            .font(.callout)
                    } else if studio.preparingProject {
                        ProgressView(text("요청문 준비 중…","Preparing prompt…")).controlSize(.small)
                    } else {
                        VStack(spacing:10) {
                            if host == .codex {
                                Button(text("Codex에서 초안 열기","Open Draft in Codex")) { request(draft:true) }
                                    .studioButton(prominent:true)
                            }
                            Button(copied ? text("복사했습니다","Copied") : text("요청문 복사","Copy Prompt"),
                                   systemImage:copied ? "checkmark" : "doc.on.doc") { request(draft:false) }
                                .studioButton(prominent:host != .codex)
                                .accessibilityIdentifier("studio.ai.copy")
                        }.controlSize(.large).frame(maxWidth:.infinity)
                    }
                }.padding(18)
            }
            Divider()
            Button(text("AI 연결 및 공유 설정…","AI & Sharing Settings…"),systemImage:"gearshape") {
                studio.inspectedHost = host
                studio.settingsPath = []
                openSettings()
            }.buttonStyle(.link).padding(14)
        }
        .onChange(of:studio.aiAction) { copied = false }
        .onChange(of:host) { copied = false }
        .onChange(of:language) { copied = false }
        .onChange(of:photos) { copied = false }
        .onDisappear { session = UUID() }
        .task(id:copied) {
            guard copied else {return}
            try? await Task.sleep(for:.seconds(2))
            if !Task.isCancelled {copied = false}
        }
    }

    private var taskDescription: String {
        if !reviewing {
            return text("AI 앱에 요청문을 보내면 대화 옆에 현재 배치가 실시간으로 표시됩니다. Mac 편집기를 열어 두세요.",
                        "Send the prompt to show this layout live beside your AI chat. Keep the editor open on this Mac.")
        }
        if !photos {
            return text("AI 앱에 요청문을 보내면 촬영한 공간의 측정값을 요약해 줍니다. 사진은 공유하지 않습니다.",
                        "Send the prompt to get a summary of the scan measurements. No photos are shared.")
        }
        return text("AI 앱에 요청문을 보내면 촬영 사진을 바탕으로 가구를 보완합니다. 새 사본은 ‘복원 결과’에서 열 수 있습니다.",
                    "Send the prompt to let your AI app refine furniture using scan photos. Open the new copy in Scan Results.")
    }

    private var instructions: some View {
        VStack(alignment:.leading,spacing:7) {
            Text(reviewing ? (photos ? AIText.refine : text("측정값 확인","Check Measurements")) : AIText.mirror)
                .font(.title3.weight(.semibold))
            Text(taskDescription)
                .foregroundStyle(.primary.opacity(0.8)).fixedSize(horizontal:false,vertical:true)
            if reviewing && photos {
                Button(AIText.results,systemImage:"square.stack.3d.up") {studio.panel = .results}
                    .buttonStyle(.link)
            }
        }
    }

    private func request(draft:Bool) {
        guard ready, !studio.preparingProject, let space = studio.space?.id else {return}
        let target = host
        if !reviewing {deliver(.mirror,to:target,draft:draft);return}
        guard studio.hasCapture else {return}
        let source = CapturePhotos.original(studio.photoDirectory)
        let client = target.projectHost, include = photos, started = session
        studio.preparingProject = true
        Task { @MainActor in
            defer {studio.preparingProject = false}
            do {
                let ticket = try await Task.detached(priority:.userInitiated) {
                    try ModelStore().prepareProject(source,host:client,includePhotos:include)
                }.value
                if let job = ticket.job { studio.followReconstruction(job) }
                // A non-modal panel can disappear or switch spaces while the ZIP is being read.
                guard started == session, studio.space?.id == space, studio.panel == .assistant, reviewing,
                      ai.access, host == target, photos == include,
                      MCPAccess.sharedProject(ticket.id,client:client) != nil else {
                    MCPAccess.discardProject(ticket)
                    return
                }
                deliver(.project(ticket.id),to:target,draft:draft)
            } catch {
                if started == session && studio.space?.id == space && studio.panel == .assistant {
                    studio.error = text("촬영 원본 연결과 진행 중인 복원을 확인하세요.",
                                        "Check the linked scan and any reconstruction in progress.")
                }
            }
        }
    }

    private func deliver(_ request:AIRequest,to target:PluginHost,draft:Bool) {
        if draft, target == .codex, let url = request.draftURL, NSWorkspace.shared.open(url) {return}
        NSPasteboard.general.clearContents()
        copied = NSPasteboard.general.setString(target == .codex ? request.codex : request.claude,forType:.string)
        if !copied {studio.error = text("요청문을 복사하지 못했습니다.","Couldn’t copy the prompt.")}
        else if draft {studio.toast(text("초안을 열 수 없어 요청문을 복사했습니다.","Couldn’t open the draft. Prompt copied instead."))}
    }
}

struct StudioWelcome: View {
    let studio: Studio
    private let text = AIText.pick
    var body: some View {
        GeometryReader { geometry in
            let buttons = geometry.size.width < 355 ? AnyLayout(VStackLayout(alignment:.leading)) : AnyLayout(HStackLayout())
            ScrollView {
                VStack(alignment:.leading,spacing:20) {
                    Text(text("공간 열기","Open a Space")).font(.largeTitle.bold())
                    Text(text("iPhone 촬영 ZIP이나 이 Mac에 저장한 프로젝트, 3D 파일을 열어 보세요.",
                              "Open a scan ZIP from iPhone, a saved project or a 3D file."))
                        .foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                    buttons {
                        Button(text("파일 열기…","Open File…"),systemImage:"folder") {studio.openPanel()}.studioButton(prominent:true)
                        Button(L10n.text("새 공간"),systemImage:"plus") {studio.sheet = .room}.studioButton()
                    }.controlSize(.large)
                    Button(AIText.results,systemImage:"square.stack.3d.up") {studio.togglePanel(.results)}
                        .buttonStyle(.link)
                    if let url = AIText.sampleURL {
                        Divider()
                        if geometry.size.width >= 590 {
                            AIExample(url:url) {Task {await studio.open(url)}}.frame(height:212)
                        } else {
                            Button(AIText.example,systemImage:"sofa") {Task {await studio.open(url)}}
                                .studioButton().controlSize(.large)
                        }
                    }
                }.frame(maxWidth:570,alignment:.leading).padding(24)
                    .frame(maxWidth:.infinity,minHeight:geometry.size.height)
            }
        }
    }
}
/// Offscreen rendering keeps library previews independent of the live editor and mirror.
private actor SampleRenderer {
    static let shared = SampleRenderer()
    private var cached: (URL,StudioRenderer)?

    func image(_ url:URL, offset:CGSize, thumbnail:Bool = false) throws -> CGImage {
        try Task.checkCancellation()
        if thumbnail || cached?.0 != url {
            guard let device = MTLCreateSystemDefaultDevice() else {throw StudioFailure.unavailable}
            let renderer = try cached?.1 ?? StudioRenderer(device:device)
            renderer.backdrop = .graphite
            let meshes = try SceneGeometry.loadGLB(StudioDisk.read(url,maximum:thumbnail ? 64<<20 : 2<<20))
            try renderer.update(meshes.map {DrawPart(mesh:$0)},refit:true)
            cached = (url,renderer)
        }
        guard let renderer = cached?.1 else {throw StudioFailure.unavailable}
        defer { if thumbnail {cached = nil} }
        renderer.camera.zoom = thumbnail ? 0.98 : 1.08
        renderer.camera.yaw = StudioCamera().yaw - Float(offset.width)*0.008
        renderer.camera.elevation = min(1.56,max(0.16,StudioCamera().elevation + Float(offset.height)*0.008))
        try Task.checkCancellation()
        let frame = try renderer.image(size:thumbnail ? CGSize(width:660,height:344) : CGSize(width:612,height:424))
        guard let pixels = frame.cgImage(forProposedRect:nil,context:nil,hints:nil) else {throw StudioFailure.render}
        return pixels
    }
}

struct ResultPreview: View {
    let job: LocalModelJob
    @State private var frame: CGImage?
    @State private var unavailable = false
    var body: some View {
        ZStack {
            Color(red:0.15,green:0.145,blue:0.16)
            if let frame {
                Image(decorative:frame,scale:2).resizable().scaledToFit()
            } else if unavailable {
                Image(systemName:"cube.transparent").font(.title).foregroundStyle(.secondary)
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .aspectRatio(660.0/344,contentMode:.fit).accessibilityHidden(true)
        .task(id:job.id) {
            frame = nil; unavailable = false
            do {
                let image = try await SampleRenderer.shared.image(job.model,offset:.zero,thumbnail:true)
                if !Task.isCancelled {frame = image}
            } catch {if !Task.isCancelled {unavailable = true}}
        }
    }
}

/// Real interactive geometry from the bundled synthetic GLB. No plugin, data
/// access or account is required, including while the MCP switch is off.
private struct AIExample: View {
    let url:URL
    var edit:()->Void
    let text = AIText.pick
    @State private var frame:CGImage?
    @State private var offset = CGSize.zero
    @GestureState private var drag = CGSize.zero
    private var angle:CGSize { CGSize(width:offset.width + drag.width,height:offset.height + drag.height) }
    @State private var failed = false
    var body:some View {
        ZStack(alignment:.leading) {
            Color(red:0.15,green:0.145,blue:0.16)
            HStack(spacing:0) {
                Spacer(minLength:0)
                Group {
                    if let frame {
                        Image(decorative:frame,scale:2).resizable().interpolation(.high)
                    } else if !failed {ProgressView().controlSize(.small)}
                }
                .frame(width:306,height:212).contentShape(Rectangle())
                .accessibilityElement(children:.ignore)
                .accessibilityLabel(text("예제 거실 · 드래그하여 회전","Sample room. Drag to rotate."))
                .gesture(DragGesture().updating($drag) { value,state,_ in state = value.translation }
                    .onEnded { value in
                        offset.width += value.translation.width
                        offset.height = min(66,max(-109,offset.height + value.translation.height))
                    })
            }
            VStack(alignment:.leading,spacing:9) {
                Text(text("예제 거실","Sample living room")).font(.system(size:19,weight:.semibold))
                Text(failed ? text("예제를 불러올 수 없습니다.","Sample unavailable.")
                     : text("촬영이나 AI 연결 없이\n가구 배치를 체험해 보세요.",
                            "Try placing furniture without\na scan or an AI connection."))
                    .font(.body).foregroundStyle(.secondary).lineSpacing(2).fixedSize()
                Button(text("편집기로 열기","Open in editor"),systemImage:"arrow.up.right") { edit() }
                    .controlSize(.large).studioButton(prominent:true).padding(.top,7).disabled(failed)
            }.padding(.leading,22)
            VStack {
                Spacer()
                HStack {
                    Spacer()
                    Button(text("시점 초기화","Reset view"),systemImage:"viewfinder") {offset = .zero}
                        .labelStyle(.iconOnly).photoControl().help(text("시점 초기화","Reset view"))
                }
            }.padding(10)
        }
        .clipShape(.rect(cornerRadius:20))
        .overlay(RoundedRectangle(cornerRadius:20).strokeBorder(.white.opacity(0.095)))
        .task(id:angle) {
            do {
                let image = try await SampleRenderer.shared.image(url,offset:angle)
                if !Task.isCancelled {frame = image;failed = false}
            } catch {if !Task.isCancelled {failed = true}}
        }
    }
}

struct AIInstruction: View {
    let index: String
    let title: String
    let detail: String

    init(_ index: String, _ title: String, _ detail: String) {
        self.index = index
        self.title = title
        self.detail = detail
    }

    var body: some View {
        HStack(alignment:.top,spacing:14) {
            Text(index).font(.body.weight(.semibold)).foregroundStyle(.primary)
                .frame(width:26,height:26).background(.secondary.opacity(0.12),in:Circle())
            VStack(alignment:.leading,spacing:4) {
                Text(title).font(.system(size:14,weight:.semibold))
                Text(detail).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            }
        }
    }
}
