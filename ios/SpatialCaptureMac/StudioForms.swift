import SwiftUI

private struct DimensionFields: View {
    @Binding var width: Float
    @Binding var depth: Float
    @Binding var height: Float
    var body: some View {
        HStack(spacing:12) {
            field(L10n.text("가로 (cm)"),$width)
            field(L10n.text("깊이 (cm)"),$depth)
            field(L10n.text("높이 (cm)"),$height)
        }
    }
    private func field(_ label:String,_ value:Binding<Float>) -> some View {
        VStack(alignment:.leading,spacing:5) {
            Text(label).foregroundStyle(.secondary).font(.callout)
            TextField("cm",value:Binding<Float?>(get:{ value.wrappedValue > 0 ? value.wrappedValue : nil },
                                                 set:{ value.wrappedValue = $0 ?? 0 }),
                      format:.number.precision(.fractionLength(0...2))).accessibilityLabel(label)
                .labelsHidden().textFieldStyle(.roundedBorder)
        }
    }
}

struct RoomForm: View {
    var studio: Studio
    @Environment(\.dismiss) private var dismiss
    @State private var room = MeasuredRoom(name:L10n.text("새 집"),width:420,depth:360,height:260)
    var body: some View {
        VStack(alignment:.leading,spacing:18) {
            Label(L10n.text("새 공간 만들기"),systemImage:"square.dashed").font(.title2.bold())
            TextField(L10n.text("공간 이름"),text:$room.name).textFieldStyle(.roundedBorder)
            DimensionFields(width:$room.width,depth:$room.depth,height:$room.height)
            Text(L10n.text("벽 안쪽 기준으로 방의 가로, 깊이와 천장 높이를 입력하세요.")).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button(L10n.text("취소")) {dismiss()}.keyboardShortcut(.cancelAction)
                Button(L10n.text("공간 만들기")) {
                    do {try studio.addRoom(room);dismiss()}
                    catch {studio.error = error.localizedDescription}
                }.keyboardShortcut(.defaultAction)
                    .disabled(room.name.trimmingCharacters(in:.whitespaces).isEmpty || room.name.count > 120 ||
                              ![room.width,room.depth,room.height].allSatisfy{(50...6000).contains($0)})
            }
        }.padding(26).frame(width:470)
    }
}

struct DesignForm: View {
    var studio: Studio
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    private var cleanName: String {name.trimmingCharacters(in:.whitespacesAndNewlines)}
    private var duplicate: Bool {
        guard let space = studio.space else {return false}
        return space.designs.contains {$0.id != space.design.id && $0.displayName == Design.localizedName(cleanName)}
    }
    var body: some View {
        VStack(alignment:.leading,spacing:16) {
            Text(L10n.text("배치안 이름 변경")).font(.headline)
            TextField(L10n.text("이름"),text:$name).textFieldStyle(.roundedBorder)
            if duplicate {Text(L10n.text("이미 사용 중인 이름입니다.")).font(.caption).foregroundStyle(.orange)}
            HStack {
                Spacer()
                Button(L10n.text("취소")) {dismiss()}.keyboardShortcut(.cancelAction)
                Button(L10n.text("변경")) {studio.space?.design.name = cleanName;studio.persist();dismiss()}
                    .disabled(cleanName.isEmpty || cleanName.count>36 || duplicate || cleanName == studio.space?.design.displayName).keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width:360).onAppear {name = studio.space?.design.displayName ?? ""}
    }
}

struct FurnitureSwatch: View {
    let hex: String
    let selected: Bool

    // Choose the higher-contrast checkmark for this sRGB swatch.
    static func usesDarkMark(_ hex: String) -> Bool {
        let code = UInt32(hex.dropFirst(),radix:16) ?? 0x84A0AC
        func linear(_ shift: Int) -> Double {
            let c = Double((code >> shift) & 255) / 255
            return c <= 0.04045 ? c/12.92 : pow((c+0.055)/1.055,2.4)
        }
        let luminance = 0.2126*linear(16) + 0.7152*linear(8) + 0.0722*linear(0)
        return luminance > 0.179
    }

