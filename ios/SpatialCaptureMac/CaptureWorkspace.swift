import SwiftUI

struct CaptureWorkspace: View {
    let studio: Studio
    var body: some View {
        Group {
            if let f = studio.currentCandidate {
                CaptureDetails(studio:studio, item:studio.libraryVersion(of:f))
                    .id(f.id)
            } else if studio.captureFilter.owner == .unset && studio.unsortedCapture.isEmpty {
                ContentUnavailableView {
                    Label(AIText.pick("모든 소유자를 지정했습니다","All owners assigned"),systemImage:"checkmark.circle")
                } actions: {
                    Button(AIText.pick("촬영 가구 모두 보기","Show all captures")) {studio.filterCapture(CaptureFilter())}
                }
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
                        let album = studio.album(item.id)
                        if !album.matches.isEmpty {
                            PhotoViewer(studio:studio,furnishing:item,album:album,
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
                        Text([item.displayGroup,item.dimensions].filter{!$0.isEmpty}.joined(separator:"  ·  ")).foregroundStyle(.secondary)
                            .monospacedDigit().font(.callout)
                        if item.needsCheck {
                            Label(L10n.text("치수 확인 필요"), systemImage:"ruler").foregroundStyle(.orange)
                        }
                        Divider()
                        let primary = studio.primaryFurniture(item)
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
                    }.frame(maxWidth:wide ? 288 : .infinity,alignment:.leading)
                }.padding(22)
            }
        }
    }
}

struct FurnitureClassification: Equatable {
    var owner: FurnitureOwner?
    var mobility: Furnishing.Mobility?

    init(_ item: Furnishing) {
        owner = item.owner
        mobility = item.mobility
    }

    var isLocked: Bool {mobility == .fixed || mobility == .builtIn}
    var ownerLabel: String {
        switch owner {
        case .mine: AIText.pick("내 것","Mine")
        case .landlord: AIText.pick("집주인","Landlord")
        case nil: AIText.pick("미지정","Unassigned")
        }
    }
    var mobilityLabel: String {
        switch mobility {
        case .movable: AIText.pick("이동 가능","Movable")
        case .fixed: AIText.pick("고정","Fixed")
        case .builtIn: AIText.pick("빌트인","Built-in")
        case nil: AIText.pick("미확인","Unknown")
        }
    }
}

extension Furnishing {
    var mobilityLabel: String {
        if mobility == nil {return AIText.pick("이동 미확인","Mobility unknown")}
        return FurnitureClassification(self).mobilityLabel
    }
}

extension Studio {
    func classification(for item: Furnishing) -> FurnitureClassification {
        classificationDrafts[item.id] ?? FurnitureClassification(item)
    }

    func stageClassification(_ draft: FurnitureClassification, for item: Furnishing) {
        classificationDrafts[item.id] = draft == FurnitureClassification(item) ? nil : draft
    }

    @discardableResult
    func commitClassification(_ item: Furnishing, meshIndex: Int? = nil, advance: Bool = false) -> Bool {
        guard let draft = classificationDrafts[item.id], draft != FurnitureClassification(item),
              space != nil || (draft.owner == .mine && !draft.isLocked) else {return false}
        if advance && (panel != .captured || focusedCandidate != item.id) {return false}
        let next = advance ? nextUnsortedID : nil
        var updated = item
        updated.owner = draft.owner
        updated.mobility = draft.mobility
        guard saveClassification(updated,meshIndex:meshIndex) else {return false}
        if let next {showUnsorted(next)}
        return true
    }
}

struct ClassificationSummary: View {
    let value: FurnitureClassification
    var body: some View {
        VStack(spacing:6) {
            row(L10n.text("소유자"),value.ownerLabel,unknown:value.owner == nil)
            row(AIText.pick("이동 여부","Mobility"),value.mobilityLabel,unknown:value.mobility == nil,locked:value.isLocked)
        }.font(.callout)
    }

    private func row(_ name:String,_ label:String,unknown:Bool,locked:Bool = false) -> some View {
        HStack(spacing:5) {
            Text(name).foregroundStyle(.primary.opacity(0.8))
            Spacer(minLength:4)
            if locked {Image(systemName:"lock.fill").foregroundStyle(.orange).accessibilityHidden(true)}
            Text(label).fontWeight(.medium).foregroundStyle(.primary.opacity(unknown ? 0.82 : 1))
        }.accessibilityElement(children:.combine)
    }
}

