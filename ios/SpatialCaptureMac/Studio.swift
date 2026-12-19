import SwiftUI
import simd

enum ViewLayer: String, CaseIterable { case original = "현재 배치", empty = "빈집", edit = "배치안" }
enum StudioSheet: Identifiable {
    case room, product, manual, candidate(Furnishing), edit(PlacedItem), variants
    var id: String {
        switch self {
        case .room: return "room"
        case .product: return "product"
        case .manual: return "manual"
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
    var index = StudioIndex() {
        willSet {
            // Any project write invalidates the snapshot used for comparison.
            cancelReplacement()
            if let previous = index.selected, previous != newValue.selected { endProjectAccess() }
        }
    }

    func endProjectAccess() {
        // Sandboxed tests with a custom disk must never change a user's grants.
        guard disk.root == StudioDisk.local.root ||
              ProcessInfo.processInfo.environment["HERE_OR_THERE_TEST_ROOT"]?.hasPrefix("/") == true else { return }
        MCPAccess.revokeProjects()
    }
    var sheet: StudioSheet?
    var spaceToDelete: Space?
    var canDeleteSpace: Bool {
        space != nil && canPersist && !busy && sheet == nil && !preparingProject && projectJob == nil
    }
    var sharing: ModelSharing?
    var error: String?
    var busy = false
    var reconstructionProgress: ReconstructionStep?
    var projectJob: UUID?
    var projectProgress: ReconstructionStep?
    var projectResult: String?
    var stopReconstruction: (() -> Void)?
    var started = false
    var restored = false
    var pendingFiles: [URL] = []
    var note: String?
    var layer = ViewLayer.original {
        didSet {
            if layer != oldValue {
                cancelReplacement()
                captureLink = nil
                placementMode = nil
                reconcileSelection()
            }
        }
    }
    var plan = false {
        didSet {if plan && framingLoft {fit()}}
    }
    var high = false
    var loft = false {
        didSet {if !loft && framingLoft {fit()}}
    }
    private(set) var framingLoft = false
    var reset = 0
    var zoom: Float = 1
    enum FurnitureSelection {
        case placement(UUID)
        case preview(Furnishing)
    }
    enum PlacementMode {case manual, noAutomaticFit}
    var captureLink: CaptureLink?
    var showingSuggestions = false
    var capturePairs: [CapturePair] = []
    var dismissedPairs: Set<[UUID]> = []
    @ObservationIgnored var suggestionTask: Task<Void,Never>?
    var placementMode: PlacementMode?
    enum InspectorTab {case placement, captures, alternatives}
    var inspectorTab: InspectorTab = .placement {
        didSet {if inspectorTab != .alternatives {cancelReplacement()}}
    }
    private(set) var replacementPreview: FurnitureOptions.Preview?
    var selection: FurnitureSelection? {
        didSet {
            showingSuggestions = false
            placementMode = nil
            captureLink = nil
            switch (oldValue, selection) {
            case let (.placement(old), .placement(new)) where old == new: break
            case let (.preview(old), .preview(new)) where old.id == new.id: break
            default: inspectorTab = .placement
            }
        }
    }
    var revealRequest = 0
    var roomFilter = ""
    var libraryQuery = ""
    var unplacedExpanded = false
    var viewingPhoto: [UUID:Int] = [:]
    enum Panel: Equatable { case properties, results, assistant, captured, settings }
    enum AIAction: Hashable { case refine, mirror }
    var browsingRoom = true
    var priorShelf: Shelf = .mine
    var panel: Panel? {
        didSet {
            if panel != .properties {cancelReplacement(); placementMode = nil; captureLink = nil; showingSuggestions = false}
            if oldValue == .settings && panel != .settings {settingsPath = []}
            if oldValue == .captured && panel != .captured && shelf == .captured {shelf = priorShelf}
        }
    }
    var aiAction: AIAction = .refine
    var preparingProject = false
    var showInspector: Bool {
        get { panel == .properties }
        set {
            if !newValue { panel = nil }
            else if panel == nil { panel = .properties }
        }
    }

    func togglePanel(_ target: Panel) {
        if panel == target {
            panel = target != .properties && selection != nil ? .properties : nil
            return
        }
        guard target == .results || target == .settings || space != nil else { return }
        if target == .assistant { aiAction = hasCapture ? .refine : .mirror }
        panel = target
    }

    func showAI(_ action: AIAction) {
        guard space != nil, action != .refine || hasCapture else { return }
        aiAction = action
        panel = .assistant
    }
    enum Shelf: Hashable { case mine, captured, presets }
    var columns: NavigationSplitViewVisibility = .all
    var shelf: Shelf = .mine
    var captureFilter = CaptureFilter()
    var focusedCandidate: UUID?
    // One draft per piece, shared between the review list and the inspector.
    // Navigation within the space never commits these values to the project.
    var classificationDrafts: [UUID:FurnitureClassification] = [:]
    let temporaryReviewID = UUID()
    var reviewPhotos: [UUID:[PhotoMatch]] = [:]
    var photoRevision = 0
    var hasCapture = false
    var photoIssue: String?
    // Inventory imports without an open project are temporary. A project owns its candidates.
    var temporaryCandidates: [Furnishing] = []
    var review: [Furnishing] { space?.candidates ?? temporaryCandidates }
    var originals: [Int:OriginalPart] = [:]
    var models: [SurfaceMesh] = []
    var sampleLayout = false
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
    var chosen: PlacedItem? { visibleItems.first { $0.id == selected } }
    var warnings: [UUID:String] {
        guard layer == .edit else {return [:]}
        return Measurements.warnings(items,room:space?.room,sampleLayout:sampleLayout)
    }
    var visible: [DrawPart] {
        SceneGeometry.drawParts(models, floorY:floorY, high:high, loft:loft, original:layer == .original,
                                originals:originals, items:layer == .original ? [] : visibleItems, cache:cache)
    }
    // Read the same local mesh as the canvas, without its world transform.
    func inspectorMesh(_ placement: PlacedItem) -> SurfaceMesh? {
        if let key = placement.modelIndex {return originals[key]?.mesh}
        return cache[placement.id]
    }

    var supportsLevels: Bool {models.contains{$0.layer == "upper"}}
    var supportsLoft: Bool {models.contains{$0.layer == "loft"}}
    var supportsOriginal: Bool {models.contains{$0.layer == "furniture"}}
    func fit(framingLoft: Bool = false) {
        self.framingLoft = framingLoft && loft && !plan
        zoom = 1
        reset += 1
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
        for fixed in fixedItems where cache[fixed.id] == nil {cache[fixed.id] = mesh(for:fixed)}
    }
    func activate(_ space: Space, models: [SurfaceMesh], persistSelection: Bool = true) {
        resetNavigation()
        mirror.stop()
        reportedLayout = false
        panel = space.reconstruction == nil ? nil : .properties
        index.selected = space.id
        self.models = models
        #if HOT_LOCAL_REFERENCE && !HOT_STORE
        let names = Set(models.map(\.name))
        sampleLayout = names.contains("foundation_base") && names.contains("kitchen_cabinetry_fixed")
        #endif
        floorY = space.isModel && !sampleLayout ? SceneGeometry.floorLevel(models) : 0
        originals = OriginalPart.collect(from:models,floor:floorY)
        for (key,metadata) in space.modelFurniture ?? [:] where metadata.valid {
            originals[key]?.placement.item = metadata
        }
        let initialPlan = space.designs.count == 1 && ["배치안 1", "Layout 1"].contains(space.design.name) && items.isEmpty
        layer = supportsOriginal && initialPlan ? .original : .edit
        high = false;loft = false;plan = false
        beforeMove = nil;undoStack = [];redoStack = []
        refreshPhotos();rebuild();fit()
        if persistSelection {persist()}
    }

    func clearActiveSpace() {
        resetNavigation()
        mirror.stop()
        showInspector = false
        models = []
        originals = [:]
        beforeMove = nil
        undoStack = []
        redoStack = []
        refreshPhotos()
        rebuild()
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
    func libraryVersion(of item: Furnishing) -> Furnishing {
        index.inventory.first { $0.id == item.id } ?? item
    }

    func register(_ item: Furnishing, place: Bool) {
        guard item.valid else {return}
        if let i = index.inventory.firstIndex(where:{$0.id == item.id}) {
            index.inventory[i] = item
        } else {
            index.inventory.insert(item,at:0)
        }
        persist()
        if place {
            returnToCanvas()
            add(item)
        } else {
            if onCanvas {
                if shelfItems.contains(where:{$0.id == item.id}) {
                    showLibrary(.mine)
                    focusFurniture(item)
                } else if unplaced.contains(where:{$0.id == item.id}) {
                    browsingRoom = true
                    inspectLibrary(item)
                }
            } else if shelfPreview?.id == item.id { selection = .preview(item) }
            toast(L10n.text("보관함에 등록했습니다."))
        }
    }
    func removeFromLibrary(_ id: UUID) {
        index.inventory.removeAll {$0.id == id}
        reconcileSelection()
        persist()
    }
    func changeDesign(_ n: Int, reloading: Bool = false) {
        guard let s = space, s.designs.indices.contains(n) else {return}
        captureLink = nil
        placementMode = nil
        if n == s.active && !reloading {
            layer = .edit
            return
        }
        space?.active = n;layer = .edit;beforeMove = nil
        reconcileSelection()
        undoStack = [];redoStack = [];rebuild();persist()
    }
    func newDesign(copy: Bool) {
        guard let s = space, s.designs.count < 100, fixedItems.count <= 150 else {return}
        let next = Design(name:nextDesignName(),items:copy ? items : fixedItems)
        space?.designs.append(next)
        changeDesign(s.designs.count)
    }
    func drop(_ token: String, point: SIMD2<Float>) {
        guard onCanvas, captureLink == nil, let id = UUID(uuidString:token),
              let item = (unplaced + shelfItems + ProductDraft.catalog).first(where:{$0.id == id}),
              !item.isFixed else {return}
        add(item,point:point)
    }
    func add(_ f: Furnishing, point: SIMD2<Float>? = nil) {
        guard f.valid, space != nil, !busy, onCanvas, !f.isFixed else {return}
        let display = FurniturePreviews.displayItem(f)
        let place: PlacedItem
        if let point {
            guard abs(point.x) <= 2000, abs(point.y) <= 2000 else {return}
            place = PlacedItem(item:display,x:point.x,z:point.y)
        } else {
            guard case let .placed(candidate) = suggestedPlacement(display,among:visibleItems) else {
                beginPlacement(f,mode:.noAutomaticFit)
                return
            }
            place = candidate
        }
        // Adding to a read-only view must start from the scene the user can see.
        if layer != .edit && (space?.designs.count ?? 0) >= 100 {
            toast(L10n.text("배치안은 최대 100개까지 만들 수 있습니다."))
            return
        }
        if layer == .original {
            guard originals.count < 150, activateOriginal() else {
                toast(L10n.text("이 공간에서는 가구를 분리할 수 없습니다. 빈 배치안에서 시작하세요."))
                return
            }
        } else if layer == .empty {
            guard createDesign(from:.empty,name:nextDesignName()) else {return}
        }
        guard items.count < 150 else {toast(L10n.text("한 배치안에는 150개까지 배치할 수 있습니다."));return}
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
            before = visibleItems
            result = "full"
            if before.count < 150 && (!copy || target.designs.count < 100) && (layer != .original || !before.isEmpty) {
                switch suggestedPlacement(item,among:before,room:request.target_room,near:request.near_kind) {
                case .unknownRoom: result = "room-unknown"
                case .noFit: result = "no-fit"
                case .placed(let candidate):
                    if copy {
                        target.designs.append(Design(name:nextDesignName(base:L10n.text("AI 배치안")),items:before))
                        target.active = target.designs.count - 1
                    }
                    added = candidate
                    result = "placed"
                    target.design.items.append(candidate)
                    next.spaces[n] = target
                }
            }
        }
        do { try disk.persist(next) } catch {return "failed"}
        index = next
        selectShelf(.mine)
        browsingRoom = false
        inspectLibrary(item)
        if let added {
            recordLayoutSave(added:true)
            if layer != .edit {undoStack = []}
            record(before)
            layer = .edit
            rebuild()
            select(added.id)
            panel = .properties
        }
        switch result {
        case "room-unknown": toast(L10n.text("방을 확인할 수 없어 가구만 보관함에 등록했습니다."))
        case "no-fit": toast(L10n.text("통로를 확보할 수 없어 가구만 보관함에 등록했습니다."))
        case "placed": toast(L10n.text("AI 가구를 배치했습니다."))
        default: toast(L10n.text("AI 가구를 보관함에 등록했습니다."))
        }
        return result
    }

    var visibleItems: [PlacedItem] {
        switch layer {
        case .original: return originals.keys.sorted().compactMap { originals[$0]?.placement }
        case .empty: return fixedItems
        case .edit: return items
        }
    }

    private func suggestedPlacement(_ f:Furnishing, among others:[PlacedItem], room:String? = nil, near:String? = nil) -> RoomPlacement.Result {
        guard let space else {return .noFit}
        if let plan = RoomPlacement(models:models,floorY:floorY,height:f.height/100) {
            return plan.choose(f,space:space,models:models,others:others,room:room,near:near,sampleLayout:sampleLayout)
        }
        // A standalone furniture GLB has no room or walls. Preserve unscoped
        // side-by-side comparisons only on this explicitly unbounded canvas.
        guard room == nil, near == nil else {return .unknownRoom}
        guard !models.isEmpty, models.allSatisfy({$0.layer == "furniture"}) else {return .noFit}
        let edge = others.map { $0.x + max($0.item.width,$0.item.depth)/200 }.max() ?? 0
        let x = edge + 0.6 + f.width/200
        guard x < 2000 else { return .noFit }
        return .placed(PlacedItem(item:f,x:x,z:others.first?.z ?? 0))
    }
    func move(_ id: UUID, point: SIMD2<Float>, final: Bool) {
        guard editing, let n = items.firstIndex(where:{$0.id == id}), !items[n].item.isFixed, abs(point.x) <= 2000, abs(point.y) <= 2000 else {return}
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
        guard canTransform,let n = items.firstIndex(where:{$0.id == selected}) else {return}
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
    // Keep both the project and the committed mesh cache unchanged while
    // comparing. Only the editor's draw list sees the proposed placement.
    func previewReplacement(_ target:PlacedItem, with match:FurnitureOptions.Match) {
        guard panel == .properties, inspectorTab == .alternatives, !busy, captureLink == nil,
              beforeMove == nil, chosen == target, !target.item.isFixed,
              let choice = alternatives(for:target.item,placement:target).first(where:{$0.id == match.id}),
              choice.item == match.item, choice.quarterTurn == match.quarterTurn else {return}
        let candidate = choice.replacing(target)
        replacementPreview = FurnitureOptions.Preview(target:target,match:choice,candidate:candidate,
                                                       mesh:mesh(for:candidate))
        revealRequest &+= 1
    }

    func showOriginalFurniture(_ show:Bool) {
        replacementPreview?.showingOriginal = show
    }

    func cancelReplacement() {
        if replacementPreview != nil {replacementPreview = nil}
    }

    func confirmReplacement(_ id:UUID) {
        guard let preview = replacementPreview, preview.candidate.id == id, !preview.showingOriginal,
              canPersist, !busy, beforeMove == nil, chosen == preview.target else {return}
        let target = preview.target
        // Don't commit a stale library item or a candidate that disappeared
        // when a background capture match finished.
        guard alternatives(for:target.item,placement:target).contains(where:{
            $0.item == preview.match.item && $0.quarterTurn == preview.match.quarterTurn
        }) else {
            cancelReplacement()
            return
        }
        if layer == .original && !activateOriginal(target.id) {return}
        cancelReplacement()
        guard canTransform, chosen == target, let i = items.firstIndex(where:{$0.id == target.id}) else {return}
        record(items)
        items[i] = preview.candidate
        cache[target.id] = nil
        cache[preview.candidate.id] = preview.mesh
        inspectPlacement(preview.candidate.id)
        persist(layoutChanged:true)
    }

    func duplicate() {
        guard canTransform,var p = chosen, items.count < 150 else {return}
        p.id = UUID();p.x += 0.35;p.z += 0.35
        guard abs(p.x) <= 2000,abs(p.z) <= 2000 else {return}
        record(items);items.append(p);cache[p.id] = mesh(for:p)
        select(p.id);persist()
    }
    func delete() {
        guard canTransform, let id = selected else {return}
        record(items);items.removeAll {$0.id == id};cache[id] = nil;select(nil);persist()
    }
    func reconcileHistory(for item: Furnishing, meshIndex: Int?, onlyMesh: Bool = false) {
        func included(_ placement: PlacedItem) -> Bool {
            (meshIndex != nil && placement.modelIndex == meshIndex) ||
                (!onlyMesh && placement.item.id == item.id)
        }
        // A classification isn't a layout undo. A newly fixed object keeps its
        // current transform even in older snapshots of unrelated edits.
        func rebase(_ history: [[PlacedItem]]) -> [[PlacedItem]] {
            return history.compactMap { state in
                var result = state
                for i in result.indices where included(result[i]) {
                    result[i].item.id = item.id
                    result[i].item.owner = item.owner
                    result[i].item.mobility = item.mobility
                }
                if item.isFixed {
                    // Preserve the stacking order of unrelated placements.
                    result.removeAll(where:included)
                    for (index, placement) in items.enumerated() where included(placement) {
                        result.insert(placement,at:min(index,result.count))
                    }
                }
                return result.count <= 150 && result != items ? result : nil
            }
        }
        undoStack = rebase(undoStack)
        redoStack = rebase(redoStack)
    }
    private func record(_ before: [PlacedItem]) {
        undoStack = Array(undoStack.suffix(39)) + [before];redoStack = []
    }
    func undo(_ redo: Bool = false) {
        guard editing else {return}
        placementMode = nil
        if redo, let next = redoStack.popLast() {undoStack.append(items);items = next}
        else if !redo, let old = undoStack.popLast() {redoStack.append(items);items = old}
        else {return}
        reconcileSelection();rebuild();persist()
    }
}
