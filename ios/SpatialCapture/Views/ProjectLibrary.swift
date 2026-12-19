import SwiftUI

struct ProjectLibrary: View {
    private let store: CaptureStore
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var projects: [ProjectSummary] = []
    @State private var selected: UUID?
    @State private var newID: UUID?
    @State private var creating = false
    @State private var tips = false
    @State private var showingSupport = false
    @State private var sortByName = false
    @State private var error: String?
    @State private var loaded = false
    @State private var deletion: CaptureDeletionScope?
    @State private var formats: [UUID: String] = [:]
    @State private var pickingModel = false
    @State private var modelRoute: ModelRoute?
    @State private var pendingModel: URL?
    @State private var importError: String?

    init() {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if let index = arguments.firstIndex(of: "-LibraryUITest"), arguments.indices.contains(index + 1),
           let id = UUID(uuidString: arguments[index + 1]) {
            let isolated = CaptureStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(id.uuidString))
            // Only legacy UI scenarios request this fixture in their own temporary library.
            if arguments.contains("-LegacyProjectFixture"), (try? isolated.summaries().isEmpty) == true {
                #if HOT_LOCAL_REFERENCE && !HOT_STORE
                if arguments.contains("-LocalProjectFixture") {
                    try? isolated.save(.localReference)
                } else {
                    try? isolated.save(.sampleLayout)
                }
                #else
                try? isolated.save(.sampleLayout)
                #endif
            }
            store = isolated
            return
        }
        #endif
        store = CaptureStore()
    }

    private var rows: [ProjectSummary] {
        sortByName ? projects.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending } : projects
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 18) {
                    if let error {
                        ContentUnavailableView {
                            Label(L10n.text("목록을 열지 못했어요"), systemImage: "folder.badge.questionmark")
                        } description: { Text(error) } actions: {
                            Button(L10n.text("다시 시도")) { Task { await refresh() } }
                        }
                    } else if !loaded {
                        ProgressView(L10n.text("공간 불러오는 중"))
                    } else {
                        ForEach(rows) { summary in
                            ZStack(alignment: .topTrailing) {
                                Button { selected = summary.id } label: {
                                    ProjectCard(project: summary, store: store)
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("project.open." + summary.name)
                                .accessibilityHint(L10n.text("촬영 준비 화면을 엽니다"))
                                .contextMenu {
                                    Button(L10n.text("이 공간의 촬영 데이터 삭제"), systemImage: "trash", role: .destructive) {
                                        deletion = .space(summary.id, summary.name)
                                    }
                                }
                                HStack(spacing: 8) {
                                    if let format = formats[summary.id] {
                                        Button {
                                            modelRoute = ModelRoute(source: .project(summary.id, summary.name))
                                        } label: {
                                            Label(L10n.text("3D 보기"), systemImage: "cube.fill")
                                                .font(.subheadline.bold())
                                                .padding(.horizontal, 15).frame(minHeight: 44)
                                        }
                                        .buttonStyle(PrimaryStyle())
                                        .accessibilityLabel(L10n.text("{0} 3D 보기", summary.name))
                                        .accessibilityValue(format)
                                        .accessibilityIdentifier("project.model." + summary.name)
                                    }
                                    Menu {
                                        Button(L10n.text("촬영 데이터만 삭제"), systemImage: "trash", role: .destructive) {
                                            deletion = .space(summary.id, summary.name)
                                        }
                                    } label: {
                                        Image(systemName: "ellipsis")
                                            .font(.headline).frame(width: 44, height: 44)
                                            .foregroundStyle(Color.ink).background(.regularMaterial, in: Circle())
                                    }
                                    .accessibilityLabel(L10n.text("{0} 공간 관리", summary.name))
                                    .accessibilityIdentifier("project.manage." + summary.name)
                                }
                                .padding(12)
                            }
                        }
                    }
                }
                .padding(.horizontal, 20).padding(.vertical, 12)
            }
            .overlay {
                if loaded && error == nil && projects.isEmpty {
                    ContentUnavailableView(L10n.text("첫 공간을 만들어 보세요"), systemImage: "house",
                        description: Text(L10n.text("새 공간을 추가해 방을 촬영하거나 가구를 배치하세요. 가지고 있는 3D 파일을 먼저 열어도 돼요.")))
                        .accessibilityIdentifier("library.empty")
                }
            }
            .background(Color.paper.ignoresSafeArea())
            .navigationTitle(L10n.text("내 공간"))
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { tips = true } label: { Label(L10n.text("촬영 안내"), systemImage: "questionmark.circle") }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Picker(L10n.text("정렬"), selection: $sortByName) {
                            Text(L10n.text("최근 수정순")).tag(false)
                            Text(L10n.text("이름순")).tag(true)
                        }
                        Divider()
                        Button(L10n.text("개인정보 및 지원"), systemImage: "hand.raised") {
                            showingSupport = true
                        }
                        .accessibilityIdentifier("library.privacy")
                        Divider()
                        Button(L10n.text("모든 공간의 촬영 데이터 삭제"), systemImage: "trash", role: .destructive) {
                            deletion = .all
                        }
                        .disabled(!loaded || projects.isEmpty || error != nil || selected != nil || deletion != nil)
                    } label: { Label(L10n.text("공간 관리"), systemImage: "ellipsis.circle") }
                    .accessibilityIdentifier("library.actions")
                }
            }
            .safeAreaInset(edge: .bottom) {
                let layout = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 12))
                layout {
                    Button { pickingModel = true } label: {
                        Label(L10n.text("3D 파일 열기"), systemImage: "cube")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(ModelLinkButtonStyle())
                    .accessibilityIdentifier("library.model")
                    .disabled(error != nil)
                    Button { creating = true } label: {
                        Label(L10n.text("새 공간 추가"), systemImage: "plus")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(PrimaryStyle())
                    .accessibilityIdentifier("project.add")
                }
                .font(.headline)
                .disabled(!loaded)
                .padding(.horizontal, 20).padding(.vertical, 10)
            }
            .navigationDestination(item: $selected) { id in
                ProjectDestination(id: id, store: store, modelRoute: $modelRoute)
            }
            .task { await refresh() }
            .sheet(isPresented: $tips) { TipsView() }
            .sheet(isPresented: $showingSupport) { PrivacySupportView() }
            .sheet(item: $deletion) { target in
                CaptureDeletionSheet(store: store, scope: target) {
                    await refresh()
                }
            }
            .sheet(isPresented: $creating, onDismiss: {
                if let newID {
                    selected = newID
                    self.newID = nil
                }
            }) {
                NewProjectSheet(store: store) { project in
                    newID = project.id
                    creating = false
                }
            }
        }
        .fileImporter(isPresented: $pickingModel, allowedContentTypes: ViewerModel.allowedContentTypes) { result in
            do { open(try result.get()) }
            catch { importError = error.localizedDescription }
        }
        .onOpenURL { url in
            if !UsageAnalytics.acceptCampaign(url) { open(url) }
        }
        .fullScreenCover(item: $modelRoute, onDismiss: {
            Task { await refresh() }
            if let pendingModel {
                self.pendingModel = nil
                open(pendingModel)
            }
        }) { route in
            route.screen(store: store)
        }
        .alert(L10n.text("파일을 가져오지 못했어요"), isPresented: Binding(
            get: { importError != nil }, set: { if !$0 { importError = nil } }
        )) { Button(L10n.text("확인")) {} } message: { Text(importError ?? "") }
    }

    private func open(_ url: URL) {
        guard url.isFileURL else { return }
        if modelRoute != nil {
            pendingModel = url
        } else {
            modelRoute = ModelRoute(source: .document(url))
        }
    }

    @MainActor private func refresh() async {
        do {
            let (result, links) = try await Task.detached(priority: .userInitiated) { [store] in
                let rows = try store.summaries()
                return (rows, ViewerModelStore().formats(for: rows))
            }.value
            guard !Task.isCancelled else { return }
            projects = result
            formats = links
            error = nil
            loaded = true
        } catch { self.error = error.localizedDescription }
    }
}

