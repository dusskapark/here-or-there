import Foundation
import ZIPFoundation

enum Measurements {
    private enum Issue: LocalizedError {
        case invalid, noRoom, tooLarge, unsupported
        var errorDescription: String? {
            switch self {
            case .invalid: L10n.text("촬영 기록이 손상됐거나 RoomPlan 형식이 올바르지 않습니다.")
            case .noRoom: L10n.text("벽, 바닥 또는 가구를 측정한 RoomPlan 기록이 없습니다.")
            case .tooLarge: L10n.text("측정 자료가 너무 큽니다. 촬영 구간을 나눠 가져오세요.")
            case .unsupported: L10n.text("SpatialCapture ZIP 또는 RoomPlan JSON을 선택하세요.")
            }
        }
    }

    private static let mib = 1 << 20
    private struct Manifest: Decodable {
        struct Plan: Decodable { let file: String }
        let name: String?
        let schemaVersion: Int
        let roomPlans: [Plan]
    }

    private static func size(of url: URL) throws -> Int {
        guard url.isFileURL, [nil, "", "localhost"].contains(url.host) else { throw Issue.unsupported }
        // A file may have been saved again at the same URL since the last import.
        var source = url
        source.removeAllCachedResourceValues()
        let info = try source.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true, let size = info.fileSize, size > 0 else {
            throw Issue.invalid
        }
        return size
    }

    // The Mac editor also accepts larger project documents with the same extension.
    static func readJSON(_ url: URL, maximum: Int = 8 << 20) throws -> Data {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let size = try size(of: url)
        guard size <= maximum else { throw Issue.tooLarge }
        let input = try FileHandle(forReadingFrom: url)
        defer { try? input.close() }
        guard let data = try input.read(upToCount: size + 1), data.count == size else { throw Issue.invalid }
        return data
    }

    static func standaloneRoom(_ data: Data, from url: URL) throws -> MeasuredRoom {
        guard data.count <= 8 * mib else { throw Issue.tooLarge }
        let name = String(url.deletingPathExtension().lastPathComponent.prefix(80))
        do { return try parse(data, name: name, index: 1) }
        catch is DecodingError { throw Issue.invalid }
    }

    static func read(_ url: URL) throws -> [MeasuredRoom] {
        do {
            switch url.pathExtension.lowercased() {
            case "json":
                return [try standaloneRoom(readJSON(url), from: url)]
            case "zip":
                let capture = try captureContents(url)
                return try capture.plans.enumerated().map { index, data in
                    try parse(data, name: L10n.text("{0} · 촬영 {1}", capture.title, index + 1), index: index + 1)
                }
            default: throw Issue.unsupported
            }
        } catch is DecodingError { throw Issue.invalid }
    }

    private static func roomPath(_ path: String) -> Bool {
        guard path.hasPrefix("rooms/"), path.hasSuffix(".json"), (12...111).contains(path.utf8.count) else { return false }
        return path.dropFirst(6).dropLast(5).allSatisfy {
            $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_")
        }
    }

    // Classic SpatialCapture archives have no ZIP comment. Bound the index up front.
    static func checkedArchive(_ url: URL) throws -> (Archive, Int) {
        let size = try size(of: url)
        guard (22...Int(UInt32.max)).contains(size) else { throw Issue.invalid }
        let input = try FileHandle(forReadingFrom: url)
        defer { try? input.close() }
        try input.seek(toOffset: UInt64(size - 22))
        guard let end = try input.read(upToCount: 22), end.count == 22,
              end.starts(with: [80,75,5,6,0,0,0,0]), end[20] == 0, end[21] == 0 else { throw Issue.invalid }
        func word(_ i: Int) -> Int { Int(end[i]) + Int(end[i + 1]) * 256 }
        let count = word(10), length = word(12) + word(14) * 65536
        guard word(8) == count, count <= 30_000, length <= 5 * mib,
              word(16) + word(18) * 65536 + length == size - 22 else { throw Issue.invalid }
        return (try Archive(url: url, accessMode: .read, pathEncoding: nil), count)
    }

