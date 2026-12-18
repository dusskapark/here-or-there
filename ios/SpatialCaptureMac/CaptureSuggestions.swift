import Foundation

struct CapturePair: Equatable, Sendable {
    let first, second: UUID
    let distanceCM: Float?
    let differenceCM: Float
    let score: Float
    var ids: [UUID] {[first,second]}
    // Keep negative location evidence too. A close to B and B close to C
    // must not override a known mismatch between A and C.
    var conflicts: Set<UUID> = []

    // RoomPlan can report the same footprint with width and depth exchanged.
    static func sizeGap(_ a:Furnishing, _ b:Furnishing) -> (relative:Float, cm:Float) {
        let left = [min(a.width,a.depth),max(a.width,a.depth),a.height]
        let right = [min(b.width,b.depth),max(b.width,b.depth),b.height]
        var relative: Float = 0, cm: Float = 0
        for (l,r) in zip(left,right) {
            relative = max(relative,abs(l-r)/max(l,r,1))
            cm = max(cm,abs(l-r))
        }
        return (relative,cm)
    }

    static func match(_ a:Furnishing, _ b:Furnishing,
                      location: CaptureLocations.Comparison) -> CapturePair? {
        guard a.id != b.id, !a.group.isEmpty, !b.group.isEmpty, a.displayGroup != b.displayGroup,
              a.type == b.type, a.type != "other" else {return nil}
        if a.type == "appliance" {
            let suffix = CharacterSet.whitespaces.union(.decimalDigits)
            guard a.displayTitle.trimmingCharacters(in:suffix) == b.displayTitle.trimmingCharacters(in:suffix)
            else {return nil}
        }
        let gap = sizeGap(a,b)
        let distance: Float?
        switch location {
        case .separate: return nil
        case .distance(let cm):
            // Limit drift more tightly for adjacent chairs than large sofas.
            let tolerance = min(35,max(16,min(a.width,a.depth)*0.35))
            guard cm.isFinite, cm >= 0, cm <= tolerance, gap.relative <= 0.14, gap.cm <= 18 else {return nil}
            distance = cm
        case .unknown:
            guard gap.relative <= 0.045, gap.cm <= 4 else {return nil}
            distance = nil
        }
        return CapturePair(first:a.id,second:b.id,distanceCM:distance,differenceCM:gap.cm,
                           score:(distance.map{$0/35} ?? 2) + gap.relative*3)
    }

    static func find(in items:[Furnishing], source:URL?) -> [CapturePair] {
        guard items.count <= 256 else {return []}
        let locations = source.flatMap {try? CaptureLocations(url:$0,items:items)}
        let groups = Dictionary(grouping:items,by:\.displayGroup)
        let names = groups.keys.sorted()
        var result = [CapturePair]()
        var conflicts = [UUID:Set<UUID>]()
        for (index,name) in names.enumerated() {
            guard let left = groups[name], let a = left.first else {continue}
            for other in names.dropFirst(index+1) {
                if Task.isCancelled {return []}
                guard let right = groups[other], let b = right.first else {continue}
                var compare: (UUID,UUID) -> CaptureLocations.Comparison = {_,_ in .unknown}
                if let locations,
                   let l = locations.sections.first(where:{$0.positions[a.id] != nil}),
                   let r = locations.sections.first(where:{$0.positions[b.id] != nil}) {
                    compare = locations.compare(l,r)
                }
                var matches = [CapturePair]()
                for x in left {
                    for y in right where x.type == y.type {
                        let location = compare(x.id,y.id)
                        if let pair = match(x,y,location:location) {
                            matches.append(pair)
                        } else if case .unknown = location {
                            continue
                        } else {
                            conflicts[x.id,default:[]].insert(y.id)
                            conflicts[y.id,default:[]].insert(x.id)
                        }
                    }
                }
                // A row of identical chairs needs a clear mutual winner for
                // both walks; do not promote an arbitrary one based on list order.
                let byFirst = Dictionary(grouping:matches,by:\.first)
                let bySecond = Dictionary(grouping:matches,by:\.second)
                for pair in matches {
                    let rivals = (byFirst[pair.first] ?? []) + (bySecond[pair.second] ?? [])
                    if !rivals.contains(where:{$0 != pair && $0.score <= pair.score + 0.18}) {result.append(pair)}
                }
            }
        }
        for i in result.indices {
            result[i].conflicts = (conflicts[result[i].first] ?? []).union(conflicts[result[i].second] ?? [])
        }
        return result.sorted {$0.score < $1.score}
    }
}

struct CaptureSuggestion: Equatable, Identifiable {
    let modelKeys: [Int]
    let records: [Furnishing]
    let pairs: [CapturePair]
    var id: [UUID] {records.map(\.id)}

