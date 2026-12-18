import SwiftUI
import ImageIO

/// Selecting a scan is independent of the selection on the Metal canvas.
struct CaptureList: View {
    var studio: Studio
    @State private var confirmRemoval = false
    @FocusState private var listFocused: Bool

    private var groups: [String] {
        Set(studio.review.map(\.displayGroup)).filter { !$0.isEmpty }.sorted {
            $0.localizedStandardCompare($1) == .orderedAscending
        }
    }
    private var selection: Binding<UUID?> {
        Binding(get:{studio.panel == .captured ? studio.focusedCandidate : nil},
                set:{if let id = $0 {studio.focusCapture(id)}})
    }
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            if studio.review.isEmpty {
                ContentUnavailableView {
                    Label(L10n.text("촬영 가구 없음"),systemImage:"viewfinder")
                } actions: {
                    Button(L10n.text("촬영 가구 가져오기…")) {studio.openPanel(inventoryOnly:true)}
                        .studioButton(prominent:true)
                }
            } else {
                filters
                let items = studio.filteredCapture
                let left = studio.unsortedCapture.count
                HStack(spacing:8) {
                    Text(AIText.pick("촬영 기록 \(items.count)개",items.count == 1 ? "1 capture" : "\(items.count) captures")).foregroundStyle(.primary.opacity(0.8))
                    Spacer()
                    let unsetOnly = studio.captureFilter.owner == .unset
                    Button(unsetOnly ? AIText.pick("모든 소유자","All owners") :
                           AIText.pick("소유자 미지정 \(left)개","Owner unset (\(left))")) {
                        changeOwner(unsetOnly ? .all : .unset)
                    }.buttonStyle(.link).disabled(left == 0 && !unsetOnly)
                    manage
                }.font(.callout.weight(.medium))
                if items.isEmpty {
                    ContentUnavailableView {
                        Label(left == 0 && studio.captureFilter.owner == .unset
                              ? AIText.pick("소유자 지정 완료","All owners assigned") : L10n.text("해당하는 가구가 없습니다"),
                              systemImage:left == 0 && studio.captureFilter.owner == .unset ? "checkmark.circle":"line.3.horizontal.decrease.circle")
                    } actions: {
                        Button(L10n.text("필터 초기화")) {studio.filterCapture(CaptureFilter())}.studioButton()
                    }
                } else {
                    ScrollViewReader { proxy in
                        List(items,selection:selection) { f in
                            row(f).tag(f.id).id(f.id)
                        }
                        .listStyle(.sidebar).scrollContentBackground(.hidden).padding(.horizontal,-13)
                        .focused($listFocused)
                        .onAppear {listFocused = true}
                        .onChange(of:studio.focusedCandidate,initial:true) {_,id in
                            if let id {proxy.scrollTo(id)}
                        }
                    }
                }
            }
        }
        .confirmationDialog(L10n.text("촬영 원본 연결을 해제할까요?"),isPresented:$confirmRemoval) {
            Button(L10n.text("연결 해제"),role:.destructive) {
                do {try studio.removePhotos()} catch {studio.photoIssue = error.localizedDescription}
            }
        } message: {
            Text(L10n.text("앱에 저장한 이 공간의 원본 사본과 미리보기를 지웁니다. 직접 저장한 ZIP과 가구 분류는 유지됩니다."))
        }
    }

    private func changeOwner(_ owner:CaptureFilter.Owner) {
        studio.filterCapture(CaptureFilter(group:studio.captureFilter.group,owner:owner))
    }

    private var filters: some View {
        HStack(spacing:8) {
            Picker(L10n.text("촬영 구간명"),selection:Binding(get:{studio.captureFilter.group},set:{
                studio.filterCapture(CaptureFilter(group:$0,owner:studio.captureFilter.owner))
            })) {
                Text(L10n.text("촬영 전체 구간")).tag(nil as String?)
                ForEach(groups,id:\.self) {Text($0).tag(Optional($0))}
            }.frame(maxWidth:.infinity,alignment:.leading)
            Picker(L10n.text("소유자"),selection:Binding(get:{studio.captureFilter.owner},set:changeOwner)) {
                ForEach(CaptureFilter.Owner.allCases,id:\.self) {Text($0.label).tag($0)}
            }.frame(maxWidth:.infinity,alignment:.trailing)
        }.labelsHidden().pickerStyle(.menu).controlSize(.regular)
    }

    private var manage: some View {
        Menu {
            Button(L10n.text("원본 ZIP에서 사진 연결…"),systemImage:"paperclip") {studio.pickPhotos()}
            Button(L10n.text("다른 촬영 파일 가져오기…"),systemImage:"square.and.arrow.down") {
                studio.openPanel(inventoryOnly:true)
            }
            if !studio.reviewPhotos.isEmpty || studio.hasCapture {
                Divider()
                Button(L10n.text("촬영 원본 연결 해제…"),systemImage:"trash",role:.destructive) {confirmRemoval = true}
            }
        } label: {
            Image(systemName:"ellipsis.circle").font(.title3)
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel(L10n.text("촬영 파일 관리")).help(L10n.text("촬영 파일 관리"))
    }

    private func row(_ f: Furnishing) -> some View {
        let item = studio.libraryVersion(of:f)
        return HStack(spacing:11) {
            if let match = studio.cover(in:studio.album(f.id)) {
                Still(url:studio.photoURL(match),pixels:160,fill:true)
                    .id("\(match.file)-\(studio.photoRevision)")
                    .frame(width:55,height:55).clipShape(.rect(cornerRadius:9))
            } else {ItemGlyph(item:item,size:55)}
            VStack(alignment:.leading,spacing:4) {
                HStack(spacing:5) {
                    Text(item.displayTitle).font(.system(size:15,weight:.semibold)).lineLimit(1)
                    if studio.classificationDrafts[f.id] != nil {
                        Image(systemName:"pencil.circle.fill").foregroundStyle(.orange)
                            .accessibilityLabel(AIText.pick("저장 전","Unsaved"))
                            .help(AIText.pick("저장하지 않은 분류","Unsaved classification"))
                    }
                }
                Text(item.dimensions).monospacedDigit().lineLimit(1).minimumScaleFactor(0.85)
                Text([f.displayGroup,CaptureFilter.Owner(f.owner).label].filter{!$0.isEmpty}.joined(separator:"  ·  "))
                    .foregroundStyle(.primary.opacity(0.8)).lineLimit(1)
            }.font(.system(size:12))
            Spacer(minLength:0)
        }.padding(.vertical,6).contentShape(Rectangle())
    }
}

