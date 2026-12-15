import SwiftUI
import simd

enum ViewLayer: String, CaseIterable { case original = "현재 배치", empty = "빈집", edit = "배치안" }
enum StudioSheet: Identifiable {
    case room, ikea, manual, review, candidate(Furnishing), edit(PlacedItem), variants, aiHome, aiLayout, aiSettings
    #if !HOT_STORE
    case temporaryShare
    #endif
    var id: String {
        switch self {
        case .aiSettings: return "aiSettings"
        case .aiHome: return "aiHome"
        case .aiLayout: return "aiLayout"
        #if !HOT_STORE
        case .temporaryShare: return "temporaryShare"
        #endif
        case .room: return "room"
        case .ikea: return "ikea"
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
    let disk: StudioDisk
    var index = StudioIndex()
    var sheet: StudioSheet?
    var airDrop: ModelAirDrop?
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
    var showIkea = false
    var highlighted: UUID?
    let temporaryReviewID = UUID()
    var reviewPhotos: [UUID:[PhotoMatch]] = [:]
    var photoRevision = 0
    var hasCapture = false
    var photoIssue: String?
    var review: [Furnishing] = []
    var originals: [Int:OriginalPart] = [:]
    var models: [SurfaceMesh] = []
    var sampleLayout = false
    var floorY: Float = 0
    var canPersist = true
    private var cache: [UUID: SurfaceMesh] = [:]
    private(set) var undoStack: [[PlacedItem]] = []
    private(set) var redoStack: [[PlacedItem]] = []
    private var beforeMove: [PlacedItem]?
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
        return Measurements.warnings(items,room:space?.room,sampleLayout:sampleLayout)
    }
    var visible: [DrawPart] {
        var parts = models.enumerated().compactMap { index, m -> DrawPart? in
            if m.layer == "upper" && !high {return nil}
            if m.layer == "loft" && !loft {return nil}
            if m.layer == "loftProps" && !(loft && layer == .original) {return nil}
            if m.layer == "furniture" && layer != .original {return nil}
            if let original = originals[index] {
                let p = original.placement
                var pose = matrix_identity_float4x4
                pose.columns.3 = [p.x,floorY + (p.elevation ?? 0),p.z,1]
                return DrawPart(mesh:original.mesh,transform:pose,placementID:p.id)
            }
            return DrawPart(mesh:m)
        }
        if layer == .edit {
            for item in items {
                guard let mesh = cache[item.id] else {continue}
                let quaternion = simd_quatf(angle:item.angle * .pi/180,axis:SIMD3(0,1,0))
                var pose = simd_float4x4(quaternion)
                pose.columns.3 = SIMD4(item.x,floorY + (item.elevation ?? 0),item.z,1)
                parts.append(DrawPart(mesh:mesh,transform:pose,placementID:item.id))
            }
        }
        return parts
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
    func persist() {
        guard canPersist else {error = "기존 저장본 보호를 위해 자동 저장을 중단했습니다. 프로젝트 사본을 저장하세요.";return}
        do {try disk.persist(index)} catch {self.error = "자동 저장 실패 · " + error.localizedDescription}
    }
    func rebuild() {
        cache = Dictionary(uniqueKeysWithValues:items.map {($0.id,mesh(for:$0))})
    }
    func activate(_ space: Space, models: [SurfaceMesh], persistSelection: Bool = true) {
        highlighted = nil
        showInspector = false
        index.selected = space.id
        self.models = models
        let names = Set(models.map(\.name))
        sampleLayout = names.contains("foundation_base") && names.contains("kitchen_cabinetry_fixed")
        // Registered homes store a separate walking surface above the foundation rim.
        // Keep furniture dropped from the inventory on the floor, even after reopening.
        let surface = models.first.flatMap { mesh -> Float? in
            guard mesh.layer == "base", !mesh.vertices.isEmpty,
                  mesh.vertices.allSatisfy({ $0.normal.y > 0.999 }) else {return nil}
            return mesh.vertices.map { $0.position.y }.min()
        }
        floorY = space.isModel && !sampleLayout ? surface ?? models.compactMap { mesh in
            mesh.vertices.reduce(Float.infinity) {min($0,$1.position.y)}
        }.min() ?? 0 : 0
        originals = OriginalPart.collect(from:models,floor:floorY)
        let initialPlan = space.designs.count == 1 && space.design.name == "배치안 1" && items.isEmpty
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
    }
    func register(_ item: Furnishing, place: Bool) {
        guard item.valid else {return}
        if !index.inventory.contains(where:{$0.id == item.id}) {
            index.inventory.insert(item,at:0)
        }
        persist()
        if place {add(item)} else {toast("보관함에 등록했습니다.")}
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
              let f = (shelfItems + IkeaMeasurements.catalog).first(where:{$0.id == id}) else {return}
        add(f,point:point)
    }
    func add(_ f: Furnishing, point: SIMD2<Float>? = nil) {
        guard f.valid, space != nil, !busy else {return}
        let center = point ?? space?.room?.center ?? modelCenter()
        guard abs(center.x) <= 2000, abs(center.y) <= 2000 else {return}
        // Adding to a read-only view must start from the scene the user can see.
        if layer != .edit && (space?.designs.count ?? 0) >= 100 {
            toast("배치안은 최대 100개까지 만들 수 있습니다.")
            return
        }
        if layer == .original {
            guard originals.count < 150, activateOriginal() else {
                toast("이 모델은 가구를 분리할 수 없습니다. 빈 배치안에서 시작하세요.")
                return
            }
        } else if layer == .empty {
            guard createDesign(from:.empty,name:nextDesignName()) else {return}
        }
        guard items.count < 150 else {toast("한 배치안에는 150개까지 배치할 수 있습니다.");return}
        let place = PlacedItem(item:FurniturePreviews.displayItem(f),x:center.x,z:center.y)
        layer = .edit
        record(items)
        items.append(place)
        cache[place.id] = mesh(for:place)
        select(place.id)
        persist()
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
            if old != items {record(old);persist()}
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
        record(items);items[n] = next;persist()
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
