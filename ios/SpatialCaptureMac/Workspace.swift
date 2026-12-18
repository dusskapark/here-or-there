import SwiftUI

extension Design {
    static func localizedName(_ name: String) -> String {
        PhotoReview.numbered(name,labels:["배치안","Layout"],translated:L10n.text("배치안")) ?? name
    }
    var displayName: String {Self.localizedName(name)}
}

enum PlanOrigin: String, CaseIterable {
    case original = "현재 배치 복사", empty = "빈집에서 시작", active = "편집 중인 배치안 복제"
    var symbol: String {
        switch self {
        case .original: "house"
        case .empty: "square.dashed"
        case .active: "square.on.square"
        }
    }
}

extension Studio {
    var layoutTitle: String { layer == .edit ? space?.design.displayName ?? L10n.text("배치안") : L10n.text(layer.rawValue) }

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
    @discardableResult
    func createDesign(from source:PlanOrigin, name:String) -> Bool {
        let clean = name.trimmingCharacters(in:.whitespacesAndNewlines)
        guard let s = space, !busy, canPersist, s.designs.count < 100,
              !clean.isEmpty, clean.count <= 36, !s.designs.contains(where:{$0.displayName == Design.localizedName(clean)})
        else {return false}
        if source == .original {return activateOriginal(name:clean)}
        space?.designs.append(Design(name:clean,items:source == .active ? items : fixedItems))
        changeDesign(s.designs.count)
        toast(L10n.text("{0} 생성 완료", clean))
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

struct StartDesign: View {
    var studio: Studio
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    private var invalid: Bool {
        let clean = name.trimmingCharacters(in:.whitespacesAndNewlines)
        return clean.isEmpty || clean.count > 36 || studio.space?.designs.contains(where:{$0.displayName == Design.localizedName(clean)}) == true
    }
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            Text(L10n.text("새 배치안")).font(.title2.weight(.semibold))
            TextField(L10n.text("배치안 이름"),text:$name).textFieldStyle(.roundedBorder).controlSize(.large)
            if invalid {Text(L10n.text("중복되지 않는 이름을 36자 이내로 입력하세요.")).font(.caption).foregroundStyle(.orange)}
            ForEach(PlanOrigin.allCases.filter(available),id:\.self) { source in
                Button {
                    if studio.createDesign(from:source,name:name) {dismiss()}
                } label: {
                    HStack {
                        Image(systemName:source.symbol).frame(width:22)
                        Text(L10n.text(source.rawValue))
                        Spacer()
                        Image(systemName:"chevron.right").font(.caption).foregroundStyle(.secondary)
                    }.padding(.horizontal,9).frame(height:32).contentShape(Rectangle())
                }.studioButton().disabled(invalid)
            }
            Text(L10n.text("원본과 기존 배치안은 그대로 유지됩니다.")).font(.caption).foregroundStyle(.secondary)
        }.padding(18).frame(width:290)
            .onAppear {name = studio.nextDesignName()}
    }
    func available(_ source: PlanOrigin) -> Bool {
        switch source {
        case .original: !studio.originals.isEmpty
        case .empty: true
        case .active: studio.layer == .edit && !studio.items.isEmpty
        }
    }
}
