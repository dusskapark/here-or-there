import ARKit
import Combine
import RoomPlan

/// One world-coordinate session. No capture buffers, ARFrames or JPEGs are retained.
@MainActor
final class ScanCoverage: ObservableObject {
    @Published private(set) var surfaces: [ScanSurface] = []
    @Published private(set) var mapLines: [ScanMapLine] = []
    private var tracker = ScanSurfaceTracker()
    private var evidence = CoverageEvidence()
    private var pending: [(timestamp: TimeInterval, points: [SIMD3<Float>])] = []

    func hide() {
        if !surfaces.isEmpty { surfaces = [] }
        if !mapLines.isEmpty { mapLines = [] }
        tracker = ScanSurfaceTracker()
    }

    #if DEBUG && targetEnvironment(simulator)
    /// Only the simulator's explicit UI-test route calls this fixture.
    func preview(zoom: CGFloat) {
        surfaces = TestRoomScene.surfaces(zoom: zoom)
        mapLines = TestRoomScene.mapLines
    }
    #endif

    /// Photo mode needs the estimated geometry as it was at exposure time, not after the disk write.
    func prepare(_ frame: ARFrame, zoom: CGFloat, room: CapturedRoom?) {
        guard case .normal = frame.camera.trackingState, frame.sceneDepth == nil else { return }
        let camera = CoverageCamera(frame.camera)
        let surface = EstimatedSurface(frame, camera: camera, room: room)
        var points = [SIMD3<Float>]()
        for row in 0..<32 {
            for column in 0..<42 {
                let uv = CoverageCamera.centered(CGPoint(x: (CGFloat(column) + 0.5) / 42,
                                                          y: (CGFloat(row) + 0.5) / 32), zoom: zoom)
                if let point = surface.point(uv) { points.append(point) }
            }
        }
        if pending.count == 6 { pending.removeFirst() }
        pending.append((frame.timestamp, points))
    }

    /// Called only after the corresponding shot has been durably written.
    func commit(_ frame: SensorFrame) {
        let points = pending.first { $0.timestamp == frame.timestamp }?.points
        pending.removeAll { $0.timestamp == frame.timestamp }
        evidence.commit(frame, projected: points)
    }

    func reproject(frame: ARFrame, viewport: CGSize, zoom: CGFloat) {
        guard case .normal = frame.camera.trackingState,
              viewport.width > 0, viewport.height > 360 else { hide(); return }
        let projection = SurfaceProjection(camera: CoverageCamera(frame.camera),
            display: frame.displayTransform(for: .portrait, viewportSize: viewport), zoom: zoom)
        let next = tracker.reproject(projection)
        if surfaces != next { surfaces = next }
    }

