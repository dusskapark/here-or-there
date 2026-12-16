#if os(macOS)
import Foundation
import Darwin

/// A host launches one helper per stdio connection. No daemon, public listener
/// or PID registry is needed. Only this user's private settings are shared.
enum MCPAccess {
    private struct Policy: Codable, Equatable {
        let disabled: Bool
        let epoch: UUID
        static let initial = Policy(disabled: false, epoch: UUID(uuidString: "00000000-0000-0000-0000-000000000000")!)
    }

    private struct Lease: Codable {
        let epoch: UUID
        let host: String
    }

    private enum AccessError: Error { case unavailable }

    static var supportDirectory: URL {
        let base: URL
        if let root = ProcessInfo.processInfo.environment["HERE_OR_THERE_TEST_ROOT"], root.hasPrefix("/") {
            base = URL(fileURLWithPath: root, isDirectory: true)
        } else {
            // The local plugin and editor must see the same grants, jobs and live sessions.
            // StudioDisk keeps the Debug editor's own projects separate.
            base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("Here or There", isDirectory: true)
        }
        return base
    }

    private static var directory: URL {
        supportDirectory.appendingPathComponent("MCP", isDirectory: true)
    }

    private static func privateDirectory(_ dir: URL) -> Bool {
        var info = stat()
        return lstat(dir.path, &info) == 0 && info.st_mode & S_IFMT == S_IFDIR &&
            info.st_uid == geteuid() && info.st_mode & 0o077 == 0
    }

    private static func prepare() throws {
        let dir = directory
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        guard privateDirectory(dir) else { throw AccessError.unavailable }
    }

