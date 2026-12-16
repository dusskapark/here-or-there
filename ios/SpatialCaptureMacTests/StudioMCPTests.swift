import XCTest
@testable import SpatialCaptureMac

final class StudioMCPTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory:true)

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at:root, withIntermediateDirectories:false)
    }

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath:root.path) {
            try FileManager.default.removeItem(at:root)
        }
    }

    @MainActor
    func testBundledHelperCreatesOneSampleInsideIsolatedRoot() async throws {
        let client = StudioMCP(testRoot:root)
        defer { client.stop() }
        await client.start()
        XCTAssertTrue(client.running, client.problem ?? "Helper did not start")
        XCTAssertFalse(client.busy)
        await client.start()
        let id = try await client.sample()
        let file = root.appendingPathComponent("Models/\(id.uuidString)/model.glb")
        XCTAssertEqual(try Data(contentsOf:file).prefix(4), Data("glTF".utf8))
        let again = try await client.sample()
        XCTAssertEqual(id, again)
        let jobs = try LocalModelJob.list(in: root.appendingPathComponent("Models"))
        let sample = try XCTUnwrap(jobs.first { $0.id == id })
        XCTAssertFalse(FileManager.default.fileExists(atPath: sample.folder.appendingPathComponent("Preview.html").path))
        XCTAssertFalse(try SceneGeometry.loadGLB(Data(contentsOf:sample.model)).isEmpty)
        XCTAssertTrue(client.running)
        client.stop()
        client.stop()
        XCTAssertFalse(client.busy || client.running)
        await client.start()
        let reopened = try await client.sample()
        XCTAssertEqual(reopened, id)
        XCTAssertNil(client.problem)
    }

    // The fixtures run without extra subprocesses and only read from the
    // client's pipe. Stopping the client releases even the timeout fixtures.
    private func fixture(_ script: String) throws -> URL {
        let url = root.appendingPathComponent(UUID().uuidString)
        let source = """
        #!/bin/sh
        [ "$1" = "--studio" ] || exit 10
        [ -n "$HERE_OR_THERE_TEST_ROOT" ] || exit 11
        IFS= read -r hello || exit 12
        case "$hello" in *here-or-there-studio*) ;; *) exit 13 ;; esac
        \(script)

        """
        try Data(source.utf8).write(to:url)
        try FileManager.default.setAttributes([.posixPermissions:0o700],ofItemAtPath:url.path)
        return url
    }

    private var initialized: String {
        #"""
        printf '%s' '{"jsonrpc":"2.0","id":1,"result":'
        printf '%s\r\n' '{"protocolVersion":"2025-11-25","serverInfo":{"name":"here-or-there"},"capabilities":{"tools":{}}}}'
        IFS= read -r note || exit 14
        case "$note" in *initialized*) ;; *) exit 15 ;; esac
        IFS= read -r tools || exit 16
        case "$tools" in *list*) ;; *) exit 17 ;; esac
        """#
    }

    private var ready: String {
        initialized + "\n" + #"""
        printf '%s\n' '{"jsonrpc":"2.0","method":"notifications/message","params":{}}'
        printf '%s\n' '{"jsonrpc":"2.0","id":2,"result":{"tools":[{"name":"get_project"}]}}'
        """#
    }

    @MainActor
    func testLaunchFailureTimeoutBadFramesAndMissingTool() async throws {
        let cases = [
            "exit 42",
            "printf '{invalid json}\\n'",
            "printf 'partial response'",
            #"printf '%s\n' '{"jsonrpc":"2.0","id":2,"result":{}}'"#,
            "while IFS= read -r request; do :; done",
            initialized + "\n" + #"printf '%s\n' '{"jsonrpc":"2.0","id":2,"result":{"tools":[]}}'"#
        ]
        let urls = try cases.map(fixture) + [root.appendingPathComponent("missing")]
        for url in urls {
            let client = StudioMCP(helper:url,testRoot:root,timeout:0.45)
            await client.start()
            XCTAssertFalse(client.running || client.busy)
            XCTAssertNotNil(client.problem)
            client.stop()
            XCTAssertNil(client.problem)
        }
    }

    @MainActor
    func testToolFailureIsRecoverableAndMalformedSampleEndsSession() async throws {
        let script = ready + "\n" + #"""
        IFS= read -r sample || exit 18
        case "$sample" in *studio/check*) ;; *) exit 19 ;; esac
        printf '%s\n' '{"jsonrpc":"2.0","id":3,"result":{"isError":true}}'
        IFS= read -r sample || exit 20
        printf '%s\n' '{"jsonrpc":"2.0","id":4,"result":{"structuredContent":{"model_id":"broken"}}}'
        """#
        let client = StudioMCP(helper:try fixture(script),testRoot:root,timeout:1)
        defer { client.stop() }
        await client.start()
        XCTAssertTrue(client.running)
        do { _ = try await client.sample(); XCTFail("Expected a tool error") } catch {}
        XCTAssertTrue(client.running)
        XCTAssertFalse(client.busy)
        XCTAssertNotNil(client.problem)
        do { _ = try await client.sample(); XCTFail("Expected malformed data") } catch {}
        XCTAssertFalse(client.running || client.busy)
        XCTAssertNotNil(client.problem)
    }

    @MainActor
    func testStopInFlightAndImmediateRestartDoesNotReviveOldSession() async throws {
        let script = ready + "\nwhile IFS= read -r request; do :; done"
        let client = StudioMCP(helper:try fixture(script),testRoot:root,timeout:2)
        defer { client.stop() }
        await client.start()
        let pending = Task { try await client.sample() }
        for _ in 0..<50 where !client.busy { try await Task.sleep(for:.milliseconds(10)) }
        XCTAssertTrue(client.busy)
        client.stop()
        await client.start()
        do { _ = try await pending.value; XCTFail("Stop should cancel the sample") }
        catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertTrue(client.running)
        XCTAssertFalse(client.busy)
        XCTAssertNil(client.problem)
    }

    @MainActor
    func testIdleEOFInvalidatesReadyState() async throws {
        let client = StudioMCP(helper:try fixture(ready + "\nexit 0"),testRoot:root,timeout:1)
        defer { client.stop() }
        await client.start()
        for _ in 0..<100 where client.problem == nil { try await Task.sleep(for:.milliseconds(10)) }
        XCTAssertNotNil(client.problem)
        XCTAssertFalse(client.running || client.busy)
    }
}
