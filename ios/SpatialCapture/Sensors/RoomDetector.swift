import ARKit
import CoreImage
import RoomPlan
import Vision
import simd

/// Scoped to one AR world origin. The room names are a vocabulary, never a route.
@MainActor
final class RoomDetector {
    private(set) var name: String?
    private var localizer: RoomLocalizer
    private let classifier = RoomImageClassifier()
    private var classifying = false
    private var lastAnalysis = -Double.infinity
    private var lastImage = -Double.infinity
    private var visual: (time: TimeInterval, position: SIMD3<Float>?, votes: RoomVotes)?
    private var generation = 0
    private let rooms: [String]
    private var previousBedroomHint: String?

    init(rooms: [String]) {
        self.rooms = rooms
        localizer = RoomLocalizer(rooms: rooms)
    }

    func switchLens() {
        generation &+= 1
        visual = nil
        previousBedroomHint = nil
        lastAnalysis = -Double.infinity
        lastImage = -Double.infinity
        localizer.interrupt()
        name = nil
    }

    func observe(frame: ARFrame, room: CapturedRoom?) {
        guard case .normal = frame.camera.trackingState else {
            switchLens()
            return
        }
        let t = frame.camera.transform.columns.3
        process(frame.capturedImage, time: frame.timestamp, position: SIMD3(t.x, t.y, t.z), room: room)
    }

    func observeSupplemental(_ buffer: CVPixelBuffer, timestamp: TimeInterval) {
        process(buffer, time: timestamp, position: nil, room: nil)
    }

    private func process(_ buffer: CVPixelBuffer, time: TimeInterval,
                         position: SIMD3<Float>?, room: CapturedRoom?) {
        guard time - lastAnalysis >= 0.22 else { return }
        lastAnalysis = time
        var votes = RoomVotes()
        if let room, let position { votes.observe(room, at: position) }
        // Consume each image result once. A single confident photo is not a streak.
        if let visual {
            self.visual = nil
            if (0...2).contains(time - visual.time) {
                switch (position, visual.position) {
                case let (.some(now), .some(then)) where simd_distance(now, then) < 0.85:
                    votes.merge(visual.votes)
                case (nil, nil): votes.merge(visual.votes)
                default: break
                }
            }
        }
        name = localizer.update(at: position, time: time, votes: votes)
        var bedroomHint: String?
        if name == L10n.text("침실"), rooms.contains("안방"), rooms.contains("작은방"), let room, let position {
            bedroomHint = BedroomHint.classify(room, at: position)
            if let bedroomHint, previousBedroomHint == bedroomHint { name = bedroomHint }
        }
        previousBedroomHint = bedroomHint

        let heat = ProcessInfo.processInfo.thermalState
        guard !classifying, heat != .serious, heat != .critical,
              time - lastImage >= (heat == .fair ? 1.8 : 0.85) else { return }
        lastImage = time
        classifying = true
        // Retain one image at most, never an ARFrame or a FIFO of camera frames.
        let image = CIImage(cvPixelBuffer: buffer)
        let lens = generation
        Task { [weak self, classifier] in
            let result = await classifier.classify(image)
            guard let self else { return }
            self.classifying = false
            if self.generation == lens { self.visual = (time, position, result) }
        }
    }
}

private actor RoomImageClassifier {
    private let request = VNClassifyImageRequest()

    func classify(_ image: CIImage) -> RoomVotes {
        autoreleasepool {
            let handler = VNImageRequestHandler(ciImage: image, orientation: .right)
            do {
                try handler.perform([request])
                let labels = (request.results ?? []).filter { $0.confidence >= 0.25 }
                return RoomVotes.image(labels.map { ($0.identifier, $0.confidence) })
            } catch { return RoomVotes() }
        }
    }
}