private struct ModelLinkButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @ViewBuilder func makeBody(configuration: Configuration) -> some View {
        let label = configuration.label.foregroundStyle(Color.captureBlue).padding(.vertical, 5)
            .opacity(configuration.isPressed ? 0.7 : 1)
        if #available(iOS 26, *), !opaque {
            label.glassEffect(.regular.interactive(), in: Capsule())
        } else {
            label.background(.white, in: Capsule())
        }
    }
}

enum CaptureDeletionScope: Identifiable {
    case all, space(UUID, String)

    var projectID: UUID? {
        if case .space(let id, _) = self { return id }
        return nil
    }

    var id: String { projectID?.uuidString ?? "all" }
    var title: String {
        switch self {
        case .all: L10n.text("모든 공간")
        case .space(_, let name): name
        }
    }
}

/// The store rechecks this exact preview just before removing any files.
/// Refresh the underlying screen even on failure, since some files may have been removed.
struct CaptureDeletionSheet: View {
    let store: CaptureStore
    let scope: CaptureDeletionScope
    let reload: @MainActor () async -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var preview: CaptureDeletionPreview?
    @State private var confirming = false
    @State private var removing = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Group {
                if removing {
                    ProgressView(L10n.text("촬영 데이터 삭제 중…"))
                } else if let error {
                    ContentUnavailableView(L10n.text("삭제를 완료할 수 없어요"), systemImage: "exclamationmark.triangle",
                                           description: Text(error))
                } else if let preview {
                    if preview.isEmpty {
                        ContentUnavailableView(L10n.text("삭제할 촬영 데이터가 없어요"), systemImage: "photo.stack",
                                               description: Text(scope.title))
                    } else {
                        details(preview)
                    }
                } else {
                    ProgressView(L10n.text("삭제할 자료 확인 중…"))
                }
            }
            .navigationTitle(L10n.text("촬영 데이터 삭제"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(error != nil || preview?.isEmpty == true ? L10n.text("닫기") : L10n.text("취소")) { dismiss() }
                        .disabled(removing)
                        .accessibilityIdentifier("deletion.cancel")
                }
            }
        }
        .interactiveDismissDisabled(removing)
        .task {
            do {
                let id = scope.projectID
                preview = try await Task.detached(priority: .userInitiated) { [store] in
                    try store.captureDeletionPreview(projectID: id)
                }.value
            } catch { self.error = error.localizedDescription }
        }
    }

    private func details(_ item: CaptureDeletionPreview) -> some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text(scope.title).font(.title2.bold()).accessibilityIdentifier("deletion.scope")
                    Text(L10n.text("촬영 자료가 있는 공간 {0}개 · 약 {1}", item.projectCount, ByteCountFormatter.string(fromByteCount: item.byteCount, countStyle: .file)))
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
                LabeledContent(L10n.text("사진"), value: L10n.text("{0}장", item.shotCount))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(L10n.text("사진"))
                    .accessibilityValue(L10n.text("{0}장", item.shotCount))
                    .accessibilityIdentifier("deletion.shots")
                LabeledContent(L10n.text("방 구조"), value: L10n.text("{0}개", item.roomPlanCount))
                LabeledContent(L10n.text("보완 메모"), value: L10n.text("{0}개", item.noteCount))
                LabeledContent(L10n.text("앱에 남은 내보내기 파일"), value: L10n.text("{0}개", item.exportCount))
            } footer: {
                Text(L10n.text("썸네일과 위치·깊이 기록도 함께 삭제됩니다. 삭제 대상 파일은 총 {0}개입니다.", item.fileCount))
            }
            Section {
                Label(L10n.text("공간 이름, 설정, 평면도는 유지됩니다."), systemImage: "map")
                Label(L10n.text("AirDrop 등으로 이미 보낸 파일은 삭제되지 않습니다."), systemImage: "square.and.arrow.up")
            }
            .font(.subheadline)
            Section {
                Button(L10n.text("촬영 데이터 삭제…"), systemImage: "trash", role: .destructive) {
                    confirming = true
                }
                .accessibilityIdentifier("deletion.request")
            } footer: {
                Text(L10n.text("이 기기에서 삭제한 촬영 데이터는 복구할 수 없습니다."))
            }
        }
        .alert(L10n.text("촬영 데이터를 삭제할까요?"), isPresented: $confirming) {
            Button(L10n.text("취소"), role: .cancel) {}
            Button(L10n.text("영구 삭제"), role: .destructive) { remove(item) }
        } message: {
            Text(L10n.text("{0} · 사진 {1}장, 방 구조 {2}개, 메모 {3}개, 내보내기 파일 {4}개가 삭제됩니다. 이 작업은 되돌릴 수 없습니다.", scope.title, item.shotCount, item.roomPlanCount, item.noteCount, item.exportCount))
        }
    }

    @MainActor private func remove(_ item: CaptureDeletionPreview) {
        guard !removing, !item.isEmpty, item.id == preview?.id, item.projectID == scope.projectID else { return }
        removing = true
        Task {
            do {
                try await Task.detached(priority: .userInitiated) { [store] in
                    try store.deleteCaptures(confirming: item)
                }.value
            } catch { self.error = error.localizedDescription }
            await reload()
            if error == nil { dismiss() } else { removing = false }
        }
    }
}

