#if DEBUG && targetEnvironment(simulator)
import XCTest
import SwiftUI
import RoomPlan
import ZIPFoundation
@testable import SpatialCapture

/// Opt-in local QA only. An archive contains finalized room geometry, not the
/// live anchors or the per-frame occlusion data. Check projection, not coverage.
final class ScanReplayTests: XCTestCase {
    @MainActor func testSavedPortraitProjections() throws {
        guard let path = ProcessInfo.processInfo.environment["SPATIAL_REPLAY_ZIP"] else {
            throw XCTSkip("Set SPATIAL_REPLAY_ZIP to a local RoomPlan archive to replay poses.")
        }
        let archive = try Archive(url: URL(fileURLWithPath: path), accessMode: .read)
        func data(_ file: String) throws -> Data {
            let entry = try XCTUnwrap(archive[file])
            guard entry.uncompressedSize < 32 * 1024 * 1024 else { throw CocoaError(.fileReadTooLarge) }
            var data = Data()
            let checksum = try archive.extract(entry) { data.append($0) }
            XCTAssertEqual(entry.checksum, checksum)
            return data
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let project = try decoder.decode(Project.self, from: data("manifest.json"))
        var total = 0, visible = 0
        let viewport = CGSize(width: 393, height: 852)
        for (group, plan) in project.roomPlans.enumerated() {
            let room = try JSONDecoder().decode(CapturedRoom.self, from: data(plan.file))
            let faces = ScanFace.detect(room: room, anchors: [])
            var tracker = ScanSurfaceTracker(), saved = 0
            for shot in project.shots where shot.segment == plan.segment && shot.orientation == 6 && shot.tracking == "normal" {
                let frame = SensorFrame(jpeg: Data(), thumbnail: Data(), date: shot.date, timestamp: shot.timestamp,
                    width: shot.width, height: shot.height, transform: shot.transform, intrinsics: shot.intrinsics,
                    tracking: shot.tracking, quality: shot.quality, depth: nil, confidence: nil,
                    depthWidth: nil, depthHeight: nil, orientation: shot.orientation, manual: shot.manual)
                let camera = try XCTUnwrap(CoverageCamera(frame))
                let scale = CGFloat(shot.height) / CGFloat(shot.width) * viewport.height / viewport.width
                let crop = CGAffineTransform(a: 0, b: 1, c: -scale, d: 0, tx: (1 + scale) / 2, ty: 0)
                let projection = SurfaceProjection(camera: camera, display: crop, zoom: 1)
                let outlines = tracker.render(faces, projection: projection, evidence: CoverageEvidence(),
                                              obstacles: ScanObstacle.detect(room)) { _ in nil }
                total += 1
                guard !outlines.isEmpty else { continue }
                visible += 1
                XCTAssertTrue(outlines.flatMap(\.points).allSatisfy { $0.x.isFinite && $0.y.isFinite })
                // When explicitly enabled, screenshots remain in the local test result only.
                guard ProcessInfo.processInfo.environment["SPATIAL_REPLAY_SNAPSHOTS"] == "1",
                      saved < 4, visible.isMultiple(of: 13) else { continue }
                let source = try XCTUnwrap(UIImage(data: data(shot.photo)))
                let content = Image(uiImage: source).resizable().scaledToFill()
                    .frame(width: viewport.width, height: viewport.height).clipped()
                    .overlay { SurfaceDrawing(surfaces: outlines) }
                let rendered = try XCTUnwrap(ImageRenderer(content: content).uiImage)
                let attachment = XCTAttachment(image: rendered)
                attachment.name = "replay-\(group)-\(saved)"
                attachment.lifetime = .keepAlways
                add(attachment)
                saved += 1
            }
        }
        print("Local projection check: \(total) tracked poses, \(visible) with visible boundaries across \(project.roomPlans.count) segments.")
        XCTAssertGreaterThan(total, 0)
        XCTAssertGreaterThan(visible, 0)
    }
}
#endif
