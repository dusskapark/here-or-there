import SwiftUI
import UniformTypeIdentifiers

struct LayoutPanel: View {
    let session: LayoutSession
    @Environment(\.dismiss) private var dismiss
    @State private var route: LayoutSheet
    @State private var deleting: LayoutBook.Target?

    init(session: LayoutSession, route: LayoutSheet) {
        self.session = session
        _route = State(initialValue: route)
    }
    var body: some View {
        NavigationStack {
            Group {
                switch route {
                case .spaces: spaces
                case .library: library
                case .newRoom: RoomPanel(session: session)
                default: ItemPanel(session: session, route: route)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.text("닫기")) { dismiss() }.accessibilityIdentifier("panel.close")
                }
            }
        }
        .presentationDetents([.large])
    }

    private var spaces: some View {
        List {
            Button {
                route = .newRoom
            } label: {
                Label(L10n.text("배치할 공간 추가"), systemImage: "plus")
            }
            if !session.source.standalone {
                Button(session.source.name) {
                    session.switchTo(nil)
                    dismiss()
                }
            }
            ForEach(session.book.targets) { target in
                HStack {
                    Button {
                        session.switchTo(target)
                        dismiss()
                    } label: {
                        HStack {
                            Label(target.name, systemImage: target.room == nil ? "cube" : "square.dashed")
                            Spacer()
                            if target.id == session.key { Image(systemName: "checkmark") }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    Menu {
                        Button(L10n.text("공간 삭제…"), systemImage: "trash", role: .destructive) { deleting = target }
                    } label: {
                        Image(systemName: "ellipsis").frame(width: 44, height: 44)
                    }
                    .accessibilityLabel(L10n.text("{0} 공간 관리", target.name))
                    .accessibilityIdentifier("layout.manage." + target.name)
                }
            }
            if let current = session.target {
                Button(L10n.text("현재 공간 삭제"), role: .destructive) { deleting = current }
            }
        }
        .navigationTitle(L10n.text("공간 선택"))
        .alert(L10n.text("이 공간과 배치한 가구를 삭제할까요?"),
               isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
               presenting: deleting) { target in
            Button(L10n.text("취소"), role: .cancel) {}
            Button(L10n.text("공간 삭제"), role: .destructive) {
                if !session.removeTarget(target.id) { dismiss() }
            }
        } message: { target in
            Text(target.name)
        }
    }

    private var library: some View {
        List {
            Section {
                Button {
                    route = .product
                } label: {
                    Label(L10n.text("상품 링크"), systemImage: "link")
                }.accessibilityIdentifier("layout.product")
                Button {
                    route = .custom
                } label: {
                    Label(L10n.text("직접 입력"), systemImage: "square.and.pencil")
                }.accessibilityIdentifier("layout.manual")
            }
            if !session.book.library.isEmpty {
                Section(L10n.text("내 가구")) {
                    ForEach(session.book.library) { item in
                        row(item)
                            .swipeActions {
                                Button(L10n.text("삭제"), role: .destructive) { session.unregister(item.id) }
                                Button(L10n.text("수정")) { route = .update(item) }.tint(.blue)
                            }
                    }
                }
            }
            if !session.candidates.isEmpty {
                DisclosureGroup(L10n.text("촬영과 모델에서 찾은 가구")) {
                    ForEach(session.candidates) { item in
                        Button {
                            route = .candidate(item)
                        } label: {
                            ItemLabel(item: item)
                        }
                    }
                }
            }
            Section(L10n.text("기본 가구")) {
                ForEach(ProductDraft.catalog) { item in row(item) }
            }
        }.navigationTitle(L10n.text("가구 추가"))
    }
    private func row(_ item: Furnishing) -> some View {
        Button {
            session.place(item)
            dismiss()
        } label: {
            HStack {
                ItemLabel(item: item)
                Spacer()
                Image(systemName: "plus.circle")
            }
        }.accessibilityIdentifier("layout.place." + item.type)
    }
}

private struct ItemLabel: View {
    let item: Furnishing
    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 3) {
                Text(item.name).foregroundStyle(.primary)
                Text(item.dimensions).font(.caption).foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: item.icon).foregroundStyle(swatch(item.color))
                .shadow(color: .black.opacity(0.18), radius: 1)
        }
    }
}

private func swatch(_ hex: String) -> Color {
    let n = UInt32(hex.dropFirst(), radix: 16) ?? 0x7095AB
    return Color(red: Double(n >> 16) / 255, green: Double((n >> 8) & 255) / 255, blue: Double(n & 255) / 255)
}

