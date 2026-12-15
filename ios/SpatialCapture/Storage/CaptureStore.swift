import Foundation
import CryptoKit
import ZIPFoundation

/// The UI receives counts and a snapshot token, never an editable deletion list.
struct CaptureDeletionPreview: Identifiable, Sendable {
    let id = UUID()
    let projectID: UUID?
    fileprivate var fingerprint = Data()
    fileprivate init(projectID: UUID?) { self.projectID = projectID }
    fileprivate(set) var projectCount = 0
    fileprivate(set) var shotCount = 0
    fileprivate(set) var roomPlanCount = 0
    fileprivate(set) var noteCount = 0
    fileprivate(set) var exportCount = 0
    fileprivate(set) var fileCount = 0
    fileprivate(set) var byteCount: Int64 = 0
    var isEmpty: Bool { shotCount + roomPlanCount + noteCount + fileCount == 0 }
}

/// Hold during live capture or sharing, including gaps between disk writes.
final class CaptureActivity: Sendable {
    private let finish: @Sendable () -> Void
    fileprivate init(finish: @escaping @Sendable () -> Void) { self.finish = finish }
    deinit { finish() }
}

/// CaptureStore is a value type and multiple views can open the same library.
private final class CaptureAccess: @unchecked Sendable {
    let lock = NSLock()
    private var counts: [URL: Int] = [:]

    func activity(_ url: URL) -> CaptureActivity {
        lock.withLock { counts[url, default: 0] += 1 }
        return CaptureActivity {
            self.lock.withLock {
                self.counts[url, default: 0] -= 1
                if self.counts[url] == 0 { self.counts[url] = nil }
            }
        }
    }

    /// Only called while holding lock.
    func isBusy(_ url: URL) -> Bool { counts[url] != nil }
}

/// Write one project serially. Assets are immutable and the manifest is committed last.
/// No file is added to Photos, shared Documents, or iCloud backup.
struct CaptureStore: Sendable {
    private static let access = CaptureAccess()
    private let root: URL
    private let exports: URL

    init(root: URL? = nil) {
        let fm = FileManager.default
        self.root = root ?? fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SpatialCapture", isDirectory: true)
        // Custom roots (including UI tests) must never see the real app's temporary exports.
        exports = (root ?? fm.temporaryDirectory).appendingPathComponent("SpatialCaptureExports", isDirectory: true)
    }

    func captureActivity(for id: UUID) -> CaptureActivity {
        Self.access.activity(directory(id).standardizedFileURL)
    }

    private func directory(_ id: UUID) -> URL {
        root.appendingPathComponent(id.uuidString, isDirectory: true)
    }

    func url(_ relative: String, in project: Project) -> URL {
        directory(project.id).appendingPathComponent(Self.validPath(relative) ? relative : "invalid-path")
    }

    func url(_ relative: String, in project: ProjectSummary) -> URL {
        directory(project.id).appendingPathComponent(Self.validPath(relative) ? relative : "invalid-path")
    }

    private func projectIDs() throws -> [UUID] {
        try prepareDirectory(root)
        return try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .compactMap { UUID(uuidString: $0.lastPathComponent) }
    }

    func create(name: String, rooms: [String], minutes: Int) throws -> Project {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let names = rooms.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard !title.isEmpty, !names.isEmpty, Set(names).count == names.count, minutes >= 0 else {
            throw StoreError.invalidProject
        }
        var project = Project(name: title, minutes: minutes, mirrored: false, rooms: names)
        try commit(&project, files: [:])
        return project
    }

    func load(_ id: UUID) throws -> Project {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let file = directory(id).appendingPathComponent("manifest.json")
        var project = try decoder.decode(Project.self, from: Data(contentsOf: file))
        guard project.schemaVersion == 1, project.id == id else { throw StoreError.invalidManifest }
        if project.role == nil { project.role = project.isSampleLayout ? .sampleLayout : .custom }
        if let epoch = project.updatedEpoch { project.updatedAt = Date(timeIntervalSince1970: epoch) }
        return project
    }

    func summaries() throws -> [ProjectSummary] {
        try projectIDs().map { ProjectSummary(try load($0)) }.sorted { $0.updatedAt > $1.updatedAt }
    }

    func list() throws -> [Project] {
        try projectIDs().map(load).sorted { $0.updatedAt > $1.updatedAt }
    }

    func save(_ project: Project) throws {
        var snapshot = project
        try commit(&snapshot, files: [:])
    }

