import SwiftUI

private enum ScanPalette {
    static let missing = Color(red: 1, green: 0.72, blue: 0.13)
    static let recorded = Color(red: 0.19, green: 1, blue: 0.83)
}

/// Clip only at draw time. A boundary that extends past the camera must not turn
/// into an artificial vertical or horizontal line at the screen edge.
struct CoverageOverlay: View {
    @ObservedObject var coverage: ScanCoverage

    var body: some View {
        SurfaceDrawing(surfaces: coverage.surfaces)
    }
}

struct SurfaceDrawing: View {
    let surfaces: [ScanSurface]

    var body: some View {
        Canvas { context, size in
            let screen = CGRect(origin: .zero, size: size)
            context.clip(to: Path(screen))
            let screenContext = context
            for surface in surfaces {
                var context = screenContext
                let points = surface.points.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) }
                guard points.count >= 3, points.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else { continue }
                var boundary = Path()
                boundary.addLines(points)
                boundary.closeSubpath()
                let visible = boundary.boundingRect.intersection(screen)
                guard visible.width >= 10, visible.height >= 18 else { continue }

                for mask in surface.masks {
                    var cutout = Path()
                    cutout.addLines(mask.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) })
                    cutout.closeSubpath()
                    if cutout.boundingRect.intersects(visible) {
                        context.clip(to: cutout, options: .inverse)
                    }
                }
                let recorded = surface.state == .multiple
                let unknown = surface.state == .unknown
                let color = unknown ? Color.white : (recorded ? ScanPalette.recorded : ScanPalette.missing)
                let structural = surface.kind != .wall
                let width: CGFloat = recorded ? 2.1 : 1.25
                let trace = StrokeStyle(lineWidth: width, lineJoin: .round)
                let rim = StrokeStyle(lineWidth: width + 1.6, lineJoin: .round)
                if !unknown {
                    context.fill(boundary, with: .color(color.opacity(recorded ? 0.055 : 0.025)))
                }
                context.stroke(boundary, with: .color(.black.opacity(0.32)), style: rim)
                context.stroke(boundary, with: .color(color.opacity(recorded || structural ? 0.95 : 0.60)), style: trace)
                // Short angular brackets mark a gap. A recorded surface has only
                // a continuous edge. Neither cue needs a repeating dot pattern.
                guard !recorded, !unknown else { continue }
                let corners = Self.corners(points, length: structural ? 14 : 20)
                context.stroke(corners, with: .color(.black.opacity(0.42)),
                               style: .init(lineWidth: 5, lineCap: .round, lineJoin: .round))
                context.stroke(corners, with: .color(color),
                               style: .init(lineWidth: 3.3, lineCap: .round, lineJoin: .round))
            }
        }
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.text("벽과 모서리 촬영 표시"))
        .accessibilityIdentifier("capture.coverage")
    }

    private static func corners(_ points: [CGPoint], length: CGFloat) -> Path {
        var result = Path()
        for (i, p) in points.enumerated() {
            let previous = points[(i + points.count - 1) % points.count]
            let next = points[(i + 1) % points.count]
            let incoming = CGVector(dx: previous.x - p.x, dy: previous.y - p.y)
            let outgoing = CGVector(dx: next.x - p.x, dy: next.y - p.y)
            let a = hypot(incoming.dx, incoming.dy), b = hypot(outgoing.dx, outgoing.dy)
            // Avoid giving tiny changes in an AR plane hull a corner of their own.
            guard a > 10, b > 10, (incoming.dx * outgoing.dx + incoming.dy * outgoing.dy) > -0.90 * a * b else { continue }
            let u = min(0.32, length / a), v = min(0.32, length / b)
            result.move(to: CGPoint(x: p.x + u * incoming.dx, y: p.y + u * incoming.dy))
            result.addLine(to: p)
            result.addLine(to: CGPoint(x: p.x + v * outgoing.dx, y: p.y + v * outgoing.dy))
        }
        return result
    }
}

/// Stable key, independent of the number of visible surfaces or camera samples.
struct SurfaceKey: View {
    @Binding var visible: Bool

    var body: some View {
        Button { visible.toggle() } label: {
            Group {
                if visible {
                    VStack(alignment: .leading, spacing: 5) {
                        item(L10n.text("더 찍기"), icon: "viewfinder", tint: ScanPalette.missing)
                        item(L10n.text("촬영됨"), icon: "square", tint: ScanPalette.recorded)
                    }
                    .padding(.horizontal, 11).padding(.vertical, 9)
                } else {
                    Image(systemName: "viewfinder").font(.body.bold()).frame(width: 44, height: 44)
                }
            }
            .captureSurface(RoundedRectangle(cornerRadius: 17), interactive: true)
        }
        .accessibilityIdentifier("capture.overlay")
        .accessibilityLabel(L10n.text("벽 윤곽 표시"))
        .accessibilityValue(visible ? L10n.text("켬") : L10n.text("끔"))
        .accessibilityHint(visible ? L10n.text("노란 모서리는 더 찍을 곳, 민트색 실선은 촬영된 부분이에요. 누르면 윤곽을 숨겨요.") : L10n.text("누르면 벽 윤곽을 표시해요."))
    }

    private func item(_ label: String, icon: String, tint: Color) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon).foregroundStyle(tint).font(.caption.bold()).frame(width: 14)
            Text(label).font(.caption.weight(.semibold)).lineLimit(1)
        }
    }
}
