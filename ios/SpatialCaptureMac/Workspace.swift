import SwiftUI

extension Design {
    static func localizedName(_ name: String) -> String {
        PhotoReview.numbered(name,labels:["배치안","Layout"],translated:L10n.text("배치안")) ?? name
    }
    var displayName: String {Self.localizedName(name)}
}

enum PlanOrigin: Hashable {
    case active, original, empty
}

enum LayoutChoice: Hashable {
    case original, empty, design(UUID)
}

extension Studio {
    var layoutChoice: LayoutChoice {
        get {
            switch layer {
            case .original: return .original
            case .empty: return .empty
            case .edit: return space.map { .design($0.design.id) } ?? .empty
            }
        }
        set {
            guard !busy, let space else {return}
            switch newValue {
            case .original: if supportsOriginal {layer = .original}
            case .empty: layer = .empty
            case .design(let id):
                if let index = space.designs.firstIndex(where:{$0.id == id}) {changeDesign(index)}
            }
        }
    }

    var layoutTitle: String {
        switch layer {
        case .original: L10n.text("현재 배치")
        case .empty: L10n.text("빈집")
        case .edit: space?.design.displayName ?? L10n.text("배치안")
        }
    }

    // Older projects used longer automatic names. Keep the saved name intact,
    // and avoid introducing an ambiguous alias beside a user-named layout.
    var toolbarLayoutTitle: String {
        let title = layoutTitle
        guard layer == .edit, let space,
              let compact = PhotoReview.numbered(title,labels:["현재 배치 사본","Copy of current layout"],
                                                  translated:AIText.pick("현재 배치 사본","Layout copy")),
              !space.designs.contains(where:{$0.id != space.design.id && $0.displayName == compact})
        else {return title}
        return compact
    }

    // Registered measurements override the matching scan. Ownership is user-assigned.
    var shelfItems: [Furnishing] {
        var used = Set(index.spaces.flatMap(\.mergedCaptureIDs))
        // Keep measurement overrides when an item is unclassified, but hide it
        // from My Furniture until it is marked Mine again. Standalone entries
        // without a linked candidate remain available across spaces.
        var pending = Set<UUID>()
        if index.inventory.contains(where:{$0.owner == nil && $0.source == "scan"}) {
            for space in index.spaces {
                for f in space.captureRecords where f.owner == nil {pending.insert(f.id)}
            }
            for f in temporaryCandidates where f.owner == nil {pending.insert(f.id)}
        }
        let registered = index.inventory.filter { !$0.isFixed && $0.owner != .landlord && !pending.contains($0.id) && used.insert($0.id).inserted }
        let sources = index.spaces.filter{$0.id == index.selected} + index.spaces.filter{$0.id != index.selected}
        let priority = ["sofa","table","chair","shelf","desk","bed"]
        var byType = [String:[Furnishing]]()
        var rest = [Furnishing]()
        for s in sources {
            for f in s.captureRecords where !f.isFixed && f.owner == .mine && used.insert(f.id).inserted {
                if priority.contains(f.type) {byType[f.type,default:[]].append(f)}
                else {rest.append(f)}
            }
        }
        var result = registered
        for kind in priority {
            if let first = byType[kind]?.first { result.append(first) }
        }
        for kind in priority {result.append(contentsOf:byType[kind]?.dropFirst() ?? [])}
        return result + rest
    }

    func nextDesignName(base:String = L10n.text("배치안")) -> String {
        let names = Set(space?.designs.map(\.displayName) ?? [])
        var number = 1
        while names.contains(Design.localizedName("\(base) \(number)")) {number += 1}
        return "\(base) \(number)"
    }
    var canStartDesign: Bool {
        canPersist && !busy && (space?.designs.count ?? 100) < 100
    }

    func announceLayout(_ design: Design) {
        guard let space else {return}
        toast(AIText.pick("새 배치안","New layout") + " · \(space.name) › \(design.displayName)")
    }

    @discardableResult
    func createDesign(from source:PlanOrigin, name:String) -> Bool {
        let clean = name.trimmingCharacters(in:.whitespacesAndNewlines)
        guard let s = space, canStartDesign,
              !clean.isEmpty, clean.count <= 36, !s.designs.contains(where:{$0.displayName == Design.localizedName(clean)})
        else {return false}
        if source == .original {return activateOriginal(layer == .original ? selected : nil,name:clean)}
        guard source != .active || layer == .edit else {return false}
        let design = Design(name:clean,items:source == .active ? items : fixedItems)
        guard design.items.count <= 150 else {return false}
        space?.designs.append(design)
        changeDesign(s.designs.count)
        announceLayout(design)
        return true
    }
    func removeCurrentDesign() {
        guard let s = space, s.designs.count > 1, !busy, canPersist, layer == .edit else {return}
        var next = s
        next.designs.remove(at:s.active)
        next.active = min(s.active,next.designs.count-1)
        space = next
        changeDesign(next.active,reloading:true)
    }
}