    func observe(frame: ARFrame, viewport: CGSize, zoom: CGFloat, room: CapturedRoom? = nil) {
        guard case .normal = frame.camera.trackingState,
              viewport.width > 0, viewport.height > 360 else { hide(); return }
        let faces = ScanFace.detect(room: room, anchors: frame.anchors)
        let lines = faces.map(\.mapLine)
        if lines != mapLines { mapLines = lines }
        let projection = SurfaceProjection(camera: CoverageCamera(frame.camera),
            display: frame.displayTransform(for: .portrait, viewportSize: viewport), zoom: zoom)
        func render(_ depth: (CGPoint) -> Float?) {
            let next = tracker.render(faces, projection: projection, evidence: evidence,
                                      obstacles: ScanObstacle.detect(room), depth: depth)
            if surfaces != next { surfaces = next }
        }
        if let scene = frame.sceneDepth {
            let map = scene.depthMap
            let confidence = scene.confidenceMap
            let width = CVPixelBufferGetWidth(map), height = CVPixelBufferGetHeight(map)
            guard CVPixelBufferGetPixelFormatType(map) == kCVPixelFormatType_DepthFloat32,
                  CVPixelBufferLockBaseAddress(map, .readOnly) == kCVReturnSuccess else { hide(); return }
            defer { CVPixelBufferUnlockBaseAddress(map, .readOnly) }
            if let confidence {
                guard CVPixelBufferGetWidth(confidence) == width, CVPixelBufferGetHeight(confidence) == height,
                      CVPixelBufferGetPixelFormatType(confidence) == kCVPixelFormatType_OneComponent8,
                      CVPixelBufferLockBaseAddress(confidence, .readOnly) == kCVReturnSuccess else { hide(); return }
            }
            defer { if let confidence { CVPixelBufferUnlockBaseAddress(confidence, .readOnly) } }
            guard let pixels = CVPixelBufferGetBaseAddress(map) else { hide(); return }
            let conf = confidence.flatMap(CVPixelBufferGetBaseAddress)
            let pitch = CVPixelBufferGetBytesPerRow(map), confPitch = confidence.map(CVPixelBufferGetBytesPerRow) ?? 0
            render { uv in
                guard (0..<1).contains(uv.x), (0..<1).contains(uv.y) else { return nil }
                let x = Int(uv.x * CGFloat(width)), y = Int(uv.y * CGFloat(height))
                if let conf, conf.load(fromByteOffset: y * confPitch + x, as: UInt8.self) == 0 { return nil }
                let z = pixels.load(fromByteOffset: y * pitch + x * 4, as: Float.self)
                return (0.15...6).contains(z) ? z : nil
            }
        } else {
            render { _ in nil }
        }
    }
}

enum SurfaceCoverage { case unknown, unseen, single, multiple }

/// Sparse world cells stay in the room when the camera turns. A view from the opposite
/// side of a thin wall must not count as a second observation of the same surface.
struct CoverageEvidence {
    private struct Sample {
        let point: SIMD3<Float>
        let origin: SIMD3<Float>
        var secondOrigin: SIMD3<Float>?
        var multiple: Bool { secondOrigin != nil }

        func matches(_ world: SIMD3<Float>, _ observer: SIMD3<Float>) -> Bool {
            simd_distance_squared(world, point) < 0.14 * 0.14 &&
                simd_dot(observer - point, origin - point) > 0
        }
    }
    private var cells: [SIMD3<Int32>: Sample] = [:]

    private func key(_ p: SIMD3<Float>) -> SIMD3<Int32>? {
        guard simd_length_squared(p) < 1_000_000 else { return nil }
        return SIMD3<Int32>((p / 0.14).rounded(.toNearestOrAwayFromZero))
    }

    func state(at point: SIMD3<Float>, from origin: SIMD3<Float>) -> SurfaceCoverage {
        guard let key = key(point), let sample = cells[key], sample.matches(point, origin) else { return .unseen }
        return sample.multiple ? .multiple : .single
    }

    /// Neighbouring cells absorb small refinements to a fitted plane. Reject samples
    /// away from its surface and views recorded from the other side of a partition.
    func state(on point: SIMD3<Float>, facing normal: SIMD3<Float>, radius: Float) -> SurfaceCoverage {
        guard let center = key(point) else { return .unseen }
        var found = false
        for z: Int32 in -1...1 {
            for y: Int32 in -1...1 {
                for x: Int32 in -1...1 {
                    guard let sample = cells[center &+ SIMD3(x, y, z)],
                          simd_distance_squared(sample.point, point) < radius * radius,
                          abs(simd_dot(sample.point - point, normal)) < 0.09,
                          simd_dot(sample.origin - point, normal) > 0.1 else { continue }
                    if let second = sample.secondOrigin, simd_dot(second - point, normal) > 0.1 {
                        return .multiple
                    }
                    found = true
                }
            }
        }
        return found ? .single : .unseen
    }

