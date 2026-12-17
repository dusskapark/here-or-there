import SwiftUI

extension Color {
    init(studio hex: String) {
        let code = UInt32(hex.dropFirst(),radix:16) ?? 0x84A0AC
        self.init(.sRGB,red:Double((code>>16)&255)/255,green:Double((code>>8)&255)/255,blue:Double(code&255)/255)
    }
}

struct ItemGlyph: View {
    var item: Furnishing
    var size: CGFloat = 42
    var body: some View {
        let color = Color(studio:item.color)
        RoundedRectangle(cornerRadius:size*0.26).fill(color.opacity(0.17))
            .overlay {
                Image(systemName:item.icon)
                    .font(.system(size:size*0.51))
                    .foregroundStyle((item.color == "#E9E7DF" ? Color.gray : color).gradient).shadow(color:.black.opacity(0.12),radius:1.1,y:1)
            }
            .frame(width:size,height:size)
    }
}

private struct PanelTitle: View {
    let name: String
    var detail: String?
    init(_ name:String,_ detail:String? = nil) {self.name = name;self.detail = detail}
    var body: some View {
        HStack {
            Text(name).font(.headline)
            Spacer()
            if let detail {Text(detail).font(.caption).foregroundStyle(.secondary)}
        }
    }
}

struct PropertiesPanel: View {
    @Bindable var studio: Studio
    var body: some View {
        VStack(spacing:0) {
            HStack {
                PanelTitle(studio.chosen == nil ? L10n.text("공간 정보") : L10n.text("가구 속성"))
                Button(L10n.text("속성 닫기"),systemImage:"xmark.circle.fill") {studio.showInspector = false}
                    .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary).help(L10n.text("속성 닫기"))
            }.padding(.horizontal,18).padding(.vertical,14)
            Divider()
            content.id(studio.selected)
            if studio.space != nil {
                Divider()
                VStack(alignment:.leading,spacing:8) {
                    Label(L10n.text("이 Mac에 자동 저장"),systemImage:"internaldrive")
                    Text(L10n.text("가구는 외곽 치수에 맞춘 모형입니다. 문이 열리는 범위와 통로는 직접 확인하세요."))
                        .fixedSize(horizontal:false,vertical:true)
                }
                .font(.caption).foregroundStyle(.secondary)
                .frame(maxWidth:.infinity,alignment:.leading)
                .padding(.horizontal,18).padding(.vertical,14)
            }
        }
    }

    private var content: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:17) {
                if let space = studio.space {
                    if let placed = studio.chosen {
                        itemPanel(placed)
                        Divider()
                    } else {
                        VStack(alignment:.leading,spacing:7) {
                            Image(systemName:"square.3.layers.3d").font(.largeTitle.weight(.light)).foregroundStyle(.tint)
                            Text(space.name).font(.title3.bold())
                            if let room = space.room {
                                Text([room.width,room.depth,room.height].map{$0.formatted(.number.precision(.fractionLength(0...1)))}.joined(separator:" × ") + " cm")
                                    .foregroundStyle(.secondary).font(.callout)
                            } else {
                                Text(L10n.text("GLB  ·  바닥 위치 추정")).foregroundStyle(.secondary)
                            }
                            if studio.hasCapture {
                                Label(L10n.text("촬영 원본 연결됨"),systemImage:"paperclip")
                                    .font(.callout).foregroundStyle(.secondary)
                            }
                        }.frame(maxWidth:.infinity,alignment:.leading).padding(14)
                            .background(Color.accentColor.opacity(0.055),in:RoundedRectangle(cornerRadius:14))
                        if !space.candidates.isEmpty {
                            Button {
                                studio.showReview()
                            } label: {
                                Label(L10n.text("촬영 가구 {0}개 보기", space.candidates.count),systemImage:"photo.on.rectangle.angled")
                            }.studioButton()
                        }
                        if studio.supportsLevels || studio.supportsLoft {
                            VStack(spacing:12) {
                                if studio.supportsLevels {
                                    Toggle(isOn:$studio.high) {Text(L10n.text("전체 높이")).frame(maxWidth:.infinity,alignment:.leading)}
                                }
                                if studio.supportsLoft {
                                    Toggle(isOn:$studio.loft) {Text(L10n.text("다락")).frame(maxWidth:.infinity,alignment:.leading)}
                                }
                            }.toggleStyle(.switch)
                        }
                        Divider()
                    }
                    if studio.layer == .original && !studio.originals.isEmpty {
                        Button {studio.activateOriginal()} label: {
                            Label(L10n.text("현재 배치를 복사해 편집"),systemImage:"square.on.square").frame(maxWidth:.infinity)
                        }.controlSize(.large).studioButton(prominent:true)
                    }
                    HStack {
                        PanelTitle(space.design.displayName,L10n.text("{0}개", studio.items.count))
                        Menu {
                            Button(L10n.text("이름 변경…")) {studio.sheet = .variants}
                            Button(L10n.text("빈 배치안 만들기")) {studio.newDesign(copy:false)}
                            Button(L10n.text("복제")) {studio.newDesign(copy:true)}
                        } label: {Image(systemName:"ellipsis.circle")}.menuStyle(.borderlessButton).fixedSize()
                    }
                    if studio.items.isEmpty {
                        VStack(alignment:.leading,spacing:12) {
                            Text(L10n.text("보관함에서 가구를 끌어 놓으면 빈 공간에 새 배치가 시작됩니다."))
                                .foregroundStyle(.secondary).lineSpacing(3).fixedSize(horizontal:false,vertical:true)
                            if space.candidates.isEmpty {
                                Button(L10n.text("촬영 가구 가져오기…"),systemImage:"square.and.arrow.down") {studio.openPanel(inventoryOnly:true)}
                            }
                        }
                    } else {
                        let warnings = studio.warnings
                        ForEach(studio.items) {p in
                            Button {
                                studio.layer = .edit;studio.select(p.id)
                            } label: {
                                HStack {
                                    ItemGlyph(item:p.item,size:31)
                                    Text(p.item.displayTitle).lineLimit(1)
                                    Spacer()
                                    if warnings[p.id] != nil {Image(systemName:"exclamationmark.triangle.fill").foregroundStyle(.orange)}
                                }.padding(6).contentShape(Rectangle()).background(p.id == studio.selected ? Color.accentColor.opacity(0.12) : .clear,in:RoundedRectangle(cornerRadius:10))
                            }.buttonStyle(.plain)
                        }
                    }
                } else {
                    Text(L10n.text("공간을 열면 치수와 배치 목록을 볼 수 있습니다.")).foregroundStyle(.secondary)
                }
            }.padding(18)
        }
    }

    @ViewBuilder private func itemPanel(_ p: PlacedItem) -> some View {
        HStack {
            FurnitureThumbnail(item:p.item).frame(width:57,height:49)
            VStack(alignment:.leading,spacing:4) {
                Text(p.item.displayTitle).font(.headline).lineLimit(2)
                Text(p.item.dimensions).font(.caption).foregroundStyle(.secondary)
            }
        }
        if let source = p.item.aiSource {
            Label(source.isEmpty ? L10n.text("AI로 만든 가구") : L10n.text("AI로 만든 가구 · ") + source,systemImage:"sparkles")
                .font(.callout).foregroundStyle(p.item.needsCheck ? Color.orange : .secondary)
        }
        if let message = studio.warnings[p.id] {
            Label(message,systemImage:"exclamationmark.triangle.fill").foregroundStyle(.orange).font(.callout)
        } else {
            Label(L10n.text("감지된 겹침 없음"),systemImage:"checkmark.circle.fill").foregroundStyle(.green).font(.callout)
        }
        HStack {
            field("X (cm)",p.x*100) { value in studio.edit {$0.x = value/100} }
            field("Z (cm)",p.z*100) { value in studio.edit {$0.z = value/100} }
            field(L10n.text("회전 (°)"),p.angle) { value in studio.edit {$0.angle = value} }
        }
        HStack(spacing:10) {
            Button(L10n.text("왼쪽 회전"),systemImage:"rotate.left") {studio.edit {$0.angle += 90}}
            Button(L10n.text("오른쪽 회전"),systemImage:"rotate.right") {studio.edit {$0.angle -= 90}}
            Button(L10n.text("복제"),systemImage:"plus.square.on.square") {studio.duplicate()}
            Button(L10n.text("삭제"),systemImage:"trash",role:.destructive) {studio.delete()}
        }.labelStyle(.iconOnly).studioButton().studioGroup()
        Button(L10n.text("치수 및 색상 편집…"),systemImage:"slider.horizontal.3") {studio.sheet = .edit(p)}.studioButton()
        if let link = try? ProductDraft.link(p.item.url) {
            Link(L10n.text("상품 페이지 열기"),destination:link)
        }
    }
    private func field(_ label: String, _ value: Float, set: @escaping(Float)->Void) -> some View {
        VStack(alignment:.leading) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            TextField(label,value:Binding(get:{value},set:set),format:.number.precision(.fractionLength(0...1)))
                .textFieldStyle(.roundedBorder).labelsHidden()
        }
    }
}
