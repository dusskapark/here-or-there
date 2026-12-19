import CryptoKit
import XCTest
import ZIPFoundation
@testable import SpatialCaptureMac

final class MeasurementTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let sample = Data("""
    {
      "walls":[{"identifier":"a","dimensions":[6,3,0],"transform":[1,0,0,0,0,1,0,0,0,0,1,0,4,0.5,2,1]}],
      "doors":[{"parentIdentifier":"a","dimensions":[1,2,0],"transform":[1,0,0,0,0,1,0,0,0,0,1,0,3,0,2,1]}],
      "windows":[{"parentIdentifier":"a","dimensions":[1,1,0],"transform":[1,0,0,0,0,1,0,0,0,0,1,0,5,0.5,2,1]}],
      "floors":[{"transform":[1,0,0,0,0,0,-1,0,0,1,0,0,4,-1,4,1],"polygonCorners":[[-3,2,0],[3,2,0],[3,-2,0],[-3,-2,0]]}],
      "objects":[
        {"category":{"table":{}},"attributes":{"TableType":"desk"},"confidence":{"high":{}},
         "dimensions":[1.24,0.86,0.74],"transform":[0,0,-1,0,0,1,0,0,1,0,0,0,3,-0.57,4,1]},
        {"category":"storage","attributes":{"StorageType":"shelf"},"confidence":"low",
         "dimensions":[1,1,0.6],"transform":[1,0,0,0,0,1,0,0,0,0,1,0,3,-0.5,4,1]},
        {"category":"storage","dimensions":[1,1,0.6],"transform":[1,0,0,0,0,1,0,0,0,0,1,0,3,1,4,1]},
        {"category":"toilet","dimensions":[1,1,0.6],"transform":[1,0,0,0,0,1,0,0,0,0,1,0,3,-0.5,4,1]}
      ]
    }
    """.utf8)

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: root)
    }

    private func archive(paths: [String]) throws -> URL {
        let url = root.appendingPathComponent(UUID().uuidString + ".zip")
        let zip = try Archive(url: url, accessMode: .create)
        let manifest: [String: Any] = ["schemaVersion":1, "name":"새집", "roomPlans":paths.map { ["file":$0] }]
        func add(_ path: String, _ bytes: Data) throws {
            try zip.addEntry(with: path, type: .file, uncompressedSize: Int64(bytes.count), compressionMethod: .deflate) {
                offset, count in bytes.subdata(in: Int(offset)..<(Int(offset) + count))
            }
        }
        try add("manifest.json", JSONSerialization.data(withJSONObject: manifest))
        try add("photos/not-a-room.jpg", Data("invalid".utf8))
        try add("rooms/a.json", sample)
        try add("rooms/b.json", sample)
        return url
    }

    func testRoomPlanUnitsAttributesAndOpenings() throws {
        let file = root.appendingPathComponent("방.json")
        try sample.write(to: file)
        let room = try XCTUnwrap(Measurements.read(file).first)
        XCTAssertEqual([room.width, room.depth, room.height], [600,400,300])
        XCTAssertEqual(room.center, SIMD2(4,4))
        XCTAssertEqual(room.floors, [[SIMD2(1,2), SIMD2(7,2), SIMD2(7,6), SIMD2(1,6)]])
        XCTAssertEqual(room.items.map(\.type), ["desk","shelf"])
        XCTAssertEqual(room.items.map(\.confidence), ["high","low"])
        XCTAssertEqual(room.items.map(\.needsCheck), [false,true])
        let desk = try XCTUnwrap(room.items.first)
        XCTAssertEqual([desk.width,desk.depth,desk.height], [124,74,86])
        XCTAssertEqual(room.walls.filter { $0.x == 3 }.map(\.bottom), [200])
        XCTAssertEqual(room.walls.filter { $0.x == 5 }.map(\.bottom).sorted(), [0,100,200])
        XCTAssertEqual(room.walls.filter(\.isWindow).count, 1)
    }

    @MainActor func testRoomPlanAndProjectJSONRouting() async throws {
        let file = root.appendingPathComponent("방.JSON")
        var survey = try XCTUnwrap(JSONSerialization.jsonObject(with: sample) as? [String:Any])
        survey["version"] = 1
        try JSONSerialization.data(withJSONObject:survey).write(to:file)
        let studio = Studio(disk:StudioDisk(root:root))
        await studio.open(file)
        XCTAssertNil(studio.error)
        XCTAssertEqual(studio.space?.room?.width,600)
        XCTAssertEqual(studio.space?.candidates.count,2)
        let original = studio.index
        let project = root.appendingPathComponent("project.json")
        await studio.save(.project,to:project)
        await studio.open(project,inventoryOnly:true)
        XCTAssertTrue(studio.error?.contains("⌘O") == true)
        XCTAssertEqual(studio.index,original)
        // A malformed project must never fall back to a valid embedded survey.
        survey["space"] = NSNull()
        try JSONSerialization.data(withJSONObject:survey).write(to:file)
        XCTAssertThrowsError(try StudioInput.read(file))
        let space = try XCTUnwrap(studio.space)
        try JSONEncoder().encode(HomeFile(version:2,space:space)).write(to:project)
        XCTAssertThrowsError(try StudioInput.read(project))
        var bytes = try JSONEncoder().encode(HomeFile(space:space))
        bytes.append(Data(repeating:32,count:8 << 20))
        try bytes.write(to:project)
        XCTAssertNoThrow(try StudioInput.read(project))
        try (sample + Data(repeating:32,count:8 << 20)).write(to:file)
        XCTAssertThrowsError(try StudioInput.read(file))
    }

    @MainActor func testProjectZIPRejectsInvalidSourceWithoutAddingSpace() async throws {
        let disk = StudioDisk(root:root.appendingPathComponent("library"))
        let studio = Studio(disk:disk)
        let raw = try archive(paths:["rooms/a.json","rooms/b.json"])
        await studio.open(raw)
        XCTAssertNil(studio.error)
        XCTAssertEqual(studio.index.spaces.count,2)
        XCTAssertTrue(studio.hasCapture)
        let file = root.appendingPathComponent("output.zip")
        await studio.save(.legacyZIP,to:file)
        XCTAssertNil(studio.error)
        await studio.open(file)
        XCTAssertNil(studio.error)
        XCTAssertEqual(studio.index.spaces.count,3)
        XCTAssertNotEqual(studio.space?.candidates.first?.id,studio.index.spaces[0].candidates.first?.id)
        let initial = studio.index
        var space = try XCTUnwrap(studio.space)
        space.candidates[0].width += 2
        let bytes = try JSONEncoder().encode(HomeFile(space:space))
        try ProjectZIP.write(bytes,original:raw,to:file)
        await studio.open(file)
        XCTAssertNotNil(studio.error)
        XCTAssertEqual(studio.index,initial)
        let malformed = root.appendingPathComponent("incomplete.zip")
        let zip = try Archive(url:malformed,accessMode:.create)
        try zip.addEntry(with:"project.json",type:.file,uncompressedSize:Int64(bytes.count)) {
            offset,count in bytes.subdata(in:Int(offset)..<(Int(offset)+count))
        }
        XCTAssertThrowsError(try StudioInput.read(malformed))
        let document = root.appendingPathComponent("incomplete.spatialhome")
        try FileManager.default.copyItem(at:malformed,to:document)
        XCTAssertThrowsError(try StudioInput.read(document))
        try FileManager.default.removeItem(at:document)
        try FileManager.default.copyItem(at:raw,to:document)
        XCTAssertThrowsError(try StudioInput.read(document))
        XCTAssertEqual(studio.index,initial)
    }

    func testArchiveRetainsIndependentGroupsWithoutExtractingFiles() throws {
        let url = try archive(paths: ["rooms/a.json","rooms/b.json"])
        let rooms = try Measurements.read(url)
        XCTAssertEqual(rooms.count, 2)
        XCTAssertEqual(rooms.flatMap(\.items).map(\.group), L10n.language == "ko" ? ["촬영 1","촬영 1","촬영 2","촬영 2"] : ["Capture 1","Capture 1","Capture 2","Capture 2"])
        XCTAssertEqual(Set(rooms.flatMap(\.items).map(\.id)).count, 4)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), [url.lastPathComponent])
    }

    func testRejectsUnsafeArchivesAndMalformedInputs() throws {
        for paths in [[], ["rooms/a.json","rooms/a.json"], ["../rooms/a.json"], ["photos/not-a-room.jpg"]] {
            let url = try archive(paths: paths)
            XCTAssertThrowsError(try Measurements.read(url))
        }
        let url = root.appendingPathComponent("a.json")
        for invalid in ["{}", #"{"walls":[{"dimensions":[5,3,0],"transform":[0]}]}"#] {
            try Data(invalid.utf8).write(to: url)
            XCTAssertThrowsError(try Measurements.read(url))
        }
        try Data(count: (8 << 20) + 1).write(to: url)
        XCTAssertThrowsError(try Measurements.read(url))
        XCTAssertThrowsError(try Measurements.read(XCTUnwrap(URL(string:"https://example.org/data.zip"))))
    }

    private func placed(_ x: Float, _ z: Float, _ angle: Float = 0, height: Float = 80, type: String = "desk") -> PlacedItem {
        let item = Furnishing(name: "Test", type: type, width: 100, depth: 40, height: height)
        return PlacedItem(item: item, x: x, z: z, angle: angle)
    }

    func testRotatedContactRugsAndFurnitureOnly() {
        let a = placed(0,0), b = placed(1,0), rug = placed(0,0,type:"rug")
        XCTAssertTrue(Measurements.warnings([a,b,rug], room:nil).isEmpty)
        let rotated = placed(0,0.45,90)
        let warnings = Measurements.warnings([a,rotated,rug], room:nil)
        XCTAssertEqual(Set(warnings.keys), [a.id,rotated.id])
    }

    func testConcaveBoundaryAndLintel() {
        var room = MeasuredRoom(name:"방", width:600, depth:600, height:300)
        room.floors = [[SIMD2(-3,-3),SIMD2(3,-3),SIMD2(3,3),SIMD2(0.3,3),SIMD2(0.3,0),
                        SIMD2(0.2,0),SIMD2(0.2,3),SIMD2(-3,3)]]
        let notch = placed(0,1)
        XCTAssertNotNil(Measurements.warnings([notch], room:room)[notch.id])
        room.walls = [MeasuredWall(x:0,z:-1,width:100,height:100,angle:0,bottom:200)]
        XCTAssertTrue(Measurements.warnings([placed(0,-1)], room:room).isEmpty)
        let tall = placed(0,-1,height:210)
        XCTAssertTrue(Measurements.warnings([tall], room:room)[tall.id]?.contains(L10n.language == "ko" ? "벽" : "wall") == true)
    }

}

