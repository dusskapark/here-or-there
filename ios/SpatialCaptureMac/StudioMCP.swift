import Foundation
import Observation
import Darwin

/// The editor owns exactly one local helper. Connections from Codex and Claude
/// have independent processes and are never terminated by this controller.
@MainActor @Observable
final class StudioMCP {
    private(set) var running = false
    private(set) var busy = false
    var problem: String?

    @ObservationIgnored private let io = DispatchQueue(label: "HereOrThere.StudioMCP", qos: .userInitiated)
    @ObservationIgnored private let helper: URL
    @ObservationIgnored private let testRoot: URL?
    @ObservationIgnored private let timeout: TimeInterval
    @ObservationIgnored private var connection: StudioConnection?

    init(helper: URL = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/HereOrThereMCP"),
         testRoot: URL? = nil, timeout: TimeInterval = 12) {
        self.helper = helper
        self.testRoot = testRoot
        self.timeout = timeout
    }

    func start() async {
        guard connection == nil, !Task.isCancelled else { return }
        let session = StudioConnection(queue: io, timeout: timeout) { [weak self] id, error in
            Task { @MainActor in
                guard self?.connection?.id == id else { return }
                self?.disconnect(error)
            }
        }
        connection = session
        busy = true
        problem = nil
        do {
            try await withTaskCancellationHandler {
                try await session.open(helper, testRoot: testRoot)
                try Task.checkCancellation()
            } onCancel: { session.stop() }
            guard connection === session else { return }
            running = true
            busy = false
        } catch {
            if connection === session { disconnect(error) }
        }
    }

    func stop() { disconnect(nil) }

    private func disconnect(_ error: Error?) {
        connection?.stop()
        connection = nil
        running = false
        busy = false
        problem = error is CancellationError ? nil : error?.localizedDescription
    }

    func sample() async throws -> UUID {
        guard case .model(let id) = try await call(.sample) else {throw StudioMCPError.invalid}
        return id
    }

    func preview(_ id: UUID, plan: Bool) async throws -> URL {
        guard case .browser(let url) = try await call(.preview(id,plan)) else {throw StudioMCPError.invalid}
        return url
    }

    private func call(_ step: StudioConnection.Step) async throws -> StudioConnection.Reply {
        guard running, let session = connection else { throw StudioMCPError.offline }
        guard !busy else { throw StudioMCPError.inProgress }
        try Task.checkCancellation()
        busy = true
        problem = nil
        do {
            let model = try await withTaskCancellationHandler {
                let id = try await session.call(step)
                try Task.checkCancellation()
                return id
            } onCancel: { session.stop() }
            guard connection === session else { throw CancellationError() }
            busy = false
            return model
        } catch {
            if connection === session {
                if let error = error as? StudioMCPError, error == .sample || error == .preview {
                    // The server returned a well-formed tool error. It can service a retry.
                    busy = false
                    problem = error.localizedDescription
                } else {
                    disconnect(error)
                }
            }
            throw error
        }
    }

    deinit { connection?.stop() }
}

private enum StudioMCPError: LocalizedError {
    case offline, inProgress, launch, ended, invalid, missingTool, timeout, sample, preview

    var errorDescription: String? {
        switch self {
        case .offline: AIText.pick("먼저 로컬 MCP를 시작하세요.", "Start the local MCP service first.")
        case .inProgress: AIText.pick("이전 작업을 마치는 중입니다.", "Another request is in progress.")
        case .launch: AIText.pick("앱에 포함된 MCP 도우미를 시작하지 못했습니다.", "Could not start the bundled MCP helper.")
        case .ended: AIText.pick("로컬 MCP 연결이 종료되었습니다.", "The local MCP connection closed.")
        case .invalid: AIText.pick("MCP 도우미의 응답을 확인할 수 없습니다.", "The MCP helper sent an invalid response.")
        case .missingTool: AIText.pick("MCP 도구 목록에 가상 거실이 없습니다.", "The MCP helper does not offer the sample room tool.")
        case .timeout: AIText.pick("MCP 응답 시간이 초과되었습니다. 다시 시작해 주세요.", "The MCP helper timed out. Restart it and try again.")
        case .preview: AIText.pick("미리보기를 열 수 없습니다. 저장한 모델을 확인하세요.", "Could not open a preview. Check the saved model.")
        case .sample: AIText.pick("가상 거실을 만들 수 없습니다. 로컬 작업 폴더를 확인하세요.", "Could not create the sample room. Check the local models folder.")
        }
    }
}

