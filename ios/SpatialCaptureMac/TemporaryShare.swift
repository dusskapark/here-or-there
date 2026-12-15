import Foundation

extension LayoutPreview {
    /// Only the packed geometry and rendered poster are sent. Byte transposition
    /// is lossless and makes repeated normal, color and index values compressible.
    func temporaryPayload(days:Int) throws -> Data {
        guard [3,7,14,30].contains(days), poster.count <= 2 << 20 else {throw GeometryError.invalid}
        let glb = try SceneGeometry.exportGLB(parts)
        let start = Int(glb.withUnsafeBytes {$0.loadUnaligned(fromByteOffset:12,as:UInt32.self)}) + 28
        struct Part: Decodable { let byteOffset:Int, byteLength:Int, byteStride:Int? }
        struct Header: Decodable { let bufferViews:[Part] }
        let meta = try JSONDecoder().decode(Header.self,from:glb.subdata(in:20..<(start-8)))
        var columns = glb
        try columns.withUnsafeMutableBytes { (dst:UnsafeMutableRawBufferPointer) in
            try glb.withUnsafeBytes { (src:UnsafeRawBufferPointer) in
                var n = start
                for part in meta.bufferViews {
                    let stride = part.byteStride ?? 4
                    guard part.byteOffset == n-start, [4,40].contains(stride), part.byteLength % stride == 0,
                          n + part.byteLength <= glb.count else {throw GeometryError.invalid}
                    for column in 0..<stride {
                        var j = column
                        while j < part.byteLength {
                            dst[n] = src[start+part.byteOffset+j]
                            n += 1
                            j += stride
                        }
                    }
                }
                guard n == glb.count else {throw GeometryError.invalid}
            }
        }
        let packed = try (columns as NSData).compressed(using:.zlib) as Data
        guard packed.count <= 24 << 20, packed.count+poster.count <= 25 << 20 else {
            throw StudioError("공유용 파일이 25 MiB를 넘습니다. 표시할 가구나 층을 줄여 주세요.")
        }
        var body = Data(capacity:packed.count+poster.count+10)
        for count in [poster.count, glb.count] {
            withUnsafeBytes(of:UInt32(count).littleEndian) {body.append(contentsOf:$0)}
        }
        body.append(UInt8(days))
        body.append(plan ? 1 : 0)
        body.append(poster)
        body.append(packed)
        return body
    }
}

struct TemporaryLink: Codable, Identifiable, Equatable {
    let id: UUID
    let expiresAt: Date
    let url: URL
    let spaceID: UUID
}

// A separately provisioned, write-only publishing credential lives on the
// owner's Mac. Cloudflare credentials are never distributed with the app.
struct SharePublisher: Decodable, Sendable {
    let endpoint: String
    let viewer: String
    private let publisher: String

    static var config: URL {
        FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
            .appendingPathComponent("Here or There/Share.json")
    }
    static func load() throws -> Self {
        let data = try StudioDisk.read(config,maximum:4096)
        let value = try JSONDecoder().decode(Self.self,from:data)
        guard value.valid else {throw StudioError("공유 서비스 설정이 올바르지 않습니다.")}
        return value
    }
    var valid: Bool {
        endpoint == viewer + "/api/layout-share" &&
        viewer.wholeMatch(of:/https:\/\/[a-z0-9.-]+/) != nil &&
        publisher.wholeMatch(of:/[0-9a-f]{64}/) != nil
    }
    private func send(id:UUID?=nil,body:Data?=nil) async throws -> Data {
        guard valid,let base=URL(string:endpoint) else {throw StudioError("공유 서비스 설정이 올바르지 않습니다.")}
        var req = URLRequest(url:id.map {base.appendingPathComponent($0.uuidString.lowercased())} ?? base)
        req.httpMethod = id == nil ? "POST" : "DELETE"
        req.timeoutInterval = 60
        req.setValue(publisher,forHTTPHeaderField:"x-layout-publisher")
        req.setValue("application/octet-stream",forHTTPHeaderField:"Content-Type")
        req.httpBody = body
        let session = URLSession(configuration:.ephemeral, delegate:NoShareRedirect(), delegateQueue:nil)
        defer { session.finishTasksAndInvalidate() }
        let (bytes,response) = try await session.data(for:req)
        switch (response as? HTTPURLResponse)?.statusCode {
        case 200,201: return bytes
        case 403: throw StudioError("이 Mac의 공유 권한을 확인해 주세요.")
        case 507: throw StudioError("공유 저장 공간이 부족합니다. 기존 링크를 취소한 후 다시 시도하세요.")
        default: throw StudioError("공유 서비스를 이용할 수 없습니다. 잠시 후 다시 시도하세요.")
        }
    }

    func create(_ preview:LayoutPreview, days:Int, spaceID:UUID) async throws -> TemporaryLink {
        let body = try await Task.detached(priority:.userInitiated) { try preview.temporaryPayload(days:days) }.value
        struct Receipt:Decodable {let id:UUID, expiresAt:String}
        let data = try await send(body:body)
        let receipt = try JSONDecoder().decode(Receipt.self,from:data)
        let format = ISO8601DateFormatter()
        format.formatOptions = [.withInternetDateTime,.withFractionalSeconds]
        guard let expiry = format.date(from:receipt.expiresAt) ?? ISO8601DateFormatter().date(from:receipt.expiresAt),
              let url = URL(string:viewer+"/p/"+receipt.id.uuidString.lowercased()) else {
            throw StudioError("공유 주소를 확인할 수 없습니다.")
        }
        return TemporaryLink(id:receipt.id,expiresAt:expiry,url:url,spaceID:spaceID)
    }

    func revoke(_ link:TemporaryLink) async throws { _ = try await send(id:link.id) }
}

private final class NoShareRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,
                    newRequest request:URLRequest,completionHandler:@escaping (URLRequest?)->Void) {
        completionHandler(nil)
    }
}