enum RoomPurpose: String, CaseIterable {
    case entrance = "현관", kitchen = "주방", dining = "식당", living = "거실"
    case bedroom = "침실", bathroom = "욕실", study = "서재", balcony = "발코니", laundry = "세탁실"

    private var aliases: [String] {
        switch self {
        case .entrance: return ["입구", "entry", "entrance", "foyer"]
        case .kitchen: return ["부엌", "kitchen"]
        case .dining: return ["다이닝", "다이닝룸", "dining", "diningroom"]
        case .living: return ["리빙룸", "living", "livingroom", "lounge"]
        case .bedroom: return ["안방", "작은방", "큰방", "침실", "bedroom", "masterbedroom"]
        case .bathroom: return ["화장실", "욕실", "bathroom", "toilet"]
        case .study: return ["서재", "작업실", "공부방", "office", "study"]
        case .balcony: return ["베란다", "발코니", "balcony"]
        case .laundry: return ["세탁실", "laundry"]
        }
    }

    func label(in rooms: [String]) -> String {
        let names = rooms.map { ($0, $0.lowercased().replacingOccurrences(of: " ", with: "")) }
        let matches = aliases + [rawValue]
        if let exact = names.first(where: { $0.1 == rawValue }) { return exact.0 }
        let candidates = names.filter { _, name in
            if self == .bedroom && RoomPurpose.bathroom.aliases.contains(where: name.contains) { return false }
            return matches.contains(where: name.contains)
        }
        if candidates.count == 1 { return candidates[0].0 }
        // A bed cannot distinguish the master from a second bedroom, nor a toilet two baths.
        return L10n.text(rawValue)
    }
}

struct RoomVotes: Sendable {
    private var scores: [RoomPurpose: Float] = [:]

    mutating func add(_ kind: RoomPurpose, _ weight: Float) {
        scores[kind] = max(scores[kind] ?? 0, weight)
    }

    mutating func merge(_ other: RoomVotes) {
        for (kind, score) in other.scores {
            let existing = scores[kind] ?? 0
            scores[kind] = max(existing, score) + min(existing, score) * 0.4
        }
    }

    var winner: RoomPurpose? {
        let ranked = scores.sorted { $0.value > $1.value }
        guard let best = ranked.first, best.value >= 0.52,
              best.value - (ranked.dropFirst().first?.value ?? 0) >= 0.12 else { return nil }
        return best.key
    }

    static func image(_ labels: [(String, Float)]) -> RoomVotes {
        var votes = RoomVotes()
        var door: Float = 0, shoes: Float = 0
        for (id, confidence) in labels {
            switch id {
            case "kitchen", "kitchen_room": votes.add(.kitchen, confidence)
            case "stove", "refrigerator", "kitchen_oven", "kitchen_sink", "dishwasher", "kitchen_countertop":
                votes.add(.kitchen, confidence * 0.8)
            case "living_room": votes.add(.living, confidence)
            case "sofa": votes.add(.living, confidence * 0.78)
            case "bedroom": votes.add(.bedroom, confidence)
            case "bed", "bedding": votes.add(.bedroom, confidence * 0.8)
            case "bathroom", "bathroom_room": votes.add(.bathroom, confidence)
            case "toilet_seat", "shower", "bathroom_faucet": votes.add(.bathroom, confidence * 0.8)
            case "balcony": votes.add(.balcony, confidence)
            case "dining_room": votes.add(.dining, confidence)
            case "laundry_machine": votes.add(.laundry, confidence * 0.7)
            case "desk": votes.add(.study, confidence * 0.65)
            case "door": door = confidence
            case "shoes", "sneaker": shoes = max(shoes, confidence)
            default: break
            }
        }
        // A door alone is just a doorway. Do not assume that the first frame is the entrance.
        if door > 0.45 && shoes > 0.4 { votes.add(.entrance, (door + shoes) * 0.6) }
        return votes
    }

