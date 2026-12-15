import XCTest
import simd
@testable import SpatialCaptureMac

final class GeometryTests: XCTestCase {
    private func bounds(_ mesh: SurfaceMesh) -> (SIMD3<Float>, SIMD3<Float>) {
        var lo = SIMD3<Float>(repeating: .infinity), hi = -lo
        for vertex in mesh.vertices {
            lo = simd_min(lo, vertex.position)
            hi = simd_max(hi, vertex.position)
        }
        return (lo, hi)
    }

    func testDimensionedFurnitureAndNormals() {
        for type in ["sofa", "bed", "chair", "desk", "table", "wardrobe", "cabinet", "appliance", "shelf", "rug", "other"] {
            let furniture = Furnishing(name: "배치 가구", type: type, width: 168, depth: 94, height: type == "rug" ? 1.8 : 82)
            let mesh = SceneGeometry.furniture(furniture)
            let (lo, hi) = bounds(mesh)
            XCTAssertEqual(mesh.layer, "furniture")
            XCTAssertLessThan(simd_distance(lo, SIMD3(-0.84,0,-0.47)), 0.00001, type)
            XCTAssertLessThan(simd_distance(hi, SIMD3(0.84,furniture.height/100,0.47)), 0.00001, type)
            XCTAssertTrue(mesh.vertices.allSatisfy { abs(simd_length($0.normal)-1) < 0.0001 }, type)
            XCTAssertTrue(mesh.indices.allSatisfy { Int($0) < mesh.vertices.count })
            XCTAssertEqual(mesh.indices.count % 3, 0)
        }
    }

    func testManualAndMeasuredRoomsRespectCutawayAndConcaveFloor() throws {
        var room = MeasuredRoom(name: "Room", width: 500, depth: 300, height: 270, center: SIMD2(1,2))
        let manual = SceneGeometry.room(room)
        let base = try XCTUnwrap(manual.first { $0.layer == "base" })
        XCTAssertLessThan(simd_distance(bounds(base).0, SIMD3(-1.5,-0.05,0.5)), 0.0001)
        XCTAssertEqual(bounds(try XCTUnwrap(manual.first { $0.layer == "low" })).1.y, 0.96, accuracy: 0.001)
        XCTAssertEqual(bounds(try XCTUnwrap(manual.first { $0.layer == "upper" })).1.y, 2.7, accuracy: 0.001)
        room.walls = [MeasuredWall(x: 2, z: 1, width: 180, height: 100, angle: 90, bottom: 110, isWindow: true)]
        room.floors = [[SIMD2(0,0), SIMD2(0,3), SIMD2(1,3), SIMD2(1,1), SIMD2(4,1), SIMD2(4,0), SIMD2(0,0)]]
        let measured = SceneGeometry.room(room)
        XCTAssertEqual(measured.map(\.layer), ["base", "upper"])
        let glass = try XCTUnwrap(measured.last)
        XCTAssertTrue(glass.vertices.allSatisfy { $0.color.w < 1 })
        XCTAssertEqual(bounds(glass).0.y, 1.1, accuracy: 0.001)
        XCTAssertEqual(bounds(glass).1.z, 1.9, accuracy: 0.001)
        let floor = try XCTUnwrap(measured.first)
        func p(_ i: Int) -> SIMD3<Float> { floor.vertices[Int(floor.indices[i])].position }
        var area: Float = 0
        for i in stride(from: 0, to: floor.indices.count, by: 3) {
            let cross = simd_cross(p(i+1)-p(i), p(i+2)-p(i))
            XCTAssertGreaterThan(cross.y, 0)
            area += cross.y/2
        }
        XCTAssertEqual(area, 6, accuracy: 0.001)
    }

