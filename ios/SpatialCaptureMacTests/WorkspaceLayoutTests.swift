import XCTest
@testable import SpatialCaptureMac

final class WorkspaceLayoutTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let sofa = Furnishing(name:"Sofa",type:"sofa",width:160,depth:80,height:95,source:"scan",owner:.mine)

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath:root.path) {try FileManager.default.removeItem(at:root)}
    }

    @MainActor private func workspace() throws -> Studio {
        let s = Studio(disk:StudioDisk(root:root))
        try s.addRoom(MeasuredRoom(name:"Studio",width:500,depth:420,height:260,items:[sofa]))
        s.add(sofa,point:[0,0])
        return s
    }

    @MainActor func testToolsPreserveCanvasAndNeverEditHiddenSelection() throws {
        let s = try workspace()
        let p = try XCTUnwrap(s.chosen)
        s.zoom = 1.5
        s.openPreferences(.setup(.codex))
        XCTAssertEqual(s.settingsPath.count,2)
        s.navigateBack()
        XCTAssertEqual(s.settingsPath,[.plugins])
        s.showReview(focusing:sofa.id)
        XCTAssertTrue(s.settingsPath.isEmpty)
        XCTAssertEqual(s.currentCandidate?.id,sofa.id)
        XCTAssertNil(s.sheet)
        s.togglePanel(.assistant)
        XCTAssertEqual(s.shelf,.mine)
        XCTAssertFalse(s.canTransform)
        s.delete()
        s.edit {$0.angle += 90}
        s.duplicate()
        s.undo()
        s.move(p.id,point:[1,1],final:true)
        s.returnToCanvas()
        XCTAssertEqual(s.zoom,1.5)
        XCTAssertEqual(s.chosen,p)
        XCTAssertEqual(s.items,[p])
        XCTAssertTrue(s.showInspector)
        s.inspectLibrary(sofa)
        XCTAssertNil(s.chosen)
        XCTAssertEqual(s.shelfPreview?.id,sofa.id)
        s.inspectPlacement(p.id)
        XCTAssertNil(s.shelfPreview)
        XCTAssertEqual(s.chosen,p)
    }

    @MainActor func testBuiltInRemainsLockedThroughHistoryAndNewDesigns() async throws {
        let s = try workspace()
        let placement = try XCTUnwrap(s.selected)
        s.select(nil)
        s.add(Furnishing(name:"Chair",type:"chair",width:45,depth:40,height:90),point:[1,1])
        s.inspectPlacement(placement)
        var builtIn = sofa
        builtIn.mobility = .builtIn
        s.saveClassification(builtIn)
        let fixed = try XCTUnwrap(s.chosen)
        let layout = s.items
        XCTAssertFalse(s.canGrab(placement))
        XCTAssertFalse(s.canTransform)
        XCTAssertTrue(s.shelfItems.isEmpty)
        s.move(placement,point:[1,1],final:true)
        s.edit {$0.angle = 90}
        s.duplicate()
        s.delete()
        s.drop(sofa.id.uuidString,point:[0,1])
        XCTAssertEqual(s.items,layout)
        s.undo()
        XCTAssertEqual(s.items,[fixed])
        s.undo(true)
        XCTAssertEqual(s.items,layout)
        XCTAssertTrue(s.createDesign(from:.empty,name:"New"))
        XCTAssertEqual(s.items,[fixed])
        let reopened = Studio(disk:s.disk)
        await reopened.restore()
        XCTAssertNil(reopened.error)
        XCTAssertEqual(reopened.items,[fixed])
        XCTAssertEqual(reopened.review.first?.owner,.mine)
        XCTAssertEqual(reopened.review.first?.mobility,.builtIn)
        builtIn.mobility = .movable
        builtIn.owner = .landlord
        reopened.saveClassification(builtIn)
        XCTAssertTrue(reopened.canGrab(placement))
        XCTAssertTrue(reopened.shelfItems.isEmpty)
        XCTAssertTrue(reopened.space?.designs.allSatisfy{$0.items.first?.item.owner == .landlord} == true)
    }

    @MainActor func testOriginalOnlyLinksWhenChosenAndRemapsOnImport() throws {
        let s = Studio(disk:StudioDisk(root:root))
        let mesh = SceneGeometry.furniture(sofa)
        let space = Space(name:"Model",candidates:[sofa])
        s.index.spaces = [space]
        s.activate(space,models:[mesh])
        let original = try XCTUnwrap(s.visibleItems.first)
        s.inspectPlacement(original.id)
        XCTAssertFalse(s.canTransform)
        XCTAssertNotEqual(s.chosen?.item.id,sofa.id)
        s.linkOriginal(0,to:sofa)
        XCTAssertEqual(s.chosen?.item.id,sofa.id)
        let reopened = Studio(disk:s.disk)
        reopened.index = try s.disk.load()
        reopened.activate(try XCTUnwrap(reopened.space),models:[mesh])
        XCTAssertEqual(reopened.visibleItems.first?.item.id,sofa.id)
        XCTAssertTrue(reopened.activateOriginal(reopened.visibleItems.first?.id))
        XCTAssertTrue(reopened.canTransform)
        let copy = HomeFile(space:try XCTUnwrap(reopened.space)).independentCopy(in:reopened.index)
        let newID = try XCTUnwrap(copy.space.candidates.first?.id)
        XCTAssertNotEqual(newID,sofa.id)
        XCTAssertEqual(copy.space.modelFurniture?[0]?.id,newID)
        XCTAssertEqual(copy.space.design.items.first?.item.id,newID)
    }

    @MainActor func testUnplacedDropUsesRegisteredSizeAndTracksUndo() throws {
        let s = Studio(disk:StudioDisk(root:root))
        var table = Furnishing(name:"Table",type:"table",width:85,depth:50,height:70,source:"scan",owner:.landlord)
        table.mobility = .movable
        var locked = table
        locked.id = UUID()
        locked.mobility = .builtIn
        try s.addRoom(MeasuredRoom(name:"Room",width:500,depth:420,height:260,items:[table,locked,sofa]))
        table.width = 89
        s.register(table,place:false)
        XCTAssertEqual(s.unplaced,[table,locked,sofa])
        s.drop(locked.id.uuidString,point:[1,-1])
        XCTAssertTrue(s.items.isEmpty)
        s.inspectLibrary(table)
        s.drop(table.id.uuidString,point:[1,-1])
        let placed = try XCTUnwrap(s.chosen)
        XCTAssertEqual(placed.x,1)
        XCTAssertEqual(placed.z,-1)
        XCTAssertEqual(placed.item.width,89)
        XCTAssertEqual(FurniturePreviews.key(FurniturePreviews.displayItem(table)),
                       FurniturePreviews.key(FurniturePreviews.displayItem(placed.item)))
        XCTAssertEqual(placed.item.id,table.id)
        XCTAssertTrue(s.showInspector)
        XCTAssertNil(s.shelfPreview)
        XCTAssertEqual(s.unplaced,[locked,sofa])
        s.undo()
        XCTAssertEqual(s.unplaced,[table,locked,sofa])
        s.undo(true)
        XCTAssertEqual(s.items,[placed])
        XCTAssertEqual(s.unplaced,[locked,sofa])
    }

    @MainActor func testMyFurnitureResolvesOnlyItsOwnPhotoSource() throws {
        let s = try workspace()
        let source = try XCTUnwrap(s.space)
        XCTAssertNil(s.libraryPhotoSource(sofa.id))
        var other = sofa
        other.id = UUID()
        try s.addRoom(MeasuredRoom(name:"New",width:500,depth:420,height:260,items:[other]))
        s.inspectLibrary(sofa)
        XCTAssertEqual(s.libraryPhotoSource(sofa.id)?.id,source.id)
        XCTAssertNil(s.libraryPhotoSource(other.id))
        XCTAssertEqual(s.review,[other])
        s.index.spaces[0].candidates[0].owner = .landlord
        XCTAssertNil(s.libraryPhotoSource(sofa.id))
    }

    @MainActor func testRemoveSpaceKeepsInventoryAndOtherSpace() async throws {
        let s = try workspace()
        s.register(sofa,place:false)
        let first = try XCTUnwrap(s.space?.id)
        try s.addRoom(MeasuredRoom(name:"Other",width:500,depth:420,height:260))
        let second = try XCTUnwrap(s.space?.id)
        s.busy = true
        await s.removeSpace(second)
        XCTAssertEqual(s.index.spaces.count,2)
        s.busy = false
        await s.removeSpace(second)
        XCTAssertEqual(s.space?.id,first)
        await s.removeSpace(first)
        XCTAssertNil(s.space)
        XCTAssertNil(s.selected)
        let index = try s.disk.load()
        XCTAssertTrue(index.spaces.isEmpty)
        XCTAssertEqual(index.inventory,[sofa])
    }
}
