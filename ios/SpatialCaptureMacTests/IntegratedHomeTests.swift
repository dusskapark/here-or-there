import XCTest
@testable import SpatialCaptureMac

final class IntegratedHomeTests: XCTestCase {
    private func fixture(_ name: String) throws -> URL {
        let env = ProcessInfo.processInfo.environment
        let path = URL(fileURLWithPath: env["SPATIAL_FIXTURES"] ?? "/").appendingPathComponent(name + ".zip")
        guard env["SPATIAL_FIXTURES"] != nil, FileManager.default.fileExists(atPath: path.path) else {
            throw XCTSkip("Generate pair.zip and isolated.zip with tools/check_home_fixtures.py.")
        }
        return path
    }

    @MainActor func testCombinedOpenKeepsMeasurementsAndPhotos() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let studio = Studio(disk: StudioDisk(root: root))
        await studio.open(try fixture("pair"))
        XCTAssertNil(studio.error)
        XCTAssertEqual(studio.index.spaces.count, 1)
        XCTAssertNil(studio.space?.room)
        XCTAssertEqual(studio.space?.candidates.count, 2)
        XCTAssertTrue(studio.hasCapture)
        XCTAssertTrue(studio.supportsOriginal)
        XCTAssertNil(studio.stopReconstruction)
        XCTAssertNil(studio.reconstructionProgress)
        let first = try XCTUnwrap(studio.space)
        let metrics = try XCTUnwrap(first.reconstruction)
        XCTAssertEqual(metrics.sections,2)
        XCTAssertGreaterThan(try XCTUnwrap(metrics.floorAreaM2),0)
        XCTAssertTrue(studio.showInspector)
        await studio.suggestionTask?.value
        let distance = try XCTUnwrap(studio.capturePairs.first?.distanceCM)
        XCTAssertLessThan(distance,1)
        let saved = root.appendingPathComponent("saved.spatialhome")
        await studio.save(.archive, to: saved)
        await studio.open(saved)
        XCTAssertNil(studio.error)
        XCTAssertEqual(studio.index.spaces.count, 2)
        let reopened = try XCTUnwrap(studio.space)
        XCTAssertEqual(reopened.reconstruction,metrics)
        await studio.rebuildCapture()
        XCTAssertNil(studio.error)
        XCTAssertEqual(studio.index.spaces.count, 3)
        XCTAssertEqual(studio.index.spaces.first, first)
        XCTAssertNotEqual(studio.space?.id, reopened.id)
        XCTAssertEqual(studio.space?.reconstruction?.sections,metrics.sections)
        XCTAssertTrue(studio.showInspector)
        XCTAssertTrue(studio.hasCapture)
        XCTAssertTrue(studio.supportsOriginal)
    }

    @MainActor func testUnconnectedSectionsStaySeparate() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let studio = Studio(disk: StudioDisk(root: root))
        await studio.open(try fixture("isolated"))
        XCTAssertNil(studio.error)
        XCTAssertEqual(studio.index.spaces.count, 2)
        XCTAssertTrue(studio.index.spaces.allSatisfy { $0.room != nil && $0.reconstruction == nil })
        XCTAssertNil(studio.stopReconstruction)
    }

    @MainActor func testCancelledOpenLeavesNoPartialModel() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let studio = Studio(disk: StudioDisk(root: root))
        let input = try fixture("pair")
        let job = Task { await studio.open(input) }
        for _ in 0..<100 where studio.stopReconstruction == nil {
            try await Task.sleep(for: .milliseconds(50))
        }
        let cancel = try XCTUnwrap(studio.stopReconstruction)
        cancel()
        await job.value
        XCTAssertNil(studio.error)
        XCTAssertFalse(studio.busy)
        XCTAssertTrue(studio.index.spaces.isEmpty)
        XCTAssertNil(studio.reconstructionProgress)
        XCTAssertNil(studio.stopReconstruction)
    }
}
