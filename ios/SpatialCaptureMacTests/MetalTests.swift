import XCTest
import MetalKit
@testable import SpatialCaptureMac

final class MetalTests: XCTestCase {
    func testProjectionMapsBottomLeftAndKeepsZoomAnchor() {
        var camera = StudioCamera(size: [1200, 800], plan: true)
        let center = camera.floorPoint([600, 400])
        XCTAssertEqual(center.x, 0, accuracy: 0.0001)
        XCTAssertEqual(center.y, 0, accuracy: 0.0001)
        let topRight = camera.floorPoint([1200, 800])
        XCTAssertGreaterThan(topRight.x, 0)
        XCTAssertLessThan(topRight.y, 0)
        camera.plan = false
        camera.floor = -0.35
        let p = SIMD2<Float>(328, 636)
        let anchor = camera.floorPoint(p)
        camera.zoom(at: p, factor: 1.6)
        XCTAssertLessThan(simd_distance(camera.floorPoint(p), anchor), 0.0001)
        let projected = camera.projection * SIMD4<Float>(anchor.x, camera.floor, anchor.y, 1)
        XCTAssertEqual(projected.x, p.x / 600 - 1, accuracy: 0.0001)
        XCTAssertEqual(projected.y, p.y / 400 - 1, accuracy: 0.0001)
    }

    private func square() -> SurfaceMesh {
        let positions: [SIMD3<Float>] = [[-1,0,-1], [1,0,-1], [1,0,1], [-1,0,1]]
        return SurfaceMesh(name: "test", layer: "base", vertices: positions.map {
            SurfaceVertex(position: $0, normal: [0,1,0], color: [0.7,0.02,0.01,1])
        }, indices: [0,1,2,0,2,3])
    }

    func testTrianglePickingInLocalSpace() {
        let mesh = square()
        var world = matrix_identity_float4x4
        world.columns.3 = [10,2,1,1]
        let ray = StudioRay(origin: [10,4,1], direction: [0,-1,0])
        XCTAssertNil(ray.firstIntersection(with: mesh, before: 50))
        let local = ray.local(world.inverse)
        XCTAssertEqual(local.firstIntersection(with: mesh, before: 50), 2)
        XCTAssertNil(local.firstIntersection(with: mesh, before: 1))
    }

    @MainActor
    func testRenderSnapshotAndSelectNearestFurniture() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("Metal device unavailable") }
        let mesh = square(), id = UUID()
        var offset = matrix_identity_float4x4
        offset.columns.3.y = 0.4
        let parts = [DrawPart(mesh: mesh), DrawPart(mesh: mesh, placementID: UUID()),
                     DrawPart(mesh: mesh, transform: offset, placementID: id)]
        let renderer = try StudioRenderer(device: device)
        try renderer.update(parts, refit: true)
        renderer.camera.plan = true
        renderer.camera.size = [256, 192]
        XCTAssertEqual(renderer.pick([128,96])?.0, id)
        XCTAssertNil(renderer.pick([3,3]))
        let image = try MetalViewport.snapshot(parts: parts, selected: id, warnings: [id], plan: true,
                                               zoom: 1, floorY: 0, size: CGSize(width: 256, height: 192))
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(image.tiffRepresentation)))
        XCTAssertEqual(bitmap.pixelsWide, 256)
        XCTAssertEqual(bitmap.pixelsHigh, 192)
        let center = try XCTUnwrap(bitmap.colorAt(x: 128, y: 96)?.usingColorSpace(.sRGB))
        let background = try XCTUnwrap(bitmap.colorAt(x: 2, y: 2)?.usingColorSpace(.sRGB))
        XCTAssertGreaterThan(center.redComponent, center.blueComponent + 0.4)
        XCTAssertGreaterThan(background.blueComponent, 0.7)
    }
}
