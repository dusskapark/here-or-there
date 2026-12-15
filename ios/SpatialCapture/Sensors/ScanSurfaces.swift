import ARKit
import RoomPlan

struct ScanSurface: Equatable {
    enum Kind { case wall, door, window, opening }
    let kind: Kind
    let points: [CGPoint]
    let state: SurfaceCoverage
    var masks: [[CGPoint]] = []
}

struct ScanMapLine: Equatable {
    let start, end: CGPoint
    let kind: ScanSurface.Kind
}

private typealias Point3 = SIMD3<Float>
private let up = Point3(0, 1, 0)

private func xyz(_ p: SIMD4<Float>) -> Point3 { Point3(p.x, p.y, p.z) }

/// Half-space clipping is shared by section boundaries and the near camera plane.
private func clipped(_ vertices: [Point3], distance: (Point3) -> Float) -> [Point3] {
    guard var a = vertices.last else { return [] }
    var result = [Point3](), da = distance(a)
    for b in vertices {
        let db = distance(b)
        if (da < 0) != (db < 0) { result.append(a + (b - a) * (da / (da - db))) }
        if db >= 0 { result.append(b) }
        a = b
        da = db
    }
    return result
}

/// A vertical convex boundary in gravity-aligned session coordinates.
struct ScanFace {
    let id: UUID
    let kind: ScanSurface.Kind
    let center, axis, normal: SIMD3<Float>
    let width, height: Float
    let vertices: [SIMD3<Float>]

    init?(id: UUID, kind: ScanSurface.Kind, vertices: [SIMD3<Float>], direction: SIMD3<Float>) {
        let axis = simd_normalize(Point3(direction.x, 0, direction.z))
        guard (3...128).contains(vertices.count), axis.x.isFinite,
              vertices.allSatisfy({ simd_length_squared($0) < 1_000_000 }) else { return nil }
        let xs = vertices.map { simd_dot($0, axis) }, ys = vertices.map(\.y)
        guard let x0 = xs.min(), let x1 = xs.max(), let y0 = ys.min(), let y1 = ys.max(),
              ((kind == .wall ? Float(0.55) : 0.28)...30).contains(x1 - x0),
              ((kind == .wall ? Float(0.6) : 0.28)...10).contains(y1 - y0) else { return nil }
        let normal = simd_cross(axis, up)
        let center = axis * ((x0 + x1) / 2) + up * ((y0 + y1) / 2) + normal * simd_dot(vertices[0], normal)
        guard vertices.allSatisfy({ abs(simd_dot($0 - center, normal)) < 0.08 }) else { return nil }
        self.id = id
        self.kind = kind
        self.vertices = vertices
        self.axis = axis
        self.normal = normal
        self.center = center
        width = x1 - x0
        height = y1 - y0
    }

    static func detect(room: CapturedRoom?, anchors: [ARAnchor]) -> [ScanFace] {
        var result = [ScanFace]()
        if let room {
            func append(_ surfaces: [CapturedRoom.Surface], _ kind: ScanSurface.Kind) {
                for surface in surfaces where surface.confidence != .low && surface.curve == nil {
                    let transform = surface.transform, half = surface.dimensions / 2
                    let corners = [Point3(-half.x, half.y, 0), Point3(half.x, half.y, 0),
                                   Point3(half.x, -half.y, 0), Point3(-half.x, -half.y, 0)]
                    let vertices = corners.map { xyz(transform * SIMD4($0, 1)) }
                    if let face = ScanFace(id: surface.identifier, kind: kind, vertices: vertices,
                                           direction: xyz(transform.columns.0)) { result.append(face) }
                }
            }
            append(room.walls, .wall)
            append(room.doors, .door)
            append(room.windows, .window)
            append(room.openings, .opening)
            if result.contains(where: { $0.kind == .wall }) { return result }
        }
        for case let anchor as ARPlaneAnchor in anchors where anchor.alignment == .vertical {
            let kind: ScanSurface.Kind
            switch anchor.classification {
            case .door: kind = .door
            case .window: kind = .window
            case .wall, .none: kind = .wall
            default: continue
            }
            let vertices = anchor.geometry.boundaryVertices.map { xyz(anchor.transform * SIMD4($0, 1)) }
            let axis = simd_cross(up, xyz(anchor.transform.columns.1))
            if let face = ScanFace(id: anchor.identifier, kind: kind, vertices: vertices, direction: axis) {
                result.append(face)
            }
        }
        return result
    }

    var mapLine: ScanMapLine {
        let d = axis * (width / 2)
        func xz(_ p: Point3) -> CGPoint { CGPoint(x: CGFloat(p.x), y: CGFloat(p.z)) }
        return ScanMapLine(start: xz(center - d), end: xz(center + d), kind: kind)
    }

    func contains(_ p: SIMD3<Float>) -> Bool {
        let delta = p - center
        guard abs(delta.y) <= height / 2, abs(simd_dot(delta, axis)) <= width / 2 else { return false }
        var previous = vertices[vertices.count - 1], sign: Float = 0
        for b in vertices {
            let cross = simd_dot(simd_cross(b - previous, p - previous), normal)
            if sign * cross < 0 { return false }
            if cross != 0 { sign = cross }
            previous = b
        }
        return true
    }