    var body: some View {
        Circle().fill(Color(studio:hex)).frame(width:27,height:27)
            .overlay(Circle().stroke(Color.secondary.opacity(0.18)))
            .overlay {
                if selected {
                    Circle().stroke(.background,lineWidth:2)
                    Circle().inset(by:-3).stroke(.primary,lineWidth:2)
                    Image(systemName:"checkmark").font(.body.bold())
                        .foregroundStyle(Self.usesDarkMark(hex) ? Color.black : Color.white)
                }
            }
    }
}

struct ItemForm: View {
    var studio: Studio
    let mode: StudioSheet
    @Environment(\.dismiss) private var dismiss
    @State private var draft: Furnishing
    @State private var link = ""
    @State private var editedName = false
    @State private var warning: String?
    @State private var details = ""
    @State private var queried = false
    init(studio: Studio, mode: StudioSheet) {
        self.studio = studio;self.mode = mode
        let draft: Furnishing
        switch mode {
        case .edit(let p):draft = p.item
        case .candidate(let f):draft = FurniturePreviews.displayItem(f)
        default:draft = Furnishing(name:"",type:"sofa",width:0,depth:0,height:0)
        }
        _draft = State(initialValue:draft)
    }
    var isEdit: Bool {if case .edit = mode {return true};return false}
    var isCandidate: Bool {if case .candidate = mode {return true};return false}
    var isLink: Bool {if case .product = mode {return true};return false}
    private var previewItem: Furnishing {
        var result = draft
        let example = ProductDraft(name:draft.name,type:draft.type).preview
        if result.width <= 0 {result.width = example.width ?? 60}
        if result.depth <= 0 {result.depth = example.depth ?? 60}
        if result.height <= 0 {result.height = example.height ?? 60}
        return result
    }
    private func readProduct() {
        do {
            editedName = false
            draft = try ProductDraft.read(link:link,details:details).item
            queried = true
            warning = nil
        } catch { warning = error.localizedDescription }
    }
    private func save(_ place: Bool) {
        if case .edit(let old) = mode {
            if old.item.type != draft.type {draft.boxes = nil}
            studio.edit {$0.item = draft}
        }
        else {studio.register(draft,place:place)}
        dismiss()
        if place {studio.sheet = nil}
    }
    var body: some View {
        VStack(alignment:.leading,spacing:17) {
            Label(isEdit ? L10n.text("배치한 가구 편집") : isCandidate ? L10n.text("가구 편집") : isLink ? L10n.text("상품 링크로 추가") : L10n.text("가구 등록"),systemImage:isLink ? "link":"sofa")
                .font(.title2.bold())
            if isLink && !queried {
                VStack(alignment:.leading,spacing:8) {
                    Text(L10n.text("상품 주소")).font(.headline)
                    TextField("https://…",text:$link).textFieldStyle(.roundedBorder)
                    Text(L10n.text("가구 규격")).font(.headline).padding(.top,5)
                    TextField(L10n.text("예) 가로 180 cm, 깊이 90 cm, 높이 75 cm"),text:$details,axis:.vertical)
                        .lineLimit(3...5).textFieldStyle(.roundedBorder)
                    Text(L10n.text("주소나 복사한 규격을 기기에서 읽습니다. 상품 페이지에 접속하지 않으며, 빠진 치수는 다음 단계에서 입력할 수 있습니다."))
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                }
            }
            if isLink && queried {
                HStack {
                    Button(L10n.text("다시 입력"),systemImage:"chevron.left") {queried = false}
                    if let host = URL(string:draft.url)?.host() { Text(host).lineLimit(1).foregroundStyle(.secondary) }
                }
                if !draft.valid {
                    Text(L10n.text("예시 모양입니다. 이름과 빠진 치수를 확인해 주세요.")).foregroundStyle(.secondary)
                }
            }
            if let warning {Text(warning).foregroundStyle(.orange)}
            if !isLink || queried {
                if !draft.group.isEmpty {Text(draft.displayGroup + L10n.text(" · 측정값을 확인하고 필요하면 수정하세요.")).foregroundStyle(.secondary)}
                if !draft.article.isEmpty {Text(L10n.text("상품 번호 ") + draft.article).font(.headline).foregroundStyle(.secondary)}
                HStack {
                    if isLink {
                        FurnitureThumbnail(item:previewItem).frame(width:74,height:60)
                    } else { ItemGlyph(item:draft,size:48) }
                    TextField(L10n.text("가구 이름"),text:Binding(
                        get:{!editedName && draft.source == "scan" ? draft.displayTitle : draft.name},
                        set:{editedName = true; draft.name = $0}
                    )).textFieldStyle(.roundedBorder)
                    Picker(L10n.text("종류"),selection:$draft.type) {
                        ForEach(Furnishing.kinds,id:\.self) {kind in
                            Text(Furnishing(name:"",type:kind,width:1,depth:1,height:1).label).tag(kind)
                        }
                    }.labelsHidden().frame(width:100)
                }
                DimensionFields(width:$draft.width,depth:$draft.depth,height:$draft.height)
                HStack(spacing:14) {
                    ForEach(Furnishing.colors,id:\.self) {color in
                        let selected = color.caseInsensitiveCompare(draft.color) == .orderedSame
                        Button {draft.color = color} label: {
                            FurnitureSwatch(hex:color,selected:selected)
                        }.buttonStyle(.plain).accessibilityLabel(L10n.text("색상 ") + color)
                            .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
                Text(draft.source == "model" ? L10n.text("종류·치수·색상을 변경하면 선택한 가구를 입력한 치수의 기본 모형으로 바꿉니다.") :
                     isEdit ? L10n.text("이 배치안에서 선택한 가구에만 적용됩니다.") : L10n.text("입력한 외곽 치수로 3D 모형을 만듭니다."))
                    .foregroundStyle(.secondary).font(.callout)
            }
            HStack {
                Button(L10n.text("취소")) {dismiss()}.keyboardShortcut(.cancelAction)
                Spacer()
                if isLink && !queried {
                    Button(L10n.text("모형 확인")) {readProduct()}.keyboardShortcut(.defaultAction)
                        .disabled(link.isEmpty && details.isEmpty)
                } else if isCandidate {
                    if studio.space != nil && !draft.isFixed && draft.owner != nil {
                        Button(L10n.text("등록하고 배치")) {save(true)}.disabled(!draft.valid)
                    }
                    Button(L10n.text("변경 저장")) {save(false)}
                        .studioButton(prominent:true).keyboardShortcut(.defaultAction).disabled(!draft.valid)
                } else {
                    if !isEdit && studio.space != nil {
                        Button(L10n.text("보관함에 등록")) {save(false)}.disabled(!draft.valid)
                    }
                    Button(isEdit ? L10n.text("변경 저장") : studio.space == nil ? L10n.text("보관함에 등록") : L10n.text("등록하고 배치")) {save(!isEdit && studio.space != nil)}
                        .studioButton(prominent:true).keyboardShortcut(.defaultAction).disabled(!draft.valid)
                }
            }
        }.padding(24).frame(width:505)
    }
}
