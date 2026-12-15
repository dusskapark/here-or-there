import SwiftUI

private struct DimensionFields: View {
    @Binding var width: Float
    @Binding var depth: Float
    @Binding var height: Float
    var body: some View {
        HStack(spacing:12) {
            field("가로 (cm)",$width)
            field("깊이 (cm)",$depth)
            field("높이 (cm)",$height)
        }
    }
    private func field(_ label:String,_ value:Binding<Float>) -> some View {
        VStack(alignment:.leading,spacing:5) {
            Text(label).foregroundStyle(.secondary).font(.callout)
            TextField(label,value:value,format:.number.precision(.fractionLength(0...2)))
                .labelsHidden().textFieldStyle(.roundedBorder)
        }
    }
}

struct RoomForm: View {
    var studio: Studio
    @Environment(\.dismiss) private var dismiss
    @State private var room = MeasuredRoom(name:"새 집",width:420,depth:360,height:260)
    var body: some View {
        VStack(alignment:.leading,spacing:18) {
            Label("새 공간 만들기",systemImage:"square.dashed").font(.title2.bold())
            TextField("공간 이름",text:$room.name).textFieldStyle(.roundedBorder)
            DimensionFields(width:$room.width,depth:$room.depth,height:$room.height)
            Text("벽 안쪽 기준으로 방의 가로, 깊이와 천장 높이를 입력하세요.").foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("취소") {dismiss()}.keyboardShortcut(.cancelAction)
                Button("공간 만들기") {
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
        return space.designs.contains {$0.id != space.design.id && $0.name == cleanName}
    }
    var body: some View {
        VStack(alignment:.leading,spacing:16) {
            Text("배치안 이름 변경").font(.headline)
            TextField("이름",text:$name).textFieldStyle(.roundedBorder)
            if duplicate {Text("이미 사용 중인 이름입니다.").font(.caption).foregroundStyle(.orange)}
            HStack {
                Spacer()
                Button("취소") {dismiss()}.keyboardShortcut(.cancelAction)
                Button("변경") {studio.space?.design.name = cleanName;studio.persist();dismiss()}
                    .disabled(cleanName.isEmpty || cleanName.count>36 || duplicate).keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width:360).onAppear {name = studio.space?.design.name ?? ""}
    }
}

struct ItemForm: View {
    var studio: Studio
    let mode: StudioSheet
    @Environment(\.dismiss) private var dismiss
    @State private var draft: Furnishing
    @State private var link = ""
    @State private var warning: String?
    @State private var loading = false
    @State private var queried = false
    @State private var lookup: Task<Void,Never>?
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
    var isLink: Bool {if case .ikea = mode {return true};return false}
    private func search() {
        lookup?.cancel()
        let input = link
        warning = nil;queried = false;loading = true
        lookup = Task {
            defer { if !Task.isCancelled {loading = false} }
            do {
                let product = try await IkeaMeasurements.lookup(input)
                if Task.isCancelled {return}
                draft = product;draft.id = UUID();queried = true
                if !draft.valid {warning = "제품 페이지에서 빠진 치수를 확인하고 직접 입력하세요."}
            } catch {
                if Task.isCancelled {return}
                if let address = try? IkeaMeasurements.link(input) {
                    draft = Furnishing(name:"",type:"other",width:0,depth:0,height:0,source:"ikea",url:address.absoluteString)
                    queried = true;warning = "조회할 수 없습니다. 상품명과 치수를 직접 입력하세요."
                } else {warning = "IKEA 공식 사이트의 상품 링크를 붙여넣으세요."}
            }
        }
    }
    private func save(_ place: Bool) {
        if isEdit {studio.edit {$0.item = draft}}
        else {studio.register(draft,place:place)}
        dismiss()
        if place {studio.sheet = nil}
    }
    var body: some View {
        VStack(alignment:.leading,spacing:17) {
            Label(isEdit ? "배치한 가구 편집" : isLink ? "IKEA 상품 추가" : "가구 등록",systemImage:isLink ? "link":"sofa")
                .font(.title2.bold())
            if isLink {
                HStack {
                    TextField("https://www.ikea.com/sg/en/p/…",text:$link)
                        .textFieldStyle(.roundedBorder)
                        .onChange(of:link) {_,_ in
                            lookup?.cancel();queried = false;warning = nil;loading = false
                        }
                        .onSubmit {search()}
                    if loading {ProgressView().controlSize(.small)}
                    Button("조회") {search()}.disabled(link.isEmpty || loading)
                }
                if !queried {
                    Text("내장 목록에 없는 상품은 조회할 때 IKEA에서 확인합니다. 상품 링크만 전송됩니다.")
                        .foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                    HStack {
                        ForEach(IkeaMeasurements.catalog.prefix(3)) {item in
                            Button(item.title) {link = item.url}
                        }
                    }
                }
            }
            if let warning {Text(warning).foregroundStyle(.orange)}
            if !isLink || queried {
                if !draft.group.isEmpty {Text(draft.group + " · 측정값을 확인하고 필요하면 수정하세요.").foregroundStyle(.secondary)}
                if !draft.article.isEmpty {Text("IKEA   " + draft.article).font(.headline).foregroundStyle(.secondary)}
                HStack {
                    ItemGlyph(item:draft,size:48)
                    TextField("가구 이름",text:$draft.name).textFieldStyle(.roundedBorder)
                    Picker("종류",selection:$draft.type) {
                        ForEach(Furnishing.kinds,id:\.self) {kind in
                            Text(Furnishing(name:"",type:kind,width:1,depth:1,height:1).label).tag(kind)
                        }
                    }.labelsHidden().frame(width:100)
                }
                DimensionFields(width:$draft.width,depth:$draft.depth,height:$draft.height)
                HStack(spacing:14) {
                    ForEach(Furnishing.colors,id:\.self) {color in
                        Button {draft.color = color} label: {
                            Circle().fill(Color(studio:color)).frame(width:27,height:27)
                                .overlay(Circle().stroke(Color.secondary.opacity(0.18)))
                                .overlay {if color == draft.color {Image(systemName:"checkmark").foregroundStyle(.white).shadow(radius:1)}}
                        }.buttonStyle(.plain).accessibilityLabel("색상 " + color)
                    }
                }
                Text(draft.source == "model" ? "종류·치수·색상을 변경하면 선택한 가구를 입력한 치수의 기본 모형으로 바꿉니다." :
                     isEdit ? "이 배치안에서 선택한 가구에만 적용됩니다." : "입력한 외곽 치수로 3D 모형을 만듭니다.")
                    .foregroundStyle(.secondary).font(.callout)
            }
            HStack {
                Button("취소") {dismiss()}.keyboardShortcut(.cancelAction)
                Spacer()
                if !isLink || queried {
                    if !isEdit && studio.space != nil {
                        Button("보관함에 등록") {save(false)}.disabled(!draft.valid)
                    }
                    Button(isEdit ? "변경 저장" : studio.space == nil ? "보관함에 등록" : "등록하고 배치") {save(!isEdit && studio.space != nil)}
                        .studioButton(prominent:true).keyboardShortcut(.defaultAction).disabled(!draft.valid)
                }
            }
        }.padding(24).frame(width:505)
            .onDisappear {lookup?.cancel()}
    }
}
