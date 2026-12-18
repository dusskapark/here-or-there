import Foundation
import simd

struct StudioBounds {
    var low = SIMD3<Float>(repeating: .infinity)
    var high = SIMD3<Float>(repeating: -.infinity)

    var valid: Bool { low.x.isFinite && high.x >= low.x }
    var center: SIMD3<Float> { (low + high) * 0.5 }
    var size: SIMD3<Float> { high - low }

    mutating func include(_ point: SIMD3<Float>) {
        low = simd_min(low, point)
        high = simd_max(high, point)
    }

    func corners() -> [SIMD3<Float>] {
        guard valid else { return [] }
        return (0..<8).map { i in
            SIMD3<Float>((i & 1) == 0 ? low.x : high.x, (i & 2) == 0 ? low.y : high.y,
                         (i & 4) == 0 ? low.z : high.z)
        }
    }

    func applying(_ matrix: simd_float4x4) -> Self {
        var result = Self()
        for p in corners() { result.include((matrix * SIMD4(p, 1)).xyz) }
        return result
    }
}

private extension SIMD4 where Scalar == Float {
    var xyz: SIMD3<Float> { SIMD3(x, y, z) }
}

struct StudioRay {
    let origin, direction: SIMD3<Float>

    func local(_ inverse: simd_float4x4) -> Self {
        Self(origin: (inverse * SIMD4(origin, 1)).xyz, direction: (inverse * SIMD4(direction, 0)).xyz)
    }

    func crosses(_ box: StudioBounds) -> Bool {
        var lo: Float = 0, hi: Float = .infinity
        for i in 0..<3 {
            let delta = direction[i]
            if abs(delta) < 1e-7 {
                if origin[i] < box.low[i] || origin[i] > box.high[i] { return false }
            } else {
                let a = (box.low[i] - origin[i]) / delta
                let b = (box.high[i] - origin[i]) / delta
                lo = max(lo, min(a, b))
                hi = min(hi, max(a, b))
            }
        }
        return lo <= hi
    }

    func firstIntersection(with mesh: SurfaceMesh, before limit: Float) -> Float? {
        var nearest = limit
        for i in stride(from: 0, to: mesh.indices.count - 2, by: 3) {
            let a = mesh.vertices[Int(mesh.indices[i])].position
            let b = mesh.vertices[Int(mesh.indices[i+1])].position - a
            let c = mesh.vertices[Int(mesh.indices[i+2])].position - a
            let p = cross(direction, c)
            let determinant = dot(b, p)
            if abs(determinant) < 1e-9 { continue }
            let s = origin - a
            let u = dot(s, p) / determinant
            if u < 0 || u > 1 { continue }
            let q = cross(s, b)
            let v = dot(direction, q) / determinant
            if v < 0 || u + v > 1 { continue }
            let t = dot(c, q) / determinant
            if t > 0 && t < nearest { nearest = t }
        }
        return nearest < limit ? nearest : nil
    }
}

/// World X goes right, Y up, Z down the plan. Input coordinates use a bottom-left origin.
struct StudioCamera {
    var bounds = StudioBounds(low: [-2, 0, -2], high: [2, 2, 2])
    var size = SIMD2<Float>(1, 1)
    var plan = false
    var zoom: Float = 1
    var gestureZoom: Float = 1
    var yaw: Float = 0.38
    var elevation: Float = 1.03
    var offset = SIMD3<Float>.zero
    var floor: Float = 0

    // Nonrectangular apartment plans leave empty corners in a world AABB.
    // Store the side elevation of the actual architecture for the editor only.
    var editorFraming: StudioBounds?
    var editorMode = false

