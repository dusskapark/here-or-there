import XCTest
import MetalKit
@testable import SpatialCaptureMac

final class RenderGuideTests: XCTestCase {
    private func piece(_ x: Float, _ z: Float, yaw: Float = 0, elevation: Float = 0,
                       height: Float = 1, width: Float = 1, depth: Float = 1) -> DragFootprint {
        var m = simd_float4x4(simd_quatf(angle: yaw, axis: SIMD3<Float>(0,1,0)))
        m.columns.3 = [x, elevation, z, 1]
        let box = StudioBounds(low: [-width/2, 0, -depth/2], high: [width/2, height, depth/2])
        return DragFootprint(id: UUID(), local: box, transform: m)!
    }

    func testNearestRotatedEdgePairMeasuresPerpendicularGapAtSharedHeight() throws {
        let angle: Float = .pi / 4
        let a = piece(0, 0, yaw: angle, height: 0.45)
        let b = piece(cos(angle)*1.45, -sin(angle)*1.45, yaw: angle)
        let gap = try XCTUnwrap(a.nearest(in: [a, piece(4,0), b]))
        XCTAssertEqual(gap.metres, 0.45, accuracy: 0.0001)
        XCTAssertEqual(gap.from.x, cos(angle) * 0.5, accuracy: 0.0001)
        XCTAssertEqual(gap.from.z, -sin(angle) * 0.5, accuracy: 0.0001)
        XCTAssertEqual(gap.from.y, gap.to.y)
        XCTAssertLessThanOrEqual(gap.from.y, 0.45)
        XCTAssertEqual(gap.caption, L10n.language == "ko" ? "약 45 cm" : "About 45 cm")
    }

    func testCornerDistanceAndNoFalseClearanceForOverlapContactOrSeparateHeights() throws {
        let selected = piece(0,0)
        let diagonal = piece(1.3,1.4)
        let above = piece(1.05,0,elevation:1)
        let gap = try XCTUnwrap(selected.nearest(in:[diagonal, above]))
        XCTAssertEqual(gap.metres, 0.5, accuracy: 0.0001)
        XCTAssertNil(selected.nearest(in: [above]))
        XCTAssertNil(selected.nearest(in: [diagonal, piece(0.5,0,yaw:0.5)]))
        XCTAssertNil(selected.nearest(in: [diagonal, piece(1,0)]))
        XCTAssertNil(selected.nearest(in: [diagonal], blocked: { _ in true }))
        XCTAssertNil(selected.nearest(in: [selected]))
    }

    func testRenderedWorldProjectionMatchesMoveCoordinatesInBothModes() {
        for plan in [false,true] {
            var camera = StudioCamera(size: [1177,1058], plan: plan, zoom: 1.4, yaw: 0.7, floor: 0.4)
            camera.editorMode = true
            camera.pan([10,20])
            let a = SIMD3<Float>(-0.4,0.4,0.1)
            let result = camera.floorPoint(camera.project(a))
            XCTAssertEqual(a.x, result.x, accuracy: 0.0001)
            XCTAssertEqual(a.z, result.y, accuracy: 0.0001)
        }
    }

    @MainActor
    func testEditorPaperAndThumbnailBackgroundsAreIndependent() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("Metal unavailable") }
        let renderer = try StudioRenderer(device: device)
        let room = MeasuredRoom(name: "Test",width:500,depth:400,height:280)
        let walls = SceneGeometry.room(room).map { DrawPart(mesh: $0) }
        for background in [StudioBackdrop.light, .graphite, .transparent, .showroom] {
            renderer.backdrop = background
            try renderer.update(walls, refit: true)
            let image = try renderer.image(size: CGSize(width: 400, height: 320))
            let bitmap = try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(image.tiffRepresentation)))
            var bytes = [Int](repeating: 0, count: 4)
            bitmap.getPixel(&bytes, atX: 1, y: 1)
            switch background {
            case .light: XCTAssertGreaterThan(bytes[0], 210)
            case .graphite:
                for (channel, target) in zip(bytes, [38,37,42,255]) {
                    XCTAssertLessThanOrEqual(abs(channel-target), 2)
                }
            case .transparent: XCTAssertEqual(bytes[3], 0)
            case .showroom:
                for (channel, target) in zip(bytes, [67,70,78,255]) {
                    XCTAssertLessThanOrEqual(abs(channel-target), 3)
                }
            }
        }
    }
}
