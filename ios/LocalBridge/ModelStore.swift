import Foundation
import CryptoKit
import Darwin

typealias Fields = [String: Any]

struct BridgeIssue: Error {
    let message: String
    init(_ text: String) { message = text }
}

/// No server method accepts a path. A trusted native picker or an explicit local
/// CLI import grants one input. Only the locator and a digest survive a restart.
struct ModelStore {
    private let fm = FileManager.default
    private let base: URL
    private let resources: URL
    private let schema = 1
    private let grants = "CaptureAccess"

    init(base: URL = MCPAccess.supportDirectory) {
        self.base = base
        resources = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources")
    }

    private func exact(_ url: URL, directory: Bool) throws {
        let attr = try fm.attributesOfItem(atPath: url.path)
        let type: FileAttributeType = directory ? .typeDirectory : .typeRegular
        guard attr[.type] as? FileAttributeType == type else { throw BridgeIssue("Invalid local entry.") }
    }

    private func folder(_ name: String) throws -> URL {
        let dir = base.appendingPathComponent(name, isDirectory: true)
        for path in [base, dir] {
            try fm.createDirectory(at: path, withIntermediateDirectories: true,
                                   attributes: [.posixPermissions: 0o700])
            try exact(path, directory: true)
        }
        return dir
    }

    private func bytes(_ url: URL, limit: Int) throws -> Data {
        try exact(url, directory: false)
        let stream = try FileHandle(forReadingFrom: url)
        defer { try? stream.close() }
        guard let data = try stream.read(upToCount: limit+1), data.count <= limit else {
            throw BridgeIssue("Invalid or oversized local file.")
        }
        return data
    }

