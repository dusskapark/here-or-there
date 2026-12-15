import XCTest
@testable import SpatialCaptureMac

final class WorkspaceTests: XCTestCase {
    @MainActor
    func testShelfUsesOwnershipAndRegisteredMeasurementsWhenMoving() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {try? FileManager.default.removeItem(at:root)}
        let studio = Studio(disk:StudioDisk(root:root))
        let table = Furnishing(name:"탁자",type:"table",width:70,depth:60,height:45,source:"scan",owner:.mine)
        let chair = Furnishing(name:"의자",type:"chair",width:55,depth:50,height:90,source:"scan",owner:.landlord)
        let other = Furnishing(name:"미분류",type:"bed",width:150,depth:200,height:60,source:"scan")
        try studio.addRoom(MeasuredRoom(name:"우리집",width:410,depth:390,height:260,items:[table,chair,other]))
        XCTAssertEqual(studio.shelfItems,[table])
        var measured = table
        measured.width = 74
        studio.register(measured,place:false)
        studio.register(chair,place:false)
        try studio.addRoom(MeasuredRoom(name:"새집",width:600,depth:540,height:270))
        XCTAssertEqual(studio.shelfItems,[measured])
        studio.drop(chair.id.uuidString,point:[0,0])
        XCTAssertTrue(studio.items.isEmpty)
        studio.drop(table.id.uuidString,point:[1,2])
        XCTAssertEqual(studio.chosen?.item,FurniturePreviews.displayItem(measured))
        XCTAssertEqual(studio.chosen?.z,2)
        XCTAssertEqual(studio.index.spaces.first?.candidates.first,table)
        studio.changeDesign(0)
        studio.undo()
        XCTAssertTrue(studio.items.isEmpty)
        studio.undo(true)
        XCTAssertEqual(studio.chosen,nil)
        XCTAssertEqual(studio.items.first?.item.width,74)
        XCTAssertNil(studio.error)
    }

    @MainActor
    func testOriginalAndEmptyDropsCreateIndependentDesigns() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {try? FileManager.default.removeItem(at:root)}
        let disk = StudioDisk(root:root)
        let studio = Studio(disk:disk)
        let space = Space(name:"실측")
        let model = SceneGeometry.furniture(Furnishing(name:"소파",type:"sofa",width:200,depth:90,height:85))
        let catalog = try XCTUnwrap(ProductDraft.catalog.first)
        studio.index.spaces = [space]
        studio.activate(space,models:[model])
        XCTAssertEqual(studio.layer,.original)
        studio.drop(catalog.id.uuidString,point:[0,1])
        XCTAssertEqual(studio.items.count,2)
        XCTAssertEqual(studio.items.first?.modelIndex,0)
        XCTAssertEqual(studio.space?.designs.count,2)
        let originalCopy = studio.items
        XCTAssertTrue(studio.createDesign(from:.active,name:" 거실 "))
        XCTAssertEqual(studio.layoutTitle,"거실")
        XCTAssertFalse(studio.createDesign(from:.empty,name:"거실"))
        studio.layer = .empty
        studio.add(catalog)
        XCTAssertEqual(studio.items.count,1)
        studio.removeCurrentDesign()
        XCTAssertEqual(studio.items,originalCopy)
        XCTAssertTrue(studio.undoStack.isEmpty)
        XCTAssertTrue(studio.createDesign(from:.empty,name:"빈 배치안"))
        let reopened = Studio(disk:disk)
        reopened.index = try disk.load()
        reopened.activate(try XCTUnwrap(reopened.space),models:[model])
        XCTAssertEqual(reopened.layoutTitle,"빈 배치안")
        XCTAssertEqual(reopened.layer,.edit)
        XCTAssertTrue(reopened.items.isEmpty)
        XCTAssertEqual(reopened.space?.designs[1].items,originalCopy)
        XCTAssertNil(studio.error)
    }
}
