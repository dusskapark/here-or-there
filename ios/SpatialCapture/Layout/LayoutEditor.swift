import SwiftUI

enum LayoutSheet: Identifiable {
    case spaces, library, newRoom, product, custom
    case update(Furnishing)
    case candidate(Furnishing)
    case placed(PlacedItem)
    var id: String {
        switch self {
        case .spaces: "spaces"
        case .library: "library"
        case .newRoom: "newRoom"
        case .product: "product"
        case .custom: "custom"
        case .update(let item), .candidate(let item): item.id.uuidString
        case .placed(let placement): placement.id.uuidString
        }
    }
}

struct LayoutEditor: View {
    @State private var session: LayoutSession
    @State private var sheet: LayoutSheet?
    @State private var confirmClear = false

    init(source: NativeSource) {
        _session = State(initialValue: LayoutSession(source))
    }

    var body: some View {
        @Bindable var state = session
        ZStack {
            Color(red: 0.15, green: 0.15, blue: 0.17).ignoresSafeArea()
            if session.geometry.meshes.isEmpty {
                empty
            } else {
                VStack(spacing: 0) {
                    if session.editing { destination }
                    Picker(L10n.text("보기 방식"), selection: $state.plan) {
                        Text("3D").tag(false)
                        Text(L10n.text("평면")).tag(true)
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 216)
                    .accessibilityIdentifier("metal.view")
                    .padding(.vertical, 10)
                    TouchViewport(session: session, parts: session.parts, warnings: Set(session.warnings.keys))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .clipped()
                        .overlay(alignment: .bottom) { instruction }
                    if session.chosen != nil && !session.measuring { selection }
                    if session.editing && !session.measuring { editActions }
                    controls
                }
                .foregroundStyle(.white)
                .environment(\.colorScheme, .dark)
            }
        }
        .toolbar {
            if !session.source.previewOnly && !session.geometry.meshes.isEmpty {
                ToolbarItem(placement: .topBarTrailing) { ModelExportMenu(session: session) }
            }
        }
        .sheet(item: $sheet) { route in
            LayoutPanel(session: session, route: route)
        }
        .alert(
            L10n.text("모델 파일 확인"),
            isPresented: Binding(
                get: { session.problem != nil },
                set: { if !$0 { session.problem = nil } })
        ) {
            Button(L10n.text("확인")) {}
        } message: {
            Text(session.problem ?? "")
        }
        .confirmationDialog(L10n.text("배치한 가구를 모두 지울까요?"), isPresented: $confirmClear, titleVisibility: .visible) {
            Button(L10n.text("모두 지우기"), role: .destructive) { session.clear() }
        }
    }

    private var empty: some View {
        ContentUnavailableView {
            Label(session.requiresAttachment ? session.name : L10n.text("가구 배치"), systemImage: "cube.transparent")
        } description: {
            Text(
                session.requiresAttachment
                    ? L10n.text("이 공간을 만들 때 사용한 파일을 선택하세요.") : L10n.text("방 치수를 입력하거나 촬영한 공간을 선택하세요."))
        } actions: {
            VStack(spacing: 14) {
                Button(session.requiresAttachment ? L10n.text("GLB 다시 연결") : L10n.text("배치할 공간 추가")) {
                    sheet = .newRoom
                }.buttonStyle(.borderedProminent).accessibilityIdentifier("layout.addRoom")
                if !session.book.targets.isEmpty {
                    Button(L10n.text("공간 선택")) { sheet = .spaces }.buttonStyle(.bordered)
                }
                if !session.source.standalone {
                    Button(L10n.text("원래 모델 보기")) { session.finishEditing() }
                }
            }
        }.environment(\.colorScheme, .dark)
    }