private struct ProjectDestination: View {
    let id: UUID
    let store: CaptureStore
    @Binding var modelRoute: ModelRoute?
    @State private var project: Project?
    @State private var error: String?

    var body: some View {
        Group {
            if let project {
                ProjectView(project: project, store: store, modelRoute: $modelRoute)
            } else if let error {
                ContentUnavailableView(L10n.text("공간을 열 수 없어요"), systemImage: "exclamationmark.triangle", description: Text(error))
            } else {
                ProgressView(L10n.text("공간 불러오는 중"))
            }
        }
        .task(id: id) {
            guard project == nil else { return }
            do {
                project = try await Task.detached(priority: .userInitiated) { [store, id] in
                    try store.load(id)
                }.value
            } catch { self.error = error.localizedDescription }
        }
    }
}

private struct ProjectCard: View {
    let project: ProjectSummary
    let store: CaptureStore
    @Environment(\.accessibilityReduceTransparency) private var opaque

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack {
                Canvas { context, size in
                    var grid = Path()
                    for x in stride(from: 0, to: size.width, by: 18) {
                        grid.move(to: CGPoint(x: x, y: 0))
                        grid.addLine(to: CGPoint(x: x, y: size.height))
                    }
                    for y in stride(from: 0, to: size.height, by: 18) {
                        grid.move(to: CGPoint(x: 0, y: y))
                        grid.addLine(to: CGPoint(x: size.width, y: y))
                    }
                    context.stroke(grid, with: .color(.white.opacity(0.5)), lineWidth: 0.7)
                }
                if project.hasReferencePlan || project.blueprint != nil {
                    BlueprintView(file: project.blueprint.map { store.url($0, in: project) },
                                  mirrored: project.mirrored, rotation: project.rotation, hasReferencePlan: project.hasReferencePlan)
                        .padding(18)
                        .shadow(color: Color.ink.opacity(0.12), radius: 7, y: 4)
                } else if let path = project.thumbnail, let image = UIImage(contentsOfFile: store.url(path, in: project).path) {
                    GeometryReader { proxy in
                        Image(uiImage: image).resizable().scaledToFill()
                            .frame(width: proxy.size.width, height: proxy.size.height).clipped()
                    }
                } else {
                    Image(systemName: "square.3.layers.3d")
                        .font(.system(size: 54, weight: .light)).foregroundStyle(Color.captureBlue)
                }
            }
            .frame(height: project.hasReferencePlan || project.blueprint != nil ? 191 : 102)
            .accessibilityHidden(true)
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 7) {
                    Text(project.name).font(.title3.bold()).foregroundStyle(Color.ink).lineLimit(2)
                    HStack(spacing: 12) {
                        Label(L10n.text("{0}장", project.shotCount), systemImage: "photo.on.rectangle")
                        Label(project.minutes == 0 ? L10n.text("자유") : L10n.text("{0}분", project.minutes), systemImage: "timer")
                        Text(project.updatedAt, format: .dateTime.year().month().day().locale(L10n.locale))
                    }
                    .font(.footnote.weight(.medium)).foregroundStyle(.secondary)
                    .lineLimit(1).minimumScaleFactor(0.8)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.subheadline.bold())
                    .foregroundStyle(Color.captureBlue).frame(width: 36, height: 36)
                    .background(Color.captureBlue.opacity(0.08), in: Circle()).accessibilityHidden(true)
            }
            .padding(.horizontal, 16).padding(.vertical, 13)
            .modifier(ProjectGlass(opaque: opaque))
            .padding(.horizontal, 9).padding(.bottom, 9)
        }
        .background(LinearGradient(colors: [Color(red: 0.79, green: 0.9, blue: 1),
                                            Color(red: 0.72, green: 0.82, blue: 0.99)],
                                   startPoint: .leading, endPoint: .trailing))
        .clipShape(RoundedRectangle(cornerRadius: 26))
        .overlay(RoundedRectangle(cornerRadius: 26).strokeBorder(.white.opacity(0.85), lineWidth: 1))
        .contentShape(RoundedRectangle(cornerRadius: 26))
        .shadow(color: Color.ink.opacity(0.055), radius: 9, y: 4)
    }
}

