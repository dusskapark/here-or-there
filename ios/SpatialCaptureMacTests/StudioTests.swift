import XCTest
import MetalKit
@testable import SpatialCaptureMac

final class StudioTests: XCTestCase {
    @MainActor
    func testFurnitureAcrossHomesUndoIndependentDesignsAndReopen() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {try? FileManager.default.removeItem(at:root)}
        let disk = StudioDisk(root:root)
        let s = Studio(disk:disk)
        try s.addRoom(MeasuredRoom(name:"내 집",width:400,depth:350,height:260))
        let first = try XCTUnwrap(s.space)
        let sofa = Furnishing(name:"내 소파",type:"sofa",width:180,depth:80,height:85)
        s.register(sofa,place:true)
        try s.addRoom(MeasuredRoom(name:"이사 갈 집",width:520,depth:410,height:265))
        s.drop(sofa.id.uuidString,point:[0,-1.2])
        let p = try XCTUnwrap(s.chosen)
        XCTAssertEqual(p.item.id,sofa.id)
        s.move(p.id,point:[1,-0.5],final:false)
        s.move(p.id,point:[2.5,0],final:true)
        XCTAssertNotNil(s.warnings[p.id])
        s.undo()
        XCTAssertEqual(s.items.first,p)
        s.newDesign(copy:true)
        s.select(p.id)
        s.edit {$0.angle -= 90;$0.item.width = 140}
        XCTAssertEqual(s.items.first?.angle,270)
        XCTAssertEqual(s.space?.designs.first?.items.first,p)
        XCTAssertEqual(s.index.inventory.first?.width,180)
        XCTAssertEqual(Output.project.rawValue, "json")
        let portable = root.appendingPathComponent("new.json")
        await s.save(.project,to:portable)
        let reopened = Studio(disk:disk)
        await reopened.restore()
        XCTAssertEqual(reopened.items.first?.item.width,140)
        await reopened.open(portable)
        XCTAssertNil(reopened.error)
        XCTAssertEqual(reopened.space?.designs.count,2)
        XCTAssertEqual(reopened.items.first?.angle,270)
        let imported = try XCTUnwrap(reopened.space)
        XCTAssertNotEqual(imported.id, s.space?.id)
        let legacy = root.appendingPathComponent("new.spatialhome")
        try FileManager.default.copyItem(at: portable, to: legacy)
        await reopened.open(legacy)
        XCTAssertNil(reopened.error)
        XCTAssertNotEqual(reopened.space?.id, imported.id)
        XCTAssertEqual(reopened.space?.designs, imported.designs)
        await reopened.switchTo(reopened.index.spaces.first(where:{$0.id == first.id})!)
        XCTAssertEqual(reopened.items.first?.item,sofa)
        XCTAssertEqual(reopened.items.first?.angle,0)
        XCTAssertNil(reopened.error)
    }

    func testOfflineProductToFurniture() throws {
        let item = try ProductDraft.read(link:"https://shop.example/atelier-chair?tracking=yes",
                                         details:"폭 620 mm 깊이 60 cm 높이 1.4 m").item
        XCTAssertEqual(item.url,"https://shop.example/atelier-chair")
        XCTAssertEqual([item.width,item.depth,item.height],[62,60,140])
        XCTAssertEqual(item.type,"chair")
        XCTAssertTrue(item.valid)
        XCTAssertFalse(try ProductDraft.read(link:item.url,details:"").item.valid)
        XCTAssertFalse(ProductDraft.catalog.isEmpty)
        XCTAssertTrue(ProductDraft.catalog.allSatisfy { $0.valid && $0.article.isEmpty && $0.url.isEmpty })
        XCTAssertEqual(try JSONDecoder().decode(Furnishing.self,from:JSONEncoder().encode(item)),item)
    }

}

final class AIFurnitureTests: XCTestCase {
    private var bench: Fields {
        ["name":"라이트 오크 벤치","kind":"other","width_cm":120,"depth_cm":36,"height_cm":44,
         "color":"#D9BE93","evidence":"user","place":true,
         "boxes":[[0,0,0,0.02,0.94,1],[0.98,0,0,1,0.94,1],[0,0.94,0,1,1,1],[0.02,0.25,0,0.98,0.30,1]]]
    }

    func testRejectsInvalidShapeOrProvenance() throws {
        for (key,value) in [("width_cm",false as Any),("depth_cm",0),("name",""),("kind","unknown"),
                            ("color","red"),("place",1),("evidence","listed"),("source_url","file:///a"),
                            ("boxes",[[0,0,0,0,1,1]]),("boxes", [[0,0,0,1,2,1]]),("boxes",[[0,0,0,0.5,1,1]]),
                            ("boxes",Array(repeating:[0,0,0,1,1,1],count:33))] {
            var fields = bench
            fields[key] = value
            XCTAssertThrowsError(try FurnitureRequest.parse(fields),key)
        }
    }

