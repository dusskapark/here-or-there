import XCTest
@testable import SpatialCapture

final class ScanCoverageTests: XCTestCase {
    private let wall = SIMD3<Float>(0, 0, -2)

    private func sample(x: Float = 0, z: Float = 0, depth: Float? = nil, confidence: UInt8 = 2,
                        tracking: String = "normal", issue: String? = nil,
                        zoom: Double = 1) -> SensorFrame {
        let range = depth.map { value in withUnsafeBytes(of: value) { Data($0) } }
        let f = Float(zoom)
        return SensorFrame(jpeg: Data([1]), thumbnail: Data([1]), date: Date(), timestamp: 1,
                           width: 1, height: 1,
                           transform: [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, x, 0, z, 1],
                           intrinsics: [f, 0, 0, 0, f, 0, 0.5, 0.5, 1], tracking: tracking,
                           quality: issue, depth: range, confidence: depth == nil ? nil : Data([confidence]),
                           depthWidth: depth == nil ? nil : 1, depthHeight: depth == nil ? nil : 1,
                           orientation: 6, manual: false, zoom: zoom)
    }

    func testOnlyDistinctViewpointsProduceMultipleCoverage() {
        var evidence = CoverageEvidence()
        XCTAssertEqual(evidence.state(at: wall, from: .zero), .unseen)
        evidence.commit(sample(depth: 2))
        evidence.commit(sample(x: 0.05), projected: [wall])
        evidence.commit(sample(z: 0.4), projected: [wall])
        XCTAssertEqual(evidence.state(at: wall, from: .zero), .single)
        evidence.commit(sample(x: 0.4), projected: [wall])
        XCTAssertEqual(evidence.state(at: wall, from: .zero), .multiple)
    }

    func testInvalidObservationsDoNotPaintTheView() {
        var evidence = CoverageEvidence()
        evidence.commit(sample(depth: 2, confidence: 0))
        evidence.commit(sample(depth: 2, tracking: "limited"))
        evidence.commit(sample(depth: 2, issue: "흔들림"))
        evidence.commit(sample(depth: .nan))
        evidence.commit(sample())
        XCTAssertEqual(evidence.state(at: wall, from: .zero), .unseen)
    }

    func testCloserObjectAndOppositeWallFaceAreSeparate() {
        var evidence = CoverageEvidence()
        evidence.commit(sample(depth: 2))
        XCTAssertEqual(evidence.state(at: SIMD3(0, 0, -1), from: .zero), .unseen)
        XCTAssertEqual(evidence.state(at: wall, from: SIMD3(0, 0, -3)), .unseen)
    }

    func testZoomUsesCroppedIntrinsicsExactlyOnce() throws {
        let uv = CGPoint(x: 0.75, y: 0.25)
        let crop = CoverageCamera.centered(uv, zoom: 2)
        let wide = try XCTUnwrap(CoverageCamera(sample()))
        let detail = try XCTUnwrap(CoverageCamera(sample(zoom: 2)))
        XCTAssertEqual(crop, CGPoint(x: 0.625, y: 0.375))
        XCTAssertEqual(detail.world(uv, z: 2), wide.world(crop, z: 2))
        XCTAssertEqual(wide.world(uv, z: 2), SIMD3(0.5, 0.5, -2))
    }

    func testBriefGuidanceDoesNotFlashOrBypassAutoCaptureGate() {
        var filter = CaptureGuidanceFilter()
        XCTAssertEqual(filter.display("흐림", at: 1), "")
        XCTAssertEqual(filter.display(nil, at: 1.5), "")
        XCTAssertEqual(filter.display("어두움", at: 2), "")
        XCTAssertEqual(filter.display("흐림", at: 2.6), "")
        XCTAssertEqual(filter.display("흐림", at: 3.6), "흐림")
        XCTAssertEqual(filter.display(nil, at: 3.7), "")
    }

    #if DEBUG && targetEnvironment(simulator)
    @MainActor func testPreviewZoomAndPause() async throws {
        let coverage = ScanCoverage()
        coverage.preview(zoom: 1)
        let wide = coverage.surfaces
        XCTAssertTrue(wide.contains { $0.state == .unseen })
        XCTAssertTrue(wide.contains { $0.state == .single })
        XCTAssertTrue(wide.contains { $0.state == .multiple })
        XCTAssertTrue(wide.contains { $0.kind == .window })
        let map = coverage.mapLines
        XCTAssertFalse(map.isEmpty)
        coverage.preview(zoom: 2)
        XCTAssertNotEqual(wide, coverage.surfaces)
        XCTAssertEqual(map, coverage.mapLines)
        coverage.hide()
        XCTAssertTrue(coverage.surfaces.isEmpty)
        XCTAssertTrue(coverage.mapLines.isEmpty)
    }
    #endif
}
