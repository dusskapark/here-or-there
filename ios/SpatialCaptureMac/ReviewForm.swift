import SwiftUI
import ImageIO

struct ReviewForm: View {
    var studio: Studio
    @Environment(\.dismiss) private var dismiss
    @State private var item: Furnishing?
    @State private var group = ""
    @State private var filter = ""
    @State private var selection: UUID?
    @State private var confirmRemoval = false

    private var filtered: [Furnishing] {
        studio.review.filter { f in
            (group.isEmpty || f.group == group) && (filter.isEmpty || (f.owner?.rawValue ?? "unset") == filter)
        }
    }
    private var current: Furnishing? {filtered.first(where:{$0.id == selection}) ?? filtered.first}

    var body: some View {
        VStack(spacing:0) {
            header
            Divider()
            HStack(spacing:0) {
                sidebar.frame(width:300)
                Divider()
                if let f = current {
                    detail(f).id(f.id)
                } else {
                    ContentUnavailableView("해당하는 가구가 없습니다",systemImage:"line.3.horizontal.decrease.circle",
                                           description:Text("소유자 또는 촬영 구간을 변경하세요."))
                        .frame(maxWidth:.infinity,maxHeight:.infinity)
                }
            }
        }
        .frame(width:924,height:min(654,(NSScreen.main?.visibleFrame.height ?? 768)-96))
        .disabled(studio.busy)
        .overlay {
            if studio.busy {
                ZStack {
                    Color.black.opacity(0.08)
                    HStack(spacing:14) {
                        ProgressView().controlSize(.small)
                        Text("카메라 위치와 가구 치수를 대조하고 있습니다…")
                    }.padding(20).floatingSurface()
                }
            }
        }
        .onAppear {selection = studio.focusedCandidate;studio.focusedCandidate = nil}
        .interactiveDismissDisabled(studio.busy)
        .sheet(item:$item) {f in ItemForm(studio:studio,mode:.candidate(f))}
        .confirmationDialog("촬영 원본 연결을 해제할까요?",isPresented:$confirmRemoval) {
            Button("연결 해제",role:.destructive) {
                do {try studio.removePhotos()} catch {studio.photoIssue = error.localizedDescription}
            }
        } message: {Text("앱에 저장한 이 공간의 원본 사본과 미리보기를 지웁니다. 직접 저장한 ZIP과 가구 분류는 유지됩니다.")}
        .onDisappear {
            if studio.space == nil {
                try? FileManager.default.removeItem(at:studio.disk.photos(studio.temporaryReviewID))
            }
        }
    }

