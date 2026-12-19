import Foundation

/// Library rows keep paths only. Shot and RoomPlan arrays belong to the detail view.
struct ProjectSummary: Identifiable, Hashable, Sendable {
    let id: UUID
    let name: String
    let updatedAt: Date
    let shotCount: Int
    let roomCount: Int
    let minutes: Int
    let isSampleLayout: Bool
    let hasReferencePlan: Bool
    let blueprint: String?
    let mirrored: Bool
    let rotation: Int
    let thumbnail: String?

    init(_ project: Project) {
        id = project.id
        name = project.name
        updatedAt = project.updatedAt
        shotCount = project.shots.count
        roomCount = project.rooms.count
        minutes = project.minutes
        isSampleLayout = project.isSampleLayout
        hasReferencePlan = project.hasReferencePlan
        blueprint = project.blueprint
        mirrored = project.mirrored
        rotation = project.rotation
        thumbnail = project.shots.last?.thumbnail
    }
}

/// Versioned manifest. Storage paths are relative to the archive root.
/// A new segment is required whenever a common world origin cannot be guaranteed.
struct Project: Codable, Identifiable, Sendable {
    // Keep unfamiliar role tags intact on a load/save round trip.
    struct Role: RawRepresentable, Equatable, Codable, Sendable {
        let rawValue: String
        static let sampleLayout = Role(rawValue: "sampleLayout")
        static let custom = Role(rawValue: "custom")
    }
    // The v1 archive sentinel is independent of the display language.
    static let unclassified = "미분류"
    static func roomLabel(_ name: String) -> String {
        name == unclassified ? L10n.text("미분류") : name
    }
    static let commonRooms = [L10n.text("현관"), L10n.text("거실"), L10n.text("주방"), L10n.text("침실"), L10n.text("욕실"), L10n.text("발코니")]

    /// A scene might only be identifiable as a bedroom, even when the plan lists two by name.
    var capturedRooms: [String] {
        var seen: Set<String> = []
        return shots.compactMap { seen.insert($0.room).inserted ? $0.room : nil }
    }

    var reviewRooms: [String] {
        rooms + capturedRooms.filter { !rooms.contains($0) }
    }

    static let sampleLayoutRooms = ["거실", "주방", "침실"]
    static var sampleLayout: Project {
        Project(name: "예제 공간", minutes: 10, mirrored: true, rooms: sampleLayoutRooms, role: .sampleLayout)
    }

    // Early v1 manifests used the name and room list to identify the sample.
    var role: Role?
    var resolvedRole: Role {
        if let role { return role }
        #if HOT_LOCAL_PROJECTS
        if LocalProject.matches(self) { return LocalProject.role }
        #endif
        return name == "예제 공간" && rooms == Self.sampleLayoutRooms ? .sampleLayout : .custom
    }

    var isSampleLayout: Bool {
        #if HOT_LOCAL_PROJECTS
        if resolvedRole == LocalProject.role { return true }
        #endif
        return resolvedRole == .sampleLayout
    }

    // Preserve legacy project identity for model linking, even in builds without the drawing.
    var hasReferencePlan: Bool {
        #if HOT_LOCAL_REFERENCE && !HOT_STORE
        resolvedRole == LocalProject.role
        #else
        false
        #endif
    }

    let schemaVersion: Int
    let conventions: [String: String]
    let id: UUID
    let createdAt: Date
    var updatedAt: Date
    // The original ISO 8601 encoder drops fractions of a second.
    var updatedEpoch: TimeInterval?
    // Rotated on permanent capture removal. Older in-memory snapshots cannot resurrect photos.
    var captureGeneration: UUID?
    var name: String
    var minutes: Int
    var rooms: [String]
    var blueprint: String?
    var mirrored: Bool
    var rotation = 0
    var shots: [CaptureShot] = []
    var roomPlans: [RoomPlanRecord] = []
    var notes: [String] = []

