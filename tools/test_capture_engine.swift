// Compile with the two LocalBridge/Capture*.swift sources, SpatialShared/Types,
// Measurements/CaptureMeasurements, Geometry/{GLB,GLBExport,Furniture,Rooms}
// and ZIPFoundation. No app launch, originals, network or test bundle needed.
import CryptoKit
import Foundation
import ZIPFoundation

@main
private enum CaptureEngineTests {
    enum Failure: Error { case assertion(Int) }

    static func check(_ value: @autoclosure () throws -> Bool, line: Int = #line) throws {
        guard try value() else { throw Failure.assertion(line) }
    }

    static func rejects(_ body: () throws -> Void, line: Int = #line) throws {
        do { try body() }
        catch is CaptureEngine.Issue { return }
        throw Failure.assertion(line)
    }

    static let camera: [Double] = [1,0,0,0, 0,1,0,0, 0,0,1,0, 0,1,0,1]
    static let image = Data([0xff,0xd8,0xff,0xd9]) // signature-only fixture, never decoded
    static let shot: [String:Any] = [
        "id":"a", "segment":"one", "photo":"photos/a.jpg", "thumbnail":"thumbnails/a.jpg",
        "orientation":6, "width":1920, "height":1440, "transform":camera,
        "depth":"depth/a.f32le", "depthWidth":2, "depthHeight":1, "confidence":"confidence/a.u8",
    ]

    static func archive(_ dir: URL, plans: Bool = false, badDigest: Bool = false,
                        edit: (inout [String:Data], inout [String:Any]) -> Void = { _,_ in }) throws -> URL {
        let url = dir.appendingPathComponent(UUID().uuidString + ".zip")
        var files = ["photos/a.jpg":image, "thumbnails/a.jpg":image, "depth/a.f32le":Data(count:8),
                     "confidence/a.u8":Data([1,2])]
        var metadata: [String:Any] = ["schemaVersion":1, "name":"PrivateHomeLabel", "shots":[shot], "roomPlans":[]]
        if plans {
            metadata["roomPlans"] = [["file":"rooms/a.json","segment":"one"],["file":"rooms/b.json","segment":"two"]]
            for (name,kind) in [("a","sofa"),("b","chair")] {
                var side = camera
                side[0] = 0; side[2] = -1; side[8] = 1; side[10] = 0
                var pose = camera
                pose[12] = 1.1; pose[13] = 0.4; pose[14] = 0.6
                let object: [String:Any] = ["category":kind, "transform":pose, "dimensions":[kind == "sofa" ? 1.8 : 0.5,0.8,0.6]]
                let walls: [[String:Any]] = [camera,side].map { ["dimensions":[3,2,0],"transform":$0] }
                files["rooms/" + name + ".json"] = try JSONSerialization.data(withJSONObject: ["walls":walls,"objects":[object]])
            }
        }
        edit(&files,&metadata)
        files["manifest.json"] = try JSONSerialization.data(withJSONObject: metadata)
        var hashes = files.mapValues { bytes in SHA256.hash(data: bytes).map { String(format: "%02x",$0) }.joined() }
        if badDigest { hashes["manifest.json"] = String(repeating:"a",count:64) }
        files["checksums.json"] = try JSONEncoder().encode(hashes)
        let zip = try Archive(url:url,accessMode:.create)
        for (path,bytes) in files {
            try zip.addEntry(with:path,type:.file,uncompressedSize:Int64(bytes.count),compressionMethod:.deflate) { i,n in
                bytes.subdata(in: Int(i)..<(Int(i)+n))
            }
        }
        return url
    }

    static func main() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at:root,withIntermediateDirectories:false)
        defer { try? fm.removeItem(at:root) }

        let photos = try archive(root)
        try check(CaptureEngine.inspect(photos) == ["photoCount":1,"poseCount":1,"depthCount":1,"segmentCount":1,"roomCount":0])
        try rejects { _ = try CaptureEngine.build(photos,room:1) }
        let walks = try archive(root, plans:true)
        try check(CaptureEngine.inspect(walks)["roomCount"] == 2)
        try rejects { _ = try CaptureEngine.build(walks,room:0) }
        try rejects { _ = try CaptureEngine.build(walks,room:3) }
        for (i,width) in [Float(1.8),0.5].enumerated() {
            let glb = try CaptureEngine.build(walks,room:i+1)
            try check(glb.range(of:Data("PrivateHomeLabel".utf8)) == nil)
            let items = try SceneGeometry.loadGLB(glb).filter { $0.layer == "furniture" }
            try check(items.count == 1)
            let x = items[0].vertices.map { $0.position.x }
            try check(abs((x.max() ?? 0) - (1.1 + width/2)) < 0.001)
            let empty = try CaptureEngine.clean(glb,empty:true)
            try check(SceneGeometry.loadGLB(empty).allSatisfy { $0.layer != "furniture" })
        }

        let badFiles = try [
            archive(root,badDigest:true),
            archive(root) { files,_ in files["../private.txt"] = image },
            archive(root) { files,_ in files["photos/unreferenced.jpg"] = image },
            archive(root) { files,_ in files["depth/a.f32le"] = Data(count:4) },
            archive(root) { files,_ in files["photos/a.jpg"] = Data([1,2,3]) },
            archive(root) { _,manifest in manifest["shots"] = [shot,shot] },
            archive(root) { _,manifest in manifest["schemaVersion"] = 2 },
        ]
        for file in badFiles { try rejects { _ = try CaptureEngine.inspect(file) } }

        var sample = try CaptureEngine.sample()
        let name = Data("part_0_base".utf8)
        guard let range = sample.range(of:name) else { throw Failure.assertion(#line) }
        let secret = Data("secret-1234".utf8)
        sample.replaceSubrange(range,with:secret)
        let model = root.appendingPathComponent("private.glb")
        try sample.write(to:model)
        let clean = try CaptureEngine.build(model,room:1)
        try check(clean.range(of:secret) == nil)
        try check(SceneGeometry.loadGLB(clean).contains { $0.layer == "furniture" })
        try rejects { _ = try CaptureEngine.clean(sample.dropLast(),empty:false) }
        print("CaptureEngine checks passed: photos, depth, separate walks, validation, privacy, sample and empty GLB")
    }
}
