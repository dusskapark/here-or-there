import ARKit
import CoreImage
import ImageIO
import UniformTypeIdentifiers

/// Integer window in raw (top-left origin, landscape) pixels. Optical 0.5× and 1×
/// both retain the whole sensor. A 2× crop has no resampling or fictitious resolution gain.
struct SensorCrop {
    let x: Int, y: Int, width: Int, height: Int

    init(width fullWidth: Int, height fullHeight: Int, zoom: CGFloat) {
        width = zoom == 2 ? max(1, fullWidth / 2) : fullWidth
        height = zoom == 2 ? max(1, fullHeight / 2) : fullHeight
        x = (fullWidth - width) / 2
        y = (fullHeight - height) / 2
    }

    func image(_ source: CIImage) -> CIImage {
        // CIImage locates its origin at bottom left. Rebase so the thumbnail rotates around (0,0).
        let rect = CGRect(x: CGFloat(x), y: source.extent.height - CGFloat(y + height),
                          width: CGFloat(width), height: CGFloat(height))
        return source.cropped(to: rect).transformed(by: .init(translationX: -rect.minX, y: -rect.minY))
    }

    func intrinsics(_ k: simd_float3x3, from reference: CGSize, to raw: CGSize) -> [Float] {
        let sx = Float(raw.width / reference.width)
        let sy = Float(raw.height / reference.height)
        // First scale to the pre-crop image (e.g. a high-resolution still), then move
        // the principal point. The unchanged focal length is in retained sensor pixels.
        return [k.columns.0, k.columns.1, k.columns.2].flatMap { column in
            [column.x * sx - Float(x) * column.z,
             column.y * sy - Float(y) * column.z, column.z]
        }
    }
}

/// Single encoder keeps Core Image work off the UI thread and bounds transient memory.
actor FrameEncoder {
    private let context = CIContext(options: [.cacheIntermediates: false])

    func encode(_ frame: ARFrame, received: Date, manual: Bool, includeDepth: Bool,
                zoom: CGFloat = 1) -> SensorFrame? {
        autoreleasepool {
            let source = frame.capturedImage
            let width = CVPixelBufferGetWidth(source)
            let height = CVPixelBufferGetHeight(source)
            let crop = SensorCrop(width: width, height: height, zoom: zoom)
            guard let images = Self.jpegs(crop.image(CIImage(cvPixelBuffer: source)), context: context) else { return nil }

            var depth: Data?, confidence: Data?, depthWidth: Int?, depthHeight: Int?
            if includeDepth, let sameFrame = frame.sceneDepth {
                let map = sameFrame.depthMap
                let dw = CVPixelBufferGetWidth(map)
                let dh = CVPixelBufferGetHeight(map)
                let depthCrop = SensorCrop(width: dw, height: dh, zoom: zoom)
                // Ignore mismatched crops rather than attach depth from a different field of view.
                if abs(Double(dw)/Double(dh) - Double(width)/Double(height)) < 0.01,
                   CVPixelBufferGetPixelFormatType(map) == kCVPixelFormatType_DepthFloat32,
                   let packed = Self.packed(map, bytesPerSample: 4, crop: depthCrop) {
                    depth = packed
                    depthWidth = depthCrop.width
                    depthHeight = depthCrop.height
                    if let conf = sameFrame.confidenceMap,
                       CVPixelBufferGetWidth(conf) == dw, CVPixelBufferGetHeight(conf) == dh,
                       CVPixelBufferGetPixelFormatType(conf) == kCVPixelFormatType_OneComponent8 {
                        confidence = Self.packed(conf, bytesPerSample: 1, crop: depthCrop)
                    }
                }
            }

            let camera = frame.camera
            let tracking = camera.trackingState.label
            let quality = FrameAssessment.sample(source, zoom: zoom)?.warning
            let intrinsics = crop.intrinsics(camera.intrinsics, from: camera.imageResolution,
                                             to: CGSize(width: width, height: height))
            return SensorFrame(
                jpeg: images.full, thumbnail: images.thumbnail,
                date: received,
                timestamp: frame.timestamp, width: crop.width, height: crop.height,
                transform: tracking == "normal" ? camera.transform.packedColumns : nil,
                intrinsics: intrinsics, tracking: tracking,
                quality: tracking == "normal" ? quality : L10n.text("위치 미확정 · 같은 곳을 다시 촬영하세요"),
                depth: depth, confidence: confidence, depthWidth: depthWidth, depthHeight: depthHeight,
                orientation: Int(CGImagePropertyOrientation.right.rawValue), manual: manual
            )
        }
    }

    static func jpegs(_ image: CIImage, context: CIContext) -> (full: Data, thumbnail: Data)? {
        let scale = 320 / image.extent.width
        let preview = image.oriented(.right).transformed(by: .init(scaleX: scale, y: scale))
        guard let thumbnail = jpeg(preview, orientation: .up, quality: 0.78, context: context),
              let full = jpeg(image, orientation: .right, quality: 0.92, context: context) else { return nil }
        return (full, thumbnail)
    }

    private static func jpeg(_ image: CIImage, orientation: CGImagePropertyOrientation,
                             quality: Double, context: CIContext) -> Data? {
        let output = NSMutableData()
        guard let cg = context.createCGImage(image, from: image.extent.integral,
                                              format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)),
              let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil)
        else { return nil }
        let properties: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: quality,
                                           kCGImagePropertyOrientation: orientation.rawValue]
        CGImageDestinationAddImage(destination, cg, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return output as Data
    }

    /// AR depth is in meters. On iOS its Float32 samples are little endian, rows may be padded.
    static func packed(_ buffer: CVPixelBuffer, bytesPerSample: Int, crop: SensorCrop? = nil) -> Data? {
        guard !CVPixelBufferIsPlanar(buffer),
              CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let width = CVPixelBufferGetWidth(buffer)
        let height = CVPixelBufferGetHeight(buffer)
        let region = crop ?? SensorCrop(width: width, height: height, zoom: 1)
        let pitch = CVPixelBufferGetBytesPerRow(buffer)
        guard let input = CVPixelBufferGetBaseAddress(buffer), bytesPerSample == 4 || bytesPerSample == 1,
              region.x >= 0, region.y >= 0, region.width > 0, region.height > 0,
              region.x + region.width <= width, region.y + region.height <= height,
              pitch >= width * bytesPerSample else { return nil }
        let row = region.width * bytesPerSample
        var output = Data(capacity: region.height * row)
        for y in region.y..<(region.y + region.height) {
            let offset = y * pitch + region.x * bytesPerSample
            output.append(input.advanced(by: offset).assumingMemoryBound(to: UInt8.self), count: row)
        }
        return output
    }
}

extension ARCamera.TrackingState {
    var label: String {
        switch self {
        case .normal: return "normal"
        case .limited: return "limited"
        case .notAvailable: return "unavailable"
        @unknown default: return "unavailable"
        }
    }
}