    private mutating func record(_ point: SIMD3<Float>, from origin: SIMD3<Float>) {
        guard let key = key(point) else { return }
        guard let sample = cells[key] else {
            if cells.count < 100_000 { cells[key] = Sample(point: point, origin: origin) }
            return
        }
        guard !sample.multiple, sample.matches(point, origin),
              simd_distance_squared(origin, sample.origin) >= 0.20 * 0.20,
              simd_dot(simd_normalize(origin - sample.point), simd_normalize(sample.origin - sample.point)) < 0.998
        else { return }
        cells[key]?.secondOrigin = origin
    }

    mutating func commit(_ frame: SensorFrame, projected: [SIMD3<Float>]? = nil) {
        guard frame.tracking == "normal", frame.quality == nil,
              let camera = CoverageCamera(frame) else { return }
        guard let depth = frame.depth else {
            for p in projected ?? [] { record(p, from: camera.origin) }
            return
        }
        guard let width = frame.depthWidth, let height = frame.depthHeight,
              (1...16384).contains(width), (1...16384).contains(height), depth.count == width * height * 4,
              frame.confidence == nil || frame.confidence?.count == width * height else { return }
        // Stored camera calibration and depth already correspond to the selected 1× / 2× crop.
        let step = max(1, width / 64)
        depth.withUnsafeBytes { pixels in
            for y in stride(from: step / 2, to: height, by: step) {
                for x in stride(from: step / 2, to: width, by: step) {
                    let i = y * width + x
                    if frame.confidence?[i] == 0 { continue }
                    let z = pixels.loadUnaligned(fromByteOffset: i * 4, as: Float.self)
                    let uv = CGPoint(x: (CGFloat(x) + 0.5) / CGFloat(width), y: (CGFloat(y) + 0.5) / CGFloat(height))
                    if let p = camera.world(uv, z: z) { record(p, from: camera.origin) }
                }
            }
        }
    }
}

struct CoverageCamera {
    let pose: simd_float4x4
    let focal: SIMD2<Float>
    let principal: SIMD2<Float>
    var origin: SIMD3<Float> { SIMD3(pose.columns.3.x, pose.columns.3.y, pose.columns.3.z) }

    init(_ camera: ARCamera) {
        pose = camera.transform
        let k = camera.intrinsics
        let size = SIMD2(Float(camera.imageResolution.width), Float(camera.imageResolution.height))
        focal = SIMD2(k[0].x, k[1].y) / size
        principal = SIMD2(k[2].x, k[2].y) / size
    }

    init?(_ frame: SensorFrame) {
        guard let t = frame.transform, t.count == 16, let k = frame.intrinsics, k.count == 9,
              frame.width > 0, frame.height > 0, k[0] > 0, k[4] > 0 else { return nil }
        func column(_ i: Int) -> SIMD4<Float> { SIMD4(t[i], t[i + 1], t[i + 2], t[i + 3]) }
        pose = simd_float4x4(column(0), column(4), column(8), column(12))
        let size = SIMD2(Float(frame.width), Float(frame.height))
        focal = SIMD2(k[0], k[4]) / size
        principal = SIMD2(k[6], k[7]) / size
    }

    static func centered(_ point: CGPoint, zoom: CGFloat) -> CGPoint {
        CGPoint(x: 0.5 + (point.x - 0.5) / max(1, zoom), y: 0.5 + (point.y - 0.5) / max(1, zoom))
    }

    func ray(_ uv: CGPoint) -> SIMD3<Float> {
        let p = (SIMD2(Float(uv.x), Float(uv.y)) - principal) / focal
        let d = pose * SIMD4(p.x, -p.y, -1, 0)
        return SIMD3(d.x, d.y, d.z)
    }

    func world(_ uv: CGPoint, z: Float) -> SIMD3<Float>? {
        guard (0.25...5).contains(z) else { return nil }
        return origin + ray(uv) * z
    }
}

/// Non-LiDAR mode: nearest feature sample or intersection inside a detected plane hull.
/// No features or anchors means unknown, never an invented fixed-distance surface.
private struct EstimatedSurface {
    private let camera: CoverageCamera
    private let planes: [Plane]
    private var features = [Int: Float]()