    static func available(_ pairs:[CapturePair], in space:Space, models:[Int:Furnishing]) -> [CaptureSuggestion] {
        guard !pairs.isEmpty else {return []}
        let records = Dictionary(uniqueKeysWithValues:space.candidates.map {($0.id,$0)})
        var linked = [UUID:[Int]]()
        for key in models.keys {
            guard let id = models[key]?.id, records[id] != nil else {continue}
            linked[id,default:[]].append(key)
            for extra in space.additionalCaptures?[key] ?? [] {linked[extra,default:[]].append(key)}
        }
        let available = models.filter {records[$0.value.id] == nil}

        func proposal(_ evidence:[CapturePair]) -> Self? {
            var ids = Set(evidence.flatMap(\.ids))
            let keys = ids.flatMap {linked[$0] ?? []}
            guard Set(keys).count <= 1 else {return nil}
            // Keep a confirmed group intact, including its primary identity.
            let existing = keys.first.map {space.captureIDs(for:$0)} ?? []
            guard existing.allSatisfy({linked[$0]?.count == 1}) else {return nil}
            guard evidence.allSatisfy({$0.conflicts.isDisjoint(with:ids)}) else {return nil}
            ids.subtract(existing)
            guard !ids.isEmpty else {return nil}
            var extra = ids.compactMap {records[$0]}
            guard extra.count == ids.count, let sample = extra.first else {return nil}
            let previous = existing.compactMap {records[$0]}
            let classified = extra + Set(keys).compactMap {models[$0]}
            var groups = Set(previous.map(\.displayGroup))
            guard extra.allSatisfy({groups.insert($0.displayGroup).inserted && $0.type == sample.type}),
                  Set(classified.compactMap(\.owner)).count <= 1,
                  Set(classified.compactMap {$0.mobility == nil ? nil : $0.isFixed}).count <= 1 else {return nil}

            let choices:[Int]
            if let key = keys.first {
                choices = [key]
            } else {
                // Unlinked observations need a measured position and a plausible
                // common model. Never pick one of several similar chairs by order.
                guard evidence.allSatisfy({$0.distanceCM != nil}) else {return nil}
                let options = available.compactMap {key,model -> (Int,Float)? in
                    guard model.type == sample.type else {return nil}
                    let error = extra.reduce(Float.zero) {max($0,CapturePair.sizeGap(model,$1).relative)}
                    return error <= 0.14 ? (key,error) : nil
                }.sorted {$0.1 == $1.1 ? $0.0 < $1.0 : $0.1 < $1.1}
                guard let (_,gap) = options.first else {return nil}
                choices = options.prefix(while:{$0.1 <= gap+0.025}).map(\.0)
            }
            extra.sort {a,b in
                if (a.owner == nil) != (b.owner == nil) {return a.owner != nil}
                return a.displayGroup.localizedStandardCompare(b.displayGroup) == .orderedAscending
            }
            return Self(modelKeys:choices,records:previous + extra,pairs:evidence)
        }

        // Join overlapping observations, never just matching model names. A
        // later bridge can join two previously separate groups. Re-evaluate
        // all constraints on the union before extending a recommendation.
        var groups = [Self]()
        for pair in pairs {
            guard let a = records[pair.first], let b = records[pair.second],
                  a.owner == nil || b.owner == nil || a.owner == b.owner,
                  a.mobility == nil || b.mobility == nil || a.isFixed == b.isFixed else {continue}
            let keys = (linked[a.id] ?? []) + (linked[b.id] ?? [])
            guard keys.count <= 1, !keys.isEmpty || pair.distanceCM != nil else {continue}
            let touching = groups.indices.filter {i in
                let ids = groups[i].id
                return ids.contains(a.id) || ids.contains(b.id)
            }
            if let first = touching.first, let combined = proposal(touching.flatMap {groups[$0].pairs} + [pair]) {
                groups[first] = combined
                for i in touching.dropFirst().reversed() {groups.remove(at:i)}
            } else if let single = proposal([pair]) {
                groups.append(single)
            }
        }
        return groups
    }
}

extension Studio {
    func loadCaptureSuggestions() {
        suggestionTask?.cancel()
        capturePairs = []
        dismissedPairs = []
        guard let space, space.isModel, !originals.isEmpty,
              Set(space.candidates.map(\.group)).count > 1 else {return}
        let revision = photoRevision
        let spaceID = space.id
        let items = space.candidates
        let source = hasCapture ? CapturePhotos.original(photoDirectory) : nil
        let worker = Task.detached(priority:.utility) {CapturePair.find(in:items,source:source)}
        suggestionTask = Task { [weak self] in
            let pairs = await withTaskCancellationHandler {await worker.value} onCancel: {worker.cancel()}
            guard !Task.isCancelled,let self,self.photoRevision == revision,self.space?.id == spaceID else {return}
            self.capturePairs = pairs
            if let link = self.captureLink {
                link.prioritize(self.suggestions.first(where:{$0.modelKeys.contains(link.key)}))
            }
        }
    }

    var suggestions: [CaptureSuggestion] {
        guard let space, !capturePairs.isEmpty else {return []}
        let pairs = capturePairs.filter {!dismissedPairs.contains($0.ids)}
        return CaptureSuggestion.available(pairs,in:space,models:originals.mapValues(\.placement.item))
    }

    func reviewSuggestion(_ suggestion: CaptureSuggestion, model key: Int) {
        guard onCanvas, !busy, beforeMove == nil, suggestions.contains(suggestion),
              suggestion.modelKeys.contains(key), let target = originals[key]?.placement else {return}
        if chosen?.modelIndex != key {
            if let placed = visibleItems.first(where:{$0.modelIndex == key}) {inspectPlacement(placed.id)}
            else {layer = .original; inspectPlacement(target.id)}
        }
        compareCaptures()
        guard let link = captureLink, link.key == key else {return}
        link.prioritize(suggestion)
        link.stageSuggestion()
    }
}
