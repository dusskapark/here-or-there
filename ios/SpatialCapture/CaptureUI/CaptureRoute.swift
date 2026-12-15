import SwiftUI

/// The horizontal plane of a single AR session. North on this drawing is ARKit −Z.
struct CaptureRoute: View {
    let points: [CGPoint]
    let transform: [Float]?
    let tracking: Bool
    let lines: [ScanMapLine]

    // Grow only when an edge crosses the previous extent. An incremental RoomPlan
    // correction or a small camera movement should not make the floor plan breathe.
    @State private var extent: CGRect?

    private var pose: [Float]? {
        guard tracking, let transform, transform.count == 16, transform.allSatisfy(\.isFinite) else { return nil }
        return transform
    }

    private var observed: CGRect {
        var rect = CGRect.null
        func include(_ p: CGPoint) {
            guard p.x.isFinite, p.y.isFinite else { return }
            rect = rect.union(CGRect(origin: p, size: .zero))
        }
        for line in lines { include(line.start); include(line.end) }
        for point in points { include(point) }
        if let pose { include(CGPoint(x: CGFloat(pose[12]), y: CGFloat(pose[14]))) }
        return rect
    }

    var body: some View {
        let bounds = observed
        let room = extent ?? bounds
        let pose = self.pose
        Canvas { context, size in
            guard !room.isNull, size.width > 16, size.height > 16 else { return }
            let expanded = size.width > 185
            let inset: CGFloat = expanded ? 13 : 8
            let scale = min((size.width - 2 * inset) / max(3, room.width),
                            (size.height - 2 * inset) / max(2.4, room.height))
            func project(_ point: CGPoint) -> CGPoint {
                CGPoint(x: size.width / 2 + (point.x - room.midX) * scale,
                        y: size.height / 2 + (point.y - room.midY) * scale)
            }
            let stroke: CGFloat = expanded ? 3.4 : 2.3
            context.drawLayer { plan in
                var walls = Path()
                for line in lines where line.kind == .wall {
                    walls.move(to: project(line.start))
                    walls.addLine(to: project(line.end))
                }
                plan.stroke(walls, with: .color(.white.opacity(0.96)),
                            style: StrokeStyle(lineWidth: stroke, lineCap: .square))
                for line in lines where line.kind != .wall {
                    let a = project(line.start), b = project(line.end)
                    let length = hypot(b.x - a.x, b.y - a.y)
                    guard length.isFinite, length > 1 else { continue }
                    var trim = plan
                    trim.translateBy(x: a.x, y: a.y)
                    trim.rotate(by: .radians(atan2(b.y - a.y, b.x - a.x)))
                    trim.blendMode = .clear
                    trim.fill(Path(CGRect(x: 0, y: -stroke, width: length, height: 2 * stroke)),
                              with: .color(.white))
                    trim.blendMode = .normal
                    var jambs = Path()
                    for x in [CGFloat.zero, length] {
                        jambs.move(to: CGPoint(x: x, y: -stroke))
                        jambs.addLine(to: CGPoint(x: x, y: stroke))
                    }
                    trim.stroke(jambs, with: .color(.white), lineWidth: 1.15)
                    switch line.kind {
                    case .window:
                        let pane = CGRect(x: 0, y: -stroke * 0.55, width: length, height: stroke * 1.1)
                        trim.stroke(Path(pane), with: .color(Color(red: 0.54, green: 0.86, blue: 1)), lineWidth: 0.95)
                    case .door:
                        // Indicate a threshold without assuming which way the leaf swings.
                        var threshold = Path()
                        threshold.move(to: .zero)
                        threshold.addLine(to: CGPoint(x: length, y: 0))
                        trim.stroke(threshold, with: .color(.white.opacity(0.6)),
                                    style: StrokeStyle(lineWidth: 1, dash: [2.5, 1.5]))
                    case .opening, .wall: break
                    }
                }
            }

            var trace = points.filter { $0.x.isFinite && $0.y.isFinite }.map(project)
            if let pose { trace.append(project(CGPoint(x: CGFloat(pose[12]), y: CGFloat(pose[14])))) }
            if trace.count > 1 {
                var route = Path()
                route.addLines(trace)
                context.stroke(route, with: .color(.cyan.opacity(0.72)),
                               style: StrokeStyle(lineWidth: expanded ? 1.65 : 1.15,
                                                  lineCap: .round, lineJoin: .round))
            }
            guard let pose, let position = trace.last, hypot(pose[8], pose[10]) > 0.1 else { return }
            context.translateBy(x: position.x, y: position.y)
            context.rotate(by: .radians(atan2(-Double(pose[8]), Double(pose[10]))))
            let radius: CGFloat = expanded ? 43 : 26
            var cone = Path()
            cone.move(to: .zero)
            cone.addArc(center: .zero, radius: radius, startAngle: .degrees(-123),
                        endAngle: .degrees(-57), clockwise: false)
            cone.closeSubpath()
            context.fill(cone, with: .radialGradient(Gradient(colors: [.cyan.opacity(0.86), .clear]),
                                                       center: .zero, startRadius: 0, endRadius: radius))
            if expanded { context.scaleBy(x: 1.3, y: 1.3) }
            var arrow = Path()
            arrow.addLines([CGPoint(x: 0, y: -7), CGPoint(x: 5, y: 5),
                            CGPoint(x: 0, y: 3.2), CGPoint(x: -5, y: 5)])
            arrow.closeSubpath()
            context.fill(arrow, with: .color(Color(red: 0.1, green: 0.51, blue: 1)))
            context.stroke(arrow, with: .color(.white), style: .init(lineWidth: 1.35, lineJoin: .round))
        }
        .onChange(of: bounds, initial: true) { _, rect in
            guard !rect.isNull else { extent = nil; return }
            guard extent?.contains(rect) != true else { return }
            let padded = rect.insetBy(dx: -0.14, dy: -0.14)
            extent = (extent ?? .null).union(padded)
        }
        .clipped()
        .accessibilityLabel(lines.isEmpty ? L10n.text("이동 경로") : L10n.text("실시간 평면도"))
        .accessibilityValue(pose == nil ? L10n.text("위치 확인 대기") : L10n.text("위치 추적 중"))
    }
}
