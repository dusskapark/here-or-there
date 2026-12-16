import SwiftUI

struct LibraryPanel: View {
    @Bindable var studio: Studio
    @State private var query = ""
    @State private var removing: Space?
    var matches: [Furnishing] {
        let list = studio.showExamples ? ProductDraft.catalog : studio.shelfItems
        guard !query.isEmpty else {return list}
        return list.filter { ($0.name+" "+$0.group+" "+$0.article+" "+$0.label).localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        GeometryReader {g in
            let compact = g.size.height < 790
            VStack(alignment:.leading,spacing:compact ? 11 : 18) {
                spaces
                HStack {
                    Text(L10n.text("가구 보관함")).font(.system(size:compact ? 20 : 23,weight:.bold))
                    Spacer()
                    Menu {
                        Button(L10n.text("상품 링크로 추가…"),systemImage:"link") {studio.sheet = .product}
                        Button(L10n.text("직접 입력…"),systemImage:"square.and.pencil") {studio.sheet = .manual}
                        Button(L10n.text("촬영 가구 가져오기…"),systemImage:"viewfinder") {studio.openPanel(inventoryOnly:true)}
                    } label: {
                        Image(systemName:"plus").font(.system(size:15,weight:.medium))
                            .frame(width:30,height:30)
                    }.menuStyle(.borderlessButton).menuIndicator(.hidden).controlSize(.large).fixedSize()
                        .frame(width:31,height:31).floatingSurface(radius:16).accessibilityLabel(L10n.text("가구 추가"))
                        .help(L10n.text("상품 링크, 직접 입력, 촬영 파일"))
                }.padding(.top,compact ? 4 : 12)
                GlassChoice(title:L10n.text("가구 출처"),selection:$studio.showExamples,
                            options:[(false,L10n.text("내 가구"),""),(true,L10n.text("기본 가구"),"")],height:compact ? 39 : 45)
                    .onChange(of:studio.showExamples) {_,_ in query = ""; studio.highlighted = nil}
                HStack(spacing:9) {
                    Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
                    TextField(L10n.text("검색"),text:$query).textFieldStyle(.plain).font(.system(size:15)).accessibilityLabel(L10n.text("가구 검색"))
                    if !query.isEmpty {
                        Button(L10n.text("지우기"),systemImage:"xmark.circle.fill") {query = ""}.buttonStyle(.plain).labelStyle(.iconOnly)
                    }
                }
                .padding(.horizontal,13).frame(height:compact ? 36 : 42)
                .background(.black.opacity(0.16),in:RoundedRectangle(cornerRadius:13))
                .overlay(RoundedRectangle(cornerRadius:13).strokeBorder(.white.opacity(0.16)))
                Button {
                    if studio.showExamples {studio.sheet = .product}
                    else if !candidates.isEmpty {studio.showReview()}
                    else {studio.openPanel(inventoryOnly:true)}
                } label: {
                    HStack(spacing:10) {
                        Image(systemName:studio.showExamples ? "link" : "photo.on.rectangle.angled").font(.system(size:18))
                        Text(studio.showExamples ? L10n.text("상품 링크로 추가") : candidates.isEmpty ? L10n.text("촬영 가구 가져오기") : L10n.text("촬영 가구 {0}개", candidates.count))
                            .font(.system(size:15,weight:.medium))
                        Spacer()
                        Image(systemName:"chevron.right").font(.system(size:13,weight:.medium)).foregroundStyle(.secondary)
                    }.padding(.horizontal,13).frame(height:compact ? 43 : 54).contentShape(Rectangle())
                }.buttonStyle(.plain).reviewSurface()
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:5) {
                        let contents = matches
                        let aiItems = contents.filter { $0.source == "ai" }
                        if !aiItems.isEmpty {
                            Label(L10n.text("AI로 만든 가구"),systemImage:"sparkles").font(.headline).padding(.horizontal,10)
                            ForEach(aiItems) {item in ShelfRow(studio:studio,item:item,compact:compact || g.size.width < 302)}
                            if aiItems.count < contents.count {
                                Text(L10n.text("내 가구")).font(.headline).padding(.horizontal,10).padding(.top,8)
                            }
                        }
                        ForEach(contents.filter { $0.source != "ai" }) {item in
                            ShelfRow(studio:studio,item:item,compact:compact || g.size.width < 302)
                        }
                        if contents.isEmpty { empty }
                    }
                }.scrollIndicators(.hidden).padding(.horizontal,-8).id(studio.showExamples)
                    .onChange(of:studio.index.inventory.first?.id) { _,_ in
                        if studio.index.inventory.first?.source == "ai" {query = ""}
                    }
            }.padding(.top,9).padding(.horizontal,17).padding(.bottom,10)
        }
        .confirmationDialog(L10n.text("공간을 삭제할까요?"),isPresented:Binding(get:{removing != nil},set:{if !$0 {removing = nil}}),presenting:removing) {space in
            Button(L10n.text("공간 삭제"),role:.destructive) {Task {await studio.removeSpace(space.id)}}
        } message: {space in
            Text(L10n.text("{0}의 앱 사본, 사진 미리보기와 배치안이 삭제됩니다. 원본 파일과 등록한 가구는 유지됩니다.", space.name))
        }
    }

    private var candidates:[Furnishing] {studio.space?.candidates ?? []}
    private var spaces: some View {
        Menu {
            if !studio.index.spaces.isEmpty {
                Section(L10n.text("내 공간")) {
                    ForEach(studio.index.spaces) { s in
                        Button {Task {await studio.switchTo(s)}} label: {
                            Label(s.name,systemImage:s.id == studio.index.selected ? "checkmark" : "house")
                        }
                    }
                }
                Divider()
            }
            Button(AIText.results,systemImage:"square.stack.3d.up") {studio.togglePanel(.results)}
            if let url = AIText.sampleURL {
                Button(AIText.example,systemImage:"sofa") {Task {await studio.open(url)}}
            }
            Button(L10n.text("새 공간 만들기…"),systemImage:"plus") {studio.sheet = .room}
            Button(L10n.text("파일 가져오기…"),systemImage:"square.and.arrow.down") {studio.openPanel()}
            if let space = studio.space {
                Divider()
                Button(L10n.text("공간 삭제…"),systemImage:"trash",role:.destructive) {removing = space}
            }
        } label: {
            HStack(spacing:10) {
                Image(systemName:"house").font(.system(size:20))
                Text(studio.space?.name ?? L10n.text("내 공간")).font(.system(size:18,weight:.semibold)).lineLimit(1)
            }.frame(height:30).contentShape(Rectangle())
        }.menuStyle(.borderlessButton).menuIndicator(.visible).controlSize(.large).font(.system(size:18,weight:.medium)).help(L10n.text("공간 열기 및 전환"))
    }
    private var empty: some View {
        VStack(spacing:12) {
            Text(query.isEmpty ? L10n.text("내 가구로 분류한 가구 또는 보관함에 등록한 가구가 표시됩니다.") : L10n.text("검색 결과가 없습니다."))
                .multilineTextAlignment(.center).foregroundStyle(.secondary).lineSpacing(4).fixedSize(horizontal:false,vertical:true)
            if query.isEmpty {
                Button(L10n.text("가구 직접 입력")) {studio.sheet = .manual}.studioButton()
            }
        }.padding(.horizontal,16).padding(.top,24).frame(maxWidth:.infinity)
    }
}

