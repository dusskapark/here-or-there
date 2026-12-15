import XCTest
import ImageIO
@testable import SpatialCaptureMac

final class StudioReviewTests: XCTestCase {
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
