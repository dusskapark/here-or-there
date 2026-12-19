import SwiftUI
import simd

struct HomeGeometry: Sendable {
    let meshes: [SurfaceMesh]
    let originals: [Int: OriginalPart]
    let floor: Float
    let layers: Set<String>
    let sampleLayout: Bool

    init(_ meshes: [SurfaceMesh], sampleLayout: Bool = false, manual: Bool = false) {
        self.meshes = meshes
        self.sampleLayout = sampleLayout
        floor = manual || sampleLayout ? 0 : SceneGeometry.floorLevel(meshes)
        var tags = Set(meshes.map(\.layer))
        if tags.contains("loftProps") { tags.formUnion(["loft", "furniture"]) }
        layers = tags
        originals = OriginalPart.collect(from: meshes, floor: floor)
    }
}

/// Decode the model, measurements and existing layouts off the UI thread.
/// An incoming file preview never reads the library or the capture archive.
struct NativeSource: Identifiable, Sendable {
    let id = UUID()
    let name: String
    let home: HomeGeometry
    let homeKey: String
    let previewOnly: Bool
    let store: ViewerPlannerStore
    let book: LayoutBook?
    let scans: [MeasuredRoom]
    var standalone: Bool { home.meshes.isEmpty }

    init(name: String, projectID: UUID?, model: ViewerModel?, store: ViewerPlannerStore = .init()) {
        self.name = name
        self.store = store
        previewOnly = projectID == nil
        home = HomeGeometry(model?.meshes ?? [], sampleLayout: model?.sampleLayout == true)
        homeKey = (model == nil ? "start-" : "") + (projectID?.uuidString ?? "")
        if let projectID {
            book = try? store.loadBook()
            scans = store.captures(for: projectID).enumerated().compactMap { i, raw in
                guard let data = try? JSONSerialization.data(withJSONObject: raw) else { return nil }
                return try? Measurements.parse(data, name: L10n.text("{0} · 촬영 {1}", name, i + 1), index: i + 1)
            }
        } else {
            book = nil
            scans = []
        }
    }
}

@MainActor @Observable
final class LayoutSession {
    let source: NativeSource
    private(set) var book: LayoutBook
    private(set) var geometry: HomeGeometry
    private(set) var editing: Bool
    private(set) var target: LayoutBook.Target?
    private(set) var items = [PlacedItem]()
    private(set) var past = [[PlacedItem]]()
    private(set) var future = [[PlacedItem]]()
    private(set) var cache = [UUID: SurfaceMesh]()
    @ObservationIgnored private var attachments = [String: HomeGeometry]()
    @ObservationIgnored private var dragStart: [PlacedItem]?
    @ObservationIgnored private var reportedLayout = false

    var selected: UUID?
    var original = true
    var high = false
    var loft = false
    var plan = false
    var measuring = false
    var reset = 0
    var zoom: Float = 1
    var problem: String?
    var gap: String?
    var measurement: String?
    @ObservationIgnored var cameraCenter: SIMD2<Float>?

    init(_ source: NativeSource) {
        self.source = source
        book = source.book ?? LayoutBook()
        geometry = source.home
        editing = source.standalone && !source.previewOnly
        if editing { restore() }
    }

    var key: String { target?.id ?? source.homeKey }
    var name: String { target?.name ?? source.name }
    var chosen: PlacedItem? { items.first { $0.id == selected } }
    var warnings: [UUID: String] {
        editing ? Measurements.warnings(items, room: target?.room, sampleLayout: geometry.sampleLayout) : [:]
    }
    var candidates: [Furnishing] {
        let scanned = source.scans.flatMap(\.items)
        let extracted = source.home.originals.sorted { $0.key < $1.key }.map { $0.value.placement.item }
        var seen = Set<UUID>()
        return (scanned + extracted + (target?.room?.items ?? [])).filter { seen.insert($0.id).inserted }
    }
    // A copy already contains the source triangles, including their original pivots.
    var hasCopiedFurniture: Bool { items.contains { $0.modelIndex != nil } }

    var parts: [DrawPart] {
        SceneGeometry.drawParts(
            geometry.meshes, floorY: geometry.floor, high: high, loft: loft,
            original: original && !hasCopiedFurniture, originals: geometry.originals,
            items: editing ? items : [], cache: cache)
    }
    var exportParts: [DrawPart] {
        var snapshot = parts
        let placed = Set(items.map(\.id))
        for i in snapshot.indices {
            if let id = snapshot[i].placementID, !placed.contains(id) {
                snapshot[i].placementID = nil
            }
        }
        return snapshot
    }
    var requiresAttachment: Bool { target?.fingerprint != nil && geometry.meshes.isEmpty }

