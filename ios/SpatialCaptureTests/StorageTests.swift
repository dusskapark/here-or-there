import CryptoKit
import XCTest
import ZIPFoundation
@testable import SpatialCapture

final class StorageTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var store: CaptureStore { CaptureStore(root: root) }
    private var project = Project(name: "예제 공간", minutes: 10, mirrored: true, rooms: ["거실", "안방"])

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: root.path) {
            try FileManager.default.removeItem(at: root)
        }
    }

    // Storage preserves camera bytes verbatim. These stand-ins cover both full and partial frames.
    private func frame(manual: Bool = false, depthBytes: Int? = nil, confidenceBytes: Int? = nil,
                       orientation: Int = 6, pose: [Float]? = nil, empty: Bool = false) -> SensorFrame {
        SensorFrame(
            jpeg: empty ? Data() : Data([0xff, 0xd8, 0xff, 0xd9]),
            thumbnail: Data([0xff, 0xd8, 0xff, 1, 0xff, 0xd9]),
            date: Date(), timestamp: 123.125, width: 1920, height: 1440,
            transform: pose, intrinsics: [900, 0, 0, 0, 900, 0, 960, 720, 1],
            tracking: pose == nil ? "limited" : "normal", quality: pose == nil ? "위치 미확정" : nil,
            depth: depthBytes.map { Data(repeating: 0, count: $0) },
            confidence: confidenceBytes.map { Data(repeating: 2, count: $0) },
            depthWidth: depthBytes == nil ? nil : 4, depthHeight: depthBytes == nil ? nil : 3,
            orientation: orientation, manual: manual
        )
    }

    func testExportRoundTripAndChecksums() throws {
        project.rotation = 270
        project.notes = ["소파 뒤 가림"]
        try store.save(project)
        let original = root.appendingPathComponent("original-plan.PDF")
        try Data("private".utf8).write(to: original)
        try store.attachBlueprint(original, to: &project)
        let oldPath = try XCTUnwrap(project.blueprint)
        try Data("current".utf8).write(to: original)
        try store.attachBlueprint(original, to: &project)
        let first = UUID(), second = UUID()
        let tracked = frame(depthBytes: 48, confidenceBytes: 12,
                            pose: [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 1.5, 1.2, 3, 1])
        try store.append(tracked, room: "거실", segment: first, important: false, to: &project)
        let roomData = Data(#"{"walls":[]}"#.utf8)
        try store.addRoomPlan(roomData, segment: first, to: &project)
        try store.append(frame(manual: true), room: "안방", segment: second, important: true, to: &project)

        let reopened = try XCTUnwrap(CaptureStore(root: root).list().first)
        let zip = try store.export(reopened)
        defer { try? FileManager.default.removeItem(at: zip) }
        let archive = try Archive(url: zip, accessMode: .read)
        func read(_ name: String) throws -> Data {
            let entry = try XCTUnwrap(archive[name])
            var bytes = Data()
            _ = try archive.extract(entry) { bytes.append($0) }
            return bytes
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let exported = try decoder.decode(Project.self, from: read("manifest.json"))
        XCTAssertEqual(exported.id, project.id)
        XCTAssertEqual(exported.schemaVersion, 1)
        XCTAssertEqual(exported.rotation, 270)
        XCTAssertTrue(exported.mirrored)
        XCTAssertEqual(exported.notes, project.notes)
        XCTAssertEqual(exported.shots.map(\.segment), [first, second])
        XCTAssertEqual(exported.shots.map(\.room), ["거실", "안방"])
        XCTAssertEqual(exported.roomPlans.first?.segment, first)
        XCTAssertEqual(try read(XCTUnwrap(exported.roomPlans.first?.file)), roomData)
        XCTAssertEqual(try read(XCTUnwrap(exported.blueprint)), Data("current".utf8))
        XCTAssertNil(archive[oldPath])
        let photo = try XCTUnwrap(exported.shots.first)
        XCTAssertEqual(photo.transform, tracked.transform)
        XCTAssertEqual(photo.intrinsics, tracked.intrinsics)
        XCTAssertEqual(photo.orientation, 6)
        XCTAssertEqual(photo.timestamp, tracked.timestamp)
        XCTAssertEqual(try read(photo.photo), tracked.jpeg)
        XCTAssertEqual(try read(photo.thumbnail), tracked.thumbnail)
        XCTAssertEqual(try read(XCTUnwrap(photo.depth)), tracked.depth)
        XCTAssertEqual(try read(XCTUnwrap(photo.confidence)), tracked.confidence)
        let manual = try XCTUnwrap(exported.shots.last)
        XCTAssertTrue(manual.manual && manual.important)
        XCTAssertNil(manual.transform)
        XCTAssertNil(manual.depth)
        XCTAssertNil(manual.confidence)
        XCTAssertEqual(manual.quality, "위치 미확정")

        let hashes = try decoder.decode([String: String].self, from: read("checksums.json"))
        XCTAssertEqual(Set(hashes.keys), Set(reopened.assetPaths + ["manifest.json"]))
        XCTAssertEqual(Set(archive.map(\.path)), Set(hashes.keys).union(["checksums.json"]))
        for (path, checksum) in hashes {
            XCTAssertEqual(SHA256.hash(data: try read(path)).map { String(format: "%02x", $0) }.joined(), checksum)
        }
    }

    func testRejectedFramesDoNotCorruptLastCommit() throws {
        let segment = UUID()
        try store.append(frame(), room: "거실", segment: segment, important: false, to: &project)
        let original = project.shots.map(\.id)
        let badFrames = [
            frame(empty: true), frame(orientation: 0), frame(pose: [1]),
            frame(depthBytes: 47), frame(confidenceBytes: 12), frame(depthBytes: 48, confidenceBytes: 11),
            frame(pose: Array(repeating: Float.nan, count: 16))
        ]
        for bad in badFrames {
            XCTAssertThrowsError(try store.append(bad, room: "거실", segment: segment, important: true, to: &project))
        }
        XCTAssertThrowsError(try store.addRoomPlan(Data("[]".utf8), segment: segment, to: &project))
        XCTAssertEqual(project.shots.map(\.id), original)
        let saved = try XCTUnwrap(store.list().first)
        XCTAssertEqual(saved.shots.map(\.id), original)
        XCTAssertTrue(saved.roomPlans.isEmpty)
    }

    func testMissingAssetStopsExportWithoutLosingProject() throws {
        try store.append(frame(), room: "거실", segment: UUID(), important: false, to: &project)
        let shot = try XCTUnwrap(project.shots.first)
        try FileManager.default.removeItem(at: store.url(shot.thumbnail, in: project))
        XCTAssertThrowsError(try store.export(project))
        XCTAssertEqual(try store.list().first?.shots.first?.id, shot.id)
        XCTAssertEqual(try Data(contentsOf: store.url(shot.photo, in: project)), frame().jpeg)
    }

    func testUnsafeOrEmptyBlueprintRejected() throws {
        try store.save(project)
        let file = root.appendingPathComponent("empty.pdf")
        try Data().write(to: file)
        XCTAssertThrowsError(try store.attachBlueprint(file, to: &project))
        XCTAssertNil(try store.list().first?.blueprint)
        project.blueprint = "../empty.pdf"
        XCTAssertThrowsError(try store.export(project))
    }

    func testMismatchedProjectIdentifierRejected() throws {
        try store.save(project)
        let other = Project(name: "다른 집", minutes: 5, mirrored: false, rooms: [])
        try store.save(other)
        let manifest = try Data(contentsOf: store.url("manifest.json", in: other))
        try manifest.write(to: store.url("manifest.json", in: project))
        XCTAssertThrowsError(try store.list())
    }

    func testEmptyLibraryStaysEmptyUntilUserCreatesFirstSpace() throws {
        XCTAssertTrue(try store.summaries().isEmpty)
        XCTAssertTrue(try store.list().isEmpty)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)
        let first = try store.create(name: "첫 공간", rooms: Project.commonRooms, minutes: 5)
        XCTAssertEqual(try store.summaries().map(\.id), [first.id])
        XCTAssertFalse(try store.load(first.id).isSampleLayout)
    }

    func testProjectRowsAreIndependentEvenWithSameNameAndRooms() throws {
        try store.save(.sampleLayout)
        let sample = try XCTUnwrap(store.summaries().first)
        var custom = try store.create(name: sample.name, rooms: Project.sampleLayoutRooms, minutes: 5)
        XCTAssertFalse(custom.isSampleLayout)
        XCTAssertNotEqual(custom.id, sample.id)
        custom.rotation = 90
        custom.notes = ["새 집"]
        try store.append(frame(), room: "현관", segment: UUID(), important: false, to: &custom)
        let rows = try store.summaries()
        XCTAssertEqual(rows.map(\.id), [custom.id, sample.id])
        let first = try XCTUnwrap(rows.first)
        XCTAssertEqual(first.roomCount, custom.rooms.count)
        XCTAssertEqual(first.shotCount, 1)
        XCTAssertFalse(first.isSampleLayout)
        XCTAssertFalse(first.mirrored)
        XCTAssertEqual(first.minutes, 5)
        XCTAssertEqual(first.rotation, 90)
        let path = try XCTUnwrap(first.thumbnail)
        XCTAssertEqual(store.url(path, in: first), store.url(path, in: custom))
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.url(path, in: sample).path))
        let untouched = try store.load(sample.id)
        XCTAssertTrue(untouched.isSampleLayout)
        XCTAssertTrue(untouched.mirrored)
        XCTAssertTrue(untouched.shots.isEmpty)
        XCTAssertTrue(untouched.notes.isEmpty)
        XCTAssertThrowsError(try store.load(UUID()))
    }

    func testLegacyProjectMigratesOnNextSave() throws {
        let sample = Project.sampleLayout
        try store.save(sample)
        let original = store.url("manifest.json", in: sample)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: original)) as? [String: Any])
        json.removeValue(forKey: "role")
        json.removeValue(forKey: "updatedEpoch")
        try JSONSerialization.data(withJSONObject: json).write(to: original)
        XCTAssertEqual(try store.summaries().map(\.id), [sample.id])
        var restored = try store.load(sample.id)
        XCTAssertTrue(restored.isSampleLayout)
        restored.name = "기존 집"
        try store.save(restored)
        XCTAssertTrue(try store.load(sample.id).isSampleLayout)
    }

    func testCorruptLibraryDoesNotCreateOrReplaceAnyProject() throws {
        let custom = try store.create(name: "우리 집", rooms: ["주방"], minutes: 0)
        XCTAssertEqual(try store.summaries().map(\.id), [custom.id])
        let manifest = store.url("manifest.json", in: custom)
        try Data("incomplete".utf8).write(to: manifest)
        XCTAssertThrowsError(try store.summaries())
        XCTAssertEqual(try Data(contentsOf: manifest), Data("incomplete".utf8))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), [custom.id.uuidString])
    }

    func testInvalidCreateDoesNotLeaveAProject() throws {
        XCTAssertThrowsError(try store.create(name: " ", rooms: ["주방"], minutes: 10))
        XCTAssertThrowsError(try store.create(name: "집", rooms: ["주방", " 주방 "], minutes: 10))
        XCTAssertTrue(try store.summaries().isEmpty)
    }
}