private extension Studio {
    func photoURL(_ match: PhotoMatch) -> URL {CapturePhotos.imageURL(match,directory:photoDirectory)}
}

struct PhotoViewer: View {
    let studio: Studio
    let furnishing: Furnishing
    let album: CaptureAlbum
    private var matches: [PhotoMatch] {album.matches}
    @State private var previewOrdinal: Int?
    private var ordinal: Int {
        get {
            let selected = allowsCoverChange ? studio.viewingPhoto[album.id] : comparison?.previewOrdinals[album.id] ?? previewOrdinal
            if let selected, matches.contains(where:{$0.ordinal == selected}) {return selected}
            return cover?.ordinal ?? matches[0].ordinal
        }
        nonmutating set {
            if allowsCoverChange {studio.viewingPhoto[album.id] = newValue}
            else if let comparison {comparison.previewOrdinals[album.id] = newValue}
            else {previewOrdinal = newValue}
        }
    }
    let height: CGFloat
    var sourceDirectory: URL?
    var allowsCoverChange = true
    var comparison: CaptureLink?
    private var cover: PhotoMatch? {
        studio.cover(in:album)
    }
    private func imageURL(_ photo: PhotoMatch) -> URL {
        CapturePhotos.imageURL(photo,directory:sourceDirectory ?? studio.photoDirectory)
    }
    @State private var outline = true
    @State private var enlarged = false
    private var position: Int {matches.firstIndex(where:{$0.ordinal == ordinal}) ?? 0}
    private var match: PhotoMatch {matches[position]}
    private func step(_ delta: Int) { ordinal = matches[(position + matches.count + delta) % matches.count].ordinal }

