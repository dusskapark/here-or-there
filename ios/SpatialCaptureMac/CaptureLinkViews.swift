import SwiftUI

struct CaptureLinkList: View {
    let studio: Studio
    @Bindable var link: CaptureLink
    @FocusState private var listFocused: Bool
    private let text = AIText.pick

    var body: some View {
        let matches = link.results
        let selected = link.selected
        VStack(alignment:.leading,spacing:12) {
            Button(text("가구 목록으로","Back to furniture"),systemImage:"chevron.left") {
                studio.captureLink = nil
            }.buttonStyle(.plain).foregroundStyle(.primary.opacity(0.8))
            HStack {
                Text(text("촬영 가구 선택","Select captures")).font(.title3.weight(.semibold))
                Spacer()
                Text("\(matches.count)").monospacedDigit().foregroundStyle(.secondary)
            }
            FurnitureSearch(query:$link.query).accessibilityIdentifier("capture.link.search")
            if link.groups.count > 1 {
                Picker(L10n.text("촬영 구간명"),selection:$link.group) {
                    Text(text("모든 촬영","All captures")).tag(nil as String?)
                    ForEach(link.groups,id:\.self) {group in Text(group).tag(Optional(group))}
                }.labelsHidden().pickerStyle(.menu).frame(maxWidth:.infinity,alignment:.leading)
            }
            if matches.isEmpty {
                VStack(spacing:12) {
                    Text(L10n.text("검색 결과가 없습니다.")).foregroundStyle(.secondary)
                    Button(L10n.text("필터 초기화")) {link.query = ""; link.group = nil}.studioButton()
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
            } else {
                if let proposal = link.suggestion, proposal.id.allSatisfy({id in matches.contains{$0.id == id}}) {
                    HStack {
                        Label(text("같은 가구 후보","Possible match"),systemImage:"square.stack.3d.up")
                            .fontWeight(.medium)
                        Spacer()
                        if !proposal.id.allSatisfy(link.picked.contains) {
                            Button(text("추천 선택","Select suggested")) {link.stageSuggestion()}
                                .buttonStyle(.link).accessibilityIdentifier("capture.suggestion.select")
                        }
                    }.font(.callout)
                } else {
                    Text(text("같은 가구를 찍은 기록을 모두 체크하세요.","Select all scans of the same item."))
                        .font(.callout).foregroundStyle(.primary.opacity(0.8))
                }
                ScrollViewReader {proxy in
                    List(matches,selection:Binding<UUID?>(get:{selected},set:{if let id = $0 {link.selected = id}})) {candidate in
                        row(candidate).tag(candidate.id).id(candidate.id)
                    }
                    .listStyle(.sidebar).scrollContentBackground(.hidden).padding(.horizontal,-12)
                    .focused($listFocused)
                    .onAppear {listFocused = true}
                    .onChange(of:selected,initial:true) {_,id in if let id {proxy.scrollTo(id)}}
                }
            }
        }.frame(maxHeight:.infinity,alignment:.top)
    }

    private func row(_ candidate:Furnishing) -> some View {
        let current = link.originalIDs.contains(candidate.id)
        return HStack(spacing:8) {
            Toggle(isOn:Binding(get:{link.picked.contains(candidate.id)},set:{_ in link.toggle(candidate.id)})) {
                Text(candidate.displayGroup + " " + candidate.displayTitle)
            }.labelsHidden().toggleStyle(.checkbox).disabled(!link.canPick(candidate.id))
                .accessibilityIdentifier("capture.pick.\(candidate.id)")
            CaptureThumbnail(studio:studio,item:candidate)
                .frame(width:50,height:50)
            VStack(alignment:.leading,spacing:4) {
                Text(candidate.displayTitle).font(.body.weight(.semibold)).lineLimit(1)
                Text(candidate.dimensions).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
                HStack(spacing:6) {
                    if !candidate.displayGroup.isEmpty {Text(candidate.displayGroup)}
                    if current {Label(text("연결됨","Linked"),systemImage:"link")}
                    else if link.suggestion?.id.contains(candidate.id) == true {
                        Label(text("추천","Suggested"),systemImage:"checkmark.circle")
                    }
                    else if studio.reviewPhotos[candidate.id]?.isEmpty != false {Text(text("사진 없음","No photo"))}
                }.foregroundStyle(.primary.opacity(0.8)).lineLimit(1)
            }.font(.callout)
        }.padding(.vertical,5).frame(maxWidth:.infinity,alignment:.leading)
            .contentShape(Rectangle())
    }
}

private extension CapturePair {
    var reason: String {
        let size = differenceCM.formatted(.number.precision(.fractionLength(0...1)))
        let gap = AIText.pick("치수 차이 최대 \(size) cm","Size difference up to \(size) cm")
        if let d = distanceCM {
            let cm = Int(d.rounded())
            let position = cm < 1 ? AIText.pick("위치 차이 1 cm 미만","Under 1 cm apart") :
                AIText.pick("위치 차이 약 \(cm) cm","About \(cm) cm apart")
            return position + " · " + gap
        }
        return AIText.pick("위치 미확인","Location unknown") + " · " + gap
    }
}

struct CaptureSuggestionCard: View {
    let studio: Studio
    let suggestion: CaptureSuggestion
    let modelKey: Int?
    @State private var choosing = false
    private var target: Int? {modelKey ?? (suggestion.modelKeys.count == 1 ? suggestion.modelKeys.first : nil)}
    private func compare() {
        if let target {studio.reviewSuggestion(suggestion,model:target)}
        else {choosing.toggle()}
    }
    private let text = AIText.pick

    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            HStack {
                Image(systemName:"square.stack.3d.up").foregroundStyle(.tint)
                if modelKey == nil, let target, let model = studio.originals[target]?.placement.item {
                    Text(model.displayTitle).lineLimit(1)
                } else {
                    Text(text("같은 가구 후보","Possible match"))
                }
                Spacer()
                Button {
                    studio.dismissedPairs.formUnion(suggestion.pairs.map(\.ids))
                } label: {Image(systemName:"xmark").font(.caption.weight(.medium)).frame(width:20,height:20)}
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                    .help(text("이 공간을 다시 열 때까지 숨기기","Hide until the space is reopened"))
                    .accessibilityLabel(text("이 추천 숨기기","Hide suggestion"))
            }.font(.headline)
            Button(action:compare) {
                HStack(spacing:8) {
                    ForEach(suggestion.records.prefix(3)) {item in thumbnail(item)}
                    if suggestion.records.count > 3 {
                        Text("+\(suggestion.records.count-3)").font(.callout).monospacedDigit()
                    }
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            if suggestion.pairs.count == 1, let pair = suggestion.pairs.first {
                Text(pair.reason).font(.callout).foregroundStyle(.primary.opacity(0.84))
                    .fixedSize(horizontal:false,vertical:true)
            } else {
                let count = suggestion.records.count
                Text(text("위치와 치수가 비슷한 촬영 \(count)개","\(count) captures with similar positions and sizes"))
                    .font(.callout).foregroundStyle(.secondary)
            }
            Button(action:compare) {
                Text(target == nil ? text("연결할 3D 가구 선택","Choose a 3D item") :
                    text("촬영 \(suggestion.records.count)개 비교하기","Compare \(suggestion.records.count) captures")).frame(maxWidth:.infinity)
            }.studioButton().controlSize(.large).accessibilityIdentifier("capture.suggestion.review")
            if target == nil && choosing {
                ForEach(suggestion.modelKeys,id:\.self) {key in
                    if let model = studio.originals[key]?.placement.item {
                        Button {
                            studio.reviewSuggestion(suggestion,model:key)
                        } label: {
                            FurnitureSummary(item:model).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
            }
        }.padding(12).reviewSurface()
    }

    private func thumbnail(_ item:Furnishing) -> some View {
        VStack(alignment:.leading,spacing:5) {
            CaptureThumbnail(studio:studio,item:item).frame(maxWidth:.infinity).frame(height:74)
            Text(suggestion.records.count > 2 ? item.displayGroup :
                [item.displayGroup,item.displayTitle].filter{!$0.isEmpty}.joined(separator:" · "))
                .lineLimit(1).minimumScaleFactor(0.78).font(.callout.weight(.medium))
        }.frame(maxWidth:.infinity,alignment:.leading)
    }
}

struct CaptureThumbnail: View {
    let studio: Studio
    let item: Furnishing
    var ordinal: Int?
    var pixels = 360
    var compare = false
    var body: some View {
        let album = studio.album(item.id,raw:true)
        Group {
            if let cover = album.matches.first(where:{$0.ordinal == ordinal}) ?? studio.cover(in:album) {
                Still(url:CapturePhotos.imageURL(cover,directory:studio.photoDirectory),pixels:pixels,
                      fill:!compare,rect:compare ? cover.rect : nil,focusRect:cover.rect)
                    .background(Color.black.opacity(0.2))
            } else {FurnitureThumbnail(item:item)}
        }.clipShape(.rect(cornerRadius:8))
    }
}

struct CaptureLinkInspector: View {
    let studio: Studio
    let link: CaptureLink
    @State private var confirmUnlink = false
    private let text = AIText.pick
    private var target:Furnishing {link.target.item}

    var body: some View {
        let candidate = link.preview
        VStack(alignment:.leading,spacing:0) {
            Label(text("촬영 가구 연결","Link capture"),systemImage:"link")
                .font(.headline).padding(.horizontal,18).padding(.vertical,14)
            Divider()
            FurnitureSummary(item:target,inspector:true)
                .padding(.horizontal,18).padding(.vertical,12)
            if let proposal = link.suggestion, let candidate,
               let pair = proposal.pairs.first(where:{$0.ids.contains(candidate.id)}),
               let other = proposal.records.first(where:{$0.id != candidate.id && pair.ids.contains($0.id)}) {
                let compared = other.displayGroup.isEmpty ? other.displayTitle : other.displayGroup
                Text(text("비교 대상 · \(compared)\n","Compared with \(compared)\n") + pair.reason)
                    .font(.callout).foregroundStyle(.primary.opacity(0.86))
                    .fixedSize(horizontal:false,vertical:true)
                    .padding(.horizontal,18).padding(.bottom,12)
            }
            Divider()
            if let candidate {
                ScrollView {
                    VStack(alignment:.leading,spacing:14) {
                        HStack(alignment:.firstTextBaseline) {
                            Text(candidate.displayTitle).font(.headline).lineLimit(2)
                            Spacer(minLength:4)
                            Text(candidate.displayGroup).font(.callout).foregroundStyle(.primary.opacity(0.8))
                        }
                        let album = studio.album(candidate.id,raw:true)
                        if !album.matches.isEmpty {
                            PhotoViewer(studio:studio,furnishing:candidate,album:album,height:208,allowsCoverChange:false,comparison:link)
                                .id(studio.photoRevision)
                        } else {
                            VStack(spacing:10) {
                                FurnitureThumbnail(item:candidate).frame(height:100)
                                Text(text("이 가구의 촬영 사진이 없습니다.","No photos for this item."))
                                    .font(.callout).foregroundStyle(.secondary)
                            }.frame(maxWidth:.infinity)
                        }
                        if link.canPick(candidate.id) {
                            Toggle(text("이 촬영 선택","Include this capture"),
                                   isOn:Binding(get:{link.picked.contains(candidate.id)},
                                                set:{_ in link.toggle(candidate.id)}))
                                .toggleStyle(.checkbox).fontWeight(.medium)
                                .accessibilityIdentifier("capture.link.include")
                        } else {
                            Label(text("다른 가구와 연결된 촬영은 함께 선택할 수 없습니다.",
                                       "A capture used by another item can’t be grouped here."),
                                  systemImage:"link").font(.callout).foregroundStyle(.secondary)
                        }
                        Divider()
                        CaptureDimensions(model:target,capture:candidate)
                        ClassificationSummary(value:FurnitureClassification(candidate))
                        let others = studio.originals.values.filter {
                            $0.placement.modelIndex != link.key && $0.placement.item.id == candidate.id
                        }.map(\.placement.item.displayTitle).sorted()
                        if let first = others.first {
                            Label(text("‘\(first)’에도 연결된 촬영입니다.","Also linked to “\(first)”."),
                                  systemImage:"link").font(.callout).foregroundStyle(.secondary)
                        }
                    }.padding(18)
                }.id(candidate.id)
            } else {
                ContentUnavailableView(text("촬영 가구 선택","Choose a capture"),systemImage:"photo.on.rectangle")
            }
            Divider()
            VStack(alignment:.leading,spacing:10) {
                if !link.picked.isEmpty {
                    if link.comparison.count > 1 {
                        let photos = Set(link.picked.flatMap {studio.reviewPhotos[$0] ?? []}.map(\.file)).count
                        let count = link.picked.count
                        Label(text("촬영 \(count)개 선택 · 사진 \(photos)장","\(count) selected · \(photos) photos"),
                              systemImage:"photo.stack").fontWeight(.medium)
                        if let primary = link.primary, let result = studio.linkResult(link) {
                            primaryPicker(primary)
                            ClassificationSummary(value:result)
                            Text(text("3D 가구의 크기와 위치는 유지됩니다.","Model size and position stay the same."))
                                .font(.caption).foregroundStyle(.primary.opacity(0.8)).fixedSize(horizontal:false,vertical:true)
                        }
                    } else {
                        SelectionTray(studio:studio,link:link)
                    }
                } else {
                    Text(link.current == nil
                         ? text("연결할 촬영을 체크하세요.","Check the captures to link.")
                         : text("연결을 모두 해제해도 원본 사진은 남습니다.","Unlinking keeps all original photos."))
                        .font(.callout).foregroundStyle(.secondary)
                }
                HStack(spacing:10) {
                    Button(L10n.text("취소")) {studio.captureLink = nil}.studioButton()
                        .keyboardShortcut(.cancelAction).accessibilityIdentifier("capture.link.cancel")
                    Button {
                        if link.picked.isEmpty {confirmUnlink = true}
                        else {studio.confirmCapture(link)}
                    } label: {
                        Text(actionTitle).fontWeight(.semibold).frame(maxWidth:.infinity)
                    }.studioButton(prominent:true)
                        .disabled(!studio.canPersist || !link.changed)
                        .accessibilityIdentifier("capture.link.confirm")
                }.controlSize(.large)
            }.padding(.horizontal,18).padding(.vertical,14)
        }
        .confirmationDialog(text("촬영 연결을 모두 해제할까요?","Unlink all captures?"),isPresented:$confirmUnlink) {
            Button(text("연결 해제","Unlink"),role:.destructive) {studio.confirmCapture(link,unlink:true)}
                .accessibilityIdentifier("capture.link.remove")
        } message: {
            Text(text("모델과 촬영 사진은 그대로 남습니다.","The model and capture photos will be kept."))
        }
    }
    private func primaryPicker(_ primary:Furnishing) -> some View {
        let options = link.comparison.filter {link.picked.contains($0.id)}
        let title = text("분류 기준","Primary")
        return HStack(spacing:6) {
            Label(title,systemImage:"pin.fill").foregroundStyle(.mint).fixedSize()
            Spacer(minLength:0)
            Picker(title,selection:Binding(get:{link.picked.first ?? primary.id},set:link.makePrimary)) {
                ForEach(options) { item in
                    let group = item.displayGroup
                    let duplicate = options.contains {$0.id != item.id && $0.displayGroup == group}
                    Text(group.isEmpty ? item.displayTitle : duplicate ? "\(group) · \(item.displayTitle)" : group)
                        .tag(item.id)
                }
            }.pickerStyle(.menu).labelsHidden().disabled(options.count < 2)
                .lineLimit(1).accessibilityIdentifier("capture.link.primary")
        }.font(.callout.weight(.semibold))
    }

    private var actionTitle: String {
        let n = link.picked.count
        if n == 0 {return link.current == nil ? text("연결","Link") : text("연결 해제…","Unlink…")}
        if !link.changed {return text("변경 사항 저장","Save changes")}
        if n < link.originalIDs.count && Set(link.picked).isSubset(of:link.originalIDs) {
            let removed = link.originalIDs.count - n
            return text("촬영 \(removed)개 분리","Separate \(removed)")
        }
        if n > 1 {return text("촬영 \(n)개 합치기","Merge \(n) captures")}
        return link.current == nil ? text("이 가구 연결","Link capture") : text("연결 변경","Change link")
    }
}

private struct SelectionTray: View {
    let studio: Studio
    let link: CaptureLink
    private let text = AIText.pick

    var body: some View {
        ScrollViewReader {proxy in
            ScrollView(.horizontal) {
                HStack(spacing:8) {
                    ForEach(link.picked,id:\.self) {id in
                        if let item = link.candidates.first(where:{$0.id == id}) {
                            HStack(spacing:5) {
                                Button {
                                    link.reveal(id)
                                } label: {
                                    HStack(spacing:6) {
                                        CaptureThumbnail(studio:studio,item:item).frame(width:36,height:36)
                                        VStack(alignment:.leading,spacing:2) {
                                            Text(item.displayGroup).font(.caption).foregroundStyle(.primary.opacity(0.8))
                                            Text(item.displayTitle).font(.callout.weight(.medium))
                                        }
                                    }.contentShape(Rectangle())
                                }.buttonStyle(.plain)
                                Button {
                                    link.toggle(id)
                                } label: {
                                    Image(systemName:"xmark.circle.fill").foregroundStyle(.secondary)
                                }.buttonStyle(.plain)
                                    .accessibilityLabel(text("\(item.displayGroup) \(item.displayTitle) 선택 해제",
                                                             "Deselect \(item.displayGroup) \(item.displayTitle)"))
                            }.padding(5).background(.quaternary,in:.rect(cornerRadius:10))
                            .overlay {if link.selected == id {RoundedRectangle(cornerRadius:10).strokeBorder(.tint)}}
                            .id(id)
                        }
                    }
                }
            }.scrollIndicators(.hidden).fixedSize(horizontal:false,vertical:true)
                .onChange(of:link.picked) {_,ids in if let last = ids.last {proxy.scrollTo(last)}}
        }
    }
}

struct CaptureDimensions: View {
    let model: Furnishing
    let capture: Furnishing
    private let text = AIText.pick

    var body: some View {
        let axes = [text("가로","Width"),text("깊이","Depth"),text("높이","Height")]
        let values = [model.width,model.depth,model.height]
        let captured = [capture.width,capture.depth,capture.height]
        let gaps = (0..<3).map {abs(values[$0]-captured[$0])}
        let marked = gaps.indices.filter {gaps[$0] > values[$0]*0.2}
        Grid(alignment:.trailing,horizontalSpacing:8,verticalSpacing:8) {
            GridRow {
                Text("cm").gridColumnAlignment(.leading)
                ForEach(axes,id:\.self) {axis in Text(axis)}
            }.foregroundStyle(.primary.opacity(0.8))
            GridRow {
                Text("3D")
                ForEach(0..<3,id:\.self) {i in measure(values[i])}
            }
            GridRow {
                Text(capture.displayGroup.isEmpty ? text("촬영","Scan") : capture.displayGroup)
                    .lineLimit(1).frame(maxWidth:78,alignment:.leading)
                ForEach(0..<3,id:\.self) {i in
                    measure(captured[i]).foregroundStyle(marked.contains(i) ? Color.orange : .primary)
                }
            }
        }.font(.callout)
        if let i = marked.max(by:{gaps[$0] < gaps[$1]}) {
            let delta = gaps[i].formatted(.number.precision(.fractionLength(0...1)))
            Label(text("\(axes[i]) 차이 \(delta) cm","\(axes[i]) difference of \(delta) cm"),
                  systemImage:"ruler").font(.callout.weight(.medium)).foregroundStyle(.orange)
        }
    }

    private func measure(_ value:Float) -> some View {
        Text(value,format:.number.precision(.fractionLength(0...1)))
            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.78)
            .frame(maxWidth:.infinity,alignment:.trailing)
    }
}
