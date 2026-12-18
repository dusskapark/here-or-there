import Foundation
import simd

/// Locations stay in memory. Two RoomPlan walks do not share an origin or yaw.
struct CaptureLocations: Sendable {
    typealias Point = SIMD2<Float>
    struct Section {
        let story: Int?
        let segment: String?
        let positions: [UUID:SIMD3<Float>]
        let outline: Outline?
    }
    private struct Plan: Decodable {let segment: String?}
    private struct Manifest: Decodable {let roomPlans: [Plan]}
    private struct Floor: Decodable {let story: Int?}
    private struct Frames: Decodable {let frames: [[[Float]]]}

    let sections: [Section]
    private let registered: [UUID:SIMD3<Float>]

    init(url: URL, items: [Furnishing]) throws {
        let source = try Measurements.captureContents(url)
        let plans = try JSONDecoder().decode(Manifest.self,from:source.manifest).roomPlans
        let rooms = try source.plans.enumerated().map {i,data in
            try Measurements.parse(data,name:"",index:i+1)
        }
        let ids = try PhotoReview.remap(rooms,to:items)
        let measured = rooms.indices.filter {CaptureEngine.hasStructure(rooms[$0])}
        var frames = [Int:[[Float]]]()
        if let data = try? ModelStore().cachedAlignment(for:url,sections:measured.count),
           let map = try? JSONDecoder().decode(Frames.self,from:data), map.frames.count == measured.count,
           map.frames.allSatisfy({$0.count == 4 && $0.allSatisfy {$0.count == 4 && $0.allSatisfy(\.isFinite)}}) {
            frames = Dictionary(uniqueKeysWithValues:zip(measured,map.frames))
        }
        var world = [UUID:SIMD3<Float>]()
        var walks = [Section]()
        for (i,room) in rooms.enumerated() where room.items.contains(where:{ids[$0.id] != nil}) {
            try Task.checkCancellation()
            let data = source.plans[i]
            let geometry = try Measurements.photoGeometry(data,index:i+1,room:room)
            var points = [UUID:SIMD3<Float>]()
            for (item,pose) in zip(room.items,geometry.poses) {
                guard let id = ids[item.id] else {continue}
                points[id] = SIMD3(pose.center.x,pose.bottom-geometry.floor,pose.center.y)
                if let matrix = frames[i] {
                    let p = SIMD4(pose.center.x,pose.bottom,pose.center.y,1)
                    world[id] = SIMD3(matrix.prefix(3).map {simd_dot(SIMD4<Float>($0),p)})
                }
            }
            let walls = geometry.walls.map {($0.center,$0.axis * ($0.width/2))}
            walks.append(Section(story:(try? JSONDecoder().decode(Floor.self,from:data))?.story,
                                 segment:plans[i].segment,positions:points,outline:Outline(walls:walls)))
        }
        sections = walks
        registered = world
    }

    /// A comparable distance, no trustworthy registration, or a known mismatch.
    enum Comparison {case distance(Float), unknown, separate}

    func compare(_ a: Section, _ b: Section) -> (UUID, UUID) -> Comparison {
        if (a.story != nil && b.story != nil && a.story != b.story) ||
            (a.segment?.isEmpty == false && a.segment == b.segment) {return {_,_ in .separate}}
        if !registered.isEmpty {
            return {l,r in
                guard let p = registered[l], let q = registered[r] else {return .unknown}
                return .distance(simd_distance(p,q)*100)
            }
        }
        guard sections.count <= 12, let left = a.outline, let right = b.outline,
              let fit = left.align(right) else {return {_,_ in .unknown}}
        return {l,r in
            guard let p = a.positions[l], let q = b.positions[r] else {return .unknown}
            let projected = fit.apply(Point(q.x,q.z))
            return .distance(simd_distance(p,SIMD3(projected.x,q.y,projected.y))*100)
        }
    }

    /// For imported models without a cached reconstruction, estimate a rigid
    /// horizontal transform from walls alone. Never fit to the furniture being tested.
    struct Outline {
        let corners: [Point]
        let heading: Float
        init?(walls: [(center:Point,halfAxis:Point)]) {
            guard (6...96).contains(walls.count) else {return nil}
            var points = [Point](), bearing = Point.zero
            var length: Float = 0
            for (center,half) in walls {
                let radius = simd_length(half)
                guard radius > 0 else {continue}
                // Wall direction modulo a right angle, weighted by length.
                let angle = atan2(half.y,half.x)*4
                bearing += Point(cos(angle),sin(angle))*radius
                length += radius
                for end in [center-half,center+half] where !points.contains(where:{simd_distance($0,end)<0.035}) {
                    points.append(end)
                }
            }
            guard (7...64).contains(points.count), simd_length(bearing) > 0.65*length else {return nil}
            corners = points
            heading = atan2(bearing.y,bearing.x)/4
        }

        struct Fit {
            let rotation: simd_float2x2
            let offset: Point
            let score: Float
            func apply(_ p: Point) -> Point {rotation*p + offset}
        }

        func align(_ other: Outline) -> Fit? {
            var fits = [Fit]()
            for quarter in 0..<4 {
                if Task.isCancelled {return nil}
                let angle = heading-other.heading+Float(quarter)*(.pi/2)
                let rotation = simd_float2x2(columns:(Point(cos(angle),sin(angle)),Point(-sin(angle),cos(angle))))
                let rotated = other.corners.map {rotation*$0}
                // Cluster votes for the translation in two staggered 40 cm grids.
                let votes = corners.flatMap {a in rotated.map {a-$0}}
                var tested = [Point]()
                for shift: Float in [0,0.2] {
                    let bins = Dictionary(grouping:votes) {point in
                        SIMD2<Int32>(Int32(floor((point.x+shift)/0.4)),Int32(floor((point.y+shift)/0.4)))
                    }
                    for values in bins.values where values.count >= 4 {
                        let t = values.reduce(.zero,+)/Float(values.count)
                        if tested.contains(where:{simd_distance($0,t)<0.04}) {continue}
                        tested.append(t)
                        let cluster = votes.filter {simd_distance($0,t)<0.20}
                        guard cluster.count >= 6 else {continue}
                        let offset = cluster.reduce(.zero,+)/Float(cluster.count)
                        // Count each physical corner once, even near short wall returns.
                        var used = Set<Int>(), score: Float = 0
                        var support = [Point]()
                        for p in corners {
                            var best: Int?, gap: Float = 0.20
                            for (i,q) in rotated.enumerated() {
                                let distance = simd_distance(p,q+offset)
                                if distance < gap && !used.contains(i) {best = i;gap = distance}
                            }
                            if let best {
                                used.insert(best)
                                support.append(p)
                                score += 1 - 0.5 * pow(gap/0.20,2)
                            }
                        }
                        guard score >= 6, let first = support.first,
                              let far = support.first(where:{simd_distance(first,$0)>2}) else {continue}
                        let axis = simd_normalize(far-first)
                        let normal = Point(-axis.y,axis.x)
                        guard support.contains(where:{abs(simd_dot(normal,$0-first)) > 0.8}) else {continue}
                        fits.append(Fit(rotation:rotation,offset:offset,score:score))
                    }
                }
            }
            guard let best = fits.max(by:{$0.score < $1.score}) else {return nil}
            // Reject repeated/symmetric footprints rather than guessing the room.
            let ambiguous = fits.contains {
                $0.score >= best.score*0.85 &&
                (simd_distance($0.offset,best.offset)>0.45 ||
                 simd_distance($0.rotation.columns.0,best.rotation.columns.0)>0.1)
            }
            return ambiguous ? nil : best
        }
    }
}