    @MainActor func testBenchMeshPlacementUndoAndReopen() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {try? FileManager.default.removeItem(at:root)}
        let disk = StudioDisk(root:root)
        let s = Studio(disk:disk)
        s.restored = true
        try s.addRoom(MeasuredRoom(name:"거실",width:400,depth:350,height:250))
        let data = try JSONEncoder().encode(FurnitureRequest.parse(bench))
        s.add(Furnishing(name:"의자",type:"chair",width:45,depth:45,height:86))
        let previous = s.items
        XCTAssertEqual(s.receiveFurniture(data),"placed")
        XCTAssertEqual(s.items.count,2)
        let placed = try XCTUnwrap(s.chosen)
        XCTAssertNil(s.warnings[placed.id])
        let v = s.mesh(for:placed).vertices
        XCTAssertEqual(placed.item.boxes?.count,4)
        let a = v.reduce(SIMD3<Float>(repeating:.infinity)) {simd_min($0,$1.position)}
        let b = v.reduce(SIMD3<Float>(repeating:-.infinity)) {simd_max($0,$1.position)}
        XCTAssertLessThan(simd_distance(b-a,[1.2,0.44,0.36]),0.0001)
        let saved = try disk.load()
        XCTAssertEqual(saved.spaces.first?.design.items.last?.item,placed.item)
        XCTAssertEqual(saved.inventory.first,placed.item)
        s.undo()
        XCTAssertEqual(s.items,previous)
        XCTAssertEqual(s.shelfItems.first,placed.item)
        s.undo(true)
        XCTAssertEqual(s.items.last,placed)
        s.layer = .empty
        XCTAssertEqual(s.receiveFurniture(data),"placed")
        XCTAssertEqual(s.space?.designs.count,2)
        XCTAssertEqual(s.items.count,1)
        XCTAssertEqual(s.space?.designs.first?.items.last,placed)
    }

    @MainActor func testOriginalAndBusyEditorAndShelfOnly() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {try? FileManager.default.removeItem(at:root)}
        let disk = StudioDisk(root:root)
        let s = Studio(disk:disk)
        s.restored = true
        var f = bench
        f["retailer"] = "Sample Store"
        f["source_url"] = "https://store.example/p/bench?campaign=private"
        f["evidence"] = "estimated"
        let data = try JSONEncoder().encode(FurnitureRequest.parse(f))
        s.busy = true
        XCTAssertEqual(s.receiveFurniture(data),"busy")
        XCTAssertTrue(s.index.inventory.isEmpty)
        s.busy = false
        XCTAssertEqual(s.receiveFurniture(data),"no-space")
        XCTAssertEqual(s.index.inventory.first?.aiSource,L10n.language == "ko" ? "Sample Store · 치수 추정" : "Sample Store · Estimated size")
        XCTAssertEqual(s.index.inventory.first?.url,"https://store.example/p/bench")
        let room = Space(name:"거실")
        s.index.spaces = [room]
        s.activate(room,models:[SceneGeometry.furniture(Furnishing(name:"의자",type:"chair",width:45,depth:45,height:86))])
        XCTAssertEqual(s.layer,.original)
        f["place"] = false
        XCTAssertEqual(s.receiveFurniture(try JSONEncoder().encode(FurnitureRequest.parse(f))),"saved")
        XCTAssertEqual(s.layer,.original)
        XCTAssertEqual(s.receiveFurniture(data),"placed")
        XCTAssertEqual(s.space?.designs.count,2)
        XCTAssertEqual(s.items.count,2)
        XCTAssertEqual(s.items.first?.modelIndex,0)
        XCTAssertTrue(s.space?.designs.first?.items.isEmpty == true)
    }

    @MainActor func testCreateFromMCPAndReopenModel() async throws {
        guard let root = ProcessInfo.processInfo.environment["HERE_OR_THERE_TEST_ROOT"],
              root.hasPrefix("/"), MCPAccess.supportDirectory.path == root else {
            throw XCTSkip("Set HERE_OR_THERE_TEST_ROOT to a private test folder for the stdio test.")
        }
        let disk = StudioDisk(root:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer {try? FileManager.default.removeItem(at:disk.root)}
        let studio = Studio(disk:disk)
        try studio.addRoom(MeasuredRoom(name:"거실",width:420,depth:360,height:245))
        studio.restored = true
        let helper = Process(), input = Pipe(), output = Pipe()
        helper.executableURL = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/HereOrThereMCP")
        helper.arguments = ["--stdio"]
        helper.standardInput = input
        helper.standardOutput = output
        try helper.run()
        defer {if helper.isRunning { helper.terminate() }}
        let calls: [Fields] = [
            ["jsonrpc":"2.0","id":1,"method":"initialize","params":["clientInfo":["name":"furniture-test"]]],
            ["jsonrpc":"2.0","id":2,"method":"tools/call","params":["name":"create_furniture","arguments":bench] as Fields]
        ]
        for call in calls {
            try input.fileHandleForWriting.write(contentsOf:JSONSerialization.data(withJSONObject:call)+Data([10]))
        }
        try input.fileHandleForWriting.close()
        for _ in 0..<150 where helper.isRunning {
            MCPAccess.receiveFurniture {studio.receiveFurniture($0)}
            try await Task.sleep(for:.milliseconds(50))
        }
        XCTAssertFalse(helper.isRunning)
        guard !helper.isRunning else { return }
        let data = try XCTUnwrap(output.fileHandleForReading.readToEnd()?.split(separator:10).last)
        let reply = try XCTUnwrap(JSONSerialization.jsonObject(with:data) as? Fields)
        let result = try XCTUnwrap(reply["result"] as? Fields)
        let receipt = try XCTUnwrap(result["structuredContent"] as? Fields)
        XCTAssertEqual(receipt["placed"] as? Bool,true)
        XCTAssertEqual(receipt["saved"] as? Bool,true)
        let reopened = Studio(disk:disk)
        await reopened.restore()
        XCTAssertEqual(reopened.items.count,1)
        XCTAssertEqual(reopened.items.first?.item,reopened.index.inventory.first)
        XCTAssertEqual(reopened.items.first?.item.boxes?.count,4)
    }
}
