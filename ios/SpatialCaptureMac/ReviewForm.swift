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
                    Text(L10n.text("가구 {0}개",items.count)).foregroundStyle(.primary.opacity(0.8))
                    Spacer()
                    Button(L10n.text("미분류 {0}개",left)) {
                        changeOwner(studio.captureFilter.owner == .unset ? .all : .unset)
                    }.buttonStyle(.link).disabled(left == 0 && studio.captureFilter.owner != .unset)
                    manage
                }.font(.callout.weight(.medium))
                if items.isEmpty {
                    ContentUnavailableView {
                        Label(left == 0 && studio.captureFilter.owner == .unset
                              ? L10n.text("분류 완료") : L10n.text("해당하는 가구가 없습니다"),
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
        }.labelsHidden().pickerStyle(.menu).controlSize(.large)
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
            if let match = studio.cover(f.id) {
                Still(url:studio.photoURL(match),pixels:160,fill:true)
                    .id("\(match.file)-\(studio.photoRevision)")
                    .frame(width:55,height:55).clipShape(.rect(cornerRadius:9))
            } else {ItemGlyph(item:item,size:55)}
            VStack(alignment:.leading,spacing:4) {
                Text(item.displayTitle).font(.system(size:15,weight:.semibold)).lineLimit(1)
                Text(item.dimensions).monospacedDigit().lineLimit(1).minimumScaleFactor(0.85)
                Text([f.displayGroup,CaptureFilter.Owner(f.owner).label].filter{!$0.isEmpty}.joined(separator:"  ·  "))
                    .foregroundStyle(.primary.opacity(0.8)).lineLimit(1)
            }.font(.system(size:12))
            Spacer(minLength:0)
        }.padding(.vertical,6).contentShape(Rectangle())
    }
}

struct CaptureInspector: View {
    var studio: Studio

    var body: some View {
        if let f = studio.currentCandidate {
            let item = studio.libraryVersion(of:f)
            VStack(spacing:0) {
                HStack(spacing:2) {
                    Text(item.displayTitle).font(.title2.bold()).lineLimit(1)
                        .accessibilityAddTraits(.isHeader).accessibilityIdentifier("capture.title")
                    Spacer()
                    StudioIcon(L10n.text("가구 편집"),"pencil",size:16) {studio.sheet = .candidate(item)}
                    StudioIcon(L10n.text("닫기"),"xmark.circle.fill",size:16) {studio.panel = nil}
                        .foregroundStyle(.secondary)
                }.padding(.trailing,-6)
                HStack(spacing:5) {
                    Text([f.displayGroup,item.dimensions].filter{!$0.isEmpty}.joined(separator:"  ·  "))
                        .monospacedDigit().lineLimit(1).minimumScaleFactor(0.84)
                    Spacer(minLength:0)
                    if item.needsCheck {
                        let warning = f.confidence == "low" ? L10n.text("치수 확인 필요") : L10n.text("붙박이 여부 확인")
                        Image(systemName:"info.circle").help(warning).accessibilityLabel(warning)
                    }
                }.font(.callout).foregroundStyle(.primary.opacity(0.8)).padding(.bottom,14)
                GeometryReader { geo in
                    ScrollView {
                        VStack(alignment:.leading,spacing:14) {
                            if let issue = studio.photoIssue {
                                Label(issue,systemImage:"exclamationmark.triangle.fill").foregroundStyle(.orange)
                            }
                            let height = max(175,min(geo.size.width * 1.34,geo.size.height - 265))
                            if let matches = studio.reviewPhotos[f.id], let first = matches.first {
                                PhotoViewer(studio:studio,furnishing:item,matches:matches,
                                            ordinal:studio.cover(f.id)?.ordinal ?? first.ordinal,height:height)
                                    .id("\(f.id)-\(studio.photoRevision)")
                            } else {
                                VStack(spacing:12) {
                                    Image(systemName:"photo.badge.plus").font(.largeTitle).foregroundStyle(.secondary)
                                    Text(L10n.text("이 가구에 연결된 사진이 없습니다")).font(.headline)
                                    Button(L10n.text("원본 ZIP 연결…")) {studio.pickPhotos()}.studioButton()
                                }.frame(maxWidth:.infinity).frame(height:height)
                                    .background(.quaternary.opacity(0.45),in:.rect(cornerRadius:14))
                            }
                            Divider()
                            ownership(f)
                        }.frame(maxWidth:.infinity)
                    }.scrollBounceBehavior(.basedOnSize)
                }
                HStack {
                    Spacer()
                    if studio.unsortedCapture.contains(where:{$0.id != f.id}) {
                        Button {studio.nextUnsorted()} label:{
                            HStack(spacing:6) {
                                Text(L10n.text("다음 미분류"))
                                Image(systemName:"chevron.right").font(.caption.bold())
                            }
                        }.buttonStyle(.link).accessibilityIdentifier("capture.next")
                    }
                }.padding(.top,10)
            }.padding(.horizontal,16).padding(.top,10).padding(.bottom,17)
        }
    }