extension StorageTests {
    func testConfirmedDeletionKeepsPlansSettingsAndOtherProjectsAndAllowsRecapture() throws {
        let fm = FileManager.default
        let segment = UUID()
        project = .sampleLayout
        project.rotation = 90
        project.notes = ["누락된 측정값 확인"]
        try store.append(frame(depthBytes: 48, confidenceBytes: 12), room: "거실", segment: segment,
                         important: true, to: &project)
        try store.addRoomPlan(Data(#"{"walls":[]}"#.utf8), segment: segment, to: &project)
        let original = root.appendingPathComponent("original.pdf")
        try Data("plan".utf8).write(to: original)
        try store.attachBlueprint(original, to: &project)
        let plan = try XCTUnwrap(project.blueprint)
        let zip = try store.export(project)
        let shared = root.appendingPathComponent(zip.lastPathComponent)
        try fm.copyItem(at: zip, to: shared)
        let archiveData = try Data(contentsOf: shared)
        var other = try store.create(name: project.name, rooms: project.rooms, minutes: 0)
        try store.append(frame(), room: "현관", segment: UUID(), important: false, to: &other)
        let otherZIP = try store.export(other)

        let preview = try store.captureDeletionPreview(projectID: project.id)
        XCTAssertEqual(preview.projectCount, 1)
        XCTAssertEqual(preview.shotCount, 1)
        XCTAssertEqual(preview.roomPlanCount, 1)
        XCTAssertEqual(preview.noteCount, 1)
        XCTAssertEqual(preview.exportCount, 1)
        XCTAssertEqual(preview.fileCount, 6)
        XCTAssertGreaterThan(preview.byteCount, Int64(archiveData.count + 60))
        XCTAssertEqual(try store.load(project.id).shots.count, 1)
        XCTAssertTrue(fm.fileExists(atPath: zip.path))

        try store.deleteCaptures(confirming: preview)
        var reset = try store.load(project.id)
        XCTAssertTrue(reset.shots.isEmpty && reset.notes.isEmpty && reset.roomPlans.isEmpty)
        XCTAssertEqual(reset.name, project.name)
        XCTAssertEqual(reset.rooms, project.rooms)
        XCTAssertEqual(reset.minutes, project.minutes)
        XCTAssertTrue(reset.isSampleLayout && reset.mirrored)
        XCTAssertEqual(reset.rotation, 90)
        XCTAssertEqual(reset.blueprint, plan)
        XCTAssertEqual(try Data(contentsOf: store.url(plan, in: reset)), try Data(contentsOf: original))
        XCTAssertEqual(try Data(contentsOf: shared), archiveData)
        XCTAssertFalse(fm.fileExists(atPath: zip.path))
        for path in project.assetPaths where path != plan {
            XCTAssertFalse(fm.fileExists(atPath: store.url(path, in: project).path))
        }
        XCTAssertTrue(try store.captureDeletionPreview(projectID: project.id).isEmpty)
        XCTAssertEqual(try store.load(other.id).shots.count, 1)
        XCTAssertTrue(fm.fileExists(atPath: otherZIP.path))
        XCTAssertEqual(try store.summaries().count, 2)
        XCTAssertNil(try store.summaries().first { $0.id == project.id }?.thumbnail)
        XCTAssertThrowsError(try store.save(project))
        XCTAssertThrowsError(try store.export(project))
        XCTAssertThrowsError(try store.append(frame(), room: "거실", segment: segment, important: true, to: &project))
        try store.append(frame(), room: "거실", segment: UUID(), important: false, to: &reset)
        XCTAssertEqual(try store.load(reset.id).shots.map(\.id), reset.shots.map(\.id))
        XCTAssertThrowsError(try store.deleteCaptures(confirming: preview))
    }

    func testLibraryDeletionCoversLegacyExportsNotesAndInterruptedWrites() throws {
        let fm = FileManager.default
        try store.append(frame(), room: "거실", segment: UUID(), important: false, to: &project)
        let zip = try store.export(project)
        XCTAssertNotNil(zip.lastPathComponent.range(of: #"^SpatialCapture-[0-9A-F]{8}\.zip$"#,
                                                     options: .regularExpression))
        let exports = zip.deletingLastPathComponent()
        let legacy = exports.appendingPathComponent("SpatialCapture-C0FFEEC0.zip")
        try fm.moveItem(at: zip, to: legacy)
        let corrupt = exports.appendingPathComponent("SpatialCapture-01234567.zip")
        let unrelated = exports.appendingPathComponent("SpatialCapture-unrelated.zip")
        try Data([1]).write(to: corrupt)
        try Data([2]).write(to: unrelated)
        var notesOnly = try store.create(name: "확인", rooms: ["서재"], minutes: 15)
        notesOnly.notes = ["서재"]
        try store.save(notesOnly)
        let empty = try store.create(name: "새 집", rooms: ["침실"], minutes: 10)
        let orphaned = try store.create(name: "중단", rooms: ["현관"], minutes: 0)
        let partial = store.url("photos/\(UUID()).jpg", in: orphaned)
        try fm.createDirectory(at: partial.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data([3]).write(to: partial)

        XCTAssertEqual(try store.captureDeletionPreview(projectID: project.id).exportCount, 1)
        XCTAssertEqual(try store.captureDeletionPreview(projectID: notesOnly.id).exportCount, 0)
        let preview = try store.captureDeletionPreview()
        XCTAssertEqual(preview.projectCount, 3)
        XCTAssertEqual(preview.shotCount, 1)
        XCTAssertEqual(preview.noteCount, 1)
        XCTAssertEqual(preview.exportCount, 2)
        XCTAssertEqual(preview.fileCount, 5)
        try store.deleteCaptures(confirming: preview)
        for file in [legacy, corrupt, partial] { XCTAssertFalse(fm.fileExists(atPath: file.path)) }
        XCTAssertEqual(try Data(contentsOf: unrelated), Data([2]))
        XCTAssertEqual(try store.summaries().count, 4)
        XCTAssertTrue(try store.load(notesOnly.id).notes.isEmpty)
        XCTAssertNil(try store.load(empty.id).captureGeneration)
        XCTAssertTrue(try store.captureDeletionPreview().isEmpty)
    }

    func testChangesAndActivityInvalidateDeletionWithoutRemovingAnything() throws {
        try store.append(frame(), room: "거실", segment: UUID(), important: true, to: &project)
        let old = try store.captureDeletionPreview()
        try store.append(frame(), room: "거실", segment: UUID(), important: true, to: &project)
        XCTAssertThrowsError(try store.deleteCaptures(confirming: old))
        let other = try store.create(name: "다른 집", rooms: ["안방"], minutes: 10)
        let preview = try store.captureDeletionPreview()
        let single = try store.captureDeletionPreview(projectID: project.id)
        try withExtendedLifetime(store.captureActivity(for: project.id)) {
            XCTAssertThrowsError(try store.captureDeletionPreview())
            XCTAssertThrowsError(try store.captureDeletionPreview(projectID: project.id))
            XCTAssertThrowsError(try store.deleteCaptures(confirming: single))
            XCTAssertThrowsError(try store.deleteCaptures(confirming: preview))
            XCTAssertTrue(try store.captureDeletionPreview(projectID: other.id).isEmpty)
        }
        XCTAssertEqual(try store.captureDeletionPreview().shotCount, 2)
        let zip = try store.export(project)
        XCTAssertThrowsError(try store.deleteCaptures(confirming: preview))
        XCTAssertTrue(FileManager.default.fileExists(atPath: zip.path))
        XCTAssertEqual(try store.load(project.id).shots.count, 2)
    }

    func testUnsafeInventoryOrCorruptManifestAbortsEntireDeletion() throws {
        try store.append(frame(), room: "거실", segment: UUID(), important: true, to: &project)
        let other = try store.create(name: "다른 집", rooms: ["안방"], minutes: 10)
        let preview = try store.captureDeletionPreview()
        let link = store.url("rooms", in: other)
        let fm = FileManager.default
        try fm.createSymbolicLink(at: link, withDestinationURL: root)
        XCTAssertThrowsError(try store.deleteCaptures(confirming: preview))
        try fm.removeItem(at: link)
        try Data("broken".utf8).write(to: store.url("manifest.json", in: other))
        XCTAssertThrowsError(try store.deleteCaptures(confirming: preview))
        XCTAssertEqual(try store.load(project.id).shots.count, 1)
        XCTAssertTrue(fm.fileExists(atPath: store.url(project.shots[0].photo, in: project).path))
    }

    func testInterruptedFileCleanupReportsRemainingBytesAndRetries() throws {
        try store.append(frame(), room: "거실", segment: UUID(), important: true, to: &project)
        let fm = FileManager.default
        let photo = store.url(project.shots[0].photo, in: project)
        let folder = photo.deletingLastPathComponent().path
        // Make only this fixture's photo directory read-only. Manifest writes still succeed.
        try fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder)
        defer { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder) }
        try XCTSkipIf(fm.isWritableFile(atPath: folder), "Test process can bypass directory permissions")
        let preview = try store.captureDeletionPreview()
        XCTAssertThrowsError(try store.deleteCaptures(confirming: preview))
        XCTAssertTrue(try store.load(project.id).shots.isEmpty)
        let remaining = try store.captureDeletionPreview()
        XCTAssertFalse(remaining.isEmpty)
        XCTAssertEqual(remaining.shotCount, 0)
        XCTAssertEqual(remaining.fileCount, 1)
        XCTAssertEqual(remaining.byteCount, Int64(frame().jpeg.count))
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder)
        try store.deleteCaptures(confirming: remaining)
        XCTAssertFalse(fm.fileExists(atPath: photo.path))
        XCTAssertTrue(try store.captureDeletionPreview().isEmpty)
    }
}