    func startEditing() {
        guard !source.previewOnly else { return }
        editing = true
        restore()
    }
    private func restore() {
        let previous = book.targets.first { $0.id == book.last[source.homeKey] }
        switchTo(previous, save: false)
        if source.book == nil { problem = L10n.text("저장한 배치 정보를 읽을 수 없습니다. 원본은 유지됩니다.") }
    }
    func finishEditing() {
        editing = false
        switchTo(nil, save: false)
    }
    func switchTo(_ space: LayoutBook.Target?, save: Bool = true) {
        target = space
        if let room = space?.room {
            geometry = HomeGeometry(SceneGeometry.room(room), manual: true)
        } else if let space {
            geometry = attachments[space.id] ?? HomeGeometry([])
        } else {
            geometry = source.home
        }
        items = editing ? book.layouts[key] ?? [] : []
        selected = nil
        dragStart = nil
        past = []
        future = []
        original = !editing
        plan = false
        high = false
        loft = false
        fit()
        rebuild()
        if save {
            book.last[source.homeKey] = key
            persist()
        }
    }
    func addRoom(_ room: MeasuredRoom) {
        let target = LayoutBook.Target(name: room.name, room: room)
        book.targets.append(target)
        switchTo(target)
    }
    func attach(name: String, fingerprint: String, model: HomeGeometry) throws {
        let space: LayoutBook.Target
        if requiresAttachment, let target {
            guard target.fingerprint == fingerprint else {
                throw StudioError(L10n.text("이 공간을 만들 때 사용한 파일을 선택하세요."))
            }
            space = target
        } else {
            space = .init(name: name, fingerprint: fingerprint)
            book.targets.append(space)
        }
        attachments[space.id] = model
        switchTo(space)
    }
    func removeTarget(_ id: String) -> Bool {
        guard book.targets.contains(where: { $0.id == id }) else { return true }
        var next = book
        next.targets.removeAll { $0.id == id }
        next.layouts[id] = nil
        next.last = next.last.filter { $0.value != id }
        guard persist(next) else { return false }
        book = next
        attachments[id] = nil
        if target?.id == id { switchTo(nil, save: false) }
        return true
    }
    func fit() {
        zoom = 1
        reset += 1
        measuring = false
        measurement = nil
        gap = nil
        cameraCenter = nil
    }
    func register(_ value: Furnishing) {
        if let i = book.library.firstIndex(where: { $0.id == value.id }) {
            book.library[i] = value
        } else {
            book.library.insert(value, at: 0)
        }
        persist()
    }
    func unregister(_ id: UUID) {
        book.library.removeAll { $0.id == id }
        persist()
    }
    private func persist() {
        _ = persist(book)
    }

    private func persist(_ snapshot: LayoutBook) -> Bool {
        guard source.book != nil, !source.previewOnly else {
            problem = L10n.text("저장한 배치 정보를 읽을 수 없습니다. 원본은 유지됩니다.")
            return false
        }
        do {
            try source.store.writeBook(snapshot)
            return true
        } catch {
            problem = L10n.text("이 기기에 가구 배치를 저장할 수 없어요.")
            return false
        }
    }

    private func rebuild() {
        let active = Set(items.map(\.id))
        cache = cache.filter { active.contains($0.key) }
        for p in items where cache[p.id] == nil {
            // A replacement GLB may reuse a mesh index for a different piece.
            if let index = p.modelIndex, let original = geometry.originals[index],
                original.placement.item.type == p.item.type,
                original.placement.item.width == p.item.width,
                original.placement.item.depth == p.item.depth,
                original.placement.item.height == p.item.height
            {
                cache[p.id] = original.mesh
            } else {
                cache[p.id] = SceneGeometry.furniture(p.item)
            }
        }
    }
    private func commit(_ next: [PlacedItem], selection: UUID?, record: Bool = true) {
        guard editing, !source.previewOnly, !geometry.meshes.isEmpty else { return }
        guard next.count <= 150 else {
            problem = L10n.text("한 공간에 가구를 최대 150개까지 놓을 수 있어요.")
            return
        }
        if record {
            past.append(items)
            if past.count > 40 { past.removeFirst() }
            future.removeAll()
        }
        if next.count > items.count && record { UsageAnalytics.track(.furnitureAdded) }
        if !reportedLayout {
            reportedLayout = true
            UsageAnalytics.track(.layoutSaved)
        }
        for p in next {
            if let old = items.first(where: { $0.id == p.id }), old.item != p.item || old.modelIndex != p.modelIndex {
                cache[p.id] = nil
            }
        }
        items = next
        selected = selection
        rebuild()
        book.layouts[key] = next
        persist()
    }
    func place(_ item: Furnishing) {
        guard item.valid else { return }
        let center = cameraCenter ?? target?.room?.center ?? .zero
        let added = PlacedItem(item: item, x: center.x, z: center.y)
        commit(items + [added], selection: added.id)
    }
    func copyOriginals() {
        let list = geometry.originals.sorted { $0.key < $1.key }.map { $0.value.placement }
        guard items.isEmpty, !list.isEmpty else { return }
        original = false
        commit(list, selection: nil)
    }
    func change(_ body: (inout PlacedItem) -> Void) {
        guard let i = items.firstIndex(where: { $0.id == selected }) else { return }
        var next = items
        body(&next[i])
        commit(next, selection: selected)
    }
    func duplicate() {
        guard var p = chosen else { return }
        p.id = UUID()
        p.x += p.item.width / 100 + 0.05
        commit(items + [p], selection: p.id)
    }
    func clear() { commit([], selection: nil) }
    func turn(_ delta: Float) { change { $0.angle = ($0.angle + delta + 360).truncatingRemainder(dividingBy: 360) } }
    func erase() { commit(items.filter { $0.id != selected }, selection: nil) }
    func move(_ id: UUID, to point: SIMD2<Float>, end: Bool) {
        guard let i = items.firstIndex(where: { $0.id == id }), abs(point.x) < 100_000, abs(point.y) < 100_000 else {
            return
        }
        if dragStart == nil { dragStart = items }
        items[i].x = point.x
        items[i].z = point.y
        if end, let before = dragStart {
            let next = items
            items = before
            dragStart = nil
            gap = nil
            if next != before { commit(next, selection: id) }
        }
    }
    func cancelMove() {
        if let dragStart { items = dragStart }
        dragStart = nil
        gap = nil
    }
    func undo() {
        guard let previous = past.popLast() else { return }
        future.append(items)
        commit(previous, selection: nil, record: false)
    }
    func redo() {
        guard let next = future.popLast() else { return }
        past.append(items)
        commit(next, selection: nil, record: false)
    }
}
