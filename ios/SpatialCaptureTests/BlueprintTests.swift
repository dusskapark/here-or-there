import SwiftUI
import XCTest
@testable import SpatialCapture

final class BlueprintTests: XCTestCase {
    func testUnknownExampleDoesNotSelectABundledPlan() throws {
        let encoded = try JSONEncoder().encode(Project.sampleLayout)
        var metadata = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        metadata["role"] = "externalExample"
        let project = try JSONDecoder().decode(Project.self, from: JSONSerialization.data(withJSONObject: metadata))
        XCTAssertEqual(project.role?.rawValue, "externalExample")
        let saved = try JSONSerialization.jsonObject(with: JSONEncoder().encode(project)) as? [String: Any]
        XCTAssertEqual(saved?["role"] as? String, "externalExample")
        XCTAssertFalse(project.isSampleLayout)
        XCTAssertFalse(project.hasReferencePlan)
        XCTAssertEqual(project.rooms, Project.sampleLayoutRooms)
    }

    func testReferencePlanAndViewerMatchWithoutChangingLegacyIdentity() throws {
        let store = CaptureStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        var home = Project.sampleLayout
        let row = ProjectSummary(home)
        XCTAssertTrue(home.isSampleLayout && row.isSampleLayout)
        XCTAssertEqual(row.hasReferencePlan, home.hasReferencePlan)
        XCTAssertEqual(CapturePlan(home, store: store) != nil, home.hasReferencePlan)
        let localViewer = Bundle.main.url(forResource: "SpatialViewer", withExtension: "html")
        let storeViewer = Bundle.main.url(forResource: "SpatialViewerStore", withExtension: "html")
        XCTAssertNil(localViewer)
        XCTAssertNil(storeViewer)
        XCTAssertNotNil(Bundle.main.url(forResource:"default",withExtension:"metallib"))
        XCTAssertFalse(home.hasReferencePlan)

        home.blueprint = "own-plan.pdf"
        let imported = try XCTUnwrap(CapturePlan(home, store: store))
        XCTAssertEqual(imported.file?.lastPathComponent, "own-plan.pdf")
    }

}
