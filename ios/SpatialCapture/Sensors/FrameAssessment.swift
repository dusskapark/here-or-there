import ARKit
import CoreVideo
import simd

/// A fast proxy for exposure and high-frequency detail, not an absolute sharpness measurement.
struct FrameAssessment {
    let mean: Float
    let clipped: Float
    let edgeEnergy: Float

    var warning: String? {
        if mean < 36 { return L10n.text("어두움 · 노출 부족") }
        if clipped > 0.52 || mean > 230 { return L10n.text("밝은 영역이 너무 많아요") }
        if edgeEnergy < 1.8 { return L10n.text("윤곽이 흐려요") }
        return nil
    }

    static func sample(_ image: CVPixelBuffer, zoom: CGFloat = 1) -> FrameAssessment? {
        // ARKit usually supplies a bi-planar YCbCr buffer. Never interpret 10-bit/HDR as byte luma.
        let format = CVPixelBufferGetPixelFormatType(image)
        guard format == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange ||
                format == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
              CVPixelBufferGetPlaneCount(image) >= 1,
              CVPixelBufferLockBaseAddress(image, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddressOfPlane(image, 0) else { return nil }
        let bytes = base.assumingMemoryBound(to: UInt8.self)
        let width = CVPixelBufferGetWidthOfPlane(image, 0)
        let height = CVPixelBufferGetHeightOfPlane(image, 0)
        let pitch = CVPixelBufferGetBytesPerRowOfPlane(image, 0)
        guard width > 8, height > 8 else { return nil }

        var count = 0, clipped = 0, sum = 0, energy = 0
        let white = format == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange ? 233 : 249
        let delta = max(1, width / 1400)
        let crop = SensorCrop(width: width, height: height, zoom: zoom)
        for y in stride(from: crop.y + delta, to: crop.y + crop.height - delta, by: max(1, crop.height / 54)) {
            for x in stride(from: crop.x + delta, to: crop.x + crop.width - delta, by: max(1, crop.width / 80)) {
                let i = y * pitch + x
                let v = Int(bytes[i])
                let dx = Int(bytes[i - delta]) + Int(bytes[i + delta])
                let dy = Int(bytes[i - delta * pitch]) + Int(bytes[i + delta * pitch])
                energy += abs(4 * v - dx - dy)
                sum += v
                if v >= white { clipped += 1 }
                count += 1
            }
        }
        guard count > 0 else { return nil }
        return FrameAssessment(mean: Float(sum) / Float(count), clipped: Float(clipped) / Float(count),
                               edgeEnergy: Float(energy) / Float(count))
    }
}

struct CameraPose {
    let transform: simd_float4x4
    let timestamp: TimeInterval

    init(_ frame: ARFrame) {
        self.init(transform: frame.camera.transform, timestamp: frame.timestamp)
    }

    init(transform: simd_float4x4, timestamp: TimeInterval) {
        self.transform = transform
        self.timestamp = timestamp
    }

    private func movement(from other: Self) -> (meters: Float, angle: Float) {
        let distance = simd_distance(transform.columns.3, other.transform.columns.3)
        let cosine = simd_dot(transform.columns.2, other.transform.columns.2)
        return (distance, acos(min(1, max(-1, cosine))))
    }

    func movingQuickly(since other: Self?) -> Bool {
        guard let other else { return false }
        let elapsed = Float(timestamp - other.timestamp)
        guard elapsed > 0, elapsed < 0.8 else { return false }
        let motion = movement(from: other)
        return motion.angle > elapsed * 1.3 || motion.meters > elapsed * 1.35
    }

    func shouldSave(after other: Self?, depth: Bool, warm: Bool, zoom: CGFloat = 1) -> Bool {
        guard let other else { return true }
        guard timestamp - other.timestamp >= (warm ? 2.5 : 0.85) else { return false }
        let motion = movement(from: other)
        // Tighter overlap on non-LiDAR phones, where multi-view matches are especially important.
        let magnification = Float(max(1, zoom))
        return motion.meters >= (depth ? 0.42 : 0.30) / magnification ||
               motion.angle >= (depth ? 0.34 : 0.26) / magnification
    }
}

extension simd_float4x4 {
    var packedColumns: [Float] {
        let vectors = [columns.0, columns.1, columns.2, columns.3]
        return vectors.flatMap { [$0.x, $0.y, $0.z, $0.w] }
    }
}

/// Filter the visible text only. The raw assessment still gates each automatic exposure.
struct CaptureGuidanceFilter {
    private var candidate: String?
    private var start: TimeInterval = 0
    private var shown = ""

    mutating func display(_ issue: String?, at time: TimeInterval) -> String {
        if candidate != issue || time < start {
            candidate = issue
            start = time
            shown = ""
        } else if let issue, time - start >= 0.9 {
            shown = issue
        }
        return shown
    }
}