    mutating func observe(_ room: CapturedRoom, at position: SIMD3<Float>) {
        let walls = room.walls.filter { $0.confidence != .low }
        func distance(to target: SIMD3<Float>) -> Float? {
            let delta = target - position
            let distance = hypot(delta.x, delta.z)
            guard distance < 3.6, abs(delta.y) < 2.2 else { return nil }
            // The same scan may contain several rooms. Reject evidence across a partition.
            for wall in walls {
                let origin = wall.transform.columns.3
                let axis = wall.transform.columns.0
                if Self.separated(position, target, center: SIMD2(origin.x, origin.z),
                                  axis: SIMD2(axis.x, axis.z), width: wall.dimensions.x) { return nil }
            }
            return distance
        }
        for section in room.sections {
            guard let d = distance(to: section.center) else { continue }
            let score: Float = 1.12 - d * 0.18
            switch section.label {
            case .kitchen: add(.kitchen, score)
            case .livingRoom: add(.living, score)
            case .bathroom: add(.bathroom, score)
            case .bedroom: add(.bedroom, score)
            case .diningRoom: add(.dining, score)
            default: break
            }
        }
        var fixtures = RoomVotes()
        for item in room.objects where item.confidence != .low {
            let t = item.transform.columns.3
            guard let d = distance(to: SIMD3(t.x, t.y, t.z)) else { continue }
            let score: Float = (item.confidence == .high ? 1 : 0.88) - d * 0.14
            switch item.category {
            case .oven, .stove, .refrigerator, .dishwasher: fixtures.add(.kitchen, score)
            case .bed: fixtures.add(.bedroom, score)
            case .toilet, .bathtub: fixtures.add(.bathroom, score)
            case .sofa: fixtures.add(.living, score)
            case .washerDryer: fixtures.add(.laundry, score * 0.85)
            case .table:
                switch item.attribute(of: TableType.self) {
                case .dining: fixtures.add(.dining, score * 0.85)
                case .coffee: fixtures.add(.living, score * 0.75)
                default: break
                }
            default: break
            }
        }
        merge(fixtures)
    }

    static func separated(_ a: SIMD3<Float>, _ b: SIMD3<Float>, center: SIMD2<Float>,
                          axis: SIMD2<Float>, width: Float) -> Bool {
        let start = SIMD2(a.x, a.z) - center
        let end = SIMD2(b.x, b.z) - center
        let normal = SIMD2(-axis.y, axis.x)
        let ds = simd_dot(start, normal), de = simd_dot(end, normal)
        guard ds * de < 0, abs(ds) > 0.08, abs(de) > 0.08 else { return false }
        let intersection = start + (end - start) * (ds / (ds - de))
        return abs(simd_dot(intersection, axis)) < width / 2
    }
}

struct RoomLocalizer {
    private let rooms: [String]
    private var current: RoomPurpose?
    private var lastConfirmed: SIMD3<Float>?
    private var confirmedAt = -Double.infinity
    private var pending: (kind: RoomPurpose, start: TimeInterval, latest: TimeInterval, count: Int)?
    private var anchors: [(position: SIMD3<Float>, kind: RoomPurpose)] = []

    init(rooms: [String]) { self.rooms = rooms }

    mutating func interrupt() {
        current = nil
        pending = nil
        lastConfirmed = nil
    }

