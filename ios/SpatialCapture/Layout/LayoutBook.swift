import Foundation

/// The original iPhone editor keys layouts by project or target, not by the model's filename.
struct LayoutBook: Codable, Sendable {
    struct Target: Codable, Identifiable, Sendable {
        var id = UUID().uuidString
        let name: String
        var room: MeasuredRoom?
        var fingerprint: String?
    }
    var version = 2
    var library = [Furnishing]()
    var targets = [Target]()
    var layouts = [String: [PlacedItem]]()
    var last = [String: String]()

    static func decode(_ data: Data) throws -> Self {
        let decoder = JSONDecoder()
        struct Header: Decodable { let version: Int? }
        let version = try decoder.decode(Header.self, from: data).version
        let book: Self
        if let version {
            guard version == 2 else { throw CocoaError(.fileReadUnknown) }
            book = try decoder.decode(Self.self, from: data)
        } else {
            book = try decoder.decode(LegacyBook.self, from: data).converted()
        }
        guard Set(book.targets.map(\.id)).count == book.targets.count,
            Set(book.library.map(\.id)).count == book.library.count,
            book.library.allSatisfy(\.valid),
            book.layouts.values.allSatisfy({ list in
                list.count <= 150 && Set(list.map(\.id)).count == list.count
                    && list.allSatisfy { $0.item.valid && abs($0.x) <= 100_000 && abs($0.z) <= 100_000 }
            })
        else { throw CocoaError(.fileReadCorruptFile) }
        return book
    }

    // Match the two rolling hashes from 1.0. A reattached GLB must be the same file.
    static func fingerprint(_ data: Data) -> String {
        var a: UInt32 = 2_166_136_261
        var b: UInt32 = 5381
        for v in data {
            a = (a ^ UInt32(v)) &* 16_777_619
            b = (b &* 33) ^ UInt32(v)
        }
        return "\(data.count)-\(a)-\(b)"
    }
}

private struct LegacyBook: Decodable {
    struct Entry: Decodable {
        let name, type, color: String
        let width, depth, height: Float
        let source, group, confidence, url, article: String?
        let x, z, angle: Float?
        var item: Furnishing {
            Furnishing(
                name: name, type: type, width: width, depth: depth, height: height, color: color,
                source: source ?? "manual", group: group ?? "", confidence: confidence ?? "",
                url: url ?? "", article: article ?? "")
        }
        func placed() throws -> PlacedItem {
            guard let x, let z else { throw CocoaError(.fileReadCorruptFile) }
            return PlacedItem(item: item, x: x, z: z, angle: angle ?? 0)
        }
    }
    struct Point: Decodable {
        let x, z: Float
        var value: SIMD2<Float> { [x, z] }
    }
    struct Panel: Decodable {
        let x, z, width, height, angle: Float
        let bottom: Float?
        let kind: String?
        var wall: MeasuredWall {
            MeasuredWall(
                x: x, z: z, width: width, height: height, angle: angle, bottom: bottom ?? 0,
                isWindow: kind == "window")
        }
    }
    struct Space: Decodable {
        let id, name, kind: String
        let width, depth, height: Float?
        let center: Point?
        let walls, openings: [Panel]?
        let floors: [[Point]]?
        let fingerprint: String?
        func target() throws -> LayoutBook.Target {
            if kind == "glb", let fingerprint {
                return .init(id: id, name: name, fingerprint: fingerprint)
            }
            guard kind == "room", let width, let depth, let height else { throw CocoaError(.fileReadCorruptFile) }
            let panels = (walls ?? []) + (openings ?? []).filter { $0.kind == "window" }
            let room = MeasuredRoom(
                name: name, width: width, depth: depth, height: height, center: center?.value ?? .zero,
                walls: panels.map(\.wall), floors: (floors ?? []).map { $0.map(\.value) })
            return .init(id: id, name: name, room: room)
        }
    }
    let library: [Entry]
    let targets: [Space]
    let layouts: [String: [Entry]]
    let last: [String: String]
    func converted() throws -> LayoutBook {
        try LayoutBook(
            library: library.map(\.item), targets: targets.map { try $0.target() },
            layouts: layouts.mapValues { try $0.map { try $0.placed() } }, last: last)
    }
}
