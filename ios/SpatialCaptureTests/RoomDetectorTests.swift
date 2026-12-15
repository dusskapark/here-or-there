import simd
import XCTest
@testable import SpatialCapture

final class RoomDetectorTests: XCTestCase {
    private let origin = SIMD3<Float>.zero
    private let living = RoomVotes.image([("living_room", 0.92)])
    private let kitchen = RoomVotes.image([("kitchen_room", 0.89)])

    func testNamesRespectAliasesAndAvoidGuessingWhichBedroomOrBath() {
        let rooms = ["현관", "부엌", "안방", "작은방", "공용 욕실", "안방 욕실"]
        XCTAssertEqual(RoomPurpose.kitchen.label(in: rooms), "부엌")
        XCTAssertEqual(RoomPurpose.bedroom.label(in: rooms), L10n.language == "ko" ? "침실" : "Bedroom")
        XCTAssertEqual(RoomPurpose.bathroom.label(in: rooms), L10n.language == "ko" ? "욕실" : "Bathroom")
        XCTAssertEqual(RoomPurpose.bedroom.label(in: ["안방 욕실", "작은방"]), "작은방")
        XCTAssertEqual(RoomPurpose.living.label(in: ["Living Room"]), "Living Room")
    }

    func testWeakOrConflictingObservationsAreInconclusive() {
        XCTAssertNil(RoomVotes.image([("door", 0.99), ("chair", 0.99)]).winner)
        XCTAssertNil(RoomVotes.image([("bedroom", 0.3)]).winner)
        XCTAssertNil(RoomVotes.image([("kitchen", 0.9), ("living_room", 0.88)]).winner)
        XCTAssertEqual(RoomVotes.image([("door", 0.9), ("shoes", 0.76)]).winner, .entrance)
        var mixed = RoomVotes.image([("kitchen", 0.64)])
        mixed.merge(RoomVotes.image([("kitchen_countertop", 0.75), ("living_room", 0.70)]))
        XCTAssertEqual(mixed.winner, .kitchen)
    }

    func testDoesNotRequireVisitingRoomsInListOrderOrCountOnePictureTwice() {
        var detector = RoomLocalizer(rooms: ["현관", "거실", "부엌"])
        XCTAssertNil(detector.update(at: origin, time: 0, votes: kitchen))
        XCTAssertNil(detector.update(at: origin, time: 0.6, votes: RoomVotes()))
        XCTAssertEqual(detector.update(at: origin, time: 1, votes: kitchen), "부엌")
    }

    func testBoundaryRequiresSustainedEvidence() {
        var detector = RoomLocalizer(rooms: [])
        let moved = SIMD3<Float>(1, 0, 0)
        _ = detector.update(at: origin, time: 0, votes: living)
        XCTAssertEqual(detector.update(at: origin, time: 1, votes: living), L10n.language == "ko" ? "거실" : "Living room")
        XCTAssertEqual(detector.update(at: origin, time: 2, votes: kitchen), L10n.language == "ko" ? "거실" : "Living room")
        XCTAssertEqual(detector.update(at: origin, time: 3, votes: living), L10n.language == "ko" ? "거실" : "Living room")
        XCTAssertEqual(detector.update(at: moved, time: 4, votes: kitchen), L10n.language == "ko" ? "거실" : "Living room")
        XCTAssertEqual(detector.update(at: moved, time: 4.6, votes: kitchen), L10n.language == "ko" ? "거실" : "Living room")
        XCTAssertEqual(detector.update(at: moved, time: 5.2, votes: kitchen), L10n.language == "ko" ? "주방" : "Kitchen")
    }

    func testUnvisitedAndDifferentElevationCannotBorrowOldLocation() {
        var detector = RoomLocalizer(rooms: [])
        _ = detector.update(at: origin, time: 0, votes: living)
        _ = detector.update(at: origin, time: 1, votes: living)
        XCTAssertNil(detector.update(at: SIMD3(2, 0, 0), time: 2, votes: RoomVotes()))
        XCTAssertNil(detector.update(at: SIMD3(0, 2, 0), time: 3, votes: RoomVotes()))
        XCTAssertEqual(detector.update(at: SIMD3(0.3, 0, 0), time: 4, votes: RoomVotes()), L10n.language == "ko" ? "거실" : "Living room")
    }

    func testSupplementalNeedsNewEvidenceAndCannotOverwriteWorldAnchors() {
        var detector = RoomLocalizer(rooms: [])
        _ = detector.update(at: origin, time: 0, votes: living)
        _ = detector.update(at: origin, time: 1, votes: living)
        detector.interrupt()
        XCTAssertNil(detector.update(at: nil, time: 2, votes: RoomVotes()))
        XCTAssertNil(detector.update(at: nil, time: 3, votes: kitchen))
        XCTAssertEqual(detector.update(at: nil, time: 4, votes: kitchen), L10n.language == "ko" ? "주방" : "Kitchen")
        XCTAssertNil(detector.update(at: nil, time: 10, votes: RoomVotes()))
        detector.interrupt()
        XCTAssertEqual(detector.update(at: origin, time: 11, votes: RoomVotes()), L10n.language == "ko" ? "거실" : "Living room")
    }

    func testPartitionBlocksAdjacentRoomOnlyInsideWallSpan() {
        func blocked(x: Float) -> Bool {
            RoomVotes.separated(SIMD3(x, 1, -1), SIMD3(x, 0, 1),
                                center: .zero, axis: SIMD2(1, 0), width: 2)
        }
        XCTAssertTrue(blocked(x: 0.5))
        XCTAssertFalse(blocked(x: 1.5))
    }

    func testBedroomRefinementNeedsTwoDistinctBedsWithStrongSizeDifference() {
        let small = BedroomHint.Bed(position: .zero, width: 0.94, length: 1.96)
        let large = BedroomHint.Bed(position: SIMD3(5, 0, 0), width: 1.6, length: 2.1)
        let shared = BedroomHint.Bed(position: SIMD3(1, 0, 0), width: 1.6, length: 2.1)
        let ambiguous = BedroomHint.Bed(position: SIMD3(5, 0, 0), width: 1.28, length: 2.1)
        XCTAssertNil(BedroomHint.infer([large], separated: true, at: origin))
        XCTAssertNil(BedroomHint.infer([large, small], separated: false, at: origin))
        XCTAssertNil(BedroomHint.infer([small, shared], separated: true, at: origin))
        XCTAssertNil(BedroomHint.infer([small, ambiguous], separated: true, at: origin))
        XCTAssertNil(BedroomHint.infer([small, large], separated: true, at: SIMD3(2.5, 1, 0)))
        XCTAssertEqual(BedroomHint.infer([large, small], separated: true, at: SIMD3(0, 1, 1)), "작은방")
        XCTAssertEqual(BedroomHint.infer([small, large], separated: true, at: SIMD3(5, 1, 1)), "안방")
    }
}
