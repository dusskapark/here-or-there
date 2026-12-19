import SwiftUI
import AVFoundation
import UniformTypeIdentifiers

@main
struct SpatialCaptureApp: App {
    init() {
        FirebaseUsage.connect()
        UsageAnalytics.track(.appOpen)
    }

    var body: some Scene {
        WindowGroup {
            ProjectLibrary()
                .preferredColorScheme(.light)
                .tint(.captureBlue)
        }
    }
}

extension Color {
    static let captureBlue = Color(red: 0.045, green: 0.33, blue: 0.98)
    static let paper = Color(red: 0.949, green: 0.958, blue: 0.977)
    static let ink = Color(red: 0.06, green: 0.09, blue: 0.155)
}

struct ProjectView: View {
    let store: CaptureStore
    @Environment(\.scenePhase) private var phase
    @State private var project: Project

    @Binding private var modelRoute: ModelRoute?

    init(project: Project, store: CaptureStore, modelRoute: Binding<ModelRoute?>) {
        _modelRoute = modelRoute
        self.store = store
        _project = State(initialValue: project)
    }

    @State private var capture: CaptureCoordinator?
    @State private var automatic = true
    @State private var useDepth = CaptureEngine.supportsDepth
    @State private var issue: String?
    @State private var permissionDenied = false
    @State private var reviewing = false
    @State private var importer = false
    @State private var showTips = false
    @State private var waiting = false
    @State private var preview = false
    @State private var deletion: CaptureDeletionScope?
    @State private var reloadFailed = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 19) {
                if reloadFailed {
                    ContentUnavailableView(L10n.text("공간을 다시 열어 주세요"), systemImage: "arrow.clockwise",
                                           description: Text(L10n.text("최신 촬영 목록을 불러오지 못했습니다. 내 공간으로 돌아가 다시 열어 주세요.")))
                } else {
                    heading
                    floorPlan
                    settings
                    if !project.shots.isEmpty || !project.notes.isEmpty || !project.roomPlans.isEmpty {
                        Button { reviewing = true } label: {
                            Label(L10n.text("사진 {0}장 검토 및 내보내기", project.shots.count), systemImage: "photo.stack")
                                .font(.headline).frame(maxWidth: .infinity, minHeight: 48)
                        }
                    }
                }
            }
            .padding(.horizontal, 21).padding(.vertical, 10)
        }
        .background(Color.paper.ignoresSafeArea())
        .safeAreaInset(edge: .bottom) {
            Button {
                Task { await begin() }
            } label: {
                Label(project.shots.isEmpty ? L10n.text("촬영 시작") : L10n.text("추가 촬영"), systemImage: "camera.fill")
                    .font(.headline).frame(maxWidth: .infinity).frame(height: 44)
            }
            .buttonStyle(PrimaryStyle())
            .padding(.horizontal, 20).padding(.vertical, 8)

            .disabled(waiting || reloadFailed || deletion != nil || modelRoute != nil)
            .accessibilityIdentifier("capture.start")
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text(L10n.text("촬영 준비")).font(.headline)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button(L10n.text("촬영 안내"), systemImage: "questionmark.circle") { showTips = true }
                    Divider()
                    Button(L10n.text("이 공간의 촬영 데이터 삭제"), systemImage: "trash", role: .destructive) {
                        deletion = .space(project.id, project.name)
                    }
                    .disabled(capture != nil || waiting || reviewing || deletion != nil || reloadFailed)
                } label: { Label(L10n.text("공간 관리"), systemImage: "ellipsis.circle") }
                .accessibilityIdentifier("project.actions")
            }
        }
        .navigationDestination(isPresented: $reviewing) {
            ReviewView(project: $project, store: store)
        }
        .sheet(isPresented: $showTips) { TipsView() }
        .sheet(item: $deletion) { target in
            CaptureDeletionSheet(store: store, scope: target) {
                do {
                    let id = project.id
                    project = try await Task.detached(priority: .userInitiated) { [store] in
                        try store.load(id)
                    }.value
                } catch { reloadFailed = true }
            }
        }
        .sheet(isPresented: $preview) {
            NavigationStack {
                plan.padding()
                    .navigationTitle(L10n.text("평면도")).navigationBarTitleDisplayMode(.inline)
                    .toolbar { Button(L10n.text("닫기")) { preview = false } }
            }
        }
        .fileImporter(isPresented: $importer, allowedContentTypes: [.pdf, .image]) { result in
            do {
                let url = try result.get()
                var copy = project
                copy.mirrored = false
                copy.rotation = 0
                try store.attachBlueprint(url, to: &copy)
                project = copy
            } catch { issue = error.localizedDescription }
        }
        .fullScreenCover(item: $capture, onDismiss: { reviewing = true }) { active in
            LiveCaptureView(capture: active)
        }
        .onChange(of: phase) { _, state in
            if state == .background, let capture, !capture.paused { capture.togglePause() }
        }
        .alert(L10n.text("카메라 사용 권한이 필요해요"), isPresented: $permissionDenied) {
            Button(L10n.text("설정 열기")) {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
            Button(L10n.text("취소"), role: .cancel) {}
        }
        .alert(L10n.text("확인해 주세요"), isPresented: Binding(get: { issue != nil }, set: { if !$0 { issue = nil } })) {
            Button(L10n.text("확인"), role: .cancel) {}
        } message: { Text(issue ?? "") }
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center) {
                Text(project.name).font(.system(size: 33, weight: .bold)).tracking(-0.8).foregroundStyle(Color.ink)
                Spacer(minLength: 4)
                Button(L10n.text("3D 모델"), systemImage: "cube") {
                    modelRoute = ModelRoute(source: .project(project.id, project.name))
                }
                    .font(.subheadline.bold())
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .fixedSize()
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("model.open")
                    .disabled(waiting || capture != nil || deletion != nil)
            }
            HStack(spacing: 8) {
                #if HOT_LOCAL_REFERENCE && !HOT_STORE
                if project.hasReferencePlan { Text(LocalProject.summary).foregroundStyle(.secondary) }
                #endif
                Spacer()
                if CaptureEngine.supportsDepth {
                    Menu {
                        Picker(L10n.text("센서"), selection: $useDepth) {
                            Text(L10n.text("LiDAR + 사진")).tag(true)
                            Text(L10n.text("사진만")).tag(false)
                        }
                    } label: {
                        Label(useDepth ? L10n.text("LiDAR + 사진") : L10n.text("사진 모드"), systemImage: "chevron.down")
                    }
                } else {
                    Label(CaptureEngine.supportsCamera ? L10n.text("사진 모드") : L10n.text("카메라 미지원"), systemImage: "viewfinder")
                        .foregroundStyle(Color.captureBlue)
                }
            }.font(.subheadline.weight(.medium))
        }
    }

    private var plan: some View {
        BlueprintView(file: project.blueprint.map { store.url($0, in: project) },
                      mirrored: project.mirrored, rotation: project.rotation, hasReferencePlan: project.hasReferencePlan)
    }

    private var floorPlan: some View {
        VStack(spacing: 10) {
            HStack {
                Text(project.blueprint != nil ? L10n.text("내 평면도") : project.hasReferencePlan ? L10n.text("참고 배치도 · 실측 전") : L10n.text("평면도 선택 사항"))
                    .font(.footnote.bold()).foregroundStyle(.secondary)
                Spacer()
                Menu {
                    Button(L10n.text("PDF 또는 이미지 가져오기"), systemImage: "doc.badge.plus") { importer = true }
                    if project.blueprint != nil || project.hasReferencePlan {
                        Button(L10n.text("좌우 반전"), systemImage: "arrow.left.and.right.righttriangle.left.righttriangle.right") {
                            project.mirrored.toggle(); persist()
                        }
                        Button(L10n.text("오른쪽으로 회전"), systemImage: "rotate.right") {
                            project.rotation = (project.rotation + 90) % 360; persist()
                        }
                    }
                } label: {
                    Label(L10n.text("평면도"), systemImage: "slider.horizontal.3").font(.subheadline.bold()).frame(minHeight: 32)
                }
            }
            Button {
                if project.blueprint != nil || project.hasReferencePlan { preview = true } else { importer = true }
            } label: {
                plan.frame(maxWidth: .infinity).frame(height: project.hasReferencePlan || project.blueprint != nil ? 208 : 104)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(project.blueprint != nil || project.hasReferencePlan ? L10n.text("평면도 크게 보기") : L10n.text("평면도 가져오기"))
            if project.mirrored || project.rotation != 0 {
                HStack {
                    if project.mirrored { Label(L10n.text("좌우 반전"), systemImage: "checkmark.circle.fill") }
                    if project.rotation != 0 { Text("\(project.rotation)°") }
                    Spacer()
                }.font(.caption.weight(.semibold)).foregroundStyle(Color.captureBlue)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(.white, in: RoundedRectangle(cornerRadius: 22))
    }

    private var settings: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L10n.text("촬영 시간")).font(.headline)
            Picker(L10n.text("촬영 시간"), selection: $project.minutes) {
                ForEach([5, 10, 15, 0], id: \.self) { minutes in
                    Text(minutes == 0 ? L10n.text("자유") : L10n.text("{0}분", minutes)).tag(minutes)
                }
            }
            .pickerStyle(.segmented)
            .onChange(of: project.minutes) { _, _ in persist() }
            VStack(spacing: 0) {
                HStack {
                    Label(L10n.text("공간 자동 인식"), systemImage: "viewfinder")
                    Spacer()
                    Text(L10n.text("연속 스캔")).font(.subheadline).foregroundStyle(Color.captureBlue)
                }.frame(minHeight: 50)
                Divider()
                Toggle(isOn: $automatic) {
                    Label(L10n.text("자동 촬영"), systemImage: "camera.metering.center.weighted")
                }.frame(minHeight: 54)
            }
            .font(.body.weight(.medium)).padding(.horizontal, 16)
            .background(.white, in: RoundedRectangle(cornerRadius: 20))
            Text(L10n.text("어디서든 시작하세요. 이동하면 방 이름을 자동으로 추정해요. 시간이 지나도 촬영을 계속할 수 있어요."))
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func persist() {
        do { try store.save(project) } catch { issue = error.localizedDescription }
    }

    @MainActor private func begin() async {
        guard !waiting else { return }
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-CapturePreview") {
            presentCapture()
            return
        }
        #endif
        guard CaptureEngine.supportsCamera else {
            issue = L10n.text("카메라와 공간 추적은 지원되는 iPhone 또는 iPad에서 사용할 수 있습니다.")
            return
        }
        waiting = true
        defer { waiting = false }
        guard await AVCaptureDevice.requestAccess(for: .video) else { permissionDenied = true; return }
        do {
            let home = URL(fileURLWithPath: NSHomeDirectory())
            if let bytes = try home.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity,
               bytes < 200_000_000 {
                issue = L10n.text("저장 공간이 부족해요. 200MB 이상 확보해 주세요.")
                return
            }
            try store.save(project)
        } catch { issue = error.localizedDescription; return }
        presentCapture()
    }

    @MainActor private func presentCapture() {
        capture = CaptureCoordinator(project: project, store: store, useDepth: useDepth, automatic: automatic) { finished, warning in
            project = finished
            capture = nil
            if let warning { issue = warning }
        }
    }
}

struct PrimaryStyle: ButtonStyle {
    @ViewBuilder func makeBody(configuration: Configuration) -> some View {
        let label = configuration.label.foregroundStyle(.white).padding(.vertical, 5)
            .opacity(configuration.isPressed ? 0.7 : 1)
        if #available(iOS 26, *) {
            label.glassEffect(.regular.tint(Color.captureBlue).interactive(), in: Capsule())
        } else { label.background(Color.captureBlue, in: Capsule()) }
    }
}
