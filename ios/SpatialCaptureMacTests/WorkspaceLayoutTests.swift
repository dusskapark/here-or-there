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

    @MainActor func testLegacyToolbarNamePreservesStoredNameAndAvoidsCollisions() throws {
        let s = try workspace()
        let name = "Copy of current layout 1"
        s.space?.design.name = name
        let short = AIText.pick("현재 배치 사본 1","Layout copy 1")
        XCTAssertEqual(s.toolbarLayoutTitle,short)
        XCTAssertEqual(s.layoutTitle,name)
        s.space?.designs.append(Design(name:short))
        XCTAssertEqual(s.toolbarLayoutTitle,name)
        s.space?.design.name = "Copy of current layout 01"
        XCTAssertEqual(s.toolbarLayoutTitle,"Copy of current layout 01")
    }

    @MainActor func testRoomLibraryAndCaptureShareExactPlacement() throws {
        let s = try workspace()
        let p = try XCTUnwrap(s.chosen)
        s.libraryQuery = "other"
        s.showLibrary(.mine)
        XCTAssertEqual(s.libraryQuery,"")
        XCTAssertFalse(s.browsingRoom)
        XCTAssertEqual(s.chosen,p)
        s.select(nil)
        s.focusFurniture(sofa)
        XCTAssertFalse(s.browsingRoom)
        XCTAssertTrue(s.showInspector)
        XCTAssertEqual(s.chosen,p)
        XCTAssertNil(s.shelfPreview)
        s.roomFilter = "missing"
        s.showRoom()
        XCTAssertEqual(s.roomFilter,"")
        XCTAssertTrue(s.browsingRoom)
        XCTAssertEqual(s.chosen,p)
        s.inspectPlacement(UUID())
        XCTAssertEqual(s.chosen,p)
        s.space?.candidates.insert(Furnishing(name:"Desk",type:"desk",width:120,depth:45,height:75),at:0)
        s.viewingPhoto[sofa.id] = 3
        s.showReview()
        XCTAssertEqual(s.currentCandidate?.id,sofa.id)
        XCTAssertFalse(s.canTransform)
        s.focusFurniture(sofa,inRoom:true)
        XCTAssertTrue(s.showInspector)
        XCTAssertEqual(s.viewingPhoto[sofa.id],3)
        XCTAssertNil(s.index.covers?[sofa.id])
        XCTAssertEqual(s.chosen,p)
        s.refreshPhotos()
        XCTAssertNil(s.viewingPhoto[sofa.id])
    }

    @MainActor func testCopiesNeedAnExplicitPlacementAndKeepItAcrossTools() throws {
        let s = try workspace()
        let first = try XCTUnwrap(s.chosen)
        s.duplicate()
        let second = try XCTUnwrap(s.chosen)
        XCTAssertNotEqual(first.id,second.id)
        s.showLibrary(.mine)
        s.focusFurniture(sofa)
        XCTAssertEqual(s.chosen,second)
        s.showReview()
        s.focusFurniture(sofa,inRoom:true)
        XCTAssertEqual(s.chosen,second)
        s.select(nil)
        s.showLibrary(.mine)
        s.focusFurniture(sofa)
        XCTAssertNil(s.chosen)
        XCTAssertFalse(s.canTransform)
        XCTAssertEqual(s.shelfPreview?.id,sofa.id)
        XCTAssertEqual(s.placements(of:sofa.id),[first,second])
        s.inspectPlacement(second.id)
        s.edit {$0.angle += 90}
        XCTAssertEqual(s.items.first,first)
        s.undo()
        XCTAssertEqual(s.chosen,second)
        s.undo(true)
        XCTAssertEqual(s.chosen?.angle,second.angle + 90)
        s.newDesign(copy:true)
        XCTAssertEqual(s.selected,second.id)
        s.newDesign(copy:false)
        XCTAssertNil(s.selected)
        XCTAssertNil(s.shelfPreview)
    }

    @MainActor func testUnplacedReclassificationAndChangingSpacesReconcileNavigation() throws {
        let s = try workspace()
        s.delete()
        s.showLibrary(.mine)
        s.focusFurniture(sofa)
        XCTAssertNil(s.selected)
        s.showRoom()
        XCTAssertTrue(s.unplacedExpanded)
        XCTAssertEqual(s.shelfPreview?.id,sofa.id)
        s.roomFilter = "Sofa"
        s.openPreferences()
        s.navigateBack()
        XCTAssertEqual(s.roomFilter,"Sofa")
        XCTAssertTrue(s.unplacedExpanded)
        s.showLibrary(.mine)
        var fixed = sofa
        fixed.mobility = .builtIn
        s.saveClassification(fixed)
        XCTAssertTrue(s.browsingRoom)
        XCTAssertTrue(s.shelfPreview?.isFixed == true)
        XCTAssertFalse(s.canTransform)
        s.showReview()
        s.focusFurniture(fixed,inRoom:true)
        XCTAssertTrue(s.showInspector)
        XCTAssertEqual(s.shelfPreview?.id,sofa.id)
        s.showLibrary(.mine)
        XCTAssertNil(s.shelfPreview)
        s.libraryQuery = "Sofa"
        try s.addRoom(MeasuredRoom(name:"Other",width:500,depth:420,height:260))
        XCTAssertTrue(s.roomFilter.isEmpty && s.libraryQuery.isEmpty)
        XCTAssertFalse(s.unplacedExpanded)
        XCTAssertTrue(s.browsingRoom)
        XCTAssertNil(s.focusedFurnitureID)
    }

    @MainActor func testRegistrationRevealsNewRowAndCanvasSelectionClearsStaleFilter() throws {
        let s = try workspace()
        let placed = try XCTUnwrap(s.chosen)
        let desk = Furnishing(name:"Desk",type:"desk",width:120,depth:45,height:75)
        s.roomFilter = "Desk"
        s.register(desk,place:false)
        XCTAssertEqual(s.shelfPreview?.id,desk.id)
        XCTAssertFalse(s.browsingRoom)
        XCTAssertNil(s.selected)
        s.select(placed.id)
        XCTAssertTrue(s.browsingRoom)
        XCTAssertTrue(s.roomFilter.isEmpty)
        XCTAssertEqual(s.chosen,placed)
        XCTAssertNil(s.shelfPreview)
    }

    func testOffscreenRevealKeepsZoomAndAngleAndAvoidsRecenteringVisibleItems() {
        for plan in [true,false] {
            var camera = StudioCamera(size:[800,600],plan:plan,zoom:2,gestureZoom:1.5,yaw:0.7)
            let visible = camera.center + camera.right * 0.12
            camera.reveal(visible)
            XCTAssertEqual(camera.offset,.zero)
            let target = camera.center + camera.right * 8
            camera.reveal(target)
            XCTAssertEqual(camera.project(target).x,400,accuracy:0.01)
            XCTAssertEqual(camera.project(target).y,300,accuracy:0.01)
            XCTAssertEqual(camera.yaw,0.7)
            XCTAssertEqual(camera.zoom,2)
            XCTAssertEqual(camera.gestureZoom,1.5)
        }
    }

    @MainActor func testPointPlacementIsTransientAndUsesTheSameDropValidation() throws {
        let s = try workspace()
        let desk = Furnishing(name:"Desk",type:"desk",width:120,depth:45,height:75)
        s.register(desk,place:false)
        let before = s.items
        s.beginPlacement(desk)
        XCTAssertEqual(s.pendingPlacement?.id,desk.id)
        XCTAssertFalse(s.canGrab(before[0].id))
        XCTAssertEqual(s.items,before)
        s.openPreferences()
        s.navigateBack()
        XCTAssertNil(s.pendingPlacement)
        s.beginPlacement(desk)
        s.inspectPlacement(before[0].id)
        XCTAssertNil(s.pendingPlacement)
        XCTAssertEqual(s.items,before)
        s.beginPlacement(desk)
        s.drop(desk.id.uuidString,point:[1.25,-0.75])
        XCTAssertNil(s.pendingPlacement)
        XCTAssertEqual(s.chosen?.x,1.25)
        XCTAssertEqual(s.chosen?.z,-0.75)
        XCTAssertEqual(s.chosen?.item.id,desk.id)
        XCTAssertTrue(s.browsingRoom)
        XCTAssertTrue(s.canTransform)
        s.undo()
        XCTAssertEqual(s.items,before)
        var fixed = sofa
        fixed.mobility = .builtIn
        s.saveClassification(fixed)
        s.beginPlacement(fixed)
        XCTAssertNil(s.pendingPlacement)
        XCTAssertEqual(s.items.count,1)
    }

    @MainActor func testNoAutomaticFitOffersManualPlacementWithoutChangingTheLayout() throws {
        let s = try workspace()
        let large = Furnishing(name:"Table",type:"table",width:550,depth:450,height:90)
        s.register(large,place:false)
        let before = s.items
        s.add(large)
        XCTAssertEqual(s.items,before)
        XCTAssertEqual(s.placementMode,.noAutomaticFit)
        XCTAssertEqual(s.pendingPlacement?.id,large.id)
        s.placementMode = nil
        XCTAssertNil(s.pendingPlacement)
        XCTAssertEqual(s.shelfPreview?.id,large.id)
    }

    @MainActor func testCaptureSidebarUsesCurrentRowWhileBackRestoresOriginalContext() throws {
        let s = try workspace()
        let p = try XCTUnwrap(s.chosen)
        let chair = Furnishing(name:"Chair",type:"chair",width:45,depth:40,height:95,source:"scan",owner:.mine)
        s.space?.candidates.append(chair)
        s.showReview(focusing:chair.id)
        s.navigateBack()
        XCTAssertEqual(s.chosen,p)
        s.showReview(focusing:chair.id)
        s.showLibrary(.mine)
        XCTAssertEqual(s.shelfPreview?.id,chair.id)
        XCTAssertFalse(s.browsingRoom)
        s.showReview(focusing:sofa.id)
        s.showRoom()
        XCTAssertEqual(s.chosen,p)
        XCTAssertTrue(s.browsingRoom)
        s.togglePanel(.assistant)
        s.togglePanel(.assistant)
        XCTAssertTrue(s.showInspector)
        XCTAssertEqual(s.chosen,p)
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