    private var header: some View {
        HStack(spacing:12) {
            VStack(alignment:.leading,spacing:4) {
                Text("촬영 가구 \(studio.review.count)개").font(.title2.bold())
                let done = studio.review.filter{$0.owner != nil}.count
                Text("\(studio.space?.name ?? "촬영 기록")   ·   \(done)개 분류됨").foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            if studio.reviewPhotos.isEmpty {
                Button("사진 연결",systemImage:"paperclip") {studio.pickPhotos()}.studioButton()
            }
            Menu {
                Button("원본 ZIP에서 사진 연결…",systemImage:"paperclip") {studio.pickPhotos()}
                Button("다른 촬영 파일 가져오기…",systemImage:"square.and.arrow.down") {
                    dismiss()
                    DispatchQueue.main.async {studio.openPanel(inventoryOnly:true)}
                }
                if !studio.reviewPhotos.isEmpty || studio.hasCapture {
                    Divider()
                    Button("촬영 원본 연결 해제…",systemImage:"trash",role:.destructive) {confirmRemoval = true}
                }
            } label: {Image(systemName:"ellipsis.circle").font(.title2)}
                .menuStyle(.borderlessButton).fixedSize().help("촬영 파일 관리")
            Button("완료") {dismiss()}.studioButton(prominent:true).keyboardShortcut(.cancelAction)
        }.padding(.horizontal,22).padding(.vertical,14).studioGroup()
    }

    private var sidebar: some View {
        VStack(alignment:.leading,spacing:10) {
            GlassChoice(title:"소유자",selection:$filter,
                        options:[("","전체",""),(FurnitureOwner.mine.rawValue,"내 가구",""),
                                 (FurnitureOwner.landlord.rawValue,"집주인",""),("unset","미분류","")],
                        height:36,typeSize:13).padding(.horizontal,14)
            HStack {
                Picker("촬영 구간",selection:$group) {
                    Text("전체 구간").tag("")
                    ForEach(Set(studio.review.map(\.group)).sorted(),id:\.self) {g in Text(g).tag(g)}
                }.labelsHidden().fixedSize().controlSize(.small)
                Spacer()
                Text("\(filtered.count)개").foregroundStyle(.secondary).monospacedDigit().font(.callout)
            }.padding(.horizontal,16)
            List(filtered, selection:Binding(get:{current?.id},set:{selection = $0})) { f in
                HStack(spacing:10) {
                    if let cover = studio.cover(f.id) {
                        Still(url:studio.photoURL(cover),pixels:150,fill:true)
                            .id("\(cover.file)-\(studio.photoRevision)")
                            .frame(width:57,height:57).clipShape(.rect(cornerRadius:10))
                    } else {ItemGlyph(item:f,size:57)}
                    VStack(alignment:.leading,spacing:4) {
                        HStack(spacing:5) {
                            Text(f.name).font(.headline).lineLimit(1)
                            if studio.index.inventory.contains(where:{$0.id == f.id}) {
                                Image(systemName:"checkmark.circle.fill").accessibilityLabel("등록됨")
                            }
                        }
                        Text(f.dimensions).lineLimit(1).minimumScaleFactor(0.80).font(.caption).monospacedDigit()
                        Text(f.group + "  ·  " + (f.owner?.label ?? "미분류")).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength:0)
                }.padding(.vertical,4).contentShape(Rectangle()).tag(f.id)
            }.listStyle(.sidebar).scrollContentBackground(.hidden)
        }.padding(.top,16).background(.quaternary.opacity(0.26))
    }

    private func detail(_ f: Furnishing) -> some View {
        VStack(alignment:.leading,spacing:12) {
            HStack(spacing:12) {
                VStack(alignment:.leading,spacing:4) {
                    Text(f.name).font(.title2.bold())
                    Text(f.dimensions + "    ·    " + f.group).monospacedDigit().foregroundStyle(.secondary)
                }
                Spacer()
                if f.needsCheck {
                    Label(f.confidence == "low" ? "치수 확인 필요" : "붙박이 여부 확인",systemImage:"info.circle")
                        .foregroundStyle(.secondary).font(.callout)
                }
            }
            if let issue = studio.photoIssue {
                Label(issue,systemImage:"exclamationmark.triangle").foregroundStyle(.orange).font(.callout)
            }
            if let matches = studio.reviewPhotos[f.id], !matches.isEmpty {
                PhotoViewer(studio:studio,furnishing:f,matches:matches,
                            ordinal:studio.cover(f.id)?.ordinal ?? matches[0].ordinal)
                    .id(studio.photoRevision)
            } else {
                VStack(spacing:12) {
                    Image(systemName:"photo.badge.plus").font(.largeTitle).foregroundStyle(.secondary)
                    Text("이 가구에 연결된 사진이 없습니다").font(.headline)
                    Text("촬영한 ZIP에서 이 가구가 보이는 사진을 찾습니다.").foregroundStyle(.secondary)
                    Button("원본 ZIP 연결…") {studio.pickPhotos()}.studioButton()
                }.frame(maxWidth:.infinity,maxHeight:.infinity).background(.quaternary.opacity(0.5),in:.rect(cornerRadius:16))
            }
            Divider()
            HStack(spacing:12) {
                Text("소유자").foregroundStyle(.secondary)
                GlassChoice(title:"소유자",selection:Binding(get:{f.owner?.rawValue ?? ""},set:{studio.assign(FurnitureOwner(rawValue:$0),to:f.id)}),
                            options:[("","미분류",""),("mine","내 가구",""),("landlord","집주인 가구","")],
                            height:36,typeSize:13).frame(width:257)
                Spacer()
                if studio.index.inventory.contains(where:{$0.id == f.id}) {
                    Label("보관함에 등록됨",systemImage:"checkmark.circle.fill").foregroundStyle(.secondary)
                } else {
                    Button("가구 확인 및 등록…",systemImage:"plus") {item = f}.studioButton(prominent:true)
                }
            }
            Text("여러 구간에서 같은 가구가 보이면 한 번만 등록하세요. 사진은 이 Mac에만 저장됩니다.")
                .font(.caption).foregroundStyle(.secondary)
        }.padding(20).frame(maxWidth:.infinity,maxHeight:.infinity)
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
    @State private var outline = true
    @State private var enlarged = false
    private var position: Int {matches.firstIndex(where:{$0.ordinal == ordinal}) ?? 0}
    private var match: PhotoMatch {matches[position]}
    private func step(_ delta: Int) { ordinal = matches[(position + matches.count + delta) % matches.count].ordinal }

    var body: some View {
        VStack(spacing:10) {
            HStack(spacing:12) {
                stage
                VStack(spacing:6) {
                    ForEach(matches,id:\.file) { photo in
                        Button {ordinal = photo.ordinal} label: {
                            Still(url:studio.photoURL(photo),pixels:186,fill:true)
                                .frame(maxWidth:.infinity,maxHeight:.infinity).clipShape(.rect(cornerRadius:9))
                                .overlay {if match == photo {RoundedRectangle(cornerRadius:9).strokeBorder(.white,lineWidth:3)}}
                                .overlay {if match == photo {RoundedRectangle(cornerRadius:9).strokeBorder(.tint,lineWidth:2)}}
                                .overlay(alignment:.topTrailing) {
                                    if studio.cover(furnishing.id) == photo {
                                        Image(systemName:"star.fill").font(.caption2).foregroundStyle(.yellow)
                                            .shadow(color:.black,radius:2).padding(6)
                                    }
                                }
                        }.buttonStyle(.plain).accessibilityLabel("촬영 사진 \(photo.ordinal)")
                    }
                }.frame(width:68)
            }
            controls
        }
        .sheet(isPresented:$enlarged) {
            VStack(spacing:14) {
                HStack {
                    Text(furnishing.name + "  ·  " + furnishing.group).font(.headline)
                    Spacer()
                    Button("닫기") {enlarged = false}.studioButton().keyboardShortcut(.cancelAction)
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
                        Button("크게 보기",systemImage:"arrow.up.left.and.arrow.down.right") {enlarged = true}
                            .labelStyle(.iconOnly).photoControl().help("사진 크게 보기")
                    }
                }.frame(height:38)
                Spacer()
                if matches.count > 1 {
                    HStack {
                        Button("이전 사진",systemImage:"chevron.left") {step(-1)}
                            .keyboardShortcut(.leftArrow,modifiers:[]).help("이전 사진  ←")
                        Spacer()
                        Button("다음 사진",systemImage:"chevron.right") {step(1)}
                            .keyboardShortcut(.rightArrow,modifiers:[]).help("다음 사진  →")
                    }.labelStyle(.iconOnly).photoControl()
                }
                Spacer()
                Color.clear.frame(height:38).allowsHitTesting(false)
            }.padding(12).studioGroup()
        }.clipShape(.rect(cornerRadius:16)).contentShape(Rectangle())
    }
    private var controls: some View {
        HStack(spacing:10) {
            Label("사진 \(match.ordinal)",systemImage:"photo").foregroundStyle(.secondary).font(.callout)
            if match.rect != nil {
                Spacer()
                Toggle("추정 위치",isOn:$outline).toggleStyle(.switch).controlSize(.small)
                    .help("카메라와 가구의 측정 위치로 계산한 영역입니다. 가려진 물건이나 잘못 인식한 가구가 있을 수 있습니다.")
            } else {
                Spacer()
                Text("주변 사진 · 가구가 보이지 않을 수 있어요").font(.caption).foregroundStyle(.secondary)
            }
            let saved = studio.cover(furnishing.id) == match
            Button(saved ? "대표 사진" : "대표로 설정",systemImage:saved ? "star.fill" : "star") {
                studio.setCover(match,for:furnishing.id)
            }.disabled(saved)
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
