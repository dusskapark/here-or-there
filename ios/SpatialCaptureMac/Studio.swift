import SwiftUI
import simd

enum ViewLayer: String, CaseIterable { case original = "현재 배치", empty = "빈집", edit = "배치안" }
enum StudioSheet: Identifiable {
    case room, product, manual, review, candidate(Furnishing), edit(PlacedItem), variants, aiHome, aiLayout
    var id: String {
        switch self {
        case .aiHome: return "aiHome"
        case .aiLayout: return "aiLayout"
        case .room: return "room"
        case .product: return "product"
        case .manual: return "manual"
        case .review: return "review"
        case .candidate(let f): return f.id.uuidString
        case .edit(let p): return p.id.uuidString
        case .variants: return "variants"
        }
    }
}

@MainActor @Observable final class Studio {
    let ai = AIControl()
    let mirror = EditorMirror()
    var settingsPath: [StudioSettingsPage] = []
    var inspectedHost: PluginHost?

    let disk: StudioDisk
    var index = StudioIndex()
    var sheet: StudioSheet?
    var sharing: ModelSharing?
    var error: String?
    var busy = false
    var started = false
    var restored = false
    var pendingFiles: [URL] = []
    var note: String?
    var layer = ViewLayer.original { didSet { if layer != .edit { selected = nil } } }
    var plan = false
    var high = false
    var loft = false
    var reset = 0
    var zoom: Float = 1
    var selected: UUID?
    var showInspector = false
    var focusedCandidate: UUID?
    var showExamples = false
    var highlighted: UUID?
    let temporaryReviewID = UUID()
    var reviewPhotos: [UUID:[PhotoMatch]] = [:]
    var photoRevision = 0
    var hasCapture = false
    var photoIssue: String?
    var review: [Furnishing] = []
    var originals: [Int:OriginalPart] = [:]
    var models: [SurfaceMesh] = []
    var floorY: Float = 0
    var canPersist = true
    private var cache: [UUID: SurfaceMesh] = [:]
    private(set) var undoStack: [[PlacedItem]] = []
    private(set) var redoStack: [[PlacedItem]] = []
    private(set) var beforeMove: [PlacedItem]?
    private var alertTask: Task<Void,Never>?
    init(disk: StudioDisk = .local) {self.disk = disk}

    var space: Space? {
        get { index.spaces.first { $0.id == index.selected } }
        set {
            if let newValue, let n = index.spaces.firstIndex(where: {$0.id == newValue.id}) {
                index.spaces[n] = newValue
            }
        }
    }
    var items: [PlacedItem] {
        get {space?.design.items ?? []}
        set {space?.design.items = newValue}
    }
    var chosen: PlacedItem? {items.first { $0.id == selected }}
    var warnings: [UUID:String] {
        guard layer == .edit else {return [:]}
        return Measurements.warnings(items,room:space?.room)
    }
    var visible: [DrawPart] {
        SceneGeometry.drawParts(models, floorY:floorY, high:high, loft:loft, original:layer == .original,
                                originals:originals, items:layer == .edit ? items : [], cache:cache)
    }
    var supportsLevels: Bool {models.contains{$0.layer == "upper"}}
    var supportsLoft: Bool {models.contains{$0.layer == "loft"}}
    var supportsOriginal: Bool {models.contains{$0.layer == "furniture"}}
    func fit() {zoom = 1;reset += 1}
    func select(_ id: UUID?) {
        selected = id
        if let chosen {highlighted = chosen.item.id}
    }
    func toast(_ message: String) {
        note = message
        alertTask?.cancel()
        alertTask = Task {
            try? await Task.sleep(for:.seconds(3))
            if !Task.isCancelled {note = nil}
        }
    }
    private var reportedLayout = false

    private func recordLayoutSave(added: Bool) {
        if added { UsageAnalytics.track(.furnitureAdded) }
        if !reportedLayout && UsageAnalytics.isEnabled {
            reportedLayout = true
            UsageAnalytics.track(.layoutSaved)
        }
    }

    func persist(layoutChanged: Bool = false, added: Bool = false) {
        guard canPersist else {error = L10n.text("기존 저장본 보호를 위해 자동 저장을 중단했습니다. 프로젝트 사본을 저장하세요.");return}
        do {
            try disk.persist(index)
            if layoutChanged || added { recordLayoutSave(added: added) }
        } catch {self.error = L10n.text("자동 저장 실패 · ") + error.localizedDescription}
    }
    func rebuild() {
        cache = Dictionary(uniqueKeysWithValues:items.map {($0.id,mesh(for:$0))})
    }
    func activate(_ space: Space, models: [SurfaceMesh], persistSelection: Bool = true) {
        mirror.stop()
        reportedLayout = false
        highlighted = nil
        showInspector = false
        index.selected = space.id
        self.models = models
            floorY = space.isModel ? SceneGeometry.floorLevel(models) : 0
        originals = OriginalPart.collect(from:models,floor:floorY)
        let initialPlan = space.designs.count == 1 && ["배치안 1", "Layout 1"].contains(space.design.name) && items.isEmpty
        layer = supportsOriginal && initialPlan ? .original : .edit
        high = false;loft = false;plan = false
        selected = nil;beforeMove = nil;undoStack = [];redoStack = []
        refreshPhotos();rebuild();fit()
        if persistSelection {persist()}
    }

