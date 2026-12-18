import SwiftUI

extension ModelIdentity {
    // Both the preview and commit must preserve manual edits and fixed model constraints.
    static func linking(_ capture: Furnishing, to original: Furnishing, baseline: ModelIdentity) -> ModelIdentity {
        if original.id == capture.id {return ModelIdentity(original)}
        var result = baseline
        result.id = capture.id
        result.owner = capture.owner ?? baseline.owner
        if baseline.mobility != .builtIn && baseline.mobility != .fixed {
            result.mobility = capture.mobility ?? baseline.mobility
        }
        return result
    }
}

/// A comparison is local to one selected model. A highlighted candidate is only
/// a preview, never an implicit write or a selection on the Metal canvas.
@MainActor @Observable final class CaptureLink {
    let spaceID: UUID
    let target: PlacedItem
    let key: Int
    let originalIDs: [UUID]
    private(set) var picked: [UUID]
    private let shared: Set<UUID>
    private let unavailable: Set<UUID>
    private(set) var suggestion: CaptureSuggestion?
    var current: UUID? {originalIDs.first}
    var primary: Furnishing? {candidates.first {$0.id == picked.first}}

    func makePrimary(_ id: UUID) {
        guard let i = picked.firstIndex(of:id), i > 0 else {return}
        picked.remove(at:i)
        picked.insert(id,at:0)
    }

    func prioritize(_ proposal: CaptureSuggestion?) {
        guard let proposal, proposal.modelKeys.contains(key), proposal.id.allSatisfy(canPick) else {return}
        let atStart = selected == results.first?.id && !changed && query.isEmpty && group == nil
        suggestion = proposal
        filter()
        if atStart {selected = proposal.id.first}
    }

    // Only the explicit review action stages checks. No write until Confirm.
    func stageSuggestion() {
        guard let suggestion else {return}
        for id in suggestion.id where !picked.contains(id) {toggle(id)}
        if let last = suggestion.id.last {reveal(last)}
    }

    // Keep unchecked suggestions and linked records in view while reviewing.
    // Filtering the sidebar must never change the pending merge.
    var comparison: [Furnishing] {
        var seen = Set<UUID>()
        let ids = originalIDs + (suggestion?.id ?? []) + picked
        let records = Dictionary(uniqueKeysWithValues:candidates.map {($0.id,$0)})
        return ids.filter {seen.insert($0).inserted}.compactMap {records[$0]}
    }

    var changed: Bool {picked != originalIDs}

    func canPick(_ id: UUID) -> Bool {
        if picked.contains(id) {return true}
        if unavailable.contains(id) {return false}
        return picked.isEmpty || (!shared.contains(id) && shared.isDisjoint(with:picked))
    }

    func toggle(_ id: UUID) {
        if let i = picked.firstIndex(of:id) {
            picked.remove(at:i)
        } else if canPick(id), candidates.contains(where:{$0.id == id}) {
            picked.append(id)
            if results.contains(where:{$0.id == id}) {selected = id}
        }
    }

    func reveal(_ id: UUID) {
        if !results.contains(where:{$0.id == id}) {query = ""; group = nil}
        selected = id
    }
    let candidates: [Furnishing]
    let groups: [String]
    var query = "" {didSet {filter()}}
    var group: String? {didSet {filter()}}
    private(set) var results: [Furnishing] = []
    var selected: UUID?
    var previewOrdinals: [UUID:Int] = [:]

    init?(space: Space, target: PlacedItem) {
        guard let key = target.modelIndex, !space.candidates.isEmpty else {return nil}
        self.key = key
        self.spaceID = space.id
        self.target = target
        let linked = space.captureIDs(for:key)
        originalIDs = linked
        picked = linked
        let otherModels = (space.modelFurniture ?? [:]).filter{$0.key != key}
        shared = Set(otherModels.values.map(\.id))
        // A shared scan can still describe two separate meshes (e.g. stacked
        // appliances), but cannot become an alias for a different object.
        let grouped = (space.additionalCaptures ?? [:]).keys.filter{$0 != key}
        unavailable = Set(grouped.flatMap {space.captureIDs(for:$0)})
        groups = Set(space.candidates.map(\.displayGroup)).filter{!$0.isEmpty}
            .sorted{$0.localizedStandardCompare($1) == .orderedAscending}
        // Compute scores once. Name fragments help distinguish e.g. a washer /
        // dryer capture from a fridge even though both are appliances.
        let scores = space.candidates.enumerated().map { index, item in
            (index, linked.firstIndex(of:item.id).map {Float($0 - linked.count)}
                ?? Self.rank(item,for:target.item))
        }
        candidates = scores.sorted { a,b in a.1 == b.1 ? a.0 < b.0 : a.1 < b.1 }
            .map {space.candidates[$0.0]}
        filter()
    }

    private static func rank(_ item:Furnishing, for target:Furnishing) -> Float {
        let name = target.displayTitle.trimmingCharacters(in:.decimalDigits.union(.whitespaces))
        let sameName = name.count >= 2 && item.displayTitle.localizedCaseInsensitiveContains(name)
        let sameKind = item.type == target.type && item.type != "other"
        let category: Float = sameName ? 0 : sameKind ? 1 : 2
        func gap(_ a:Float,_ b:Float) -> Float {abs(a-b)/max(a,b,1)}
        let direct = gap(target.width,item.width) + gap(target.depth,item.depth)
        let rotated = gap(target.depth,item.width) + gap(target.width,item.depth)
        return category + (min(direct,rotated) + gap(target.height,item.height))/3
    }