    // ZIPFoundation reads directory metadata, but only requested JSON entries are inflated.
    static func captureContents(_ url: URL) throws -> (title: String, manifest: Data, plans: [Data], photos: Set<String>) {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let (archive,count) = try checkedArchive(url)
        var photos = Set<String>()
        var records = [String: Entry](), seen = 0, budget = 48 * mib
        for entry in archive {
            seen += 1
            guard seen <= count else { throw Issue.invalid }
            let path = entry.path
            if path.hasPrefix("photos/"), path.hasSuffix(".jpg"), (12...111).contains(path.utf8.count),
               path.dropFirst(7).dropLast(4).allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }) {
                guard entry.type == .file, photos.insert(path).inserted else { throw Issue.invalid }
            }
            guard path == "manifest.json" || roomPath(path) else { continue }
            guard entry.type == .file, records[path] == nil else { throw Issue.invalid }
            records[path] = entry
        }
        guard seen == count else { throw Issue.invalid }
        func extract(_ path: String, limit: Int) throws -> Data {
            guard let entry = records[path], entry.uncompressedSize > 0 else { throw Issue.invalid }
            guard entry.uncompressedSize <= min(limit, budget), entry.compressedSize <= limit else { throw Issue.tooLarge }
            let expected = Int(entry.uncompressedSize)
            var data = Data()
            let crc = try archive.extract(entry) { chunk in
                guard chunk.count <= expected - data.count else { throw Issue.invalid }
                data.append(chunk)
            }
            guard crc == entry.checksum, data.count == expected else { throw Issue.invalid }
            budget -= expected
            return data
        }

        let bytes = try extract("manifest.json", limit: 16 * mib)
        let manifest = try JSONDecoder().decode(Manifest.self, from: bytes)
        guard manifest.schemaVersion == 1 else { throw Issue.unsupported }
        guard !manifest.roomPlans.isEmpty else { throw Issue.noRoom }
        guard manifest.roomPlans.count <= 32 else { throw Issue.tooLarge }
        var used = Set<String>()
        let title = String((manifest.name ?? L10n.text("가져온 공간")).prefix(80))
        let plans = try manifest.roomPlans.map { plan in
            guard roomPath(plan.file), used.insert(plan.file).inserted else { throw Issue.invalid }
            return try extract(plan.file, limit: 8 * mib)
        }
        return (title, bytes, plans, photos)
    }

    // Apple's synthesized enum encoding is {"chair":{}}. Accept plain names too.
    fileprivate struct Tag: Decodable {
        struct Payload: Decodable {}
        let value: String
        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let text = try? container.decode(String.self) { value = text }
            else { value = try container.decode([String: Payload].self).keys.first ?? "" }
        }
    }
    fileprivate struct Feature: Decodable {
        let identifier, parentIdentifier: String?
        let category, confidence: Tag?
        let attributes: [String: String]?
        let dimensions, transform: [Float]
    }
    private struct Floor: Decodable {
        let transform: [Float]
        let polygonCorners: [[Float]]?
    }
    private struct Survey: Decodable {
        let walls, windows, doors, openings, objects: [Feature]?
        let floors: [Floor]?
    }

    private static func check(_ values: [Float], count: Int) throws {
        guard values.count == count, values.allSatisfy({ $0.isFinite && abs($0) <= 500 }) else { throw Issue.invalid }
    }
    private static func cm(_ meters: Float) -> Float { (meters * 1000).rounded() / 10 }

    struct Pose {
        let center, axis: SIMD2<Float>
        let width, depth, height, bottom: Float
        var angle: Float { atan2(-axis.y, axis.x) * 180 / .pi }

        fileprivate init(_ source: Feature) throws {
            let t = source.transform, dimensions = source.dimensions
            try check(t, count: 16)
            try check(dimensions, count: 3)
            let length = hypot(t[0], t[2])
            width = dimensions[0]
            height = dimensions[1]
            depth = dimensions[2]
            guard (0.9...1.1).contains(length), width > 0, width < 100, height > 0, height < 30,
                  depth >= 0, depth < 30 else { throw Issue.invalid }
            bottom = t[13] - height / 2
            center = SIMD2(t[12], t[14])
            axis = SIMD2(t[0], t[2]) / length
        }
    }

    private static func classify(_ object: Feature) -> (String, String)? {
        switch object.category?.value {
        case "sofa": return ("sofa", L10n.text("소파"))
        case "bed": return ("bed", L10n.text("침대"))
        case "chair": return ("chair", L10n.text("의자"))
        case "desk": return ("desk", L10n.text("책상"))
        case "shelf": return ("shelf", L10n.text("선반"))
        case "wardrobe": return ("wardrobe", L10n.text("옷장"))
        case "rug": return ("rug", L10n.text("러그"))
        case "refrigerator": return ("appliance", L10n.text("냉장고"))
        case "washerDryer": return ("appliance", L10n.text("세탁기·건조기"))
        case "television": return ("appliance", "TV")
        case "storage":
            switch object.attributes?["StorageType"] {
            case "shelf": return ("shelf", L10n.text("선반"))
            case "wardrobe", "closet": return ("wardrobe", L10n.text("옷장"))
            default: return ("cabinet", L10n.text("수납장"))
            }
        case "table":
            switch object.attributes?["TableType"] {
            case "desk": return ("desk", L10n.text("책상"))
            case "dining": return ("table", L10n.text("식탁"))
            case "coffee": return ("table", L10n.text("소파 테이블"))
            default: return ("table", L10n.text("테이블"))
            }
        default: return nil
        }
    }

    private static func inventory(_ objects: [Feature], floor: Float?, index: Int) throws -> [(item: Furnishing, pose: Pose)] {
        var labels = [String: Int]()
        return try objects.compactMap { object in
            guard let (type, label) = classify(object) else { return nil }
            let pose = try Pose(object)
            guard pose.depth > 0, floor.map({ pose.bottom - $0 <= 0.25 }) ?? true else { return nil }
            labels[label, default: 0] += 1
            let level = object.confidence?.value ?? "low"
            let confidence = ["high", "medium"].contains(level) ? level : "low"
            let item = Furnishing(name: "\(label) \(labels[label, default: 1])", type: type, width: cm(pose.width),
                              depth: cm(pose.depth), height: cm(pose.height), source: "scan", group: L10n.text("촬영 {0}", index),
                              confidence: confidence, needsCheck: confidence == "low" || ["shelf","cabinet","wardrobe"].contains(type))
            return (item, pose)
        }
    }

    // Use the same order, floor thresholds and classification as the inventory.
    // Keep source poses in memory only, without adding them to the saved project.
    static func photoGeometry(_ data: Data, index: Int, room: MeasuredRoom) throws -> (floor: Float, poses: [Pose], walls: [Pose]) {
        let survey = try JSONDecoder().decode(Survey.self, from: data)
        let objects = survey.objects ?? [], walls = survey.walls ?? []
        guard objects.count <= 512, walls.count <= 512 else { throw Issue.tooLarge }
        if let first = survey.floors?.first { try check(first.transform, count: 16) }
        let wallPoses = try walls.map(Pose.init)
        let floor = survey.floors?.first?.transform[13] ?? wallPoses.map(\.bottom).min()
        let entries = try inventory(objects, floor: floor, index: index)
        guard entries.count == room.items.count else { throw Issue.invalid }
        for (entry, item) in zip(entries, room.items) {
            var expected = entry.item
            expected.id = item.id
            guard item == expected else { throw Issue.invalid }
        }
        return (floor ?? 0, entries.map(\.pose), wallPoses)
    }

    private struct Cut {
        let left, right, bottom, top: Float
    }

    private static func panels(_ survey: Survey, _ walls: [Pose]) throws -> [MeasuredWall] {
        var parts = [MeasuredWall](), cuts = Array(repeating: [Cut](), count: walls.count)
        for (list, glass) in [(survey.doors, false), (survey.windows, true), (survey.openings, false)] {
            guard (list?.count ?? 0) <= 128 else { throw Issue.tooLarge }
            for opening in list ?? [] {
                let p = try Pose(opening)
                var match: (index: Int, along: Float, gap: Float)?
                for (i, wall) in walls.enumerated() {
                    if let parent = opening.parentIdentifier, parent != survey.walls?[i].identifier { continue }
                    let delta = p.center - wall.center
                    let u = wall.axis
                    let gap = abs(delta.x * u.y - delta.y * u.x)
                    let along = delta.x * u.x + delta.y * u.y
                    guard gap < (match?.gap ?? 0.22), abs(along) <= wall.width / 2 + 0.02,
                          abs(u.x * p.axis.x + u.y * p.axis.y) > 0.97 else { continue }
                    match = (i, along, gap)
                }
                guard let match else { continue }
                let bottom = max(0, p.bottom - walls[match.index].bottom)
                cuts[match.index].append(Cut(left: match.along - p.width/2, right: match.along + p.width/2,
                                             bottom: glass ? bottom : 0, top: bottom + p.height))
                if glass {
                    parts.append(MeasuredWall(x: p.center.x, z: p.center.y, width: cm(p.width),
                                              height: cm(p.height), angle: p.angle, bottom: cm(bottom), isWindow: true))
                }
            }
        }
        for (i, wall) in walls.enumerated() {
            let half = wall.width / 2
            func add(_ start: Float, _ end: Float, _ low: Float, _ high: Float) {
                guard end - start >= 0.005, high - low >= 0.005 else { return }
                let center = wall.center + wall.axis * ((start + end)/2)
                parts.append(MeasuredWall(x: center.x, z: center.y, width: cm(end-start),
                                          height: cm(high-low), angle: wall.angle, bottom: cm(low)))
            }
            var cursor = -half
            for cut in cuts[i].sorted(by: { $0.left < $1.left }) {
                let left = max(cursor, cut.left), right = min(half, cut.right)
                guard right > left else { continue }
                add(cursor, left, 0, wall.height)
                add(left, right, 0, min(wall.height, cut.bottom))
                add(left, right, cut.top, wall.height)
                cursor = right
            }
            add(cursor, half, 0, wall.height)
        }
        return parts
    }

    static func parse(_ data: Data, name: String, index: Int) throws -> MeasuredRoom {
        let survey = try JSONDecoder().decode(Survey.self, from: data)
        let source = survey.walls ?? [], objects = survey.objects ?? [], floors = survey.floors ?? []
        guard source.count <= 512, objects.count <= 512, floors.count <= 32 else { throw Issue.tooLarge }
        let walls = try source.map(Pose.init)
        var polygons = [[SIMD2<Float>]]()
        var minX = Float.infinity, minZ = Float.infinity, maxX = -Float.infinity, maxZ = -Float.infinity
        func include(_ p: SIMD2<Float>) {
            minX = min(minX, p.x); minZ = min(minZ, p.y)
            maxX = max(maxX, p.x); maxZ = max(maxZ, p.y)
        }
        for floor in floors {
            let t = floor.transform, corners = floor.polygonCorners ?? []
            try check(t, count: 16)
            guard corners.count <= 1024 else { throw Issue.tooLarge }
            guard corners.count >= 3 else { continue }
            var polygon = [SIMD2<Float>]()
            for v in corners {
                try check(v, count: 3)
                let x = t[12] + t[0]*v[0] + t[4]*v[1] + t[8]*v[2]
                let z = t[14] + t[2]*v[0] + t[6]*v[1] + t[10]*v[2]
                let point = SIMD2(x, z)
                include(point)
                polygon.append(point)
            }
            polygons.append(polygon)
        }
        for wall in walls {
            include(wall.center + wall.axis * (wall.width/2))
            include(wall.center - wall.axis * (wall.width/2))
        }
        let floor = floors.first?.transform[13] ?? walls.map(\.bottom).min()
        let items = try inventory(objects, floor: floor, index: index).map(\.item)
        guard minX.isFinite || !items.isEmpty else { throw Issue.noRoom }
        if !minX.isFinite { include(.zero) }
        guard maxX - minX <= 100, maxZ - minZ <= 100 else { throw Issue.invalid }
        return MeasuredRoom(name: name, width: cm(maxX-minX), depth: cm(maxZ-minZ), height: cm(walls.map(\.height).max() ?? 0),
                            center: SIMD2((minX+maxX)/2, (minZ+maxZ)/2), walls: try panels(survey, walls),
                            floors: polygons, items: items)
    }
}