    private func json(_ value: Fields) throws -> Data {
        try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])
    }

    private func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private func fileDigest(_ url: URL) throws -> String {
        try exact(url, directory: false)
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var hash = SHA256(), size = 0
        while let chunk = try file.read(upToCount: 1 << 20), !chunk.isEmpty {
            size += chunk.count
            guard size <= 4 << 30 else { throw BridgeIssue("Capture exceeds 4 GiB.") }
            hash.update(data: chunk)
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private struct Grant: Codable {
        let libraryCopy: Bool?
        let bookmark: Data
        let hash: String
        let counts: [String:Int]
        let kind: String
        // Bookmarks always point to the selected file. A nested capture is
        // materialized privately only while a reader needs it.
        let embeddedHash: String?
    }

    private func id(for key: String) -> UUID {
        let b = Array(SHA256.hash(data: Data("here-v\(schema)-\(key)".utf8)))
        return UUID(uuid: (b[0],b[1],b[2],b[3],b[4],b[5],(b[6] & 15) | 128,b[7],
                           (b[8] & 63) | 128,b[9],b[10],b[11],b[12],b[13],b[14],b[15]))
    }

    func register(_ url: URL, libraryCopy: Bool = false) throws -> Fields {
        let kind = url.pathExtension.lowercased()
        guard url.isFileURL, ["zip", "glb"].contains(kind) else { throw BridgeIssue("Select a ZIP or GLB.") }
        let hash = try fileDigest(url)
        var counts: [String:Int]
        var embeddedHash: String?
        if kind == "zip", try VerifiedCapture.isProject(url) {
            guard case .project(let project, let original?) = try ProjectZIP.read(url) else { throw CaptureEngine.Issue.invalid }
            defer { withExtendedLifetime(original) {} }
            counts = try CaptureEngine.inspect(original.url)
            embeddedHash = try fileDigest(original.url)
            counts["designCount"] = project.space.designs.count
            counts["placementCount"] = project.space.design.items.count
            guard try fileDigest(url) == hash else { throw BridgeIssue("Project changed. Select it again.") }
        } else {
            counts = try CaptureEngine.inspect(url)
        }
        let capture = id(for: kind + hash)
        #if HOT_STORE
        let options: URL.BookmarkCreationOptions = libraryCopy ? .minimalBookmark : [.withSecurityScope, .securityScopeAllowOnlyReadAccess]
        #else
        let options: URL.BookmarkCreationOptions = .minimalBookmark
        #endif
        let bookmark = try url.bookmarkData(options: options, includingResourceValuesForKeys: nil,
                                            relativeTo: nil)
        let entry = Grant(libraryCopy: libraryCopy, bookmark: bookmark, hash: hash, counts: counts, kind: kind, embeddedHash: embeddedHash)
        let file = try folder(grants).appendingPathComponent(capture.uuidString)
        try MCPAccess.withCommit {
            try JSONEncoder().encode(entry).write(to: file, options: .atomic)
        }
        var info: Fields = counts
        info["capture_id"] = capture.uuidString
        info["kind"] = embeddedHash == nil ? kind : "project"
        info["hasProject"] = embeddedHash != nil
        info["hasCapture"] = kind == "zip"
        info["status"] = embeddedHash == nil && counts["roomCount"] == 0 ? "needs_geometry" : "ready"
        return info
    }

    private func grant(for capture: UUID) throws -> Grant {
        let file = try folder(grants).appendingPathComponent(capture.uuidString)
        let grant = try JSONDecoder().decode(Grant.self, from: bytes(file, limit: 1<<20))
        guard ["zip", "glb"].contains(grant.kind), id(for: grant.kind + grant.hash) == capture else {
            throw BridgeIssue("Invalid capture record. Select the original again.")
        }
        return grant
    }

    private func withSource<T>(_ grant: Grant, read: (URL) throws -> T) throws -> T {
        var stale = false
        var options: URL.BookmarkResolutionOptions = [.withoutMounting, .withoutUI]
        #if HOT_STORE
        if grant.libraryCopy != true { options.insert(.withSecurityScope) }
        #endif
        let url = try URL(resolvingBookmarkData: grant.bookmark, options: options,
                          relativeTo: nil, bookmarkDataIsStale: &stale)
        #if HOT_STORE
        guard grant.libraryCopy == true || url.startAccessingSecurityScopedResource() else {
            throw BridgeIssue("Select the file again to renew read access.")
        }
        defer { if grant.libraryCopy != true { url.stopAccessingSecurityScopedResource() } }
        #endif
        guard url.isFileURL, url.pathExtension.lowercased() == grant.kind,
              try fileDigest(url) == grant.hash else { throw BridgeIssue("The input changed. Select it again.") }
        return try read(url)
    }

    // Resolve the same read-only grant in the editor and in the helper. Never
    // return project data or paths to the caller over MCP.
    private func project(_ source: Grant) throws -> (HomeFile, CaptureCopy) {
        guard let hash = source.embeddedHash else { throw BridgeIssue("Choose an editable project ZIP.") }
        return try withSource(source) { url in
            guard case .project(let file, let original?) = try ProjectZIP.read(url),
                  try fileDigest(original.url) == hash, try fileDigest(url) == source.hash else {
                throw BridgeIssue("Project changed. Select it again.")
            }
            return (file, original)
        }
    }

    func project(_ capture: UUID) throws -> (HomeFile, CaptureCopy) {
        try project(grant(for: capture))
    }

    // Editor-only handoff. Do not include the bookmark or capture metadata in tool results.
    func copyCapture(_ capture: UUID, roomCount: Int, to destination: URL) throws {
        let source = try grant(for: capture)
        guard source.kind == "zip", source.counts["roomCount"] == roomCount else {
            throw BridgeIssue("Capture does not match the model.")
        }
        if source.embeddedHash != nil {
            let (_, original) = try project(source)
            try withExtendedLifetime(original) { try fm.moveItem(at: original.url, to: destination) }
        } else {
            try withSource(source) { try fm.copyItem(at: $0, to: destination) }
        }
        guard try fileDigest(destination) == (source.embeddedHash ?? source.hash) else { throw BridgeIssue("Capture changed while copying.") }
    }

    func draft(_ key: UUID, capture: UUID, room: Int, roomCount: Int) throws -> Data {
        let (_, data, record) = try model(key)
        guard room > 0, room <= roomCount,
              id(for: "\(capture.uuidString)-\(room)") == key,
              record["schema"] as? Int == schema, record["kind"] as? String == "zip",
              record["quality"] as? String == "roomplan_draft",
              record["capture_id"] as? String == capture.uuidString,
              record["room"] as? Int == room, record["roomCount"] as? Int == roomCount else {
            throw BridgeIssue("Model does not match the measured section.")
        }
        return data
    }

    func build(_ capture: UUID, room: Int) throws -> Fields {
        let grant = try grant(for: capture)
        guard room > 0, room <= (grant.counts["roomCount"] ?? 0) else {
            throw BridgeIssue("No geometry for this section. Select an available section or import a GLB.")
        }
        let model = id(for: "\(capture.uuidString)-\(room)")
        if let found = try? status(model) { return found }
        let glb: Data
        if grant.embeddedHash != nil {
            let (_, original) = try project(grant)
            glb = try withExtendedLifetime(original) { try CaptureEngine.build(original.url, room: room) }
        } else {
            glb = try withSource(grant) { url in
                let data = try CaptureEngine.build(url, room: room)
                guard try fileDigest(url) == grant.hash else { throw BridgeIssue("Capture changed while building.") }
                return data
            }
        }
        return try store(glb, id: model, details: ["kind": grant.kind, "room": room,
            "roomCount": grant.counts["roomCount"] ?? 0, "capture_id": capture.uuidString,
            "quality": grant.kind == "zip" ? "roomplan_draft" : "imported_geometry"])
    }

    func demo() throws -> Fields {
        let key = id(for: "demo")
        if let found = try? status(key) { return found }
        return try store(CaptureEngine.sample(), id: key, details: ["kind": "sample", "quality": "synthetic"])
    }

    private func commit(_ root: URL, id: UUID, write: (URL) throws -> Void) throws {
        let stage = root.appendingPathComponent(".staging-" + UUID().uuidString)
        try MCPAccess.withCommit {
            try fm.createDirectory(at: stage, withIntermediateDirectories: false, attributes:[.posixPermissions:0o700])
            defer { try? fm.removeItem(at: stage) }
            try write(stage)
            try fm.moveItem(at: stage, to: root.appendingPathComponent(id.uuidString))
        }
    }

    private func store(_ glb: Data, id: UUID, details: Fields, artifacts: URL? = nil) throws -> Fields {
        var record = details
        record["model_id"] = id.uuidString
        record["schema"] = schema
        record["sha256"] = digest(glb)
        record["units"] = "m"
        record["up"] = "+Y"
        record["created"] = ISO8601DateFormatter().string(from: Date())
        do {
            try commit(folder("Models"), id: id) { dir in
                if let artifacts {
                    var files = ["alignment.json", "report.json", "scene.json"]
                    // The worker uses cloud.ply only while constructing the scene.
                    if record["hasBlender"] as? Bool == true { files.append("Home.blend") }
                    for name in files {
                        let source = artifacts.appendingPathComponent(name)
                        try exact(source, directory:false)
                        try fm.moveItem(at:source, to:dir.appendingPathComponent(name))
                    }
                }
                try glb.write(to: dir.appendingPathComponent("model.glb"))
                try json(record).write(to: dir.appendingPathComponent("result.json"))
            }
        } catch {
            if let other = try? status(id) { return other }
            throw error
        }
        return try status(id)
    }

    private func model(_ id: UUID) throws -> (URL, Data, Fields) {
        let dir = try folder("Models").appendingPathComponent(id.uuidString)
        try exact(dir, directory: true)
        let glb = try bytes(dir.appendingPathComponent("model.glb"), limit: 32<<20)
        let receipt = dir.appendingPathComponent("result.json")
        var fields: Fields = ["kind":"mac_layout", "model_id":id.uuidString]
        if fm.fileExists(atPath: receipt.path) {
            guard let record = try JSONSerialization.jsonObject(with: bytes(receipt, limit: 64<<10)) as? Fields,
                  record["sha256"] as? String == digest(glb), record["model_id"] as? String == id.uuidString else {
                throw BridgeIssue("Model verification failed. Reimport the original.")
            }
            fields = record
        }
        return (dir,glb,fields)
    }

    func status(_ id: UUID) throws -> Fields {
        let (dir,glb,info) = try model(id)
        var result = info.filter { ["model_id","kind","quality","room","roomCount"].contains($0.key) }
        if info["quality"] as? String == "registered_home" {
            result["metrics"] = info["metrics"]
            if let review = info["photoReview"] { result["photoReview"] = review }
            else if info["sceneHash"] != nil {
                result["photoReview"] = ["status":"pending", "next":"get_project_photos"]
            }
            if info["hasBlender"] as? Bool == true {
                result["blender"] = dir.appendingPathComponent("Home.blend").path
            }
        }
        result["model"] = dir.appendingPathComponent("model.glb").path
        result["bytes"] = glb.count
        result["status"] = "saved"
        return result
    }

}

extension ModelStore {
    func registeredHome(_ key: UUID, capture: UUID, roomCount: Int) throws -> Data {
        let (_, data, row) = try model(key)
        guard let job = row["job_id"] as? String, UUID(uuidString:job) != nil,
              key == id(for:"home-v1-\(capture.uuidString)-\(job)"),
              row["schema"] as? Int == schema, row["kind"] as? String == "zip",
              row["quality"] as? String == "registered_home",
              row["capture_id"] as? String == capture.uuidString,
              row["roomCount"] as? Int == roomCount else {
            throw BridgeIssue("Model does not match the registered capture.")
        }
        return data
    }

    // A single private workspace bounds peak memory across all local clients.
    private var engine: URL { base.appendingPathComponent("Engines/reconstruction-v1") }
    private var scripts: URL {
        resources.appendingPathComponent("AIPlugins/plugins/here-or-there/skills/reconstruct/scripts")
    }

    // A raw ZIP opened by the editor has already been aligned. Save its
    // geometry and camera transforms without duplicating its point cloud.
    func cacheOpenedHome(source: URL, work: URL, data: Data, metrics: Fields) throws {
        let info = try register(source, libraryCopy:true)
        guard let raw = info["capture_id"] as? String, let capture = UUID(uuidString:raw),
              let count = info["roomCount"] as? Int, metrics["sections"] as? Int == count else {
            throw BridgeIssue("Incomplete capture.")
        }
        let job = UUID()
        let key = id(for:"home-v1-\(capture.uuidString)-\(job.uuidString)")
        _ = try store(data,id:key,details:["kind":"zip","quality":"registered_home","roomCount":count,
            "capture_id":raw,"job_id":job.uuidString,"metrics":metrics,
            "sceneHash":try fileDigest(work.appendingPathComponent("scene.json")),
            "alignmentHash":try fileDigest(work.appendingPathComponent("alignment.json"))],
            artifacts:work)
        try rememberBase(key, for:capture)
    }

    private func rememberBase(_ model:UUID, for capture:UUID) throws {
        let path = try folder("ProjectBases").appendingPathComponent(capture.uuidString)
        try Data(model.uuidString.utf8).write(to:path, options:.atomic)
    }

    // Read an existing local registration only. Browsing furniture must never
    // create a capture grant, start a reconstruction or enable photo access.
    func cachedAlignment(for source: URL, sections: Int) throws -> Data? {
        let bases = base.appendingPathComponent("ProjectBases")
        guard fm.fileExists(atPath:bases.path) else {return nil}
        try exact(bases,directory:true)
        let capture = id(for:"zip" + (try fileDigest(source)))
        let pointer = bases.appendingPathComponent(capture.uuidString)
        guard let raw = try? bytes(pointer,limit:64),
              let key = UUID(uuidString:String(decoding:raw,as:UTF8.self)) else {return nil}
        _ = try registeredHome(key,capture:capture,roomCount:sections)
        let dir = base.appendingPathComponent("Models").appendingPathComponent(key.uuidString)
        let receipt = try bytes(dir.appendingPathComponent("result.json"),limit:64<<10)
        let data = try bytes(dir.appendingPathComponent("alignment.json"),limit:2<<20)
        guard let row = try JSONSerialization.jsonObject(with:receipt) as? Fields,
              digest(data) == row["alignmentHash"] as? String else {return nil}
        return data
    }

    // Only the editor (never an external tool) registers this local scan.
    func prepareProject(_ source: URL, host:String, includePhotos:Bool) throws -> MCPAccess.Project {
        let info = try register(source,libraryCopy:true)
        guard let raw = info["capture_id"] as? String, let capture = UUID(uuidString:raw),
              let count = info["roomCount"] as? Int, count > 0 else {throw BridgeIssue("No measured sections.")}
        let pointer = try folder("ProjectBases").appendingPathComponent(raw)
        var baseID: UUID?, jobID: UUID?
        if let data = try? bytes(pointer,limit:64), let key = UUID(uuidString:String(decoding:data,as:UTF8.self)),
           (try? registeredHome(key,capture:capture,roomCount:count)) != nil {
            baseID = key
        } else {
            let started = try startHome(capture)
            jobID = (started["job_id"] as? String).flatMap(UUID.init(uuidString:))
        }
        return try MCPAccess.issue(host:host,capture:capture,model:baseID,job:jobID,sections:count,
                                   photos:info["photoCount"] as? Int ?? 0,includePhotos:includePhotos)
    }

    func sharedStatus(_ p:MCPAccess.Project) throws -> Fields {
        if let key = p.model { return try status(key) }
        guard let job = p.job else { throw BridgeIssue("No active project.") }
        return try homeStatus(job)
    }

    func startHome(_ capture: UUID) throws -> Fields {
        let source = try grant(for:capture)
        guard source.kind == "zip", let count = source.counts["roomCount"], count > 0 else {
            throw BridgeIssue("Select a ZIP with measured sections.")
        }
        let root = try folder("Reconstructions")
        let job = UUID()
        let dir = root.appendingPathComponent(job.uuidString)
        let lock = open(root.appendingPathComponent("active.lock").path,
                        O_RDWR | O_CREAT | O_EXLOCK | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC, 0o600)
        let work = root.appendingPathComponent(".work")
        guard lock >= 0 else {
            // Copying a fresh prompt while this scan is being aligned reuses
            // that job. Never attach a prompt to a different scan.
            if let raw = try? bytes(work.appendingPathComponent("owner"),limit:64),
               let owner = UUID(uuidString:String(decoding:raw,as:UTF8.self)),
               let source = try? bytes(work.appendingPathComponent("capture"),limit:64),
               source == Data(capture.uuidString.utf8),
               let state = try? homeStatus(owner), state["status"] as? String == "running" {
                return state
            }
            throw BridgeIssue("Another reconstruction is running. Wait for it to finish.")
        }
        do {
            try fm.createDirectory(at:dir, withIntermediateDirectories:false, attributes:[.posixPermissions:0o700])
            // Reclaim an interrupted session only while holding the exclusive lock.
            if fm.fileExists(atPath:work.path) {
                try exact(work,directory:true)
                try fm.removeItem(at:work)
            }
            try fm.createDirectory(at:work,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
            try Data(capture.uuidString.utf8).write(to:work.appendingPathComponent("capture"))
            try Data(job.uuidString.utf8).write(to:work.appendingPathComponent("owner"))
        } catch {
            close(lock)
            throw error
        }
        DispatchQueue.global(qos:.userInitiated).async {
            defer {try? fm.removeItem(at:work); close(lock)}
            var result: Fields
            do {
                result = try reconstruct(capture,job:job,count:count,work:work)
            } catch {
                result = ["status":"failed","reason":(error as? BridgeIssue)?.message ?? "local_processing_failed"]
            }
            result["job_id"] = job.uuidString
            try? json(result).write(to:dir.appendingPathComponent("result.json"),options:.atomic)
        }
        return ["status":"running","job_id":job.uuidString,"roomCount":count]
    }

    func homeStatus(_ job: UUID) throws -> Fields {
        let root = try folder("Reconstructions")
        let dir = root.appendingPathComponent(job.uuidString)
        try exact(dir,directory:true)
        let work = root.appendingPathComponent(".work")
        let owner = try? bytes(work.appendingPathComponent("owner"),limit:64)
        var running = owner == Data(job.uuidString.utf8)
        let lock = open(root.appendingPathComponent("active.lock").path, O_RDONLY | O_NONBLOCK | O_NOFOLLOW)
        if lock >= 0 {
            if flock(lock, LOCK_SH | LOCK_NB) == 0 {running = false}
            close(lock)
        }
        let file = dir.appendingPathComponent("result.json")
        if fm.fileExists(atPath:file.path), let row = try JSONSerialization.jsonObject(with:bytes(file,limit:1<<20)) as? Fields {
            return row
        }
        guard running else {return ["status":"interrupted","job_id":job.uuidString]}
        var row = progress(work)
        row["status"] = "running"
        row["job_id"] = job.uuidString
        return row
    }

    func progress(_ work: URL) -> Fields {
        let file = work.appendingPathComponent("progress.json")
        return (try? JSONSerialization.jsonObject(with:bytes(file,limit:4096)) as? Fields) ?? ["phase":"verifying"]
    }

    /// Use the same fixed entry point for the Mac editor and MCP.
    func bundledWorker(in work: URL) -> Process? {
        // Both the editor (--mcp-stdio) and the built-in helper live one folder
        // below Contents. Launch only the signed sibling, never a user runtime.
        let helper = resources.deletingLastPathComponent()
            .appendingPathComponent("Helpers/HereOrThereReconstruct")
        guard fm.isExecutableFile(atPath: helper.path) else { return nil }
        let task = Process()
        task.executableURL = helper
        task.currentDirectoryURL = work
        task.environment = ["HOME": work.path, "TMPDIR": work.path, "PATH": "/usr/bin:/bin"]
        task.standardInput = FileHandle.nullDevice
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        return task
    }

    private func worker(in work: URL) -> ((String) throws -> Int32)? {
        guard let task = bundledWorker(in: work) else { return nil }
        return { script in
            guard script == "reconstruct.py" else { return 1 }
            try task.run()
            task.waitUntilExit()
            return task.terminationStatus
        }
    }

    // Both entry points require a validated all-section scene before publishing a GLB.
    func completedHome(in work: URL, count: Int) throws -> (Data, Fields) {
        guard progress(work)["phase"] as? String == "geometry_ready" else {
            throw BridgeIssue("Reconstruction incomplete.")
        }
        let scene = try bytes(work.appendingPathComponent("scene.json"),limit:16<<20)
        let report = try bytes(work.appendingPathComponent("report.json"),limit:1<<20)
        guard let stats = try JSONSerialization.jsonObject(with:report) as? Fields,
              let metrics = stats["metrics"] as? Fields, metrics["sections"] as? Int == count else {
            throw BridgeIssue("Section count mismatch.")
        }
        let data: Data
        do { data = try JSONDecoder().decode(HomeScene.self,from:scene).model() }
        catch {throw BridgeIssue("unsupported_scene")}
        return (data, metrics)
    }

    private func reconstruct(_ capture: UUID, job: UUID, count: Int, work: URL) throws -> Fields {
        let input = work.appendingPathComponent("capture.zip")
        try copyCapture(capture,roomCount:count,to:input)
        guard try CaptureEngine.inspect(input)["roomCount"] == count else {throw BridgeIssue("Invalid capture.")}
        func drafts(_ reason: String) throws -> Fields {
            var sections = [Fields]()
            for i in 1...count {
                do {sections.append(try build(capture,room:i))}
                catch {sections.append(["room":i,"status":"failed"])}
            }
            var row: Fields = ["status":"needs_review","reason":reason,"roomCount":count,"sections":sections]
            row["unconnected"] = progress(work)["unconnected"]
            return row
        }
        guard let run = worker(in:work) else {return try drafts("engine_unavailable")}
        let code = try run("reconstruct.py")
        let phase = progress(work)["phase"] as? String ?? "unknown"
        if code == 2 {return try drafts(phase)}
        guard code == 0, phase == "geometry_ready" else {return try drafts("engine_failed_at_" + phase)}
        let data: Data, metrics: Fields
        do { (data, metrics) = try completedHome(in: work, count: count) }
        catch { return try drafts("unsupported_scene") }
        try data.write(to:work.appendingPathComponent("model.glb"))
        let blender = (try? run("blend.py")) == 0 && fm.fileExists(atPath:work.appendingPathComponent("Home.blend").path)
        let sceneHash = try fileDigest(work.appendingPathComponent("scene.json"))
        let key = id(for:"home-v1-\(capture.uuidString)-\(job.uuidString)")
        let stored = try store(data,id:key,details:["kind":"zip","quality":"registered_home","roomCount":count,
            "capture_id":capture.uuidString,"job_id":job.uuidString,"metrics":metrics,"sceneHash":sceneHash,"alignmentHash":try fileDigest(work.appendingPathComponent("alignment.json")),"hasBlender":blender],artifacts:work)
        try? rememberBase(key,for:capture)
        return stored
    }
}

extension ModelStore {
    static func fullHomeSpace(_ sections: [MeasuredRoom]) -> Space {
        let title = sections[0].name.replacingOccurrences(of:" · (?:촬영|Capture) [0-9]+$",with:"",options:.regularExpression)
        let suffix = Locale.preferredLanguages.first?.hasPrefix("ko") == true ? " · 전체" : " · Full home"
        return Space(name:title + suffix,candidates:sections.flatMap(\.items))
    }

}

extension ModelStore {
    func photoAudit(_ key: UUID, selected:UUID) throws -> PhotoAudit {
        let (dir,_,row) = try model(key)
        guard let count = row["roomCount"] as? Int, let hash = row["sceneHash"] as? String,
              row["capture_id"] as? String == selected.uuidString else {throw BridgeIssue("Use the new home from this selection.")}
        _ = try registeredHome(key,capture:selected,roomCount:count)
        let scene = try bytes(dir.appendingPathComponent("scene.json"),limit:16<<20)
        let alignment = try bytes(dir.appendingPathComponent("alignment.json"),limit:2<<20)
        guard digest(scene) == hash, digest(alignment) == row["alignmentHash"] as? String else {
            throw BridgeIssue("Scene changed. Rebuild before reviewing photos.")
        }
        let snapshot = try CaptureCopy {try copyCapture(selected,roomCount:count,to:$0)}
        return try PhotoAudit(id:key,scene:JSONDecoder().decode(HomeScene.self,from:scene),alignment:alignment,scan:snapshot)
    }

    func saveReview(_ audit: PhotoAudit, edits:[PhotoEdit], project: MCPAccess.Project? = nil) throws -> Fields {
        let (_,_,row) = try model(audit.id)
        guard let count = row["roomCount"] as? Int, let capture = row["capture_id"] as? String,
              var metrics = row["metrics"] as? Fields else {throw BridgeIssue("Missing registered home.")}
        let updated = try audit.revised(edits)
        let data = try updated.model()
        let job = UUID()
        let newID = id(for:"home-v1-\(capture)-\(job.uuidString)")
        let summary:Fields = ["status":"reviewed","sections":count,"previews":audit.issued.count,
                             "duplicatesMerged":edits.filter{$0.duplicate != nil}.count,
                             "added":edits.filter{$0.action == "add"}.count,"split":edits.filter{$0.action == "split"}.count,
                             "replaced":edits.filter{$0.action == "replace"}.count,"estimated":!edits.isEmpty]
        metrics["movableObjects"] = updated.items.count
        metrics["wideApplianceGroups"] = updated.items.filter {$0.kind == "laundry" && $0.size.x > 1.05}.count
        if metrics["wideApplianceGroups"] as? Int == 0 {
            metrics["reviewFlags"] = (metrics["reviewFlags"] as? [String] ?? []).filter {$0 != "verify_appliance_count"}
        }
        if let project, !MCPAccess.canReadPhotos(project) {throw BridgeIssue("Photo access ended.")}
        let evidence = try JSONSerialization.jsonObject(with:JSONEncoder().encode(edits))
        return try store(data,id:newID,details:["kind":"zip","quality":"registered_home","roomCount":count,
            "capture_id":capture,"job_id":job.uuidString,"metrics":metrics,"photoReview":summary,
            "baseModel":audit.id.uuidString,"evidence":evidence])
    }
}
