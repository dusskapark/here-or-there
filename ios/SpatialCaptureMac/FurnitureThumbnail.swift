import SwiftUI
import Metal
import simd

struct FurnitureThumbnail: View {
    let item: Furnishing
    @State private var image: CGImage?
    @State private var renderedKey: String?

    var body: some View {
        let product = FurniturePreviews.displayItem(item)
        let key = FurniturePreviews.key(product)
        ZStack {
            if renderedKey == key, let image {
                Image(decorative: image, scale: 2)
                    .resizable().interpolation(.high).scaledToFit()
                    .shadow(color: .black.opacity(0.30), radius: 2.5, y: 2)
            } else {
                Image(systemName: item.icon)
                    .font(.title2)
                    .foregroundStyle(.secondary)
            }
        }
        .aspectRatio(76.0/62, contentMode: .fit)
        .accessibilityHidden(true)
        .task(id: key) {
            let picture = await FurniturePreviews.shared.thumbnail(product)
            guard !Task.isCancelled else { return }
            image = picture
            renderedKey = key
        }
    }
}

/// All previews share a single offscreen GPU pipeline. Serial isolation keeps
/// snapshot readback off the UI thread and coalesces requests for the same model.
actor FurniturePreviews {
    static let shared = FurniturePreviews()
    private let images = NSCache<NSString, CGImage>()
    private lazy var renderer: StudioRenderer? = {
        guard let device = MTLCreateSystemDefaultDevice() else { return nil }
        return try? StudioRenderer(device: device)
    }()

    init() {
        images.countLimit = 192
        images.totalCostLimit = 16 * 1024 * 1024
    }

    static func displayItem(_ source: Furnishing) -> Furnishing {
        // RoomPlan supplies dimensions but no finish. Only substitute its
        // placeholder swatch; product and manually chosen colors win.
        var item = source
        if ["model","scan"].contains(item.source), item.color == "#84A0AC" {
            switch item.type {
            case "sofa", "bed": item.color = "#EBDCC9"
            case "desk", "table": item.color = "#D49E66"
            case "chair": item.color = "#44454A"
            case "shelf", "cabinet", "wardrobe", "appliance": item.color = "#E9E7DF"
            default: break
            }
        }
        return item
    }

    // The mesh varies with shelf and table styles, but not a room, ID or owner.
    static func key(_ item: Furnishing) -> String {
        let name = item.name.lowercased()
        let variant = name.contains("grid shelf") ? "grid" : name.contains("two-tier") ? "tier" : ""
        return "\(item.type)|\(variant)|\(item.width)|\(item.depth)|\(item.height)|\(item.color)"
    }

    func thumbnail(_ product: Furnishing) -> CGImage? {
        let key = Self.key(product) as NSString
        if let image = images.object(forKey: key) { return image }
        guard !Task.isCancelled, let renderer else { return nil }
        let image = autoreleasepool { try? Self.render(product, renderer: renderer) }
        if let image {
            images.setObject(image, forKey: key, cost: image.height * image.bytesPerRow)
        }
        return image
    }

    static func render(_ item: Furnishing, renderer: StudioRenderer) throws -> CGImage? {
        var mesh = SceneGeometry.furniture(item)
        guard !mesh.vertices.isEmpty, item.height > 0 else { return nil }
        let tint = mesh.vertices[0].color
        let wood = (item.type == "table" || item.type == "desk") && tint.x > tint.z * 1.7
        mesh.name = wood ? "wood_thumbnail" : "thumbnail"
        // Broad warm fill and a soft edge light keep dark finishes legible on graphite.
        for i in mesh.vertices.indices {
            let vertex = mesh.vertices[i], n = vertex.normal
            let height = vertex.position.y * 100 / item.height
            let exposure = 0.87 + 0.16 * height
            let fill = 0.026 + 0.047 * max(0, n.y) + 0.021 * abs(n.x)
            mesh.vertices[i].color = simd_min(SIMD4<Float>(repeating: 1),
                vertex.color * SIMD4(1.09*exposure,1.052*exposure,exposure,1) + SIMD4(fill,fill,fill,0))
        }

        renderer.backdrop = .transparent
        try renderer.update([DrawPart(mesh: mesh)], refit: true)
        var camera = StudioCamera(bounds: renderer.camera.bounds, size: [304,248])
        switch item.type {
        case "chair": (camera.yaw, camera.elevation) = (0.57, 0.36)
        case "shelf", "cabinet", "wardrobe": (camera.yaw, camera.elevation) = (-0.33, 0.17)
        case "bed", "rug": (camera.yaw, camera.elevation) = (-0.51, 0.57)
        default: (camera.yaw, camera.elevation) = (-0.49, 0.31)
        }
        // Fit the silhouette itself rather than an enclosing sphere. An empty
        // corner behind a chair should not consume precious sidebar space.
        let right = camera.right, up = camera.up
        var low = SIMD2<Float>(repeating: .infinity), high = -low
        for v in mesh.vertices {
            let p = v.position - camera.bounds.center
            let projected = SIMD2(dot(p,right), dot(p,up))
            low = simd_min(low, projected)
            high = simd_max(high, projected)
        }
        let extent = high-low, mid = (low+high)/2
        camera.zoom = min(0.94*camera.span.x/extent.x, 0.88*camera.span.y/extent.y)
        camera.offset = right * mid.x + up * (mid.y - 0.018*camera.span.y)
        renderer.camera = camera
        let output = try renderer.image(size: CGSize(width: 304, height: 248))
        guard let image = output.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        return finish(image, camera: camera)
    }

    // Bake a soft contact shadow into the 2x image at the projected floor centre.
    private static func finish(_ image: CGImage, camera: StudioCamera) -> CGImage {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let canvas = CGContext(data: nil, width: 152, height: 124, bitsPerComponent: 8, bytesPerRow: 0,
                                     space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let shadow = CGGradient(colorSpace: space, colorComponents: [0,0,0,0.55, 0,0,0,0],
                                      locations: [0,1], count: 2) else { return image }
        let p = camera.projection * SIMD4<Float>(0,0,0,1)
        let floor = camera.bounds.size * SIMD3<Float>(1,0,1)
        canvas.saveGState()
        canvas.translateBy(x: CGFloat(76*(1+p.x)), y: CGFloat(62*(1+p.y)))
        canvas.scaleBy(x: CGFloat(86*dot(simd_abs(camera.right),floor)/camera.span.x),
                       y: max(5,CGFloat(78*dot(simd_abs(camera.up),floor)/camera.span.y)))
        canvas.drawRadialGradient(shadow, startCenter: .zero, startRadius: 0, endCenter: .zero,
                                  endRadius: 1, options: [])
        canvas.restoreGState()
        canvas.interpolationQuality = .high
        canvas.draw(image, in: CGRect(x: 0, y: 0, width: 152, height: 124))
        return canvas.makeImage() ?? image
    }
}
