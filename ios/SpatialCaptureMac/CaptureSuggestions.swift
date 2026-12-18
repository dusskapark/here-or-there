import Foundation

struct CapturePair: Equatable, Sendable {
    let first, second: UUID
    let distanceCM: Float?
    let differenceCM: Float
    let score: Float
    var ids: [UUID] {[first,second]}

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
                        if let pair = match(x,y,location:compare(x.id,y.id)) {matches.append(pair)}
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
        return result.sorted {$0.score < $1.score}
    }
}

struct CaptureSuggestion: Equatable, Identifiable {
    let modelKeys: [Int]
    let pair: CapturePair
    let anchor, addition: Furnishing
    var id: [UUID] {pair.ids}

    static func available(_ pairs:[CapturePair], in space:Space, models:[Int:Furnishing]) -> [CaptureSuggestion] {
        guard !pairs.isEmpty else {return []}
        let records = Dictionary(uniqueKeysWithValues:space.candidates.map {($0.id,$0)})
        var linked = [UUID:[Int]]()
        for key in models.keys {
            guard let id = models[key]?.id, records[id] != nil else {continue}
            linked[id,default:[]].append(key)
            for extra in space.additionalCaptures?[key] ?? [] {linked[extra,default:[]].append(key)}
        }
        var suggestions = [CaptureSuggestion]()
        for pair in pairs {
            guard let first = records[pair.first], let second = records[pair.second],
                  first.owner == nil || second.owner == nil || first.owner == second.owner,
                  first.mobility == nil || second.mobility == nil || first.isFixed == second.isFixed else {continue}
            let keys = (linked[first.id] ?? []) + (linked[second.id] ?? [])
            if keys.count == 1, let key = keys.first {
                let (anchor,extra) = linked[first.id] == nil ? (second,first) : (first,second)
                let group = space.captureIDs(for:key)
                guard let primary = group.first, linked[primary]?.count == 1,
                      let model = models[key],
                      model.owner == nil || extra.owner == nil || model.owner == extra.owner,
                      model.mobility == nil || extra.mobility == nil || model.isFixed == extra.isFixed,
                      !group.contains(where:{records[$0]?.displayGroup == extra.displayGroup}),
                      !suggestions.contains(where:{$0.modelKeys.contains(key) && $0.addition.id == extra.id}) else {continue}
                suggestions.append(Self(modelKeys:[key],pair:pair,anchor:anchor,addition:extra))
            } else if keys.isEmpty, pair.distanceCM != nil {
                // A scan-to-scan match does not establish the identity of an
                // imported mesh. Leave a choice when similar models compete.
                let options = models.compactMap {key,model -> (Int,Float)? in
                    guard model.type == first.type, records[model.id] == nil else {return nil}
                    let error = max(CapturePair.sizeGap(model,first).relative,CapturePair.sizeGap(model,second).relative)
                    return error <= 0.14 ? (key,error) : nil
                }.sorted {$0.1 == $1.1 ? $0.0 < $1.0 : $0.1 < $1.1}
                guard let (_,gap) = options.first else {continue}
                let choices = options.prefix(while:{$0.1 <= gap+0.025}).map(\.0)
                let reverse = first.owner == nil && second.owner != nil
                suggestions.append(Self(modelKeys:choices,pair:pair,anchor:reverse ? second : first,
                                        addition:reverse ? first : second))
            }
        }
        return suggestions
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
