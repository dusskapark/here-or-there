import XCTest
import MetalKit
@testable import SpatialCaptureMac

final class PhotoAuditTests: XCTestCase {
    func testProjectIsBoundToClientGenerationAndExplicitPhotoChoice() throws {
        guard ProcessInfo.processInfo.environment["HERE_OR_THERE_TEST_ROOT"]?.hasPrefix("/") == true else {
            throw XCTSkip("Requires an isolated MCP directory.")
        }
        let host = "Codex"
        defer {
            try? MCPAccess.setPhotos(false,host:host)
            MCPAccess.revokeProjects()
        }
        try MCPAccess.setPhotos(false,host:host)
        func grant(_ photos:Bool) throws -> MCPAccess.Project {
            try MCPAccess.issue(host:host,capture:UUID(),model:UUID(),job:nil,sections:2,photos:14,includePhotos:photos)
        }
        XCTAssertThrowsError(try grant(true))
        let local = try grant(false)
        XCTAssertFalse(MCPAccess.canReadPhotos(local))
        try MCPAccess.setPhotos(true,host:host)
        XCTAssertFalse(MCPAccess.canReadPhotos(local))
        let shared = try grant(true)
        XCTAssertNil(MCPAccess.sharedProject(local.id,client:host))
        XCTAssertEqual(MCPAccess.sharedProject(shared.id,client:host),shared)
        XCTAssertNil(MCPAccess.sharedProject(shared.id,client:"Claude"))
        XCTAssertTrue(MCPAccess.canReadPhotos(shared))
        try MCPAccess.setPhotos(false,host:host)
        XCTAssertFalse(MCPAccess.canReadPhotos(shared))
        try MCPAccess.setPhotos(true,host:host)
        XCTAssertFalse(MCPAccess.canReadPhotos(shared))
        let second = try grant(true)
        MCPAccess.discardProject(shared)
        XCTAssertEqual(MCPAccess.sharedProject(second.id,client:host),second)
        try MCPAccess.setEnabled(false)
        try MCPAccess.setEnabled(true)
        XCTAssertFalse(MCPAccess.canReadPhotos(second))
        XCTAssertNil(MCPAccess.sharedProject(second.id,client:host))
        let cancelled = try grant(false)
        MCPAccess.discardProject(cancelled)
        XCTAssertNil(MCPAccess.sharedProject(cancelled.id,client:host))
    }

