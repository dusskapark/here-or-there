import Foundation
import simd

extension SceneGeometry {
    static func room(_ room: MeasuredRoom) -> [SurfaceMesh] {
        func mesh(_ layer: String, glass: Bool = false) -> SurfaceMesh {
            SurfaceMesh(name: (glass ? "window_" : "room_") + layer, layer: layer, vertices: [], indices: [])
        }
        var base = mesh("base")
        let floor = SurfaceColor(srgb: 0xd6bc9c)
        let x = room.center.x, z = room.center.y, width = room.width/100, depth = room.depth/100
        for polygon in room.floors.prefix(32) { base.floor(polygon, color: floor) }
        if base.indices.isEmpty, width > 0, depth > 0 {
            base.box(SIMD3(x,-0.025,z), SIMD3(width,0.05,depth), floor)
        }

        var walls = room.walls
        // For a manual rectangle the user measures the clear inside dimensions.
        // Measured panels already account for windows and gaps at doors.
        if walls.isEmpty && room.floors.isEmpty && width > 0 && depth > 0 {
            for sign: Float in [-1,1] {
                walls.append(MeasuredWall(x: x, z: z+sign*(depth/2+0.05),
                                          width: room.width+20, height: room.height, angle: 0))
                walls.append(MeasuredWall(x: x+sign*(width/2+0.05), z: z,
                                          width: room.depth, height: room.height, angle: 90))
            }
        }
        var result = [base]
        for layer in ["low","upper"] {
            var solid = mesh(layer), glass = mesh(layer, glass: true)
            for wall in walls.prefix(4096) {
                let start = wall.bottom/100, end = start + wall.height/100
                let bottom = layer == "low" ? start : max(start,0.96)
                let top = layer == "low" ? min(end,0.96) : end
                guard top > bottom, wall.width > 0 else { continue }
                let center = SIMD3(wall.x,(top+bottom)/2,wall.z)
                let size = SIMD3(wall.width/100,top-bottom,wall.isWindow ? 0.015 : 0.1)
                let yaw = wall.angle * (.pi/180)
                if wall.isWindow {
                    glass.box(center, size, SurfaceColor(srgb: 0x90bfd0, alpha: 0.24), yaw: yaw)
                } else {
                    solid.box(center, size, SurfaceColor(srgb: 0xf5f0e8), yaw: yaw)
                }
            }
            result.append(contentsOf: [solid, glass])
        }
        return result.filter { !$0.indices.isEmpty }
    }
}

private extension SurfaceMesh {
    /// Ear clipping leaves recesses in concave RoomPlan footprints visible. Input
    /// winding varies; the top surface always faces +Y (clockwise in XZ).
    mutating func floor(_ polygon: [SIMD2<Float>], color: SurfaceColor) {
        guard (3...1024).contains(polygon.count) else { return }
        func cross(_ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Float { a.x*b.y - a.y*b.x }
        var points = [SIMD2<Float>]()
        for p in polygon where points.last != p { points.append(p) }
        if points.first == points.last { points.removeLast() }
        guard points.count >= 3 else { return }
        let count = points.count
        let area = points.indices.reduce(Float(0)) { $0 + cross(points[$1], points[($1+1)%count]) }
        guard abs(area) > 0.00001 else { return }
        if area < 0 { points.reverse() }
        var ring = Array(points.indices)
        var triangles = [UInt32]()
        let base = UInt32(vertices.count)
        var budget = count*count*3
        while ring.count >= 3 {
            var clipped = false
            for i in ring.indices {
                let a = ring[(i+ring.count-1)%ring.count], b = ring[i], c = ring[(i+1)%ring.count]
                let p = points[a], q = points[b], r = points[c]
                let turn = cross(q-p,r-p)
                if turn < -0.000001 { continue }
                if turn > 0.000001 {
                    budget -= ring.count
                    guard budget >= 0 else { return }
                    let inside = ring.contains { j in
                        guard j != a && j != b && j != c else { return false }
                        let point = points[j]
                        return cross(q-p,point-p) >= 0 && cross(r-q,point-q) >= 0 && cross(p-r,point-r) >= 0
                    }
                    if inside { continue }
                    triangles += [base+UInt32(a),base+UInt32(c),base+UInt32(b)]
                }
                ring.remove(at: i)
                clipped = true
                break
            }
            if !clipped { return }
        }
        for p in points {
            vertices.append(SurfaceVertex(position: SIMD3(p.x,0,p.y), normal: SIMD3(0,1,0), color: color))
        }
        indices += triangles
    }
}
