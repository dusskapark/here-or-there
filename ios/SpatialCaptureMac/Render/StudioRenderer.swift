import MetalKit
import simd

enum StudioFailure: LocalizedError {
    case unavailable, shader, resources, invalidGeometry, render
    var errorDescription: String? {
        switch self {
        case .unavailable: return L10n.text("이 기기에서 Metal 그래픽 장치를 사용할 수 없습니다.")
        case .shader: return L10n.text("Metal 셰이더를 불러올 수 없습니다.")
        case .resources: return L10n.text("그래픽 메모리가 부족합니다. 창 크기나 이미지 해상도를 줄여 주세요.")
        case .invalidGeometry: return L10n.text("모델의 면이나 정점 정보가 올바르지 않습니다.")
        case .render: return L10n.text("3D 화면을 그릴 수 없습니다.")
        }
    }
}

enum StudioBackdrop: UInt32 {
    case light, graphite, transparent, showroom
}

private struct StudioFrame {
    var camera, shadow: simd_float4x4
    var right, up, eye, light, center, pixel: SIMD4<Float>
}

private struct StudioObject {
    var model, normal: simd_float4x4
    var accent, finish: SIMD4<Float>
}

private struct GeometryBuffers {
    let vertices, indices: MTLBuffer
    let bounds: StudioBounds
    let transparent: Bool

    init(_ mesh: SurfaceMesh, device: MTLDevice) throws {
        guard !mesh.vertices.isEmpty, !mesh.indices.isEmpty, mesh.indices.count.isMultiple(of: 3),
              mesh.indices.allSatisfy({ $0 < mesh.vertices.count }) else { throw StudioFailure.invalidGeometry }
        var box = StudioBounds()
        var glass = true
        for v in mesh.vertices {
            guard v.position.x.isFinite, v.position.y.isFinite, v.position.z.isFinite else {
                throw StudioFailure.invalidGeometry
            }
            box.include(v.position)
            if v.color.w >= 0.999 { glass = false }
        }
        guard let vb = device.makeBuffer(bytes: mesh.vertices,
                                         length: mesh.vertices.count * MemoryLayout<SurfaceVertex>.stride),
              let ib = device.makeBuffer(bytes: mesh.indices, length: mesh.indices.count * MemoryLayout<UInt32>.stride)
        else { throw StudioFailure.resources }
        vertices = vb
        indices = ib
        bounds = box
        transparent = glass
    }
}

private struct RenderPart {
    let mesh: SurfaceMesh
    let gpu: GeometryBuffers
    let id: UUID?
    let transform: simd_float4x4
    let bounds: StudioBounds
}

private struct Attachments {
    let color, geometry, depth: MTLTexture
    let multisample: [MTLTexture]

    init(device: MTLDevice, width: Int, height: Int, samples: Int) throws {
        func make(_ format: MTLPixelFormat, _ count: Int, _ transient: Bool) throws -> MTLTexture {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: width, height: height,
                                                              mipmapped: false)
            d.textureType = count > 1 ? .type2DMultisample : .type2D
            d.sampleCount = count
            d.storageMode = transient && device.supportsFamily(.apple1) ? .memoryless : .private
            d.usage = transient ? [.renderTarget] : [.renderTarget, .shaderRead]
            guard let texture = device.makeTexture(descriptor: d) else { throw StudioFailure.resources }
            return texture
        }
        color = try make(.rgba16Float, 1, false)
        geometry = try make(.rgba16Float, 1, false)
        depth = try make(.depth32Float, samples, true)
        multisample = samples == 1 ? [] : try [make(.rgba16Float, samples, true), make(.rgba16Float, samples, true)]
    }

    func surfacePass() -> MTLRenderPassDescriptor {
        let pass = MTLRenderPassDescriptor()
        for (i, texture) in [color, geometry].enumerated() {
            let a = pass.colorAttachments[i]!
            a.loadAction = .clear
            a.clearColor = MTLClearColorMake(0, 0, i == 1 ? 1000 : 0, 0)
            if multisample.isEmpty {
                a.texture = texture
                a.storeAction = .store
            } else {
                a.texture = multisample[i]
                a.resolveTexture = texture
                a.storeAction = .multisampleResolve
            }
        }
        pass.depthAttachment.texture = depth
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.storeAction = .dontCare
        pass.depthAttachment.clearDepth = 1
        return pass
    }
}

