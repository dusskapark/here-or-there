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

    private static func decode<T: Decodable>(_ type: T.Type, fd: Int32) -> T? {
        var info = stat()
        guard fstat(fd,&info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_uid == geteuid(), info.st_mode & 0o077 == 0, info.st_nlink == 1,
              (1...1024).contains(info.st_size) else { return nil }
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
        private var lease: (URL, Int32)?
        private(set) var hostName = "MCP"

        func start() throws {
            try prepare()
            guard let current = policy, !current.disabled else { throw AccessError.unavailable }
            generation = current.epoch
            let timer = DispatchSource.makeTimerSource(queue: .global(qos: .userInitiated))
            timer.schedule(deadline: .now(), repeating: .milliseconds(120), leeway: .milliseconds(15))
            timer.setEventHandler { [weak self] in
                guard let self, !self.allowed else { return }
                // readLine(), a modal picker, large writes to a stalled client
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

    static func withCommit<T>(_ body: () throws -> T) throws -> T {
        try stdio.lock.withLock {
            guard stdio.allowed else { throw AccessError.unavailable }
            return try body()
        }
    }
}
#endif
