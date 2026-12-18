import XCTest
@testable import SpatialCaptureMac

final class AIWorkspaceTests: XCTestCase {
    func testStartDraftCarriesOnlyPluginInstructions() throws {
        let key = UUID()
        for request in [AIRequest.project(key), .connection, .mirror] {
            let url = try XCTUnwrap(request.draftURL)
            XCTAssertEqual(url.scheme,"codex")
            XCTAssertEqual(url.host,"new")
            let query = try XCTUnwrap(URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems)
            XCTAssertEqual(query,[URLQueryItem(name:"prompt",value:request.codex)])
            XCTAssertTrue(request.codex.contains("plugin://here-or-there@here-or-there-local"))
            XCTAssertFalse(request.codex.contains("/Users/"))
            XCTAssertTrue(request.claude.hasPrefix("/here-or-there:build"))
        }
        XCTAssertTrue(AIRequest.mirror.codex.contains("mirror_editor"))
        XCTAssertTrue(AIRequest.project(key).codex.contains(key.uuidString))
        XCTAssertTrue(AIRequest.project(key).claude.contains("get_project_photos"))
    }

    func testReviewLabelsAndScope() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at:root) }
        let id = UUID()
        let folder = root.appendingPathComponent(id.uuidString)
        try fm.createDirectory(at:folder,withIntermediateDirectories:true)
        try Data("model".utf8).write(to:folder.appendingPathComponent("model.glb"))
        try Data(#"{"kind":"zip","room":2,"roomCount":3}"#.utf8).write(to:folder.appendingPathComponent("result.json"))
        try fm.createSymbolicLink(at:root.appendingPathComponent(UUID().uuidString),withDestinationURL:folder)
        let jobs = try LocalModelJob.list(in:root)
        XCTAssertEqual(jobs.map(\.id),[id])
        XCTAssertTrue(try XCTUnwrap(jobs.first).label.hasSuffix("2/3"))
    }
}

extension AIWorkspaceTests {
    @MainActor func testMeasuredDraftsKeepScanAndPerSectionPhotos() async throws {
        guard let path = ProcessInfo.processInfo.environment["SPATIAL_FIXTURES"] else {
            throw XCTSkip("Set SPATIAL_FIXTURES for a project or scan ZIP")
        }
        let fm = FileManager.default
        let folder = URL(fileURLWithPath:path)
        let package = folder.appendingPathComponent("Home.zip")
        let combined = fm.fileExists(atPath:package.path)
        let zip = combined ? package : folder.appendingPathComponent("Scan.zip")
        try XCTSkipUnless(fm.fileExists(atPath:zip.path))
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {try? fm.removeItem(at:root)}
        let store = ModelStore(base:root)
        let registration = try store.register(zip)
        let key = try XCTUnwrap((registration["capture_id"] as? String).flatMap(UUID.init(uuidString:)))
        XCTAssertEqual(registration["hasProject"] as? Bool,combined)
        let original = combined ? try store.project(key).1 : nil
        let rooms = try withExtendedLifetime(original) {try Measurements.read(original?.url ?? zip)}
        let total = rooms.count
        try XCTSkipUnless(total > 1)
        XCTAssertEqual(registration["roomCount"] as? Int,total)
        for n in 1...total {
            let status = try store.build(key,room:n)
            XCTAssertNil(status["capture_id"])
            XCTAssertNil(status["sha256"])
        }
        let jobs = try LocalModelJob.list(in:root.appendingPathComponent("Models"))
        XCTAssertTrue(LocalModelJob.scans(Array(jobs.dropLast())).allSatisfy { $0.batch == nil })
        let group = try XCTUnwrap(LocalModelJob.scans(jobs).first?.batch)
        XCTAssertEqual(group.compactMap { $0.receipt?.room },Array(1...total))
        let disk = StudioDisk(root:root.appendingPathComponent("Studio"))
        let studio = Studio(disk:disk)
        await studio.openDrafts(group,store:store)
        XCTAssertNil(studio.error)
        XCTAssertEqual(studio.index.spaces.map(\.name),rooms.map(\.name))
        XCTAssertEqual(studio.index.spaces.flatMap(\.candidates).count,rooms.flatMap(\.items).count)
        for (i,space) in studio.index.spaces.enumerated() {
            let job = try XCTUnwrap(group.first { $0.receipt?.room == i+1 })
            XCTAssertEqual(try Data(contentsOf:disk.model(space.id)),try Data(contentsOf:job.model))
            XCTAssertTrue(space.isModel)
            XCTAssertEqual(space.candidates.map(\.group),rooms[i].items.map(\.group))
            await studio.switchTo(space)
            XCTAssertTrue(studio.hasCapture)
            XCTAssertTrue(studio.reviewPhotos.keys.allSatisfy(space.candidates.map(\.id).contains))
            if !space.candidates.isEmpty {XCTAssertFalse(studio.reviewPhotos.isEmpty)}
        }
        let again = Studio(disk:disk)
        await again.restore()
        XCTAssertEqual(again.space,studio.space)
        XCTAssertTrue(again.hasCapture)
        XCTAssertEqual(again.reviewPhotos.count,studio.reviewPhotos.count)
        let second = try XCTUnwrap(jobs.first { $0.receipt?.room == 2 })
        XCTAssertTrue(again.createDesign(from:.empty,name:"Living room"))
        let saved = try disk.load()
        let draft = try DraftSource([second],store:store)
        let proposed = again.index.nextSpaceName(draft.proposedName)
        XCTAssertEqual(proposed,rooms[1].name + " (2)")
        XCTAssertEqual(try disk.load(),saved)
        await again.openDraft(draft,named:"Second space")
        XCTAssertNil(again.error)
        XCTAssertEqual(again.space?.name,"Second space")
        XCTAssertEqual(again.space?.designs.count,1)
        XCTAssertFalse(saved.spaces.contains {$0.id == again.space?.id})
        XCTAssertEqual(Array(try disk.load().spaces.dropLast()),saved.spaces)
        XCTAssertEqual(again.index.spaces.count,saved.spaces.count + 1)
        XCTAssertEqual(again.space?.candidates.count,rooms[1].items.count)
        XCTAssertTrue(again.hasCapture)
        XCTAssertFalse(again.reviewPhotos.isEmpty)
        XCTAssertEqual(again.defaultProject,.archive)
    }
}