    private static func decode<T: Decodable>(_ type: T.Type, fd: Int32, limit: Int64 = 1024) -> T? {
        var info = stat()
        guard fstat(fd,&info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_uid == geteuid(), info.st_mode & 0o077 == 0, info.st_nlink == 1,
              (1...limit).contains(info.st_size) else { return nil }
        var data = Data(count: Int(info.st_size))
        let n = data.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, $0.count) }
        guard n == data.count else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private static var policy: Policy? {
        let path = directory.appendingPathComponent("access.json")
        let fd = open(path.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        // Compatibility with installations that predate the switch. An
        // unreadable or damaged policy must never silently enable access.
        guard fd >= 0 else { return errno == ENOENT ? .initial : nil }
        defer { close(fd) }
        return decode(Policy.self, fd: fd)
    }

    static var enabled: Bool { policy?.disabled == false }

    /// Create a private file and publish only the complete record. For leases
    /// the returned descriptor holds an exclusive lock until the process ends.
    private static func publish<T: Encodable>(_ record: T, to url: URL) throws -> Int32 {
        let payload = try JSONEncoder().encode(record)
        let temp = directory.appendingPathComponent("." + UUID().uuidString)
        let fd = open(temp.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW | O_EXLOCK, 0o600)
        guard fd >= 0 else { throw AccessError.unavailable }
        let written = payload.withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) }
        guard written == payload.count, rename(temp.path,url.path) == 0 else {
            close(fd)
            unlink(temp.path)
            throw AccessError.unavailable
        }
        return fd
    }

    static func setEnabled(_ enabled: Bool) throws {
        try prepare()
        let file = directory.appendingPathComponent("access.json")
        if let current = policy, current.disabled == !enabled { return }
        // Never reuse a generation. Even a quick off/on between two watchdog
        // ticks cannot give an old host permission to resume.
        close(try publish(Policy(disabled: !enabled, epoch: UUID()), to: file))
    }

    // The host label is advisory. Access requires a random, expiring capability
    // issued by the editor, scoped to the selected scan and server generation.
    struct Project: Codable, Equatable, Sendable {
        let id, epoch, capture: UUID
        let host: String
        let model, job: UUID?
        let sections, photos: Int
        let photoAccess: UUID?
        let expires: Date
    }
    private static func readRecord<T: Decodable>(_ name: String) -> T? {
        let fd = open(directory.appendingPathComponent(name).path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        return decode(T.self,fd:fd)
    }
    private static func photoKey(_ host: String) -> UUID? {
        guard ["Codex","Claude"].contains(host) else {return nil}
        return readRecord("photos-" + host)
    }
    static func sharesPhotos(_ host: String) -> Bool { photoKey(host) != nil }
    static func setPhotos(_ allow: Bool, host: String) throws {
        guard ["Codex","Claude"].contains(host) else {throw AccessError.unavailable}
        try prepare()
        let target = directory.appendingPathComponent("photos-" + host)
        if allow {
            if !sharesPhotos(host) { close(try publish(UUID(), to:target)) }
        } else if unlink(target.path) != 0 && errno != ENOENT {
            throw AccessError.unavailable
        }
    }
    static func issue(host: String, capture: UUID, model: UUID?, job: UUID?,
                      sections: Int, photos: Int, includePhotos: Bool) throws -> Project {
        try prepare()
        guard ["Codex","Claude"].contains(host), let current = policy, !current.disabled,
              (job == nil) != (model == nil), sections > 0 else {throw AccessError.unavailable}
        let key = includePhotos ? photoKey(host) : nil
        guard !includePhotos || key != nil else {throw AccessError.unavailable}
        let ticket = Project(id: UUID(), epoch:current.epoch, capture:capture, host:host,
                             model:model, job:job, sections:sections, photos:photos, photoAccess:key,
                             expires:Date().addingTimeInterval(3600))
        close(try publish(ticket, to:directory.appendingPathComponent("project-" + host)))
        return ticket
    }
    static func sharedProject(_ id: UUID, client: String) -> Project? {
        let host = client == "ChatGPT" ? "Codex" : client
        guard ["Codex","Claude"].contains(host), let current = policy, !current.disabled,
              let p: Project = readRecord("project-" + host),
              p.host == host, p.id == id, p.epoch == current.epoch, p.expires > Date() else {return nil}
        return p
    }
    static func canReadPhotos(_ p: Project) -> Bool {
        p.photoAccess != nil && photoKey(p.host) == p.photoAccess && sharedProject(p.id,client:p.host) == p
    }
    /// Discard an undelivered prompt without revoking a newer grant or a different client.
    static func discardProject(_ ticket: Project) {
        guard readRecord("project-" + ticket.host) as Project? == ticket else {return}
        unlink(directory.appendingPathComponent("project-" + ticket.host).path)
    }

    static func revokeProjects() {
        for host in ["Codex","Claude"] { unlink(directory.appendingPathComponent("project-" + host).path) }
    }

    static var externalCount: Int { externalHosts.count }

    /// One entry per initialized, still connected external client. Host labels
    /// are advisory clientInfo values, never authority for a tool invocation.
    static var externalHosts: [String] {
        let dir = directory
        guard privateDirectory(dir), let current = policy,
              let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil,
                                                                       options: .skipsHiddenFiles) else { return [] }
        return files.compactMap { file -> String? in
            guard file.pathExtension == "session", UUID(uuidString: file.deletingPathExtension().lastPathComponent) != nil
            else { return nil }
            let fd = open(file.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
            guard fd >= 0 else { return nil }
            defer { close(fd) }
            var info = stat()
            guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
                  info.st_uid == geteuid(), info.st_nlink == 1 else { return nil }
            if flock(fd, LOCK_EX | LOCK_NB) == 0 {
                // A crashed helper releases its lock in the kernel. No process
                // lookup or signal is based on user-controlled file contents.
                unlink(file.path)
                return nil
            }
            guard errno == EWOULDBLOCK, !current.disabled, let lease = decode(Lease.self, fd: fd),
                  lease.epoch == current.epoch else { return nil }
            return lease.host
        }.sorted()
    }

    private static func host(_ name: String) -> String {
        let name = name.prefix(100).lowercased()
        if name == "here-or-there-studio" { return "Mac" }
        if name.contains("codex") { return "Codex" }
        if name.contains("claude") { return "Claude" }
        if name.contains("chatgpt") { return "ChatGPT" }
        if name.contains("cursor") { return "Cursor" }
        if name.contains("vscode") || name.contains("visual studio code") { return "VS Code" }
        return "MCP"
    }

    static let stdio = Session()

    /// Only the stdio command calls start(). A manual --import remains usable
    /// regardless of the switch. The app itself never runs this watchdog.
    final class Session: @unchecked Sendable {
        fileprivate let lock = NSLock()
        private var generation: UUID?
        private var watcher: DispatchSourceTimer?
        fileprivate var lease: (URL, Int32)?
        private(set) var hostName = "MCP"

        func start() throws {
            try prepare()
            guard let current = policy, !current.disabled else { throw AccessError.unavailable }
            generation = current.epoch
            let timer = DispatchSource.makeTimerSource(queue: .global(qos: .userInitiated))
            timer.schedule(deadline: .now(), repeating: .milliseconds(120), leeway: .milliseconds(15))
            timer.setEventHandler { [weak self] in
                guard let self, !self.allowed else { return }
                // readLine(), large writes to a stalled client
                // and CPU-bound jobs may all block the main thread. Wait only
                // for an atomic disk commit, then end this helper and its sockets.
                self.lock.lock()
                self.releaseLease()
                _exit(0)
            }
            watcher = timer
            timer.resume()
        }

        var allowed: Bool {
            guard let generation else { return true } // CLI --import
            guard let current = policy else { return false }
            return !current.disabled && current.epoch == generation
        }

        func initialized(client: String) throws {
            try lock.withLock {
                guard let generation, allowed else { throw AccessError.unavailable }
                hostName = host(client)
                guard lease == nil, client != "here-or-there-studio", client != "here-or-there-probe" else { return }
                let path = directory.appendingPathComponent(UUID().uuidString + ".session")
                lease = (path, try publish(Lease(epoch: generation, host: hostName), to: path))
            }
        }

        private func releaseLease() {
            if let (path, fd) = lease {
                unlink(path.path)
                close(fd)
                lease = nil
            }
        }

        func finish() {
            watcher?.cancel()
            lock.withLock { releaseLease() }
        }
    }

    // A live helper holds the request lock until a receipt or timeout. No delayed
    // writes to a different project after a disconnect or an MCP off/on cycle.
    private struct Offer: Codable {
        let epoch: UUID
        let expires: Date
        let data: Data
    }
    private enum Channel: String {
        case furniture, mirror
        var suffix: String {
            #if DEBUG
            return "debug-" + rawValue
            #else
            return rawValue
            #endif
        }
    }

    /// The editor owns the listener, but only while the requesting stdio
    /// process still holds its original lease. No screen data goes through MCP.
    struct MirrorGrant {
        fileprivate let session: UUID
        fileprivate let epoch: UUID
        var active: Bool {
            guard let p = policy, !p.disabled, p.epoch == epoch else { return false }
            let file = directory.appendingPathComponent(session.uuidString + ".session")
            let fd = open(file.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
            guard fd >= 0 else { return false }
            defer { close(fd) }
            guard flock(fd, LOCK_EX | LOCK_NB) != 0, errno == EWOULDBLOCK,
                  let lease = decode(Lease.self, fd: fd) else { return false }
            return lease.epoch == epoch
        }
    }

    static func requestMirror() throws -> String {
        guard let file = stdio.lock.withLock({ stdio.lease?.0 }) else { throw AccessError.unavailable }
        return try send(Data(file.deletingPathExtension().lastPathComponent.utf8), via: .mirror)
    }

    @MainActor static func receiveMirror(_ start: (MirrorGrant) -> String) {
        receive(.mirror) { bytes, epoch in
            guard let session = UUID(uuidString: String(decoding: bytes, as: UTF8.self)) else { return "failed" }
            let grant = MirrorGrant(session: session, epoch: epoch)
            return grant.active ? start(grant) : "failed"
        }
    }

    static func sendFurniture(_ data: Data) throws -> String {
        try send(data, via: .furniture)
    }

    private static func send(_ data: Data, via channel: Channel) throws -> String {
        try prepare()
        let file = directory.appendingPathComponent(UUID().uuidString).appendingPathExtension(channel.suffix)
        let reply = file.appendingPathExtension("receipt")
        let fd = try withCommit {
            guard let p = policy, !p.disabled, data.count <= 8192 else {throw AccessError.unavailable}
            return try publish(Offer(epoch:p.epoch,expires:Date().addingTimeInterval(5),data:data),to:file)
        }
        defer {unlink(file.path); unlink(reply.path); close(fd)}
        // Offers expire after five seconds. Allow time for the receipt.
        for _ in 0..<110 {
            guard stdio.allowed else { throw AccessError.unavailable }
            let ack = open(reply.path,O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
            if ack >= 0 {
                defer {close(ack)}
                return decode(String.self,fd:ack) ?? "failed"
            }
            Thread.sleep(forTimeInterval:0.05)
        }
        return "timeout"
    }

    @MainActor static func receiveFurniture(_ accept: (Data) -> String) {
        receive(.furniture) { bytes, _ in accept(bytes) }
    }

    @MainActor private static func receive(_ channel: Channel, accept: (Data, UUID) -> String) {
        while let request = take(channel) {
            request.reply(accept(request.offer.data, request.offer.epoch))
        }
    }

    private final class Request {
        let offer: Offer
        let file: URL
        let fd: Int32
        init(_ offer: Offer, _ file: URL, _ fd: Int32) {
            self.offer = offer
            self.file = file
            self.fd = fd
        }
        deinit {close(fd)}

        func reply(_ status: String) {
            if let ack = try? publish(status,to:file.appendingPathExtension("receipt")) {close(ack)}
        }
    }

    @MainActor private static func take(_ channel: Channel) -> Request? {
        guard enabled, privateDirectory(directory),
              let files = try? FileManager.default.contentsOfDirectory(at:directory,includingPropertiesForKeys:nil,
                                                                      options:.skipsHiddenFiles) else {return nil}
        for file in files where file.pathExtension == channel.suffix {
            guard UUID(uuidString:file.deletingPathExtension().lastPathComponent) != nil else {continue}
            let fd = open(file.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
            guard fd >= 0 else {continue}
            guard flock(fd,LOCK_EX | LOCK_NB) != 0, errno == EWOULDBLOCK,
                  let offer = decode(Offer.self,fd:fd,limit:16384), offer.expires > Date(),
                  let p = policy, !p.disabled, p.epoch == offer.epoch else {unlink(file.path);close(fd);continue}
            guard unlink(file.path) == 0 else {close(fd);continue}
            return Request(offer, file, fd)
        }
        return nil
    }

    static func withCommit<T>(_ body: () throws -> T) throws -> T {
        try stdio.lock.withLock {
            guard stdio.allowed else { throw AccessError.unavailable }
            return try body()
        }
    }
}
#endif