    private func ownership(_ f: Furnishing) -> some View {
        VStack(alignment:.leading,spacing:9) {
            Text(L10n.text("소유자")).font(.headline)
            GlassChoice(title:L10n.text("소유자"),selection:Binding(get:{CaptureFilter.Owner(f.owner)},
                        set:{studio.assign($0.value,to:f.id)}),
                        options:CaptureFilter.Owner.allCases.filter{$0 != .all}.map{($0,$0.label,"")},
                        height:37,typeSize:13)
                .disabled(!studio.canPersist)
            Text(L10n.text("내 것으로 분류하면 내 가구에 표시돼요."))
                .font(.callout).foregroundStyle(.primary.opacity(0.8)).fixedSize(horizontal:false,vertical:true)
        }
    }
}

private extension Studio {
    func photoURL(_ match: PhotoMatch) -> URL {CapturePhotos.imageURL(match,directory:photoDirectory)}
}

private struct PhotoViewer: View {
    let studio: Studio
    let furnishing: Furnishing
    let matches: [PhotoMatch]
    @State var ordinal: Int
    let height: CGFloat
    @State private var outline = true
    @State private var enlarged = false
    private var position: Int {matches.firstIndex(where:{$0.ordinal == ordinal}) ?? 0}
    private var match: PhotoMatch {matches[position]}
    private func step(_ delta: Int) { ordinal = matches[(position + matches.count + delta) % matches.count].ordinal }

    var body: some View {
        VStack(spacing:10) {
            stage.frame(height:height)
            HStack(spacing:6) {
                ForEach(matches,id:\.file) { photo in
                    Button {ordinal = photo.ordinal} label: {
                        Still(url:studio.photoURL(photo),pixels:186,fill:true)
                            .frame(maxWidth:60,maxHeight:.infinity).clipShape(.rect(cornerRadius:9))
                            .overlay {if match == photo {RoundedRectangle(cornerRadius:9).strokeBorder(.white,lineWidth:3)}}
                            .overlay {if match == photo {RoundedRectangle(cornerRadius:9).strokeBorder(.tint,lineWidth:2)}}
                            .overlay(alignment:.topTrailing) {
                                if studio.cover(furnishing.id) == photo {
                                    Image(systemName:"star.fill").font(.caption2).foregroundStyle(.yellow)
                                        .shadow(color:.black,radius:2).padding(6)
                                }
                            }
                    }.buttonStyle(.plain).accessibilityLabel(L10n.text("촬영 사진 {0}", photo.ordinal))
                }
            }.frame(height:48).frame(maxWidth:.infinity,alignment:.leading)
            controls
        }
        .sheet(isPresented:$enlarged) {
            VStack(spacing:14) {
                HStack {
                    Text(furnishing.displayTitle + "  ·  " + furnishing.displayGroup).font(.headline)
                    Spacer()
                    Button(L10n.text("닫기")) {enlarged = false}.studioButton().keyboardShortcut(.cancelAction)
                }
                stage
                controls
            }.padding(20).frame(width:min((NSScreen.main?.visibleFrame.width ?? 1024)-80,1120),
                                height:min((NSScreen.main?.visibleFrame.height ?? 800)-80,980))
        }
    }

    private var stage: some View {
        ZStack {
            Color(white:0.11)
            Still(url:studio.photoURL(match),pixels:1400,rect:outline ? match.rect : nil)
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
            if enlarged {Text(L10n.text("사진 {0}", match.ordinal)).foregroundStyle(.secondary).font(.callout)}
            if match.rect != nil {
                Toggle(L10n.text("위치 표시"),isOn:$outline).toggleStyle(.switch).controlSize(.small)
                    .help(L10n.text("카메라와 가구의 측정 위치로 계산한 영역입니다. 가려진 물건이나 잘못 인식한 가구가 있을 수 있습니다."))
            } else {
                Text(L10n.text("주변 사진")).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength:0)
            let saved = studio.cover(furnishing.id) == match
            Button(saved ? L10n.text("대표 사진") : L10n.text("대표로 설정"),systemImage:saved ? "star.fill" : "star") {
                studio.setCover(match,for:furnishing.id)
            }.disabled(saved).lineLimit(1)
        }.studioButton().studioGroup()
    }
}

/// Subsample at decode time. Never reuse a previous item's pixels while a new file loads.
private struct Still: View {
    let url: URL
    let pixels: Int
    var fill = false
    var rect: [Double]?
    @State private var bitmap: CGImage?
    @State private var failed = false
    var body: some View {
        GeometryReader { g in
            if let bitmap {
                let w = CGFloat(bitmap.width), h = CGFloat(bitmap.height)
                let x = g.size.width/w, y = g.size.height/h
                let scale = fill ? max(x,y) : min(x,y)
                let width = w*scale, height = h*scale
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
                    .position(x:g.size.width/2,y:g.size.height/2)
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
