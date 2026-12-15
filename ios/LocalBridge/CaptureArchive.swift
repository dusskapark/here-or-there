import CryptoKit
import Foundation
import ZIPFoundation

/// Checks the exact set of v1 assets and streams them through SHA-256. Only
/// RoomPlan JSON is retained. This reader never unpacks a path onto the disk.
struct VerifiedCapture {
    private typealias Issue = CaptureEngine.Issue
    private static let mib = 1 << 20
    let counts: [String:Int]
    let plans: [Data]

    private struct Manifest: Decodable {
        struct Plan: Decodable { let file, segment: String }
        struct Shot: Decodable {
            let id, segment, photo, thumbnail: String
            let width, height, orientation: Int
            let zoom: Double?
            let transform, intrinsics: [Double]?
            let depthWidth, depthHeight: Int?
            let depth, confidence, tracking: String?
        }
        let schemaVersion: Int
        let blueprint: String?
        let roomPlans: [Plan]
        let shots: [Shot]
    }

    init(_ url: URL, size: Int) throws {
        let directory = try Self.checkDirectory(url, size: size)
        let archive = try Archive(url: url, accessMode: .read, pathEncoding: nil)
        var entries = [String:Entry](), total = 0
        for entry in archive {
            guard entry.type == .file, directory.contains(entry.path), entries[entry.path] == nil,
                  entry.uncompressedSize > 0, entry.uncompressedSize <= 64 * Self.mib,
                  entry.compressedSize > 0, entry.compressedSize <= 65 * Self.mib,
                  entry.isCompressed || entry.compressedSize == entry.uncompressedSize else { throw Issue.damaged }
            total += Int(entry.uncompressedSize)
            guard total <= Int(UInt32.max) else { throw Issue.tooLarge }
            entries[entry.path] = entry
        }
        guard entries.count == directory.count else { throw Issue.damaged }

        var checksums = [String:String]()
        var used = Set<String>()
        var jsonBudget = 48 * Self.mib
        @discardableResult
        func verify(_ path: String, _ limit: Int, jpeg: Bool = false, json: Bool = false, exact: Int? = nil) throws -> Data {
            guard let entry = entries[path], used.insert(path).inserted else { throw Issue.damaged }
            let expected = Int(entry.uncompressedSize)
            guard expected <= limit * Self.mib, exact == nil || exact == expected else { throw Issue.damaged }
            if json {
                jsonBudget -= expected
                guard jsonBudget >= 0 else { throw Issue.tooLarge }
            }
            var bytes = Data(), received = 0, hash = SHA256()
            let crc = try archive.extract(entry, bufferSize: 128 * 1024) { chunk in
                guard chunk.count <= expected - received else { throw Issue.damaged }
                if json { bytes.append(chunk) }
                if jpeg && received < 3 { bytes.append(chunk.prefix(3 - received)) }
                received += chunk.count
                hash.update(data: chunk)
            }
            guard received == expected, crc == entry.checksum,
                  !jpeg || bytes.elementsEqual([0xff,0xd8,0xff]) else { throw Issue.damaged }
            if path != "checksums.json" {
                let digest = hash.finalize().map { String(format: "%02x", $0) }.joined()
                guard checksums[path] == digest else { throw Issue.damaged }
            }
            return bytes
        }

        let decoder = JSONDecoder()
        checksums = try decoder.decode([String:String].self, from: verify("checksums.json", 5, json: true))
        guard Set(checksums.keys) == directory.subtracting(["checksums.json"]) else { throw Issue.damaged }
        let project = try decoder.decode(Manifest.self, from: verify("manifest.json", 16, json: true))
        guard project.schemaVersion == 1, project.roomPlans.count <= 32 else { throw Issue.damaged }
        if let path = project.blueprint {
            guard path.hasPrefix("plans/") else { throw Issue.damaged }
            try verify(path, 64)
        }
        var segments = Set<String>(), ids = Set<String>(), poses = 0, depths = 0
        func segment(_ name: String) throws {
            guard (1...128).contains(name.utf8.count) else { throw Issue.damaged }
            segments.insert(name)
        }
        var data = [Data]()
        for plan in project.roomPlans {
            try segment(plan.segment)
            guard plan.file.hasPrefix("rooms/"), plan.file.hasSuffix(".json") else { throw Issue.damaged }
            data.append(try verify(plan.file, 8, json: true))
        }
        for shot in project.shots {
            try segment(shot.segment)
            guard (1...128).contains(shot.id.utf8.count), ids.insert(shot.id).inserted,
                  (1...32768).contains(shot.width), (1...32768).contains(shot.height),
                  (1...8).contains(shot.orientation), [0.5,1,2].contains(shot.zoom ?? 1),
                  shot.tracking != "supplemental" || (shot.zoom == 0.5 && shot.transform == nil && shot.depth == nil),
                  shot.photo.hasPrefix("photos/"), shot.photo.hasSuffix(".jpg"),
                  shot.thumbnail.hasPrefix("thumbnails/"), shot.thumbnail.hasSuffix(".jpg"),
                  shot.confidence == nil || shot.depth != nil else { throw Issue.damaged }
            if let t = shot.transform {
                guard t.count == 16, t.allSatisfy(\.isFinite) else { throw Issue.damaged }
                poses += 1
            }
            if let k = shot.intrinsics {
                guard k.count == 9, k.allSatisfy(\.isFinite) else { throw Issue.damaged }
            }
            try verify(shot.photo, 32, jpeg: true)
            try verify(shot.thumbnail, 4, jpeg: true)
            if let path = shot.depth {
                guard let w = shot.depthWidth, let h = shot.depthHeight, (1...4096).contains(w), (1...4096).contains(h),
                      path.hasPrefix("depth/"), path.hasSuffix(".f32le") else { throw Issue.damaged }
                try verify(path, 64, exact: w*h*4)
                if let confidence = shot.confidence {
                    guard confidence.hasPrefix("confidence/"), confidence.hasSuffix(".u8") else { throw Issue.damaged }
                    try verify(confidence, 16, exact: w*h)
                }
                depths += 1
            }
        }
        guard used == directory else { throw Issue.damaged }
        plans = data
        counts = ["photoCount":project.shots.count, "poseCount":poses, "depthCount":depths, "segmentCount":segments.count]
    }

