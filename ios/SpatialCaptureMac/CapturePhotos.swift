import CryptoKit
import Darwin
import Foundation
import ImageIO
import UniformTypeIdentifiers
import ZIPFoundation

/// A private, replaceable cache for one space. No source JPEG, metadata or archive
/// path is used directly as a destination. Only the internal index keeps matches.
enum CapturePhotos {
    private static let mib = 1 << 20
    private static let folder = "CapturePhotos-v1"
    private static let index = "matches.json"
    private static let maxPhotos = 256

    private enum Issue: LocalizedError {
        case invalid, limit, noPhotos
        var errorDescription: String? {
            switch self {
            case .invalid: L10n.text("촬영 ZIP 또는 사진 저장 위치를 확인하세요.")
            case .limit: L10n.text("가구 사진 수 또는 용량이 너무 큽니다. 촬영 구간을 나눠 가져오세요.")
            case .noPhotos: L10n.text("이 가구에 연결할 수 있는 사진이 없습니다.")
            }
        }
    }

    private static func filename(_ path: String) -> String {
        SHA256.hash(data: Data(path.utf8)).map { String(format: "%02x", $0) }.joined() + ".jpg"
    }

    static func original(_ directory: URL) -> URL {
        directory.appendingPathComponent(folder, isDirectory:true).appendingPathComponent("capture.zip")
    }

    static func imageURL(_ match: PhotoMatch, directory: URL) -> URL {
        directory.appendingPathComponent(folder, isDirectory: true).appendingPathComponent(filename(match.file))
    }

    private static func valid(_ match: PhotoMatch) -> Bool {
        let path = match.file
        guard (12...111).contains(path.utf8.count), path.hasPrefix("photos/"), path.hasSuffix(".jpg"),
              path.dropFirst(7).dropLast(4).allSatisfy({
                  $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_")
              }), (1...30_000).contains(match.ordinal) else { return false }
        guard let r = match.rect else { return true }
        return r.count == 4 && r.allSatisfy { (0...1).contains($0) } && r[2] > 0 && r[3] > 0
            && r[0]+r[2] <= 1.000001 && r[1]+r[3] <= 1.000001
    }

    private static func filtered(_ matches: [UUID:[PhotoMatch]], available: Set<String>? = nil) -> [UUID:[PhotoMatch]] {
        matches.compactMapValues { list in
            var seen = Set<String>(), kept = [PhotoMatch]()
            for match in list where valid(match) && available?.contains(match.file) != false && seen.insert(match.file).inserted {
                kept.append(match)
                if kept.count == 6 { break }
            }
            return kept.isEmpty ? nil : kept
        }
    }

    private static func checkedFolder(_ url: URL) -> Bool {
        guard url.isFileURL, [nil, "", "localhost"].contains(url.host),
              let info = try? url.resourceValues(forKeys: [.isDirectoryKey,.isSymbolicLinkKey]) else { return false }
        return info.isDirectory == true && info.isSymbolicLink != true
    }

    private static func size(_ url: URL) -> Int? {
        guard let info = try? url.resourceValues(forKeys: [.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey]),
              info.isRegularFile == true, info.isSymbolicLink != true else { return nil }
        return info.fileSize
    }