    func testExportBakesPlacementAndStripsPrivateNamesAndIDs() throws {
        let item = Furnishing(name: "Private name #123", type: "desk", width: 105, depth: 50, height: 75)
        let mesh = SceneGeometry.furniture(item)
        var transform = matrix_identity_float4x4
        transform.columns.0.x = -2
        transform.columns.3 = SIMD4(3,0,1,1)
        let bytes = try SceneGeometry.exportGLB([DrawPart(mesh: mesh, transform: transform, placementID: item.id)])
        XCTAssertNil(bytes.range(of: Data(item.name.utf8)))
        XCTAssertNil(bytes.range(of: Data(item.id.uuidString.utf8)))
        let decoded = try XCTUnwrap(SceneGeometry.loadGLB(bytes).first)
        XCTAssertEqual(decoded.layer, mesh.layer)
        XCTAssertEqual(decoded.vertices[0].color, mesh.vertices[0].color)
        XCTAssertEqual(decoded.indices[1], mesh.indices[2])
        XCTAssertEqual(bounds(decoded).1.x, 4.05, accuracy: 0.001)
        XCTAssertEqual(bounds(decoded).0.z, 0.75, accuracy: 0.001)
    }

    private func triangle(_ edit: (inout [String: Any]) -> Void = { _ in }) throws -> Data {
        var document: [String: Any] = [
            "asset":["version":"2.0"], "buffers":[["byteLength":36]],
            "bufferViews":[["buffer":0, "byteLength":36]],
            "accessors":[["bufferView":0,"componentType":5126,"type":"VEC3","count":3]],
            "meshes":[["primitives":[["attributes":["POSITION":0]]]]],
            "nodes":[["children":[1],"translation":[1,0,0],"extras":["layer":"base"]],["mesh":0,"scale":[2,1,1]]],
            "scenes":[["nodes":[0]]],
        ]
        edit(&document)
        var json = try JSONSerialization.data(withJSONObject: document)
        while json.count % 4 != 0 { json.append(32) }
        var bytes = Data()
        let header: [UInt32] = [0x46546C67, 2, UInt32(json.count + 64), UInt32(json.count), 0x4E4F534A]
        header.withUnsafeBytes { bytes.append(contentsOf: $0) }
        bytes.append(json)
        [UInt32(36),0x004E4942].withUnsafeBytes { bytes.append(contentsOf: $0) }
        let positions: [Float] = [0,0,0, 1,0,0, 0,1,0]
        positions.withUnsafeBytes { bytes.append(contentsOf: $0) }
        return bytes
    }

    func testGLTFHierarchyAndMissingNormals() throws {
        let mesh = try XCTUnwrap(SceneGeometry.loadGLB(triangle()).first)
        XCTAssertEqual(mesh.layer, "base")
        XCTAssertEqual(mesh.vertices[1].position, SIMD3(3,0,0))
        XCTAssertEqual(mesh.vertices[2].normal, SIMD3(0,0,1))
    }

    func testRejectsInvalidInputs() throws {
        let valid = try triangle()
        XCTAssertThrowsError(try SceneGeometry.loadGLB(valid.dropLast()))
        XCTAssertThrowsError(try SceneGeometry.loadGLB(triangle { $0["nodes"] = [["children":[0]]] }))
        XCTAssertThrowsError(try SceneGeometry.loadGLB(triangle { $0["bufferViews"] = [["buffer":0, "byteLength":Int.max]] }))
        XCTAssertThrowsError(try SceneGeometry.loadGLB(triangle { $0["images"] = [["uri":"https://example.org/image.png"]] }))
        XCTAssertThrowsError(try SceneGeometry.loadGLB(triangle { $0["buffers"] = [["byteLength":36,"uri":"file:///private"]] }))
        XCTAssertThrowsError(try SceneGeometry.loadGLB(triangle { $0["extensionsRequired"] = ["KHR_draco_mesh_compression"] }))
        var malformed = try SceneGeometry.exportGLB([DrawPart(mesh: SceneGeometry.loadGLB(valid)[0])])
        malformed[malformed.endIndex-1] = 255
        XCTAssertThrowsError(try SceneGeometry.loadGLB(malformed))
    }

}
