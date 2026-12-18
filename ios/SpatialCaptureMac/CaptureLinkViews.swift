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
                Text(text("촬영 가구","Captured furniture")).font(.title3.weight(.semibold))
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
                Text(text("이름·종류·치수가 비슷한 순","Sorted by name, type and size similarity"))
                    .font(.caption).foregroundStyle(.secondary)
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
        let cover = studio.cover(candidate.id)
        let current = candidate.id == link.current
        let selected = candidate.id == link.selected
        return HStack(spacing:10) {
            Group {
                if let cover {
                    Still(url:CapturePhotos.imageURL(cover,directory:studio.photoDirectory),pixels:360,
                          fill:true,focusRect:cover.rect)
                } else {FurnitureThumbnail(item:candidate)}
            }.frame(width:56,height:56).clipShape(.rect(cornerRadius:9))
            VStack(alignment:.leading,spacing:4) {
                Text(candidate.displayTitle).font(.body.weight(.semibold)).lineLimit(1)
                Text(candidate.dimensions).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
                HStack(spacing:6) {
                    if !candidate.displayGroup.isEmpty {Text(candidate.displayGroup)}
                    if current {Label(text("연결됨","Linked"),systemImage:"link")}
                    else if cover == nil {Text(text("사진 없음","No photo"))}
                }.foregroundStyle(.primary.opacity(0.8)).lineLimit(1)
            }.font(.callout)
            if selected {
                Spacer(minLength:0)
                Image(systemName:"checkmark").font(.caption.bold()).accessibilityHidden(true)
            }
        }.padding(.vertical,4).frame(maxWidth:.infinity,alignment:.leading)
            .contentShape(Rectangle()).accessibilityElement(children:.combine)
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
            Divider()
            if let candidate {
                ScrollView {
                    VStack(alignment:.leading,spacing:14) {
                        HStack(alignment:.firstTextBaseline) {
                            Text(candidate.displayTitle).font(.headline).lineLimit(2)
                            Spacer(minLength:4)
                            Text(candidate.displayGroup).font(.callout).foregroundStyle(.primary.opacity(0.8))
                        }
                        if let matches = studio.reviewPhotos[candidate.id], !matches.isEmpty {
                            PhotoViewer(studio:studio,furnishing:candidate,matches:matches,height:210,allowsCoverChange:false)
                                .id(studio.photoRevision)
                        } else {
                            VStack(spacing:10) {
                                FurnitureThumbnail(item:candidate).frame(height:100)
                                Text(text("이 가구의 촬영 사진이 없습니다.","No photos for this item."))
                                    .font(.callout).foregroundStyle(.secondary)
                            }.frame(maxWidth:.infinity)
                        }
                        Divider()
                        CaptureDimensions(model:target,capture:candidate)
                        if let owner = candidate.owner {
                            Label(owner.label + " · " + candidate.mobilityLabel,
                                  systemImage:candidate.isFixed ? "lock" : "person")
                                .foregroundStyle(.primary.opacity(0.8)).font(.callout)
                        } else if candidate.isFixed {
                            Label(candidate.mobilityLabel,systemImage:"lock").foregroundStyle(.orange)
                        }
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
            VStack(alignment:.leading,spacing:12) {
                if link.current != nil && candidate?.id == link.current {
                    Button(text("연결 해제…","Unlink…"),systemImage:"link") {confirmUnlink = true}
                        .buttonStyle(.link).accessibilityIdentifier("capture.link.remove")
                } else {
                    Text(text("3D 모델의 크기와 위치는 유지됩니다.","Model size and position stay the same."))
                        .font(.callout).foregroundStyle(.primary.opacity(0.8)).fixedSize(horizontal:false,vertical:true)
                }
                HStack(spacing:10) {
                    Button(L10n.text("취소")) {studio.captureLink = nil}.studioButton()
                        .keyboardShortcut(.cancelAction).accessibilityIdentifier("capture.link.cancel")
                    Button {
                        studio.confirmCapture(link)
                    } label: {
                        Text(link.current == nil ? text("이 가구 연결","Link furniture") : text("연결 변경","Change link"))
                            .fontWeight(.semibold).frame(maxWidth:.infinity)
                    }.studioButton(prominent:true)
                        .disabled(!studio.canPersist || candidate == nil || candidate?.id == link.current)
                        .accessibilityIdentifier("capture.link.confirm")
                }.controlSize(.large)
            }.padding(.horizontal,18).padding(.vertical,14)
        }
        .confirmationDialog(text("촬영 가구 연결을 해제할까요?","Unlink this capture?"),isPresented:$confirmUnlink) {
            Button(text("연결 해제","Unlink"),role:.destructive) {studio.confirmCapture(link,unlink:true)}
        } message: {
            Text(text("모델과 촬영 사진은 그대로 남습니다.","The model and capture photos will be kept."))
        }
    }
}

private struct CaptureDimensions: View {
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
                Text(text("모델","Model"))
                ForEach(0..<3,id:\.self) {i in measure(values[i])}
            }
            GridRow {
                Text(text("촬영","Scan"))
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