private struct ShelfRow: View {
    var studio:Studio
    let item:Furnishing
    let compact:Bool
    @State private var hover = false
    private var picked: Bool {studio.highlighted == item.id}
    private var registered: Bool {studio.index.inventory.contains{$0.id == item.id}}
    private var localScan: Bool {studio.space?.candidates.contains{$0.id == item.id} == true}
    var body: some View {
        HStack(spacing:11) {
            FurnitureThumbnail(item:item).frame(width:compact ? 63 : 76,height:compact ? 52 : 62)
            VStack(alignment:.leading,spacing:6) {
                Text(item.title).font(.system(size:compact ? 15 : 17,weight:.semibold)).lineLimit(1)
                if let source = item.aiSource, !source.isEmpty {
                    Text(source).font(.caption).foregroundStyle(item.needsCheck ? Color.orange : .secondary).lineLimit(1)
                }
                Text(item.dimensions).monospacedDigit().font(.system(size:compact ? 12 : 13))
                    .foregroundStyle(.secondary).lineLimit(2).minimumScaleFactor(0.84)
                    .fixedSize(horizontal:false,vertical:true)
            }
            Spacer(minLength:0)
        }
        .padding(.horizontal,10).frame(height:compact ? (item.source == "ai" ? 87 : 71) : 88)
        .background(.white.opacity(picked ? 0.15 : hover ? 0.07 : 0),in:.rect(cornerRadius:19))
        .overlay(RoundedRectangle(cornerRadius:19).strokeBorder(.white.opacity(picked ? 0.24 : 0)))
        .overlay {
            ShelfDrag(item:item,add:{studio.add(item)},pick:{studio.highlighted = item.id})
        }
        .overlay(alignment:.topTrailing) {
            if hover || picked {
                Menu {
                    Button(L10n.text("배치안에 추가"),systemImage:"plus") {studio.add(item)}.disabled(studio.space == nil)
                    if localScan {Button(L10n.text("촬영 사진 보기"),systemImage:"photo") {studio.showReview(focusing:item.id)}}
                    if !registered {
                        Button(L10n.text("치수 확인 및 등록…"),systemImage:"pencil") {studio.sheet = .candidate(item)}
                    } else {
                        Button(L10n.text("등록 해제"),role:.destructive) {studio.removeFromLibrary(item.id)}
                    }
                } label: {Image(systemName:"ellipsis").frame(width:24,height:26)}
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().padding(5)
            }
        }
        .onHover {hover = $0}
        .help((item.group.isEmpty ? "" : item.group + " · ") + item.name + " · " + item.dimensions + L10n.text("  (끌어서 배치 또는 더블클릭)"))
        .accessibilityElement(children:.contain)
        .accessibilityLabel(item.title + " " + item.dimensions)
        .accessibilityAction(named:L10n.text("배치안에 추가")) {studio.add(item)}
    }
}