    @MainActor func testOpenedScanToProjectPrompt() async throws {
        guard let root = ProcessInfo.processInfo.environment["HERE_OR_THERE_TEST_ROOT"], root.hasPrefix("/") else {
            throw XCTSkip("Requires an isolated MCP directory.")
        }
        let source = try fixture("pair.zip")
        let studio = Studio(disk:StudioDisk(root:URL(fileURLWithPath:root).appendingPathComponent(UUID().uuidString)))
        await studio.open(source)
        XCTAssertNil(studio.error)
        XCTAssertTrue(studio.hasCapture)
        let scan = CapturePhotos.original(studio.photoDirectory)
        let store = ModelStore()
        let ticket = try store.prepareProject(scan,host:"Codex",includePhotos:false)
        XCTAssertNotNil(ticket.model,"The same scan should not reconstruct twice.")
        XCTAssertNil(ticket.job)
        XCTAssertEqual(ticket.sections,2)
        XCTAssertEqual(ticket.photos,14)
        XCTAssertEqual(try store.sharedStatus(ticket)["quality"] as? String,"registered_home")
        XCTAssertFalse(MCPAccess.canReadPhotos(ticket))
        XCTAssertTrue(AIRequest.project(ticket.id).codex.contains(ticket.id.uuidString))
        // Only a synthetic two-plane test scan is shared with an isolated child.
        let proc = Process(), input = Pipe(), output = Pipe()
        proc.executableURL = Bundle.main.executableURL
        proc.arguments = ["--mcp-stdio"]
        proc.environment = ["HERE_OR_THERE_TEST_ROOT":root,"PATH":"/usr/bin:/bin"]
        proc.standardInput = input
        proc.standardOutput = output
        try proc.run()
        defer {
            try? input.fileHandleForWriting.close()
            if proc.isRunning { proc.terminate() }
            try? MCPAccess.setPhotos(false,host:"Codex")
            MCPAccess.revokeProjects()
        }
        func rpc(_ method:String,_ params:Fields = [:]) throws -> Fields {
            let msg:Fields = ["jsonrpc":"2.0","id":1,"method":method,"params":params]
            try input.fileHandleForWriting.write(contentsOf:JSONSerialization.data(withJSONObject:msg)+Data([10]))
            var data = Data()
            while data.last != 10 && data.count < 6<<20 {
                let chunk = output.fileHandleForReading.availableData
                guard !chunk.isEmpty else {throw CaptureEngine.Issue.invalid}
                data.append(chunk)
            }
            let record = try XCTUnwrap(JSONSerialization.jsonObject(with:data) as? Fields)
            return try XCTUnwrap(record["result"] as? Fields)
        }
        func call(_ tool:String,_ ticket:MCPAccess.Project,_ args:Fields = [:]) throws -> Fields {
            let args = args.merging(["project_id":ticket.id.uuidString]) {_,x in x}
            return try rpc("tools/call",["name":tool,"arguments":args])
        }
        _ = try rpc("initialize",["clientInfo":["name":"Codex"]])
        let tools = try XCTUnwrap(try rpc("tools/list")["tools"] as? [Fields])
        XCTAssertEqual(tools.compactMap{$0["name"] as? String}.sorted(),
                       ["create_furniture","get_project","get_project_photos","mirror_editor","save_project_edits"])
        let summary = try XCTUnwrap(try call("get_project",ticket)["structuredContent"] as? Fields)
        XCTAssertEqual(summary["photosEnabled"] as? Bool,false)
        XCTAssertNil(summary["model"])
        let denied = try call("get_project_photos",ticket,["page":1])
        XCTAssertEqual((denied["structuredContent"] as? Fields)?["status"] as? String,"local_only")
        try MCPAccess.setPhotos(true,host:"Codex")
        let allowed = try store.prepareProject(scan,host:"Codex",includePhotos:true)
        XCTAssertEqual(try call("get_project",ticket)["isError"] as? Bool,true)
        var evidence = [Int]()
        func photos(_ page:Int) throws -> [Int] {
            let response = try call("get_project_photos",allowed,["page":page])
            let info = try XCTUnwrap(response["structuredContent"] as? Fields)
            let content = try XCTUnwrap(response["content"] as? [Fields])
            XCTAssertTrue(content.contains { $0["type"] as? String == "image" })
            XCTAssertNil(info["model_id"])
            if page == 1 {
                let items = try XCTUnwrap(info["items"] as? [Fields])
                let views = try XCTUnwrap(items.first?["views"] as? [Int])
                evidence = Array(views.prefix(2))
            }
            return try XCTUnwrap(info["remainingPages"] as? [Int])
        }
        let remaining = try photos(1)
        for page in remaining { _ = try photos(page) }
        XCTAssertEqual(evidence.count,2)
        _ = try call("get_project_photos",allowed,["page":1,"frames":evidence])
        let edit: Fields = ["action":"split","anchor":1,"parts":["chair","chair"],"frames":evidence]
        let saved = try call("save_project_edits",allowed,["edits":[edit]])
        let result = try XCTUnwrap(saved["structuredContent"] as? Fields)
        XCTAssertEqual(result["status"] as? String,"saved")
        XCTAssertEqual(result["destination"] as? String,"Scan Results")
        XCTAssertNil(result["model"])
        XCTAssertEqual((result["photoReview"] as? Fields)?["split"] as? Int,1)
        XCTAssertEqual((result["metrics"] as? Fields)?["movableObjects"] as? Int,2)
        XCTAssertEqual((try store.sharedStatus(allowed)["metrics"] as? Fields)?["movableObjects"] as? Int,1)
        XCTAssertNotEqual(result["model_id"] as? String,allowed.model?.uuidString)
        XCTAssertEqual(try call("save_project_edits",allowed,["edits":[Fields]()])["isError"] as? Bool,true)
        try MCPAccess.setPhotos(false,host:"Codex")
        let revoked = try call("get_project_photos",allowed,["page":1])
        XCTAssertEqual((revoked["structuredContent"] as? Fields)?["status"] as? String,"local_only")
        try MCPAccess.setPhotos(true,host:"Codex")
        let relinked = try store.prepareProject(scan,host:"Codex",includePhotos:true)
        _ = try call("get_project_photos",relinked,["page":1])
        try studio.removePhotos()
        XCTAssertFalse(studio.hasCapture)
        XCTAssertNil(MCPAccess.sharedProject(relinked.id,client:"Codex"))
        XCTAssertEqual(try call("get_project_photos",relinked,["page":1])["isError"] as? Bool,true)
        let final = try MCPAccess.issue(host:"Codex",capture:UUID(),model:UUID(),job:nil,
                                        sections:2,photos:14,includePhotos:false)
        await studio.removeSpace(try XCTUnwrap(studio.space?.id))
        XCTAssertNil(MCPAccess.sharedProject(final.id,client:"Codex"))
    }

