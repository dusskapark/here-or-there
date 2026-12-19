import Foundation
import ZIPFoundation

/// One private snapshot per import. Room caches link this snapshot, never the user's file.
final class CaptureCopy: Sendable {
    let url: URL
    private let directory: URL

    init(write: (URL) throws -> Void) throws {
        let fm = FileManager.default
        directory = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory:true)
        url = directory.appendingPathComponent("capture.zip")
        try fm.createDirectory(at:directory, withIntermediateDirectories:false, attributes:[.posixPermissions:0o700])
        do {
            try write(url)
            let info = try url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey])
            guard info.isRegularFile == true, info.isSymbolicLink != true else {throw CocoaError(.fileReadCorruptFile)}
            try fm.setAttributes([.posixPermissions:0o600], ofItemAtPath:url.path)
        } catch {
            try? fm.removeItem(at:directory)
            throw error
        }
    }

    deinit {try? FileManager.default.removeItem(at:directory)}
}

/// Keep the exact iPhone archive, including its checksums. Never unpack arbitrary paths or recurse.
enum ProjectZIP {
    private static let project = "project.json"
    private static let capture = "capture.zip"
    private static let captureLimit = Int(UInt32.max) - HomeFile.maximumBytes - (1 << 20)
    private static var invalid: StudioError {StudioError(L10n.text("프로젝트의 편집 정보 또는 촬영 원본을 확인하세요."))}

    static func hasArchiveHeader(_ url: URL) throws -> Bool {
        let info = try url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey])
        guard url.isFileURL, info.isRegularFile == true, info.isSymbolicLink == false else {throw invalid}
        let input = try FileHandle(forReadingFrom:url)
        defer {try? input.close()}
        return try input.read(upToCount:4) == Data([0x50,0x4b,0x03,0x04])
    }

    static func read(_ url: URL) throws -> StudioInput? {
        let (archive,count) = try Measurements.checkedArchive(url)
        var entries = [String:Entry]()
        for (i,entry) in archive.enumerated() {
            guard i < count else {throw invalid}
            guard entry.path == project || entry.path == capture else {continue}
            guard entry.type == .file, entries[entry.path] == nil else {throw invalid}
            entries[entry.path] = entry
        }
        if entries.isEmpty {return nil}
        guard count == entries.count, let json = entries[project] else {throw invalid}
        func read(_ entry: Entry, limit: Int, consume: (Data) throws -> Void) throws {
            guard entry.uncompressedSize > 0, entry.uncompressedSize <= limit, entry.compressedSize <= limit else {throw invalid}
            var remaining = Int(entry.uncompressedSize)
            let checksum = try archive.extract(entry, bufferSize: 256 << 10) { data in
                guard data.count <= remaining else {throw invalid}
                remaining -= data.count
                try consume(data)
            }
            guard remaining == 0, checksum == entry.checksum else {throw invalid}
        }
        var bytes = Data()
        try read(json, limit: HomeFile.maximumBytes) {bytes.append($0)}
        var file: HomeFile
        do {file = try JSONDecoder().decode(HomeFile.self,from:bytes)}
        catch {throw invalid}
        try file.validate()
        file.space.id = UUID()
        guard let scan = entries[capture] else {
            guard url.pathExtension.lowercased() == "spatialhome", file.includesCapture == false,
                  file.covers == nil else {throw invalid}
            return .project(file)
        }
        guard file.includesCapture != false else {throw invalid}
        let original = try CaptureCopy { path in
            guard FileManager.default.createFile(atPath:path.path, contents:nil) else {throw CocoaError(.fileWriteUnknown)}
            let handle = try FileHandle(forWritingTo:path)
            defer {try? handle.close()}
            try read(scan, limit:captureLimit) {try handle.write(contentsOf:$0)}
            try handle.synchronize()
        }
        return .project(file, original:original)
    }

    static func write(_ bytes: Data, original: URL?, to destination: URL) throws {
        let fm = FileManager.default
        guard !bytes.isEmpty, bytes.count <= HomeFile.maximumBytes else {throw invalid}
        if let original {
            let info = try original.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
            guard info.isRegularFile == true, info.isSymbolicLink != true, let size = info.fileSize,
                  size > 0, size <= captureLimit else {throw invalid}
        }
        let stage = try fm.url(for:.itemReplacementDirectory, in:.userDomainMask, appropriateFor:destination, create:true)
        defer {try? fm.removeItem(at:stage)}
        let temp = stage.appendingPathComponent("project.zip")
        do {
            let archive = try Archive(url:temp,accessMode:.create)
            try archive.addEntry(with:project, type:.file, uncompressedSize:Int64(bytes.count), compressionMethod:.deflate) {
                offset, count in bytes.subdata(in:Int(offset)..<(Int(offset)+count))
            }
            if let original {
                try archive.addEntry(with:capture, fileURL:original, compressionMethod:.none, bufferSize:256 << 10)
            }
        }
        try fm.setAttributes([.posixPermissions:0o600],ofItemAtPath:temp.path)
        if fm.fileExists(atPath:destination.path) {
            _ = try fm.replaceItemAt(destination,withItemAt:temp)
        } else {
            try fm.moveItem(at:temp,to:destination)
        }
    }
}
