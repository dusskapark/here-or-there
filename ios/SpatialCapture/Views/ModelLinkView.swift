import SwiftUI

/// A system document URL is transient. Only the validated copy is kept after linking.
struct ModelRoute: Identifiable {
    enum Source {
        case project(UUID, String)
        case document(URL)
    }
    let id = UUID()
    let source: Source

    @ViewBuilder
    func screen(store: CaptureStore) -> some View {
        switch source {
        case let .project(id, name):
            ModelViewer(projectID: id, name: name)
        case let .document(url):
            ModelLinkView(url: url, store: store)
        }
    }
}

extension ViewerModelStore {
    func formats(for projects: [ProjectSummary]) -> [UUID: String] {
        var result: [UUID: String] = [:]
        for project in projects {
            result[project.id] = file(for: project.id)?.pathExtension.uppercased()
        }
        return result
    }
}

private struct ModelLinkView: View {
    let url: URL
    let store: CaptureStore
    @Environment(\.dismiss) private var dismiss
    @State private var file: ViewerModel?
    @State private var projects: [ProjectSummary] = []
    @State private var formats: [UUID: String] = [:]
    @State private var target: ProjectSummary?
    @State private var linked: ProjectSummary?
    @State private var confirming = false
    @State private var creating = false
    @State private var previewing = false
    @State private var saving = false
    @State private var failure: String?

    var body: some View {
        if let linked {
            ModelViewer(projectID: linked.id, name: linked.name)
        } else {
            NavigationStack {
                Group {
                    if let failure {
                        ContentUnavailableView(L10n.text("모델을 연결하지 못했어요"), systemImage: "exclamationmark.triangle",
                                               description: Text(failure))
                            .accessibilityIdentifier("link.failure")
                    } else if let file {
                        form(file)
                    } else {
                        ProgressView(L10n.text("파일 확인 중…"))
                    }
                }
                .navigationTitle(L10n.text("3D 모델 연결"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(failure == nil ? L10n.text("취소") : L10n.text("닫기")) { dismiss() }
                            .accessibilityIdentifier("link.cancel")
                            .disabled(saving)
                    }
                }
            }
            .interactiveDismissDisabled(saving)
            .sheet(isPresented: $creating) {
                NewProjectSheet(store: store) { project in
                    projects.append(project)
                    target = project
                    creating = false
                }
            }
            .fullScreenCover(isPresented: $previewing) {
                if let file {
                    IncomingModelPreview(model: file, title: url.deletingPathExtension().lastPathComponent)
                }
            }
            .task { await prepare() }
        }
    }

    private func form(_ file: ViewerModel) -> some View {
        List {
            Section {
                HStack(spacing: 14) {
                    Image(systemName: "cube.fill").font(.title2).foregroundStyle(Color.captureBlue)
                        .frame(width: 48, height: 48)
                        .background(Color.captureBlue.opacity(0.09), in: RoundedRectangle(cornerRadius: 14))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(url.lastPathComponent).font(.headline).lineLimit(2).truncationMode(.middle)
                        Text(ByteCountFormatter.string(fromByteCount: Int64(file.bytes.count), countStyle: .file))
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
                Button {
                    previewing = true
                } label: {
                    Label(L10n.text("3D 미리보기"), systemImage: "cube.transparent")
                        .font(.headline).frame(maxWidth: .infinity, minHeight: 36)
                }
                .accessibilityIdentifier("link.preview")
            } footer: {
                Text(L10n.text("미리보기는 저장된 모델을 바꾸지 않아요. 공간에 연결하면 이 기기에 저장돼 오프라인에서도 볼 수 있어요."))
            }
            Section(L10n.text("연결할 공간")) {
                if projects.isEmpty {
                    Button(L10n.text("새 공간 추가"), systemImage: "plus") { creating = true }
                        .accessibilityIdentifier("link.addProject")
                }
                ForEach(projects) { project in
                    Button {
                        target = project
                    } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(project.name).font(.headline).foregroundStyle(Color.ink)
                                HStack(spacing: 6) {
                                    Text(L10n.text("{0}장", project.shotCount))
                                    Text(project.updatedAt, format: .dateTime.year().month().day().hour().minute())
                                    if let format = formats[project.id] { Text(L10n.text("· {0} 연결됨", format)) }
                                }
                                .font(.caption).foregroundStyle(.secondary)
                                if projects.contains(where: { $0.id != project.id && $0.name == project.name }) {
                                    Text(L10n.text("공간 ID {0}", project.id.uuidString.prefix(8)))
                                        .font(.caption.monospaced()).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            if target?.id == project.id {
                                Image(systemName: "checkmark.circle.fill").font(.title3).foregroundStyle(Color.captureBlue)
                            } else {
                                Image(systemName: "circle").font(.title3).foregroundStyle(.tertiary)
                            }
                        }
                        .padding(.vertical, 5)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("link.project." + project.name)
                    .accessibilityAddTraits(target?.id == project.id ? .isSelected : [])
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            Button {
                guard let target else { return }
                if ViewerModelStore().hasFile(for: target.id) {
                    confirming = true
                } else {
                    save(file, to: target)
                }
            } label: {
                Text(saving ? L10n.text("저장 중…") : L10n.text("연결하고 열기"))
                    .font(.headline).frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(PrimaryStyle())
            .disabled(target == nil)
            .opacity(target == nil ? 0.45 : 1)
            .accessibilityIdentifier("link.save")
            .padding(.horizontal, 20).padding(.vertical, 10)
        }
        .disabled(saving)
        .alert(L10n.text("기존 모델을 교체할까요?"), isPresented: $confirming, presenting: target) { project in
            Button(L10n.text("취소"), role: .cancel) {}
            Button(L10n.text("모델 교체"), role: .destructive) { save(file, to: project) }
        } message: { project in
            Text(L10n.text("‘{0}’에 저장한 모델을 교체하면 이전 모델은 복구할 수 없어요. 다운로드한 원본과 촬영 자료는 유지됩니다.", project.name))
        }
    }

    @MainActor private func prepare() async {
        do {
            let (model, rows, existing) = try await Task.detached(priority: .userInitiated) { [store, url] in
                let model = try ViewerModel(reading: url)
                let rows = try store.summaries()
                return (model, rows, ViewerModelStore().formats(for: rows))
            }.value
            guard !Task.isCancelled else { return }
            projects = rows
            formats = existing
            // Filenames and project names are neither unique nor trusted.
            let matches = rows.filter { $0.isSampleLayout && model.sampleLayout }
            target = rows.count == 1 ? rows.first : (matches.count == 1 ? matches.first : nil)
            file = model
        } catch { failure = error.localizedDescription }
    }

    @MainActor private func save(_ file: ViewerModel, to project: ProjectSummary) {
        guard !saving else { return }
        saving = true
        Task {
            defer { saving = false }
            do {
                try await Task.detached(priority: .userInitiated) { [store] in
                    _ = try store.load(project.id)
                    try ViewerModelStore().save(file, for: project.id)
                }.value
                self.file = nil
                linked = project
            } catch { failure = error.localizedDescription }
        }
    }
}