    private var destination: some View {
        HStack {
            Button {
                sheet = .spaces
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "square.3.layers.3d")
                    Text(session.name).lineLimit(1)
                    Image(systemName: "chevron.down").font(.caption2.bold())
                }
            }.accessibilityIdentifier("layout.spaces")
            Spacer()
            if let room = session.target?.room {
                Text(
                    [room.width, room.depth, room.height].map {
                        $0.formatted(.number.precision(.fractionLength(0...1)))
                    }.joined(separator: " × ") + " cm"
                )
                .font(.caption).foregroundStyle(.secondary).minimumScaleFactor(0.7)
            }
            if !session.source.standalone {
                Button(L10n.text("완료")) { session.finishEditing() }
                    .fontWeight(.semibold).accessibilityIdentifier("layout.finish")
            }
        }.font(.subheadline).padding(.horizontal, 18).padding(.top, 8)
    }

    @ViewBuilder private var instruction: some View {
        if let message = session.measuring ? (session.measurement ?? L10n.text("모델에서 두 지점을 선택하세요.")) : session.gap {
            Text(message).font(.subheadline.weight(.medium)).monospacedDigit()
                .padding(.vertical, 9).padding(.horizontal, 14).background(.regularMaterial, in: Capsule()).padding(8)
                .allowsHitTesting(false)
        }
    }

    private func icon(_ name: String, _ symbol: String, _ identifier: String, action: @escaping () -> Void)
        -> some View
    {
        Button(action: action) {
            Image(systemName: symbol).frame(minWidth: 40, minHeight: 44).contentShape(Rectangle())
        }
        .accessibilityLabel(L10n.text(name)).accessibilityIdentifier(identifier)
    }

    private var layers: some View {
        @Bindable var state = session
        let layers = session.geometry.layers
        return Menu {
            if layers.contains("furniture") {
                Toggle(L10n.text("기존 가구"), isOn: $state.original)
                    .disabled(session.hasCopiedFurniture)
                if session.editing && session.items.isEmpty && !session.geometry.originals.isEmpty {
                    Button(L10n.text("현재 배치 복사"), systemImage: "square.on.square") { session.copyOriginals() }
                }
            }
            if layers.contains("upper") { Toggle(L10n.text("전체 높이"), isOn: $state.high) }
            if layers.contains("loft") { Toggle(L10n.text("다락"), isOn: $state.loft) }
        } label: {
            Image(systemName: "square.3.layers.3d").frame(width: 44, height: 44)
        }.accessibilityLabel(L10n.text("표시 항목")).accessibilityIdentifier("metal.layers")
    }

    private var controls: some View {
        HStack(spacing: 8) {
            HStack(spacing: 0) {
                if !session.geometry.layers.isDisjoint(with: ["furniture", "upper", "loft"]) { layers }
                icon(session.measuring ? "측정 종료" : "거리 측정", session.measuring ? "xmark" : "ruler", "metal.measure") {
                    session.measurement = nil
                    session.measuring.toggle()
                }
                icon("시점 초기화", "arrow.counterclockwise", "metal.reset") { session.fit() }
            }.padding(.horizontal, 4).background(.thinMaterial, in: Capsule())
            Spacer(minLength: 0)
            if !session.source.previewOnly && !session.editing && !session.measuring {
                Button {
                    session.startEditing()
                } label: {
                    Label(L10n.text("가구 배치"), systemImage: "sofa").lineLimit(1).minimumScaleFactor(0.8)
                }.buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
                    .accessibilityIdentifier("model.planner")
            } else {
                HStack(spacing: 0) {
                    icon("축소", "minus", "metal.minus") { session.zoom = max(0.25, session.zoom / 1.25) }
                    icon("확대", "plus", "metal.plus") { session.zoom = min(8, session.zoom * 1.25) }
                }.background(.thinMaterial, in: Capsule())
            }
        }.padding(.horizontal, 18).padding(.vertical, 10)
    }

    private var editActions: some View {
        HStack(spacing: 2) {
            icon("실행 취소", "arrow.uturn.backward", "layout.undo") { session.undo() }.disabled(session.past.isEmpty)
            icon("다시 실행", "arrow.uturn.forward", "layout.redo") { session.redo() }.disabled(session.future.isEmpty)
            Spacer()
            Button {
                sheet = .library
            } label: {
                Label(L10n.text("가구 추가"), systemImage: "plus").lineLimit(1)
            }.buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
                .accessibilityIdentifier("layout.library")
            Spacer()
            Menu {
                ForEach(session.items) { item in
                    Button(item.item.name) { session.selected = item.id }
                }
                Button(L10n.text("모두 지우기"), role: .destructive) { confirmClear = true }
            } label: {
                Label("\(session.items.count)", systemImage: "list.bullet").frame(minWidth: 72, minHeight: 44)
            }
            .disabled(session.items.isEmpty).accessibilityIdentifier("layout.items")
        }.padding(.horizontal, 16).padding(.top, 8)
    }

    @ViewBuilder private var selection: some View {
        if let chosen = session.chosen {
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(chosen.item.name).font(.headline).lineLimit(1)
                    Spacer()
                    Text("\(chosen.item.dimensions) · \(Int(chosen.angle))°")
                        .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                }
                if let warning = session.warnings[chosen.id] {
                    Text(warning).font(.caption).foregroundStyle(.orange)
                }
                HStack(spacing: 0) {
                    icon("왼쪽 90도 회전", "rotate.left", "layout.left") { session.turn(90) }
                    icon("오른쪽 90도 회전", "rotate.right", "layout.right") { session.turn(-90) }
                    icon("수정", "slider.horizontal.3", "layout.edit") { sheet = .placed(chosen) }
                    icon("복제", "plus.square.on.square", "layout.duplicate") { session.duplicate() }
                    icon("삭제", "trash", "layout.erase") { session.erase() }.foregroundStyle(.red)
                    Spacer()
                    icon("선택 해제", "xmark", "layout.deselect") { session.selected = nil }
                }
            }.padding(.horizontal, 15).padding(.top, 10).background(
                .thinMaterial, in: RoundedRectangle(cornerRadius: 20)
            )
            .padding(.horizontal, 14)
        }
    }
}