/// The inspector shortcut retains the selected object in the new layout.
struct EditInNewLayout: View {
    let studio: Studio
    var placementID: UUID?
    private let text = AIText.pick

    var body: some View {
        VStack(alignment:.leading,spacing:7) {
            Button { studio.activateOriginal(placementID) } label: {
                Label(text("새 배치안으로 편집","Edit in New Layout"),systemImage:"square.stack")
                    .frame(maxWidth:.infinity)
            }.controlSize(.large).studioButton(prominent:true)
                .disabled(!studio.canStartDesign)
                .accessibilityIdentifier(placementID == nil ? "space.editLayout" : "furniture.editCopy")
            Text(text("이 공간에 ‘\(studio.nextDesignName())’만 추가합니다. 현재 배치는 그대로 유지됩니다.",
                      "Adds only “\(studio.nextDesignName())” to this space. The current layout stays unchanged."))
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
        }
    }
}

struct StartDesign: View {
    let studio: Studio
    private let text = AIText.pick
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var source = PlanOrigin.empty

    private var invalid: Bool {
        let clean = name.trimmingCharacters(in:.whitespacesAndNewlines)
        return clean.isEmpty || clean.count > 36 || studio.space?.designs.contains(where:{$0.displayName == Design.localizedName(clean)}) == true
    }

    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            Label(L10n.text("새 배치안"),systemImage:"square.stack").font(.title2.weight(.semibold))
            VStack(alignment:.leading,spacing:5) {
                Label(studio.space?.name ?? "",systemImage:"house").font(.headline).lineLimit(2)
                Text(text("이 공간에 배치안만 추가합니다. 현재 배치와 기존 배치안은 그대로 유지됩니다.",
                          "Adds a layout to this space. Your current and saved layouts stay unchanged."))
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            }
            Divider()
            VStack(alignment:.leading,spacing:6) {
                Text(L10n.text("배치안 이름")).font(.headline)
                TextField(L10n.text("배치안 이름"),text:$name).textFieldStyle(.roundedBorder).controlSize(.large)
                    .accessibilityIdentifier("layout.name")
                if invalid {Text(L10n.text("중복되지 않는 이름을 36자 이내로 입력하세요.")).font(.caption).foregroundStyle(.orange)}
            }
            VStack(alignment:.leading,spacing:6) {
                Text(text("시작 배치","Start from")).font(.headline)
                Picker(text("시작 배치","Start from"),selection:$source) {
                    if studio.layer == .edit, let design = studio.space?.design {
                        Text(text("편집 중인 배치안 · \(design.displayName)","Editing · \(design.displayName)")).tag(PlanOrigin.active)
                    }
                    if !studio.originals.isEmpty {
                        let count = studio.originalLayoutItems.count
                        Text(text("현재 배치 · 가구 \(count)개","Current layout · \(count) items")).tag(PlanOrigin.original)
                    }
                    let fixed = studio.fixedItems.count
                    Text(fixed == 0 ? L10n.text("빈집") : text("빈집 · 고정 가구 \(fixed)개 유지","Empty · Keep \(fixed) fixed items")).tag(PlanOrigin.empty)
                }.pickerStyle(.radioGroup).labelsHidden().lineLimit(1).truncationMode(.middle)
            }
            HStack {
                Spacer()
                Button(L10n.text("취소")) {dismiss()}.keyboardShortcut(.cancelAction).studioButton()
                Button(text("배치안 만들기","Create Layout")) {
                    if studio.createDesign(from:source,name:name) {dismiss()}
                }.keyboardShortcut(.defaultAction).studioButton(prominent:true)
                    .disabled(invalid || !studio.canStartDesign)
                    .accessibilityIdentifier("layout.create")
            }.controlSize(.large)
        }.padding(20).frame(width:344)
            .onAppear {
                name = studio.nextDesignName()
                if studio.layer == .edit {source = .active}
                else if studio.layer == .original && !studio.originals.isEmpty {source = .original}
            }
    }
}