private struct ProjectGlass: ViewModifier {
    let opaque: Bool

    @ViewBuilder func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 19, style: .continuous)
        if #available(iOS 26, *), !opaque {
            content.glassEffect(.regular.tint(.white.opacity(0.54)).interactive(), in: shape)
        } else {
            content.background(.white, in: shape)
        }
    }
}

struct NewProjectSheet: View {
    let store: CaptureStore
    let created: (ProjectSummary) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var rooms = ""
    @State private var issue: String?
    @State private var saving = false
    @State private var minutes = 5

    private var areas: [String] {
        rooms.components(separatedBy: CharacterSet(charactersIn: ",，\n"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(L10n.text("공간 이름")) {
                    TextField(L10n.text("예: 이사할 집"), text: $name)
                        .accessibilityIdentifier("project.name")
                }
                Section {
                    TextField(L10n.text("예: 안방, 작은방, 서재"), text: $rooms, axis: .vertical)
                } header: { Text(L10n.text("방 이름 · 선택 사항")) } footer: {
                    Text(L10n.text("비워두면 기본 이름을 사용해요. 방을 나누지 않고 집 전체를 연속으로 촬영합니다."))
                }
                Section(L10n.text("촬영 시간")) {
                    Picker(L10n.text("촬영 시간"), selection: $minutes) {
                        ForEach([5, 10, 15, 0], id: \.self) { minutes in
                            Text(minutes == 0 ? L10n.text("자유") : L10n.text("{0}분", minutes)).tag(minutes)
                        }
                    }.pickerStyle(.segmented)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(L10n.text("새 공간"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L10n.text("취소")) { dismiss() }.disabled(saving) }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.text("만들기")) {
                        saving = true
                        do {
                            let project = try store.create(name: name, rooms: areas.isEmpty ? Project.commonRooms : areas, minutes: minutes)
                            UsageAnalytics.track(.spaceCreated)
                            created(ProjectSummary(project))
                        } catch {
                            issue = error.localizedDescription
                            saving = false
                        }
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || saving)
                    .accessibilityIdentifier("project.create")
                }
            }
            .alert(L10n.text("공간을 만들 수 없어요"), isPresented: Binding(get: { issue != nil }, set: { if !$0 { issue = nil } })) {
                Button(L10n.text("확인")) {}
            } message: { Text(issue ?? "") }
        }
    }
}

