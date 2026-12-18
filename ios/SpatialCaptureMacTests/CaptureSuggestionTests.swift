import XCTest
import ZIPFoundation
@testable import SpatialCaptureMac

final class CaptureSuggestionTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let first = Furnishing(name:"Chair 1",type:"chair",width:47,depth:50,height:76,source:"scan",group:"Capture 1")
    private let second = Furnishing(name:"Chair 3",type:"chair",width:51,depth:46,height:78,source:"scan",group:"Capture 2")

    override func setUpWithError() throws {try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)}
    override func tearDownWithError() throws {try FileManager.default.removeItem(at:root)}

    func testRotatedFootprintAndPositionGates() throws {
        let near = try XCTUnwrap(CapturePair.match(first,second,location:.distance(2)))
        XCTAssertEqual(near.differenceCM,2)
        XCTAssertLessThan(near.score,try XCTUnwrap(CapturePair.match(first,second,location:.unknown)).score)
        XCTAssertNil(CapturePair.match(first,second,location:.distance(68)))
        XCTAssertNil(CapturePair.match(first,second,location:.separate))
        var changed = second
        changed.group = first.group
        XCTAssertNil(CapturePair.match(first,changed,location:.distance(1)))
        changed = second
        changed.type = "cabinet"
        XCTAssertNil(CapturePair.match(first,changed,location:.distance(1)))
        changed = second
        changed.height = 104
        XCTAssertNil(CapturePair.match(first,changed,location:.distance(1)))
    }

    func testRepeatedFloorPlanCannotEstablishPosition() throws {
        typealias Point = SIMD2<Float>
        let corners: [Point] = [[0,0],[4,0],[4,1],[6,1],[6,4],[2,4],[2,3],[0,3]]
        let walls = corners.indices.map {i -> (Point, Point) in
            let a = corners[i], b = corners[(i+1)%corners.count]
            return ((a+b)/2,(b-a)/2)
        }
        let outline = try XCTUnwrap(CaptureLocations.Outline(walls:walls))
        XCTAssertNil(outline.align(outline))
    }

    func testMissingLocationDoesNotGuessBetweenIdenticalChairs() throws {
        var copy = second
        copy.id = UUID()
        XCTAssertTrue(CapturePair.find(in:[first,second,copy],source:nil).isEmpty)
        let matches = CapturePair.find(in:[first,second],source:nil)
        XCTAssertEqual(matches.count,1)
        XCTAssertNil(matches.first?.distanceCM)
        let space = Space(name:"Room",candidates:[first,second])
        let chair = Furnishing(name:"Chair",type:"chair",width:47,depth:50,height:76)
        XCTAssertTrue(CaptureSuggestion.available(matches,in:space,models:[0:chair]).isEmpty)
        var linked = space
        linked.modelFurniture = [0:first]
        XCTAssertEqual(CaptureSuggestion.available(matches,in:linked,models:[0:first]).first?.addition.id,second.id)
    }

    func testSharedRecordsOtherModelsAndConflictingOwnersAreExcluded() throws {
        let pair = try XCTUnwrap(CapturePair.match(first,second,location:.distance(2)))
        var space = Space(name:"Room",candidates:[first,second])
        space.modelFurniture = [0:first,1:second]
        XCTAssertTrue(CaptureSuggestion.available([pair],in:space,models:[0:first,1:second]).isEmpty)
        space.modelFurniture = [0:first,1:first]
        XCTAssertTrue(CaptureSuggestion.available([pair],in:space,models:[0:first,1:first]).isEmpty)
        space.modelFurniture = [0:first]
        space.candidates[0].owner = .mine
        space.candidates[1].owner = .landlord
        XCTAssertTrue(CaptureSuggestion.available([pair],in:space,models:[0:first]).isEmpty)
    }

    @MainActor func testReviewStagesBothAndNeverMergesUntilConfirmed() throws {
        let s = Studio(disk:StudioDisk(root:root))
        let space = Space(name:"Room",candidates:[first,second])
        s.index.spaces = [space]
        var model = SceneGeometry.furniture(first)
        model.name = "study_chair_furniture"
        s.activate(space,models:[model,model])
        s.suggestionTask?.cancel()
        s.capturePairs = [try XCTUnwrap(CapturePair.match(first,second,location:.distance(3)))]
        let suggestion = try XCTUnwrap(s.suggestions.first)
        XCTAssertEqual(suggestion.modelKeys,[0,1])
        let initial = s.index
        s.reviewSuggestion(suggestion,model:3)
        XCTAssertNil(s.captureLink)
        s.reviewSuggestion(suggestion,model:1)
        let staged = try XCTUnwrap(s.captureLink)
        XCTAssertEqual(staged.picked,suggestion.id)
        XCTAssertEqual(staged.preview?.id,second.id)
        XCTAssertEqual(s.chosen?.modelIndex,1)
        XCTAssertEqual(try s.disk.load(),initial)
        s.captureLink = nil
        s.confirmCapture(staged)
        XCTAssertEqual(s.index,initial)
        s.linkOriginal(1,to:second)
        let anchored = try XCTUnwrap(s.suggestions.first)
        XCTAssertEqual(anchored.anchor.id,second.id)
        XCTAssertEqual(anchored.modelKeys,[1])
        s.compareCaptures()
        XCTAssertEqual(s.captureLink?.picked,[second.id])
        XCTAssertEqual(s.captureLink?.results.map(\.id),[second.id,first.id])
        s.reviewSuggestion(anchored,model:1)
        s.confirmCapture(try XCTUnwrap(s.captureLink))
        XCTAssertEqual(s.space?.captureIDs(for:1),[second.id,first.id])
        XCTAssertTrue(s.suggestions.isEmpty)
        s.compareCaptures()
        let split = try XCTUnwrap(s.captureLink)
        split.toggle(first.id)
        s.confirmCapture(split)
        XCTAssertTrue(s.suggestions.isEmpty)
        XCTAssertEqual(s.space?.captureIDs(for:1),[second.id])
    }

    // Two views of an asymmetric floor, rotated and translated by several
    // metres. A separate, equally sized chair must not win on dimensions.
    private func capture(story: Int = 0, shift: Float = 0.03, sameSegment: Bool = false) throws -> URL {
        typealias P = SIMD2<Float>
        let path = root.appendingPathComponent(UUID().uuidString + ".zip")
        let archive = try Archive(url:path,accessMode:.create)
        func write(_ name:String, _ data:Any) throws {
            let bytes = try JSONSerialization.data(withJSONObject:data)
            try archive.addEntry(with:name,type:.file,uncompressedSize:Int64(bytes.count)) {i,n in
                bytes.subdata(in:Int(i)..<Int(i)+n)
            }
        }
        let outline: [P] = [[0,0],[8,0],[8,1],[6,1],[6,6],[4,6],[4,4],[1,4],[1,3],[0,3]]
        let plans = [["file":"rooms/a.json","segment":"a"],["file":"rooms/b.json","segment":sameSegment ? "a":"b"]]
        try write("manifest.json",["schemaVersion":1,"roomPlans":plans] as [String:Any])
        for i in plans.indices {
            func local(_ p:P) -> P {i == 0 ? p : P(-p.y+7,p.x-4)}
            func transform(_ p:P, _ d:P, _ h:Float) -> [Float] {
                [d.x,0,d.y,0, 0,1,0,0, -d.y,0,d.x,0, p.x,h,p.y,1]
            }
            let walls = outline.indices.map {j -> [String:Any] in
                let a = local(outline[j]), b = local(outline[(j+1)%outline.count])
                let length = hypot(b.x-a.x,b.y-a.y)
                return ["dimensions":[length,2.8,0],"transform":transform((a+b)/2,(b-a)/length,1.4)]
            }
            func chair(_ x:Float) -> [String:Any] {
                ["category":"chair","dimensions":[0.47,0.76,0.5],"transform":transform(local([x,2]),[1,0],0.38)]
            }
            let objects = i == 0 ? [chair(2)] : [chair(3),chair(2+shift)]
            try write(plans[i]["file"]!,["story":i == 0 ? 0 : story,"walls":walls,"objects":objects] as [String:Any])
        }
        return path
    }

    func testAlignsWallsAndRejectsFarOrDifferentFloorAndSameSegment() throws {
        let url = try capture()
        let items = try Measurements.read(url).flatMap(\.items)
        let pairs = CapturePair.find(in:items,source:url)
        XCTAssertEqual(pairs.count,1)
        XCTAssertEqual(pairs.first?.second,items[2].id)
        XCTAssertEqual(try XCTUnwrap(pairs.first?.distanceCM),3,accuracy:0.1)
        for other in [try capture(story:1),try capture(shift:0.7),try capture(sameSegment:true)] {
            XCTAssertTrue(CapturePair.find(in:items,source:other).isEmpty)
        }
    }
}
