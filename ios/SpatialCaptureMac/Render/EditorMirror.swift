import AppKit
import ImageIO
import Metal
import UniformTypeIdentifiers

/// A panel can only move the viewport. There are no file, project, keyboard
/// or object operations in its protocol. Coordinates are relative to the image.
struct MirrorInput {
    enum Action: String { case read, orbit, pan, zoom, fit, plan, spatial }
    let revision: UInt64
    let action: Action
    let x, y, zoom: Float

    init?(_ line: String) {
        let words = line.split(separator: " ")
        guard words.count == 5, let revision = UInt64(words[0]),
              let action = Action(rawValue: String(words[1])),
              let x = Float(words[2]), let y = Float(words[3]), let zoom = Float(words[4]),
              abs(x) <= 1, abs(y) <= 1, abs(zoom) <= 1 else { return nil }
        self.revision = revision
        self.action = action
        self.x = x
        self.y = y
        self.zoom = zoom
    }

    func apply(to camera: inout StudioCamera) {
        switch action {
        case .orbit where !camera.plan:
            camera.yaw -= x * 6
            camera.elevation = min(1.56, max(0.16, camera.elevation + y * 4))
        case .orbit, .pan:
            camera.pan(SIMD2(x,-y) * camera.size)
        case .zoom:
            camera.zoom(at: camera.size * 0.5, factor: exp(zoom))
        case .fit:
            camera.offset = .zero
            camera.gestureZoom = 1
            camera.yaw = StudioCamera().yaw
            camera.elevation = StudioCamera().elevation
        case .plan, .spatial:
            camera.plan = action == .plan
        case .read: break
        }
    }
}

@MainActor final class EditorMirror {
    weak var view: StudioView?
    private weak var owner: Studio?
    private var server: BrowserPreview?
    private var grant: MCPAccess.MirrorGrant?
    private var space: UUID?
    private var session = UUID()
    private var expiry = ContinuousClock.now
    private var rendering = false
    private var lastRequest = ContinuousClock.now
    private var lastFrame = ContinuousClock.now - .seconds(1)

    private var matchesEditor: Bool {
        guard let space, let view, view.window != nil else { return false }
        return space == owner?.index.selected && space == view.spaceID && .now < expiry
    }

    func checkSession() {
        guard server != nil else { return }
        if !matchesEditor || grant?.active != true { stop() }
        else if lastRequest.duration(to: .now) > .seconds(2) { view?.renderer?.releaseMirror() }
    }

    func stop() {
        session = UUID()
        server?.stop()
        server = nil
        grant = nil
        owner = nil
        space = nil
        view?.renderer?.releaseMirror()
    }

    func start(in studio: Studio, grant: MCPAccess.MirrorGrant) -> String {
        guard let id = studio.space?.id, !studio.busy, let view, view.window != nil,
              view.spaceID == id, view.renderer != nil, grant.active,
              let file = Bundle.main.url(forResource:"EditorMirror", withExtension:"html"),
              let html = try? String(contentsOf:file, encoding:.utf8) else { return "unavailable" }
        let page = Data(html.replacingOccurrences(of: "lang=\"en\"", with:"lang=\"\(L10n.language)\"").utf8)
        let token = UUID()
        guard let preview = try? BrowserPreview(page,
                                               allowed:{ grant.active }, frames:{ [weak self] command in
            await self?.frame(command, token:token)
        }), let url = preview.address() else { return "failed" }
        stop()
        owner = studio
        space = id
        server = preview
        self.grant = grant
        session = token
        expiry = .now + .seconds(900)
        return url
    }

    private func frame(_ command: String, token: UUID) async -> BrowserPreview.Frame? {
        guard session == token, matchesEditor, let input = MirrorInput(command),
              let view, let renderer = view.renderer, let studio = owner else { return nil }
        lastRequest = .now
        let idle = BrowserPreview.Frame(revision:input.revision, jpeg:nil, plan:renderer.camera.plan)
        guard !rendering else { return idle }
        let cameraInput = input.action != .read && !view.isDragging
        if cameraInput {
            input.apply(to:&renderer.camera)
            if input.action == .fit { studio.zoom = 1; renderer.camera.zoom = 1 }
            if input.action == .plan || input.action == .spatial { studio.plan = renderer.camera.plan }
            view.sceneChanged()
        }
        // The low bit requests one final sharp frame once movement stops.
        let changed = input.revision >> 1 != view.revision
        let elapsed = lastFrame.duration(to:.now)
        let draft = view.isDragging || (cameraInput && [.orbit,.pan,.zoom].contains(input.action))
            || (input.revision != 0 && changed && elapsed < .milliseconds(110))
        guard changed || (input.revision & 1 == 1 && !draft && elapsed >= .milliseconds(110)) else { return idle }
        let revision = (view.revision << 1) | (draft ? 1 : 0)
        let plan = renderer.camera.plan
        let aspect = max(0.25, min(4, view.bounds.width / max(1,view.bounds.height)))
        let side: CGFloat = draft ? 800 : 1600
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat:StudioRenderer.outputFormat,
            width:Int(min(side,side * aspect)), height:Int(min(side,side / aspect)), mipmapped:false)
        desc.storageMode = .shared
        desc.usage = .renderTarget
        guard let target = renderer.device.makeTexture(descriptor:desc),
              let work = try? renderer.draw(into:target, scale:max(1,Float(target.width)/900),
                                            moving:draft, mirror:true, reuseSurface:view.hasCurrentSurface)
        else { return nil }
        lastFrame = .now
        rendering = true
        defer { rendering = false }
        let jpeg = await Task.detached(priority:.userInitiated) {
            await work.completed()
            guard work.status == .completed else { return nil as Data? }
            return Self.encode(target, quality:draft ? 0.71 : 0.9)
        }.value
        guard token == session, matchesEditor, let jpeg else { return nil }
        return BrowserPreview.Frame(revision:revision, jpeg:jpeg, plan:plan)
    }

    nonisolated private static func encode(_ texture: MTLTexture, quality: Double) -> Data? {
        let width = texture.width, height = texture.height
        var bytes = Data(count:width*height*4)
        bytes.withUnsafeMutableBytes { buffer in
            texture.getBytes(buffer.baseAddress!, bytesPerRow:width*4,
                             from:MTLRegionMake2D(0,0,width,height), mipmapLevel:0)
        }
        let format = CGBitmapInfo.byteOrder32Little.union(CGBitmapInfo(rawValue:CGImageAlphaInfo.noneSkipFirst.rawValue))
        let data = NSMutableData()
        guard let provider = CGDataProvider(data:bytes as CFData), let space = CGColorSpace(name:CGColorSpace.sRGB),
              let image = CGImage(width:width,height:height,bitsPerComponent:8,bitsPerPixel:32,
                                  bytesPerRow:width*4,space:space,bitmapInfo:format,provider:provider,
                                  decode:nil,shouldInterpolate:true,intent:.defaultIntent),
              let dest = CGImageDestinationCreateWithData(data,UTType.jpeg.identifier as CFString,1,nil)
        else { return nil }
        CGImageDestinationAddImage(dest,image,[kCGImageDestinationLossyCompressionQuality:quality] as CFDictionary)
        return CGImageDestinationFinalize(dest) ? data as Data : nil
    }
}
