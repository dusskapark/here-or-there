import SwiftUI
import UniformTypeIdentifiers
import Metal

extension AIHomeSheet {
    var home: some View {
        VStack(alignment:.leading,spacing:0) {
            Text(text("iPhone 촬영본으로 시작하거나 예제 거실에서 가구를 배치해 보세요.",
                      "Start with an iPhone scan or try placing furniture in a sample room."))
                .foregroundStyle(.secondary).padding(.bottom,16)
            if let sampleURL {
                AIExample(url:sampleURL) {edit(sampleURL)} chat:{go(.work(.sample))}
                    .frame(height:212).padding(.bottom,12)
            }
            actionRow(icon:"iphone.gen3",color:.cyan,
                      title:text("iPhone 촬영본으로 만들기","Build from an iPhone scan"),
                      detail:text("AirDrop으로 받은 ZIP에서 3D 모델을 만듭니다.","Turn the ZIP you received via AirDrop into a 3D model.")) {
                go(.work(.capture))
            }
            Divider().padding(.leading,56)
            if studio.space != nil {
                actionRow(icon:"square.3.layers.3d",color:.orange,
                          title:text("현재 배치 검토하기","Review this layout"),
                          detail:text("지금 보이는 집과 가구를 사본으로 저장하고 AI에서 엽니다.",
                                      "Save a copy of the visible room and furniture for your AI chat.")) {
                    go(.work(.current))
                }
            } else {
                actionRow(icon:"square.and.arrow.down",color:.orange,title:text("3D 파일 열기","Open a 3D file"),
                          detail:text("이 Mac의 GLB 모델을 바로 편집합니다.","Edit a GLB on this Mac.")) { importGLB() }
            }
            Spacer(minLength:4)
            HStack(spacing:8) {
                Image(systemName:"lock").foregroundStyle(.secondary)
                Text(text("원본 사진은 이 Mac에 보관됩니다.","Original photos stay on this Mac.")).foregroundStyle(.secondary)
                Spacer()
                Button(text("AI 연결 방법","Set up AI")) {go(.connection(host))}.buttonStyle(.link)
            }.font(.callout)
        }
    }

    func actionRow(icon:String,color:Color,title:String,detail:String,action:@escaping ()->Void) -> some View {
        Button(action:action) {
            HStack(spacing:14) {
                Image(systemName:icon).font(.system(size:22,weight:.medium)).foregroundStyle(color)
                    .frame(width:42,height:42).background(color.opacity(0.10),in:.rect(cornerRadius:13))
                VStack(alignment:.leading,spacing:5) {
                    Text(title).font(.system(size:15,weight:.semibold))
                    Text(detail).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                }
                Spacer()
                Image(systemName:"chevron.right").foregroundStyle(.secondary).padding(.trailing,6)
            }.frame(maxWidth:.infinity,minHeight:70,alignment:.leading).contentShape(Rectangle())
        }.buttonStyle(AIRowStyle())
    }

