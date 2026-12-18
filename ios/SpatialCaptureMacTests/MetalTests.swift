import XCTest
import MetalKit
@testable import SpatialCaptureMac

final class MetalTests: XCTestCase {
    func testMirrorOnlyAcceptsBoundedCameraInput() throws {
        for line in ["", "0 delete 0 0 0", "1 orbit nan 0 0", "1 pan 0 inf 0",
                     "7 zoom 0 0 1.5", "-2 read 0 0 0", "3 plan 0 0 0 extra"] {
            XCTAssertNil(MirrorInput(line))
        }
        var camera = StudioCamera(size:[800,600])
        try XCTUnwrap(MirrorInput("4 orbit 0.2 0.3 0")).apply(to:&camera)
        XCTAssertNotEqual(camera.yaw, StudioCamera().yaw)
        XCTAssertLessThanOrEqual(camera.elevation, 1.56)
        try XCTUnwrap(MirrorInput("6 plan 0 0 0")).apply(to:&camera)
        XCTAssertTrue(camera.plan)
        let old = camera.yaw
        try XCTUnwrap(MirrorInput("8 orbit 0.2 0 0")).apply(to:&camera)
        XCTAssertEqual(camera.yaw, old)
        XCTAssertNotEqual(camera.offset, .zero)
        try XCTUnwrap(MirrorInput("10 zoom 0 0 0.23")).apply(to:&camera)
        XCTAssertGreaterThan(camera.gestureZoom, 1)
        try XCTUnwrap(MirrorInput("12 fit 0 0 0")).apply(to:&camera)
        XCTAssertEqual(camera.offset, .zero)
        XCTAssertEqual(camera.gestureZoom, 1)
    }

    @MainActor
    func testMirrorReusesNativeSurfaceAndDetectsEdits() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("Metal unavailable") }
        let renderer = try StudioRenderer(device:device)
        let mesh = square()
        let parts = [DrawPart(mesh:mesh)]
        XCTAssertTrue(try renderer.update(parts, refit:true))
        XCTAssertFalse(try renderer.update(parts, refit:false))
        renderer.camera.plan = true
        renderer.camera.size = [256,192]
        func pixels(_ w:Int, _ h:Int, mirror:Bool, reuse:Bool) throws -> Data {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat:StudioRenderer.outputFormat,
                                                              width:w,height:h,mipmapped:false)
            d.storageMode = .shared
            d.usage = .renderTarget
            let tex = try XCTUnwrap(device.makeTexture(descriptor:d))
            let work = try renderer.draw(into:tex,mirror:mirror,reuseSurface:reuse)
            work.waitUntilCompleted()
            XCTAssertEqual(work.status,.completed)
            var data = Data(count:w*h*4)
            data.withUnsafeMutableBytes {
                tex.getBytes($0.baseAddress!,bytesPerRow:w*4,from:MTLRegionMake2D(0,0,w,h),mipmapLevel:0)
            }
            return data
        }
        let original = try pixels(256,192,mirror:false,reuse:false)
        let live = try pixels(256,192,mirror:true,reuse:true)
        XCTAssertTrue(original == live)
        _ = try pixels(96,72,mirror:true,reuse:false)
        renderer.releaseMirror()
        let restored = try pixels(256,192,mirror:true,reuse:true)
        XCTAssertTrue(original == restored)
        var move = matrix_identity_float4x4
        move.columns.3.x = 0.4
        XCTAssertTrue(try renderer.update([DrawPart(mesh:mesh,transform:move)],refit:false))
        let changed = try pixels(256,192,mirror:true,reuse:false)
        XCTAssertTrue(changed != original)
    }

    @MainActor func testCaptureComparisonFramesTheTargetAndRestoresTheCamera() throws {
        guard let device = MTLCreateSystemDefaultDevice() else {throw XCTSkip("Metal unavailable")}
        let view = StudioView(frame:CGRect(x:0,y:0,width:760,height:500),device:device)
        let renderer = try XCTUnwrap(view.renderer)
        let id = UUID()
        let room = MeasuredRoom(name:"Room",width:920,depth:780,height:270)
        let chair = Furnishing(name:"Chair",type:"chair",width:47,depth:50,height:76)
        let mesh = SceneGeometry.furniture(chair)
        var pose = matrix_identity_float4x4
        pose.columns.3 = [2,0,2,1]
        var parts = SceneGeometry.room(room).map {DrawPart(mesh:$0)}
        parts.append(DrawPart(mesh:mesh,transform:pose,placementID:id))
        var scene = MetalViewport(parts:parts,selected:id,warnings:[],plan:false,reset:0,zoom:1,floorY:0,
                                  onSelect:{_ in},onMove:{_,_,_ in},onDrop:{_,_ in})
        view.apply(scene)
        renderer.camera.offset = [-0.2,0,0.4]
        renderer.camera.yaw = 0.5
        renderer.camera.gestureZoom = 1.3
        let original = renderer.camera
        scene.comparisonTarget = id
        view.apply(scene)
        XCTAssertEqual(renderer.camera.center.x,2,accuracy:0.02)
        XCTAssertEqual(renderer.camera.center.z,2,accuracy:0.02)
        XCTAssertGreaterThan(renderer.camera.gestureZoom,original.gestureZoom)
        renderer.camera.yaw += 0.2
        let rotated = renderer.camera.yaw
        view.apply(scene)
        XCTAssertEqual(renderer.camera.yaw,rotated)
        scene.comparisonTarget = nil
        view.apply(scene)
        XCTAssertEqual(renderer.camera.yaw,original.yaw)
        XCTAssertEqual(renderer.camera.offset,original.offset)
        XCTAssertEqual(renderer.camera.gestureZoom,original.gestureZoom)
    }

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