    var body: some View {
        VStack(spacing:10) {
            stage.frame(height:height)
            thumbnails
            controls
        }
        .sheet(isPresented:$enlarged) {
            VStack(spacing:14) {
                HStack {
                    Text([furnishing.displayTitle,album.group == nil ? furnishing.displayGroup : ""].filter{!$0.isEmpty}.joined(separator:"  ·  ")).font(.headline)
                    Spacer()
                    Button(L10n.text("닫기")) {enlarged = false}.studioButton().keyboardShortcut(.cancelAction)
                }
                stage
                controls
            }.padding(20).frame(width:min((NSScreen.main?.visibleFrame.width ?? 1024)-80,1120),
                                height:min((NSScreen.main?.visibleFrame.height ?? 800)-80,980))
        }
    }

    @State private var thumbnailColumns = 6
    private var thumbnails: some View {
        let current = match.file
        let star = cover?.file
        let columns = min(matches.count,thumbnailColumns)
        let canScroll = matches.count > columns * 2
        return ScrollViewReader {proxy in
            ScrollView(.vertical) {
                LazyVGrid(columns:Array(repeating:GridItem(.flexible(minimum:24,maximum:60),spacing:6),
                                        count:columns),alignment:.leading,spacing:6) {
                    ForEach(Array(matches.enumerated()),id:\.element.file) {i,photo in
                        Button {ordinal = photo.ordinal} label: {
                            Still(url:imageURL(photo),pixels:186,fill:true)
                                .frame(maxWidth:.infinity).frame(height:46).clipShape(.rect(cornerRadius:8))
                                .overlay {if current == photo.file {RoundedRectangle(cornerRadius:8).strokeBorder(.white,lineWidth:3)}}
                                .overlay {if current == photo.file {RoundedRectangle(cornerRadius:8).strokeBorder(.tint,lineWidth:2)}}
                                .overlay(alignment:.topTrailing) {
                                    if star == photo.file {
                                        Image(systemName:"star.fill").font(.caption2).foregroundStyle(.yellow)
                                            .shadow(color:.black,radius:2).padding(5)
                                    }
                                }
                        }.buttonStyle(.plain).id(photo.file)
                            .accessibilityLabel(L10n.text("촬영 사진 {0}",album.group == nil ? photo.ordinal : i+1))
                            .accessibilityAddTraits(current == photo.file ? .isSelected : [])
                    }
                }
            }.scrollDisabled(!canScroll)
                .onChange(of:current,initial:true) {_,file in if canScroll {proxy.scrollTo(file)}}
        }.frame(height:matches.count > columns ? 98 : 46)
            .onGeometryChange(for:Int.self) {size in
                max(6,Int((size.size.width + 6) / 44))
            } action: {thumbnailColumns = $0}
    }

    private var stage: some View {
        ZStack {
            Color(white:0.11)
            Still(url:imageURL(match),pixels:1400,rect:outline ? match.rect : nil)
                .id(match.file).contentShape(Rectangle()).onTapGesture(count:2) {enlarged.toggle()}
            VStack {
                HStack {
                    Text("\(position+1) / \(matches.count)").monospacedDigit().font(.callout.weight(.medium))
                        .padding(.horizontal,13).frame(height:32).floatingSurface(radius:18)
                    Spacer()
                    if !enlarged {
                        Button(L10n.text("크게 보기"),systemImage:"arrow.up.left.and.arrow.down.right") {enlarged = true}
                            .labelStyle(.iconOnly).photoControl().help(L10n.text("사진 크게 보기"))
                    }
                }.frame(height:38)
                Spacer()
                if matches.count > 1 {
                    HStack {
                        Button(L10n.text("이전 사진"),systemImage:"chevron.left") {step(-1)}
                            .keyboardShortcut(.leftArrow,modifiers:[]).help(L10n.text("이전 사진  ←"))
                        Spacer()
                        Button(L10n.text("다음 사진"),systemImage:"chevron.right") {step(1)}
                            .keyboardShortcut(.rightArrow,modifiers:[]).help(L10n.text("다음 사진  →"))
                    }.labelStyle(.iconOnly).photoControl()
                }
                Spacer()
                Color.clear.frame(height:38).allowsHitTesting(false)
            }.padding(12).studioGroup()
        }.clipShape(.rect(cornerRadius:16)).contentShape(Rectangle())
    }
    private var controls: some View {
        HStack(spacing:10) {
            if enlarged {Text(L10n.text("사진 {0}", album.group == nil ? match.ordinal : position+1)).foregroundStyle(.secondary).font(.callout)}
            if match.rect != nil {
                Toggle(L10n.text("위치 표시"),isOn:$outline).toggleStyle(.switch).controlSize(.small)
                    .help(L10n.text("카메라와 가구의 측정 위치로 계산한 영역입니다. 가려진 물건이나 잘못 인식한 가구가 있을 수 있습니다."))
            } else {
                Text(L10n.text("주변 사진")).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength:0)
            if allowsCoverChange {
                let saved = cover == match
                Button(saved ? L10n.text("대표 사진") : L10n.text("대표로 설정"),systemImage:saved ? "star.fill" : "star") {
                    studio.setCover(match,in:album)
                }.disabled(saved).lineLimit(1)
            }
        }.studioButton().studioGroup()
    }
}

