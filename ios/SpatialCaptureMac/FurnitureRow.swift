import SwiftUI

/// The layout, library and unplaced list describe the same furniture.
/// Only a placement has a distinct identity for selection and editing.
struct FurnitureRow: View {
    enum Context: Equatable {
        case placement(UUID), unplaced, library
    }

    let studio: Studio
    let item: Furnishing
    let context: Context
    @State private var hovering = false
    private let text = AIText.pick

    private var selected: Bool {
        if case let .placement(id) = context {return studio.selected == id}
        return studio.focusedFurnitureID == item.id
    }
    private var draggable: Bool {
        if case .placement = context {return false}
        return !item.isFixed && studio.space != nil
    }
    private var hint: String {
        if item.isFixed {return text("고정 가구는 이동할 수 없습니다.","Fixed furniture cannot be moved.")}
        if draggable {return text("클릭해 상세 보기 · 캔버스로 끌어서 배치","Click for details · Drag onto canvas to place")}
        return text("클릭해 상세 보기","Click for details")
    }

    var body: some View {
        Group {
            if draggable {
                content
                    .overlay {ShelfDrag(item:item,add:reveal,pick:inspect)}
                    .accessibilityElement(children:.combine)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction {inspect()}
                    .accessibilityAction(named:L10n.text("배치안에 추가")) {studio.add(item)}
            } else {
                Button(action:inspect) {content}.buttonStyle(.plain)
            }
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(item.displayTitle + " · " + item.dimensions + " · " + hint)
        .overlay(alignment:.trailing) {
            if context == .library && (hovering || selected) {actions}
        }
        .onHover {hovering = $0}
    }

    private var content: some View {
        HStack(spacing:4) {
            FurnitureSummary(item:item,group:studio.space?.captureGroup(for:item.id))
            if case let .placement(id) = context {
                let copies = studio.placements(of:item.id)
                if copies.count > 1, let index = copies.firstIndex(where:{$0.id == id}) {
                    Text("\(index+1)/\(copies.count)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            if item.isFixed {
                Image(systemName:"lock.fill").foregroundStyle(.orange).font(.caption)
            } else if draggable && !(context == .library && (hovering || selected)) {
                VStack(spacing:2) {
                    ForEach(0..<3,id:\.self) { _ in
                        HStack(spacing:2) {Circle().frame(width:3,height:3); Circle().frame(width:3,height:3)}
                    }
                }.foregroundStyle(.secondary).frame(width:16).accessibilityHidden(true)
            } else if context == .library {Color.clear.frame(width:16)}
        }
        .padding(.horizontal,8).frame(height:68)
        .background(selected ? Color.accentColor.opacity(0.35) : Color.primary.opacity(hovering ? 0.07 : 0),
                    in:.rect(cornerRadius:9))
        .contentShape(Rectangle())
    }

    private func inspect() {
        if case let .placement(id) = context {studio.inspectPlacement(id)}
        else {studio.focusFurniture(item)}
    }

    private func reveal() {
        studio.focusFurniture(item,inRoom:!studio.placements(of:item.id).isEmpty)
    }

    private var actions: some View {
        Menu {
            Button(L10n.text("배치안에 추가"),systemImage:"plus") {studio.add(item)}.disabled(!draggable)
            if studio.review.contains(where:{$0.id == item.id}) {
                Button(L10n.text("촬영 사진 보기"),systemImage:"photo") {studio.showReview(focusing:item.id)}
            }
            if studio.index.inventory.contains(where:{$0.id == item.id}) {
                Button(L10n.text("등록 해제"),role:.destructive) {studio.removeFromLibrary(item.id)}
            } else {
                Button(L10n.text("치수 확인 및 등록…"),systemImage:"pencil") {studio.sheet = .candidate(item)}
            }
        } label: {Image(systemName:"ellipsis").frame(width:24,height:26)}
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().padding(.trailing,3)
    }
}

struct FurnitureSummary: View {
    let item: Furnishing
    var inspector = false
    var group: (title: String, count: Int)?

    private var measurement: String {
        if item.source == "model" && (inspector || group != nil) {return "3D · " + item.dimensions}
        if group != nil && item.source == "scan" && !item.displayGroup.isEmpty {
            return item.displayGroup + " · " + item.dimensions
        }
        return item.dimensions
    }

    private var detail: String {
        guard !inspector else {return ""}
        if let source = item.aiSource, !source.isEmpty {return source}
        let count = group.map {AIText.pick("촬영 \($0.count)개","\($0.count) captures")}
        let tag = item.isFixed ? item.mobilityLabel : count ?? item.displayGroup
        return [item.owner?.label,tag].compactMap{$0}.filter{!$0.isEmpty}.joined(separator:" · ")
    }

    var body: some View {
        HStack(spacing:10) {
            FurnitureThumbnail(item:item)
                .frame(width:inspector ? 58 : 48,height:inspector ? 48 : 42)
            VStack(alignment:.leading,spacing:3) {
                Text(group?.title ?? item.displayTitle).font(inspector ? .title3.bold() : .body.weight(.semibold))
                    .lineLimit(inspector ? 2 : 1)
                Text(measurement).monospacedDigit().font(.caption).foregroundStyle(.primary.opacity(0.76))
                    .lineLimit(1).minimumScaleFactor(0.76)
                if !detail.isEmpty {
                    Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }.frame(maxWidth:.infinity,alignment:.leading)
        }
    }
}

struct FurnitureSearch: View {
    @Binding var query: String
    var body: some View {
        HStack {
            Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
            TextField(L10n.text("검색"),text:$query).textFieldStyle(.plain)
                .accessibilityLabel(L10n.text("가구 검색"))
            if !query.isEmpty {
                Button(L10n.text("지우기"),systemImage:"xmark.circle.fill") {query = ""}
                    .buttonStyle(.plain).labelStyle(.iconOnly)
            }
        }.padding(.horizontal,10).frame(height:32)
            .background(.black.opacity(0.14),in:.rect(cornerRadius:9))
    }
}

extension Furnishing {
    func matchesFurnitureSearch(_ query:String) -> Bool {
        query.isEmpty || [displayTitle,displayGroup,name,group,article,label,dimensions,mobilityLabel,owner?.label ?? ""]
            .joined(separator:" ").localizedCaseInsensitiveContains(query)
    }
}
