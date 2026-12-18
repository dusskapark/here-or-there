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
        if let link = studio.captureLink {
            CaptureLinkInspector(studio:studio,link:link)
        } else {properties}
    }

    private var properties: some View {
        VStack(spacing:0) {
            HStack {
                PanelTitle(studio.chosen == nil && studio.shelfPreview == nil ? L10n.text("공간 정보") : L10n.text("가구 속성"))
                Button(L10n.text("속성 닫기"),systemImage:"xmark.circle.fill") {studio.showInspector = false}
                    .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary).help(L10n.text("속성 닫기"))
            }.padding(.horizontal,18).padding(.vertical,14)
            Divider()
            content.id(studio.selected ?? studio.shelfPreview?.id)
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
                if let f = studio.shelfPreview {
                    FurnitureDetails(studio:studio,item:f)
                } else if let placed = studio.chosen {
                    FurnitureDetails(studio:studio,item:placed.item,placement:placed)
                    if studio.canTransform {itemPanel(placed)}
                } else if let space = studio.space {
                    Group {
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
                    LabeledContent(AIText.pick("보기","View"),value:studio.layoutTitle)
                    LabeledContent(AIText.pick("배치된 가구","Placed items"),value:"\(studio.visibleItems.count)")
                    LabeledContent(AIText.pick("고정 가구","Fixed items"),value:"\(studio.visibleItems.filter(\.item.isFixed).count)")
                    if studio.layer == .edit {
                        Button(L10n.text("이름 변경…")) {studio.sheet = .variants}.buttonStyle(.link)
                    }
                    if !studio.visibleItems.isEmpty {
                        Text(AIText.pick("가구를 선택하면 사진과 배치 설정이 여기에 표시됩니다.","Select furniture to see photos and placement settings."))
                            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                    }
                } else {
                    Text(L10n.text("공간을 열면 치수와 배치 목록을 볼 수 있습니다.")).foregroundStyle(.secondary)
                }
            }.padding(18)
        }
    }

    @ViewBuilder private func itemPanel(_ p: PlacedItem) -> some View {
        Divider()
        Text(AIText.pick("위치와 회전","Position & Rotation")).font(.headline)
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
            field("X (cm)",p.x*100) { value in if studio.selected == p.id {studio.edit {$0.x = value/100}} }
            field("Z (cm)",p.z*100) { value in if studio.selected == p.id {studio.edit {$0.z = value/100}} }
            field(L10n.text("회전 (°)"),p.angle) { value in if studio.selected == p.id {studio.edit {$0.angle = value}} }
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

struct PlacementPicker: View {
    let studio: Studio
    let copies: [PlacedItem]
    private let text = AIText.pick

    var body: some View {
        Menu {
            ForEach(Array(copies.enumerated()),id:\.element.id) {index,p in
                Button {
                    studio.inspectPlacement(p.id)
                } label: {
                    let title = text("배치 \(index+1)","Placement \(index+1)")
                    Label("\(title)  ·  X \(Int((p.x*100).rounded())) / Z \(Int((p.z*100).rounded())) cm",
                          systemImage:studio.selected == p.id ? "checkmark" : "scope")
                }
            }
        } label: {
            if let index = copies.firstIndex(where:{$0.id == studio.selected}) {
                Label(text("배치 \(index+1) / \(copies.count)","Placement \(index+1) / \(copies.count)"),systemImage:"scope")
            } else {
                Label(text("위치 선택 (\(copies.count)개)","Choose placement (\(copies.count))"),systemImage:"scope")
            }
        }.controlSize(.large)
    }
}

private struct FurnitureDetails: View {
    let studio:Studio
    let item:Furnishing
    var placement:PlacedItem?
    @State private var classifying = false
    @State private var sourceID: UUID?
    private let text = AIText.pick
    private var related:[PlacedItem] {studio.placements(of:item.id)}
    private var local:Furnishing? {studio.review.first{$0.id == item.id}}
    private var sources: [Furnishing] {
        let source = local == nil ? studio.libraryPhotoSource(item.id) : studio.space
        return source?.observations(of:item.id) ?? []
    }
    private var mayClassify:Bool {
        placement != nil || local != nil
    }

    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            FurnitureSummary(item:item,inspector:true,group:studio.space?.captureGroup(for:item.id))
            if related.count > 1 {
                PlacementPicker(studio:studio,copies:related)
            } else if let placement, !studio.browsingRoom {
                Button(text("공간에서 보기","Show in space"),systemImage:"scope") {
                    studio.inspectPlacement(placement.id)
                }.buttonStyle(.link)
            }
            let captures = sources
            let source = captures.first(where:{$0.id == sourceID}) ?? captures.first ?? local
            if captures.count > 1, let source {
                HStack {
                    let total = captures.reduce(0) {$0 + (studio.reviewPhotos[$1.id]?.count ?? 0)}
                    Label(text("촬영 \(captures.count)개","\(captures.count) captures"),systemImage:"link").fontWeight(.medium)
                    if total > 0 {Text(text("사진 \(total)장","\(total) photos")).foregroundStyle(.secondary)}
                    Spacer(minLength:4)
                    if placement?.modelIndex != nil {manageLink}
                }.font(.callout)
                let picker = Picker(text("촬영 선택","Choose capture"),selection:Binding(
                    get:{source.id},set:{sourceID = $0}
                )) {
                    ForEach(captures) {c in
                        Text([c.displayGroup,c.displayTitle].filter{!$0.isEmpty}.joined(separator:" · ")).tag(c.id)
                    }
                }.labelsHidden().accessibilityIdentifier("capture.link.source")
                if captures.count == 2 {picker.pickerStyle(.segmented)}
                else {picker.pickerStyle(.menu)}
            }
            photos(source)
            if placement?.modelIndex != nil, let local, captures.count < 2 {
                HStack(spacing:6) {
                    Label(local.displayTitle,systemImage:"link").lineLimit(1)
                    Spacer(minLength:4)
                    manageLink
                }.font(.callout)
            }
            if placement?.modelIndex != nil, let source {
                Divider()
                CaptureDimensions(model:item,capture:source)
                Divider()
            }
            if mayClassify {
                HStack {
                    if let owner = item.owner {Text(owner.label).foregroundStyle(.secondary)}
                    Label(item.mobilityLabel,systemImage:item.isFixed ? "lock.fill" : "arrow.up.and.down.and.arrow.left.and.right")
                        .foregroundStyle(item.isFixed ? Color.orange : Color.secondary)
                    Spacer()
                    Button(classifying ? L10n.text("취소") : text("분류 변경","Classify")) { classifying.toggle() }
                        .buttonStyle(.link)
                }.font(.callout)
                if classifying {
                    ClassificationForm(studio:studio,item:item,meshIndex:placement?.modelIndex) {classifying = false}
                }
            }
            if item.isFixed {
                Label(text("고정 가구는 위치와 회전을 변경할 수 없습니다.","This item’s position and rotation are fixed."),systemImage:"lock")
                    .foregroundStyle(.orange).font(.callout).fixedSize(horizontal:false,vertical:true)
                if placement == nil {Text(text("원래 위치의 가구를 선택해 촬영 사진을 연결하세요.","Select the original object and link the capture.")).font(.caption)}
            } else if let p = placement {
                if studio.layer == .original {
                    Button(text("사본에서 편집","Edit a copy"),systemImage:"square.on.square") {
                        studio.activateOriginal(p.id)
                    }.studioButton(prominent:true).controlSize(.large)
                }
            } else {
                Divider()
                if let mode = studio.placementMode {
                    if mode == .noAutomaticFit {
                        Text(text("통로를 확보할 자리를 자동으로 찾지 못했습니다.","No spot with enough clearance was found."))
                            .foregroundStyle(.secondary).font(.callout).fixedSize(horizontal:false,vertical:true)
                    }
                    Label(text("캔버스에서 놓을 위치를 클릭하세요.","Click a spot on the canvas."),systemImage:"cursorarrow.click")
                        .foregroundStyle(.tint)
                } else {
                    Button {
                        studio.beginPlacement(item)
                    } label: {
                        Label(related.isEmpty ? text("위치 직접 지정","Choose a spot") : text("하나 더 배치","Place another"),
                              systemImage:"cursorarrow.click").frame(maxWidth:.infinity)
                    }.studioButton(prominent:true).controlSize(.large).disabled(studio.space == nil)
                    Button(text("자동 배치","Place automatically"),systemImage:"wand.and.stars") {
                        studio.add(item)
                    }.studioButton().disabled(studio.space == nil)
                }
                if let link = try? ProductDraft.link(item.url) {Link(L10n.text("상품 페이지 열기"),destination:link)}
            }
        }.frame(maxWidth:.infinity,alignment:.leading)
    }

    private var manageLink: some View {
        Button(text("촬영 추가·관리","Add or manage")) {studio.compareCaptures()}
            .buttonStyle(.link).accessibilityIdentifier("capture.link.manage")
    }

    @ViewBuilder private func photos(_ selected: Furnishing?) -> some View {
        if let candidate = selected,let photos = studio.reviewPhotos[candidate.id],!photos.isEmpty {
            PhotoViewer(studio:studio,furnishing:candidate,matches:photos,
                        height:204)
                .id("\(candidate.id)-\(studio.photoRevision)")
            HStack {
                Button(text("촬영에서 보기","View capture"),systemImage:"viewfinder") {
                    studio.showReview(focusing:candidate.id)
                }.buttonStyle(.link).font(.callout).foregroundStyle(.tint)
                Spacer()
                Text(candidate.displayGroup)
                if candidate.needsCheck { Text(L10n.text("치수 확인 필요")).foregroundStyle(.orange) }
            }.font(.caption).foregroundStyle(.secondary)
        } else if let source = studio.libraryPhotoSource(item.id) {
            LibraryPhotos(studio:studio,item:selected ?? item,source:source).id(selected?.id ?? item.id)
        } else if local != nil {
            Button(text("촬영에서 보기","View capture"),systemImage:"viewfinder") {
                studio.showReview(focusing:selected?.id ?? item.id)
            }.buttonStyle(.link)
            Button(L10n.text("원본 ZIP 연결…"),systemImage:"photo.badge.plus") {studio.pickPhotos()}
                .buttonStyle(.link)
        } else if placement?.modelIndex != nil, !studio.review.isEmpty {
            Button {
                studio.compareCaptures()
            } label: {
                HStack(spacing:11) {
                    Image(systemName:"photo.on.rectangle.angled").font(.title2).foregroundStyle(.tint)
                    VStack(alignment:.leading,spacing:4) {
                        Text(text("촬영 가구 연결","Link capture")).fontWeight(.semibold)
                        Text(text("여러 촬영 선택 · \(studio.review.count)개","Select captures · \(studio.review.count)"))
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer(minLength:0)
                    Image(systemName:"chevron.right").font(.caption.bold()).foregroundStyle(.secondary)
                }.padding(13).contentShape(Rectangle())
            }.buttonStyle(.plain).reviewSurface().accessibilityIdentifier("capture.link.open")
        } else {
            Label(text("연결된 사진 없음","No linked photos"),systemImage:"photo").font(.callout).foregroundStyle(.secondary)
        }
    }
}

/// Read thumbnails only for the selected item. Keep another home's photos
/// out of the active project's export, capture review and AI requests.
private struct LibraryPhotos: View {
    let studio: Studio
    let item: Furnishing
    let source: Space
    @State private var matches: [PhotoMatch]?
    var body: some View {
        let directory = studio.disk.photos(source.id)
        Group {
            if let matches, !matches.isEmpty {
                PhotoViewer(studio:studio,furnishing:item,matches:matches,
                            height:204,sourceDirectory:directory)
                Label(source.name,systemImage:"house").foregroundStyle(.secondary).font(.caption)
            } else if matches == nil {
                ProgressView().controlSize(.small)
            } else {
                Label(AIText.pick("연결된 사진 없음","No linked photos"),systemImage:"photo")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .task(id:item.id) {
            let id = item.id
            let result = await Task.detached(priority:.userInitiated) {CapturePhotos.read(directory)[id] ?? []}.value
            if !Task.isCancelled {matches = result}
        }
    }
}
