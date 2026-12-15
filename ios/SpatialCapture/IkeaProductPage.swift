import Foundation

/// Only called for an explicit product lookup. Return text for parseIkeaHtml, never a web view.
enum IkeaProductPage {
    private static let limit = 4 * 1024 * 1024

    static func validatedURL(_ input: String) throws -> URL {
        let pattern = #"\Ahttps://www\.ikea\.com/[a-z]{2}/[a-z]{2}/p/[a-z0-9][a-z0-9-]*-s?[0-9]{8}/?\z"#
        guard input.utf8.count <= 360, input.range(of: pattern, options: .regularExpression) != nil,
              let url = URL(string: input.hasSuffix("/") ? input : input + "/") else {
            throw URLError(.badURL)
        }
        return url
    }

    static func configuration() -> URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.urlCredentialStorage = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 8
        config.timeoutIntervalForResource = 8
        return config
    }

    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest) async -> URLRequest? { nil }
    }

    struct Payload {
        private var bytes: [UInt8] = []

        init(response: URLResponse, expectedURL: URL) throws {
            guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                  http.url == expectedURL, http.mimeType?.lowercased() == "text/html" else {
                throw URLError(.badServerResponse)
            }
            guard http.expectedContentLength <= limit else { throw URLError(.dataLengthExceedsMaximum) }
            bytes.reserveCapacity(max(0, Int(http.expectedContentLength)))
        }

        mutating func append(_ byte: UInt8) throws {
            // Compressed and chunked responses can exceed the advertised size.
            guard bytes.count < limit else { throw URLError(.dataLengthExceedsMaximum) }
            bytes.append(byte)
        }

        func text() throws -> String {
            guard !bytes.isEmpty, let html = String(bytes: bytes, encoding: .utf8) else {
                throw URLError(.cannotDecodeContentData)
            }
            return html
        }
    }

    static func fetch(_ input: String) async throws -> String {
        let url = try validatedURL(input)
        try Task.checkCancellation()
        let session = URLSession(configuration: configuration(), delegate: NoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
        request.setValue("text/html", forHTTPHeaderField: "Accept")
        let (stream, response) = try await session.bytes(for: request)
        var payload = try Payload(response: response, expectedURL: url)
        for try await byte in stream { try payload.append(byte) }
        try Task.checkCancellation()
        return try payload.text()
    }
}
