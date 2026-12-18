import XCTest
import simd
@testable import SpatialCaptureMac

final class FurnitureDetailsTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let chair = Furnishing(name:"Private room 281",type:"chair",width:49,depth:48,height:79,
                                   source:"scan",group:"Capture 1",owner:.mine)
    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath:root.path) {try FileManager.default.removeItem(at:root)}
    }

    @MainActor private func workspace() throws -> Studio {
        let studio = Studio(disk:StudioDisk(root:root))
        var scan = chair
        scan.id = UUID()
        scan.group = "Capture 2"
        let space = Space(name:"Test",candidates:[chair,scan])
        var mesh = SceneGeometry.furniture(chair)
        mesh.name = "study_chair_furniture"
        studio.index.spaces = [space]
        studio.activate(space,models:[mesh,mesh])
        studio.suggestionTask?.cancel()
        studio.linkOriginal(0,to:chair)
        studio.capturePairs = [try XCTUnwrap(CapturePair.match(chair,scan,location:.distance(2)))]
        studio.inspectPlacement(try XCTUnwrap(studio.originals[0]?.placement.id))
        return studio
    }

    func testTurntableKeepsFrameAndScaleAroundFullRotation() throws {
        let size = SIMD2<Float>(240,174)
        for shape in [SIMD3<Float>(2.25,0.8,0.75),[0.5,0.8,0.45],[0.45,2.4,0.65],[1.5,0.01,2.5]] {
            let bounds = StudioBounds(low:[0,0,0],high:shape)
            for pitch:Float in [-2,0,2] {
                let reference = FurnitureOrbit(pitch:pitch).camera(for:"chair",bounds:bounds,size:size)
                for n in 1...24 {
                    let camera = FurnitureOrbit(yaw:Float(n) * .pi/12,pitch:pitch)
                        .camera(for:"chair",bounds:bounds,size:size)
                    XCTAssertEqual(camera.span,reference.span)
                    for p in bounds.corners() {
                        let fraction = camera.project(p)/size
                        XCTAssertGreaterThan(fraction.min(),0.05)
                        XCTAssertLessThan(fraction.max(),0.95)
                    }
                    if n == 12 {XCTAssertNotEqual(camera.eye,reference.eye)}
                    if n == 24 {XCTAssertLessThan(length(camera.eye-reference.eye),0.0001)}
                }
            }
        }
    }

    @MainActor func testSelectionAndCaptureReviewUseContextualTabsAndRealMesh() throws {
        let s = try workspace()
        let p = try XCTUnwrap(s.chosen)
        XCTAssertEqual(s.inspectorTab,.placement)
        XCTAssertEqual(s.inspectorMesh(p)?.id,s.originals[0]?.mesh.id)
        s.compareCaptures()
        XCTAssertNotNil(s.captureLink)
        XCTAssertEqual(s.inspectorTab,.captures)
        s.captureLink = nil
        XCTAssertEqual(s.inspectorTab,.captures)
        s.inspectPlacement(try XCTUnwrap(s.originals[1]?.placement.id))
        XCTAssertEqual(s.inspectorTab,.placement)
        s.inspectLibrary(chair)
        s.inspectorTab = .alternatives
        s.beginPlacement(chair)
        XCTAssertEqual(s.inspectorTab,.placement)
        XCTAssertNotNil(s.pendingPlacement)
    }

    @MainActor func testReplacementPreservesOriginalLinkAndSupportsUndo() throws {
        let s = try workspace()
        let old = try XCTUnwrap(s.chosen)
        let alternatives = s.alternatives(for:old.item,placement:old)
        let duplicate = try XCTUnwrap(s.suggestions.first?.records.last?.id)
        XCTAssertTrue(s.shelfItems.contains(where:{$0.id == duplicate}))
        XCTAssertFalse(alternatives.contains(where:{$0.id == duplicate}))
        let suggestion = try XCTUnwrap(alternatives.first)
        XCTAssertEqual(suggestion.item.name,"TEODORES")
        let originals = s.visibleItems
        s.inspectorTab = .alternatives
        s.previewReplacement(old,with:suggestion)
        let proposed = try XCTUnwrap(s.replacementPreview)
        XCTAssertEqual(s.layer,.original)
        XCTAssertEqual(s.space?.designs.count,1)
        XCTAssertEqual(s.visibleItems,originals)
        XCTAssertEqual(s.canvasParts.first?.mesh.id,proposed.mesh.id)
        XCTAssertEqual(s.exportParts.first?.mesh.id,s.originals[0]?.mesh.id)
        s.confirmReplacement(proposed.candidate.id)
        XCTAssertEqual(s.layer,.edit)
        XCTAssertEqual(s.space?.designs.count,2)
        let new = try XCTUnwrap(s.chosen)
        XCTAssertEqual(new,proposed.candidate)
        XCTAssertNil(s.replacementPreview)
        XCTAssertNil(new.modelIndex)
        XCTAssertNotEqual(new.id,old.id)
        XCTAssertNotEqual(new.item.id,suggestion.id)
        XCTAssertEqual(new.x,old.x)
        XCTAssertEqual(new.z,old.z)
        XCTAssertEqual(new.elevation,old.elevation)
        XCTAssertEqual(new.angle,old.angle)
        XCTAssertNotEqual(s.inspectorMesh(new)?.id,s.originals[0]?.mesh.id)
        XCTAssertEqual(s.inspectorTab,.placement)
        XCTAssertEqual(s.space?.captureIDs(for:0),[chair.id])
        XCTAssertEqual(s.originals[0]?.placement,old)
        XCTAssertEqual(try s.disk.load(),s.index)
        s.undo()
        XCTAssertEqual(s.items,originals)
        s.undo(true)
        XCTAssertEqual(s.items.first,new)
    }

    @MainActor func testFixedAndStaleTargetsNeverCreateACopy() throws {
        let s = try workspace()
        let old = try XCTUnwrap(s.chosen)
        let candidate = try XCTUnwrap(s.alternatives(for:old.item,placement:old).first)
        s.inspectPlacement(try XCTUnwrap(s.originals[1]?.placement.id))
        s.inspectorTab = .alternatives
        s.previewReplacement(old,with:candidate)
        XCTAssertNil(s.replacementPreview)
        XCTAssertEqual(s.space?.designs.count,1)
        var fixed = old.item
        fixed.mobility = .builtIn
        s.saveClassification(fixed,meshIndex:0)
        s.inspectPlacement(old.id)
        let before = s.index
        s.inspectorTab = .alternatives
        s.previewReplacement(try XCTUnwrap(s.chosen),with:candidate)
        XCTAssertNil(s.replacementPreview)
        XCTAssertEqual(s.index,before)
        XCTAssertEqual(s.layer,.original)
    }

    @MainActor func testQuarterTurnUsesProductDimensionsAndOneUndoStep() throws {
        let s = Studio(disk:StudioDisk(root:root))
        try s.addRoom(MeasuredRoom(name:"Office",width:450,depth:400,height:280))
        let desk = Furnishing(name:"Desk",type:"desk",width:58.1,depth:141.3,height:76.8)
        s.add(desk,point:[0.2,0.4])
        s.edit {$0.angle = 310}
        let old = try XCTUnwrap(s.chosen)
        let match = try XCTUnwrap(s.alternatives(for:desk,placement:old).first)
        XCTAssertTrue(match.quarterTurn)
        XCTAssertEqual(match.depth,105)
        s.inspectorTab = .alternatives
        s.previewReplacement(old,with:match)
        let turn = try XCTUnwrap(s.canvasParts.first(where:{$0.placementID == old.id}))
        s.confirmReplacement(try XCTUnwrap(s.replacementPreview?.candidate.id))
        let saved = try XCTUnwrap(s.visible.first(where:{$0.placementID == s.selected}))
        XCTAssertTrue(simd_equal(turn.transform,saved.transform))
        XCTAssertEqual(turn.mesh.id,saved.mesh.id)
        XCTAssertEqual(s.items.count,1)
        XCTAssertEqual(s.chosen?.angle,40)
        XCTAssertEqual(s.chosen?.item.width,105)
        s.undo()
        XCTAssertEqual(s.items,[old])
    }

    @MainActor func testAlternativesRankClearPlacementsFirstAndPredictTheActualWarning() throws {
        let s = Studio(disk:StudioDisk(root:root))
        try s.addRoom(MeasuredRoom(name:"Living room",width:550,depth:450,height:280))
        let sofa = Furnishing(name:"Sofa",type:"sofa",width:189.6,depth:90.5,height:86.7)
        s.add(Furnishing(name:"Table",type:"table",width:40,depth:40,height:50),point:[1.21,0])
        s.add(sofa,point:[0,0])
        let before = s.index
        let original = try XCTUnwrap(s.chosen)
        let options = s.alternatives(for:sofa,placement:original)
        XCTAssertEqual(s.index,before)
        XCTAssertEqual(s.chosen,original)
        XCTAssertEqual(options.map(\.item.name),["KLIPPAN","EKTORP"])
        XCTAssertNil(options.first?.warning)
        let larger = try XCTUnwrap(options.last)
        XCTAssertNotNil(larger.warning)
        s.inspectorTab = .alternatives
        s.previewReplacement(original,with:larger)
        XCTAssertTrue(s.canvasWarnings.contains(original.id))
        XCTAssertNil(s.warnings[original.id])
        s.confirmReplacement(try XCTUnwrap(s.replacementPreview?.candidate.id))
        let placement = try XCTUnwrap(s.chosen)
        XCTAssertEqual(s.warnings[placement.id],larger.warning)
        s.undo()
        XCTAssertEqual(s.index,before)
    }

    @MainActor func testSwitchingAndComparingCandidatesIsTransientUntilConfirmation() throws {
        let s = Studio(disk:StudioDisk(root:root))
        try s.addRoom(MeasuredRoom(name:"Home",width:750,depth:540,height:280))
        let sofa = Furnishing(name:"Sofa",type:"sofa",width:190,depth:90,height:86)
        s.add(sofa,point:[-1.9,0])
        s.add(sofa,point:[1.9,0])
        s.edit {$0.angle = 90}
        s.undo()
        let before = s.index, undo = s.undoStack, redo = s.redoStack
        let committed = s.visible.map(\.mesh.id)
        let disk = try s.disk.load()
        let target = try XCTUnwrap(s.chosen)
        let choices = s.alternatives(for:sofa,placement:target)
        XCTAssertEqual(choices.count,2)
        s.inspectorTab = .alternatives
        s.previewReplacement(target,with:choices[0])
        let first = try XCTUnwrap(s.replacementPreview)
        XCTAssertEqual(s.canvasParts.filter {$0.placementID == target.id}.first?.mesh.id,first.mesh.id)
        XCTAssertFalse(s.canGrab(target.id))
        s.move(target.id,point:[0,0],final:true)
        s.delete()
        s.edit {$0.angle += 90}
        s.undo(true)
        s.previewReplacement(target,with:choices[1])
        let second = try XCTUnwrap(s.replacementPreview)
        XCTAssertEqual(second.match.id,choices[1].id)
        XCTAssertNotEqual(first.mesh.id,second.mesh.id)
        XCTAssertEqual(s.canvasParts.count,s.visible.count)
        for (drawn,part) in zip(s.canvasParts,s.visible) {
            XCTAssertEqual(drawn.placementID,part.placementID)
            XCTAssertEqual(drawn.mesh.id,part.placementID == target.id ? second.mesh.id : part.mesh.id)
            XCTAssertTrue(simd_equal(drawn.transform,part.transform))
        }
        s.confirmReplacement(first.candidate.id)
        XCTAssertEqual(s.replacementPreview?.candidate,second.candidate)
        s.showOriginalFurniture(true)
        s.confirmReplacement(second.candidate.id)
        XCTAssertEqual(s.canvasParts.map(\.mesh.id),committed)
        s.showOriginalFurniture(false)
        XCTAssertTrue(s.canvasParts.contains(where:{$0.mesh.id == second.mesh.id}))
        XCTAssertTrue(s.exportPreviewNote?.contains(second.match.item.displayTitle) == true)
        XCTAssertEqual(s.exportParts.map(\.mesh.id),committed)
        XCTAssertEqual(s.index,before)
        XCTAssertEqual(s.undoStack,undo)
        XCTAssertEqual(s.redoStack,redo)
        XCTAssertEqual(try s.disk.load(),disk)
        s.cancelReplacement()
        XCTAssertEqual(s.canvasParts.map(\.mesh.id),committed)
        XCTAssertEqual(s.chosen,target)
        XCTAssertTrue(s.canTransform)
        s.previewReplacement(target,with:choices[1])
        let confirmed = try XCTUnwrap(s.replacementPreview?.candidate)
        s.confirmReplacement(confirmed.id)
        XCTAssertNil(s.exportPreviewNote)
        XCTAssertEqual(s.items.first,before.spaces.first?.design.items.first)
        XCTAssertEqual(s.chosen,confirmed)
        XCTAssertEqual(s.undoStack.count,undo.count+1)
        XCTAssertTrue(s.redoStack.isEmpty)
        XCTAssertEqual(s.index,try s.disk.load())
        s.undo()
        XCTAssertEqual(s.index,before)
    }

    @MainActor func testPreviewEndsWhenContextChanges() throws {
        let s = try workspace()
        let target = try XCTUnwrap(s.chosen)
        let choice = try XCTUnwrap(s.alternatives(for:target.item,placement:target).first)
        let before = s.index
        let actions: [() -> Void] = [
            {s.inspectorTab = .placement}, {s.inspectorTab = .captures},
            {s.showInspector = false}, {s.panel = .settings},
            {s.select(nil)}, {s.select(s.originals[1]?.placement.id)}, {s.layer = .edit}
        ]
        for leave in actions {
            s.inspectPlacement(target.id)
            s.inspectorTab = .alternatives
            s.previewReplacement(target,with:choice)
            let id = try XCTUnwrap(s.replacementPreview?.candidate.id)
            leave()
            s.confirmReplacement(id)
            XCTAssertNil(s.replacementPreview)
            XCTAssertEqual(s.canvasParts.map(\.mesh.id),s.visible.map(\.mesh.id))
            XCTAssertEqual(s.index,before)
        }
    }

    func testShoppingLinksOnlyShareCategoryAndPreserveProductLinks() throws {
        for shop in FurnitureOptions.Shop.allCases {
            let url = try XCTUnwrap(shop.search(chair))
            let parts = try XCTUnwrap(URLComponents(url:url,resolvingAgainstBaseURL:false))
            XCTAssertEqual(parts.scheme,"https")
            XCTAssertEqual(parts.queryItems,[URLQueryItem(name:"q",value:"의자")])
        }
        for f in FurnitureOptions.products {
            XCTAssertTrue(f.valid)
            XCTAssertEqual(try ProductDraft.link(f.url).absoluteString,f.url)
        }
        var extra = chair
        extra.id = UUID()
        var fixed = chair
        fixed.id = UUID()
        fixed.mobility = .builtIn
        let ranked = FurnitureOptions.ranked(for:chair,inventory:[extra,fixed,chair])
        XCTAssertEqual(ranked.first?.id,extra.id)
        XCTAssertEqual(ranked.count,3)
        XCTAssertTrue(ranked.dropFirst().allSatisfy{$0.item.source == "product"})
    }
}