    /// The Mac writer emits exactly these two entries. Check local and central
    /// names before passing a potential project to the editor's ZIP reader.
    static func isProject(_ url: URL) throws -> Bool {
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        return try checkDirectory(url, size:size, probingProject:true) == ["project.json","capture.zip"]
    }

    /// iOS emits classic, single-disk ZIPs with contiguous local records. Bound
    /// allocation and reject ambiguous local/central names before inflating.
    private static func checkDirectory(_ url: URL, size: Int, probingProject: Bool = false) throws -> Set<String> {
        guard (22...Int(UInt32.max)).contains(size) else { throw Issue.invalid }
        let input = try FileHandle(forReadingFrom: url)
        defer { try? input.close() }
        func read(_ offset: Int, _ length: Int) throws -> Data {
            try input.seek(toOffset: UInt64(offset))
            guard let data = try input.read(upToCount: length), data.count == length else { throw Issue.damaged }
            return data
        }
        func u16(_ d: Data, _ p: Int) -> Int { Int(d[p]) + Int(d[p+1]) * 256 }
        func u32(_ d: Data, _ p: Int) -> Int { u16(d,p) + u16(d,p+2) * 65536 }
        let end = try read(size-22,22)
        let count = u16(end,10), bytes = u32(end,12), offset = u32(end,16)
        if probingProject && count != 2 { return [] }
        guard end.starts(with: [80,75,5,6,0,0,0,0]), u16(end,20) == 0, u16(end,8) == count,
              (2...30_000).contains(count), bytes >= count*46, bytes <= 5*mib, offset+bytes == size-22
        else { throw Issue.damaged }
        let records = try read(offset,bytes)
        let allowed = try NSRegularExpression(pattern: #"\A(?:manifest\.json|checksums\.json|[a-z]+/[A-Za-z0-9_-]{1,100}\.[a-z0-9]{1,12})\z"#)
        var cursor = 0, local = 0, names = Set<String>(), folded = Set<String>()
        for _ in 0..<count {
            guard cursor+46 <= bytes, u32(records,cursor) == 0x02014b50 else { throw Issue.damaged }
            let length = u16(records,cursor+28), flags = u16(records,cursor+8), method = u16(records,cursor+10)
            guard (1...128).contains(length), cursor+46+length <= bytes, [0,0x800].contains(flags),
                  [0,8].contains(method), u16(records,cursor+30) == 0, u16(records,cursor+32) == 0,
                  u16(records,cursor+34) == 0, u32(records,cursor+42) == local, local+30+length <= offset
            else { throw Issue.damaged }
            let nameBytes = records[(cursor+46)..<(cursor+46+length)]
            guard let name = String(bytes: nameBytes, encoding: .ascii),
                  (probingProject && (name == "project.json" || name == "capture.zip")) ||
                    allowed.firstMatch(in: name, range: NSRange(location: 0, length: length)) != nil,
                  names.insert(name).inserted, folded.insert(name.lowercased()).inserted else { throw Issue.damaged }
            let header = try read(local,30+length)
            guard u32(header,0) == 0x04034b50, header[6..<28].elementsEqual(records[(cursor+8)..<(cursor+30)]),
                  u16(header,28) == 0, header[30...].elementsEqual(nameBytes) else { throw Issue.damaged }
            local += 30+length+u32(header,18)
            cursor += 46+length
        }
        guard cursor == bytes, local == offset else { throw Issue.damaged }
        return names
    }
}