    init(_ frame: ARFrame, camera: CoverageCamera, room: CapturedRoom?) {
        self.camera = camera
        // Long walks accumulate anchors. Prefer nearby surfaces in the current room to
        // the first planes the session happened to discover near the starting point.
        let nearby = frame.anchors.compactMap { anchor -> (Float, ARPlaneAnchor)? in
            guard let plane = anchor as? ARPlaneAnchor else { return nil }
            let center = plane.transform * SIMD4(plane.center, 1)
            let distance = simd_distance_squared(center, SIMD4(camera.origin, 1))
            return (distance, plane)
        }.sorted { $0.0 < $1.0 }
        var candidates = nearby.prefix(16).map { Plane($0.1, origin: camera.origin) }
        // RoomPlan can publish a wall before ARKit supplies its plane anchor.
        // In frames without depth, also intersect the observed wall rectangles.
        // Keep taking the nearest result, including any closer feature points.
        if let room {
            let faces = ScanFace.detect(room: room, anchors: [])
                .filter { $0.kind == .wall }
                .sorted { simd_distance_squared($0.center, camera.origin) < simd_distance_squared($1.center, camera.origin) }
            candidates += faces.prefix(12).map { Plane($0, origin: camera.origin) }
        }
        planes = candidates
        let inverse = camera.pose.inverse
        if let cloud = frame.rawFeaturePoints {
            for world in cloud.points.prefix(1200) {
                let p = inverse * SIMD4(world, 1)
                guard (0.25...5).contains(-p.z) else { continue }
                let uv = SIMD2(p.x, -p.y) / -p.z * camera.focal + camera.principal
                guard let bin = Self.bin(CGPoint(x: CGFloat(uv.x), y: CGFloat(uv.y))) else { continue }
                features[bin] = min(features[bin] ?? 5, -p.z)
            }
        }
    }

    private static func bin(_ uv: CGPoint) -> Int? {
        guard (0..<1).contains(uv.x), (0..<1).contains(uv.y) else { return nil }
        return Int(uv.y * 24) * 32 + Int(uv.x * 32)
    }

    func point(_ uv: CGPoint) -> SIMD3<Float>? {
        guard let bin = Self.bin(uv) else { return nil }
        let d = camera.ray(uv)
        var nearest = features[bin] ?? .infinity
        for plane in planes {
            if let z = plane.hit(d), z < nearest { nearest = z }
        }
        return nearest.isFinite ? camera.origin + d * nearest : nil
    }

    private struct Plane {
        let inverse: simd_float4x4
        let origin: SIMD4<Float>
        let hull: [SIMD3<Float>]

        init(_ anchor: ARPlaneAnchor, origin: SIMD3<Float>) {
            inverse = anchor.transform.inverse
            self.origin = inverse * SIMD4(origin, 1)
            hull = Array(anchor.geometry.boundaryVertices)
        }

        init(_ face: ScanFace, origin: SIMD3<Float>) {
            let basis = simd_float4x4(SIMD4(face.axis, 0), SIMD4(face.normal, 0),
                                     SIMD4(0, 1, 0, 0), SIMD4(face.center, 1)).inverse
            inverse = basis
            self.origin = basis * SIMD4(origin, 1)
            hull = face.vertices.map {
                let v = basis * SIMD4($0, 1)
                return SIMD3(v.x, v.y, v.z)
            }
        }

        func hit(_ direction: SIMD3<Float>) -> Float? {
            let d = inverse * SIMD4(direction, 0)
            guard abs(d.y) > 0.12, hull.count >= 3 else { return nil }
            let t = -origin.y / d.y
            guard (0.25...5).contains(t) else { return nil }
            let p = origin + d * t
            var previous = hull[hull.count - 1], sign: Float = 0
            for b in hull {
                let cross = (b.x - previous.x) * (p.z - previous.z) - (b.z - previous.z) * (p.x - previous.x)
                if cross * sign < 0 { return nil }
                if cross != 0 { sign = cross }
                previous = b
            }
            return t
        }
    }
}