extension AIWorkspaceTests {
    func testWholeHomeKeepsReviewNoteAndDoesNotBreakSectionBatch() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let capture = UUID().uuidString
        var jobs = [LocalModelJob]()
        for n in 0...2 {
            let id = UUID(), dir = root.appendingPathComponent(id.uuidString)
            try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
            var receipt: [String:Any] = ["kind":"zip","capture_id":capture,"roomCount":2]
            if n == 0 {
                receipt["quality"] = "registered_home"
                receipt["metrics"] = ["estimatedPlatforms":1,"unsampledRegions":3]
            } else {receipt["room"] = n}
            try JSONSerialization.data(withJSONObject:receipt).write(to:dir.appendingPathComponent("result.json"))
            jobs.append(LocalModelJob(id:id,folder:dir,date:Date()))
        }
        let rows = LocalModelJob.scans(jobs)
        XCTAssertEqual(rows.count,1)
        XCTAssertEqual(rows.first?.sections.count,2)
        XCTAssertEqual(rows.first?.versions.count,1)
        XCTAssertEqual(rows.compactMap(\.batch).map(\.count),[2])
        XCTAssertEqual(rows.first?.versions.first?.reviewNotes.count,2)
        XCTAssertEqual(rows.first?.sections.last?.reviewNotes.count,0)
    }
}

extension AIWorkspaceTests {
    func testResultsGroupVersionsWithoutCombiningDifferentOrPartialScans() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {try? FileManager.default.removeItem(at:root)}
        func job(_ capture:UUID?, _ room:Int?, _ date:Double, kind:String = "zip") throws -> LocalModelJob {
            let id = UUID(), folder = root.appendingPathComponent(id.uuidString)
            try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
            var receipt: [String:Any] = ["kind":kind,"roomCount":2]
            if let capture {receipt["capture_id"] = capture.uuidString}
            if let room {receipt["room"] = room}
            else {receipt["quality"] = "registered_home"}
            try JSONSerialization.data(withJSONObject:receipt).write(to:folder.appendingPathComponent("result.json"))
            return LocalModelJob(id:id,folder:folder,date:Date(timeIntervalSince1970:date))
        }
        let a = UUID(), b = UUID()
        let newest = try job(a,nil,8), original = try job(a,nil,1)
        let list = try [job(b,2,4),original,job(a,1,3),job(nil,2,6),job(b,2,5),
                        job(a,2,2),newest,job(nil,1,7),job(a,nil,9,kind:"sample")]
        let scans = LocalModelJob.scans(list)
        XCTAssertEqual(scans.count,4)
        XCTAssertEqual(scans.first?.versions.map(\.id),[newest.id,original.id])
        XCTAssertEqual(scans.first?.batch?.compactMap(\.receipt?.room),[1,2])
        XCTAssertTrue(scans.dropFirst().allSatisfy {$0.batch == nil})
        XCTAssertEqual(scans.flatMap { $0.versions + $0.sections }.count,8)
    }

    @MainActor func testPanelsAreNonModalAndDoNotSwitchSpaces() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {try? FileManager.default.removeItem(at:root)}
        let studio = Studio(disk:StudioDisk(root:root))
        studio.togglePanel(.results)
        XCTAssertEqual(studio.panel,.results)
        XCTAssertNil(studio.sheet)
        try studio.addRoom(MeasuredRoom(name:"Studio",width:420,depth:320,height:240))
        XCTAssertNil(studio.panel)
        let id = studio.space?.id
        studio.togglePanel(.assistant)
        XCTAssertEqual(studio.aiAction,.mirror)
        studio.togglePanel(.properties)
        XCTAssertTrue(studio.showInspector)
        studio.togglePanel(.results)
        XCTAssertEqual(studio.panel,.results)
        XCTAssertEqual(studio.space?.id,id)
        XCTAssertNil(studio.sheet)
        studio.togglePanel(.results)
        XCTAssertFalse(studio.showInspector)
        XCTAssertEqual(StudioSettingsPage.setup(.claude).path,[.plugins,.setup(.claude)])
    }
}