    @ViewBuilder func workflow(_ task:Work) -> some View {
        let current = task == .current
        #if HOT_STORE
        let ready = ai.live(host) && ai.access && ai.service.running
        #else
        let ready = ai.status[host]?.isReady == true && ai.access && ai.service.running
        #endif
        let request:AIRequest? = current ? prepared.map{.preview($0.id)} : task == .sample ? .sample : .capture
        VStack(alignment:.leading,spacing:18) {
            if current {
                Text(studio.layoutTitle).font(.title3.weight(.medium)).lineLimit(1)
                Text(text("보이는 구조와 가구만 이 Mac에 복사합니다. 사진과 다른 배치안은 제외됩니다.",
                          "Only the visible structure and furniture are copied on this Mac. Photos and other layouts stay out of the copy."))
                    .foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            } else if task == .capture {
                Text(text("카메라로 측정한 벽과 가구를 바탕으로 3D 초안을 만듭니다.",
                          "Create a 3D draft from the walls and furniture measured by your iPhone."))
                    .foregroundStyle(.secondary)
            } else {
                Text(text("개인 촬영본 없이 가상 거실로 연결을 확인합니다.",
                          "Try the connection with a furnished room, without using your own files."))
                    .foregroundStyle(.secondary)
            }
            hostPicker
            if task == .capture {
                line("1",text("새 대화에서 요청 보내기","Send the request in a new chat"),
                     host == .codex ? text("Codex에서 초안을 확인한 후 전송하세요.","Review the draft in Codex, then send it.")
                        : text("아래 명령을 복사해 Claude Code에서 실행하세요.","Copy the command below and run it in Claude Code."))
                line("2",text("파일 선택 창에서 ZIP 고르기","Choose a ZIP in the file picker"),
                     text("채팅에 첨부할 필요가 없습니다. RoomPlan 측정값이 있어야 합니다.",
                          "Choose a scan with RoomPlan measurements. No chat attachment needed."))
                line("3",text("이 Mac에서 결과 확인하기","See the result on this Mac"),
                     text("모든 구간을 처리합니다. 사진으로 위치를 확인해 합친 공간이나 구간별 초안을 ‘저장한 모델’에서 여세요.",
                          "Find all sections in Saved models, combined when photo alignment is verified or as individual drafts."))
            } else if current {
                line("1",text("사본 준비","Save a local copy"),
                     prepared == nil ? text("원본과 연결되지 않는 새 사본을 만듭니다.","Create a separate copy of this layout.")
                                     : text("저장 완료 · \(prepared!.id.uuidString.prefix(8))","Saved · \(prepared!.id.uuidString.prefix(8))"))
                line("2",text("선택한 대화에서 검토","Review in a new chat"),
                     text("요청문에는 작업 ID가 들어갑니다. 대화 안에서 3D 카드를 요청하면 모델 데이터가 AI 앱에 전달됩니다.",
                          "The prompt includes the local job ID. Requesting an in-chat 3D card shares geometry with the AI app."))
                if let prepared {
                    HStack {
                        Button(text("로컬 미리보기","Local preview"),systemImage:"eye") {openPreview(prepared.id, plan:studio.plan)}.studioButton()
                        Button(text("폴더 열기","Show folder"),systemImage:"folder") {open(prepared.folder)}.studioButton()
                    }.studioGroup()
                }
            } else {
                line("1",text("예제 요청 보내기","Request a sample"),
                     text("대화에서 예제 거실을 만들어 달라는 요청을 확인한 뒤 전송하세요.",
                          "Review and send the request to make a sample living room."))
                line("2",text("3D로 확인하기","Explore in 3D"),
                     text("대화 카드가 지원되지 않으면 같은 Mac의 브라우저에서 열립니다.",
                          "If the chat cannot display a card, use the local browser preview on this Mac."))
            }
            Spacer(minLength:0)
            if let request {
                if ready {
                    requestBar(request,for:host)
                } else {
                    HStack {
                        Text(!ai.access || !ai.service.running ? text("로컬 MCP 서버를 켜세요.","Start the local MCP server.")
                                 : ai.label(host)).foregroundStyle(.secondary).lineLimit(2)
                        Spacer()
                        Button(!ai.access || !ai.service.running ? text("서버 설정","Server settings") : text("연결 설정","Set up connection")) {
                            setup(!ai.access || !ai.service.running ? .server : .connection(host),from:task)
                        }.controlSize(.large).studioButton(prominent:true)
                    }
                }
            } else {
                HStack {
                    if working { ProgressView().controlSize(.small) }
                    Spacer()
                    Button(text("이 Mac에 사본 저장","Save a local copy"),systemImage:"square.on.square") { prepare() }
                        .controlSize(.large).studioButton(prominent:true).disabled(working)
                }
            }
        }
    }

    var hostPicker: some View {
        HStack(spacing:10) {
            Menu {
                ForEach(PluginHost.allCases,id:\.self) { target in
                    Button { ai.preferredHost = target } label: {
                        Label(target.title,systemImage:host == target ? "checkmark" : target.symbol)
                    }
                }
            } label: {Label(host.title,systemImage:host.symbol)}
                .fixedSize().controlSize(.large)
            Spacer()
            Text(ai.label(host)).foregroundStyle(ai.status[host]?.isReady == true ? Color.mint : .secondary)
        }.padding(.vertical,9).padding(.horizontal,12).background(.white.opacity(0.055),in:.rect(cornerRadius:13))
    }

