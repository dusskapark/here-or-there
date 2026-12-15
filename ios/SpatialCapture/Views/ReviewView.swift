import SwiftUI

struct CaptureSummary {
    let room: String
    let shots: [CaptureShot]
    var reliable: [CaptureShot] { shots.filter { $0.transform != nil && $0.quality == nil && $0.tracking == "normal" } }
    var recommendation: String {
        if shots.isEmpty { return L10n.text("미촬영") }
        if shots.allSatisfy({ $0.tracking == "supplemental" }) { return L10n.text("보조 사진") }
        if reliable.isEmpty { return L10n.text("화질·위치 확인") }
        // Only compare positions inside one coordinate system.
        for group in Dictionary(grouping: reliable, by: \.segment).values {
            guard let first = group.first?.transform, first.count == 16 else { continue }
            if group.contains(where: { shot in
                guard let t = shot.transform, t.count == 16 else { return false }
                return hypot(first[12] - t[12], first[14] - t[14]) > 0.28
            }) { return L10n.text("여러 시점") }
        }
        return L10n.text("한 시점")
    }
}

struct ReviewView: View {
    @Binding var project: Project
    let store: CaptureStore
    @State private var selected: CaptureShot?
    @State private var sharing: ShareItem?
    @State private var exporting = false
    @State private var error: String?
    @State private var note = ""
    @State private var filter: String?
    private var filtered: [CaptureShot] { project.shots.reversed().filter { filter == nil || $0.room == filter } }

