import MetalKit
import SwiftUI

struct TouchViewport: UIViewRepresentable {
    let session: LayoutSession
    let parts: [DrawPart]
    let warnings: Set<UUID>

    func makeUIView(context: Context) -> TouchSceneView {
        TouchSceneView(frame: .zero, device: MTLCreateSystemDefaultDevice())
    }
    func updateUIView(_ view: TouchSceneView, context: Context) {
        view.apply(session, parts: parts, warnings: warnings)
    }
}

/// Metal uses bottom-left viewport coordinates. Keep all gesture math in points.
final class TouchSceneView: MTKView, UIGestureRecognizerDelegate {
    private var renderer: StudioRenderer?
    private weak var session: LayoutSession?
    private var generation: Int?
    private var measuring = false
    private var markers = [SIMD3<Float>]()
    private let guide = CAShapeLayer()
    private var drag: (id: UUID, start: SIMD2<Float>, origin: SIMD2<Float>, camera: StudioCamera)?
    private var moving = false
    private var failed = false

    override init(frame: CGRect, device: MTLDevice?) {
        super.init(frame: frame, device: device)
        isPaused = true
        enableSetNeedsDisplay = true
        autoResizeDrawable = true
        colorPixelFormat = StudioRenderer.outputFormat
        framebufferOnly = true
        (layer as? CAMetalLayer)?.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        isMultipleTouchEnabled = true
        isAccessibilityElement = true
        accessibilityLabel = L10n.text("3D 공간")
        accessibilityIdentifier = "metal.viewport"
        accessibilityTraits = .allowsDirectInteraction
        guide.strokeColor = UIColor.systemYellow.cgColor
        guide.fillColor = UIColor.systemYellow.cgColor
        guide.lineWidth = 2
        guide.shadowOpacity = 0.5
        guide.shadowRadius = 2
        guide.shadowOffset = .zero
        layer.addSublayer(guide)
        let pan = UIPanGestureRecognizer(target: self, action: #selector(dragScene(_:)))
        pan.maximumNumberOfTouches = 1
        let two = UIPanGestureRecognizer(target: self, action: #selector(shift(_:)))
        two.minimumNumberOfTouches = 2
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(magnify(_:)))
        for input in [two, pinch] as [UIGestureRecognizer] {
            input.delegate = self
            addGestureRecognizer(input)
        }
        addGestureRecognizer(pan)
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped(_:))))
    }
    required init(coder: NSCoder) { fatalError("Use init(frame:device:)") }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
    ) -> Bool {
        (gestureRecognizer is UIPinchGestureRecognizer
            && (other as? UIPanGestureRecognizer)?.minimumNumberOfTouches == 2)
            || (other is UIPinchGestureRecognizer
                && (gestureRecognizer as? UIPanGestureRecognizer)?.minimumNumberOfTouches == 2)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0 else { return }
        // Bound the two high precision render targets on large iPads.
        contentScaleFactor = min(window?.screen.scale ?? 2, 2048 / max(bounds.width, bounds.height))
        renderer?.camera.size = [Float(bounds.width), Float(bounds.height)]
        setNeedsDisplay()
    }

    func apply(_ state: LayoutSession, parts: [DrawPart], warnings: Set<UUID>) {
        session = state
        do {
            if renderer == nil {
                guard let device else { throw StudioFailure.unavailable }
                renderer = try StudioRenderer(device: device)
                renderer?.backdrop = .graphite
            }
            guard let renderer else { return }
            let reset = generation != state.reset
            if reset {
                renderer.camera = StudioCamera()
                drag = nil
                generation = state.reset
            }
            if measuring != state.measuring || reset {
                markers.removeAll()
                measuring = state.measuring
            }
            renderer.camera.size = [max(1, Float(bounds.width)), max(1, Float(bounds.height))]
            renderer.camera.floor = state.geometry.floor
            renderer.camera.plan = state.plan
            renderer.camera.zoom = state.zoom
            renderer.selected = state.selected
            renderer.warnings = warnings
            try renderer.update(parts, refit: reset)
            setNeedsDisplay()
        } catch { report(error) }
    }

    private func report(_ error: Error) {
        guard !failed else { return }
        failed = true
        DispatchQueue.main.async { [weak self] in self?.session?.problem = error.localizedDescription }
    }

    override func draw(_ rect: CGRect) {
        guard let renderer, let drawable = currentDrawable, bounds.width > 0, bounds.height > 0 else { return }
        do {
            try renderer.draw(
                into: drawable.texture, presenting: drawable, scale: Float(contentScaleFactor), moving: moving)
            session?.cameraCenter = renderer.camera.floorPoint(renderer.camera.size * 0.5)
            showGuide(renderer)
        } catch { report(error) }
    }

    private func showGuide(_ renderer: StudioRenderer) {
        var points = markers
        if let drag, let gap = renderer.nearestGap(for: drag.id) {
            points = [gap.from, gap.to]
            if session?.gap != gap.caption { session?.gap = gap.caption }
        } else if session?.gap != nil {
            session?.gap = nil
        }
        let screen = points.map { point -> CGPoint in
            let xy = renderer.camera.project(point)
            return CGPoint(x: CGFloat(xy.x), y: bounds.height - CGFloat(xy.y))
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        guide.frame = bounds
        let path = UIBezierPath()
        if screen.count == 2 {
            path.move(to: screen[0])
            path.addLine(to: screen[1])
        }
        for p in screen {
            path.append(UIBezierPath(ovalIn: CGRect(x: p.x - 4, y: p.y - 4, width: 8, height: 8)))
        }
        guide.path = path.cgPath
        CATransaction.commit()
    }

    private func location(_ gesture: UIGestureRecognizer) -> SIMD2<Float> {
        let p = gesture.location(in: self)
        return [Float(p.x), Float(bounds.height - p.y)]
    }
    @objc private func tapped(_ tap: UITapGestureRecognizer) {
        guard let session, let renderer else { return }
        let point = location(tap)
        if measuring {
            guard let hit = renderer.surfacePoint(point) else { return }
            if markers.count == 2 { markers.removeAll() }
            markers.append(hit)
            if markers.count == 2 {
                let distance = simd_distance(markers[0], markers[1]) * 100
                session.measurement = distance.formatted(.number.precision(.fractionLength(1))) + " cm"
            } else {
                session.measurement = L10n.text("두 번째 지점을 선택하세요.")
            }
        } else if session.editing {
            let id = renderer.pick(point)?.0
            session.selected = session.items.first { $0.id == id }?.id
        }
        setNeedsDisplay()
    }
    private func translation(_ pan: UIPanGestureRecognizer) -> SIMD2<Float> {
        let delta = pan.translation(in: self)
        return [Float(delta.x), -Float(delta.y)]
    }
    @objc private func dragScene(_ pan: UIPanGestureRecognizer) {
        guard let session, let renderer else { return }
        let delta = translation(pan)
        if pan.state == .began {
            moving = true
            let start = location(pan) - delta
            if !measuring, session.editing, let (id, center) = renderer.pick(start),
                session.items.contains(where: { $0.id == id })
            {
                drag = (id, start, center, renderer.camera)
                session.selected = id
            }
        }
        if pan.state == .cancelled || pan.state == .failed {
            session.cancelMove()
            drag = nil
            moving = false
        } else if let drag {
            let shift = drag.camera.floorPoint(drag.start + delta) - drag.camera.floorPoint(drag.start)
            session.move(drag.id, to: drag.origin + shift, end: pan.state == .ended)
        } else {
            if renderer.camera.plan {
                renderer.camera.pan(delta)
            } else {
                renderer.camera.yaw -= delta.x * 0.009
                renderer.camera.elevation = min(1.56, max(0.16, renderer.camera.elevation - delta.y * 0.009))
            }
            pan.setTranslation(.zero, in: self)
        }
        if pan.state == .ended {
            drag = nil
            moving = false
        }
        setNeedsDisplay()
    }
    @objc private func shift(_ pan: UIPanGestureRecognizer) {
        renderer?.camera.pan(translation(pan))
        pan.setTranslation(.zero, in: self)
        setNeedsDisplay()
    }
    @objc private func magnify(_ pinch: UIPinchGestureRecognizer) {
        renderer?.camera.zoom(at: location(pinch), factor: Float(pinch.scale))
        pinch.scale = 1
        setNeedsDisplay()
    }
}