    var center: SIMD3<Float> {
        guard !plan, let frame = editorFraming else { return bounds.center + offset }
        let initial = StudioCamera()
        return bounds.center + initial.right * frame.center.x + initial.up * frame.center.y + offset
    }
    var eye: SIMD3<Float> {
        plan ? [0, 1, 0] : [sin(yaw)*cos(elevation), sin(elevation), cos(yaw)*cos(elevation)]
    }
    var right: SIMD3<Float> { plan ? [1, 0, 0] : [cos(yaw), 0, -sin(yaw)] }
    var up: SIMD3<Float> { cross(eye, right) }
    var extent: Float { max(1, length(bounds.size)) }

    // Base framing stays fixed while orbiting, so rotating doesn't breathe in and out.
    var span: SIMD2<Float> {
        let aspect = max(0.01, size.x / max(size.y, 1))
        let reference = StudioCamera(plan: plan)
        let w = dot(simd_abs(reference.right), bounds.size)
        let h = dot(simd_abs(reference.up), bounds.size)
        let fit: Float
        if editorMode {
            let projected = plan ? nil : editorFraming?.size
            fit = max((projected?.x ?? w) / (aspect * 0.91), (projected?.y ?? h) / 0.80, 0.1)
        } else {
            fit = max(w / aspect, h, 0.1) * 1.08
        }
        let height = fit / max(0.03, zoom * gestureZoom)
        return [height * aspect, height]
    }

    static func projection(center: SIMD3<Float>, right: SIMD3<Float>, up: SIMD3<Float>,
                           eye: SIMD3<Float>, span: SIMD2<Float>, depth: Float) -> simd_float4x4 {
        let x = right * (2 / span.x), y = up * (2 / span.y), z = -eye / depth
        return simd_float4x4(rows: [SIMD4(x, -dot(x, center)), SIMD4(y, -dot(y, center)),
                                    SIMD4(z, 0.5 - dot(z, center)), [0, 0, 0, 1]])
    }

    var projection: simd_float4x4 {
        Self.projection(center: center, right: right, up: up, eye: eye, span: span, depth: extent * 6)
    }

    func ray(_ point: SIMD2<Float>) -> StudioRay {
        let delta = (point / size - 0.5) * span
        let origin = center + right * delta.x + up * delta.y + eye * (extent * 3)
        return StudioRay(origin: origin, direction: -eye)
    }

    func project(_ world: SIMD3<Float>) -> SIMD2<Float> {
        let projected = projection * SIMD4(world, 1)
        return (SIMD2(projected.x, projected.y) + 1) * 0.5 * size
    }

    func floorPoint(_ point: SIMD2<Float>) -> SIMD2<Float> {
        let cast = ray(point)
        let hit = cast.origin + cast.direction * ((floor - cast.origin.y) / cast.direction.y)
        return [hit.x, hit.z]
    }

    mutating func zoom(at point: SIMD2<Float>, factor: Float) {
        let before = floorPoint(point)
        gestureZoom = min(20, max(0.17, gestureZoom * factor))
        let delta = before - floorPoint(point)
        offset += SIMD3(delta.x, 0, delta.y)
    }

    #if os(macOS)
    mutating func frameDetail(_ detail: StudioBounds) {
        guard detail.valid else {return}
        let width = dot(simd_abs(right),detail.size)
        let height = dot(simd_abs(up),detail.size)
        // Retain the surrounding walls and the approach to the stairs.
        gestureZoom = max(1,min(4,min(span.x / (width + 2), span.y / (height + 2))))
        if gestureZoom > 1 {offset += detail.center - center}
    }
    #endif

    // Only explicit list / inspector navigation can reposition the camera.
    // Leave room for the floating controls at the top and bottom.
    mutating func reveal(_ target: SIMD3<Float>) {
        let point = project(target)
        let unit = point / size
        guard !(0.04...0.96).contains(unit.x) || !(0.12...0.92).contains(unit.y) else {return}
        pan(size * 0.5 - point)
    }

    mutating func pan(_ delta: SIMD2<Float>) {
        let change = delta / size * span
        offset -= right * change.x + up * change.y
    }
}
