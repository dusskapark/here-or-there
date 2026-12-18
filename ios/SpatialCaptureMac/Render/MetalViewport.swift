import SwiftUI
import MetalKit

@MainActor
struct MetalViewport: NSViewRepresentable {
    var parts: [DrawPart]
    var selected: UUID?
    var warnings: Set<UUID>
    var plan: Bool
    var reset: Int
    var framingLoft = false
    var zoom: Float
    var floorY: Float
    var onSelect: (UUID?) -> Void
    var onMove: (UUID, SIMD2<Float>, Bool) -> Void
    var onDrop: (String, SIMD2<Float>) -> Void
    var onActivate: (UUID) -> Bool = { _ in false }
    var original: Bool = false
    var canGrab: (UUID) -> Bool = { _ in true }
    var mirror: EditorMirror?
    var spaceID: UUID?
    var revealRequest = 0
    var comparisonTarget: UUID?
    var pending: Furnishing?

    func makeNSView(context: Context) -> StudioView {
        StudioView(frame: .zero, device: MTLCreateSystemDefaultDevice())
    }

    func updateNSView(_ view: StudioView, context: Context) {
        view.apply(self)
    }

    /// Pixel dimensions. Uses the same GPU, shaders and camera as the interactive view.
    static func snapshot(parts: [DrawPart], selected: UUID?, warnings: Set<UUID>, plan: Bool,
                         zoom: Float, floorY: Float, size: CGSize) throws -> NSImage {
        guard let device = MTLCreateSystemDefaultDevice() else { throw StudioFailure.unavailable }
        let studio = try StudioRenderer(device: device)
        try studio.update(parts, refit: true)
        studio.camera.plan = plan
        studio.camera.zoom = zoom
        studio.camera.floor = floorY
        studio.selected = selected
        studio.warnings = warnings
        return try studio.image(size: size)
    }
}

extension StudioRenderer {
    func image(size: CGSize) throws -> NSImage {
        guard size.width >= 1, size.height >= 1, size.width <= 8192, size.height <= 8192,
              size.width * size.height <= 24_000_000 else { throw StudioFailure.resources }
        let w = Int(size.width), h = Int(size.height)
        camera.size = [Float(w), Float(h)]
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: StudioRenderer.outputFormat,
                                                                  width: w, height: h, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = .renderTarget
        guard let texture = device.makeTexture(descriptor: descriptor) else { throw StudioFailure.resources }
        let work = try draw(into: texture, scale: max(1, Float(w) / 1100))
        work.waitUntilCompleted()
        guard work.status == .completed else { throw work.error ?? StudioFailure.render }
        var pixels = Data(count: w * h * 4)
        pixels.withUnsafeMutableBytes { bytes in
            texture.getBytes(bytes.baseAddress!, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h),
                             mipmapLevel: 0)
        }
        let format = CGBitmapInfo.byteOrder32Little.union(CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue))
        guard let provider = CGDataProvider(data: pixels as CFData),
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let cg = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                               space: colorSpace, bitmapInfo: format, provider: provider, decode: nil,
                               shouldInterpolate: true, intent: .defaultIntent) else { throw StudioFailure.render }
        return NSImage(cgImage: cg, size: NSSize(width: w, height: h))
    }
}

/// Resolve the gesture once on mouse-down. Activating an original object swaps
/// to a new model, but the same press can immediately move the copied object.
enum StudioDrag {
    struct Grab {
        let id: UUID
        let origin: SIMD2<Float>
        let camera: StudioCamera

        func center(after delta: SIMD2<Float>) -> SIMD2<Float> {
            // Use the initial projection and window displacement. Selecting an
            // item may resize the viewport when the inspector opens.
            let middle = camera.size * 0.5
            return origin + (camera.floorPoint(middle + delta) - camera.floorPoint(middle))
        }
    }

    case place(Grab)
    case orbit
    case pan

    static func begin(primary: Bool, shift: Bool, clicks: Int, original: Bool, camera: StudioCamera,
                      hit: () -> (UUID, SIMD2<Float>)?, activate: (UUID) -> Bool) -> Self? {
        if !primary || shift { return .pan }
        let navigation: Self = camera.plan ? .pan : .orbit
        if original && clicks != 2 { return navigation }
        guard let (id, center) = hit() else { return navigation }
        if original && !activate(id) { return nil }
        return .place(Grab(id: id, origin: center, camera: camera))
    }
}