    func addRoom(_ room: MeasuredRoom) throws {
        var clean = room
        clean.items = []
        let new = Space(name:room.name,room:clean,candidates:room.items)
        try new.validate()
        index.spaces.append(new)
        activate(new,models:SceneGeometry.room(room))
        UsageAnalytics.track(.spaceCreated)
    }
    func register(_ item: Furnishing, place: Bool) {
        guard item.valid else {return}
        if !index.inventory.contains(where:{$0.id == item.id}) {
            index.inventory.insert(item,at:0)
        }
        persist()
        if place {add(item)} else {toast(L10n.text("보관함에 등록했습니다."))}
    }
    func removeFromLibrary(_ id: UUID) {
        index.inventory.removeAll {$0.id == id}
        persist()
    }
    func changeDesign(_ n: Int, reloading: Bool = false) {
        guard let s = space, s.designs.indices.contains(n) else {return}
        if n == s.active && !reloading {
            layer = .edit
            return
        }
        space?.active = n;selected = nil;layer = .edit;beforeMove = nil
        undoStack = [];redoStack = [];rebuild();persist()
    }
    func newDesign(copy: Bool) {
        guard let s = space, s.designs.count < 100 else {return}
        let next = Design(name:nextDesignName(),items:copy ? items : [])
        space?.designs.append(next)
        changeDesign(s.designs.count)
    }
    func drop(_ token: String, point: SIMD2<Float>) {
        guard let id = UUID(uuidString:token),
              let f = (shelfItems + ProductDraft.catalog).first(where:{$0.id == id}) else {return}
        add(f,point:point)
    }
    func add(_ f: Furnishing, point: SIMD2<Float>? = nil) {
        guard f.valid, space != nil, !busy else {return}
        let center = point ?? space?.room?.center ?? modelCenter()
        guard abs(center.x) <= 2000, abs(center.y) <= 2000 else {return}
        // Adding to a read-only view must start from the scene the user can see.
        if layer != .edit && (space?.designs.count ?? 0) >= 100 {
            toast(L10n.text("배치안은 최대 100개까지 만들 수 있습니다."))
            return
        }
        if layer == .original {
            guard originals.count < 150, activateOriginal() else {
                toast(L10n.text("이 모델은 가구를 분리할 수 없습니다. 빈 배치안에서 시작하세요."))
                return
            }
        } else if layer == .empty {
            guard createDesign(from:.empty,name:nextDesignName()) else {return}
        }
        guard items.count < 150 else {toast(L10n.text("한 배치안에는 150개까지 배치할 수 있습니다."));return}
        let place = PlacedItem(item:FurniturePreviews.displayItem(f),x:center.x,z:center.y)
        layer = .edit
        record(items)
        items.append(place)
        cache[place.id] = mesh(for:place)
        select(place.id)
        persist(added:true)
    }
    // Apply an AI import exactly once as one index write. A failed write cannot
    // leave the shelf and visible scene out of sync.
    func receiveFurniture(_ data: Data) -> String {
        guard restored, !busy, beforeMove == nil, sheet == nil, error == nil else {return "busy"}
        guard canPersist, let request = try? JSONDecoder().decode(FurnitureRequest.self,from:data),
              let item = try? request.item() else {return "failed"}
        var next = index
        next.inventory.insert(item,at:0)
        var added: PlacedItem?
        var before = [PlacedItem]()
        var result = request.place ? "no-space" : "saved"
        if request.place, let n = next.spaces.firstIndex(where:{$0.id == next.selected}) {
            var target = next.spaces[n]
            let copy = layer != .edit
            switch layer {
            case .original: before = originals.keys.sorted().compactMap { originals[$0]?.placement }
            case .empty: before = []
            case .edit: before = target.design.items
            }
            result = "full"
            if before.count < 150 && (!copy || target.designs.count < 100) && (layer != .original || !before.isEmpty) {
                if copy {
                    target.designs.append(Design(name:nextDesignName(base:L10n.text("AI 배치안")),items:before))
                    target.active = target.designs.count - 1
                }
                let placement = suggestedPlacement(item,among:before)
                added = placement.item
                result = placement.review ? "review" : "placed"
                target.design.items.append(placement.item)
                next.spaces[n] = target
            }
        }
        do { try disk.persist(next) } catch {return "failed"}
        index = next
        showExamples = false
        highlighted = item.id
        if let added {
            recordLayoutSave(added:true)
            if layer != .edit {undoStack = []}
            record(before)
            layer = .edit
            rebuild()
            select(added.id)
            showInspector = true
        }
        toast(added == nil ? L10n.text("AI 가구를 보관함에 등록했습니다.") :
                result == "review" ? L10n.text("AI 가구를 배치했습니다. 겹침을 확인하세요.") : L10n.text("AI 가구를 배치했습니다."))
        return result
    }