    private func filter() {
        let terms = query.split(whereSeparator:\.isWhitespace).map(String.init)
        results = candidates.filter { item in
            (group == nil || group == item.displayGroup) && terms.allSatisfy(item.matchesFurnitureSearch)
        }
        if let suggestion {
            let ids = suggestion.id
            let first = ids.compactMap {id in results.first(where:{$0.id == id})}
            results = first + results.filter {!ids.contains($0.id)}
        }
        // Keep the item being compared when the search broadens again.
        if !results.contains(where:{$0.id == selected}) {selected = results.first?.id}
    }

    var preview: Furnishing? {
        results.first(where:{$0.id == selected})
    }
}

extension Studio {
    func compareCaptures() {
        guard onCanvas, !busy, let space, let target = chosen, let key = target.modelIndex,
              originals[key] != nil, let link = CaptureLink(space:space,target:target) else {return}
        link.prioritize(suggestions.first(where:{$0.modelKeys.contains(key)}))
        columns = .all
        panel = .properties
        inspectorTab = .captures
        captureLink = link
    }

    func linkResult(_ link: CaptureLink) -> FurnitureClassification? {
        guard let primary = link.primary, var model = originals[link.key]?.placement.item else {return nil}
        let baseline = space?.beforeCaptureLink?[link.key] ?? ModelIdentity(model)
        let result = ModelIdentity.linking(primary,to:model,baseline:baseline)
        result.apply(to:&model)
        return FurnitureClassification(model)
    }

    func confirmCapture(_ link: CaptureLink, unlink: Bool = false) {
        guard link === captureLink, space?.id == link.spaceID, chosen?.id == link.target.id,
              chosen?.modelIndex == link.key, chosen?.item.id == link.target.item.id else {return}
        guard link.originalIDs == space?.captureIDs(for:link.key) else {return}
        if unlink {
            guard link.current != nil else {return}
            updateModelLink(link.key,ids:[])
        } else if link.changed && !link.picked.isEmpty {
            updateModelLink(link.key,ids:link.picked)
        }
    }

    func linkOriginal(_ key: Int, to candidate: Furnishing) {
        updateModelLink(key,ids:[candidate.id])
    }

    // Write once, including copies of this mesh in other layouts. Never change
    // unrelated models that happen to share a photo, or the capture record itself.
    private func updateModelLink(_ key:Int,ids:[UUID]) {
        guard canPersist, !busy, beforeMove == nil, var part = originals[key],
              let n = index.spaces.firstIndex(where:{$0.id == index.selected}) else {return}
        var next = index
        var space = next.spaces[n]
        let previous = space.captureIDs(for:key)
        guard ids != previous else {return}
        let captures = ids.compactMap {id in space.candidates.first{$0.id == id}}
        guard captures.count == ids.count else {return}
        let original = part.placement.item
        let baseline = space.beforeCaptureLink?[key] ?? ModelIdentity(original)
        var saved = space.beforeCaptureLink ?? [:]
        var identity = baseline
        if let capture = captures.first {
            saved[key] = baseline
            identity = ModelIdentity.linking(capture,to:original,baseline:baseline)
        } else {
            guard !previous.isEmpty else {return}
            // Files created before reversible linking have no saved identity.
            if space.candidates.contains(where:{$0.id == identity.id}) {identity.id = UUID()}
            saved.removeValue(forKey:key)
        }
        if let ordinal = space.mergedCovers?[key],
           ids.count < 2 || !ids.contains(where:{reviewPhotos[$0]?.contains(where:{$0.ordinal == ordinal}) == true}) {
            space.mergedCovers?[key] = nil
            if space.mergedCovers?.isEmpty == true {space.mergedCovers = nil}
        }
        var groups = space.additionalCaptures ?? [:]
        groups[key] = ids.count > 1 ? Array(ids.dropFirst()) : nil
        space.additionalCaptures = groups.isEmpty ? nil : groups
        identity.apply(to:&part.placement.item)
        space.beforeCaptureLink = saved.isEmpty ? nil : saved
        if space.modelFurniture == nil {space.modelFurniture = [:]}
        space.modelFurniture?[key] = part.placement.item
        for d in space.designs.indices {
            for p in space.designs[d].items.indices where space.designs[d].items[p].modelIndex == key {
                identity.apply(to:&space.designs[d].items[p].item)
            }
        }
        next.spaces[n] = space
        do {try disk.persist(next)}
        catch {self.error = L10n.text("자동 저장 실패 · ") + error.localizedDescription; return}
        // Respect a deliberate split instead of immediately suggesting it again.
        if previous.count > 1 {
            for pair in capturePairs where pair.ids.allSatisfy(previous.contains) && !pair.ids.allSatisfy(ids.contains) {
                dismissedPairs.insert(pair.ids)
            }
        }
        index = next
        originals[key] = part
        captureLink = nil
        reconcileSelection()
        reconcileHistory(for:part.placement.item,meshIndex:key,onlyMesh:true)
        rebuild()
    }
}
