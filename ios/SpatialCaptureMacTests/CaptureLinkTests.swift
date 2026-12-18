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

    @MainActor func testPrimaryDoesNotFollowPreviewAndMatchesCommittedMetadata() throws {
        let s = try workspace()
        s.compareCaptures()
        let link = try XCTUnwrap(s.captureLink)
        link.toggle(fridge.id)
        link.toggle(dryer.id)
        XCTAssertEqual(link.preview?.id,dryer.id)
        XCTAssertEqual(link.primary?.id,fridge.id)
        XCTAssertEqual(s.linkResult(link)?.owner,.mine)
        link.makePrimary(UUID())
        XCTAssertEqual(link.picked,[fridge.id,dryer.id])
        link.makePrimary(dryer.id)
        link.reveal(fridge.id)
        XCTAssertEqual(link.picked,[dryer.id,fridge.id])
        let result = try XCTUnwrap(s.linkResult(link))
        XCTAssertEqual(result.owner,.landlord)
        s.confirmCapture(link)
        XCTAssertEqual(FurnitureClassification(try XCTUnwrap(s.chosen?.item)),result)
        XCTAssertEqual(try s.disk.load().spaces.first?.captureIDs(for:link.key),link.picked)
    }

    func testLinkUsesManualClassificationAndRespectsBuiltInModel() {
        var fixed = fridge
        fixed.mobility = .builtIn
        var movable = dryer
        movable.mobility = .movable
        let baseline = ModelIdentity(fixed)
        let proposed = ModelIdentity.linking(movable,to:fixed,baseline:baseline)
        XCTAssertEqual(proposed.mobility,.builtIn)
        XCTAssertEqual(proposed.owner,.landlord)
        let existing = ModelIdentity.linking(dryer,to:movable,baseline:baseline)
        XCTAssertEqual(existing,ModelIdentity(movable))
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
        first.toggle(dryer.id)
        s.inspectPlacement(try XCTUnwrap(s.visibleItems.last?.id))
        XCTAssertNil(s.captureLink)
        s.confirmCapture(first)
        s.compareCaptures()
        let second = try XCTUnwrap(s.captureLink)
        second.toggle(fridge.id)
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
        link.toggle(dryer.id)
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
        change.toggle(dryer.id)
        change.toggle(fridge.id)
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
        s.captureLink?.toggle(dryer.id)
        s.confirmCapture(try XCTUnwrap(s.captureLink))
        XCTAssertEqual(s.chosen?.item.mobility,.builtIn)
        XCTAssertEqual(s.review,[fridge,dryer])
        XCTAssertFalse(s.canTransform)
        XCTAssertTrue(s.activateOriginal(s.selected))
        XCTAssertFalse(s.canTransform)
    }

    @MainActor func testMergeKeepsOneObjectAndBothScansAfterReopenThenSplits() throws {
        let s = try workspace()
        let original = try XCTUnwrap(s.chosen)
        var second = fridge
        second.id = UUID()
        second.group = "Capture 2"
        second.width += 2
        s.space?.candidates.append(second)
        s.index.inventory = [second]
        s.index.covers = [fridge.id:2,second.id:5]
        s.linkOriginal(0,to:fridge)
        let before = s.index
        let geometry = s.visibleItems
        s.compareCaptures()
        let link = try XCTUnwrap(s.captureLink)
        link.group = second.displayGroup
        XCTAssertEqual(link.preview?.id,second.id)
        XCTAssertFalse(link.changed)
        link.toggle(second.id)
        link.query = "missing"
        XCTAssertEqual(link.picked,[fridge.id,second.id])
        XCTAssertEqual(s.index,before)
        link.reveal(fridge.id)
        XCTAssertEqual(link.preview?.id,fridge.id)
        s.confirmCapture(link)
        XCTAssertEqual(s.visibleItems,geometry)
        XCTAssertEqual(s.chosen?.id,original.id)
        XCTAssertEqual(s.placements(of:second.id),[try XCTUnwrap(s.chosen)])
        XCTAssertEqual(s.review,[fridge,dryer,second])
        XCTAssertEqual(s.index.covers,before.covers)
        XCTAssertEqual(s.shelfItems.map(\.id),[fridge.id])
        XCTAssertEqual(s.unplaced.map(\.id),[dryer.id])
        let merged = try XCTUnwrap(s.space)
        XCTAssertEqual(merged.observations(of:fridge.id),[fridge,second])
        let record = try XCTUnwrap(merged.captureRecords.first(where:{$0.id == fridge.id}))
        XCTAssertEqual(record.displayTitle,original.item.displayTitle)
        XCTAssertEqual(record.dimensions,original.item.dimensions)
        XCTAssertEqual(merged.mergedKey(for:second.id),0)
        XCTAssertEqual(merged.captureRecords.count,2)
        XCTAssertTrue(s.matchesFurniture(fridge,query:original.item.displayTitle))
        let copy = HomeFile(space:merged,covers:s.index.covers).independentCopy(in:s.index)
        try copy.space.validate()
        let remapped = copy.space.captureIDs(for:0)
        XCTAssertEqual(remapped,[copy.space.candidates[0].id,copy.space.candidates[2].id])
        XCTAssertEqual(remapped.compactMap{copy.covers?[$0]},[2,5])
        XCTAssertTrue(Set(remapped).isDisjoint(with:link.picked))

        let reopened = Studio(disk:s.disk)
        reopened.index = try s.disk.load()
        reopened.activate(try XCTUnwrap(reopened.space),models:[model,model])
        // Original GLB placements get fresh instance IDs at load time.
        let restored = try XCTUnwrap(reopened.originals[0]?.placement)
        XCTAssertEqual(restored.item.id,fridge.id)
        reopened.showReview(focusing:second.id)
        reopened.showLibrary(.mine)
        XCTAssertEqual(reopened.chosen,restored)
        reopened.showReview(focusing:second.id)
        reopened.showRoom()
        XCTAssertEqual(reopened.chosen,restored)
        reopened.compareCaptures()
        let split = try XCTUnwrap(reopened.captureLink)
        XCTAssertEqual(split.picked,[fridge.id,second.id])
        split.toggle(second.id)
        reopened.confirmCapture(split)
        XCTAssertEqual(reopened.index,before)
        XCTAssertTrue(reopened.unplaced.contains(where:{$0.id == second.id}))
        XCTAssertTrue(reopened.shelfItems.contains(where:{$0.id == second.id}))
        XCTAssertEqual(try s.disk.load(),before)
    }

    @MainActor func testBatchMergePromoteAndUnlinkAcrossLayouts() throws {
        let s = try workspace()
        let original = try XCTUnwrap(s.chosen)
        XCTAssertTrue(s.activateOriginal(original.id))
        let before = s.visibleItems
        s.compareCaptures()
        let link = try XCTUnwrap(s.captureLink)
        link.toggle(dryer.id)
        link.toggle(fridge.id)
        s.confirmCapture(link)
        XCTAssertEqual(s.space?.captureIDs(for:0),[dryer.id,fridge.id])
        XCTAssertEqual(s.captureRecords.map(\.owner),[.landlord])
        XCTAssertEqual(s.review.map(\.owner),[.mine,.landlord])
        XCTAssertEqual(s.chosen?.item.id,dryer.id)
        XCTAssertEqual(s.visibleItems.count,before.count)
        s.compareCaptures()
        let promote = try XCTUnwrap(s.captureLink)
        promote.toggle(dryer.id)
        s.confirmCapture(promote)
        XCTAssertEqual(s.chosen?.item.id,fridge.id)
        XCTAssertEqual(s.originals[0]?.placement.item.id,fridge.id)
        XCTAssertNil(s.space?.additionalCaptures)
        s.compareCaptures()
        let remove = try XCTUnwrap(s.captureLink)
        remove.toggle(fridge.id)
        s.confirmCapture(remove)
        XCTAssertEqual(s.chosen?.item.id,fridge.id)
        s.confirmCapture(remove,unlink:true)
        XCTAssertEqual(s.visibleItems,before)
        XCTAssertEqual(s.originals[0]?.placement.item,original.item)
        XCTAssertNil(s.space?.beforeCaptureLink)
    }

    @MainActor func testOneGalleryDeduplicatesAndKeepsOriginalCoversWhenSplit() throws {
        let s = try workspace()
        let make: (Int) -> PhotoMatch = {PhotoMatch(file:"photos/\($0).jpg",rect:nil,ordinal:$0)}
        let primary = (1...6).map(make)
        let additional = (7...12).map(make)
        s.index.covers = [fridge.id:2,dryer.id:9]
        s.reviewPhotos = [fridge.id:primary,dryer.id:additional]
        s.compareCaptures()
        let link = try XCTUnwrap(s.captureLink)
        link.toggle(fridge.id)
        link.toggle(dryer.id)
        s.confirmCapture(link)
        let album = s.album(fridge.id)
        XCTAssertEqual(album.matches,primary + additional)
        XCTAssertEqual(s.album(dryer.id).matches,album.matches)
        XCTAssertEqual(s.cover(in:album),make(2))
        s.reviewPhotos[dryer.id] = [make(5)] + additional
        XCTAssertEqual(s.album(fridge.id).matches,album.matches)
        s.reviewPhotos[fridge.id] = []
        XCTAssertEqual(s.album(fridge.id).matches,[make(5)] + additional)
        s.reviewPhotos = [fridge.id:primary,dryer.id:additional]
        s.setCover(make(12),in:album)
        XCTAssertEqual(s.cover(in:s.album(fridge.id)),make(12))
        XCTAssertEqual(s.cover(in:s.album(fridge.id,raw:true)),make(2))
        XCTAssertEqual(s.cover(in:s.album(dryer.id,raw:true)),make(9))
        let reopened = Studio(disk:s.disk)
        reopened.index = try s.disk.load()
        reopened.activate(try XCTUnwrap(reopened.space),models:[model,model])
        reopened.reviewPhotos = s.reviewPhotos
        XCTAssertEqual(reopened.cover(in:reopened.album(dryer.id)),make(12))
        let copy = HomeFile(space:try XCTUnwrap(s.space)).independentCopy(in:s.index)
        XCTAssertEqual(copy.space.mergedCovers?[0],12)
        try copy.space.validate()
        reopened.inspectPlacement(try XCTUnwrap(reopened.originals[0]?.placement.id))
        reopened.compareCaptures()
        let split = try XCTUnwrap(reopened.captureLink)
        split.toggle(dryer.id)
        reopened.confirmCapture(split)
        XCTAssertNil(reopened.space?.mergedCovers)
        XCTAssertEqual(reopened.album(fridge.id).matches,primary)
        XCTAssertEqual(reopened.cover(in:reopened.album(fridge.id)),make(2))
        XCTAssertEqual(reopened.cover(in:reopened.album(dryer.id)),make(9))
    }

    @MainActor func testMergedCaptureHasSingleMetadataRecordInBothFiltersAndLibrary() throws {
        let s = try workspace()
        let model = try XCTUnwrap(s.chosen?.item)
        s.space?.candidates[1].needsCheck = true
        s.compareCaptures()
        let link = try XCTUnwrap(s.captureLink)
        link.toggle(fridge.id)
        link.toggle(dryer.id)
        s.confirmCapture(link)
        let record = try XCTUnwrap(s.captureRecords.first)
        XCTAssertEqual(s.captureRecords.count,1)
        XCTAssertEqual(record.name,model.name)
        XCTAssertEqual(record.dimensions,model.dimensions)
        XCTAssertTrue(record.needsCheck)
        XCTAssertTrue(record.displayGroup.isEmpty)
        XCTAssertEqual(s.shelfItems,[record])
        s.showReview(focusing:dryer.id)
        XCTAssertEqual(s.currentCandidate,record)
        for group in [dryer.displayGroup,fridge.displayGroup] {
            s.filterCapture(CaptureFilter(group:group,owner:.mine))
            XCTAssertEqual(s.currentCandidate,record)
            XCTAssertEqual(s.filteredCapture,[record])
            XCTAssertTrue(s.unsortedCapture.isEmpty)
        }
        s.filterCapture(CaptureFilter(owner:.landlord))
        XCTAssertTrue(s.filteredCapture.isEmpty)
        s.filterCapture(CaptureFilter())
        s.showRoom()
        XCTAssertEqual(s.chosen?.item.id,record.id)
        s.layer = .edit
        XCTAssertEqual(s.unplaced,[record])
    }

    @MainActor func testRejectsMissingRepeatedAndCrossModelObservations() throws {
        let s = try workspace()
        s.linkOriginal(0,to:fridge)
        s.linkOriginal(1,to:dryer)
        s.compareCaptures()
        let link = try XCTUnwrap(s.captureLink)
        XCTAssertFalse(link.canPick(dryer.id))
        link.toggle(dryer.id)
        XCTAssertEqual(link.picked,[fridge.id])
        var invalid = try XCTUnwrap(s.space)
        for group in [[UUID()],[dryer.id],[fridge.id],[]] {
            invalid.additionalCaptures = [0:group]
            XCTAssertThrowsError(try invalid.validate())
        }
        invalid.modelFurniture?.removeValue(forKey:1)
        invalid.additionalCaptures = [0:[dryer.id,dryer.id]]
        XCTAssertThrowsError(try invalid.validate())
    }

    @MainActor func testFailedSaveKeepsComparisonAndLeavesTheModelUntouched() throws {
        let s = try workspace()
        let initial = s.chosen
        let before = s.index
        s.compareCaptures()
        let link = try XCTUnwrap(s.captureLink)
        link.toggle(dryer.id)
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