    private func suggestedPlacement(_ f: Furnishing, among others: [PlacedItem]) -> (item:PlacedItem, review:Bool) {
        let center = space?.room?.center ?? modelCenter()
        let initial = PlacedItem(item:f,x:center.x,z:center.y)
        // Prefer the centre, then nearby free floor. Generic GLBs have no wall polygons.
        // Models face +Z. Keep seating behind an existing central piece when possible.
        let seating = f.type == "sofa" || f.type == "chair"
        let directions: [SIMD2<Float>] = seating
            ? [[0,-1],[-1,-1],[1,-1],[1,0],[-1,0],[0,1],[1,1],[-1,1]]
            : [[1,0],[-1,0],[0,1],[0,-1],[1,1],[-1,1],[1,-1],[-1,-1]]
        for ring in 0...4 {
            for direction in directions.prefix(ring == 0 ? 1 : directions.count) {
                let position = center + direction * (Float(ring)*0.45)
                var candidate = initial
                candidate.x = position.x
                candidate.z = position.y
                let conflicts = Measurements.warnings(others+[candidate],room:space?.room,only:candidate.id)
                if conflicts[candidate.id] == nil { return (candidate,false) }
            }
        }
        return (initial,true)
    }

    private func modelCenter() -> SIMD2<Float> {
        var minPoint = SIMD2<Float>(repeating:.infinity), maxPoint = -minPoint
        for mesh in models {
            for v in mesh.vertices {
                let p = SIMD2<Float>(v.position.x,v.position.z)
                minPoint = simd_min(minPoint,p);maxPoint = simd_max(maxPoint,p)
            }
        }
        return models.isEmpty ? .zero : (minPoint+maxPoint)*0.5
    }
    func move(_ id: UUID, point: SIMD2<Float>, final: Bool) {
        guard let n = items.firstIndex(where:{$0.id == id}), abs(point.x) <= 2000, abs(point.y) <= 2000 else {return}
        if beforeMove == nil {beforeMove = items}
        var next = items[n]
        next.x = point.x;next.z = point.y
        items[n] = next
        if final, let old = beforeMove {
            beforeMove = nil
            if old != items {record(old);persist(layoutChanged:true)}
        }
    }
    func edit(_ action:(inout PlacedItem)->Void) {
        guard let n = items.firstIndex(where:{$0.id == selected}) else {return}
        var next = items[n]
        action(&next)
        next.angle = (next.angle.truncatingRemainder(dividingBy:360) + 360).truncatingRemainder(dividingBy:360)
        guard next != items[n], next.item.valid, next.angle.isFinite, abs(next.x) <= 2000, abs(next.z) <= 2000 else {return}
        if next.item != items[n].item {
            let old = items[n].item
            if old.width != next.item.width || old.depth != next.item.depth || old.height != next.item.height ||
                old.color != next.item.color || old.type != next.item.type { next.modelIndex = nil }
            cache[next.id] = mesh(for:next)
        }
        record(items);items[n] = next;persist(layoutChanged:true)
    }
    func duplicate() {
        guard var p = chosen, items.count < 150 else {return}
        p.id = UUID();p.x += 0.35;p.z += 0.35
        guard abs(p.x) <= 2000,abs(p.z) <= 2000 else {return}
        record(items);items.append(p);cache[p.id] = mesh(for:p)
        select(p.id);persist()
    }
    func delete() {
        guard let id = selected else {return}
        record(items);items.removeAll {$0.id == id};cache[id] = nil;selected = nil;persist()
    }
    private func record(_ before: [PlacedItem]) {
        undoStack = Array(undoStack.suffix(39)) + [before];redoStack = []
    }
    func undo(_ redo: Bool = false) {
        if redo, let next = redoStack.popLast() {undoStack.append(items);items = next}
        else if !redo, let old = undoStack.popLast() {redoStack.append(items);items = old}
        else {return}
        selected = nil;rebuild();persist()
    }
}
