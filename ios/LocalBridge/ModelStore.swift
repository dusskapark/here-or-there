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

    init(base: URL = MCPAccess.supportDirectory) {
        self.base = base
        resources = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources")
    }

    func template(_ name: String) throws -> String {
        try String(contentsOf: resources.appendingPathComponent(name + ".html"), encoding: .utf8)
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
        let bookmark: Data
        let hash: String
        let counts: [String:Int]
        let kind: String
    }

    private func id(for key: String) -> UUID {
        let b = Array(SHA256.hash(data: Data("here-v\(schema)-\(key)".utf8)))
        return UUID(uuid: (b[0],b[1],b[2],b[3],b[4],b[5],(b[6] & 15) | 128,b[7],
                           (b[8] & 63) | 128,b[9],b[10],b[11],b[12],b[13],b[14],b[15]))
    }

    func register(_ url: URL) throws -> Fields {
        let kind = url.pathExtension.lowercased()
        guard url.isFileURL, ["zip", "glb"].contains(kind) else { throw BridgeIssue("Select a ZIP or GLB.") }
        let hash = try fileDigest(url)
        let counts = try CaptureEngine.inspect(url)
        let capture = id(for: kind + hash)
        #if HOT_STORE
        let options: URL.BookmarkCreationOptions = [.withSecurityScope, .securityScopeAllowOnlyReadAccess]
        #else
        let options: URL.BookmarkCreationOptions = .minimalBookmark
        #endif
        let bookmark = try url.bookmarkData(options: options, includingResourceValuesForKeys: nil,
                                            relativeTo: nil)
        let entry = Grant(bookmark: bookmark, hash: hash, counts: counts, kind: kind)
        let file = try folder("CaptureAccess").appendingPathComponent(capture.uuidString)
        try MCPAccess.withCommit {
            try JSONEncoder().encode(entry).write(to: file, options: .atomic)
        }
        var info: Fields = counts
        info["capture_id"] = capture.uuidString
        info["kind"] = kind
        info["status"] = counts["roomCount"] == 0 ? "needs_geometry" : "ready"
        return info
    }

    private func grant(for capture: UUID) throws -> Grant {
        let file = try folder("CaptureAccess").appendingPathComponent(capture.uuidString)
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
        options.insert(.withSecurityScope)
        #endif
        let url = try URL(resolvingBookmarkData: grant.bookmark, options: options,
                          relativeTo: nil, bookmarkDataIsStale: &stale)
        #if HOT_STORE
        guard url.startAccessingSecurityScopedResource() else {
            throw BridgeIssue("Select the file again to renew read access.")
        }
        defer { url.stopAccessingSecurityScopedResource() }
        #endif
        guard url.isFileURL, url.pathExtension.lowercased() == grant.kind,
              try fileDigest(url) == grant.hash else { throw BridgeIssue("The input changed. Select it again.") }
        return try read(url)
    }

    // Editor-only handoff. Do not include the bookmark or capture metadata in tool results.
    func copyCapture(_ capture: UUID, roomCount: Int, to destination: URL) throws {
        let source = try grant(for: capture)
        guard source.kind == "zip", source.counts["roomCount"] == roomCount else {
            throw BridgeIssue("Capture does not match the model.")
        }
        try withSource(source) { try fm.copyItem(at: $0, to: destination) }
        guard try fileDigest(destination) == source.hash else { throw BridgeIssue("Capture changed while copying.") }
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
        let glb = try withSource(grant) { url in
            let data = try CaptureEngine.build(url, room: room)
            guard try fileDigest(url) == grant.hash else { throw BridgeIssue("Capture changed while building.") }
            return data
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

    func payload(_ glb: Data, plan: Bool) throws -> Fields {
        guard !glb.isEmpty, glb.count <= 32<<20 else { throw BridgeIssue("Viewer limit is 32 MiB.") }
        let compressed = try (glb as NSData).compressed(using: .zlib) as Data
        return ["compressed":compressed.base64EncodedString(), "bytes":glb.count, "plan":plan]
    }

    private func html(_ glb: Data, plan: Bool) throws -> Data {
        let parts = try template("Viewer").components(separatedBy: "<!--LAYOUT-->")
        guard parts.count == 2, let data = try payload(glb, plan: plan)["compressed"] as? String else {
            throw BridgeIssue("Viewer template is missing or invalid.")
        }
        let tag = """
        <div id="cover"></div><script type="application/octet-stream" id="layout" data-plan="\(plan ? 1 : 0)" data-bytes="\(glb.count)">\(data)</script>
        """
        return Data((parts[0] + tag + parts[1]).utf8)
    }

    // Move completed directories into place. Never overwrite a previous layout.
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
        let view = try html(glb, plan: false)
        do {
            try commit(folder("Models"), id: id) { dir in
                if let artifacts {
                    var files = ["cloud.ply", "alignment.json", "report.json"]
                    if record["hasBlender"] as? Bool == true { files.append("Home.blend") }
                    for name in files {
                        let source = artifacts.appendingPathComponent(name)
                        try exact(source, directory:false)
                        try fm.moveItem(at:source, to:dir.appendingPathComponent(name))
                    }
                }
                try glb.write(to: dir.appendingPathComponent("model.glb"))
                try view.write(to: dir.appendingPathComponent("Preview.html"))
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
        let path = dir.appendingPathComponent("Preview.html")
        try exact(path, directory: false)
        if info["quality"] as? String == "registered_home" {
            result["metrics"] = info["metrics"]
            if info["hasBlender"] as? Bool == true {
                result["blender"] = dir.appendingPathComponent("Home.blend").path
            }
        }
        result["preview"] = path.path
        result["model"] = dir.appendingPathComponent("model.glb").path
        result["bytes"] = glb.count
        result["status"] = "saved"
        return result
    }

    func card(_ id: UUID, plan: Bool) throws -> Fields {
        let (_, glb, _) = try model(id)
        return try payload(CaptureEngine.clean(glb, empty: false), plan: plan)
    }

    func localPage(_ id: UUID, plan: Bool) throws -> Data {
        let (_, glb, _) = try model(id)
        return try html(CaptureEngine.clean(glb, empty: false), plan: plan)
    }

    func share(_ id: UUID, empty: Bool, plan: Bool, host: String) throws -> Fields {
        let (_, bytes, _) = try model(id)
        if empty {
            let meshes = try SceneGeometry.loadGLB(bytes)
            guard meshes.contains(where: { ["base","low","upper","loft"].contains($0.layer) }) else {
                throw BridgeIssue("Cannot confirm a separate building layer. Review the untagged GLB in the editor first.")
            }
        }
        let glb = try CaptureEngine.clean(bytes, empty: empty)
        let page = try html(glb, plan: plan)
        let artifact = host == "artifacts"
        guard !artifact || page.count <= 16<<20 else {
            throw BridgeIssue("Artifact HTML exceeds 16 MiB. Try empty or use Sites. No upload was made.")
        }
        let key = UUID()
        let release = try folder("Exports")
        let file = artifact ? "index.html" : "dist/index.html"
        try commit(release, id:key) { dir in
            if !artifact { try fm.createDirectory(at: dir.appendingPathComponent("dist"), withIntermediateDirectories:false) }
            try page.write(to: dir.appendingPathComponent(file))
        }
        let dir = release.appendingPathComponent(key.uuidString)
        return ["status":"local_only", "target":host, "file":dir.appendingPathComponent(file).path,
                "bytes":page.count, "empty":empty, "plan":plan, "sha256":digest(page)]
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

    #if !HOT_STORE
    // A single private workspace bounds peak memory across all local clients.
    private var engine: URL { base.appendingPathComponent("Engines/reconstruction-v1") }
    private var scripts: URL {
        resources.appendingPathComponent("AIPlugins/plugins/here-or-there/skills/reconstruct/scripts")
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
        guard lock >= 0 else {throw BridgeIssue("Another reconstruction is running. Poll its job first.")}
        let work = root.appendingPathComponent(".work")
        do {
            try fm.createDirectory(at:dir, withIntermediateDirectories:false, attributes:[.posixPermissions:0o700])
            // Reclaim an interrupted session only while holding the exclusive lock.
            if fm.fileExists(atPath:work.path) {
                try exact(work,directory:true)
                try fm.removeItem(at:work)
            }
            try fm.createDirectory(at:work,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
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

    private func progress(_ work: URL) -> Fields {
        let file = work.appendingPathComponent("progress.json")
        return (try? JSONSerialization.jsonObject(with:bytes(file,limit:4096)) as? Fields) ?? ["phase":"verifying"]
    }

    private func reconstruct(_ capture: UUID, job: UUID, count: Int, work: URL) throws -> Fields {
        let input = work.appendingPathComponent("capture.zip")
        try copyCapture(capture,roomCount:count,to:input)
        guard try CaptureEngine.inspect(input)["roomCount"] == count else {throw BridgeIssue("Invalid capture.")}
        let python = engine.appendingPathComponent("bin/python3")
        func run(_ script: String) throws -> Int32 {
            let task = Process()
            task.executableURL = python
            task.arguments = ["-I","-B","-u",scripts.appendingPathComponent(script).path]
            task.currentDirectoryURL = work
            task.environment = ["HOME":work.path,"PATH":"/usr/bin:/bin","TMPDIR":work.path]
            task.standardInput = FileHandle.nullDevice
            task.standardOutput = FileHandle.nullDevice
            task.standardError = FileHandle.nullDevice
            try task.run()
            task.waitUntilExit()
            return task.terminationStatus
        }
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
        guard fm.isExecutableFile(atPath:python.path) else {return try drafts("engine_unavailable")}
        let code = try run("reconstruct.py")
        let phase = progress(work)["phase"] as? String ?? "unknown"
        if code == 2 {return try drafts(phase)}
        guard code == 0, phase == "geometry_ready" else {return try drafts("engine_failed_at_" + phase)}
        let scene = try bytes(work.appendingPathComponent("scene.json"),limit:16<<20)
        let report = try bytes(work.appendingPathComponent("report.json"),limit:1<<20)
        guard let stats = try JSONSerialization.jsonObject(with:report) as? Fields,
              let metrics = stats["metrics"] as? Fields, metrics["sections"] as? Int == count else {
            throw BridgeIssue("Section count mismatch.")
        }
        let data: Data
        do { data = try JSONDecoder().decode(HomeScene.self,from:scene).model() }
        catch {return try drafts("unsupported_scene")}
        try data.write(to:work.appendingPathComponent("model.glb"))
        let blender = (try? run("blend.py")) == 0 && fm.fileExists(atPath:work.appendingPathComponent("Home.blend").path)
        let key = id(for:"home-v1-\(capture.uuidString)-\(job.uuidString)")
        return try store(data,id:key,details:["kind":"zip","quality":"registered_home","roomCount":count,
            "capture_id":capture.uuidString,"job_id":job.uuidString,"metrics":metrics,"hasBlender":blender],artifacts:work)
    }
    #endif
}