    func line(_ index:String,_ title:String,_ detail:String) -> some View {
        HStack(alignment:.top,spacing:14) {
            Text(index).font(.body.weight(.semibold)).foregroundStyle(.primary)
                .frame(width:26,height:26).background(.white.opacity(0.1),in:Circle())
            VStack(alignment:.leading,spacing:4) {
                Text(title).font(.system(size:14,weight:.semibold))
                Text(detail).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            }
        }
    }

    func requestBar(_ request: AIRequest,for target:PluginHost) -> some View {
        HStack {
            Spacer(minLength:0)
            if target == .codex {
                Button(text("요청문 복사","Copy prompt"),systemImage:"doc.on.doc") {copy(request.codex)}.studioButton()
                Button(text("Codex에서 초안 열기","Open draft in Codex"),systemImage:"arrow.up.forward") {
                    if let url = request.draftURL {open(url)}
                }.studioButton(prominent:true)
            } else {
                Button(text("Claude Code 명령 복사","Copy Claude Code command"),systemImage:"doc.on.doc") {
                    copy(request.claude)
                }.studioButton(prominent:true)
            }
        }.controlSize(.large).studioGroup()
    }

    var savedModels: some View {
        VStack(alignment:.leading,spacing:15) {
            HStack {
                Text(text("편집하면 새 공간이 생깁니다. 측정 구간은 촬영 ZIP의 사진도 연결합니다.",
                          "Edit creates a new space and links photos from the original scan ZIP.")).foregroundStyle(.secondary)
                Spacer()
                Button(text("새로고침","Refresh"),systemImage:"arrow.clockwise") {refresh()}
                    .labelStyle(.iconOnly).photoControl()
                Button(text("폴더 열기","Show folder"),systemImage:"folder") {
                    do {
                        try LocalModelJob.checkFolder(LocalModelJob.root,create:true)
                        open(LocalModelJob.root)
                    } catch {failure = error.localizedDescription}
                }.studioButton()
            }
            if jobs.isEmpty {
                ContentUnavailableView {
                    Label(text("아직 모델이 없습니다","No saved models yet"),systemImage:"cube.transparent")
                } description:{
                    Text(text("촬영본으로 만든 모델과 배치 사본이 여기에 표시됩니다.",
                              "Models created from captures and copies of layouts will appear here."))
                } actions:{
                    Button(text("새 작업","New project")) {go(.home)}.studioButton(prominent:true)
                }
            } else {
                ScrollView {
                    LazyVStack(spacing:0) {
                        ForEach(LocalModelJob.rows(jobs)) { row in
                            let job = row.job
                            if let group = row.batch {
                                HStack {
                                    Label(text("같은 촬영본","Same capture"),systemImage:"square.stack.3d.up")
                                    Spacer()
                                    Button(text("\(group.count)개 구간 모두 열기","Open all \(group.count) sections")) {
                                        edit(group)
                                    }.studioButton(prominent:true)
                                }.padding(10).background(.quaternary,in:.rect(cornerRadius:12))
                            }
                            HStack(spacing:12) {
                                Image(systemName:"cube").font(.title2).foregroundStyle(.secondary)
                                VStack(alignment:.leading,spacing:5) {
                                    Text(job.label).font(.headline)
                                    if let note = job.reviewNote {
                                        Text(note).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                                    }
                                    Text(job.date.formatted(date:.abbreviated,time:.shortened) + " · " + job.id.uuidString.prefix(8))
                                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer(minLength:0)
                                Button(text("미리보기","Preview")) {openPreview(job.id)}.studioButton()
                                    .disabled(!LocalModelJob.regular(job.preview))
                                Button(text("편집","Edit")) {
                                    if job.receipt?.kind == "zip" {edit([job])} else {edit(job.model)}
                                }.studioButton(prominent:true)
                                Menu {
                                    if job.receipt?.kind == "zip" {
                                        Button(text("사진 없이 GLB만 열기","Open GLB without photos")) {edit(job.model)}
                                    }
                                    Button(text("작업 ID 복사","Copy job ID")) {copy(job.id.uuidString)}
                                    Button(text("폴더 열기","Show folder")) {open(job.folder)}
                                } label:{Image(systemName:"ellipsis.circle").font(.title3)}
                                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                                    .accessibilityLabel(text("모델 작업","More actions"))
                            }.frame(height:69).padding(.horizontal,5)
                            Divider()
                        }
                    }
                }
            }
            Button(text("다른 GLB 열기…","Open another GLB…"),systemImage:"square.and.arrow.down") {importGLB()}
                .controlSize(.large).studioButton()
        }
    }

    // Build the page from the saved GLB with today's viewer. Never overwrite
    // an older project's Preview.html. Static files also work with MCP off.
    func openPreview(_ id:UUID, plan:Bool = false) {
        let file = LocalModelJob.root.appendingPathComponent(id.uuidString + "/Preview.html")
        guard ai.access, ai.service.running else { open(file);return }
        guard !ai.service.busy else {return}
        Task {
            do {
                let url = try await ai.service.preview(id,plan:plan)
                guard ai.access, ai.service.running else {return}
                open(url)
            } catch is CancellationError {return}
            catch {
                failure = text("실시간 미리보기를 열 수 없습니다. 폴더에서 Preview.html을 열어 오프라인으로 보세요.",
                               "Live preview failed. Open Preview.html in the model folder to view it offline.")
            }
        }
    }

    func importGLB() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension:"glb") ?? .data]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {edit(url)}
    }

    func prepare() {
        working = true
        Task {
            defer { working = false }
            do {
                let layout = try LayoutPreview(parts:studio.exportParts,plan:studio.plan,floorY:studio.floorY)
                prepared = try await Task.detached(priority:.userInitiated) {
                    try LocalModelJob.prepare(layout)
                }.value
                refresh()
            } catch {failure = error.localizedDescription}
        }
    }
}