    func attachBlueprint(_ file: URL, to project: inout Project) throws {
        let scoped = file.startAccessingSecurityScopedResource()
        defer { if scoped { file.stopAccessingSecurityScopedResource() } }
        let ext = file.pathExtension.lowercased()
        guard !ext.isEmpty, ext.count <= 12, ext.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) })
        else { throw StoreError.invalidBlueprint }
        let path = "plans/\(UUID()).\(ext)"
        var snapshot = project
        snapshot.blueprint = path
        let data = try Data(contentsOf: file, options: .mappedIfSafe)
        guard !data.isEmpty else { throw StoreError.invalidBlueprint }
        try commit(&snapshot, files: [path: data])
        project = snapshot
    }

    func append(_ frame: SensorFrame, room: String, segment: UUID, important: Bool,
                to project: inout Project) throws {
        let shot = CaptureShot(frame, room: room, segment: segment, important: important)
        guard CaptureZoom(rawValue: frame.zoom) != nil,
              frame.tracking != "supplemental" || (frame.zoom == 0.5 && frame.transform == nil && frame.depth == nil),
              frame.width > 0, frame.height > 0, (1...8).contains(frame.orientation),
              !frame.jpeg.isEmpty, !frame.thumbnail.isEmpty,
              frame.transform == nil || frame.transform?.count == 16,
              frame.intrinsics == nil || frame.intrinsics?.count == 9 else { throw StoreError.invalidFrame }
        var files = [shot.photo: frame.jpeg, shot.thumbnail: frame.thumbnail]
        if let path = shot.depth, let depth = frame.depth {
            guard let w = frame.depthWidth, let h = frame.depthHeight, (1...16384).contains(w),
                  (1...16384).contains(h), depth.count == w * h * 4 else { throw StoreError.invalidFrame }
            files[path] = depth
            if let path = shot.confidence, let confidence = frame.confidence {
                guard confidence.count == w * h else { throw StoreError.invalidFrame }
                files[path] = confidence
            }
        } else if frame.confidence != nil {
            throw StoreError.invalidFrame
        }
        var snapshot = project
        snapshot.shots.append(shot)
        try commit(&snapshot, files: files)
        project = snapshot
    }

    func addRoomPlan(_ data: Data, segment: UUID, to project: inout Project) throws {
        guard try JSONSerialization.jsonObject(with: data) is [String: Any] else { throw StoreError.invalidFrame }
        let id = UUID()
        let path = "rooms/\(id).json"
        var snapshot = project
        snapshot.roomPlans.append(RoomPlanRecord(id: id, segment: segment, date: Date(), file: path))
        try commit(&snapshot, files: [path: data])
        project = snapshot
    }

    private func commit(_ snapshot: inout Project, files: [String: Data]) throws {
        try Self.access.lock.withLock {
            try checkGeneration(snapshot)
            try write(&snapshot, files: files)
        }
    }

    private struct Generation: Decodable { let captureGeneration: UUID? }

    private func checkGeneration(_ snapshot: Project) throws {
        let file = url("manifest.json", in: snapshot)
        if FileManager.default.fileExists(atPath: file.path) {
            let saved = try JSONDecoder().decode(Generation.self, from: Data(contentsOf: file))
            guard saved.captureGeneration == snapshot.captureGeneration else { throw StoreError.stale }
        }
    }

    private func write(_ snapshot: inout Project, files: [String: Data]) throws {
        try prepareDirectory(root)
        try prepareDirectory(directory(snapshot.id))
        snapshot.updatedAt = Date()
        snapshot.updatedEpoch = snapshot.updatedAt.timeIntervalSince1970
        let manifest = try Self.encode(snapshot)
        var staged = [URL]()
        do {
            for (path, data) in files {
                let target = url(path, in: snapshot)
                try prepareDirectory(target.deletingLastPathComponent())
                try data.write(to: target, options: Self.protection)
                staged.append(target)
            }
            try manifest.write(to: url("manifest.json", in: snapshot), options: Self.protection)
        } catch {
            for file in staged { try? FileManager.default.removeItem(at: file) }
            throw error
        }
    }

    /// Exporting a value snapshot is safe while new shots are appended to the on-disk project.
    /// Caller removes the temporary URL after the share sheet completes.
    func export(_ project: Project) throws -> URL {
        let activity = captureActivity(for: project.id)
        defer { withExtendedLifetime(activity) {} }
        try checkGeneration(project)
        let fm = FileManager.default
        try prepareDirectory(exports)
        // A cancelled share can outlive its originating process. Expire this project's copies only.
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .contentModificationDateKey]
        for file in try fm.contentsOfDirectory(at: exports, includingPropertiesForKeys: Array(keys))
            where Self.isCaptureArchive(file) {
            if let info = try? file.resourceValues(forKeys: keys), info.isRegularFile == true,
               let date = info.contentModificationDate, date.timeIntervalSinceNow < -86400,
               exportOwner(file) == project.id {
                try? fm.removeItem(at: file)
            }
        }
        let output = exports.appendingPathComponent("SpatialCapture-\(UUID().uuidString.prefix(8)).zip")
        do {
            let archive = try Archive(url: output, accessMode: .create)
            var hashes = [String: String]()
            func add(_ name: String, _ data: Data) throws {
                guard !data.isEmpty, hashes[name] == nil else { throw StoreError.invalidManifest }
                try archive.addEntry(with: name, type: .file, uncompressedSize: Int64(data.count),
                                     permissions: 0o600, compressionMethod: name.hasSuffix(".jpg") ? .none : .deflate) {
                    position, size in
                    data.subdata(in: Int(position)..<(Int(position) + size))
                }
                hashes[name] = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            }
            try add("manifest.json", Self.encode(project))
            for path in project.assetPaths {
                try autoreleasepool {
                    guard Self.validPath(path), path != "checksums.json" else { throw StoreError.invalidManifest }
                    let source = url(path, in: project)
                    guard try source.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true
                    else { throw StoreError.invalidManifest }
                    try add(path, Data(contentsOf: source, options: .mappedIfSafe))
                }
            }
            try add("checksums.json", Self.encode(hashes))
            return output
        } catch {
            try? fm.removeItem(at: output)
            throw error
        }
    }

    // MARK: - Explicit capture removal

    func captureDeletionPreview(projectID: UUID? = nil) throws -> CaptureDeletionPreview {
        try Self.access.lock.withLock { try inventory(for: projectID).preview }
    }

    func deleteCaptures(confirming preview: CaptureDeletionPreview) throws {
        try Self.access.lock.withLock {
            let current = try inventory(for: preview.projectID)
            guard current.preview.fingerprint == preview.fingerprint else { throw StoreError.stale }
            guard !current.preview.isEmpty else { return }
            var failed = false
            // Commit an empty manifest before unlinking anything. If the app is interrupted,
            // remaining files stay discoverable by the next inventory, even with zero shots.
            for id in current.projects {
                do {
                    var project = try load(id)
                    project.shots.removeAll()
                    project.roomPlans.removeAll()
                    project.notes.removeAll()
                    project.captureGeneration = UUID()
                    try write(&project, files: [:])
                } catch {
                    failed = true
                    continue // the old manifest still needs all of its assets
                }
                for file in current.files[id] ?? [] {
                    do { try FileManager.default.removeItem(at: file) }
                    catch { failed = true }
                }
            }
            // A full-library cleanup may also find interrupted exports with no readable owner.
            for file in current.orphans {
                do { try FileManager.default.removeItem(at: file) }
                catch { failed = true }
            }
            if failed { throw StoreError.partial }
        }
    }

    private struct Inventory {
        var preview: CaptureDeletionPreview
        var projects = Set<UUID>()
        var files: [UUID: [URL]] = [:]
        var orphans: [URL] = []
    }

    private func inventory(for id: UUID?) throws -> Inventory {
        let fm = FileManager.default
        let ids = try id.map { [$0] } ?? projectIDs().sorted { $0.uuidString < $1.uuidString }
        var result = Inventory(preview: CaptureDeletionPreview(projectID: id))
        var hash = SHA256()
        hash.update(data: Data(root.standardizedFileURL.path.utf8))
        let keys: Set<URLResourceKey> = [.isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey, .contentModificationDateKey]

        func contents(_ folder: URL) throws -> [URL] {
            guard fm.fileExists(atPath: folder.path) else { return [] }
            guard try folder.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true
            else { throw StoreError.invalidManifest }
            return try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys))
                .sorted { $0.path < $1.path }
        }
        func include(_ file: URL, for owner: UUID?) throws {
            let meta = try file.resourceValues(forKeys: keys)
            guard meta.isSymbolicLink != true, meta.isRegularFile == true, let bytes = meta.fileSize
            else { throw StoreError.invalidManifest }
            let modified = meta.contentModificationDate?.timeIntervalSince1970 ?? 0
            hash.update(data: Data("\(file.path)|\(bytes)|\(modified)".utf8))
            result.preview.fileCount += 1
            result.preview.byteCount += Int64(bytes)
            if let owner {
                result.projects.insert(owner)
                result.files[owner, default: []].append(file)
            } else {
                result.orphans.append(file)
            }
        }
        for owner in ids {
            let folder = directory(owner)
            guard !Self.access.isBusy(folder.standardizedFileURL) else { throw StoreError.busy }
            guard try folder.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true
            else { throw StoreError.invalidManifest }
            var project = try load(owner)
            let data = try Data(contentsOf: url("manifest.json", in: project))
            hash.update(data: data)
            if !project.shots.isEmpty || !project.roomPlans.isEmpty || !project.notes.isEmpty {
                result.projects.insert(owner)
                result.preview.shotCount += project.shots.count
                result.preview.roomPlanCount += project.roomPlans.count
                result.preview.noteCount += project.notes.count
                project.shots.removeAll()
                project.roomPlans.removeAll()
                project.notes.removeAll()
                result.preview.byteCount += Int64(max(0, data.count - (try Self.encode(project)).count))
            }
            // Never delete plans or use manifest-provided paths as deletion instructions.
            for name in ["photos", "thumbnails", "depth", "confidence", "rooms"] {
                for file in try contents(folder.appendingPathComponent(name, isDirectory: true)) {
                    try include(file, for: owner)
                }
            }
        }
        for file in try contents(exports) where Self.isCaptureArchive(file) {
            guard try file.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true
            else { throw StoreError.invalidManifest }
            let owner = exportOwner(file)
            if let id, id != owner { continue }
            try include(file, for: owner.flatMap { ids.contains($0) ? $0 : nil })
            result.preview.exportCount += 1
        }
        result.preview.projectCount = result.projects.count
        result.preview.fingerprint = Data(hash.finalize())
        return result
    }

    private static func isCaptureArchive(_ file: URL) -> Bool {
        let prefix = "SpatialCapture-"
        let name = file.deletingPathExtension().lastPathComponent
        let suffix = name.dropFirst(prefix.count)
        return file.pathExtension == "zip" && name.hasPrefix(prefix)
            && suffix.count == 8 && suffix.allSatisfy(\.isHexDigit)
    }

    private func exportOwner(_ file: URL) -> UUID? {
        // ZIPs use a random suffix. Check ownership in the embedded manifest without unpacking photos.
        struct Owner: Decodable { let id: UUID }
        guard let archive = try? Archive(url: file, accessMode: .read, pathEncoding: nil),
              let entry = archive["manifest.json"], entry.uncompressedSize <= 32 * 1024 * 1024
        else { return nil }
        var data = Data()
        guard (try? archive.extract(entry) { data.append($0) }) != nil else { return nil }
        return try? JSONDecoder().decode(Owner.self, from: data).id
    }

    private static func encode<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(value)
    }

    private static func validPath(_ path: String) -> Bool {
        !path.contains("\\") && !path.split(separator: "/", omittingEmptySubsequences: false)
            .contains { $0.isEmpty || $0 == ".." || $0 == "." }
    }

    #if os(iOS)
    private static let protection: Data.WritingOptions = [.atomic, .completeFileProtection]
    #else
    private static let protection: Data.WritingOptions = [.atomic]
    #endif

    private func prepareDirectory(_ directory: URL) throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: directory.path) {
            let info = try directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard info.isDirectory == true, info.isSymbolicLink != true else { throw StoreError.invalidManifest }
            return
        }
        var attributes: [FileAttributeKey: Any] = [.posixPermissions: 0o700]
        #if os(iOS)
        attributes[.protectionKey] = FileProtectionType.complete
        #endif
        try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: attributes)
        var url = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try url.setResourceValues(values)
    }

    private enum StoreError: LocalizedError {
        case invalidManifest, invalidBlueprint, invalidFrame, invalidProject, stale, partial, busy
        var errorDescription: String? {
            switch self {
            case .invalidManifest: L10n.text("프로젝트 파일이 손상되었거나 지원되지 않는 형식이에요.")
            case .invalidBlueprint: L10n.text("평면도 파일을 확인해 주세요.")
            case .invalidFrame: L10n.text("촬영 자료가 완전하지 않아 저장하지 못했어요. 한 번 더 촬영해 주세요.")
            case .invalidProject: L10n.text("프로젝트 이름과 중복되지 않는 공간 이름을 입력해 주세요.")
            case .stale: L10n.text("촬영 자료가 변경됐어요. 목록을 새로 확인해 주세요.")
            case .partial: L10n.text("삭제되지 않은 자료가 있어요. 남은 용량을 확인하고 다시 시도해 주세요.")
            case .busy: L10n.text("촬영 또는 공유가 끝난 후 다시 시도해 주세요.")
            }
        }
    }
}