    private func fixture(_ name: String) throws -> URL {
        guard let dir = ProcessInfo.processInfo.environment["SPATIAL_FIXTURES"] else { throw XCTSkip("No fixture directory.") }
        let url = URL(fileURLWithPath:dir).appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath:url.path) else {throw XCTSkip("Missing fixture " + name)}
        return url
    }

    func testReviewRequiresCoverageAndDistinctLinkedEvidence() throws {
        // Synthetic pair.zip has walks in reverse manifest order, with different origins.
        let source = try fixture("pair.zip")
        let copy = try CaptureCopy { try FileManager.default.copyItem(at:source,to:$0) }
        let frames = [-1.25,0.0].map { x in [[1,0,0,x],[0,1,0,0],[0,0,1,0],[0,0,0,1]] }
        let alignment = try JSONSerialization.data(withJSONObject:["frames":frames])
        let chair = HomeScene.Block(layer:nil,kind:"chair",component:nil,center:[0,0,-2],
                                    size:[0.6,0.9,0.6],yaw:0,color:0x363636)
        let scene = HomeScene(boxes:[],items:[chair],triangles:[])
        let audit = try PhotoAudit(id:UUID(),scene:scene,alignment:alignment,scan:copy)
        XCTAssertEqual(Set(audit.views[0].map(\.section)),[1,2])
        XCTAssertThrowsError(try audit.revised([]))
        XCTAssertThrowsError(try audit.page(1,extra:[-1]))
        XCTAssertThrowsError(try audit.page(1,extra:[1,1]))
        for page in 1...audit.pages.count {
            let (_,images) = try audit.page(page,extra:[])
            XCTAssertTrue((1...6).contains(images.count))
            for image in images {
                let jpeg = try XCTUnwrap(Data(base64Encoded:try XCTUnwrap(image["data"] as? String)))
                XCTAssertTrue(jpeg.starts(with:[0xff,0xd8]))
                XCTAssertNil(jpeg.range(of:Data("Exif".utf8)))
                XCTAssertNil(jpeg.range(of:Data("ICC_PROFILE".utf8)))
            }
        }
        let ids = Array(audit.views[0].map(\.ordinal).prefix(2))
        guard ids.count == 2 else {return XCTFail("Expected two views linked to this chair.")}
        _ = try audit.page(1,extra:ids)
        func split(_ frames:[Int]) throws -> HomeScene {
            let edit: Fields = ["action":"split","parts":["chair","chair"],"anchor":1,"frames":frames]
            return try audit.revised(PhotoEdit.parse([edit]))
        }
        XCTAssertThrowsError(try split([ids[0],ids[0]]))
        XCTAssertThrowsError(try split([ids[0],9999]))
        let pair = try split(ids)
        XCTAssertEqual(pair.items.count,2)
        XCTAssertEqual(pair.items[0].center.x,-0.15,accuracy:0.001)
        XCTAssertEqual(pair.items[1].center.x,0.15,accuracy:0.001)
        XCTAssertEqual(audit.scene.items.count,1)
        let surface: Fields = ["action":"replace","anchor":1,"frames":ids,"kind":"desk","height_cm":73]
        let extra: Fields = ["action":"add","anchor":1,"frames":ids,"kind":"monitor","on_top":true,
                             "width_cm":42,"depth_cm":16,"height_cm":32]
        XCTAssertThrowsError(try audit.revised(PhotoEdit.parse([extra])))
        let finished = try audit.revised(PhotoEdit.parse([extra,surface]))
        XCTAssertEqual(finished.items.last?.kind,"monitor")
        XCTAssertEqual(finished.items[1].center.y,0.73,accuracy:0.001)
        XCTAssertThrowsError(try audit.revised(PhotoEdit.parse([surface,extra,extra])))
        XCTAssertThrowsError(try PhotoEdit.parse([surface.merging(["url":"forbidden"]) { _, new in new }]))
        XCTAssertThrowsError(try audit.revised(PhotoEdit.parse([surface.merging(["duplicate":1]) { _, new in new }])))
        let floor = HomeScene.Triangle(points:[[-3,0,-3],[3,0,-3],[0,0,1]],color:0xaaaaaa)
        let empty = try PhotoAudit(id:UUID(),scene:HomeScene(boxes:[],items:[],triangles:[floor]),
                                   alignment:alignment,scan:copy)
        XCTAssertEqual(empty.references.count,2)
        for i in 1...empty.pages.count { _ = try empty.page(i,extra:[]) }
        let origin = try XCTUnwrap(empty.inventory.first?["originFrame"] as? Int)
        let second = try XCTUnwrap(empty.issued.first { $0 != origin && empty.sections[$0] == empty.sections[origin] })
        var addition: Fields = ["action":"add","anchor":1,"frames":[origin,second],"kind":"chair",
                                "width_cm":60,"depth_cm":60,"height_cm":90,"front_cm":-200]
        let recovered = try empty.revised(PhotoEdit.parse([addition]))
        XCTAssertEqual(recovered.items.count,1)
        XCTAssertEqual(recovered.items.first?.center.z,-2)
        addition["front_cm"] = 200
        XCTAssertThrowsError(try empty.revised(PhotoEdit.parse([addition])))
        addition["front_cm"] = -200
        addition["right_cm"] = -300
        XCTAssertThrowsError(try empty.revised(PhotoEdit.parse([addition])))
    }

    func testRotatedGlassBlocksPlacementEvenIfCenterIsClear() {
        let wall = HomeScene.Block(layer:"lowGlass",kind:nil,component:1,center:[0,0.5,0],
                                   size:[3,1,0.02],yaw:.pi/2,color:0xeeeeee)
        func piece(_ x:Float,_ y:Float) -> HomeScene.Block {
            .init(layer:nil,kind:"shelf",component:nil,center:[x,y,0.6],
                  size:[0.8,1.2,0.4],yaw:.pi/4,color:0xcccccc)
        }
        XCTAssertTrue(PhotoAudit.intersectsStructure(piece(0.38,0),wall))
        XCTAssertFalse(PhotoAudit.intersectsStructure(piece(0.46,0),wall))
        XCTAssertFalse(PhotoAudit.intersectsStructure(piece(0.38,1.1),wall))
    }

    func testFittedSupportMustHaveAMatchingBody() {
        func box(_ y:Float,_ height:Float,_ part:Int) -> HomeScene.Block {
            HomeScene.Block(layer:"fixed",kind:nil,component:part,center:[2,y,1],
                            size:[1.8,height,0.6],yaw:0,color:0xf1efe8)
        }
        let body = box(0.45,0.9,1)
        let cap = box(0.92,0.04,1)
        let differentComponent = box(0.92,0.04,2)
        let supports = PhotoAudit.counters(HomeScene(boxes:[body,cap,differentComponent],items:[],triangles:[]))
        XCTAssertEqual(supports.count,1)
        XCTAssertEqual(supports.first?.kind,"countertop")
        XCTAssertEqual(supports.first?.size.y ?? 0,0.94,accuracy:0.001)
    }

    @MainActor func testReviewedModelRoundTrip() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {try? FileManager.default.removeItem(at:root)}
        let studio = Studio(disk:StudioDisk(root:root))
        await studio.open(try fixture("Reviewed.glb"))
        XCTAssertNil(studio.error)
        XCTAssertTrue(studio.supportsOriginal)
        XCTAssertEqual(studio.originals.count,studio.models.filter{$0.layer == "furniture"}.count)
        if let path = ProcessInfo.processInfo.environment["SPATIAL_ARTIFACTS"] {
            await studio.save(.png,to:URL(fileURLWithPath:path).appendingPathComponent("Mac-Reviewed.png"))
            XCTAssertNil(studio.error)
            let renderer = try StudioRenderer(device:XCTUnwrap(MTLCreateSystemDefaultDevice()))
            try renderer.update(studio.visible,refit:true)
            renderer.camera.floor = studio.floorY
            renderer.camera.yaw = -2.55
            renderer.camera.elevation = 0.88
            let image = try renderer.image(size:CGSize(width:2880,height:1800))
            let bitmap = try XCTUnwrap(NSBitmapImageRep(data:XCTUnwrap(image.tiffRepresentation)))
            let png = try XCTUnwrap(bitmap.representation(using:.png,properties:[:]))
            try png.write(to:URL(fileURLWithPath:path).appendingPathComponent("Mac-Reverse.png"))
        }
        let project = root.appendingPathComponent("reviewed.json")
        let count = studio.originals.count
        await studio.save(.project,to:project)
        await studio.open(project)
        XCTAssertNil(studio.error)
        XCTAssertEqual(studio.originals.count,count)
    }
}
