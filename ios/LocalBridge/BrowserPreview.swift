import Foundation
import Network

/// One ephemeral loopback endpoint. Only an explicit editor mirror can serve frames.
// Mutable listener state is confined to io. The frame callback hops to MainActor.
final class BrowserPreview: @unchecked Sendable {
    struct Frame {
        let revision: UInt64
        let jpeg: Data?
        let plan: Bool
    }
    typealias FrameProvider = @MainActor (String) async -> Frame?
    private let frameProvider: FrameProvider
    private let allowed: () -> Bool
    private let io = DispatchQueue(label:"app.hereorthere.preview")
    private let listener: NWListener
    private let path = "/view/" + UUID().uuidString.lowercased() + "/"
    private let ready = DispatchSemaphore(value:0)
    private var connections = Set<ObjectIdentifier>()
    private var expired = false

    init(_ page:Data, allowed: @escaping () -> Bool, frames: @escaping FrameProvider) throws {
        self.frameProvider = frames
        self.allowed = allowed
        let network = NWParameters.tcp
        network.requiredLocalEndpoint = .hostPort(host:"127.0.0.1",port:.any)
        listener = try NWListener(using:network)
        listener.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready, .failed: self?.ready.signal()
            default: break
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            guard let self, !self.expired, self.connections.count < 6 else { connection.cancel(); return }
            let id = ObjectIdentifier(connection)
            self.connections.insert(id)
            connection.stateUpdateHandler = { [weak self,weak connection] state in
                switch state {
                case .cancelled, .failed: self?.connections.remove(id); connection?.cancel()
                default: break
                }
            }
            connection.start(queue:self.io)
            self.receive(connection, page:page, prefix:Data())
            self.io.asyncAfter(deadline:.now()+15) { [weak connection] in connection?.cancel() }
        }
        listener.start(queue:io)
        io.asyncAfter(deadline:.now()+900) { [weak self] in self?.stop() }
    }

    func address() -> String? {
        guard ready.wait(timeout:.now()+2) == .success, let port = listener.port else {stop();return nil}
        return "http://127.0.0.1:\(port)\(path)"
    }

    func stop() {
        io.async { [self] in
            expired = true
            listener.cancel()
            listener.newConnectionHandler = nil
        }
    }

    private func receive(_ connection:NWConnection, page:Data, prefix:Data) {
        connection.receive(minimumIncompleteLength:1, maximumLength:8192) { [weak self] chunk,_,done,error in
            guard let self, !self.expired, let chunk, error == nil, prefix.count+chunk.count <= 16384,
                  let port = self.listener.port else {connection.cancel();return}
            let request = prefix + chunk
            guard let end = request.range(of:Data([13,10,13,10])) else {
                if done {connection.cancel()} else {self.receive(connection,page:page,prefix:request)}
                return
            }
            let lines = String(decoding: request[..<end.lowerBound], as:UTF8.self).components(separatedBy:"\r\n")
            let first = lines[0].split(separator:" ")
            let hosts = lines.dropFirst().map{$0.lowercased()}.filter{$0.hasPrefix("host:")}
            let valid = first.count == 3 && hosts == ["host: 127.0.0.1:\(port)"] && self.allowed()
            if valid, first[0] == "GET", first[1] == self.path + "frame" {
                let provider = self.frameProvider
                // A custom header prevents a foreign page from issuing camera
                // commands with an image tag. We never allow CORS preflights.
                let headers = lines.dropFirst().map { $0.lowercased() }
                let prefix = "x-hot-view: "
                let commands = headers.filter { $0.hasPrefix(prefix) }
                guard commands.count == 1, commands[0].utf8.count <= 120,
                      !headers.contains(where: { $0.hasPrefix("origin:") && $0 != "origin: http://127.0.0.1:\(port)" }),
                      !headers.contains(where: { $0.hasPrefix("sec-fetch-site:") && $0 != "sec-fetch-site: same-origin" })
                else { self.send(connection, status:"403 Forbidden"); return }
                let command = String(commands[0].dropFirst(prefix.count))
                Task { @MainActor [weak self] in
                    let frame = await provider(command)
                    guard let self else { connection.cancel(); return }
                    self.io.async {
                        guard !self.expired, self.allowed(), let frame else {
                            self.send(connection, status:"410 Gone"); return
                        }
                        let headers = "X-View-Revision: \(frame.revision)\r\nX-View-Plan: \(frame.plan ? 1 : 0)\r\n"
                        self.send(connection, status:frame.jpeg == nil ? "204 No Content" : "200 OK",
                                  type:"image/jpeg", headers:headers, data:frame.jpeg)
                    }
                }
                return
            }
            let html = valid && first[1] == self.path && ["GET","HEAD"].contains(String(first[0]))
            let status = html ? "200 OK" : "404 Not Found"
            let body = html ? page : Data()
            self.send(connection, status:status, type:"text/html; charset=utf-8",
                      data:first.first == "GET" ? body : nil, length:body.count)
        }
    }

    private func send(_ connection:NWConnection, status:String, type:String = "text/plain",
                      headers:String = "", data:Data? = nil, length:Int? = nil) {
        var output = Data("HTTP/1.1 \(status)\r\nContent-Type: \(type)\r\n\(headers)".utf8)
        if status != "204 No Content" {
            output.append(Data("Content-Length: \(length ?? data?.count ?? 0)\r\n".utf8))
        }
        output.append(Data("Cache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nX-Content-Type-Options: nosniff\r\nCross-Origin-Resource-Policy: same-origin\r\nConnection: close\r\n\r\n".utf8))
        if let data { output.append(data) }
        connection.send(content:output, completion:.contentProcessed { _ in connection.cancel() })
    }
}