struct TipsView: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            List {
                Section(L10n.text("연속 스캔")) {
                    tip("viewfinder",L10n.text("어디서든 시작"),L10n.text("세로로 들고 방을 옮겨 다니세요. 화면과 위치로 방 이름을 추정해요. 불확실하면 미분류로 저장하고 검토할 때 개별 사진에서 수정할 수 있어요."))
                    tip("viewfinder",L10n.text("노란 모서리는 더 찍기"),L10n.text("노란색으로 표시한 벽이나 창틀을 다른 위치에서 한 번 더 담아 주세요. 선명한 사진이 여러 각도에서 저장되면 민트색 실선으로 바뀌어요."))
                    tip("rectangle.dashed",L10n.text("윤곽 표시"),L10n.text("오른쪽 위의 색상 안내를 누르면 윤곽을 숨기거나 켤 수 있어요. 선이 없는 곳은 아직 판단하기 어려운 부분이에요. LiDAR가 없는 기기는 카메라로 벽을 추정해요."))
                    tip("camera.aperture","0.5× · 1× · 2×",L10n.text("기본은 1×, 2×는 중앙 확대예요. 0.5×에서 위치 기록 안 됨이 뜨면 초광각 사진만 저장해요. 다시 1×로 전환하면 위치 추적을 재개합니다."))
                }
                Section(L10n.text("촬영 도구")) {
                    tip("map",L10n.text("미니맵"),L10n.text("왼쪽 위 지도에서 이번에 인식한 벽, 이동 경로와 바라보는 방향을 확인해요. 지도를 탭해 크게 보면 등록한 평면도와 전환할 수 있어요. 참고 도면에는 현재 위치가 표시되지 않아요."))
                    tip("star",L10n.text("중요 가구"),L10n.text("별을 켠 뒤 가운데 셔터를 누르면 다음 한 장을 중요 가구로 표시해요."))
                    tip("checkmark.circle",L10n.text("저장 후 검토"),L10n.text("체크를 눌러 검토한 뒤 AirDrop으로 Mac에 보내세요. 새로 시작한 촬영은 별도 좌표로 기록해요."))
                }
                Section(L10n.text("보관")) {
                    tip("airdrop",L10n.text("Mac 배치안 열기"),L10n.text("AirDrop으로 받은 GLB를 이 앱으로 여세요. 파일 앱에 저장했다면 내 공간에서 3D 파일 열기를 누르세요. 미리보기로 확인한 뒤 원하는 공간을 골라 연결할 수 있어요."))
                    tip("externaldrive",L10n.text("삭제 전 백업"),L10n.text("앱을 삭제하면 기기에 있는 촬영 자료도 사라집니다. 필요한 자료는 Mac으로 내보내고 원본을 확인해 주세요."))
                    tip("trash",L10n.text("촬영 데이터만 삭제"),L10n.text("공간 카드의 … 메뉴에서 해당 공간의 촬영 데이터를 삭제할 수 있어요. 전체 자료는 내 공간 상단의 … 메뉴에서 정리하세요. 공간과 평면도, 이미 보낸 파일은 남습니다."))
                }
            }.navigationTitle(L10n.text("촬영 안내"))
                .toolbar { Button(L10n.text("완료")) { dismiss() } }
        }
    }

    private func tip(_ icon: String, _ name: String, _ text: String) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 6) {
                Text(name).font(.headline)
                Text(text).foregroundStyle(.secondary).font(.subheadline)
            }
        } icon: { Image(systemName: icon).foregroundStyle(Color.captureBlue) }
        .padding(.vertical, 4)
    }
}