extension MeasurementTests {
    // All fixtures here are synthetic. A furniture-only segment must not shift the
    // association between a generated model and its original section in the ZIP.
    private func draftSource() throws -> URL {
        let url = root.appendingPathComponent("Scan.zip")
        let zip = try Archive(url:url,accessMode:.create)
        let plans = ["a","b","c"].map { ["file":"rooms/\($0).json","segment":$0] }
        let manifest: [String:Any] = ["schemaVersion":1,"name":"새집","roomPlans":plans,"shots":[]]
        let empty = Data(#"{"objects":[{"category":"chair","dimensions":[1,1,1],"transform":[1,0,0,0,0,1,0,0,0,0,1,0,0,0,0,1]}]}"#.utf8)
        var files = ["manifest.json":try JSONSerialization.data(withJSONObject:manifest),
                     "rooms/a.json":empty,"rooms/b.json":sample,"rooms/c.json":sample]
        let checksums = files.mapValues { data in
            SHA256.hash(data:data).map { String(format:"%02x",$0) }.joined()
        }
        files["checksums.json"] = try JSONEncoder().encode(checksums)
        for (path,data) in files {
            try zip.addEntry(with:path,type:.file,uncompressedSize:Int64(data.count)) { offset, count in
                data.subdata(in:Int(offset)..<(Int(offset)+count))
            }
        }
        return url
    }

    @MainActor func testProjectGrantReopensLayoutAndRebuildsFromOneSelection() async throws {
        let raw = try draftSource()
        let original = try Data(contentsOf:raw)
        let store = ModelStore(base:root)
        let scan = try store.register(raw)
        XCTAssertEqual(scan["kind"] as? String,"zip")
        XCTAssertEqual(scan["hasProject"] as? Bool,false)
        let rawID = try XCTUnwrap((scan["capture_id"] as? String).flatMap(UUID.init(uuidString:)))
        XCTAssertThrowsError(try store.project(rawID))

        let archive = root.appendingPathComponent("combined.zip")
        let space = Space(name:"Private layout",designs:[Design(name:"First"),Design(name:"Saved")],active:1)
        let project = HomeFile(space:space,model:try CaptureEngine.sample())
        try ProjectZIP.write(JSONEncoder().encode(project),original:raw,to:archive)
        let selection = try store.register(archive)
        XCTAssertEqual(selection["kind"] as? String,"project")
        XCTAssertEqual(selection["hasProject"] as? Bool,true)
        XCTAssertEqual(selection["hasCapture"] as? Bool,true)
        XCTAssertEqual(selection["roomCount"] as? Int,2)
        XCTAssertEqual(selection["designCount"] as? Int,2)
        XCTAssertFalse(String(describing:selection).contains(space.name))
        XCTAssertFalse(String(describing:selection).contains(archive.path))
        let id = try XCTUnwrap((selection["capture_id"] as? String).flatMap(UUID.init(uuidString:)))
        XCTAssertNotEqual(id,rawID)
        let expected = try CaptureEngine.build(raw,room:2)
        try FileManager.default.removeItem(at:raw)

        // A new helper only has the bookmark for the outer ZIP.
        let reopened = ModelStore(base:root)
        let (file,copy) = try reopened.project(id)
        XCTAssertNotEqual(file.space.id,space.id)
        XCTAssertEqual(file.space.designs,space.designs)
        XCTAssertEqual(file.space.active,1)
        XCTAssertEqual(file.model,project.model)
        XCTAssertEqual(try Data(contentsOf:copy.url),original)
        let result = try reopened.build(id,room:2)
        XCTAssertEqual(result["quality"] as? String,"roomplan_draft")
        let modelURL = URL(fileURLWithPath:try XCTUnwrap(result["model"] as? String))
        let meshes = try SceneGeometry.loadGLB(Data(contentsOf:modelURL))
        XCTAssertEqual(meshes.count,try SceneGeometry.loadGLB(expected).count)
        let studio = Studio(disk:StudioDisk(root:root.appendingPathComponent("Studio")))
        let jobs = try LocalModelJob.list(in:root.appendingPathComponent("Models"))
        await studio.openDrafts(jobs,store:reopened)
        XCTAssertNil(studio.error)
        XCTAssertTrue(studio.hasCapture)
        XCTAssertEqual(try Data(contentsOf:CapturePhotos.original(studio.photoDirectory)),original)

        try original.write(to:archive)
        XCTAssertThrowsError(try reopened.project(id))
        XCTAssertThrowsError(try reopened.build(id,room:1))
        XCTAssertThrowsError(try reopened.copyCapture(id,roomCount:2,to:raw))
        XCTAssertFalse(FileManager.default.fileExists(atPath:raw.path))
    }

    func testProjectGrantRejectsDamagedOrRecursiveArchive() throws {
        let raw = try draftSource()
        let outer = root.appendingPathComponent("package.zip")
        let inner = root.appendingPathComponent("inner.zip")
        let project = try JSONEncoder().encode(HomeFile(space:Space(name:"Test"),model:CaptureEngine.sample()))
        let store = ModelStore(base:root)
        try ProjectZIP.write(project,original:raw,to:inner)
        try ProjectZIP.write(project,original:inner,to:outer)
        XCTAssertThrowsError(try store.register(outer))
        try ProjectZIP.write(Data("{}".utf8),original:raw,to:outer)
        XCTAssertThrowsError(try store.register(outer))
        try Data("bad".utf8).write(to:raw)
        try ProjectZIP.write(project,original:raw,to:outer)
        XCTAssertThrowsError(try store.register(outer))
        var bytes = try Data(contentsOf:inner)
        bytes[30] = 0x2f // Ambiguous local vs central entry name.
        try bytes.write(to:inner)
        XCTAssertThrowsError(try store.register(inner))
        XCTAssertFalse(FileManager.default.fileExists(atPath:root.appendingPathComponent("CaptureAccess").path))
    }

    @MainActor func testSavedDraftSourceIndexAndVerification() async throws {
        let url = try draftSource()
        let store = ModelStore(base:root)
        let selection = try store.register(url)
        let id = try XCTUnwrap((selection["capture_id"] as? String).flatMap(UUID.init(uuidString:)))
        XCTAssertEqual(selection["roomCount"] as? Int,2)
        for n in 1...2 { _ = try store.build(id,room:n) }
        let rows = LocalModelJob.scans(try LocalModelJob.list(in:root.appendingPathComponent("Models")))
        let batch = try XCTUnwrap(rows.first?.batch)
        XCTAssertEqual(rows.compactMap(\.batch).count,1)
        let disk = StudioDisk(root:root.appendingPathComponent("Studio"))
        let studio = Studio(disk:disk)
        await studio.openDrafts(batch,store:store)
        XCTAssertNil(studio.error)
        XCTAssertEqual(studio.index.spaces.map(\.name),L10n.language == "ko" ? ["새집 · 촬영 2","새집 · 촬영 3"] : ["새집 · Capture 2","새집 · Capture 3"])
        XCTAssertTrue(studio.hasCapture)
        XCTAssertTrue(studio.reviewPhotos.isEmpty)
        let original = try disk.load()
        let files = try FileManager.default.contentsOfDirectory(atPath:disk.root.path).sorted()
        let second = try XCTUnwrap(batch.last)
        XCTAssertThrowsError(try store.draft(second.id,capture:id,room:1,roomCount:2))
        let saved = try Data(contentsOf:second.model)
        try Data("bad".utf8).write(to:second.model)
        await studio.openDrafts(batch,store:store)
        XCTAssertNotNil(studio.error)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath:disk.root.path).sorted(),files)
        XCTAssertEqual(studio.index,original)
        try saved.write(to:second.model)
        studio.error = nil
        try Data("changed".utf8).write(to:url)
        await studio.openDrafts([second],store:store)
        XCTAssertNotNil(studio.error)
        XCTAssertEqual(try disk.load(),original)
        XCTAssertTrue(studio.hasCapture)
    }
}