private struct SizingFields: View {
    @Binding var name: String
    @Binding var width: Float
    @Binding var depth: Float
    @Binding var height: Float

    var body: some View {
        Section {
            TextField(L10n.text("이름"), text: $name).accessibilityIdentifier("layout.name")
            field("가로", $width)
            field("깊이", $depth)
            field("높이", $height)
        } header: {
            Text(L10n.text("치수 (cm)"))
        }
    }

    func field(_ label: String, _ value: Binding<Float>) -> some View {
        LabeledContent(L10n.text(label)) {
            TextField(L10n.text(label), value: value, format: .number.precision(.fractionLength(0...1)))
                .multilineTextAlignment(.trailing).keyboardType(.decimalPad)
        }
    }
}

private struct RoomPanel: View {
    let session: LayoutSession
    @Environment(\.dismiss) private var dismiss
    @State private var name = L10n.text("새 집")
    @State private var width: Float = 400
    @State private var depth: Float = 350
    @State private var height: Float = 250
    @State private var importing = false
    @State private var waiting = false
    @State private var errorText: String?
    @State private var imported: [MeasuredRoom] = []

    var body: some View {
        Form {
            if !session.requiresAttachment {
                SizingFields(name: $name, width: $width, depth: $depth, height: $height)
                Button(L10n.text("이 공간에서 배치하기")) {
                    session.addRoom(MeasuredRoom(name: name, width: width, depth: depth, height: height))
                    dismiss()
                }.disabled(
                    name.trimmingCharacters(in: .whitespaces).isEmpty || name.count > 240
                        || ![width, depth, height].allSatisfy { (50...10000).contains($0) }
                )
                .accessibilityIdentifier("room.create")
            }
            Section {
                Button {
                    importing = true
                } label: {
                    Label(
                        session.requiresAttachment ? L10n.text("GLB 다시 연결") : L10n.text("촬영 ZIP, JSON 또는 GLB 열기"),
                        systemImage: "folder")
                }
                if waiting { ProgressView() }
                if let errorText { Text(errorText).foregroundStyle(.red) }
            }
            if !session.requiresAttachment {
                let rooms = (imported + session.source.scans).filter { $0.width > 0 && $0.depth > 0 }
                if !rooms.isEmpty {
                    Section(L10n.text("촬영 구간")) {
                        ForEach(rooms) { room in
                            Button(room.name) {
                                session.addRoom(room)
                                dismiss()
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle(L10n.text("배치할 공간 추가"))
        .disabled(waiting)
        .fileImporter(
            isPresented: $importing, allowedContentTypes: session.requiresAttachment ? [glb] : [.json, .zip, glb]
        ) { result in
            Task {
                waiting = true
                defer { waiting = false }
                do {
                    let url = try result.get()
                    errorText = nil
                    if url.pathExtension.lowercased() == "glb" {
                        let data = try await Task.detached(priority: .userInitiated) {
                            let file = try ViewerModel(reading: url)
                            return (
                                LayoutBook.fingerprint(file.bytes), HomeGeometry(file.meshes, sampleLayout: file.sampleLayout)
                            )
                        }.value
                        try session.attach(
                            name: url.deletingPathExtension().lastPathComponent, fingerprint: data.0, model: data.1)
                        dismiss()
                    } else {
                        imported = try await Task.detached(priority: .userInitiated) {
                            let scoped = url.startAccessingSecurityScopedResource()
                            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                            return try Measurements.read(url)
                        }.value
                        guard imported.contains(where: { $0.width > 0 && $0.depth > 0 }) else {
                            throw StudioError(L10n.text("벽이나 바닥 치수가 있는 촬영을 선택하세요."))
                        }
                    }
                } catch { errorText = error.localizedDescription }
            }
        }
    }
    private var glb: UTType { ViewerModel.allowedContentTypes[0] }
}

private struct ItemPanel: View {
    let session: LayoutSession
    let route: LayoutSheet
    @Environment(\.dismiss) private var dismiss
    @State private var item: Furnishing
    @State private var url = ""
    @State private var details = ""
    @State private var showLink = false
    @State private var message: String?
    @State private var angle: Float = 0
    @State private var missingSize = false

    init(session: LayoutSession, route: LayoutSheet) {
        self.session = session
        self.route = route
        var initial = Furnishing(name: "", type: "shelf", width: 80, depth: 32, height: 120)
        switch route {
        case .product: _showLink = State(initialValue: true)
        case .candidate(let value):
            initial = value
            initial.id = UUID()
        case .update(let value): initial = value
        case .placed(let placed):
            initial = placed.item
            _angle = State(initialValue: placed.angle)
        default: break
        }
        _item = State(initialValue: initial)
    }
    var body: some View {
        Form {
            if showLink {
                Section {
                    TextField(L10n.text("상품 주소"), text: $url)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .accessibilityIdentifier("item.url")
                    TextField(L10n.text("상품명과 치수"), text: $details, axis: .vertical).lineLimit(3...7)
                        .accessibilityIdentifier("item.details")
                    Button(L10n.text("모형 확인")) {
                        do {
                            let draft = try ProductDraft.read(link: url, details: details)
                            missingSize = draft.width == nil || draft.depth == nil || draft.height == nil
                            item = draft.preview.item
                            showLink = false
                            message = nil
                        } catch { message = error.localizedDescription }
                    }.accessibilityIdentifier("item.parse")
                    if let message { Text(message).foregroundStyle(.red) }
                } footer: {
                    Text(L10n.text("웹페이지에 접속하지 않습니다. 치수와 상품 설명을 함께 붙여 넣으세요."))
                }
            } else {
                Section {
                    ItemPreview(item: item)
                        .listRowInsets(EdgeInsets())
                    if missingSize {
                        Text(L10n.text("일부 치수는 예시입니다. 실제 치수로 수정한 후 확인하세요."))
                        Button(L10n.text("치수를 확인했습니다")) { missingSize = false }
                    }
                }
                SizingFields(name: $item.name, width: $item.width, depth: $item.depth, height: $item.height)
                Section {
                    Picker(L10n.text("종류"), selection: $item.type) {
                        ForEach(Furnishing.kinds, id: \.self) { kind in
                            let sample = Furnishing(name: "", type: kind, width: 1, depth: 1, height: 1)
                            Label(sample.label, systemImage: sample.icon).tag(kind)
                        }
                    }
                    HStack(spacing: 3) {
                        ForEach(Furnishing.colors, id: \.self) { hex in
                            Button {
                                item.color = hex
                            } label: {
                                Circle().fill(swatch(hex))
                                    .overlay(Circle().stroke(.primary.opacity(0.18)))
                                    .overlay {
                                        if item.color == hex {
                                            Image(systemName: "checkmark.circle.fill").foregroundStyle(.white, .blue)
                                        }
                                    }
                                    .frame(maxWidth: .infinity).aspectRatio(1, contentMode: .fit)
                            }.buttonStyle(.plain).accessibilityLabel(hex)
                        }
                    }
                    if case .placed = route {
                        Stepper(L10n.text("회전 각도") + " · \(Int(angle))°", value: $angle, in: 0...359, step: 1)
                    }
                }
                if isNew {
                    Button(L10n.text("등록하고 배치")) { save(place: true) }
                        .disabled(!valid).accessibilityIdentifier("item.place")
                }
            }
        }
        .navigationTitle(L10n.text(showLink ? "상품 링크" : "가구 정보"))
        .toolbar {
            if !showLink {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.text(isNew ? "등록" : "저장")) { save(place: false) }
                        .disabled(!valid).accessibilityIdentifier("item.save")
                }
            }
        }
    }
    private var isNew: Bool {
        switch route {
        case .update, .placed: false
        default: true
        }
    }
    private var valid: Bool { item.valid && !missingSize }
    private func save(place: Bool) {
        switch route {
        case .placed(let previous):
            session.change {
                if item != previous.item { $0.modelIndex = nil }
                $0.item = item
                $0.angle = angle
            }
        default:
            session.register(item)
            if place { session.place(item) }
        }
        dismiss()
    }
}

private struct ItemPreview: View {
    let item: Furnishing
    @State private var preview = LayoutSession(NativeSource(name: "", projectID: nil, model: nil))
    var body: some View {
        let sample =
            item.name.isEmpty
            ? Furnishing(
                name: " ", type: item.type, width: item.width, depth: item.depth, height: item.height,
                color: item.color) : item
        if [sample.width, sample.height, sample.depth].allSatisfy({ (0.1...1500).contains($0) }) {
            TouchViewport(session: preview, parts: [DrawPart(mesh: SceneGeometry.furniture(sample))], warnings: [])
                .frame(height: 158).id(sample.dimensions)
        }
    }
}