private struct ClassificationFields: View {
    @Binding var value: FurnitureClassification
    private let text = AIText.pick
    var body: some View {
        VStack(spacing:10) {
            HStack {
                Text(L10n.text("소유자"))
                Spacer(minLength:4)
                Picker(L10n.text("소유자"),selection:$value.owner) {
                    Text(text("내 것","Mine")).tag(Optional(FurnitureOwner.mine))
                    Text(text("집주인","Landlord")).tag(Optional(FurnitureOwner.landlord))
                    Text(text("미지정","Unassigned")).tag(nil as FurnitureOwner?)
                }.frame(width:124,alignment:.trailing).accessibilityIdentifier("classification.owner")
            }
            HStack {
                Text(text("이동 여부","Mobility"))
                Spacer(minLength:4)
                Picker(text("이동 여부","Mobility"),selection:$value.mobility) {
                    Text(text("이동 가능","Movable")).tag(Optional(Furnishing.Mobility.movable))
                    Text(text("고정","Fixed")).tag(Optional(Furnishing.Mobility.fixed))
                    Text(text("빌트인","Built-in")).tag(Optional(Furnishing.Mobility.builtIn))
                    Text(text("미확인","Unknown")).tag(nil as Furnishing.Mobility?)
                }.frame(width:124,alignment:.trailing).accessibilityIdentifier("classification.mobility")
            }
        }.pickerStyle(.menu).labelsHidden().controlSize(.regular)
    }
}

struct ClassificationForm: View {
    let studio: Studio
    let item: Furnishing
    var reviewing = false
    var meshIndex: Int?
    var completed: ()->Void = {}
    private let text = AIText.pick

    var body: some View {
        let draft = studio.classification(for:item)
        let changed = draft != FurnitureClassification(item)
        let needsSpace = studio.space == nil && (draft.owner != .mine || draft.isLocked)
        let advance = reviewing && item.owner == nil && studio.nextUnsortedID != nil
        VStack(alignment:.leading,spacing:12) {
            ClassificationFields(value:Binding(
                get:{studio.classification(for:item)},
                set:{studio.stageClassification($0,for:item)}
            ))
            if draft.isLocked {
                Label(text("위치와 회전이 잠깁니다.","Position and rotation are locked."),systemImage:"lock.fill")
                    .foregroundStyle(.orange).font(.callout)
            }
            if studio.space != nil {
                Text(text("이 공간의 모든 배치안에서 같은 가구에 적용됩니다.",
                          "Applies to this item in every layout of this space."))
                    .font(.callout).foregroundStyle(.primary.opacity(0.8)).fixedSize(horizontal:false,vertical:true)
            } else if needsSpace {
                Text(text("공간을 먼저 열거나 이동할 수 있는 내 가구로 지정하세요.",
                          "Open a space or choose your own non-fixed furniture."))
                    .font(.callout).foregroundStyle(.secondary)
            }
            Button {
                if studio.commitClassification(item,meshIndex:meshIndex,advance:advance) {completed()}
            } label: {
                Text(advance ? text("저장하고 다음","Save and Next") : reviewing ? text("분류 저장","Save classification") : L10n.text("저장"))
                    .frame(maxWidth:.infinity)
            }.studioButton(prominent:true).controlSize(.large)
                .disabled(!changed || !studio.canPersist || studio.busy || needsSpace)
                .keyboardShortcut(.return,modifiers:.command)
                .help(text("분류 저장  ⌘↩","Save classification  ⌘↩"))
                .accessibilityIdentifier("classification.save")
            if reviewing && (advance || changed) {
                HStack {
                    if changed {
                        Button(text("변경 취소","Revert")) {studio.classificationDrafts[item.id] = nil}
                            .buttonStyle(.link)
                    }
                    Spacer()
                    if advance {
                        Button(text("건너뛰기","Skip"),systemImage:"chevron.forward") {studio.nextUnsorted()}
                            .buttonStyle(.link).accessibilityIdentifier("capture.next")
                    }
                }
                if changed {
                    Text(text("아직 저장되지 않았습니다. 이 공간을 닫기 전까지 선택이 유지됩니다.",
                              "Unsaved. Your choices stay here until you close this space."))
                        .font(.caption).foregroundStyle(.primary.opacity(0.8)).fixedSize(horizontal:false,vertical:true)
                }
            }
        }
    }
}

#if DEBUG
#Preview("Classification · compact inspector") {
    @Previewable @State var value = FurnitureClassification(Furnishing(name:"Cabinet",type:"cabinet",width:80,depth:40,height:95))
    VStack(spacing:16) {
        ClassificationFields(value:$value)
        Divider()
        ClassificationSummary(value:value)
    }.frame(width:240).padding()
}
#endif