    mutating func update(at position: SIMD3<Float>?, time: TimeInterval, votes: RoomVotes) -> String? {
        let moved: Float
        if let lastConfirmed, let position { moved = simd_distance(lastConfirmed, position) }
        else { moved = 0 }
        if moved > 1.6 || time - confirmedAt > 5 { current = nil }
        if let candidate = votes.winner {
            if candidate == current {
                pending = nil
                remember(candidate, at: position, time: time)
            } else {
                if var p = pending, p.kind == candidate, time - p.latest < 2.4 {
                    p.latest = time
                    p.count += 1
                    pending = p
                } else {
                    pending = (candidate, time, time, 1)
                }
                // A glance across an open kitchen should not relabel the entire living room.
                let switching = current != nil
                let dwell: Double = switching ? (moved < 0.65 ? 2.6 : 1.1) : 0.45
                if let p = pending, p.count >= (switching ? 3 : 2), time - p.start >= dwell {
                    remember(candidate, at: position, time: time)
                    pending = nil
                }
            }
        } else if current == nil, let position {
            // Reuse only independently confirmed anchors, never a trail of inferred locations.
            current = anchors.compactMap { anchor -> (Float, RoomPurpose)? in
                let distance = simd_distance(position, anchor.position)
                return distance < 0.65 ? (distance, anchor.kind) : nil
            }.min { $0.0 < $1.0 }?.1
        }
        return current?.label(in: rooms)
    }

    private mutating func remember(_ kind: RoomPurpose, at position: SIMD3<Float>?, time: TimeInterval) {
        current = kind
        confirmedAt = time
        lastConfirmed = position
        guard let position else { return }
        if anchors.contains(where: { $0.kind == kind && simd_distance($0.position, position) < 0.4 }) { return }
        anchors.removeAll { simd_distance($0.position, position) < 0.4 }
        anchors.append((position, kind))
        if anchors.count > 96 { anchors.removeFirst() }
    }
}

/// A relative bed-size hint for a known two-bedroom plan. Never infer ownership from
/// a single bed, a nearby sink, or the order of the walk.
enum BedroomHint {
    struct Bed {
        let position: SIMD3<Float>
        let width: Float
        let length: Float
    }

    static func classify(_ room: CapturedRoom, at position: SIMD3<Float>) -> String? {
        let beds = room.objects.compactMap { item -> Bed? in
            guard item.category == .bed, item.confidence == .high else { return nil }
            let t = item.transform.columns.3, d = item.dimensions
            return Bed(position: SIMD3(t.x, t.y, t.z), width: min(d.x, d.z), length: max(d.x, d.z))
        }
        guard beds.count == 2 else { return nil }
        let walls = room.walls.filter { $0.confidence != .low }
        func blocked(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Bool {
            walls.contains { wall in
                let origin = wall.transform.columns.3, axis = wall.transform.columns.0
                return RoomVotes.separated(a, b, center: SIMD2(origin.x, origin.z),
                                           axis: SIMD2(axis.x, axis.z), width: wall.dimensions.x)
            }
        }
        let centers = room.sections.filter { $0.label == .bedroom }.map(\.center)
        func hasSection(_ bed: Bed) -> Bool {
            centers.contains { hypot($0.x - bed.position.x, $0.z - bed.position.z) < 1.4 }
        }
        let separate = blocked(beds[0].position, beds[1].position) || beds.allSatisfy(hasSection)
        guard let nearby = beds.min(by: { simd_distance($0.position, position) < simd_distance($1.position, position) }),
              !blocked(position, nearby.position) else { return nil }
        return infer(beds, separated: separate, at: position)
    }

    static func infer(_ beds: [Bed], separated: Bool, at camera: SIMD3<Float>) -> String? {
        guard separated, beds.count == 2,
              beds.allSatisfy({ (1.7...2.5).contains($0.length) && $0.width <= $0.length }) else { return nil }
        let sorted = beds.sorted { $0.width < $1.width }
        let single = sorted[0], double = sorted[1]
        guard (0.72...1.14).contains(single.width), (1.45...2.25).contains(double.width),
              double.width - single.width >= 0.45,
              hypot(single.position.x - double.position.x, single.position.z - double.position.z) >= 3
        else { return nil }
        let toSingle = simd_distance(camera, single.position)
        let toDouble = simd_distance(camera, double.position)
        guard min(toSingle, toDouble) < 2.6, abs(toSingle - toDouble) > 1.1 else { return nil }
        return toSingle < toDouble ? "작은방" : "안방"
    }
}
