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
        } else if studio.showingSuggestions && !studio.suggestions.isEmpty {
            VStack(spacing:0) {
                HStack {
                    Button(L10n.text("공간 정보"),systemImage:"chevron.left") {studio.showingSuggestions = false}
                        .buttonStyle(.link)
                    Spacer()
                    Text(AIText.pick("같은 가구 후보","Possible matches")).font(.headline)
                }.padding(.horizontal,18).padding(.vertical,14)
                Divider()
                ScrollView {
                    LazyVStack(spacing:16) {
                        ForEach(studio.suggestions) {proposal in
                            CaptureSuggestionCard(studio:studio,suggestion:proposal,modelKey:nil)
                        }
                    }.padding(18)
                }
            }
        } else {properties}
    }

    private var target: Furnishing? {studio.chosen?.item ?? studio.shelfPreview}

    private var properties: some View {
        VStack(spacing:0) {
            HStack {
                if let target {
                    Text(target.displayTitle).font(.title3.bold()).lineLimit(2)
                    Spacer(minLength:4)
                } else {PanelTitle(L10n.text("공간 정보"))}
                Button(L10n.text("속성 닫기"),systemImage:"xmark.circle.fill") {studio.showInspector = false}
                    .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary).help(L10n.text("속성 닫기"))
            }.padding(.horizontal,18).padding(.vertical,14)
            if let target {
                FurnitureDetails(studio:studio,item:target,placement:studio.chosen)
                    .id(studio.selected ?? target.id)
            } else {
                Divider()
                spaceInfo.id(studio.space?.id)
            }
            if let preview = studio.replacementPreview {
                Divider()
                ReplacementActions(studio:studio,preview:preview)
            } else if studio.space != nil {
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

    @ViewBuilder private func spaceHeader(_ space: Space) -> some View {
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
        let proposals = studio.suggestions
        if !proposals.isEmpty {
            Text(AIText.pick("같은 가구 후보","Possible matches")).font(.headline)
            ForEach(proposals) {proposal in
                CaptureSuggestionCard(studio:studio,suggestion:proposal,modelKey:nil)
            }
        }
        if !space.candidates.isEmpty {
            Button {
                studio.showReview()
            } label: {
                Label(L10n.text("촬영 가구 {0}개 보기", studio.captureRecords.count),systemImage:"photo.on.rectangle.angled")
            }.studioButton()
        }
    }

    private var spaceInfo: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:17) {
                if let space = studio.space {
                    Group {
                        if let metrics = space.reconstruction {
                            ReconstructionOverview(studio:studio,space:space,metrics:metrics)
                            Divider()
                        } else {
                            spaceHeader(space)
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
                    if space.reconstruction == nil {
                        LabeledContent(AIText.pick("배치된 가구","Placed items"),value:"\(studio.visibleItems.count)")
                    }
                    LabeledContent(AIText.pick("고정 가구","Fixed items"),value:"\(studio.visibleItems.filter(\.item.isFixed).count)")
                    if studio.layer == .edit {
                        Button(L10n.text("이름 변경…")) {studio.sheet = .variants}.buttonStyle(.link)
                    }
                    if !studio.visibleItems.isEmpty {
                        Text(AIText.pick("가구를 선택하면 3D 미리보기와 배치 설정이 표시됩니다.","Select furniture to preview it in 3D and adjust its placement."))
                            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                    }
                } else {
                    Text(L10n.text("공간을 열면 치수와 배치 목록을 볼 수 있습니다.")).foregroundStyle(.secondary)
                }
            }.padding(18)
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
    @Bindable var studio:Studio
    let item:Furnishing
    var placement:PlacedItem?
    @State private var classifying = false
    private let text = AIText.pick
    private var related:[PlacedItem] {studio.placements(of:item.id)}
    private var local:Furnishing? {studio.captureRecords.first{$0.id == item.id}}
    private var mayClassify:Bool {
        placement != nil || local != nil
    }

    private var tabs: [(Studio.InspectorTab,String,String)] {
        var entries: [(Studio.InspectorTab,String,String)] = [(.placement,text("배치","Layout"),"")]
        if local != nil || (placement?.modelIndex != nil && !studio.review.isEmpty) || studio.libraryPhotoSource(item.id) != nil {
            entries.append((.captures,text("촬영","Captures"),""))
        }
        entries.append((.alternatives,text("대체 가구","Alternatives"),""))
        return entries
    }

    var body: some View {
        let options = tabs
        let tab = options.contains(where:{$0.0 == studio.inspectorTab}) ? studio.inspectorTab : .placement
        VStack(spacing:0) {
            GlassChoice(title:L10n.text("가구 속성"),selection:Binding(get:{tab},set:{studio.inspectorTab = $0}),
                        options:options,height:34,typeSize:13)
                .padding(.horizontal,16).padding(.bottom,12)
            Divider()
            ScrollView {
                VStack(alignment:.leading,spacing:14) {
                    switch tab {
                    case .placement:
                        placementInfo
                    case .captures:
                        captureInfo
                    case .alternatives:
                        FurnitureAlternatives(studio:studio,item:item,placement:placement)
                    }
                }.frame(maxWidth:.infinity,alignment:.leading).padding(16)
            }.id(tab)
        }
        .onChange(of:tab) {_,_ in classifying = false}
    }

    @ViewBuilder private var captureInfo: some View {
        if let key = placement?.modelIndex,
           let suggestion = studio.suggestions.first(where:{$0.modelKeys.contains(key)}) {
            CaptureSuggestionCard(studio:studio,suggestion:suggestion,modelKey:key)
        }
        let album = studio.album(item.id)
        if album.group != nil {
            HStack {
                let count = studio.space?.observations(of:item.id).count ?? 1
                Label(text("촬영 \(count)개 · 사진 \(album.matches.count)장","\(count) scans · \(album.matches.count) photos"),
                      systemImage:"photo.on.rectangle").fontWeight(.medium)
                Spacer(minLength:4)
                if placement?.modelIndex != nil {manageLink}
            }.font(.callout)
        }
        photos(album)
        if placement?.modelIndex != nil, let local, album.group == nil {
            HStack(spacing:6) {
                Label(local.displayTitle,systemImage:"link").lineLimit(1)
                Spacer(minLength:4)
                manageLink
            }.font(.callout)
            Divider()
            CaptureDimensions(model:item,capture:local)
            Divider()
        }
    }

    private func dimension(_ label:String, _ value: Float) -> some View {
        VStack(spacing:4) {
            Text(label).font(.callout).foregroundStyle(.primary.opacity(0.76))
            Text(value.formatted(.number.precision(.fractionLength(0...1))) + " cm")
                .font(.body.weight(.semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
        }.frame(maxWidth:.infinity)
    }

    @ViewBuilder private var placementInfo: some View {
        FurnitureTurntable(item:item,mesh:placement.flatMap(studio.inspectorMesh))
            .id(item.id)
        HStack(spacing:4) {
            dimension(text("가로","Width"),item.width)
            Divider()
            dimension(text("깊이","Depth"),item.depth)
            Divider()
            dimension(text("높이","Height"),item.height)
        }.fixedSize(horizontal:false,vertical:true)
        Divider()
        VStack(alignment:.leading,spacing:12) {
            if related.count > 1 {
                PlacementPicker(studio:studio,copies:related)
            } else if let placement, !studio.browsingRoom {
                Button(text("공간에서 보기","Show in space"),systemImage:"scope") {
                    studio.inspectPlacement(placement.id)
                }.buttonStyle(.link)
            }
            if mayClassify {
                HStack {
                    if let owner = item.owner {Text(owner.label).foregroundStyle(.primary.opacity(0.85))}
                    Label(item.mobilityLabel,systemImage:item.isFixed ? "lock.fill" : "arrow.up.and.down.and.arrow.left.and.right")
                        .foregroundStyle(item.isFixed ? Color.orange : Color.primary.opacity(0.78))
                    Spacer()
                    Button(classifying ? L10n.text("취소") : text("분류 변경","Classify")) { classifying.toggle() }
                        .buttonStyle(.link)
                }.font(.callout)
                if classifying {
                    ClassificationForm(studio:studio,item:item,meshIndex:placement?.modelIndex) {classifying = false}
                }
            }
            if let p = placement {
                if studio.canTransform {
                    itemPanel(p)
                } else {
                    position(p)
                }
            }
            if item.isFixed {
                Label(text("고정 가구는 위치와 회전을 변경할 수 없습니다.","This item’s position and rotation are fixed."),systemImage:"lock")
                    .foregroundStyle(.orange).font(.callout).fixedSize(horizontal:false,vertical:true)
            } else if let p = placement {
                if studio.layer == .original {
                    Button {
                        studio.activateOriginal(p.id)
                    } label: {
                        Label(text("사본에서 배치 편집","Edit layout in a copy"),systemImage:"square.on.square")
                            .frame(maxWidth:.infinity)
                    }.studioButton(prominent:true).controlSize(.large)
                        .disabled(studio.busy || !studio.canPersist)
                        .accessibilityIdentifier("furniture.editCopy")
                }
            } else {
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
            }
            if let link = try? ProductDraft.link(item.url) {Link(L10n.text("상품 페이지 열기"),destination:link)}
            if let source = item.aiSource {
                Label(source.isEmpty ? L10n.text("AI로 만든 가구") : L10n.text("AI로 만든 가구 · ") + source,systemImage:"sparkles")
                    .font(.callout).foregroundStyle(item.needsCheck ? Color.orange : .secondary)
            }
        }.frame(maxWidth:.infinity,alignment:.leading)
    }

    @ViewBuilder private func itemPanel(_ p: PlacedItem) -> some View {
        position(p)
        if let message = studio.warnings[p.id] {
            Label(message,systemImage:"exclamationmark.triangle.fill").foregroundStyle(.orange).font(.callout)
        } else {
            Label(L10n.text("감지된 겹침 없음"),systemImage:"checkmark.circle.fill").foregroundStyle(.green).font(.callout)
        }
        HStack(spacing:10) {
            Button(L10n.text("왼쪽 회전"),systemImage:"rotate.left") {studio.edit {$0.angle += 90}}
            Button(L10n.text("오른쪽 회전"),systemImage:"rotate.right") {studio.edit {$0.angle -= 90}}
            Button(L10n.text("복제"),systemImage:"plus.square.on.square") {studio.duplicate()}
            Button(L10n.text("삭제"),systemImage:"trash",role:.destructive) {studio.delete()}
        }.labelStyle(.iconOnly).studioButton().studioGroup()
        Button(L10n.text("치수 및 색상 편집…"),systemImage:"slider.horizontal.3") {studio.sheet = .edit(p)}.studioButton()
    }

    private func position(_ p: PlacedItem) -> some View {
        VStack(alignment:.leading,spacing:9) {
            HStack {
                Text(text("위치와 회전","Position & Rotation")).font(.headline)
                Spacer(minLength:6)
                if !studio.canTransform {
                    Label(text("읽기 전용","Read only"),systemImage:"lock")
                        .font(.callout).foregroundStyle(.primary.opacity(0.72))
                }
            }
            HStack {
                field("X (cm)",p.x*100) {value in if studio.selected == p.id {studio.edit {$0.x = value/100}}}
                field("Z (cm)",p.z*100) {value in if studio.selected == p.id {studio.edit {$0.z = value/100}}}
                field(L10n.text("회전 (°)"),p.angle) {value in if studio.selected == p.id {studio.edit {$0.angle = value}}}
            }
        }
    }

    private func field(_ label: String, _ value: Float, set: @escaping(Float)->Void) -> some View {
        VStack(alignment:.leading) {
            Text(label).font(.callout).foregroundStyle(.primary.opacity(0.76))
            if studio.canTransform {
                TextField(label,value:Binding(get:{value},set:set),format:.number.precision(.fractionLength(0...1)))
                    .textFieldStyle(.roundedBorder).labelsHidden()
            } else {
                Text(value,format:.number.precision(.fractionLength(0...1))).monospacedDigit()
                    .frame(maxWidth:.infinity,alignment:.leading)
            }
        }.frame(maxWidth:.infinity,alignment:.leading)
    }

    private var manageLink: some View {
        Button(text("촬영 추가·관리","Add or manage")) {studio.compareCaptures()}
            .buttonStyle(.link).accessibilityIdentifier("capture.link.manage")
    }

    @ViewBuilder private func photos(_ album: CaptureAlbum) -> some View {
        if let candidate = local, !album.matches.isEmpty {
            PhotoViewer(studio:studio,furnishing:candidate,album:album,
                        height:204)
                .id("\(candidate.id)-\(studio.photoRevision)")
            HStack {
                Button(text("촬영에서 보기","View capture"),systemImage:"viewfinder") {
                    studio.showReview(focusing:candidate.id)
                }.buttonStyle(.link).font(.callout).foregroundStyle(.tint)
                Spacer()
                if !candidate.displayGroup.isEmpty {Text(candidate.displayGroup)}
                if candidate.needsCheck { Text(L10n.text("치수 확인 필요")).foregroundStyle(.orange) }
            }.font(.caption).foregroundStyle(.secondary)
        } else if let source = studio.libraryPhotoSource(item.id) {
            LibraryPhotos(studio:studio,item:item,source:source).id(item.id)
        } else if local != nil {
            Button(text("촬영에서 보기","View capture"),systemImage:"viewfinder") {
                studio.showReview(focusing:item.id)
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
    @State private var album: CaptureAlbum?
    var body: some View {
        let directory = studio.disk.photos(source.id)
        Group {
            if let album, !album.matches.isEmpty {
                PhotoViewer(studio:studio,furnishing:item,album:album,
                            height:204,sourceDirectory:directory)
                Label(source.name,systemImage:"house").foregroundStyle(.secondary).font(.caption)
            } else if album == nil {
                ProgressView().controlSize(.small)
            } else {
                Label(AIText.pick("연결된 사진 없음","No linked photos"),systemImage:"photo")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .task(id:item.id) {
            let id = item.id
            let result = await Task.detached(priority:.userInitiated) {
                CaptureAlbum(id:id,source:source,photos:CapturePhotos.read(directory))
            }.value
            if !Task.isCancelled {album = result}
        }
    }
}
