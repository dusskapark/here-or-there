import Foundation
#if os(macOS)
import AppKit
#endif
import simd

/// A horizontal clearance between the outer envelopes of two pieces, in metres.
struct FurnitureGap {
    let from, to: SIMD3<Float>
    var metres: Float { simd_distance(from, to) }
    var caption: String { L10n.text("약 {0} cm", Int((metres * 100).rounded())) }
}

/// Project each item's local bounds after yaw. Projecting the world AABB instead
/// would report zero clearance for many rotated but separated pieces.
struct DragFootprint {
    let id: UUID
    private let center, u, v, half: SIMD2<Float>
    private let low, high: Float

    init?(id: UUID, local: StudioBounds, transform: simd_float4x4) {
        let x = transform.columns.0, z = transform.columns.2, y = transform.columns.1
        let dx = SIMD2(x.x, x.z), dz = SIMD2(z.x, z.z)
        let sx = length(dx), sz = length(dz)
        guard local.valid, sx > 0, sz > 0, abs(x.y) + abs(z.y) + abs(y.x) + abs(y.z) < 0.0001,
              abs(dot(dx, dz)) < 0.0001 * sx * sz else { return nil }
        self.id = id
        let point = transform * SIMD4(local.center, 1)
        center = SIMD2(point.x, point.z)
        u = dx / sx
        v = dz / sz
        half = SIMD2(local.size.x * sx, local.size.z * sz) * 0.5
        let height = abs(y.y) * local.size.y
        low = point.y - height * 0.5
        high = point.y + height * 0.5
        // Exclude flat coverings: a sofa sitting on a rug isn't obstructed by it.
        guard half.min() > 0, height > 0.03 else { return nil }
    }

    private var corners: [SIMD2<Float>] {
        let x = u * half.x, z = v * half.y
        return [center+x+z, center+x-z, center-x-z, center-x+z]
    }

    private func closest(to point: SIMD2<Float>) -> SIMD2<Float> {
        let delta = point - center
        let local = SIMD2(dot(delta, u), dot(delta, v))
        let q = simd_clamp(local, -half, half)
        return center + u * q.x + v * q.y
    }

    private func radius(_ axis: SIMD2<Float>) -> Float {
        abs(dot(u, axis)) * half.x + abs(dot(v, axis)) * half.y
    }

    func nearest(in all: [Self], blocked: (FurnitureGap) -> Bool = { _ in false }) -> FurnitureGap? {
        var candidates: [FurnitureGap] = []
        for other in all where other.id != id {
            // Draw both ends on a shared horizontal plane within both heights.
            let bottom = max(low, other.low), top = min(high, other.high)
            guard top - bottom > 0.001 else { continue }
            let delta = center - other.center
            let separated = [u, v, other.u, other.v].contains {
                abs(dot(delta, $0)) > radius($0) + other.radius($0) + 0.0001
            }
            // Touching or intersecting a neighbour takes precedence over any
            // positive distance to a different one.
            guard separated else { return nil }

            // The closest pair on disjoint rectangles contains at least one
            // vertex. Average tied minima to centre the line on parallel faces.
            var pairs = corners.map { ($0, other.closest(to: $0)) }
            pairs += other.corners.map { (closest(to: $0), $0) }
            let minimum = pairs.map { simd_distance($0.0, $0.1) }.min()!
            guard minimum >= 0.005 else { return nil }
            var a = SIMD2<Float>.zero, b = SIMD2<Float>.zero, count: Float = 0
            for (p, q) in pairs where simd_distance(p,q) <= minimum + 0.00001 {
                a += p
                b += q
                count += 1
            }
            a /= count
            b /= count
            let level = top - min(0.025, (top - bottom) * 0.5)
            candidates.append(FurnitureGap(from: [a.x,level,a.y], to: [b.x,level,b.y]))
        }
        return candidates.sorted { $0.metres < $1.metres }.first { !blocked($0) }
    }
}

#if os(macOS)
/// A non-interactive overlay in AppKit points. Rendered only during a drag,
/// not baked into snapshots or thumbnail textures.
@MainActor
final class GapOverlay: NSView {
    private var endpoints: (SIMD2<Float>, SIMD2<Float>, String)?

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override var isOpaque: Bool { false }

    func show(_ gap: FurnitureGap?, camera: StudioCamera) {
        guard let gap else {
            endpoints = nil
            isHidden = true
            return
        }
        let start = camera.project(gap.from), end = camera.project(gap.to)
        guard simd_distance(start, end) > 1,
              simd_min(start, end).min() >= 0, (camera.size - simd_max(start, end)).min() >= 0 else {
            isHidden = true
            return
        }
        endpoints = (start, end, gap.caption)
        isHidden = false
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let (a, b, caption) = endpoints else { return }
        func point(_ p: SIMD2<Float>) -> NSPoint { NSPoint(x: CGFloat(p.x), y: CGFloat(p.y)) }
        let axis = normalize(b - a)
        var side = SIMD2(-axis.y, axis.x)
        if abs(side.x) > 0.5 ? side.x < 0 : side.y < 0 { side = -side }
        let line = NSBezierPath()
        line.move(to: point(a))
        line.line(to: point(b))
        let arrow = min(5, simd_distance(a,b) * 0.32)
        for (tip, direction) in [(a,axis), (b,-axis)] {
            let tail = tip + direction * arrow
            line.move(to: point(tail + side * (arrow * 0.6)))
            line.line(to: point(tip))
            line.line(to: point(tail - side * (arrow * 0.6)))
        }
        line.lineCapStyle = .round
        line.lineJoinStyle = .round
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.55)
        shadow.shadowOffset = NSSize(width: 0, height: -1)
        shadow.shadowBlurRadius = 3
        shadow.set()
        NSColor.black.withAlphaComponent(0.55).setStroke()
        line.lineWidth = 3.5
        line.stroke()
        NSColor.white.setStroke()
        line.lineWidth = 1.6
        line.stroke()

        let label = NSAttributedString(string: caption, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold),
            .foregroundColor: NSColor.white
        ])
        let size = label.size(), width = ceil(size.width) + 16
        let offset = 8 + abs(side.x) * Float(width * 0.5) + abs(side.y) * 12
        let mid = (a + b) * 0.5
        func badge(_ center: SIMD2<Float>) -> CGRect {
            let c = point(center)
            return CGRect(x: c.x - width * 0.5, y: c.y - 12, width: width, height: 24)
        }
        var rect = badge(mid + side * offset)
        let safe = bounds.insetBy(dx: 4, dy: 4)
        if !safe.contains(rect) { rect = badge(mid - side * offset) }
        rect.origin.x = max(4, min(rect.minX, safe.maxX - width))
        rect.origin.y = max(4, min(rect.minY, safe.maxY - rect.height))
        let pill = NSBezierPath(roundedRect: rect, xRadius: 12, yRadius: 12)
        NSColor(srgbRed: 0.14, green: 0.13, blue: 0.15, alpha: 0.91).setFill()
        pill.fill()
        NSGraphicsContext.restoreGraphicsState()
        NSColor.white.withAlphaComponent(0.32).setStroke()
        pill.lineWidth = 0.75
        pill.stroke()
        label.draw(at: NSPoint(x: rect.midX - size.width * 0.5, y: rect.midY - size.height * 0.5))
    }
}
#endif
