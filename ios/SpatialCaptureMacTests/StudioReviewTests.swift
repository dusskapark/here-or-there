import XCTest
import ImageIO
@testable import SpatialCaptureMac

final class StudioReviewTests: XCTestCase {
    func testCaptureLabelsFollowLanguageWithoutChangingStoredText() {
        for (ko, en) in [("수납장","Cabinet"),("소파 테이블","Coffee table"),("세탁기·건조기","Washer or dryer"),("TV","TV")] {
            let local = L10n.language == "ko" ? ko : en
            for (name, group) in [(ko,"촬영 2"),(en,"Capture 2")] {
                let f = Furnishing(name:name+" 1",type:"cabinet",width:55,depth:44,height:88,source:"scan",group:group)
                XCTAssertEqual(f.displayTitle,local+" 1")
                XCTAssertEqual(f.displayGroup,L10n.language == "ko" ? "촬영 2" : "Scan 2")
                XCTAssertEqual(f.name,name+" 1")
                XCTAssertEqual(f.group,group)
            }
        }
        var item = Furnishing(name:"Cabinet 1",type:"cabinet",width:55,depth:44,height:88,source:"manual",group:"촬영 1")
        XCTAssertEqual(item.displayTitle,item.name)
        XCTAssertEqual(item.displayGroup,item.group)
        item.source = "scan"
        for value in ["My Cabinet 2","우리 집 수납장 1","Cabinet 01","Cabinet 0","소파 1층"] {
            item.name = value
            XCTAssertEqual(item.displayTitle,value)
        }
    }

