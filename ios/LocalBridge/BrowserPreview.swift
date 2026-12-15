import Foundation
import Network

/// One ephemeral loopback endpoint for this MCP session. Only the current
/// generated HTML and a live connection check can be read.
final class BrowserPreview {
    private let io = DispatchQueue(label:"app.hereorthere.preview")
    private let listener: NWListener
    private let path = "/view/" + UUID().uuidString.lowercased() + "/"
    private let statusJSON: Data
    private let ready = DispatchSemaphore(value:0)
    private var connections = Set<ObjectIdentifier>()
    private var expired = false

    // Only this loopback copy may poll its own origin. Standalone HTML and
    // exported previews retain the original, offline-only security policy.
    private static func livePage(_ original: Data) -> Data {
        guard let head = original.range(of: Data("</head>".utf8)),
              let csp = original.range(of: Data("connect-src data: blob:;".utf8), in: 0..<head.lowerBound)
        else { return original }
        var page = original
        page.insert(contentsOf: Data(#"<meta name="local-mcp" content="1">"#.utf8), at: head.lowerBound)
        page.replaceSubrange(csp, with: Data("connect-src 'self' data: blob:;".utf8))
        return page
    }

    init(_ html:Data, status:Fields) throws {
        let page = Self.livePage(html)
        statusJSON = try JSONSerialization.data(withJSONObject: status)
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
            let valid = first.count == 3 && hosts == ["host: 127.0.0.1:\(port)"] && MCPAccess.stdio.allowed
            let html = valid && first[1] == self.path && ["GET","HEAD"].contains(String(first[0]))
            let live = valid && first[0] == "GET" && first[1] == self.path + "status"
            let status = html || live ? "200 OK" : "404 Not Found"
            let type = live ? "application/json" : "text/html"
            let body = live ? self.statusJSON : (html ? page : Data())
            var output = Data("HTTP/1.1 \(status)\r\nContent-Type: \(type); charset=utf-8\r\nContent-Length: \(body.count)\r\nCache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nX-Content-Type-Options: nosniff\r\nConnection: close\r\n\r\n".utf8)
            if first.first == "GET" {output.append(body)}
            connection.send(content: output, completion:.contentProcessed { _ in connection.cancel() })
        }
    }
}
