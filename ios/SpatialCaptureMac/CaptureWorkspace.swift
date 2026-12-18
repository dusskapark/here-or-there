import SwiftUI

struct CaptureWorkspace: View {
    let studio: Studio
    var body: some View {
        Group {
            if let f = studio.currentCandidate {
                CaptureDetails(studio:studio, item:studio.libraryVersion(of:f))
                    .id(f.id)
            } else {
                ContentUnavailableView(AIText.pick("가구를 선택하세요","Select a piece of furniture"),
                                       systemImage:"photo.on.rectangle")
                    .frame(maxWidth:.infinity)
            }
        }
    }
}

private struct CaptureDetails: View {
    let studio: Studio
    let item: Furnishing
    private let text = AIText.pick

    var body: some View {
        GeometryReader { g in
            let wide = g.size.width >= 600
            ScrollView {
                let layout = wide ? AnyLayout(HStackLayout(alignment:.top,spacing:24)) :
                                    AnyLayout(VStackLayout(alignment:.leading,spacing:20))
                layout {
                    VStack(alignment:.leading,spacing:12) {
                        if let issue = studio.photoIssue {
                            Label(issue,systemImage:"exclamationmark.triangle.fill").foregroundStyle(.orange)
                        }
                        if let photos = studio.reviewPhotos[item.id], !photos.isEmpty {
                            PhotoViewer(studio:studio,furnishing:item,matches:photos,
                                        height:wide ? min(640,max(240,g.size.height-150)) : 218)
                                .id(studio.photoRevision)
                        } else {
                            ContentUnavailableView {
                                Label(text("연결된 사진 없음","No photos linked"),systemImage:"photo")
                            } actions: {
                                Button(L10n.text("원본 ZIP 연결…")) {studio.pickPhotos()}
                            }.frame(minHeight:220)
                        }
                    }.frame(maxWidth:.infinity)
                    VStack(alignment:.leading,spacing:18) {
                        HStack {
                            Text(item.displayTitle).font(.title2.bold()).accessibilityIdentifier("capture.title")
                            Spacer()
                            Button(L10n.text("가구 편집"),systemImage:"pencil") {studio.sheet = .candidate(item)}
                                .labelStyle(.iconOnly).buttonStyle(.borderless)
                        }
                        Text(item.displayGroup + "  ·  " + item.dimensions).foregroundStyle(.secondary)
                            .monospacedDigit().font(.callout)
                        if item.needsCheck {
                            Label(L10n.text("치수 확인 필요"), systemImage:"ruler").foregroundStyle(.orange)
                        }
                        Divider()
                        let primary = studio.primaryFurniture(item)
                        if let group = studio.space?.captureGroup(for:item.id) {
                            Label(text("‘\(group.title)’에 연결된 촬영 \(group.count)개",
                                       "\(group.count) captures linked to “\(group.title)”"),
                                  systemImage:"link").foregroundStyle(.secondary)
                        }
                        ClassificationForm(studio:studio,item:primary,reviewing:true).id(primary.id)
                        if studio.space != nil {
                            let copies = studio.placements(of:item.id)
                            if copies.count > 1 && studio.chosen?.item.id != primary.id {
                                PlacementPicker(studio:studio,copies:copies)
                            } else if !copies.isEmpty || primary.owner != nil || primary.isFixed {
                                Button(copies.isEmpty ? text("공간 목록에서 보기","Show in space list") :
                                        text("캔버스에서 보기","View on canvas"),systemImage:"scope") {
                                    studio.focusFurniture(primary,inRoom:true)
                                }.studioButton()
                            }
                        }
                        if studio.unsortedCapture.contains(where:{$0.id != item.id}) {
                            Button(text("다음 미분류","Next unclassified"),systemImage:"chevron.forward") { studio.nextUnsorted() }
                                .buttonStyle(.link).accessibilityIdentifier("capture.next")
                        }
                    }.frame(maxWidth:wide ? 288 : .infinity,alignment:.leading)
                }.padding(22)
            }
        }
    }
}

extension Furnishing {
    var mobilityLabel: String {
        switch mobility {
        case .movable: AIText.pick("이동 가능","Movable")
        case .fixed: AIText.pick("고정","Fixed")
        case .builtIn: AIText.pick("고정 · 빌트인","Fixed · Built-in")
        case nil: AIText.pick("이동 미확인","Not checked")
        }
    }
}

struct ClassificationForm: View {
    let studio: Studio
    let item: Furnishing
    var reviewing = false
    var meshIndex: Int?
    var completed: ()->Void = {}
    @State private var owner: FurnitureOwner?
    @State private var mobility: Furnishing.Mobility?
    @State private var saved = false
    private let text = AIText.pick

    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            Text(text("누구의 가구인가요?","Who owns it?")).font(.headline)
            Picker(L10n.text("소유자"),selection:$owner) {
                Text(text("내 것","Mine")).tag(Optional(FurnitureOwner.mine))
                Text(text("집주인","Landlord")).tag(Optional(FurnitureOwner.landlord))
                Text(text("미확인","Unknown")).tag(nil as FurnitureOwner?)
            }.pickerStyle(.segmented).labelsHidden()
            Text(text("옮길 수 있나요?","Can it move?")).font(.headline).padding(.top,4)
            Picker(text("이동 여부","Mobility"),selection:$mobility) {
                Text(text("이동 가능","Yes")).tag(Optional(Furnishing.Mobility.movable))
                Text(text("고정","Fixed")).tag(Optional(Furnishing.Mobility.fixed))
                Text(text("빌트인","Built-in")).tag(Optional(Furnishing.Mobility.builtIn))
                Text(text("미확인","Unknown")).tag(nil as Furnishing.Mobility?)
            }.pickerStyle(.segmented).labelsHidden()
            if mobility == .fixed || mobility == .builtIn {
                Label(text("이 공간에 남고 위치와 회전이 잠깁니다.","Stays here with position and rotation locked."),systemImage:"lock")
                    .foregroundStyle(.orange).font(.callout)
            } else if owner == .mine {
                Text(text("내 가구에 표시됩니다.","Appears in My Furniture.")).foregroundStyle(.secondary)
            }
            if studio.space == nil && (owner != .mine || mobility == .fixed || mobility == .builtIn) {
                Text(text("고정 가구와 집주인 가구는 공간을 열고 등록하세요.","Open a space to save fixed or landlord items."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Button(action:save) {
                Text(saved ? text("저장됨","Saved") : reviewing ? text("분류 저장","Save classification") : L10n.text("저장"))
                    .frame(maxWidth:.infinity)
            }.studioButton(prominent:true).controlSize(.large)
                .disabled(!studio.canPersist || saved || (studio.space == nil && (owner != .mine || mobility == .fixed || mobility == .builtIn)))
                .accessibilityIdentifier("classification.save")
        }
        .onAppear {owner = item.owner; mobility = item.mobility}
        .onChange(of:owner) {saved = false}
        .onChange(of:mobility) {saved = false}
    }
    private func save() {
        var update = item
        update.owner = owner
        update.mobility = mobility
        studio.saveClassification(update,meshIndex:meshIndex)
        saved = true
        completed()
    }
}
