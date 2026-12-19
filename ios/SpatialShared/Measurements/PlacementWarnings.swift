import Foundation
import simd

private let epsilon: Float = 0.0005

/// Right-handed yaw about Y. Two footprints that just touch do not overlap.
struct Footprint {
    typealias Point = SIMD2<Float>
    let center, u, v: Point
    let w, d: Float

    init(_ center: Point, _ width: Float, _ depth: Float, _ angle: Float = 0) {
        let yaw = angle * .pi / 180
        self.center = center
        u = Point(cos(yaw), -sin(yaw))
        v = Point(-u.y, u.x)
        w = width / 2
        d = depth / 2
    }

    func radius(_ axis: Point) -> Float {
        w * abs(dot(u, axis)) + d * abs(dot(v, axis))
    }

    func overlaps(_ other: Footprint) -> Bool {
        let delta = center - other.center
        return [u, v, other.u, other.v].allSatisfy {
            abs(dot(delta, $0)) + epsilon < radius($0) + other.radius($0)
        }
    }

    func fits(_ outer: Footprint) -> Bool {
        abs(dot(center - outer.center, outer.u)) + radius(outer.u) <= outer.w + epsilon &&
        abs(dot(center - outer.center, outer.v)) + radius(outer.v) <= outer.d + epsilon
    }

    private func contains(_ p: Point, in polygon: [Point]) -> Bool {
        guard var a = polygon.last else { return false }
        var inside = false
        for b in polygon {
            let edge = b - a
            let t = min(1, max(0, dot(p - a, edge) / max(1e-12, length_squared(edge))))
            if distance_squared(a + t * edge, p) < epsilon * epsilon { return true }
            if (a.y > p.y) != (b.y > p.y), p.x < a.x + (p.y - a.y) * edge.x / edge.y { inside.toggle() }
            a = b
        }
        return inside
    }

    /// Clip a floor edge against the interior of the furniture. A recess can
    /// pass through the footprint even when all four corners are on the floor.
    private func crossing(_ a: Point, _ b: Point) -> Point? {
        var start: Float = 0, end: Float = 1
        for (axis, size) in [(u, w), (v, d)] {
            let offset = dot(a - center, axis), speed = dot(b - a, axis)
            if abs(speed) < 1e-8 {
                if abs(offset) >= size - epsilon { return nil }
                continue
            }
            let t1 = (epsilon - size - offset) / speed, t2 = (size - epsilon - offset) / speed
            start = max(start, min(t1, t2))
            end = min(end, max(t1, t2))
            if start >= end { return nil }
        }
        return a + (b - a) * ((start + end) / 2)
    }

    func onFloor(_ polygons: [[Point]]) -> Bool {
        if polygons.isEmpty { return true }
        let x = u * w, z = v * d
        for p in [center, center+x+z, center+x-z, center-x+z, center-x-z] {
            if !polygons.contains(where: { contains(p, in: $0) }) { return false }
        }
        for (index, polygon) in polygons.enumerated() {
            guard var a = polygon.last else { continue }
            for b in polygon {
                if let p = crossing(a,b),
                   !polygons.indices.contains(where: { $0 != index && contains(p, in: polygons[$0]) }) { return false }
                a = b
            }
        }
        return true
    }
}

struct PlacementLayout {
    typealias Point = SIMD2<Float>
    let floor: Footprint
    let ceiling: Float
    var polygons = [[Point]]()
    var voids = [Footprint]()
    var solids = [(area: Footprint, bottom: Float)]()
    var lower = [(area: Footprint, height: Float)]()

    init(_ room: MeasuredRoom) {
        floor = Footprint(room.center, room.width/100, room.depth/100)
        ceiling = room.height/100
        polygons = room.floors
        solids = room.walls.map { wall in
            (Footprint(Point(wall.x, wall.z), wall.width/100, 0.1, wall.angle), wall.bottom/100)
        }
    }

}

extension Measurements {
    static func warnings(_ placements: [PlacedItem], room: MeasuredRoom?, sampleLayout: Bool = false, only id: UUID? = nil) -> [UUID: String] {
        #if HOT_LOCAL_REFERENCE && !HOT_STORE
        let layout = sampleLayout ? PlacementLayout.referencePlan : room.map(PlacementLayout.init)
        #else
        let layout = room.map(PlacementLayout.init)
        #endif
        let footprints = placements.map { Footprint(SIMD2($0.x,$0.z), $0.item.width/100, $0.item.depth/100, $0.angle) }
        var warnings = [UUID: String]()
        for (index, placed) in placements.enumerated() where id == nil || placed.id == id {
            let area = footprints[index], height = placed.item.height/100
            let base = placed.elevation ?? 0
            let top = base + height
            var messages = [String]()
            if let layout {
                if !area.fits(layout.floor) || layout.voids.contains(where: area.overlaps) || !area.onFloor(layout.polygons) {
                    messages.append(L10n.text("공간 경계를 벗어났어요"))
                }
                if layout.solids.contains(where: { top > $0.bottom + epsilon && area.overlaps($0.area) }) {
                    messages.append(L10n.text("벽이나 구조물과 겹쳐요"))
                }
                if top > layout.ceiling + epsilon || layout.lower.contains(where: {
                    top > $0.height + epsilon && area.overlaps($0.area)
                }) { messages.append(L10n.text("천장 높이를 넘어요")) }
            }
            if placements.indices.contains(where: {
                let other = placements[$0], bottom = other.elevation ?? 0
                return index != $0 && (other.item.type == "rug") == (placed.item.type == "rug")
                    && top > bottom + epsilon && base < bottom + other.item.height/100 - epsilon
                    && area.overlaps(footprints[$0])
            }) { messages.append(L10n.text("다른 가구와 겹쳐요")) }
            if !messages.isEmpty { warnings[placed.id] = messages.joined(separator: " · ") }
        }
        return warnings
    }
}