    var body: some View {
        List {
            Section {
                HStack {
                    stat(L10n.text("사진"), project.shots.count)
                    Spacer()
                    stat(L10n.text("위치 기록"), project.shots.filter { $0.transform != nil }.count)
                    Spacer()
                    stat(L10n.text("깊이"), project.shots.filter { $0.depth != nil }.count)
                    Spacer()
                    stat(L10n.text("방 구조"), project.roomPlans.count)
                }.padding(.vertical, 6)
            } header: { Text(project.name) } footer: {
                Text(L10n.text("위치와 사진 품질 기준의 1차 검토입니다. 여러 시점이 있어도 벽 전체의 측정이 보장되지는 않아요."))
            }
            if !project.shots.isEmpty {
                Section(L10n.text("공간별 사진 · 자동 분류")) {
                    ForEach(project.capturedRooms, id: \.self) { name in
                        let item = CaptureSummary(room: name, shots: project.shots.filter { $0.room == name })
                        let summary = item.recommendation
                        Button {
                            filter = filter == name ? nil : name
                        } label: {
                            HStack {
                                Image(systemName: summary == L10n.text("여러 시점") ? "checkmark.circle" : "camera")
                                Text(Project.roomLabel(name)).foregroundStyle(.primary)
                                Spacer()
                                Text(L10n.text("{0} · {1}장", summary, item.shots.count)).font(.caption).foregroundStyle(.secondary)
                                Image(systemName: filter == name ? "checkmark.circle.fill" : "line.3.horizontal.decrease.circle").font(.caption2)
                            }.frame(minHeight: 30).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityHint(L10n.text("이 공간의 사진만 보거나 필터를 해제합니다"))
                    }
                }
            }
            if !project.shots.isEmpty {
                Section {
                    Picker(L10n.text("사진 필터"), selection: $filter) {
                        Text(L10n.text("전체")).tag(nil as String?)
                        ForEach(project.capturedRooms, id: \.self) { Text(Project.roomLabel($0)).tag(Optional($0)) }
                    }
                    LazyVGrid(columns: [.init(.adaptive(minimum: 75), spacing: 4)], spacing: 4) {
                        ForEach(filtered) { shot in
                            Button { selected = shot } label: {
                                if let image = UIImage(contentsOfFile: store.url(shot.thumbnail, in: project).path) {
                                    Image(uiImage: image).resizable().scaledToFill()
                                        .frame(width: 73, height: 96).clipShape(RoundedRectangle(cornerRadius: 8))
                                        .overlay(alignment: .topTrailing) {
                                            if shot.important { Image(systemName: "star.fill").foregroundStyle(.yellow).shadow(radius: 2).padding(5) }
                                            else if shot.quality != nil { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).padding(5) }
                                        }
                                } else { Image(systemName: "photo.badge.exclamationmark") }
                            }.buttonStyle(.plain).accessibilityLabel(L10n.text("{0} 사진", Project.roomLabel(shot.room)))
                        }
                    }
                } header: { Text(L10n.text("저장한 사진")) }
            }
            Section(L10n.text("보완 메모")) {
                ForEach(project.notes.indices, id: \.self) { index in
                    HStack {
                        Text(project.notes[index]).font(.subheadline)
                        Spacer()
                        Button(L10n.text("해결")) { edit { $0.notes.remove(at: index) } }.buttonStyle(.borderless)
                    }
                }
                HStack {
                    TextField(L10n.text("예: 소파 뒤 가림"), text: $note, axis: .vertical)
                    Button(L10n.text("추가")) {
                        edit { $0.notes.append(note) }
                        note = ""
                    }.disabled(note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            Section {
                Text(L10n.text("원본 사진과 평면도, 위치·구조 자료가 들어 있습니다. 공유 시 받을 Mac을 확인하세요.")).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .navigationTitle(L10n.text("촬영 검토"))
        .navigationBarBackButtonHidden(exporting)
        .safeAreaInset(edge: .bottom) {
            Button { export() } label: {
                Label(exporting ? L10n.text("자료 묶는 중…") : L10n.text("AirDrop으로 보내기"), systemImage: "square.and.arrow.up")
                    .font(.headline).frame(maxWidth: .infinity, minHeight: 44)
            }.buttonStyle(PrimaryStyle())
                .disabled(exporting || (project.shots.isEmpty && project.roomPlans.isEmpty))
                .opacity(project.shots.isEmpty && project.roomPlans.isEmpty ? 0.5 : 1)
                .padding(.horizontal, 20).padding(.vertical, 8).background(.ultraThinMaterial)
        }
        .sheet(item: $selected) { shot in
            NavigationStack {
                ScrollView {
                    Menu {
                        ForEach(project.reviewRooms, id: \.self) { name in
                            Button(name) {
                                edit { copy in
                                    if let i = copy.shots.firstIndex(where: { $0.id == shot.id }) { copy.shots[i].room = name }
                                }
                                filter = nil
                                selected = nil
                            }
                        }
                    } label: {
                        Label(L10n.text("공간 수정 · {0}", Project.roomLabel(shot.room)), systemImage: "pencil")
                    }
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("review.room")
                    if let image = UIImage(contentsOfFile: store.url(shot.photo, in: project).path) {
                        Image(uiImage: image).resizable().scaledToFit()
                    }
                    VStack(spacing: 12) {
                        Text("\(CaptureZoom(rawValue: shot.zoom ?? 1)?.label ?? "") · \(shot.manual ? L10n.text("수동") : L10n.text("자동")) · \(shot.width) × \(shot.height) · \(shot.depth == nil ? L10n.text("사진") : L10n.text("깊이 포함"))")
                        Text(shot.quality ?? (shot.tracking == "supplemental" ? L10n.text("초광각 보조 사진 · 위치 기록 안 됨") : (shot.transform == nil ? L10n.text("위치 미확정") : L10n.text("카메라 위치 기록됨")))).foregroundStyle(.secondary)
                        Button(shot.important ? L10n.text("중요 표시 해제") : L10n.text("중요 가구로 표시"), systemImage: shot.important ? "star.slash" : "star") {
                            edit { copy in
                                if let i = copy.shots.firstIndex(where: { $0.id == shot.id }) { copy.shots[i].important.toggle() }
                            }
                            selected = nil
                        }.buttonStyle(.bordered)
                    }.padding()
                }.navigationTitle(Project.roomLabel(shot.room)).navigationBarTitleDisplayMode(.inline)
                    .toolbar { Button(L10n.text("닫기")) { selected = nil } }
            }
        }
        .sheet(item: $sharing) { item in ShareArchive(url: item.url) }
        .alert(L10n.text("자료 확인"), isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button(L10n.text("확인")) {}
        } message: { Text(error ?? "") }
    }

    private func stat(_ title: String, _ count: Int) -> some View {
        VStack(spacing: 5) {
            Text(String(count)).font(.title2.bold()).foregroundStyle(Color.captureBlue)
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func edit(_ update: (inout Project) -> Void) {
        var copy = project
        update(&copy)
        do { try store.save(copy); project = copy }
        catch { self.error = error.localizedDescription }
    }

    private func export() {
        guard !exporting, sharing == nil else { return }
        exporting = true
        let snapshot = project
        let activity = store.captureActivity(for: snapshot.id)
        Task {
            defer { exporting = false }
            do {
                let url = try await Task.detached(priority: .userInitiated) { [store] in
                    try store.export(snapshot)
                }.value
                UsageAnalytics.track(.shareOpened)
                sharing = ShareItem(url: url, activity: activity)
            } catch { self.error = error.localizedDescription }
        }
    }
}

private struct ShareItem: Identifiable {
    let url: URL
    let activity: CaptureActivity
    var id: URL { url }
}

private struct ShareArchive: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        controller.completionWithItemsHandler = { _, _, _, _ in
            try? FileManager.default.removeItem(at: url)
        }
        return controller
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
