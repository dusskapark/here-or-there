import XCTest
import SwiftUI
@testable import SpatialCaptureMac

final class InspectorTests: XCTestCase {
    @MainActor func testToggleKeepsLiveCanvas() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {try? FileManager.default.removeItem(at:root)}
        let studio = Studio(disk:StudioDisk(root:root))
        try studio.addRoom(MeasuredRoom(name:"Room",width:400,depth:350,height:260))
        // Long labels previously triggered an AppKit constraint loop as the inspector opened.
        for n in 0..<5 {
            studio.add(Furnishing(name:"Writing desk \(n)",type:"desk",width:70,depth:45,height:72),
                       point:SIMD2(Float(n) * 0.78 - 1.56, 0))
        }
        studio.select(nil)
        studio.showInspector = false // Selecting a placement opens the inspector.
        let host = NSHostingController(rootView:StudioViewRoot(studio:studio))
        let window = NSWindow(contentViewController:host)
        window.setContentSize(NSSize(width:1280,height:760))
        window.orderBack(nil)
        defer {window.orderOut(nil)}
        func canvas(_ inView:NSView) -> StudioView? {
            if let metal = inView as? StudioView {return metal}
            for child in inView.subviews {
                if let found = canvas(child) {return found}
            }
            return nil
        }
        try await Task.sleep(for:.milliseconds(400))
        let view = try XCTUnwrap(canvas(host.view))
        let before = view.bounds.width
        for showing in [true,false] {
            studio.showInspector = showing
            var widths = Set<Int>()
            for _ in 0..<45 {
                try await Task.sleep(for:.milliseconds(14))
                widths.insert(Int(view.bounds.width.rounded()))
            }
            if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                XCTAssertGreaterThan(widths.count,1,"Expected intermediate canvas widths during the system transition")
            }
            XCTAssertTrue(view === canvas(host.view))
            XCTAssertEqual(studio.showInspector,showing)
            if showing {
                XCTAssertLessThan(view.bounds.width,before-200)
                let item = try XCTUnwrap(studio.items.first?.item)
                let center = view.convert(NSPoint(x:view.bounds.midX,y:view.bounds.midY),to:nil)
                let inspector = view.convert(NSPoint(x:view.bounds.maxX+50,y:view.bounds.midY),to:nil)
                XCTAssertEqual(view.dropCorners(for:item,at:center)?.count,4)
                XCTAssertNil(view.dropCorners(for:item,at:inspector))
                view.dropFurniture(item.id,at:inspector)
                XCTAssertEqual(studio.items.count,5)
            } else {XCTAssertEqual(view.bounds.width,before,accuracy:2)}
        }
    }
}