    static func read(_ directory: URL) -> [UUID:[PhotoMatch]] {
        let cache = directory.appendingPathComponent(folder, isDirectory: true)
        let file = cache.appendingPathComponent(index)
        guard checkedFolder(directory), checkedFolder(cache), let count = size(file), (1...mib).contains(count),
              let handle = try? FileHandle(forReadingFrom: file) else { return [:] }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: count + 1), data.count == count,
              let values = try? JSONDecoder().decode([UUID:[PhotoMatch]].self, from: data),
              values.count <= 256 else { return [:] }
        let selected = filtered(values)
        let files = Set(selected.values.flatMap { $0.map(\.file) })
        guard files.count <= maxPhotos else { return [:] }
        let available = files.filter { (1...4*mib).contains(size(cache.appendingPathComponent(filename($0))) ?? 0) }
        return filtered(selected, available: available)
    }

    /// Measurements.read has already validated the SpatialCapture ZIP directory.
    static func store(_ url: URL, matches: [UUID:[PhotoMatch]], directory: URL, snapshot: CaptureCopy? = nil) throws -> [UUID:[PhotoMatch]] {
        let fm = FileManager.default
        let permissions: [FileAttributeKey: Any] = [.posixPermissions: 0o700]
        guard url.isFileURL, [nil, "", "localhost"].contains(url.host), url.pathExtension.lowercased() == "zip",
              directory.isFileURL, [nil, "", "localhost"].contains(directory.host) else { throw Issue.invalid }
        guard matches.count <= 256 else { throw Issue.limit }
        let selected = filtered(matches)
        let requested = Set(selected.values.flatMap { $0.map(\.file) })
        guard !requested.isEmpty || snapshot != nil else { throw Issue.noPhotos }
        guard requested.count <= maxPhotos else { throw Issue.limit }

        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let count = size(url), (22...Int(UInt32.max)).contains(count) else { throw Issue.invalid }
        let archive = try Archive(url: url, accessMode: .read, pathEncoding: nil)
        var records = [String:Entry](), seen = Set<String>()
        var inputBudget = 512*mib, outputBudget = 256*mib
        for (i, entry) in archive.enumerated() {
            guard i < 30_000 else { throw Issue.limit }
            let path = entry.path
            guard requested.contains(path) else { continue }
            guard seen.insert(path).inserted else { records[path] = nil; continue }
            guard entry.type == .file, entry.uncompressedSize > 0, entry.uncompressedSize <= 16*mib,
                  entry.compressedSize <= 16*mib else { continue }
            records[path] = entry
        }

        try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: permissions)
        guard checkedFolder(directory) else { throw Issue.invalid }
        let cache = directory.appendingPathComponent(folder, isDirectory: true)
        let stage = directory.appendingPathComponent(".import-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: stage, withIntermediateDirectories: false, attributes: permissions)
        defer { try? fm.removeItem(at: stage) }
        var privateFolder = stage
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try privateFolder.setResourceValues(flags)

        var available = Set<String>()
        for (path, entry) in records {
            try Task.checkCancellation()
            inputBudget -= Int(entry.uncompressedSize)
            guard inputBudget >= 0 else { throw Issue.limit }
            // Only decoding failures are per-photo. Disk errors abort the transaction.
            guard let photo = autoreleasepool(invoking: { try? jpeg(archive, entry) }) else { continue }
            outputBudget -= photo.count
            guard outputBudget >= 0 else { throw Issue.limit }
            try save(photo, to: stage.appendingPathComponent(filename(path)))
            available.insert(path)
        }
        guard !available.isEmpty || (requested.isEmpty && snapshot != nil) else { throw Issue.noPhotos }
        let result = filtered(selected, available: available)
        let metadata = try JSONEncoder().encode(result)
        guard metadata.count <= mib else { throw Issue.limit }
        try save(metadata, to: stage.appendingPathComponent(index))
        if let snapshot {
            // Hard links only between private files. Multiple rooms share one copy of the full capture.
            let target = stage.appendingPathComponent("capture.zip")
            do {try fm.linkItem(at:snapshot.url,to:target)}
            catch {try fm.copyItem(at:snapshot.url,to:target)}
        }
        try Task.checkCancellation()

        // On the same volume RENAME_SWAP atomically exchanges two nonempty directories.
        // The defer above removes the old generation only after a successful exchange.
        let exists = fm.fileExists(atPath: cache.path)
        guard !exists || checkedFolder(cache) else { throw Issue.invalid }
        guard renamex_np(stage.path, cache.path, UInt32(exists ? RENAME_SWAP : RENAME_EXCL)) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        return result
    }

    private static func save(_ data: Data, to url: URL) throws {
        try data.write(to: url, options: .withoutOverwriting)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    private static func jpeg(_ archive: Archive, _ entry: Entry) throws -> Data {
        let expected = Int(entry.uncompressedSize)
        var bytes = Data(capacity: expected)
        let crc = try archive.extract(entry) { chunk in
            guard chunk.count <= expected - bytes.count else { throw Issue.invalid }
            bytes.append(chunk)
        }
        guard crc == entry.checksum, bytes.count == expected,
              let source = CGImageSourceCreateWithData(bytes as CFData, [kCGImageSourceShouldCache:false] as CFDictionary),
              CGImageSourceGetType(source) as String? == UTType.jpeg.identifier,
              CGImageSourceGetCount(source) == 1, CGImageSourceGetStatus(source) == .statusComplete,
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString:Any],
              let width = props[kCGImagePropertyPixelWidth] as? Int, let height = props[kCGImagePropertyPixelHeight] as? Int,
              (1...12_000).contains(width), (1...12_000).contains(height), width*height <= 50_000_000
        else { throw Issue.invalid }
        let options: [CFString:Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways:true, kCGImageSourceCreateThumbnailWithTransform:true,
            kCGImageSourceShouldCacheImmediately:true, kCGImageSourceThumbnailMaxPixelSize:1400,
        ]
        let output = NSMutableData()
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete,
              let dest = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil)
        else { throw Issue.invalid }
        // Re-encode pixels only, never copy properties from the source.
        let properties: [CFString:Any] = [
            kCGImageDestinationLossyCompressionQuality:0.84, kCGImageMetadataShouldExcludeGPS:true,
            kCGImageMetadataShouldExcludeXMP:true,
        ]
        CGImageDestinationAddImage(dest, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(dest), (1...4*mib).contains(output.length) else { throw Issue.invalid }
        return try withoutExif(output as Data)
    }

    // ImageIO can add a fresh EXIF dimensions block even when no properties
    // were copied. Strip APP1 from our own encoder's header, leaving ICC color
    // and the compressed scan untouched. Reject incomplete encoded images.
    private static func withoutExif(_ data: Data) throws -> Data {
        guard data.starts(with: [0xff,0xd8]), data.suffix(2).elementsEqual([0xff,0xd9]) else { throw Issue.invalid }
        var result = Data(), start = 0, i = 2
        while i + 4 <= data.count, data[i] == 0xff {
            let marker = data[i + 1], length = Int(data[i + 2]) * 256 + Int(data[i + 3])
            let end = i + 2 + length
            guard length >= 2, end <= data.count else { throw Issue.invalid }
            if marker == 0xda {
                result.append(data[start...])
                return result
            }
            if marker == 0xe1 {
                result.append(data[start..<i])
                start = end
            }
            i = end
        }
        throw Issue.invalid
    }
}