/// All mutable process, framing and continuation state lives on the controller's
/// serial I/O queue. The same queue serializes teardown before a future launch.
private final class StudioConnection: @unchecked Sendable {
    typealias JSON = [String: Any]
    enum Step: Sendable { case initialize, tools, sample, preview(UUID,Bool) }
    enum Reply: Sendable {case ready, model(UUID), browser(URL)}

    let id = UUID()
    private let queue: DispatchQueue
    private let timeout: TimeInterval
    private let failed: @Sendable (UUID, StudioMCPError) -> Void
    private let process = Process()
    private let terminated = DispatchSemaphore(value: 0)
    private var writer: FileHandle?
    private var reader: DispatchSourceRead?
    private var buffer = Data()
    private var requestID = 0
    private var step: Step?
    private var pending: CheckedContinuation<Reply, Error>?
    private var closed = false

    init(queue: DispatchQueue, timeout: TimeInterval, failed: @escaping @Sendable (UUID, StudioMCPError) -> Void) {
        self.queue = queue
        self.timeout = timeout
        self.failed = failed
    }

    func open(_ helper: URL, testRoot: URL?) async throws {
        let _: Reply = try await withCheckedThrowingContinuation { continuation in
            queue.async { [self] in
                guard !closed else { continuation.resume(throwing: CancellationError()); return }
                pending = continuation
                do {
                    try launch(helper, testRoot: testRoot)
                    try request(.initialize, "initialize", [
                        "protocolVersion":"2025-11-25",
                        "capabilities": JSON(),
                        "clientInfo":["name":"here-or-there-studio", "version":"1.0"]
                    ])
                } catch { finish(.launch) }
            }
        }
    }

