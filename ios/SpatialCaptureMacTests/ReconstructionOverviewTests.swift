import XCTest
@testable import SpatialCaptureMac

final class ReconstructionOverviewTests: XCTestCase {
    func testHomeMetricsSurviveSavingWithoutChangingOlderFiles() throws {
        let source = Data(#"{"sections":4,"floorAreaM2":52.8,"trimmedProjections":2,"estimatedFlights":1,"estimatedPlatforms":1,"unsampledRegions":3,"reviewFlags":["verify_floor_outline"]}"#.utf8)
        let metrics = try JSONDecoder().decode(HomeMetrics.self,from:source)
        XCTAssertTrue(metrics.estimatedStairs && metrics.estimatedLoft && metrics.adjustedOutline)
        XCTAssertEqual(metrics.unsampledRegions,3)
        let home = Space(name:"Home",reconstruction:metrics)
        let saved = try JSONEncoder().encode(home)
        let restored = try JSONDecoder().decode(Space.self,from:saved)
        XCTAssertEqual(restored.reconstruction,metrics)
        XCTAssertEqual(restored.reconstruction?.sections,4)
        XCTAssertEqual(restored.reconstruction?.floorAreaM2,52.8)
        let legacy = try JSONEncoder().encode(Space(name:"Other"))
        XCTAssertNil(try JSONDecoder().decode(Space.self,from:legacy).reconstruction)
        let partial = try JSONDecoder().decode(HomeMetrics.self,from:Data(#"{"sections":2}"#.utf8))
        XCTAssertFalse(partial.adjustedOutline || partial.estimatedStairs || partial.estimatedLoft)
        XCTAssertNil(partial.floorAreaM2)
    }

    @MainActor func testOpeningRestoredHomeShowsInspectionWithoutEditingLayout() throws {
        let studio = Studio(disk:StudioDisk(root:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)))
        let chair = Furnishing(name:"Chair",type:"chair",width:45,depth:45,height:88,source:"scan")
        var mine = chair
        mine.id = UUID()
        mine.owner = .mine
        let space = Space(name:"Home",reconstruction:HomeMetrics(sections:3,estimatedFlights:1),candidates:[chair,mine])
        studio.index.spaces.append(space)
        studio.panel = .results
        let loft = SurfaceMesh(name:"Landing",layer:"loft",vertices:[],indices:[])
        studio.activate(space,models:[loft],persistSelection:false)
        XCTAssertEqual(studio.panel,.properties)
        XCTAssertEqual(studio.visibleItems.count,0)
        XCTAssertEqual(studio.unclassifiedCount,1)
        studio.inspectHome(.floor)
        XCTAssertTrue(studio.plan && !studio.loft)
        studio.inspectHome(.loft)
        XCTAssertTrue(studio.framingLoft && studio.loft && !studio.plan)
        studio.loft = false
        XCTAssertFalse(studio.framingLoft)
        studio.inspectHome(.loft)
        studio.plan = true
        XCTAssertFalse(studio.framingLoft)
        studio.inspectHome(.overview)
        XCTAssertFalse(studio.loft || studio.plan || studio.high || studio.framingLoft)
        XCTAssertEqual(studio.space,space)
        studio.showSuggestions()
        XCTAssertTrue(studio.showingSuggestions)
        studio.reviewUnclassified()
        XCTAssertFalse(studio.showingSuggestions)
        XCTAssertEqual(studio.panel,.captured)
        XCTAssertEqual(studio.filteredCapture.map(\.id),[chair.id])
        XCTAssertEqual(studio.currentCandidate?.id,chair.id)
        XCTAssertEqual(studio.space,space)
    }

    func testLoftFramingUsesModelCoordinatesAndFitsTheWholeLayer() {
        var camera = StudioCamera(bounds:StudioBounds(low:[-6,0,-4],high:[6,4,4]),size:[760,800])
        let region = StudioBounds(low:[-5,0,-3],high:[-3,3,-1])
        camera.frameDetail(region)
        XCTAssertGreaterThan(camera.gestureZoom,1)
        XCTAssertEqual(camera.center,region.center)
        for point in region.corners() {
            let p = camera.project(point)
            XCTAssertTrue(p.x >= 0 && p.y >= 0 && p.x <= camera.size.x && p.y <= camera.size.y)
        }
    }
}
