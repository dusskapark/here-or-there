import SwiftUI

struct LibraryPanel: View {
    @Bindable var studio: Studio
    private var query: String {studio.libraryQuery}
    var matches: [Furnishing] {
        studio.libraryItems.filter {studio.matchesFurniture($0,query:query)}
    }

    var body: some View {
        GeometryReader {g in
            VStack(alignment:.leading,spacing:10) {
                HStack(spacing: 8) {
                    spaces
                    if let space = studio.space {
                        Button(L10n.text("공간 삭제…"), systemImage: "trash") { studio.spaceToDelete = space }
                            .labelStyle(.iconOnly).buttonStyle(.borderless)
                            .frame(width: 30, height: 30)
                            .help(L10n.text("공간 삭제…"))
                            .accessibilityIdentifier("studio.space.delete")
                            .disabled(!studio.canDeleteSpace)
                    }
                }
                if let link = studio.captureLink {
                    Divider()
                    CaptureLinkList(studio:studio,link:link)
                } else {
                    navigation
                    Divider()
                    shelfContent
                }
                Divider()
                ToolNavigation(studio:studio)
            }.padding(.top,9).padding(.horizontal,14).padding(.bottom,10)
        }
    }

    @ViewBuilder private var shelfContent:some View {
        if studio.panel == .captured {
            CaptureList(studio:studio)
                .frame(maxHeight:.infinity,alignment:.top)
        } else if !studio.onCanvas {
            toolContext
            Spacer(minLength:0)
        } else if studio.browsingRoom && studio.space != nil {
            RoomContents(studio:studio)
        } else {
            if studio.shelf == .presets {
                Button(L10n.text("내 가구"),systemImage:"chevron.left") {studio.showLibrary(.mine)}
                    .buttonStyle(.plain).foregroundStyle(.secondary)
            }
            library
        }
        if studio.onCanvas {
            let count = studio.suggestions.count
            if count > 0 {
                Button {
                    studio.showSuggestions()
                } label: {
                    Label(AIText.pick("같은 가구 후보 \(count)건","Possible matches (\(count))"),
                          systemImage:"square.stack.3d.up")
                        .font(.callout.weight(.medium))
                }.buttonStyle(.link).accessibilityIdentifier("capture.suggestions")
            }
        }
        let remaining = studio.unclassifiedCount
        if studio.panel != .captured && remaining > 0 {
            Button {
                studio.reviewUnclassified()
            } label: {
                Label(AIText.pick("미분류 촬영 기록 \(remaining)개","\(remaining) unclassified records"),systemImage:"tray")
                    .font(.callout)
            }.buttonStyle(.link).frame(maxWidth:.infinity,alignment:.leading)
        }
    }

    @ViewBuilder private var toolContext: some View {
        if studio.panel == .settings {
            VStack(alignment:.leading,spacing:4) {
                Text(L10n.text("설정")).font(.caption.bold()).foregroundStyle(.secondary).padding(8)
                route(AIText.pick("AI 연결 및 공유","AI & Sharing"),"server.rack",active:studio.settingsPath.isEmpty) {
                    studio.openPreferences()
                }
                settingsEntry(.plugins,icon:"puzzlepiece.extension")
                settingsEntry(.diagnostics,icon:"waveform.path.ecg")
                settingsEntry(.about,icon:"info.circle")
            }
        } else if studio.space != nil {
            VStack(alignment:.leading,spacing:12) {
                Text(AIText.pick("현재 배치안","Layout")).font(.caption.bold()).foregroundStyle(.secondary)
                Label(studio.layoutTitle,systemImage:"square.3.layers.3d").font(.headline)
                LabeledContent(AIText.pick("배치된 가구","Placed items"),value:"\(studio.visibleItems.count)")
                if !studio.review.isEmpty {
                    Button(L10n.text("촬영 가구 {0}개 보기",studio.captureRecords.count),systemImage:"viewfinder") {
                        studio.showReview()
                    }.buttonStyle(.link)
                }
            }.padding(10)
        }
    }

    private func settingsEntry(_ page:StudioSettingsPage,icon:String) -> some View {
        route(page.title,icon,active:studio.settingsPath.first == page) {studio.openPreferences(page)}
    }