@MainActor
final class StudioView: MTKView {
    private(set) var renderer: StudioRenderer?
    private(set) var revision: UInt64 = 1
    private var drawnRevision: UInt64 = 0
    var hasCurrentSurface: Bool { drawnRevision == revision }
    var spaceID: UUID? { model?.spaceID }
    var isDragging: Bool { drag != nil }
    private var model: MetalViewport?
    private var beforeComparison: StudioCamera?
    private var drag: StudioDrag?
    private var canDeselect = false
    private var inspectHit: UUID?
    private var activeButton = 0
    private var start = SIMD2<Float>.zero
    private var last = SIMD2<Float>.zero
    private var didDrag = false
    private var warning: NSTextField?
    private let gapOverlay = GapOverlay()
    private let footprint = DropFootprint()
    private var placementTracking: NSTrackingArea?
    private var placementPress: UUID?

    override init(frame frameRect: NSRect, device: MTLDevice?) {
        super.init(frame: frameRect, device: device)
        isPaused = true
        enableSetNeedsDisplay = true
        autoResizeDrawable = true
        colorPixelFormat = StudioRenderer.outputFormat
        depthStencilPixelFormat = .invalid
        sampleCount = 1 // The renderer resolves MSAA before the final full-screen composite.
        framebufferOnly = true
        colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        registerForDraggedTypes([.string])
        setAccessibilityLabel(L10n.text("3D 공간"))
        gapOverlay.isHidden = true
        gapOverlay.frame = bounds
        gapOverlay.autoresizingMask = [.width, .height]
        addSubview(gapOverlay)
        do {
            guard let device else { throw StudioFailure.unavailable }
            renderer = try StudioRenderer(device: device)
            renderer?.backdrop = .graphite
        } catch { displayFailure(error) }
    }

    required init(coder: NSCoder) { fatalError("Use init(frame:device:)") }

