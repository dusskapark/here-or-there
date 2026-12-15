import XCTest
import ARKit
@testable import SpatialCapture

final class ScanSurfaceTests: XCTestCase {
    private func frame(x: Float = 0, z: Float = 0) -> SensorFrame {
        SensorFrame(jpeg: Data(), thumbnail: Data(), date: Date(), timestamp: 0, width: 2, height: 2,
                    transform: [1,0,0,0, 0,1,0,0, 0,0,1,0, x,0,z,1],
                    intrinsics: [1,0,0, 0,1,0, 1,1,1], tracking: "normal", quality: nil,
                    depth: nil, confidence: nil, depthWidth: nil, depthHeight: nil, orientation: 6, manual: false)
    }

    private func camera(x: Float = 0, zoom: CGFloat = 1) throws -> SurfaceProjection {
        SurfaceProjection(camera: try XCTUnwrap(CoverageCamera(frame(x: x))), display: .identity, zoom: zoom)
    }

    private func face(width: Float = 2, z: Float = -2, kind: ScanSurface.Kind = .wall) throws -> ScanFace {
        let r = width / 2
        return try XCTUnwrap(ScanFace(id: UUID(), kind: kind, vertices: [
            SIMD3(-r,1,z), SIMD3(r,1,z), SIMD3(r,-1,z), SIMD3(-r,-1,z)
        ], direction: SIMD3(1,0,0)))
    }

    private func samples(center: Float = 0) -> [SIMD3<Float>] {
        var points = [SIMD3<Float>]()
        for y in -2...2 {
            for x in -2...2 { points.append(SIMD3(center + Float(x) * 0.4, Float(y) * 0.4, -2)) }
        }
        return points
    }

    func testMapAndCachedProjectionFollowTranslationAndZoomWithoutClamping() throws {
        let wall = try face()
        XCTAssertEqual(wall.mapLine.start, CGPoint(x: -1, y: -2))
        XCTAssertEqual(wall.mapLine.end, CGPoint(x: 1, y: -2))
        var tracker = ScanSurfaceTracker()
        let initial = tracker.render([wall], projection: try camera(), evidence: CoverageEvidence()) { _ in nil }
        XCTAssertEqual(initial.first?.points.first, CGPoint(x: 0.25, y: 0.25))
        let moved = tracker.reproject(try camera(x: 0.5, zoom: 2))
        XCTAssertEqual(moved.first?.points.first, CGPoint(x: -0.25, y: 0))
        XCTAssertEqual(moved.first?.state, .unseen)
        XCTAssertTrue(tracker.reproject(try camera(x: 8)).isEmpty)
    }

    func testBroadWallRequiresDistributedSavedViewsPerSection() throws {
        let wall = try face(width: 4), camera = try camera()
        var evidence = CoverageEvidence(), tracker = ScanSurfaceTracker()
        let left = samples(center: -1)
        func states() -> [SurfaceCoverage] {
            tracker.render([wall], projection: camera, evidence: evidence) { _ in nil }.map(\.state)
        }
        XCTAssertEqual(states(), [.unseen])
        evidence.commit(frame(), projected: left)
        evidence.commit(frame(x: 0.5), projected: [left[0]])
        XCTAssertEqual(states(), [.single])
        evidence.commit(frame(x: 0.5), projected: left)
        XCTAssertEqual(states(), [.multiple, .unseen])
    }

    func testOcclusionAndDifferentWallFacesDoNotCount() throws {
        var evidence = CoverageEvidence(), tracker = ScanSurfaceTracker()
        evidence.commit(frame(z: -3), projected: samples())
        evidence.commit(frame(x: 0.4, z: -3), projected: samples())
        let door = try face(kind: .door), camera = try camera()
        let visible = tracker.render([door], projection: camera, evidence: evidence) { _ in 2 }
        XCTAssertEqual(visible.first?.state, .unseen)
        XCTAssertEqual(visible.first?.kind, .door)
        XCTAssertTrue(tracker.render([door], projection: camera, evidence: evidence) { _ in 1 }.isEmpty)
        XCTAssertTrue(tracker.reproject(camera).isEmpty)
        let closer = try face(z: -1)
        let result = tracker.render([door, closer], projection: camera, evidence: evidence) { _ in nil }
        XCTAssertEqual(result.map(\.kind), [.wall])
    }

    func testOneRepeatedVoxelDoesNotCoverASmallWindow() throws {
        let window = try XCTUnwrap(ScanFace(id: UUID(), kind: .window, vertices: [
            SIMD3(-0.14,0.14,-2), SIMD3(0.14,0.14,-2), SIMD3(0.14,-0.14,-2), SIMD3(-0.14,-0.14,-2)
        ], direction: SIMD3(1,0,0)))
        var tracker = ScanSurfaceTracker(), evidence = CoverageEvidence()
        evidence.commit(frame(), projected: [window.center])
        evidence.commit(frame(x: 0.5), projected: [window.center])
        let result = tracker.render([window], projection: try camera(), evidence: evidence) { _ in nil }
        XCTAssertEqual(result.count, 1)
        XCTAssertTrue(result.first?.state != .multiple)
    }

    func testOnlyForegroundObjectsMaskTheWall() throws {
        let wall = try face(), projection = try camera()
        func box(_ z: Float) -> ScanObstacle {
            var pose = matrix_identity_float4x4
            pose.columns.3.z = z
            return ScanObstacle(transform: pose, dimensions: SIMD3(0.45, 0.4, 0.35))
        }
        var tracker = ScanSurfaceTracker()
        let view = tracker.render([wall], projection: projection, evidence: CoverageEvidence(),
                                  obstacles: [box(-1), box(-3), box(1)]) { _ in nil }
        XCTAssertEqual(view.first?.masks.count, 1)
        XCTAssertTrue(view[0].masks[0].allSatisfy { $0.x > 0 && $0.x < 1 })
        XCTAssertEqual(tracker.reproject(projection), view)
    }

    func testOffCameraOrDegenerateGeometryIsSkipped() throws {
        var tracker = ScanSurfaceTracker()
        XCTAssertNil(ScanFace(id: UUID(), kind: .wall, vertices: [], direction: .zero))
        let faces = try [face(z: 1), face(z: -0.1), face(z: -7)]
        XCTAssertTrue(tracker.render(faces, projection: try camera(), evidence: CoverageEvidence()) { _ in nil }.isEmpty)
    }
}
