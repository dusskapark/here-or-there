import XCTest
@testable import SpatialCaptureMac

final class CaptureLinkTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let dryer = Furnishing(name:"Washer or dryer 1",type:"appliance",width:128,depth:76,height:81,
                                    source:"scan",group:"Capture 3",owner:.landlord)
    private let fridge = Furnishing(name:"Fridge 1",type:"appliance",width:62,depth:68,height:84,
                                     source:"scan",group:"Capture 1",owner:.mine)
    private var model:SurfaceMesh {
        var shape = SceneGeometry.furniture(fridge)
        shape.name = "balcony_dryer_furniture"
        return shape
    }
    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath:root.path) {try FileManager.default.removeItem(at:root)}
    }

    @MainActor private func workspace() throws -> Studio {
        let s = Studio(disk:StudioDisk(root:root))
        let space = Space(name:"Laundry",candidates:[fridge,dryer])
        s.index.spaces = [space]
        s.activate(space,models:[model,model])
        s.inspectPlacement(try XCTUnwrap(s.visibleItems.first?.id))
        return s
    }

    @MainActor func testPreviewRanksNamesButRequiresAnExplicitInSpaceChoice() throws {
        let s = try workspace()
        let before = s.index
        let original = s.chosen
        s.compareCaptures()
        let link = try XCTUnwrap(s.captureLink)
        XCTAssertEqual(link.preview?.id,dryer.id)
        XCTAssertEqual(link.groups.count,2)
        link.group = fridge.displayGroup
        XCTAssertEqual(link.results.map(\.id),[fridge.id])
        link.query = "zzzz"
        XCTAssertNil(link.preview)
        s.confirmCapture(link)
        XCTAssertEqual(s.index,before)
        link.query = "62 84"
        XCTAssertEqual(link.preview?.id,fridge.id)
        link.query = ""
        link.group = nil
        XCTAssertEqual(link.preview?.id,fridge.id)
        s.captureLink = nil
        s.confirmCapture(link)
        XCTAssertEqual(s.chosen,original)
        XCTAssertEqual(try s.disk.load(),before)
        var foreign = dryer
        foreign.id = UUID()
        s.linkOriginal(0,to:foreign)
        XCTAssertEqual(s.index,before)
    }

    @MainActor func testChangingTargetOrPanelInvalidatesPendingLink() throws {
        let s = try workspace()
        let before = s.index
        s.compareCaptures()
        let first = try XCTUnwrap(s.captureLink)
        s.inspectPlacement(try XCTUnwrap(s.visibleItems.last?.id))
        XCTAssertNil(s.captureLink)
        s.confirmCapture(first)
        s.compareCaptures()
        let second = try XCTUnwrap(s.captureLink)
        s.openPreferences()
        s.navigateBack()
        s.confirmCapture(second)
        XCTAssertEqual(s.index,before)
        XCTAssertNil(s.captureLink)
    }

    @MainActor func testRelinkAndRemoveAfterRestartPreserveGeometryAndOtherLinks() throws {
        let s = try workspace()
        let initial = try XCTUnwrap(s.chosen)
        XCTAssertTrue(s.activateOriginal(initial.id))
        s.edit {$0.angle += 90}
        s.compareCaptures()
        let link = try XCTUnwrap(s.captureLink)
        XCTAssertFalse(s.canTransform)
        s.confirmCapture(link)
        XCTAssertNil(s.captureLink)
        XCTAssertTrue(s.showInspector)
        XCTAssertEqual(s.chosen?.id,initial.id)
        XCTAssertEqual(s.chosen?.item.id,dryer.id)
        XCTAssertEqual(s.chosen?.item.width,initial.item.width)
        XCTAssertEqual(s.chosen?.x,initial.x)
        XCTAssertEqual(s.chosen?.angle,90)
        s.undo()
        XCTAssertEqual(s.chosen?.item.id,dryer.id)
        s.linkOriginal(1,to:dryer)
        s.compareCaptures()
        let change = try XCTUnwrap(s.captureLink)
        XCTAssertEqual(change.current,dryer.id)
        change.selected = fridge.id
        s.confirmCapture(change)
        XCTAssertEqual(s.chosen?.item.id,fridge.id)
        XCTAssertEqual(s.items.last?.item.id,dryer.id)
        let reopened = Studio(disk:s.disk)
        reopened.index = try s.disk.load()
        reopened.activate(try XCTUnwrap(reopened.space),models:[model,model])
        reopened.inspectPlacement(initial.id)
        reopened.compareCaptures()
        let saved = try XCTUnwrap(reopened.captureLink)
        XCTAssertEqual(saved.preview?.id,fridge.id)
        reopened.confirmCapture(saved,unlink:true)
        XCTAssertEqual(reopened.chosen?.item,initial.item)
        XCTAssertEqual(reopened.originals[0]?.placement.item,initial.item)
        XCTAssertEqual(reopened.originals[1]?.placement.item.id,dryer.id)
        XCTAssertEqual(reopened.review,[fridge,dryer])
        XCTAssertNil(reopened.space?.beforeCaptureLink?[0])
        XCTAssertEqual(try s.disk.load(),reopened.index)
    }

    @MainActor func testLinkDoesNotUnlockABuiltInOrReclassifyTheCapture() throws {
        let s = try workspace()
        var fixed = try XCTUnwrap(s.chosen?.item)
        fixed.mobility = .builtIn
        s.saveClassification(fixed,meshIndex:0)
        s.compareCaptures()
        s.confirmCapture(try XCTUnwrap(s.captureLink))
        XCTAssertEqual(s.chosen?.item.mobility,.builtIn)
        XCTAssertEqual(s.review,[fridge,dryer])
        XCTAssertFalse(s.canTransform)
        XCTAssertTrue(s.activateOriginal(s.selected))
        XCTAssertFalse(s.canTransform)
    }

    @MainActor func testFailedSaveKeepsComparisonAndLeavesTheModelUntouched() throws {
        let s = try workspace()
        let initial = s.chosen
        let before = s.index
        s.compareCaptures()
        let link = try XCTUnwrap(s.captureLink)
        try FileManager.default.moveItem(at:root, to:root.appendingPathExtension("temp"))
        defer {try? FileManager.default.removeItem(at:root.appendingPathExtension("temp"))}
        try Data().write(to:root)
        s.confirmCapture(link)
        XCTAssertNotNil(s.error)
        XCTAssertEqual(s.chosen,initial)
        XCTAssertEqual(s.index,before)
        XCTAssertTrue(s.captureLink === link)
    }
}
