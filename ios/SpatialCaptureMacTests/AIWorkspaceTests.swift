import XCTest
@testable import SpatialCaptureMac

final class AIWorkspaceTests: XCTestCase {
    func testStartDraftCarriesOnlyPluginInstructions() throws {
        for request in [AIRequest.capture, .sample, .mirror] {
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
        XCTAssertTrue(AIRequest.capture.codex.contains("open_project"))
        XCTAssertTrue(AIRequest.capture.claude.contains("hasProject"))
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
        let rows = LocalModelJob.rows(jobs)
        XCTAssertEqual(rows.count,3)
        XCTAssertEqual(rows.compactMap(\.batch).map(\.count),[2])
        XCTAssertNotNil(rows.first?.job.reviewNote)
        XCTAssertNil(rows.last?.job.reviewNote)
    }
}