    private var navigation: some View {
        VStack(spacing:4) {
            if studio.space != nil {
                route(AIText.pick("이 공간의 가구","In this space"),"square.3.layers.3d",
                      active:studio.onCanvas && studio.browsingRoom) {
                    studio.showRoom()
                }
            }
            route(L10n.text("내 가구"),"sofa",
                  active:studio.onCanvas && studio.shelf != .presets && (!studio.browsingRoom || studio.space == nil)) {
                studio.showLibrary(.mine)
            }
            Menu {
                Button(AIText.pick("촬영에서 추가…","Add from Capture…"),systemImage:"viewfinder") {
                    if studio.review.isEmpty {studio.openPanel(inventoryOnly:true)} else {studio.showReview()}
                }
                Button(L10n.text("기본 가구"),systemImage:"square.grid.2x2") {studio.showLibrary(.presets)}
                Button(L10n.text("상품 링크로 추가…"),systemImage:"link") {studio.returnToCanvas();studio.sheet = .product}
                Button(L10n.text("직접 입력…"),systemImage:"square.and.pencil") {studio.returnToCanvas();studio.sheet = .manual}
            } label: {
                HStack(spacing:9) {
                    Image(systemName:"plus").frame(width:22)
                    Text(studio.panel == .captured ? studio.destinationTitle : L10n.text("가구 추가")).fontWeight(.medium)
                    Spacer()
                    Image(systemName:"chevron.down").font(.caption)
                }.padding(.horizontal,9).frame(height:32).foregroundStyle(Color.accentColor)
            }.menuStyle(.borderlessButton).menuIndicator(.visible)
            .frame(maxWidth:.infinity,alignment:.leading).padding(.horizontal,11).frame(height:32)
            .background(studio.panel == .captured ? Color.accentColor.opacity(0.23) : .clear,in:.rect(cornerRadius:8))
            .accessibilityIdentifier("studio.addFurniture")
        }
    }

