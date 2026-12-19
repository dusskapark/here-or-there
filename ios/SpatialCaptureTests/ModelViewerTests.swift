import XCTest
import ZIPFoundation
import UniformTypeIdentifiers
@testable import SpatialCapture

final class ModelViewerTests: XCTestCase {
    @MainActor func testDeleteInactiveLayoutSpaceKeepsCurrentLayout() throws {
        let store = ViewerPlannerStore(root: root)
        let id = UUID()
        let session = LayoutSession(NativeSource(name: "Test", projectID: id, model: nil, store: store))
        let chair = Furnishing(name: "Chair", type: "chair", width: 50, depth: 60, height: 85)
        session.register(chair)
        session.addRoom(MeasuredRoom(name: "Remove", width: 400, depth: 350, height: 250))
        let removed = try XCTUnwrap(session.target)
        session.place(chair)
        session.addRoom(MeasuredRoom(name: "Keep", width: 400, depth: 350, height: 250))
        let kept = try XCTUnwrap(session.target)
        session.place(chair)

        XCTAssertTrue(session.removeTarget(removed.id))
        XCTAssertEqual(session.target?.id, kept.id)
        let reopened = LayoutSession(NativeSource(name: "Test", projectID: id, model: nil, store: store))
        XCTAssertEqual(reopened.book.targets.map(\.id), [kept.id])
        XCTAssertNil(reopened.book.layouts[removed.id])
        XCTAssertEqual(reopened.book.library.map(\.id), [chair.id])
        XCTAssertEqual(reopened.items, session.items)

        XCTAssertTrue(reopened.removeTarget(kept.id))
        XCTAssertNil(reopened.target)
        XCTAssertTrue(try store.loadBook().targets.isEmpty)
    }

    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: root.path) {
            try FileManager.default.removeItem(at: root)
        }
    }

    /// One uncompressed triangle, with no application files or captured data.
    private func model(_ edit: (inout [String: Any]) -> Void = { _ in }) throws -> Data {
        let positions: [Float] = [0,0,0, 1,0,0, 0,1,0]
        let payload = positions.withUnsafeBytes { Data($0) }
        var json: [String: Any] = [
            "asset": ["version": "2.0"],
            "scenes": [["nodes": [0]]],
            "nodes": [["mesh": 0]],
            "meshes": [["primitives": [["attributes": ["POSITION": 0]]]]],
            "accessors": [["bufferView": 0, "componentType": 5126, "count": 3, "type": "VEC3",
                           "min": [0,0,0], "max": [1,1,0]]],
            "bufferViews": [["buffer": 0, "byteLength": payload.count]],
            "buffers": [["byteLength": payload.count]]
        ]
        edit(&json)
        var metadata = try JSONSerialization.data(withJSONObject: json)
        while metadata.count % 4 != 0 { metadata.append(0x20) }
        var result = Data()
        func append(_ value: Int) {
            withUnsafeBytes(of: UInt32(value).littleEndian) { result.append(contentsOf: $0) }
        }
        append(0x46546C67)
        append(2)
        append(28 + metadata.count + payload.count)
        append(metadata.count)
        append(0x4E4F534A)
        result.append(metadata)
        append(payload.count)
        append(0x004E4942)
        result.append(payload)
        return result
    }

    func testNativePreviewOnlyUsesValidatedMeshData() throws {
        let file = try ViewerModel(bytes:model())
        let preview = NativeSource(name:"집\n</script>",projectID:nil,model:file)
        XCTAssertTrue(preview.previewOnly)
        XCTAssertNil(preview.book)
        XCTAssertTrue(preview.scans.isEmpty)
        XCTAssertEqual(preview.home.meshes.count,1)
        XCTAssertEqual(preview.home.meshes[0].indices.count,3)
        XCTAssertEqual(preview.home.meshes[0].vertices.count,3)
    }

    func testPlannerUpgradeKeepsRoomGeometryAndOriginalBytes() throws {
        let store = ViewerPlannerStore(root:root)
        let raw = #"""
        {"library":[{"id":"a-b-c","name":"책장","type":"shelf","color":"#7599ab","width":80,"depth":32,"height":120}],
        "targets":[{"kind":"room","id":"key","name":"Studio","width":400,"depth":350,"height":250,
        "walls":[{"x":2,"z":1,"width":120,"height":90,"angle":90,"bottom":30}],
        "floors":[[{"x":1,"z":0},{"x":1,"z":2},{"x":3,"z":2}]],"center":{"x":2,"z":1}}],
        "layouts":{"key":[{"id":"1-2-3","name":"책장","type":"shelf","color":"#7599ab","width":80,"depth":32,"height":120,"x":1.5,"z":-1,"angle":270}]},
        "last":{"start-a":"key"}}
        """#
        try store.save(raw)
        let book = try store.loadBook()
        XCTAssertEqual(book.last["start-a"],"key")
        XCTAssertEqual(book.targets.first?.room?.walls.first?.bottom,30)
        XCTAssertEqual(book.targets.first?.room?.floors.first?.last,[3,2])
        XCTAssertEqual(book.layouts["key"]?.first?.angle,270)
        try store.writeBook(book)
        XCTAssertEqual(try store.loadBook().library,book.library)
        XCTAssertEqual(try store.loadBook().layouts,book.layouts)
        XCTAssertEqual(try String(contentsOf:root.appendingPathComponent("planner-1.0.json"),encoding:.utf8),raw)
        try store.save(#"{"version":99}"#)
        XCTAssertThrowsError(try store.loadBook())
        XCTAssertThrowsError(try store.writeBook(book))
        XCTAssertEqual(store.read(),#"{"version":99}"#)
    }

    @MainActor func testNativePlacementAndUndoSurviveReopening() throws {
        let store = ViewerPlannerStore(root:root)
        let id = UUID()
        let source = NativeSource(name:"Room",projectID:id,model:nil,store:store)
        let session = LayoutSession(source)
        session.addRoom(MeasuredRoom(name:"Room",width:400,depth:350,height:250))
        session.place(Furnishing(name:"Shelf",type:"shelf",width:80,depth:30,height:125))
        let item = try XCTUnwrap(session.chosen)
        session.move(item.id,to:[1.1,0.6],end:false)
        session.move(item.id,to:[1.2,0.6],end:true)
        session.turn(90)
        session.undo()
        XCTAssertEqual(session.items.first?.angle,0)
        session.redo()
        let next = LayoutSession(NativeSource(name:"Room",projectID:id,model:nil,store:store))
        XCTAssertEqual(next.items,session.items)
        XCTAssertEqual(next.items.first?.x,1.2)
        XCTAssertEqual(next.items.first?.angle,90)
        XCTAssertTrue(next.parts.contains(where: {$0.placementID == item.id}))
    }

    func testImportedSampleLayoutUsesContentRatherThanFilename() throws {
        let layers = ["foundation_base": "base", "loft_floor_loft": "loft",
                      "kitchen_cabinetry_fixed": "fixed", "living_sofa_furniture": "furniture"]
        let named = try model {
            $0["nodes"] = layers.map { ["mesh": 0, "name": $0.key, "extras": ["layer": $0.value]] }
            $0["scenes"] = [["nodes": [0,1,2,3]]]
        }
        XCTAssertTrue(try ViewerModel(bytes: named).sampleLayout)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let renamed = root.appendingPathComponent("SampleLayout.glb")
        try model().write(to: renamed)
        XCTAssertFalse(try ViewerModel(reading: renamed).sampleLayout)
    }

    func testRejectsNonGLBExternalReferencesAndBrokenMeshes() throws {
        let valid = try model()
        XCTAssertThrowsError(try ViewerModel(bytes: valid.dropLast()))
        XCTAssertThrowsError(try ViewerModel(bytes: Data("<html></html>".utf8)))
        XCTAssertThrowsError(try ViewerModel(bytes: model { $0["buffers"] = [["byteLength": 36, "uri": "https://example.org"]] }))
        XCTAssertThrowsError(try ViewerModel(bytes: model { $0["images"] = [["uri": "file:///private/model.png"]] }))
        XCTAssertThrowsError(try ViewerModel(bytes: model { $0["bufferViews"] = [["buffer": 0, "byteLength": 12]] }))
        XCTAssertThrowsError(try ViewerModel(bytes: model { $0["nodes"] = [["mesh": -1]] }))
        XCTAssertThrowsError(try ViewerModel(bytes: model { $0["nodes"] = [["mesh": 0, "children": [0]]] }))
        XCTAssertThrowsError(try ViewerModel(bytes: model { $0["scenes"] = [["nodes": [Int.max]]] }))
        XCTAssertThrowsError(try ViewerModel(bytes: model { $0["meshes"] = [] }))
        XCTAssertThrowsError(try ViewerModel(reading: XCTUnwrap(URL(string: "https://example.org/model.glb"))))
    }

    func testRejectsOversizeBeforeReading() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let url = root.appendingPathComponent("oversize.glb")
        try Data().write(to: url)
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: UInt64(ViewerModel.maximumBytes + 1))
        try handle.close()
        XCTAssertThrowsError(try ViewerModel(reading: url)) {
            XCTAssertTrue($0.localizedDescription.contains("32 MiB"))
        }
    }

    func testModelReplacementIsolationAndScanDeletion() throws {
        let models = ViewerModelStore(root: root.appendingPathComponent("SpatialModels"))
        let scans = CaptureStore(root: root.appendingPathComponent("SpatialCapture"))
        var project = try scans.create(name: "A", rooms: ["거실"], minutes: 10)
        try scans.addRoomPlan(Data("{}".utf8), segment: UUID(), to: &project)
        let other = UUID()
        let first = try ViewerModel(bytes: model())
        let second = try ViewerModel(bytes: model { $0["scene"] = 0 })
        try models.save(first, for: project.id)
        try models.save(first, for: other)
        try models.save(second, for: project.id)
        try scans.deleteCaptures(confirming: scans.captureDeletionPreview())
        XCTAssertTrue(try scans.load(project.id).roomPlans.isEmpty)
        let file = try XCTUnwrap(models.file(for: project.id))
        let values = try file.deletingLastPathComponent().resourceValues(forKeys: [.isExcludedFromBackupKey])
        XCTAssertEqual(values.isExcludedFromBackup, true)
        XCTAssertEqual(try ViewerModel(reading: file).bytes, second.bytes)
        try models.remove(for: project.id)
        XCTAssertNil(models.file(for: project.id))
        XCTAssertEqual(try ViewerModel(reading: XCTUnwrap(models.file(for: other))).bytes, first.bytes)
    }

    /// A 34-byte filename puts the first payload on USDZ's 64-byte boundary.
    private func package(_ layer: String = "#usda 1.0\ndef Cube \"Room\" {}\n",
                         ext: String = "usda", compressed: Bool = false) throws -> Data {
        let archive = try Archive(data: Data(), accessMode: .create)
        let payload = Data(layer.utf8)
        let name = String(repeating: "a", count: 33 - ext.utf8.count) + "." + ext
        try archive.addEntry(with: name, type: .file, uncompressedSize: Int64(payload.count),
                             compressionMethod: compressed ? .deflate : .none) { position, count in
            let start = Int(position)
            return payload.subdata(in: start..<(start + count))
        }
        return try XCTUnwrap(archive.data)
    }

    func testUSDAImportsAndReplacesLegacyModelWithoutDeletingSource() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let store = ViewerModelStore(root: root), id = UUID()
        let legacy = root.appendingPathComponent(id.uuidString + ".glb")
        try model().write(to: legacy)
        XCTAssertEqual(store.file(for: id)?.path, legacy.path)
        let original = root.appendingPathComponent("Room.USDZ")
        let contents = try package()
        try contents.write(to: original)
        let imported = try ViewerModel(reading: original)
        XCTAssertEqual(imported.format, .usdz)
        XCTAssertFalse(imported.sampleLayout)
        XCTAssertTrue(imported.meshes.isEmpty)
        try store.save(imported, for: id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacy.path))
        let saved = try XCTUnwrap(store.file(for: id))
        XCTAssertEqual(saved.pathExtension, "usdz")
        XCTAssertEqual(try ViewerModel(reading: saved).bytes, contents)
        try store.save(ViewerModel(bytes: model()), for: id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: saved.path))
        XCTAssertEqual(store.file(for: id)?.path, legacy.path)
        try store.save(imported, for: id)
        try store.remove(for: id)
        XCTAssertFalse(store.hasFile(for: id))
        XCTAssertEqual(try Data(contentsOf: original), contents)
        XCTAssertTrue(ViewerModel.allowedContentTypes.contains(.usdz))
        XCTAssertTrue(ViewerModel.allowedContentTypes.contains { $0.preferredFilenameExtension == "glb" })
    }

    func testRejectsInvalidUSDZWithoutChangingExistingModel() throws {
        let store = ViewerModelStore(root: root), id = UUID(), first = try ViewerModel(bytes: model())
        try store.save(first, for: id)
        let candidate = root.appendingPathComponent("broken.usdz")
        var corrupt = try package()
        corrupt[64] ^= 1
        let samples = try [
            model(), package("invalid"), package(ext: "txt"), package(compressed: true), corrupt,
            package("#usda 1.0\ndef Xform \"A\" (references = @https://example.org/room.usd@) {}"),
            package("#usda 1.0\ndef Xform \"A\" (references = @../outside.usd@) {}"),
            package("#usda 1.0\ndef Xform \"A\" { asset texture = @missing.jpg@ }")
        ]
        for bytes in samples {
            try bytes.write(to: candidate)
            XCTAssertThrowsError(try store.save(ViewerModel(reading: candidate), for: id))
        }
        XCTAssertThrowsError(try ViewerModel(reading: XCTUnwrap(URL(string: "https://example.org/model.usdz"))))
        XCTAssertThrowsError(try ViewerModel(reading: XCTUnwrap(URL(string: "file://host/path/model.usdz"))))
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(store.file(for: id))), first.bytes)
    }

    func testFailedCrossFormatWriteKeepsLegacyFile() throws {
        let store = ViewerModelStore(root: root), id = UUID(), first = try ViewerModel(bytes: model())
        try store.save(first, for: id)
        let blocked = root.appendingPathComponent(id.uuidString + ".usdz")
        try FileManager.default.createDirectory(at: blocked, withIntermediateDirectories: true)
        try Data([0]).write(to: blocked.appendingPathComponent("keep"))
        let second = try ViewerModel(bytes: package(), format: .usdz)
        XCTAssertThrowsError(try store.save(second, for: id))
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(store.file(for: id))), first.bytes)
    }

    func testLibraryLinksByIDAcrossDuplicateNamesAndRelaunch() throws {
        let captures = CaptureStore(root: root.appendingPathComponent("captures"))
        let folder = root.appendingPathComponent("models")
        let models = ViewerModelStore(root: folder)
        let first = try captures.create(name: "Home", rooms: ["거실"], minutes: 5)
        let second = try captures.create(name: "Home", rooms: ["작은방"], minutes: 10)
        let projects = try captures.summaries()
        try models.save(ViewerModel(bytes: model()), for: first.id)
        XCTAssertEqual(models.formats(for: projects), [first.id: "GLB"])
        try models.save(ViewerModel(bytes: package(), format: .usdz), for: second.id)
        let reopened = ViewerModelStore(root: folder)
        XCTAssertEqual(reopened.formats(for: projects), [first.id: "GLB", second.id: "USDZ"])
        try reopened.remove(for: first.id)
        XCTAssertEqual(reopened.formats(for: projects), [second.id: "USDZ"])
    }

    func testPlannerSharesOneLocalDocumentAndRejectsInvalidWrites() throws {
        let folder = root.appendingPathComponent("planner")
        let store = ViewerPlannerStore(root: folder)
        XCTAssertNil(store.read())
        let text = #"{"rooms":{"a":[],"b":[]},"name":"책상 </script>"}"#
        try store.save(text)
        XCTAssertEqual(ViewerPlannerStore(root: folder).read(), text)
        XCTAssertTrue(try folder.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
        XCTAssertThrowsError(try store.save("[]"))
        XCTAssertThrowsError(try store.save("bad"))
        XCTAssertThrowsError(try store.save("{}" + String(repeating: " ", count: ViewerPlannerStore.limit)))
        XCTAssertEqual(store.read(), text)
        XCTAssertThrowsError(try store.loadBook())
        XCTAssertEqual(store.read(),text)
    }

    func testPlannerSuppliesOnlyLiveMeasurementsForSelectedProject() throws {
        let scans = CaptureStore(root: root.appendingPathComponent("scans"))
        var project = try scans.create(name: "Private", rooms: ["거실"], minutes: 5)
        let other = try scans.create(name: "Other", rooms: ["거실"], minutes: 5)
        let example = """
        {"coreModel":"private","identifier":"private","photos":["private"],
         "objects":[{"identifier":"private","category":{"table":{}},
           "confidence":{"high":{}},"attributes":{"TableType":"desk","extra":"private"},
           "dimensions":[1.2,0.75,0.6],"transform":[1,0,0,0,0,1,0,0,0,0,1,0,2,0,5,1]}],
         "floors":[{"transform":[1,0,0,0,0,1,0,0,0,0,1,0,2,-0.375,5,1],"identifier":"private"}]}
        """
        try scans.addRoomPlan(Data(example.utf8), segment: UUID(), to: &project)
        let store = ViewerPlannerStore(root: root.appendingPathComponent("planner"), scans: scans)
        let values = store.captures(for: project.id)
        XCTAssertEqual(values.count, 1)
        let objects = try XCTUnwrap(values.first?["objects"] as? [[String: Any]])
        XCTAssertEqual(objects.first?["category"] as? String, "table")
        XCTAssertEqual(objects.first?["confidence"] as? String, "high")
        let data = try JSONSerialization.data(withJSONObject: values)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("private"))
        XCTAssertTrue(store.captures(for: other.id).isEmpty)
        try store.save(#"{"placed":[]}"#)
        try scans.deleteCaptures(confirming: scans.captureDeletionPreview())
        XCTAssertTrue(store.captures(for: project.id).isEmpty)
        XCTAssertEqual(store.read(), #"{"placed":[]}"#)
    }
}