    func blocks(_ p: SIMD3<Float>, from eye: SIMD3<Float>) -> Bool {
        let start = simd_dot(eye - center, normal), end = simd_dot(p - center, normal)
        guard start * end < 0, abs(end) > 0.12, abs(start) > 0.12 else { return false }
        return contains(eye + (p - eye) * (start / (start - end)))
    }
}

struct SurfaceProjection {
    let camera: CoverageCamera
    let display: CGAffineTransform
    let zoom: CGFloat
    let inverse: simd_float4x4

    init(camera: CoverageCamera, display: CGAffineTransform, zoom: CGFloat) {
        self.camera = camera
        self.display = display
        self.zoom = max(1, zoom)
        inverse = camera.pose.inverse
    }

    func local(_ point: SIMD3<Float>) -> SIMD3<Float> { xyz(inverse * SIMD4(point, 1)) }

    func image(_ local: SIMD3<Float>) -> CGPoint {
        let p = SIMD2(local.x, -local.y) / -local.z * camera.focal + camera.principal
        return CGPoint(x: CGFloat(p.x), y: CGFloat(p.y))
    }

    func screen(_ uv: CGPoint) -> CGPoint {
        let p = uv.applying(display)
        return CGPoint(x: 0.5 + (p.x - 0.5) * zoom, y: 0.5 + (p.y - 0.5) * zoom)
    }

    func outline(_ polygon: [SIMD3<Float>]) -> [CGPoint] {
        // Never clamp to the viewport. The closing edge at 2 cm is outside the
        // field of view because planes touching the camera are rejected below.
        let localPolygon = clipped(polygon.map(local)) { -$0.z - 0.02 }
        let points = localPolygon.map { screen(image($0)) }
        guard points.count >= 3, points.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else { return [] }
        let bounds = points.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
        let visible = bounds.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        return visible.width > 0.04 && visible.height > 0.04 ? points : []
    }
}

/// RoomPlan boxes are approximate. Hide the projected line behind a known
/// obstacle without highlighting the furniture or inferring its exact shape.
struct ScanObstacle {
    let center: SIMD3<Float>
    let corners: [SIMD3<Float>]

    init(transform: simd_float4x4, dimensions: SIMD3<Float>) {
        center = xyz(transform.columns.3)
        corners = (0..<8).map { bits in
            let corner = Point3(bits & 1 == 0 ? -0.5 : 0.5, bits & 2 == 0 ? -0.5 : 0.5,
                                bits & 4 == 0 ? -0.5 : 0.5)
            return xyz(transform * SIMD4(corner * dimensions, 1))
        }
    }

    static func detect(_ room: CapturedRoom?) -> [ScanObstacle] {
        guard let room else { return [] }
        return room.objects.filter { $0.confidence != .low }.map {
            ScanObstacle(transform: $0.transform, dimensions: $0.dimensions)
        }
    }

    func silhouette(_ projection: SurfaceProjection) -> [CGPoint] {
        var points = [CGPoint]()
        for corner in corners {
            let local = projection.local(corner)
            // Boxes intersecting the camera can cover the entire display.
            guard local.z < -0.08 else { return [] }
            let p = projection.screen(projection.image(local))
            guard p.x.isFinite, p.y.isFinite else { return [] }
            points.append(p)
        }
        points.sort { $0.x == $1.x ? $0.y < $1.y : $0.x < $1.x }
        guard points[0].x < 1, points[7].x > 0,
              points.contains(where: { $0.y < 1 }), points.contains(where: { $0.y > 0 }) else { return [] }
        func chain(_ points: [CGPoint]) -> [CGPoint] {
            var result = [CGPoint]()
            for p in points {
                while result.count >= 2 {
                    let a = result[result.count - 2], b = result[result.count - 1]
                    if (b.x - a.x) * (p.y - a.y) > (b.y - a.y) * (p.x - a.x) { break }
                    result.removeLast()
                }
                result.append(p)
            }
            return result
        }
        return Array(chain(points).dropLast() + chain(points.reversed()).dropLast())
    }
}

struct ScanSurfaceTracker {
    private struct Key: Hashable {
        let id: UUID
        let section, count: Int
        let front: Bool
    }
    private struct Record {
        let center: SIMD3<Float>
        let state: SurfaceCoverage
        var misses = 0
    }
    private var previous = [Key: Record]()
    private struct Outline {
        let kind: ScanSurface.Kind
        let hull: [Point3]
        let normal: Point3
        let state: SurfaceCoverage
    }
    private var outlines = [Outline]()
    private var obstacles = [ScanObstacle]()