private struct AIRowStyle: ButtonStyle {
    @State private var hovered = false
    func makeBody(configuration:Configuration) -> some View {
        configuration.label.padding(.horizontal,8)
            .background(.white.opacity(configuration.isPressed ? 0.12 : hovered ? 0.06 : 0),in:.rect(cornerRadius:12))
            .onHover { hovered = $0 }
    }
}

/// The sheet can animate in before an MTKView gets its first drawable. Render
/// the small sample offscreen so the first image survives window transitions.
/// Reuse the editor's shaders and geometry, with no continuous display loop.
private actor SampleRenderer {
    static let shared = SampleRenderer()
    private var cached: (URL,StudioRenderer)?

    func image(_ url:URL, offset:CGSize) throws -> CGImage {
        try Task.checkCancellation()
        if cached?.0 != url {
            guard let device = MTLCreateSystemDefaultDevice() else {throw StudioFailure.unavailable}
            let renderer = try StudioRenderer(device:device)
            renderer.backdrop = .graphite
            let meshes = try SceneGeometry.loadGLB(StudioDisk.read(url,maximum:2<<20))
            try renderer.update(meshes.map {DrawPart(mesh:$0)},refit:true)
            cached = (url,renderer)
        }
        guard let renderer = cached?.1 else {throw StudioFailure.unavailable}
        renderer.camera.zoom = 1.08
        renderer.camera.yaw = StudioCamera().yaw - Float(offset.width)*0.008
        renderer.camera.elevation = min(1.56,max(0.16,StudioCamera().elevation + Float(offset.height)*0.008))
        try Task.checkCancellation()
        let frame = try renderer.image(size:CGSize(width:612,height:424))
        guard let pixels = frame.cgImage(forProposedRect:nil,context:nil,hints:nil) else {throw StudioFailure.render}
        return pixels
    }
}

/// Real interactive geometry from the bundled synthetic GLB. No plugin, data
/// access or account is required, including while the MCP switch is off.
private struct AIExample: View {
    let url:URL
    var edit:()->Void
    var chat:()->Void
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
                .accessibilityLabel(text("가상 거실 · 드래그하여 회전","Sample room. Drag to rotate."))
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
                Button(text("AI로 예제 열기","Try in chat")) { chat() }.buttonStyle(.link).font(.callout)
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
