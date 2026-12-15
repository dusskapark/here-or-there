import XCTest
import MetalKit
@testable import SpatialCaptureMac

final class DragTests: XCTestCase {
    private let id = UUID()
    private let origin = SIMD2<Float>(1.8, -0.6)

    func testOriginalSingleClickAndPanModifiersNeverActivate() {
        for plan in [false, true] {
            let camera = StudioCamera(plan: plan)
            for (primary, shift, clicks) in [(true, false, 1), (true, true, 2), (false, false, 2)] {
                let drag = StudioDrag.begin(primary: primary, shift: shift, clicks: clicks, original: true,
                    camera: camera, hit: { XCTFail("Navigation must skip hit testing"); return nil },
                    activate: { _ in XCTFail("Navigation must not create an editable copy"); return false })
                if plan || shift || !primary {
                    guard case .pan = drag else { return XCTFail("Expected pan") }
                } else {
                    guard case .orbit = drag else { return XCTFail("Expected orbit") }
                }
            }
        }
    }

    func testDoubleClickStartsGrabAndLaterClicksKeepEditingTheSameItem() {
        for plan in [false, true] {
            var camera = StudioCamera(size: [870, 630], plan: plan, zoom: 1.4, yaw: -0.51, floor: -0.2)
            camera.pan([22, 47])
            let press = SIMD2<Float>(325, 492), delta = SIMD2<Float>(62, -8)
            let expected = origin + (camera.floorPoint(press + delta) - camera.floorPoint(press))
            var activations = [UUID]()
            for (original, clicks) in [(true, 2), (false, 1), (false, 2)] {
                let drag = StudioDrag.begin(primary: true, shift: false, clicks: clicks, original: original,
                    camera: camera, hit: { (id, origin) }, activate: { activations.append($0); return true })
                guard case let .place(grab) = drag else { return XCTFail("Expected furniture grab") }
                XCTAssertEqual(grab.id, id)
                XCTAssertEqual(grab.center(after: .zero), origin)
                XCTAssertLessThan(simd_distance(grab.center(after: delta), expected), 0.0001)
            }
            XCTAssertEqual(activations, [id])
        }
    }

    func testRejectedActivationIsIgnoredAndEmptySpaceDoesNotActivate() {
        let rejected = StudioDrag.begin(primary: true, shift: false, clicks: 2, original: true,
            camera: StudioCamera(), hit: { (id, origin) }, activate: { _ in false })
        XCTAssertNil(rejected)
        let miss = StudioDrag.begin(primary: true, shift: false, clicks: 2, original: true,
            camera: StudioCamera(), hit: { nil }, activate: { _ in XCTFail(); return false })
        guard case .orbit = miss else { return XCTFail("Expected background orbit") }
    }

    @MainActor
    func testOccludedPlacementCannotBeGrabbedThroughOpaqueGeometry() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("Metal device unavailable") }
        let renderer = try StudioRenderer(device: device)
        let positions: [SIMD3<Float>] = [[-1,0,-1], [1,0,-1], [0,0,1]]
        func triangle(_ opacity: Float) -> SurfaceMesh {
            SurfaceMesh(name: "panel", layer: "low", vertices: positions.map {
                SurfaceVertex(position: $0, normal: [0,1,0], color: [1,1,1,opacity])
            }, indices: [0,1,2])
        }
        var pose = matrix_identity_float4x4
        pose.columns.3 = [origin.x, 0, origin.y, 1]
        let furniture = DrawPart(mesh: triangle(1), transform: pose, placementID: id)
        pose.columns.3.y = 0.5
        renderer.camera.plan = true
        renderer.camera.size = [420, 320]
        for opacity: Float in [1, 0.24] {
            try renderer.update([furniture, DrawPart(mesh: triangle(opacity), transform: pose)], refit: true)
            let hit = renderer.pick([210, 160])
            if opacity == 1 {
                XCTAssertNil(hit)
            } else {
                XCTAssertEqual(hit?.0, id)
                XCTAssertEqual(hit?.1, origin)
            }
        }
    }
}
