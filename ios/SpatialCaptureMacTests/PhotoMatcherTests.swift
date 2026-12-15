import XCTest
import ZIPFoundation
@testable import SpatialCaptureMac

final class PhotoMatcherTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let identity = [1,0,0,0, 0,1,0,0, 0,0,1,0, 0,0,0,1]

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }

    private func shot(_ n: Int, segment: String = "A", exif: Int = 6) -> [String:Any] {
        ["photo":"photos/shot-\(n).jpg", "tracking":"normal", "segment":segment, "orientation":exif,
         "transform":identity, "intrinsics":[500,0,0, 0,500,0, 500,250,1], "width":1000, "height":500]
    }

    private func fixture(_ shots: [[String:Any]], x: Float = 1, z: Float = -4, wall: Bool = false,
                         door: Bool = false) throws -> (URL, MeasuredRoom) {
        let file = root.appendingPathComponent(UUID().uuidString + ".zip")
        let zipFile = try Archive(url:file,accessMode:.create)
        func add(_ path: String, _ data: Data) throws {
            try zipFile.addEntry(with:path,type:.file,uncompressedSize:Int64(data.count)) { offset,count in
                data.subdata(in:Int(offset)..<Int(offset)+count)
            }
        }
        let manifest: [String:Any] = ["schemaVersion":1, "shots":shots,
                                     "roomPlans":[["file":"rooms/a.json", "segment":"A"]]]
        var t = identity.map(Float.init)
        t[12] = x
        t[14] = z
        var room: [String:Any] = ["objects":[["category":"chair", "dimensions":[1,1,1], "transform":t]]]
        if wall {
            var transform = identity
            transform[14] = -2
            room["walls"] = [["identifier":"w", "dimensions":[8,1,0], "transform":transform]]
            if door { room["doors"] = [["parentIdentifier":"w", "dimensions":[3,1,0], "transform":transform]] }
        }
        try add("manifest.json", JSONSerialization.data(withJSONObject:manifest))
        try add("rooms/a.json", JSONSerialization.data(withJSONObject:room))
        for i in shots.indices { try add("photos/shot-\(i+1).jpg",Data([0])) }
        let measured = try XCTUnwrap(Measurements.read(file).first)
        return (file,measured)
    }

    func testEXIFAndSegmentIsolationPreserveOriginalOrdinal() throws {
        var missing = shot(3), unsafe = shot(4), partial = shot(5)
        missing["photo"] = "photos/not-in-archive.jpg"
        unsafe["photo"] = "photos/../shot-4.jpg"
        partial["transform"] = [0,1,2]
        let (file,room) = try fixture([shot(1,segment:"B"),shot(2),missing,unsafe,partial])
        let matches = try XCTUnwrap(PhotoMatcher.match(file,rooms:[room])[room.items[0].id])
        XCTAssertEqual(matches.map(\.ordinal), [2])
        XCTAssertEqual(matches[0].file, "photos/shot-2.jpg")
        let box = try XCTUnwrap(matches[0].rect)
        // Raw camera right becomes upright image down after a clockwise rotation.
        XCTAssertEqual(box[0], 0.5-0.5/3.5, accuracy:0.0001)
        XCTAssertEqual(box[1], 0.5+0.25/4.5, accuracy:0.0001)
        XCTAssertEqual(box[2], 1/3.5, accuracy:0.0001)
        XCTAssertEqual(box[3], 0.75/3.5-0.25/4.5, accuracy:0.0001)
    }

    func testWallBlocksButDoorAdmitsRays() throws {
        for door in [false,true] {
            let (file,room) = try fixture([shot(1)],x:0,wall:true,door:door)
            XCTAssertEqual(try PhotoMatcher.match(file,rooms:[room]).isEmpty,!door)
        }
    }

    func testNearbyIsUnmarkedAndBackFacingIsRejected() throws {
        let (file,room) = try fixture([shot(1)],x:3.5,z:-1)
        let nearby = try XCTUnwrap(PhotoMatcher.match(file,rooms:[room])[room.items[0].id]?.first)
        XCTAssertNil(nearby.rect)
        let (behind,other) = try fixture([shot(1)],x:0,z:2)
        XCTAssertTrue(try PhotoMatcher.match(behind,rooms:[other]).isEmpty)
    }

    func testLimitAndQualityRanking() throws {
        var shots = (1...9).map { shot($0,exif:1) }
        shots[0]["quality"] = "흐림"
        shots[1]["important"] = true
        let (file,room) = try fixture(shots)
        let entries = try XCTUnwrap(PhotoMatcher.match(file,rooms:[room])[room.items[0].id])
        XCTAssertEqual(entries.count,6)
        XCTAssertEqual(entries.first?.ordinal,2)
        XCTAssertEqual(Set(entries.map(\.file)).count,6)
        XCTAssertFalse(entries.map(\.ordinal).contains(1))
    }
}