    private func displayFailure(_ error: Error) {
        if warning == nil {
            let label = NSTextField(wrappingLabelWithString: "")
            label.alignment = .center
            label.textColor = .labelColor
            label.translatesAutoresizingMaskIntoConstraints = false
            addSubview(label)
            NSLayoutConstraint.activate([
                label.centerXAnchor.constraint(equalTo: centerXAnchor),
                label.centerYAnchor.constraint(equalTo: centerYAnchor),
                label.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, multiplier: 0.85)
            ])
            warning = label
        }
        warning?.stringValue = error.localizedDescription
    }

    func sceneChanged() {
        revision &+= 1
        needsDisplay = true
    }

    override func setFrameSize(_ size: NSSize) {
        let old = bounds.size
        super.setFrameSize(size)
        if old != bounds.size { refreshCameraSize(); sceneChanged() }
    }

    private func refreshCameraSize() {
        renderer?.camera.size = [max(1, Float(bounds.width)), max(1, Float(bounds.height))]
    }

    func apply(_ next: MetalViewport) {
        guard let renderer else { return }
        let reset = model?.reset != next.reset
        let comparisonChanged = model?.comparisonTarget != next.comparisonTarget
        if reset {
            beforeComparison = nil
            renderer.camera = StudioCamera()
            drag = nil
            gapOverlay.isHidden = true
        } else if comparisonChanged, let saved = beforeComparison {
            renderer.camera = saved
            beforeComparison = nil
        }
        renderer.camera.plan = next.plan
        renderer.camera.zoom = max(0.01, next.zoom)
        renderer.camera.floor = next.floorY
        renderer.selected = next.selected
        renderer.warnings = next.warnings
        refreshCameraSize()
        do {
            let cameraChanged = model?.zoom != next.zoom || model?.plan != next.plan || model?.floorY != next.floorY
            let inkChanged = model?.selected != next.selected || model?.warnings != next.warnings
            let geometryChanged = try renderer.update(next.parts, refit: reset)
            if reset && next.framingLoft {
                // The inferred flight and the landing share the loft layer.
                // Use its actual geometry, never the origin of a scan section.
                var bounds = StudioBounds()
                for part in next.parts where part.mesh.layer == "loft" {
                    for vertex in part.mesh.vertices {
                        let point = part.transform * SIMD4(vertex.position, 1)
                        bounds.include([point.x, point.y, point.z])
                    }
                }
                renderer.camera.frameDetail(bounds)
            }
            let reveal = model?.revealRequest != next.revealRequest && next.revealRequest != 0
            if reveal, let id = next.selected, drag == nil {renderer.reveal(id)}
            if comparisonChanged, let id = next.comparisonTarget {
                beforeComparison = renderer.camera
                renderer.frameComparison(id)
            }
            next.mirror?.view = self
            let placementChanged = model?.pending != next.pending
            model = next
            if placementChanged {updatePlacementTracking()}
            if case let .place(grab) = drag, didDrag {
                gapOverlay.show(renderer.nearestGap(for: grab.id), camera: renderer.camera)
            }
            warning?.removeFromSuperview()
            warning = nil
            if geometryChanged || cameraChanged || inkChanged || reveal || comparisonChanged { sceneChanged() }
        } catch { displayFailure(error) }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let renderer, bounds.width > 0, bounds.height > 0, let drawable = currentDrawable else { return }
        refreshCameraSize()
        do {
            try renderer.draw(into: drawable.texture, presenting: drawable,
                              scale: Float(window?.backingScaleFactor ?? 1), moving: drag != nil)
            drawnRevision = revision
        } catch { displayFailure(error) }
    }

    private func point(_ location: NSPoint) -> SIMD2<Float> {
        let p = convert(location, from: nil)
        return [Float(p.x - bounds.minX), Float(isFlipped ? bounds.maxY - p.y : p.y - bounds.minY)]
    }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func windowPoint(_ event: NSEvent) -> SIMD2<Float> {
        [Float(event.locationInWindow.x), Float(event.locationInWindow.y)]
    }

    // Click placement uses the same floor projection, outline and validation as
    // a sidebar drag. It is transient and never creates a model until mouse-up.
    private func updatePlacementTracking() {
        placementPress = nil
        footprint.removeFromSuperview()
        if let placementTracking {removeTrackingArea(placementTracking)}
        placementTracking = nil
        window?.invalidateCursorRects(for:self)
        guard model?.pending != nil else {return}
        let area = NSTrackingArea(rect:.zero,options:[.activeInKeyWindow,.mouseMoved,.mouseEnteredAndExited,.inVisibleRect],
                                  owner:self,userInfo:nil)
        addTrackingArea(area)
        placementTracking = area
        if let window {previewPlacement(at:window.mouseLocationOutsideOfEventStream)}
    }

    private func previewPlacement(at location:NSPoint) {
        guard let item = model?.pending, let corners = dropCorners(for:item,at:location) else {
            footprint.removeFromSuperview()
            return
        }
        if footprint.superview == nil {addSubview(footprint)}
        footprint.frame = bounds
        footprint.corners = corners
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        if model?.pending != nil {addCursorRect(visibleRect,cursor:.crosshair)}
    }

    override func mouseMoved(with event:NSEvent) {
        if model?.pending != nil {previewPlacement(at:event.locationInWindow)}
        else {super.mouseMoved(with:event)}
    }

    override func mouseExited(with event:NSEvent) {
        if event.trackingArea === placementTracking {footprint.removeFromSuperview()}
        else {super.mouseExited(with:event)}
    }

    override func mouseDown(with event: NSEvent) {
        guard let renderer, let model, drag == nil else { return }
        window?.makeFirstResponder(self)
        refreshCameraSize()
        start = windowPoint(event)
        last = start
        didDrag = false
        activeButton = event.buttonNumber
        let primary = activeButton == 0
        let shift = event.modifierFlags.contains(.shift)
        canDeselect = primary && !shift
        if canDeselect, let pending = model.pending {
            placementPress = pending.id
            previewPlacement(at:event.locationInWindow)
            return
        }
        let hit = canDeselect ? renderer.pick(point(event.locationInWindow)) : nil
        inspectHit = nil
        if let hit, model.original || !model.canGrab(hit.0) {
            inspectHit = hit.0
            drag = renderer.camera.plan ? .pan : .orbit
            return
        }
        drag = StudioDrag.begin(primary: primary, shift: shift, clicks: event.clickCount,
                                original: model.original, camera: renderer.camera,
                                hit: { hit },
                                activate: model.onActivate)
        if case let .place(grab) = drag {
            renderer.selected = grab.id
            model.onSelect(grab.id)
        }
        sceneChanged()
    }

    override func mouseDragged(with event: NSEvent) {
        if placementPress != nil {previewPlacement(at:event.locationInWindow); return}
        guard let renderer, let drag, event.buttonNumber == activeButton else { return }
        let p = windowPoint(event)
        if !didDrag && simd_distance(p, start) < 2 { return }
        didDrag = true
        let delta = p - last
        last = p
        switch drag {
        case let .place(grab):
            model?.onMove(grab.id, grab.center(after: p - start), false)
        case .orbit:
            renderer.camera.yaw -= delta.x * 0.008
            renderer.camera.elevation = min(1.56, max(0.16, renderer.camera.elevation - delta.y * 0.008))
        case .pan:
            renderer.camera.pan(delta)
        }
        sceneChanged()
    }

    override func mouseUp(with event: NSEvent) {
        if let id = placementPress {
            placementPress = nil
            if id == model?.pending?.id {dropFurniture(id,at:event.locationInWindow)}
            return
        }
        guard let renderer, let drag, event.buttonNumber == activeButton else { return }
        self.drag = nil
        gapOverlay.isHidden = true
        if case let .place(grab) = drag {
            if didDrag { model?.onMove(grab.id, grab.center(after: windowPoint(event) - start), true) }
        } else if !didDrag && canDeselect && !event.modifierFlags.contains(.shift) {
            renderer.selected = inspectHit
            model?.onSelect(inspectHit)
        }
        sceneChanged()
    }

    override func cancelOperation(_ sender: Any?) {
        if case let .place(grab) = drag, didDrag { model?.onMove(grab.id, grab.origin, true) }
        drag = nil
        gapOverlay.isHidden = true
        sceneChanged()
    }

    override func rightMouseDown(with event: NSEvent) { mouseDown(with: event) }
    override func rightMouseDragged(with event: NSEvent) { mouseDragged(with: event) }
    override func rightMouseUp(with event: NSEvent) { mouseUp(with: event) }
    override func otherMouseDown(with event: NSEvent) { mouseDown(with: event) }
    override func otherMouseDragged(with event: NSEvent) { mouseDragged(with: event) }
    override func otherMouseUp(with event: NSEvent) { mouseUp(with: event) }

    override func magnify(with event: NSEvent) {
        guard drag == nil else { return }
        renderer?.camera.zoom(at: point(event.locationInWindow), factor: 1 + Float(event.magnification))
        if model?.pending != nil {previewPlacement(at:event.locationInWindow)}
        sceneChanged()
    }

    override func scrollWheel(with event: NSEvent) {
        guard drag == nil else { return }
        let amount = Float(event.scrollingDeltaY) * (event.hasPreciseScrollingDeltas ? 0.009 : 0.115)
        renderer?.camera.zoom(at: point(event.locationInWindow), factor: exp(min(1, max(-1, amount))))
        if model?.pending != nil {previewPlacement(at:event.locationInWindow)}
        sceneChanged()
    }

    private func acceptsDrop(at location:NSPoint) -> Bool {
        let local = convert(location,from:nil)
        // visibleRect may extend under the inspector on a non-clipping NSView.
        return bounds.contains(local) && visibleRect.contains(local) &&
            (window?.contentLayoutRect.contains(location) ?? false)
    }

    func dropCorners(for item:Furnishing, at location:NSPoint) -> [CGPoint]? {
        guard let renderer, !item.isFixed, acceptsDrop(at:location) else {return nil}
        refreshCameraSize()
        let camera = renderer.camera
        let center = camera.floorPoint(point(location))
        let x = item.width / 200, z = item.depth / 200
        let offsets: [SIMD2<Float>] = [[-x,-z],[x,-z],[x,z],[-x,z]]
        return offsets.map { offset in
            let p = center + offset
            let screen = camera.project([p.x,camera.floor,p.y])
            return CGPoint(x:CGFloat(screen.x),y:CGFloat(screen.y))
        }
    }

    func dropFurniture(_ id: UUID, at location: NSPoint) {
        guard let renderer, let model, acceptsDrop(at:location) else {return}
        refreshCameraSize()
        model.onDrop(id.uuidString,renderer.camera.floorPoint(point(location)))
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard renderer != nil, sender.draggingPasteboard.availableType(from: [.string]) != nil else { return [] }
        return .copy
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard acceptsDrop(at:sender.draggingLocation), let renderer, let model, let id = sender.draggingPasteboard.string(forType: .string) else { return false }
        model.onDrop(id, renderer.camera.floorPoint(point(sender.draggingLocation)))
        return true
    }
}