    func call(_ step: Step) async throws -> Reply {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { [self] in
                guard !closed else { continuation.resume(throwing: CancellationError()); return }
                pending = continuation
                do {
                    switch step {
                    case .sample: try request(step, "tools/call", ["name":"sample_room","arguments":JSON()])
                    case .preview(let id,let plan):
                        let args: JSON = ["model_id":id.uuidString,"browser":true,"plan":plan]
                        try request(step,"tools/call",["name":"preview_model","arguments":args])
                    default: finish(.invalid)
                    }
                } catch { finish(.ended) }
            }
        }
    }

    func stop() { queue.async { [self] in finish(nil) } }

    private func launch(_ helper: URL, testRoot: URL?) throws {
        let input = Pipe(), output = Pipe()
        let write = input.fileHandleForWriting, read = output.fileHandleForReading
        // Never change SIGPIPE disposition for the whole app. A stale peer must
        // cause a local write error, not terminate the editor.
        guard fcntl(write.fileDescriptor, F_SETNOSIGPIPE, 1) == 0,
              fcntl(write.fileDescriptor, F_SETFL, O_NONBLOCK) == 0,
              fcntl(read.fileDescriptor, F_SETFL, O_NONBLOCK) == 0 else { throw StudioMCPError.launch }
        process.executableURL = helper
        process.arguments = ["--stdio"]
        if let testRoot {
            var environment = ProcessInfo.processInfo.environment
            environment["HERE_OR_THERE_TEST_ROOT"] = testRoot.path
            process.environment = environment
        }
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { [terminated] _ in terminated.signal() }
        try process.run()
        writer = write
        let source = DispatchSource.makeReadSource(fileDescriptor: read.fileDescriptor, queue: queue)
        source.setEventHandler { [weak self] in self?.consume(read.fileDescriptor) }
        source.setCancelHandler { try? read.close() }
        reader = source
        source.resume()
    }

    private func send(_ message: JSON) throws {
        guard let writer else { throw StudioMCPError.ended }
        var data = try JSONSerialization.data(withJSONObject: message)
        data.append(10)
        try writer.write(contentsOf: data)
    }

    private func request(_ step: Step, _ method: String, _ params: JSON) throws {
        requestID += 1
        self.step = step
        try send(["jsonrpc":"2.0", "id":requestID, "method":method, "params":params])
        queue.asyncAfter(deadline: .now() + timeout) { [weak self, requestID] in
            guard let self, self.step != nil, self.requestID == requestID else { return }
            self.finish(.timeout)
        }
    }

    private func consume(_ fd: Int32) {
        guard !closed else { return }
        var bytes = [UInt8](repeating:0, count:16_384)
        let count = Darwin.read(fd, &bytes, bytes.count)
        if count < 0 && (errno == EAGAIN || errno == EINTR) { return }
        guard count > 0 else { finish(buffer.isEmpty ? .ended : .invalid); return }
        buffer.append(contentsOf: bytes.prefix(count))
        do {
            let limit = 1 << 20
            while let newline = buffer.firstIndex(of:10) {
                guard newline - buffer.startIndex <= limit else { throw StudioMCPError.invalid }
                let line = buffer[..<newline]
                buffer.removeSubrange(...newline)
                try receive(line)
            }
            if buffer.count > limit { throw StudioMCPError.invalid }
        } catch {
            finish(error as? StudioMCPError ?? .invalid)
        }
    }

    private func receive(_ line: Data) throws {
        guard let response = try JSONSerialization.jsonObject(with: line) as? JSON,
              response["jsonrpc"] as? String == "2.0" else { throw StudioMCPError.invalid }
        if response["id"] == nil, let method = response["method"] as? String,
           method.hasPrefix("notifications/"), response["result"] == nil, response["error"] == nil { return }
        guard let step, let id = response["id"] as? NSNumber, CFGetTypeID(id) != CFBooleanGetTypeID(),
              id == NSNumber(value:requestID), response["method"] == nil,
              response["error"] == nil, let result = response["result"] as? JSON else {
            throw StudioMCPError.invalid
        }
        switch step {
        case .initialize:
            guard result["protocolVersion"] as? String == "2025-11-25",
                  (result["serverInfo"] as? JSON)?["name"] as? String == "here-or-there",
                  (result["capabilities"] as? JSON)?["tools"] is JSON else { throw StudioMCPError.invalid }
            try send(["jsonrpc":"2.0","method":"notifications/initialized"])
            try request(.tools, "tools/list", [:])
        case .tools:
            guard let tools = result["tools"] as? [JSON],
                  tools.contains(where: { $0["name"] as? String == "sample_room" }) else {
                throw StudioMCPError.missingTool
            }
            complete(.success(.ready))
        case .preview(let expected,_):
            guard result["isError"] as? Bool != true,
                  let fields = result["structuredContent"] as? JSON,
                  let returned = fields["model_id"] as? String, UUID(uuidString:returned) == expected,
                  let raw = fields["browser_url"] as? String,
                  let url = URL(string:raw), let port = url.port, (1...65535).contains(port),
                  let token = UUID(uuidString:url.lastPathComponent),
                  raw == "http://127.0.0.1:\(port)/view/\(token.uuidString.lowercased())/" else {
                complete(.failure(StudioMCPError.preview))
                return
            }
            complete(.success(.browser(url)))
        case .sample:
            if result["isError"] as? Bool == true { complete(.failure(StudioMCPError.sample)); return }
            guard let fields = result["structuredContent"] as? JSON,
                  let raw = fields["model_id"] as? String, let uuid = UUID(uuidString:raw) else {
                throw StudioMCPError.invalid
            }
            complete(.success(.model(uuid)))
        }
    }

    private func complete(_ result: Result<Reply,Error>) {
        step = nil
        let continuation = pending
        pending = nil
        continuation?.resume(with:result)
    }

    private func finish(_ reason: StudioMCPError?) {
        guard !closed else { return }
        closed = true
        reader?.cancel()
        reader = nil
        try? writer?.close()
        writer = nil
        // Closing stdin lets the bundled readLine loop return normally. Bound
        // shutdown for an unresponsive helper, off the main actor.
        // Process.waitUntilExit spins a run loop and can stall indefinitely
        // on this dispatch queue, even after the helper has closed its pipe.
        let pid = process.processIdentifier
        if pid > 1, process.isRunning, terminated.wait(timeout:.now() + 0.1) == .timedOut,
           process.isRunning, Darwin.kill(pid,0) == 0 {
            process.terminate()
            if terminated.wait(timeout:.now() + 0.1) == .timedOut, process.isRunning {
                _ = Darwin.kill(pid, SIGKILL)
            }
        }
        if pending != nil {
            if let reason { complete(.failure(reason)) }
            else { complete(.failure(CancellationError())) }
        } else if let reason { failed(id, reason) }
    }
}
