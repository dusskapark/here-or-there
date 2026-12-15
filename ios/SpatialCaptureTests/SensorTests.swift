import CoreVideo
import simd
import XCTest
@testable import SpatialCapture

final class SensorTests: XCTestCase {
    private func pose(at time: TimeInterval, x: Float = 0, yaw: Float = 0) -> CameraPose {
        var transform = simd_float4x4(simd_quatf(angle: yaw, axis: SIMD3<Float>(0, 1, 0)))
        transform.columns.3 = SIMD4<Float>(x, 0, 0, 1)
        return CameraPose(transform: transform, timestamp: time)
    }

    func testFirstFrameAndDuplicates() {
        let first = pose(at: 0)
        XCTAssertTrue(first.shouldSave(after: nil, depth: true, warm: false))
        XCTAssertFalse(pose(at: 10).shouldSave(after: first, depth: true, warm: false))
        XCTAssertFalse(pose(at: 0.3, x: 0.6).shouldSave(after: first, depth: false, warm: false))
        XCTAssertTrue(pose(at: 1, x: 0.6).shouldSave(after: first, depth: true, warm: false))
    }

    func testPhotoModeCollectsMoreOverlapThanDepthMode() {
        let first = pose(at: 0)
        for candidate in [pose(at: 1, x: 0.35), pose(at: 1, yaw: 0.30)] {
            XCTAssertTrue(candidate.shouldSave(after: first, depth: false, warm: false))
            XCTAssertFalse(candidate.shouldSave(after: first, depth: true, warm: false))
        }
        XCTAssertTrue(pose(at: 1, yaw: -0.4).shouldSave(after: first, depth: true, warm: false))
    }

    func testHeatReducesCaptureFrequency() {
        let first = pose(at: 0)
        XCTAssertFalse(pose(at: 1, x: 1).shouldSave(after: first, depth: false, warm: true))
        XCTAssertTrue(pose(at: 3, x: 1).shouldSave(after: first, depth: false, warm: true))
    }

    func testMotionUsesShortValidIntervalsOnly() {
        let first = pose(at: 0)
        XCTAssertFalse(first.movingQuickly(since: nil))
        XCTAssertTrue(pose(at: 0.2, x: 0.4).movingQuickly(since: first))
        XCTAssertTrue(pose(at: 0.2, yaw: -0.4).movingQuickly(since: first))
        XCTAssertFalse(pose(at: 0.2, x: 0.1, yaw: 0.1).movingQuickly(since: first))
        XCTAssertFalse(pose(at: 0, x: 2).movingQuickly(since: first))
        XCTAssertFalse(pose(at: 10, x: 20).movingQuickly(since: first))
    }

    func testTranslationIsStoredInLastColumn() {
        var transform = matrix_identity_float4x4
        transform.columns.3 = SIMD4<Float>(2, -1, 6, 1)
        XCTAssertEqual(transform.packedColumns, [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 2, -1, 6, 1])
    }

    private func makeBuffer(_ format: OSType, width: Int = 32, height: Int = 24) throws -> CVPixelBuffer {
        var result: CVPixelBuffer?
        let properties = [kCVPixelBufferBytesPerRowAlignmentKey: 64] as CFDictionary
        let code = CVPixelBufferCreate(nil, width, height, format, properties, &result)
        XCTAssertEqual(code, kCVReturnSuccess)
        return try XCTUnwrap(result)
    }

    private func fillLuma(_ image: CVPixelBuffer, pattern: (Int, Int) -> UInt8) throws {
        XCTAssertEqual(CVPixelBufferLockBaseAddress(image, []), kCVReturnSuccess)
        defer { CVPixelBufferUnlockBaseAddress(image, []) }
        let base = try XCTUnwrap(CVPixelBufferGetBaseAddressOfPlane(image, 0))
            .assumingMemoryBound(to: UInt8.self)
        let stride = CVPixelBufferGetBytesPerRowOfPlane(image, 0)
        for row in 0..<CVPixelBufferGetHeightOfPlane(image, 0) {
            for column in 0..<CVPixelBufferGetWidthOfPlane(image, 0) {
                base[row * stride + column] = pattern(column, row)
            }
        }
    }

    func testFrameAssessmentDetectsDarkClippedAndFeaturelessFrames() throws {
        let image = try makeBuffer(kCVPixelFormatType_420YpCbCr8BiPlanarFullRange)
        try fillLuma(image) { _, _ in 12 }
        let dark = try XCTUnwrap(FrameAssessment.sample(image))
        XCTAssertEqual(dark.mean, 12)
        XCTAssertNotNil(dark.warning)
        try fillLuma(image) { _, _ in 255 }
        let bright = try XCTUnwrap(FrameAssessment.sample(image))
        XCTAssertEqual(bright.clipped, 1)
        XCTAssertNotNil(bright.warning)
        try fillLuma(image) { _, _ in 120 }
        let flat = try XCTUnwrap(FrameAssessment.sample(image))
        XCTAssertEqual(flat.edgeEnergy, 0)
        XCTAssertNotNil(flat.warning)
        try fillLuma(image) { x, y in (x + y).isMultiple(of: 2) ? 90 : 150 }
        let detail = try XCTUnwrap(FrameAssessment.sample(image))
        XCTAssertEqual(detail.mean, 120, accuracy: 0.01)
        XCTAssertNil(detail.warning)
    }

    func testPackedDepthAndConfidenceStripRowPadding() throws {
        for (format, bytes) in [(kCVPixelFormatType_DepthFloat32, 4),
                                (kCVPixelFormatType_OneComponent8, 1)] {
            let image = try makeBuffer(format, width: 6, height: 4)
            let pitch = CVPixelBufferGetBytesPerRow(image)
            XCTAssertGreaterThan(pitch, 6 * bytes)
            let expected = Data((0..<(24 * bytes)).map(UInt8.init))
            do {
                XCTAssertEqual(CVPixelBufferLockBaseAddress(image, []), kCVReturnSuccess)
                defer { CVPixelBufferUnlockBaseAddress(image, []) }
                let base = try XCTUnwrap(CVPixelBufferGetBaseAddress(image)).assumingMemoryBound(to: UInt8.self)
                base.update(repeating: 255, count: pitch * 4)
                for row in 0..<4 {
                    for index in 0..<(6 * bytes) {
                        base[row * pitch + index] = expected[row * 6 * bytes + index]
                    }
                }
            }
            XCTAssertEqual(FrameEncoder.packed(image, bytesPerSample: bytes), expected)
        }
    }

    func testIncompatibleBufferFormatsAreIgnored() throws {
        let planar = try makeBuffer(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)
        XCTAssertNil(FrameEncoder.packed(planar, bytesPerSample: 1))
        XCTAssertNil(FrameAssessment.sample(try makeBuffer(kCVPixelFormatType_32BGRA)))
    }
}
