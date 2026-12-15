import Foundation

/// Camera-native pixels. Intrinsics are for these dimensions, before EXIF rotation.
struct SensorFrame: Sendable {
    let jpeg: Data
    let thumbnail: Data
    let date: Date
    let timestamp: Double
    let width: Int
    let height: Int
    let transform: [Float]?
    let intrinsics: [Float]?
    let tracking: String
    let quality: String?
    let depth: Data?
    let confidence: Data?
    let depthWidth: Int?
    let depthHeight: Int?
    let orientation: Int
    let manual: Bool
    var zoom: Double = 1
    var inferredRoom: String?
}

struct SensorStatus: Sendable {
    var guidance: String = L10n.text("카메라 준비 중")
    var tracking: String = "initializing"
    var transform: [Float]? = nil
    var walls: Int = 0
    var openings: Int = 0
    var depthActive: Bool = false
    var error: String? = nil
    var inferredRoom: String?
    var frameTime: TimeInterval?
}

enum CaptureZoom: Double, CaseIterable, Sendable {
    case ultra = 0.5
    case wide = 1
    case detail = 2

    var label: String {
        switch self {
        case .ultra: "0.5×"
        case .wide: "1×"
        case .detail: "2×"
        }
    }

    /// The ultra-wide field of view must come from a real lens, never a scaled-down preview.
    var crop: CGFloat { self == .detail ? 2 : 1 }
}
