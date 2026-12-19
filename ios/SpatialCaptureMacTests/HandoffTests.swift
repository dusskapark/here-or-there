import XCTest
import AppKit
import SceneKit
@testable import SpatialCaptureMac

final class HandoffTests: XCTestCase {
    @MainActor func testShareUsesVisibleFurnitureAndPrivateFile() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {try? FileManager.default.removeItem(at:folder)}
        let studio = Studio(disk:StudioDisk(root:folder))
        try studio.addRoom(MeasuredRoom(name:"private-name",width:460,depth:370,height:260))
        studio.add(Furnishing(name:"private-label",type:"desk",width:110,depth:60,height:73,url:"https://example.org/secret"))
        let first = try SharedModelFile.write(studio.exportParts,format:.glb,under:folder)
        defer {first.remove()}
        let data = try Data(contentsOf:first.url)
        XCTAssertEqual(first.url.pathExtension,"glb")
        XCTAssertFalse(first.url.lastPathComponent.contains("private-name"))
        XCTAssertLessThanOrEqual(data.count,32 << 20)
        for value in ["private-name","private-label","example.org","secret"] {
            XCTAssertNil(data.range(of:Data(value.utf8)))
        }
        let model = try SceneGeometry.loadGLB(data)
        XCTAssertTrue(model.contains{$0.layer == "furniture"})
        let usdz = try SharedModelFile.write(studio.exportParts,format:.usdz,under:folder)
        defer {usdz.remove()}
        let package = try Data(contentsOf:usdz.url)
        XCTAssertTrue(package.dropFirst(64).starts(with: "#usda 1.0".utf8))
        for value in ["private-name","private-label","example.org","secret"] {
            XCTAssertNil(package.range(of:Data(value.utf8)))
        }
        XCTAssertThrowsError(try ModelFormat.usdz.encode([]))
        studio.layer = .empty
        let second = try SharedModelFile.write(studio.exportParts,format:.glb,under:folder)
        defer {second.remove()}
        let blank = try SceneGeometry.loadGLB(Data(contentsOf:second.url))
        XCTAssertFalse(blank.contains{$0.layer == "furniture"})
        second.remove()
        XCTAssertFalse(FileManager.default.fileExists(atPath:second.url.deletingLastPathComponent().path))
        XCTAssertTrue(FileManager.default.fileExists(atPath:first.url.path))
        XCTAssertThrowsError(try SharedModelFile.write([],format:.glb,under:folder))
        XCTAssertEqual(studio.items.count,1)
    }

    @MainActor func testExportUsesVisibleLayoutAndBackupKeepsEveryDesign() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {try? FileManager.default.removeItem(at:folder)}
        let studio = Studio(disk:StudioDisk(root:folder))
        try studio.addRoom(MeasuredRoom(name:"Sample Home",width:460,depth:370,height:260))
        studio.add(Furnishing(name:"Desk",type:"desk",width:110,depth:60,height:73))
        XCTAssertTrue(studio.createDesign(from:.active,name:"Window desk"))
        let saved = try XCTUnwrap(studio.space)
        let choice = LayoutChoice.design(saved.design.id)
        XCTAssertEqual(studio.layoutChoice,choice)
        let backup = studio.exportFilename(.archive)
        XCTAssertTrue(backup.hasSuffix(".spatialhome"))
        XCTAssertTrue(studio.backupScope.contains("2"))
        XCTAssertFalse(backup.contains(saved.design.name))
        for output in [Output.png,.glb,.usdz] {
            XCTAssertEqual(studio.exportFilename(output),"Sample Home Window desk." + output.rawValue)
            XCTAssertTrue(studio.exportCommand(output).contains(saved.design.name))
        }
        studio.layoutChoice = .empty
        XCTAssertTrue(studio.visibleItems.isEmpty)
        XCTAssertEqual(studio.exportFilename(.archive),backup)
        XCTAssertEqual(studio.exportFilename(.glb),"Sample Home " + L10n.text("빈집") + ".glb")
        let document = folder.appendingPathComponent(backup)
        studio.plan = true
        studio.high = true
        await studio.save(studio.defaultProject,to:document)
        XCTAssertNil(studio.error)
        let other = Studio(disk:StudioDisk(root:folder.appendingPathComponent("Other Mac")))
        await other.open(document)
        XCTAssertNil(other.error)
        XCTAssertFalse(other.hasCapture)
        XCTAssertEqual(other.layoutChoice,.empty)
        XCTAssertTrue(other.plan)
        XCTAssertTrue(other.high)
        XCTAssertEqual(other.space?.room,saved.room)
        XCTAssertEqual(other.space?.designs,saved.designs)
        XCTAssertEqual(other.space?.active,saved.active)
        other.layoutChoice = choice
        XCTAssertEqual(other.visibleItems,saved.design.items)
        let url = folder.appendingPathComponent(studio.exportFilename(.project))
        await studio.save(.project,to:url)
        XCTAssertNil(studio.error)
        let file = try JSONDecoder().decode(HomeFile.self,from:Data(contentsOf:url))
        XCTAssertEqual(file.space.designs,saved.designs)
        studio.layoutChoice = choice
        XCTAssertEqual(studio.visibleItems.count,1)
        studio.space?.name = String(repeating:"가/나:",count:60)
        XCTAssertLessThanOrEqual(studio.exportFilename(.usdz).utf8.count,255)
        XCTAssertFalse(studio.exportFilename(.usdz).contains("/"))
        XCTAssertTrue(studio.exportFilename(.usdz).hasSuffix("Window desk.usdz"))
    }

    @MainActor func testNativeWindowButtonAlignment() async throws {
        let window = try XCTUnwrap(NSApp.windows.first(where:{$0.identifier?.rawValue == "studio" && $0.isVisible}))
        XCTAssertEqual(window.toolbarStyle,.unified)
        XCTAssertNotNil(window.toolbar)
        let frames = try [NSWindow.ButtonType.closeButton,.miniaturizeButton,.zoomButton].map {type in
            let b = try XCTUnwrap(window.standardWindowButton(type))
            return b.convert(b.bounds,to:nil)
        }
        let top = window.frame.height - frames[0].midY
        print("Native title bar • inset \(frames[0].minX) • center \(top) • height \(window.frame.height-window.contentLayoutRect.maxY)")
        XCTAssertGreaterThan(frames[0].minX,0)
        for frame in frames {
            XCTAssertEqual(frame.midY,frames[0].midY,accuracy:1)
            XCTAssertFalse(frame.isEmpty)
        }
        let height = window.frame.height-window.contentLayoutRect.maxY
        if height > 0 {XCTAssertEqual(top,height/2,accuracy:3)}
    }
}