/// Subsample at decode time. Never reuse a previous item's pixels while a new file loads.
struct Still: View {
    let url: URL
    let pixels: Int
    var fill = false
    var rect: [Double]?
    var focusRect: [Double]?
    @State private var bitmap: CGImage?
    @State private var failed = false

    // Small list icons fill their tile. Comparison cards allow letterboxing so that
    // even a full-height cabinet or a wide sofa retains its complete projected bounds.
    static func thumbnailCrop(size:CGSize,x:CGFloat,y:CGFloat,fill:Bool,focusRect:[Double]?) -> (scale:CGFloat,offset:CGSize) {
        guard let r = focusRect, r.count == 4, r[2] > 0, r[3] > 0, x > 0, y > 0 else {
            return (fill ? max(x,y) : min(x,y),.zero)
        }
        let minimum = fill ? max(x,y) : min(x,y)
        let scale = max(minimum,min(3*max(x,y),x/(1.12*r[2]),y/(1.12*r[3])))
        func offset(_ center:CGFloat,_ length:CGFloat,_ fit:CGFloat) -> CGFloat {
            let rendered = length*scale/fit, edge = max(0,(rendered-length)/2)
            return min(edge,max(-edge,(0.5-center)*rendered))
        }
        return (scale,CGSize(width:offset(r[0]+0.5*r[2],size.width,x),
                             height:offset(r[1]+0.5*r[3],size.height,y)))
    }

    var body: some View {
        GeometryReader { g in
            if let bitmap {
                let w = CGFloat(bitmap.width), h = CGFloat(bitmap.height)
                let x = g.size.width/w, y = g.size.height/h
                let crop = Self.thumbnailCrop(size:g.size,x:x,y:y,fill:fill,focusRect:focusRect)
                let width = w*crop.scale, height = h*crop.scale
                Image(decorative:bitmap,scale:1).resizable().frame(width:width,height:height)
                    .overlay(alignment:.topLeading) {
                        if let r = rect, r.count == 4 {
                            RoundedRectangle(cornerRadius:7)
                                .strokeBorder(.cyan,lineWidth:2.5)
                                .shadow(color:.black.opacity(0.85),radius:2)
                                .frame(width:width*r[2],height:height*r[3])
                                .offset(x:width*r[0],y:height*r[1])
                        }
                    }
                    .position(x:g.size.width/2+crop.offset.width,y:g.size.height/2+crop.offset.height)
            } else {
                ZStack {
                    Color.secondary.opacity(0.13)
                    if failed {Image(systemName:"photo.badge.exclamationmark").foregroundStyle(.secondary)}
                }
            }
        }.clipped()
        .task(id:url) {
            bitmap = nil
            failed = false
            let sourceURL = url, limit = pixels
            let image = await Task.detached(priority:fill ? .utility : .userInitiated) { () -> CGImage? in
                guard let source = CGImageSourceCreateWithURL(sourceURL as CFURL,nil) else {return nil}
                let options: [CFString:Any] = [kCGImageSourceCreateThumbnailFromImageAlways:true,
                                              kCGImageSourceThumbnailMaxPixelSize:limit,
                                              kCGImageSourceShouldCacheImmediately:true]
                return CGImageSourceCreateThumbnailAtIndex(source,0,options as CFDictionary)
            }.value
            if !Task.isCancelled {bitmap = image;failed = image == nil}
        }
    }
}