    private func route(_ title:String,_ icon:String,active:Bool,action:@escaping ()->Void) -> some View {
        Button(action:action) {
            HStack(spacing:9) {
                Image(systemName:icon).frame(width:22)
                Text(title).fontWeight(.medium)
                Spacer()
                if active && studio.onCanvas && studio.browsingRoom && studio.space != nil {
                    Text("\(studio.visibleItems.count)").font(.caption).foregroundStyle(.secondary)
                }
            }.padding(.horizontal,9).frame(height:34)
                .background(active ? Color.accentColor.opacity(0.28) : .clear,in:.rect(cornerRadius:8))
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    @ViewBuilder private var library: some View {
        FurnitureSearch(query:$studio.libraryQuery)
        if studio.shelf == .presets {
            Button {
                studio.sheet = .product
            } label: {
                HStack(spacing:10) {
                    Image(systemName:"link").font(.system(size:18))
                    Text(L10n.text("상품 링크로 추가"))
                        .font(.system(size:15,weight:.medium))
                    Spacer()
                    Image(systemName:"chevron.right").font(.system(size:13,weight:.medium)).foregroundStyle(.secondary)
                }.padding(.horizontal,13).frame(height:43).contentShape(Rectangle())
            }.buttonStyle(.plain).reviewSurface()
        }
        ScrollViewReader {proxy in
            ScrollView {
                LazyVStack(alignment:.leading,spacing:5) {
                    let contents = matches
                    let aiItems = contents.filter { $0.source == "ai" }
                    if !aiItems.isEmpty {
                        Label(L10n.text("AI로 만든 가구"),systemImage:"sparkles").font(.headline).padding(.horizontal,10)
                        ForEach(aiItems) {item in FurnitureRow(studio:studio,item:item,context:.library).id(item.id)}
                        if aiItems.count < contents.count {
                            Text(L10n.text("내 가구")).font(.headline).padding(.horizontal,10).padding(.top,8)
                        }
                    }
                    ForEach(contents.filter { $0.source != "ai" }) {item in
                        FurnitureRow(studio:studio,item:item,context:.library).id(item.id)
                    }
                    if contents.isEmpty { empty }
                }
            }.scrollIndicators(.hidden).id(studio.shelf)
            .onChange(of:studio.focusedFurnitureID,initial:true) {_,id in
                if let id {proxy.scrollTo(id,anchor:.center)}
            }
        }
    }

    private var spaces: some View {
        let title = studio.space?.name ?? L10n.text("내 공간")
        return Menu {
            if !studio.index.spaces.isEmpty {
                Section(L10n.text("내 공간")) {
                    ForEach(studio.index.spaces) { s in
                        Toggle(s.name,isOn:Binding(get:{studio.index.selected == s.id},set:{selected in
                            if selected {Task {await studio.switchTo(s)}}
                            else {studio.returnToCanvas()}
                        }))
                    }
                }
                Divider()
            }
            Button(AIText.results,systemImage:"square.stack.3d.up") {studio.togglePanel(.results)}
            if let url = AIText.sampleURL {
                Button(AIText.example,systemImage:"sofa") {Task {await studio.open(url)}}
            }
            Button(L10n.text("새 공간 만들기…"),systemImage:"plus") {studio.sheet = .room}
            Button(AIText.openFiles,systemImage:"square.and.arrow.down") {studio.openPanel()}
            if let space = studio.space {
                Divider()
                Button(L10n.text("공간 삭제…"),systemImage:"trash",role:.destructive) {studio.spaceToDelete = space}
                    .disabled(!studio.canDeleteSpace)
            }
        } label: {
            HStack(spacing:6) {
                Image(systemName:"house").font(.body).accessibilityHidden(true)
                Text(title).font(.system(size:17,weight:.semibold))
                    .lineLimit(1).minimumScaleFactor(0.83).truncationMode(.middle)
                Image(systemName:"chevron.down").font(.caption2.bold()).accessibilityHidden(true)
            }.frame(maxWidth:.infinity,minHeight:30,alignment:.leading).contentShape(Rectangle())
        }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
            .accessibilityLabel(title).accessibilityIdentifier("studio.spaces")
            .help(title + " · " + L10n.text("공간 열기 및 전환"))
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

private struct RoomContents: View {
    @Bindable var studio: Studio
    private var filter:String {studio.roomFilter}
    private let text = AIText.pick

    var body: some View {
        let items = studio.visibleItems.filter {studio.matchesFurniture($0.item,query:filter)}
        let unplaced = studio.unplaced.filter {studio.matchesFurniture($0,query:filter)}
        VStack(alignment:.leading,spacing:10) {
            FurnitureSearch(query:$studio.roomFilter)
            ScrollViewReader {proxy in
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:3) {
                        Text(studio.layoutTitle).font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(6)
                        if items.isEmpty && (filter.isEmpty || unplaced.isEmpty) {
                            Text(filter.isEmpty ? text("내 가구에서 가구를 끌어 놓으세요.","Drag an item from My Furniture.") : L10n.text("검색 결과가 없습니다."))
                                .font(.callout).foregroundStyle(.secondary).padding(6)
                        }
                        ForEach(items) { p in
                            FurnitureRow(studio:studio,item:p.item,context:.placement(p.id)).id(p.id)
                        }
                        if !unplaced.isEmpty {
                            DisclosureGroup(isExpanded:Binding(get:{studio.unplacedExpanded || !filter.isEmpty},
                                                               set:{studio.unplacedExpanded = $0})) {
                                if unplaced.contains(where:{!$0.isFixed}) {
                                    Text(text("캔버스로 끌어서 배치하세요.","Drag onto the canvas to place."))
                                        .font(.caption).foregroundStyle(.secondary)
                                        .padding(.vertical,5)
                                }
                                ForEach(unplaced) {f in
                                    FurnitureRow(studio:studio,item:f,context:.unplaced).id(f.id)
                                }
                            } label: {
                                HStack {
                                    Text(text("아직 배치하지 않은 가구","Not placed"))
                                    Spacer()
                                    Text("\(unplaced.count)").monospacedDigit()
                                }.font(.callout.weight(.medium)).foregroundStyle(.secondary)
                            }.padding(.vertical,9)
                        }
                    }
                }
                .onChange(of:studio.selected ?? studio.shelfPreview?.id,initial:true) {_,id in
                    if let id {proxy.scrollTo(id,anchor:.center)}
                }
            }
        }.frame(maxHeight:.infinity,alignment:.top)
    }
}
