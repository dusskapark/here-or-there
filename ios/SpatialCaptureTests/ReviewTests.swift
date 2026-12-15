import XCTest
import UIKit
import SwiftUI
@testable import SpatialCapture

final class ReviewTests: XCTestCase {
    func testBilingualResourcesAndUserText() throws {
        let tables = try ["ko", "en"].map { language -> [String: String] in
            let file = try XCTUnwrap(Bundle.main.url(forResource: "Localizable", withExtension: "strings", subdirectory: nil, localization: language))
            return try XCTUnwrap(PropertyListSerialization.propertyList(from: Data(contentsOf: file), format: nil) as? [String: String])
        }
        XCTAssertEqual(Set(tables[0].keys), Set(tables[1].keys))
        XCTAssertGreaterThan(tables[0].count, 600)
        for (key, value) in tables[1] {
            XCTAssertFalse(value.isEmpty, key)
            XCTAssertNil(value.range(of: "[가-힣]", options: .regularExpression), key)
            for index in 0...6 {
                let field = "{\(index)}"
                XCTAssertEqual(key.components(separatedBy: field).count, value.components(separatedBy: field).count, key)
            }
        }
        let name = "책상 {1} – Oak"
        XCTAssertEqual(L10n.text("{0} · {1}장", name, 3), L10n.language == "ko" ? name + " · 3장" : name + " · Photos: 3")
        XCTAssertEqual(Project.roomLabel(name), name)
        XCTAssertEqual(Project.unclassified, "미분류")
        XCTAssertEqual(Project.roomLabel(Project.unclassified), L10n.language == "ko" ? "미분류" : "Unclassified")
    }