final class StudioRenderer {
    static let outputFormat: MTLPixelFormat = .bgra8Unorm_srgb
    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let samples: Int
    private let shadowTexture: MTLTexture
    private let shadowState, opaqueState, glassState, compositeState: MTLRenderPipelineState
    private let writeDepth, testDepth: MTLDepthStencilState
    private var cache: [UUID: GeometryBuffers] = [:]
    private var parts: [RenderPart] = []
    private var attachments: Attachments?
    private var mirrorAttachments: Attachments?
    func releaseMirror() { mirrorAttachments = nil }
    private var needsShadow = true
    var camera = StudioCamera()
    var backdrop: StudioBackdrop = .light
    var selected: UUID?
    var warnings = Set<UUID>()

    init(device: MTLDevice, library: MTLLibrary? = nil) throws {
        self.device = device
        guard let queue = device.makeCommandQueue() else { throw StudioFailure.unavailable }
        self.queue = queue
        guard let library = library ?? device.makeDefaultLibrary() else { throw StudioFailure.shader }
        let count = device.supportsTextureSampleCount(4) ? 4 : (device.supportsTextureSampleCount(2) ? 2 : 1)
        samples = count
        func pipeline(_ vertex: String, _ fragment: String? = nil, glass: Bool = false) throws -> MTLRenderPipelineState {
            let d = MTLRenderPipelineDescriptor()
            d.label = vertex
            guard let function = library.makeFunction(name: vertex) else { throw StudioFailure.shader }
            d.vertexFunction = function
            if let fragment {
                guard let function = library.makeFunction(name: fragment) else { throw StudioFailure.shader }
                d.fragmentFunction = function
            }
            if vertex == "studioScreen" {
                d.colorAttachments[0].pixelFormat = Self.outputFormat
            } else {
                d.depthAttachmentPixelFormat = .depth32Float
                if fragment != nil {
                    d.rasterSampleCount = count
                    d.colorAttachments[0].pixelFormat = .rgba16Float
                    d.colorAttachments[1].pixelFormat = .rgba16Float
                    if glass {
                        let color = d.colorAttachments[0]!
                        color.isBlendingEnabled = true
                        color.sourceRGBBlendFactor = .sourceAlpha
                        color.destinationRGBBlendFactor = .oneMinusSourceAlpha
                        color.sourceAlphaBlendFactor = .one
                        color.destinationAlphaBlendFactor = .oneMinusSourceAlpha
                        d.colorAttachments[1].writeMask = []
                    }
                }
            }
            return try device.makeRenderPipelineState(descriptor: d)
        }
        shadowState = try pipeline("studioShadow")
        opaqueState = try pipeline("studioVertex", "studioShade")
        glassState = try pipeline("studioVertex", "studioShade", glass: true)
        compositeState = try pipeline("studioScreen", "studioComposite")
        let z = MTLDepthStencilDescriptor()
        z.depthCompareFunction = .lessEqual
        z.isDepthWriteEnabled = true
        guard let write = device.makeDepthStencilState(descriptor: z) else { throw StudioFailure.resources }
        writeDepth = write
        z.isDepthWriteEnabled = false
        guard let test = device.makeDepthStencilState(descriptor: z) else { throw StudioFailure.resources }
        testDepth = test
        let shadow = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .depth32Float, width: 2048,
                                                              height: 2048, mipmapped: false)
        shadow.usage = [.shaderRead, .renderTarget]
        shadow.storageMode = .private
        guard let texture = device.makeTexture(descriptor: shadow) else { throw StudioFailure.resources }
        shadowTexture = texture
    }

    @discardableResult func update(_ parts: [DrawPart], refit: Bool) throws -> Bool {
        var fresh: [UUID: GeometryBuffers] = [:]
        var list = [RenderPart]()
        var bounds = StudioBounds()
        for part in parts where !part.mesh.indices.isEmpty {
            let key = part.mesh.id
            let buffers: GeometryBuffers
            if let previous = fresh[key] ?? cache[key] { buffers = previous }
            else { buffers = try GeometryBuffers(part.mesh, device: device) }
            fresh[key] = buffers
            let world = buffers.bounds.applying(part.transform)
            if part.placementID == nil {
                bounds.include(world.low)
                bounds.include(world.high)
            }
            list.append(RenderPart(mesh: part.mesh, gpu: buffers, id: part.placementID,
                                   transform: part.transform, bounds: world))
        }
        let changed = refit || list.count != self.parts.count || zip(list, self.parts).contains {
            $0.mesh.id != $1.mesh.id || $0.id != $1.id || !simd_equal($0.transform, $1.transform)
        }
        needsShadow = needsShadow || changed
        if refit || self.parts.isEmpty {
            if bounds.valid { camera.bounds = bounds }
            else { camera.bounds = StudioCamera().bounds }
            camera.editorMode = backdrop == .graphite
            camera.editorFraming = nil
            if camera.editorMode && bounds.valid {
                let initial = StudioCamera()
                var frame = StudioBounds()
                for part in list where part.id == nil {
                    for vertex in part.mesh.vertices {
                        let point = part.transform * SIMD4(vertex.position, 1)
                        let delta = SIMD3(point.x, point.y, point.z) - bounds.center
                        frame.include([dot(delta, initial.right), dot(delta, initial.up), 0])
                    }
                }
                camera.editorFraming = frame
            }
            needsShadow = true
        }
        cache = fresh
        self.parts = list
        return changed
    }

    func reveal(_ id: UUID) {
        guard let part = parts.first(where:{$0.id == id}), part.bounds.valid else {return}
        camera.reveal(part.bounds.center)
    }

    #if os(macOS)
    func frameComparison(_ id: UUID) {
        guard let target = parts.first(where:{$0.id == id}), target.bounds.valid else {return}
        let bounds = target.bounds
        // Try the current side first. A nearby wall can hide a small chair
        // even when the whole room and its selection outline are visible.
        if !camera.plan {
            let start = camera.yaw
            camera.elevation = max(camera.elevation,1.08)
            var probe = bounds.center
            probe.y -= bounds.size.y * 0.24
            for turn in [Float(0),1,-1,2] {
                camera.yaw = start + turn * .pi / 2
                let ray = StudioRay(origin:probe,direction:camera.eye)
                let blocked = parts.contains {part in
                    guard part.id != id, !part.gpu.transparent, ray.crosses(part.bounds) else {return false}
                    return ray.local(part.transform.inverse).firstIntersection(with:part.mesh,before:camera.extent) != nil
                }
                if !blocked {break}
                camera.yaw = start
            }
        }
        camera.gestureZoom = 1
        camera.frameDetail(bounds)
        camera.offset += bounds.center - camera.center
    }
    #endif

    func nearestGap(for id: UUID) -> FurnitureGap? {
        let footprints = parts.compactMap { part -> DragFootprint? in
            guard let key = part.id else { return nil }
            return DragFootprint(id: key, local: part.gpu.bounds, transform: part.transform)
        }
        guard let active = footprints.first(where: { $0.id == id }) else { return nil }
        return active.nearest(in: footprints) { gap in
            // Exclude paths through walls or fixed cabinets in another room.
            let ray = StudioRay(origin: gap.from, direction: normalize(gap.to - gap.from))
            return parts.contains { obstacle in
                guard obstacle.id == nil, ray.crosses(obstacle.bounds) else { return false }
                let local = ray.local(obstacle.transform.inverse)
                return local.firstIntersection(with: obstacle.mesh, before: gap.metres) != nil
            }
        }
    }

    /// Resolve a distance marker against actual triangles, including the height of furniture.
    func surfacePoint(_ point: SIMD2<Float>) -> SIMD3<Float>? {
        let ray = camera.ray(point)
        var nearest: Float = .infinity
        for part in parts where ray.crosses(part.bounds) {
            let local = ray.local(part.transform.inverse)
            if let t = local.firstIntersection(with:part.mesh,before:nearest) {nearest = t}
        }
        return nearest.isFinite ? ray.origin + ray.direction * nearest : nil
    }

    func pick(_ point: SIMD2<Float>) -> (UUID, SIMD2<Float>)? {
        let ray = camera.ray(point)
        var result: (UUID, SIMD2<Float>)?
        var best: Float = .infinity
        for part in parts {
            guard let id = part.id, ray.crosses(part.bounds) else { continue }
            let local = ray.local(part.transform.inverse)
            if let t = local.firstIntersection(with: part.mesh, before: best) {
                best = t
                let c = part.transform.columns.3
                result = (id, SIMD2(c.x, c.z))
            }
        }
        // Only test static occluders after hitting a placement. Ignore glass and
        // allow near-coplanar floor faces (e.g. thin rugs).
        guard let result else { return nil }
        for part in parts where part.id == nil && !part.gpu.transparent && ray.crosses(part.bounds) {
            let local = ray.local(part.transform.inverse)
            if local.firstIntersection(with: part.mesh, before: best - 0.001) != nil { return nil }
        }
        return result
    }

    @discardableResult
    func draw(into output: MTLTexture, presenting drawable: CAMetalDrawable? = nil,
              scale: Float = 1, moving: Bool = false, mirror: Bool = false,
              reuseSurface: Bool = false) throws -> MTLCommandBuffer {
        let w = output.width, h = output.height
        // A visible editor already drew the scene. A smaller composite pass
        // can read its resolved textures on the same Metal command queue.
        // For an occluded editor keep separate targets, never resize its drawable.
        let reuse = mirror && reuseSurface && !needsShadow && attachments != nil
        var target = mirror && !reuse ? mirrorAttachments : attachments
        if !reuse && (target?.color.width != w || target?.color.height != h) {
            target = try Attachments(device: device, width: w, height: h, samples: samples)
            if mirror { mirrorAttachments = target } else { attachments = target }
        }
        guard let work = queue.makeCommandBuffer(), let attachments = target else { throw StudioFailure.resources }
        let sun = normalize(SIMD3<Float>(0.43, 1, -0.35))
        let side = normalize(cross(SIMD3<Float>(0,1,0), sun))
        let span = camera.extent * 1.35
        let lightCamera = StudioCamera.projection(center: camera.bounds.center, right: side,
            up: cross(sun, side), eye: sun, span: [span,span], depth: span * 2)
        let catcher = min(camera.bounds.low.y, camera.floor) - 0.012
        var frame = StudioFrame(camera: camera.projection, shadow: lightCamera,
            right: SIMD4(camera.right, camera.span.x), up: SIMD4(camera.up, camera.span.y),
            eye: SIMD4(camera.eye, camera.extent*6), light: SIMD4(sun, span),
            center: SIMD4(camera.center, catcher),
            pixel: [1/Float(w), 1/Float(h), max(1.2, 1.25*scale), moving ? 1 : 0])
        var ink: SIMD4<Float> = selected.map(warnings.contains) == true ? [1,0.168,0.022,1] : [0.018,0.205,0.94,1]
        if selected == nil { ink.w = 0 }

        func submit(_ part: RenderPart, _ pass: MTLRenderCommandEncoder, shadow: Bool) {
            let finish: Float = switch part.mesh.name {
            case "room_base": 1
            case "wood_thumbnail": 2
            default: 0
            }
            var object = StudioObject(model: part.transform, normal: part.transform.inverse.transpose,
                                     accent: part.id == selected ? ink : .zero,
                                     finish: [finish, 0, 0, 0])
            pass.setVertexBuffer(part.gpu.vertices, offset: 0, index: 0)
            pass.setVertexBytes(&object, length: MemoryLayout<StudioObject>.stride, index: 2)
            if !shadow { pass.setFragmentBytes(&object, length: MemoryLayout<StudioObject>.stride, index: 2) }
            pass.drawIndexedPrimitives(type: .triangle, indexCount: part.mesh.indices.count,
                                       indexType: .uint32, indexBuffer: part.gpu.indices, indexBufferOffset: 0)
        }

        if needsShadow {
            let d = MTLRenderPassDescriptor()
            d.depthAttachment.texture = shadowTexture
            d.depthAttachment.loadAction = .clear
            d.depthAttachment.storeAction = .store
            d.depthAttachment.clearDepth = 1
            guard let shadow = work.makeRenderCommandEncoder(descriptor: d) else { throw StudioFailure.render }
            shadow.label = "Key light"
            shadow.setRenderPipelineState(shadowState)
            shadow.setDepthStencilState(writeDepth)
            shadow.setDepthBias(0.0001, slopeScale: 1.2, clamp: 0.001)
            shadow.setVertexBytes(&frame, length: MemoryLayout<StudioFrame>.stride, index: 1)
            for part in parts where !part.gpu.transparent { submit(part, shadow, shadow: true) }
            shadow.endEncoding()
        }

        if !reuse {
            guard let lit = work.makeRenderCommandEncoder(descriptor: attachments.surfacePass())
            else { throw StudioFailure.render }
            lit.label = "Lit surfaces"
            lit.setRenderPipelineState(opaqueState)
            lit.setDepthStencilState(writeDepth)
            lit.setVertexBytes(&frame, length: MemoryLayout<StudioFrame>.stride, index: 1)
            lit.setFragmentBytes(&frame, length: MemoryLayout<StudioFrame>.stride, index: 1)
            lit.setFragmentTexture(shadowTexture, index: 0)
            for part in parts where !part.gpu.transparent { submit(part, lit, shadow: false) }
            let glass = parts.filter { $0.gpu.transparent }.sorted {
                dot($0.bounds.center, camera.eye) < dot($1.bounds.center, camera.eye)
            }
            if !glass.isEmpty {
                lit.setRenderPipelineState(glassState)
                lit.setDepthStencilState(testDepth)
                for part in glass { submit(part, lit, shadow: false) }
            }
            lit.endEncoding()
        }

        let d = MTLRenderPassDescriptor()
        d.colorAttachments[0].texture = output
        d.colorAttachments[0].loadAction = .dontCare
        d.colorAttachments[0].storeAction = .store
        guard let finish = work.makeRenderCommandEncoder(descriptor: d) else { throw StudioFailure.render }
        finish.label = "Contact shadows and selection"
        finish.setRenderPipelineState(compositeState)
        finish.setFragmentBytes(&frame, length: MemoryLayout<StudioFrame>.stride, index: 1)
        finish.setFragmentBytes(&ink, length: MemoryLayout<SIMD4<Float>>.stride, index: 3)
        var background = backdrop.rawValue
        finish.setFragmentBytes(&background, length: MemoryLayout<UInt32>.stride, index: 4)
        finish.setFragmentTexture(attachments.color, index: 0)
        finish.setFragmentTexture(attachments.geometry, index: 1)
        finish.setFragmentTexture(shadowTexture, index: 2)
        finish.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        finish.endEncoding()
        if let drawable { work.present(drawable) }
        work.commit()
        needsShadow = false
        return work
    }
}