    @MainActor func testInlineOwnershipFiltersAndRestore() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {try? FileManager.default.removeItem(at:root)}
        let disk = StudioDisk(root:root), s = Studio(disk:disk)
        let a = Furnishing(name:"수납장 1",type:"cabinet",width:55,depth:44,height:88,source:"scan",group:"촬영 1")
        let b = Furnishing(name:"Chair 1",type:"chair",width:45,depth:46,height:76,source:"scan",group:"Capture 1")
        let c = Furnishing(name:"소파 1",type:"sofa",width:123,depth:66,height:77,source:"scan",group:"촬영 2",owner:.mine)
        try s.addRoom(MeasuredRoom(name:"Studio",width:450,depth:500,height:245,items:[a,b,c]))
        XCTAssertEqual(s.nextDesignName(base:"Layout"),"Layout 2")
        XCTAssertEqual(s.nextDesignName(base:"배치안"),"배치안 2")
        XCTAssertFalse(s.createDesign(from:.empty,name:"Layout 1"))
        XCTAssertFalse(s.createDesign(from:.empty,name:"배치안 1"))
        let design = s.space?.designs
        s.selectShelf(.captured)
        XCTAssertNil(s.sheet)
        XCTAssertEqual(s.panel,.captured)
        XCTAssertEqual(s.currentCandidate?.id,a.id)
        s.nextUnsorted()
        XCTAssertEqual(s.currentCandidate?.id,b.id)
        s.nextUnsorted()
        XCTAssertEqual(s.currentCandidate?.id,a.id)
        s.filterCapture(CaptureFilter(group:a.displayGroup,owner:.unset))
        XCTAssertEqual(s.filteredCapture.map(\.id),[a.id,b.id])
        s.assign(.mine,to:a.id)
        XCTAssertTrue(s.shelfItems.contains{$0.id == a.id})
        XCTAssertEqual(s.currentCandidate?.id,b.id)
        s.assign(.landlord,to:b.id)
        XCTAssertTrue(s.filteredCapture.isEmpty)
        XCTAssertNil(s.panel)
        XCTAssertNil(s.currentCandidate)
        s.filterCapture(CaptureFilter(owner:.landlord))
        XCTAssertEqual(s.currentCandidate?.id,b.id)
        XCTAssertFalse(s.shelfItems.contains{$0.id == b.id})
        s.selectShelf(.mine)
        XCTAssertNil(s.panel)
        s.showReview(focusing:a.id)
        XCTAssertEqual(s.currentCandidate?.id,a.id)
        s.togglePanel(.assistant)
        s.selectShelf(.captured)
        XCTAssertEqual(s.panel,.captured)
        var custom = a
        custom.owner = .mine
        custom.name = "My own cabinet"
        s.register(custom,place:false)
        custom.width = 60
        s.register(custom,place:false)
        XCTAssertEqual(s.libraryVersion(of:a).width,60)
        XCTAssertEqual(s.review.first?.width,55)
        XCTAssertEqual(s.shelfItems.filter{$0.id == a.id}.count,1)
        s.assign(nil,to:a.id)
        XCTAssertFalse(s.shelfItems.contains{$0.id == a.id})
        s.assign(.mine,to:a.id)
        XCTAssertEqual(s.shelfItems.first(where:{$0.id == a.id}),custom)
        let reopened = Studio(disk:disk)
        await reopened.restore()
        reopened.showReview()
        XCTAssertNil(reopened.error)
        XCTAssertEqual(reopened.review.map(\.owner),[.mine,.landlord,.mine])
        XCTAssertEqual(reopened.space?.designs,design)
        XCTAssertEqual(reopened.libraryVersion(of:a).displayTitle,custom.name)
        try reopened.addRoom(MeasuredRoom(name:"Other",width:450,depth:500,height:245))
        XCTAssertNil(reopened.currentCandidate)
        XCTAssertTrue(reopened.review.isEmpty)
        XCTAssertEqual(reopened.shelf,.mine)
    }

    @MainActor func testCaptureWithoutSpaceKeepsOnlyOwnedItems() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {try? FileManager.default.removeItem(at:root)}
        let disk = StudioDisk(root:root), s = Studio(disk:disk)
        let item = Furnishing(name:"소파 1",type:"sofa",width:180,depth:90,height:80,source:"scan")
        s.temporaryCandidates = [item]
        s.showReview()
        XCTAssertNil(s.sheet)
        s.assign(.mine,to:item.id)
        XCTAssertEqual(s.shelfItems.map(\.id),[item.id])
        s.assign(nil,to:item.id)
        XCTAssertTrue(s.shelfItems.isEmpty)
        XCTAssertTrue(s.index.inventory.isEmpty)
        s.assign(.mine,to:item.id)
        let reopened = Studio(disk:disk)
        await reopened.restore()
        XCTAssertNil(reopened.error)
        XCTAssertEqual(reopened.shelfItems.map(\.id),[item.id])
        XCTAssertTrue(reopened.review.isEmpty)
    }

    func testScanPhotosMatchAcrossLanguagesWithoutChangingSavedIDs() throws {
        let ko = Furnishing(name:"소파 테이블 1",type:"table",width:110,depth:60,height:45,
                            source:"scan",group:"촬영 2",confidence:"high")
        var en = ko
        en.id = UUID()
        en.name = "Coffee table 1"
        en.group = "Capture 2"
        en.owner = .mine
        var another = en
        another.id = UUID()
        another.group = "Capture 1"
        let room = MeasuredRoom(name:"Room",width:400,depth:350,height:250,items:[another,en])
        XCTAssertEqual(try PhotoReview.remap([room],to:[ko]), [en.id:ko.id])
        var original = room
        original.items = [ko]
        XCTAssertEqual(try PhotoReview.remap([original],to:[en]), [ko.id:en.id])
        for label in ["Dining table 1","Coffee table 2","Custom table 1","Coffee table 01"] {
            var different = en
            different.name = label
            XCTAssertThrowsError(try PhotoReview.remap([original],to:[different]))
        }
        var wrongSection = en
        wrongSection.group = "Capture 3"
        XCTAssertThrowsError(try PhotoReview.remap([original],to:[wrongSection]))
        var different = en
        different.width += 1
        XCTAssertThrowsError(try PhotoReview.remap([original],to:[different]))
        var custom = en
        custom.source = "manual"
        custom.group = ko.group
        XCTAssertThrowsError(try PhotoReview.remap([original],to:[custom]))
    }

    func testRemapRequiresTheSameSurvey() throws {
        let first = Furnishing(name:"의자 1",type:"chair",width:55,depth:54,height:70,group:"촬영 1")
        var next = first
        next.id = UUID()
        next.group = "촬영 2"
        let room = MeasuredRoom(name:"방",width:200,depth:200,height:244,items:[first,next])
        var old = first
        old.id = UUID()
        old.owner = .mine
        XCTAssertEqual(try PhotoReview.remap([room],to:[old]),[first.id:old.id])
        old.depth += 1
        XCTAssertThrowsError(try PhotoReview.remap([room],to:[old]))
        XCTAssertThrowsError(try PhotoReview.remap([room],to:[next,first]))
    }

}