    private func frame(_ x: Float, poor: Bool = false) -> SensorFrame {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 32, height: 24)).jpegData(withCompressionQuality: 0.8) { context in
            UIColor.blue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 32, height: 24))
        }
        return SensorFrame(jpeg: image, thumbnail: image, date: Date(), timestamp: 4.3,
                           width: 32, height: 24,
                           transform: [1,0,0,0, 0,1,0,0, 0,0,1,0, x,1,0,1],
                           intrinsics: [30,0,0, 0,30,0, 16,12,1], tracking: "normal",
                           quality: poor ? "재촬영" : nil, depth: nil, confidence: nil,
                           depthWidth: nil, depthHeight: nil, orientation: 6, manual: false)
    }

    func testInsufficientCoverageDoesNotMergeSeparateWalks() {
        let segment = UUID()
        func shot(_ x: Float, poor: Bool = false, other: Bool = false) -> CaptureShot {
            CaptureShot(frame(x, poor: poor), room: "거실", segment: other ? UUID() : segment, important: false)
        }
        func review(_ shots: [CaptureShot]) -> String {
            CaptureSummary(room: "거실", shots: shots).recommendation
        }
        XCTAssertEqual(review([]), L10n.language == "ko" ? "미촬영" : "No photos")
        XCTAssertEqual(review([shot(0, poor: true)]), L10n.language == "ko" ? "화질·위치 확인" : "Check quality and position")
        XCTAssertEqual(review([shot(0), shot(0.1), shot(2, other: true), shot(1, poor: true)]), L10n.language == "ko" ? "한 시점" : "One view")
        XCTAssertEqual(review([shot(0), shot(0.5)]), L10n.language == "ko" ? "여러 시점" : "Multiple views")
    }

    func testOnlyNearbyUnclassifiedShotsCanInheritALaterEstimate() throws {
        var project = Project(name: "Test", minutes: 5, mirrored: false, rooms: ["거실", "주방"])
        let segment = UUID()
        let missing = Project.unclassified
        for x: Float in [0, 3, 0.2] {
            project.shots.append(CaptureShot(frame(x), room: missing, segment: segment, important: false))
        }
        XCTAssertFalse(project.resolveNearbyShots(in: UUID(), name: "주방", at: 5, pose: frame(0).transform))
        XCTAssertFalse(project.resolveNearbyShots(in: segment, name: "주방", at: 15, pose: frame(0).transform))
        XCTAssertFalse(project.resolveNearbyShots(in: segment, name: "주방", at: 5, pose: nil))
        XCTAssertTrue(project.resolveNearbyShots(in: segment, name: "침실", at: 5, pose: frame(0).transform))
        XCTAssertFalse(project.resolveNearbyShots(in: segment, name: "주방", at: 6, pose: frame(0).transform))
        XCTAssertEqual(project.shots.map(\.room), [missing, missing, "침실"])
        XCTAssertEqual(project.capturedRooms, [missing, "침실"])
        XCTAssertTrue(project.reviewRooms.contains("침실"))
        XCTAssertTrue(project.reviewRooms.contains("거실"))
    }

    func testZoomPersistsAndLegacyManifestsStillDecode() throws {
        var f = frame(0)
        f.zoom = 2
        let shot = CaptureShot(f, room: "주방", segment: UUID(), important: false)
        let bytes = try JSONEncoder().encode(shot)
        XCTAssertEqual(try JSONDecoder().decode(CaptureShot.self, from: bytes).zoom, 2)
        var old = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        old.removeValue(forKey: "zoom")
        let legacy = try JSONSerialization.data(withJSONObject: old)
        XCTAssertNil(try JSONDecoder().decode(CaptureShot.self, from: legacy).zoom)
    }

    #if targetEnvironment(simulator)
    #if DEBUG
    /// Render the same portrait canvas as 14 Pro / 15 even on a simulator with a different aspect.
    @MainActor func testPortraitCaptureLayout() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = CaptureStore(root: root)
        let project = Project.sampleLayout
        try store.save(project)
        let completed = expectation(description: "review")
        let capture = CaptureCoordinator(project: project, store: store, useDepth: false, automatic: true) { _, _ in
            completed.fulfill()
        }
        capture.engine.previewing = true
        let size = CGSize(width: 393, height: 852)
        let host = UIHostingController(rootView: LiveCaptureView(capture: capture))
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let parent = UIViewController()
        window.rootViewController = parent
        window.isHidden = false
        defer { window.isHidden = true }
        parent.addChild(host)
        host.view.frame = CGRect(origin: .zero, size: size)
        parent.view.addSubview(host.view)
        host.didMove(toParent: parent)
        host.view.layoutIfNeeded()
        let safe = host.view.safeAreaInsets
        host.additionalSafeAreaInsets = UIEdgeInsets(top: 59 - safe.top, left: -safe.left,
                                                      bottom: 34 - safe.bottom, right: -safe.right)
        capture.start()
        for lens in [CaptureZoom.wide, .detail, .ultra] {
            capture.engine.select(lens)
            try await Task.sleep(for: .milliseconds(500))
            host.view.layoutIfNeeded()
            XCTAssertEqual(capture.engine.zoom, lens)
            XCTAssertEqual(capture.engine.supplemental, lens == .ultra)
            XCTAssertEqual(capture.engine.coverage.surfaces.isEmpty, lens == .ultra)
            XCTAssertEqual(capture.count, 2)
            let image = UIGraphicsImageRenderer(size: size).image { _ in
                host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
            }
            let file = XCTAttachment(image: image)
            file.name = "scan-portrait-" + lens.label
            file.lifetime = .keepAlways
            add(file)
        }
        capture.finish()
        await fulfillment(of: [completed], timeout: 5)
    }
    #endif

    @MainActor func testAutomaticLabelsAndQueuedFramesSurviveImmediateFinish() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = CaptureStore(root: root)
        let project = Project.sampleLayout
        try store.save(project)
        let completed = expectation(description: "완료")
        let coordinator = CaptureCoordinator(project: project, store: store, useDepth: false, automatic: true) { project, _ in
            XCTAssertEqual(project.shots.count, 3)
            completed.fulfill()
        }
        coordinator.start()
        coordinator.engine.onFrame?(frame(0))
        coordinator.engine.onStatus?(SensorStatus(tracking: "normal", transform: frame(0).transform,
                                                   inferredRoom: "현관", frameTime: 5))
        var middle = frame(1)
        middle.inferredRoom = "거실"
        coordinator.engine.onFrame?(middle)
        var last = frame(2)
        last.inferredRoom = "거실"
        last.zoom = 2
        coordinator.engine.onFrame?(last)
        coordinator.finish()
        await fulfillment(of: [completed], timeout: 8)
        let restored = try XCTUnwrap(store.list().first)
        XCTAssertEqual(restored.shots.map(\.room), ["현관", "거실", "거실"])
        XCTAssertEqual(restored.shots.map(\.zoom), [1, 1, 2])
        XCTAssertEqual(Set(restored.shots.map(\.segment)).count, 1)
        XCTAssertNotNil(UIImage(contentsOfFile: store.url(restored.shots[0].photo, in: restored).path))
    }
    #endif
}
