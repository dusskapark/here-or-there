import Foundation
import simd

// Persisted dimensions are centimetres. World space is right-handed, +Y up, in metres.
enum FurnitureOwner: String, Codable, Sendable, CaseIterable {
    case mine, landlord
    var label: String { self == .mine ? L10n.text("내 가구") : L10n.text("집주인 가구") }
}

struct Furnishing: Identifiable, Codable, Equatable, Sendable {
    var id: UUID = UUID()
    var name: String
    var type: String
    var width, depth, height: Float
    var color: String = "#84A0AC"
    var source: String = "manual"
    var group: String = ""
    var confidence: String = ""
    var needsCheck: Bool = false
    var url: String = ""
    var article: String = ""
    var owner: FurnitureOwner?
    #if os(macOS)
    enum Mobility: String, Codable, Sendable, CaseIterable {case movable, fixed, builtIn}
    var mobility: Mobility?
    var isFixed: Bool { mobility == .fixed || mobility == .builtIn }
    #endif
    // Normalized [left, bottom, back, right, top, front] in the item's local frame.
    var boxes: [[Float]]?
    var validBoxes: Bool {
        guard let boxes else { return true }
        guard (1...32).contains(boxes.count), boxes.allSatisfy({ box in
            box.count == 6 && box.allSatisfy { (0...1).contains($0) } &&
            (0..<3).allSatisfy { box[$0 + 3] - box[$0] >= 0.001 }
        }) else { return false }
        return (0..<3).allSatisfy { i in
            boxes.contains { $0[i] == 0 } && boxes.contains { $0[i+3] == 1 }
        }
    }
}

struct PlacedItem: Identifiable, Codable, Equatable, Sendable {
    var id: UUID = UUID()
    var item: Furnishing
    var x, z: Float
    var angle: Float = 0
    // Index in the immutable source GLB. Only the placement references the original shape.
    var modelIndex: Int?
    var elevation: Float?
}

struct MeasuredWall: Codable, Equatable, Sendable {
    var x, z, width, height, angle: Float
    var bottom: Float = 0
    var isWindow: Bool = false
}

struct MeasuredRoom: Identifiable, Codable, Equatable, Sendable {
    var id: UUID = UUID()
    var name: String
    var width, depth, height: Float
    var center: SIMD2<Float> = .zero
    var walls: [MeasuredWall] = []
    var floors: [[SIMD2<Float>]] = []
    var items: [Furnishing] = []
}

struct SurfaceVertex: Sendable {
    var position, normal: SIMD3<Float>
    var color: SIMD4<Float>
}

struct SurfaceMesh: Identifiable, Sendable {
    var id: UUID = UUID()
    var name: String
    var layer: String
    var vertices: [SurfaceVertex]
    var indices: [UInt32]
}

struct DrawPart: Sendable {
    var mesh: SurfaceMesh
    var transform: simd_float4x4 = matrix_identity_float4x4
    var placementID: UUID? = nil
}