    /// Between evidence updates, move the previous outlines with the latest
    /// camera pose. Discard any outline that the camera has crossed.
    func reproject(_ projection: SurfaceProjection) -> [ScanSurface] {
        guard !outlines.isEmpty else { return [] }
        let masks = obstacles.compactMap { item -> (Point3, [CGPoint])? in
            let shape = item.silhouette(projection)
            return shape.count < 3 ? nil : (item.center, shape)
        }
        return outlines.compactMap { outline in
            guard let p = outline.hull.first,
                  simd_dot(projection.camera.origin - p, outline.normal) > 0.15 else { return nil }
            let points = projection.outline(outline.hull)
            guard !points.isEmpty else { return nil }
            let front = masks.compactMap { center, shape in
                simd_dot(center - p, outline.normal) > 0.08 ? shape : nil
            }
            return ScanSurface(kind: outline.kind, points: points, state: outline.state, masks: front)
        }
    }


    mutating func render(_ faces: [ScanFace], projection: SurfaceProjection, evidence: CoverageEvidence,
                         obstacles: [ScanObstacle] = [], depth: (CGPoint) -> Float?) -> [ScanSurface] {
        outlines.removeAll(keepingCapacity: true)
        let eye = projection.camera.origin
        self.obstacles = Array(obstacles.filter { simd_distance_squared(eye, $0.center) < 36 }.prefix(24))
        var next = [Key: Record]()
        let nearby = faces.filter { simd_distance(eye, $0.center) < 6 + $0.width / 2 }
            .sorted { simd_distance_squared(eye, $0.center) < simd_distance_squared(eye, $1.center) }
        let walls = nearby.filter { $0.kind == .wall }
        let openings = nearby.filter { $0.kind != .wall }
        for face in nearby.prefix(32) {
            let distance = simd_dot(eye - face.center, face.normal)
            guard (0.18...5).contains(abs(distance)) else { continue }
            let normal = distance > 0 ? face.normal : -face.normal
            let count = face.kind == .wall ? Int(ceil(face.width / 2)) : 1
            let width = face.width / Float(count)
            // Keep the radius below one sampling interval even on a narrow window.
            let radius = min(0.14, min(width, face.height) * 0.19)
            let holes = face.kind == .wall ? openings.filter {
                abs(simd_dot($0.center - face.center, normal)) < 0.13 && abs(simd_dot($0.normal, normal)) > 0.98
            } : []
            var spans = [(first: Int, last: Int, state: SurfaceCoverage)]()
            func section(_ first: Int, _ last: Int) -> [Point3] {
                guard count > 1 else { return face.vertices }
                let low = Float(first) * width - face.width / 2
                let high = Float(last + 1) * width - face.width / 2
                let part = clipped(face.vertices) { simd_dot($0 - face.center, face.axis) - low }
                return clipped(part) { high - simd_dot($0 - face.center, face.axis) }
            }
            for i in 0..<count {
                let center = face.center + face.axis * ((Float(i) + 0.5) * width - face.width / 2)
                guard !projection.outline(section(i, i)).isEmpty else { continue }
                var total = 0, visible = 0, clear = 0, saved = 0, multiple = 0
                // Coverage is evaluated across the entire section, not just today's crop.
                for row in 0..<5 {
                    for col in 0..<5 {
                        let p = center + face.axis * (Float(col - 2) * width / 5)
                            + up * (Float(row - 2) * face.height / 5)
                        guard face.contains(p), !holes.contains(where: { $0.contains(p) }) else { continue }
                        total += 1
                        let local = projection.local(p)
                        if (0.1...5).contains(-local.z) {
                            let uv = projection.image(local)
                            let view = projection.screen(uv)
                            if (0...1).contains(view.x), (0...1).contains(view.y) {
                                visible += 1
                                if let z = depth(uv) {
                                    if z + 0.18 >= -local.z { clear += 1 }
                                } else if !walls.contains(where: { $0.blocks(p, from: eye) }) {
                                    clear += 1
                                }
                            }
                        }
                        let state = evidence.state(on: p, facing: normal, radius: radius)
                        if state == .multiple { multiple += 1 }
                        if state == .single || state == .multiple { saved += 1 }
                    }
                }
                guard total >= 6, clear > 0, clear * 2 >= visible else { continue }
                let state: SurfaceCoverage = face.kind == .opening ? .unknown
                    : multiple * 4 >= total * 3 ? .multiple : saved >= 2 ? .single : .unseen
                let key = Key(id: face.id, section: i, count: count, front: distance > 0)
                var record = Record(center: center, state: state)
                if var old = previous[key], old.misses < 3, simd_distance(old.center, center) < 0.09,
                   (old.state == .multiple && state == .single && multiple * 2 >= total ||
                    old.state == .single && state == .unseen) {
                    old.misses += 1
                    record = old
                }
                next[key] = record
                // Adjacent panels with the same visual meaning share one outline.
                if let last = spans.last, last.last + 1 == i,
                   (last.state == .multiple) == (record.state == .multiple) {
                    spans[spans.count - 1].last = i
                    if record.state == .single { spans[spans.count - 1].state = .single }
                } else {
                    spans.append((i, i, record.state))
                }
            }
            for span in spans {
                outlines.append(Outline(kind: face.kind, hull: section(span.first, span.last),
                                        normal: normal, state: span.state))
                if outlines.count >= 12 { break }
            }
            if outlines.count >= 12 { break }
        }
        previous = next
        return reproject(projection)
    }
}