    init(name: String, minutes: Int, mirrored: Bool, rooms: [String], role: Role = .custom) {
        self.role = role
        schemaVersion = 1
        conventions = [
            "transform": "ARKit camera to world, 4x4 column-major, meters, +Y up, camera faces -Z",
            "segment": "independent world coordinates per segment UUID",
            "intrinsics": "3x3 column-major, native sensor pixels before EXIF rotation",
            "timestamp": "seconds since device boot",
            "depth": "meters, float32 little-endian, row-major, no padding",
            "confidence": "uint8, 0 low, 1 medium, 2 high, depth dimensions",
            "rotation": "blueprint clockwise degrees"
        ]
        id = UUID()
        createdAt = Date()
        updatedAt = createdAt
        self.name = name
        self.minutes = minutes
        self.mirrored = mirrored
        self.rooms = rooms
    }

    /// Export referenced assets only. Interrupted writes or replaced plans must not leak.
    var assetPaths: [String] {
        var files = [blueprint].compactMap { $0 }
        for shot in shots {
            files += [shot.photo, shot.thumbnail]
            if let path = shot.depth { files.append(path) }
            if let path = shot.confidence { files.append(path) }
        }
        return files + roomPlans.map(\.file)
    }
}

struct RoomPlanRecord: Codable, Identifiable, Sendable {
    let id: UUID
    let segment: UUID
    let date: Date
    let file: String
}

struct CaptureShot: Codable, Identifiable, Sendable {
    let id: UUID
    let segment: UUID
    let date: Date
    let timestamp: Double
    var room: String
    /// Older manifests contain no zoom. Their photos are uncropped 1× frames.
    let zoom: Double?
    var important: Bool
    let manual: Bool
    let quality: String?
    let tracking: String
    let photo: String
    let thumbnail: String
    let width: Int
    let height: Int
    let orientation: Int
    let transform: [Float]?
    let intrinsics: [Float]?
    let depth: String?
    let confidence: String?
    let depthWidth: Int?
    let depthHeight: Int?
    let device: String
    let thermalState: String

    init(_ frame: SensorFrame, room: String, segment: UUID, important: Bool) {
        let id = UUID()
        self.id = id
        self.segment = segment
        self.room = room
        zoom = frame.zoom
        self.important = important
        date = frame.date
        timestamp = frame.timestamp
        manual = frame.manual
        quality = frame.quality
        tracking = frame.tracking
        width = frame.width
        height = frame.height
        orientation = frame.orientation
        transform = frame.transform
        intrinsics = frame.intrinsics
        depthWidth = frame.depthWidth
        depthHeight = frame.depthHeight
        photo = "photos/\(id).jpg"
        thumbnail = "thumbnails/\(id).jpg"
        depth = frame.depth == nil ? nil : "depth/\(id).f32le"
        confidence = frame.confidence == nil ? nil : "confidence/\(id).u8"
        device = Self.hardwareModel
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: thermalState = "nominal"
        case .fair: thermalState = "fair"
        case .serious: thermalState = "serious"
        case .critical: thermalState = "critical"
        @unknown default: thermalState = "unknown"
        }
    }

    /// Hardware family only, never the user's device name or an identifier.
    private static let hardwareModel: String = {
        var system = utsname()
        uname(&system)
        return withUnsafeBytes(of: &system.machine) {
            String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self)
        }
    }()
}

extension Project {
    /// The first exposure often precedes the first confident room estimate.
    /// Do not cross a doorway-sized displacement, a named shot or a coordinate reset.
    @discardableResult
    mutating func resolveNearbyShots(in segment: UUID, name: String, at time: TimeInterval, pose: [Float]?) -> Bool {
        guard name != Self.unclassified, let pose, pose.count == 16 else { return false }
        var changed = false
        for i in shots.indices.reversed() {
            let shot = shots[i]
            guard shot.segment == segment, shot.room == Self.unclassified,
                  (0...4).contains(time - shot.timestamp),
                  let t = shot.transform, t.count == 16,
                  abs(t[13] - pose[13]) < 0.5, hypot(t[12] - pose[12], t[14] - pose[14]) < 0.85 else { break }
            shots[i].room = name
            changed = true
        }
        return changed
    }
}
