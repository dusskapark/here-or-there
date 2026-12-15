import XCTest
@testable import SpatialCaptureMac

@MainActor final class UsageAnalyticsTests: XCTestCase {
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var record: URL { directory.appendingPathComponent("UsageAnalytics/consent.json") }
    private let link = URL(string:"hereorthere://campaign?utm_source=chatgpt&utm_medium=plugin&utm_campaign=astra&utm_content=ignored")!

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath:directory.path) {
            try FileManager.default.removeItem(at:directory)
        }
    }

    private final class Clock: @unchecked Sendable {
        private let lock = NSLock()
        private var stamp: Int64 = 1_780_000_000
        func time() -> Int64 { lock.withLock { stamp } }
        func advance(_ seconds: Int64) { lock.withLock { stamp += seconds } }
    }
    private let clock = Clock()

    private struct Message {
        let event: UsageAnalytics.Event
        let params: [String:String]
    }
    private var messages: [Message] = []
    private var resets = 0

    private func engine(configured: Bool = true, production: Bool = true, codes: String = "",
                        build: String = "5-1", helper: Bool = false,
                        verify: @escaping @Sendable () async -> Bool = { true }) -> UsageAnalytics.Engine {
        let clock = clock
        let service = UsageAnalytics.Engine(root:directory, configured:configured, production:production,
                                             version:"1.1",extraCodes:codes,build:build,helper:helper,
                                             now:{clock.time()},verify:verify)
        service.setSink({ [weak self] event,params in
            self?.messages.append(Message(event:event,params:params))
        },revoke:{ [weak self] in self?.resets += 1 })
        return service
    }

    private func stored() throws -> [String:Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with:Data(contentsOf:record)) as? [String:Any])
    }

    private func activate(_ service: UsageAnalytics.Engine) async throws {
        XCTAssertTrue(service.setEnabled(true))
        for _ in 0..<100 {
            if try stored()["verifiedBuild"] as? String == "5-1" { return }
            try await Task.sleep(for:.milliseconds(10))
        }
        XCTFail("Consent did not authorise this installation")
    }

    private func waitForMessages(_ count: Int) async throws {
        for _ in 0..<100 where messages.count < count { try await Task.sleep(for:.milliseconds(10)) }
        XCTAssertEqual(messages.count,count)
    }

    func testOffByDefaultRecognisesLinksWithoutStoringAnything() async throws {
        let service = engine()
        XCTAssertFalse(service.isEnabled)
        XCTAssertTrue(service.acceptCampaign(link))
        XCTAssertFalse(service.applyCode("astra"))
        #if DEBUG
        XCTAssertTrue(service.acceptCampaign(URL(string:"hereorthere-debug://campaign?code=astra")!))
        #endif
        XCTAssertTrue(service.acceptCampaign(URL(string:"https://hot.metadata.co.kr/campaign?code=astra")!))
        for url in ["https://example.org/campaign?code=astra","file:///tmp/campaign","hereorthere://space",
                    "https://hot.metadata.co.kr@other.example/campaign?code=astra","http://hot.metadata.co.kr/campaign"] {
            XCTAssertFalse(service.acceptCampaign(URL(string:url)!))
        }
        service.track(.appOpen)
        XCTAssertFalse(FileManager.default.fileExists(atPath:directory.path))
        try await activate(service)
        XCTAssertTrue(messages.isEmpty)
        service.track(.appOpen)
        try await waitForMessages(1)
        XCTAssertEqual(messages.first?.params,["hot_delivery":"live","hot_client":"native",
            "hot_version":"1.1","hot_surface":"app","hot_platform":"macos"])
    }

    func testMCPUsesOnlyVerifiedAppGrantAndNeverRunsSDKOrStoreKit() async throws {
        let service = engine()
        let helper = engine(helper:true,verify:{ XCTFail("StoreKit requested by a helper"); return false })
        XCTAssertFalse(helper.setEnabled(true))
        try await activate(service)
        XCTAssertTrue(service.acceptCampaign(link))
        try await waitForMessages(1)
        clock.advance(2*86400)
        helper.track(.mcpCreateFurniture,host:"OpenCode Desktop /private/path?address=secret")
        helper.track(.layoutSaved)
        helper.flush()
        XCTAssertFalse(helper.applyCode("launch"))
        XCTAssertEqual(messages.count,1)
        XCTAssertFalse(try String(contentsOf:record,encoding:.utf8).contains("secret"))
        service.flush()
        service.flush()
        try await waitForMessages(2)
        XCTAssertEqual(messages.last?.event,.mcpCreateFurniture)
        XCTAssertEqual(messages.last?.params,["hot_client":"opencode","hot_surface":"mcp","hot_delivery":"queued",
            "hot_version":"1.1","hot_platform":"macos","hot_campaign":"astra","hot_source":"chatgpt","hot_medium":"plugin"])
        XCTAssertTrue(try XCTUnwrap(stored()["pending"] as? [Any]).isEmpty)
    }

    func testRevocationDropsQueueCampaignAndResetsSDK() async throws {
        let service = engine(), helper = engine(helper:true)
        try await activate(service)
        XCTAssertTrue(service.applyCode("astra"))
        try await waitForMessages(1)
        helper.track(.mcpConnected,host:"Claude")
        XCTAssertTrue(service.setEnabled(false))
        XCTAssertEqual(resets,1)
        XCTAssertFalse(FileManager.default.fileExists(atPath:record.path))
        XCTAssertFalse(helper.isEnabled)
        helper.track(.mcpSelectCapture,host:"Codex")
        try await activate(service)
        helper.track(.mcpPreviewModel,host:"Unlisted Agent /private/path")
        service.flush()
        try await waitForMessages(2)
        XCTAssertNil(messages.last?.params["hot_campaign"])
        XCTAssertEqual(messages.last?.params["hot_client"],"other")
    }

    func testBlockedBuildOrMissingConfigurationCannotPublish() async throws {
        XCTAssertFalse(engine(configured:false).setEnabled(true))
        let sandbox = engine(verify:{false}), debug = engine(production:false)
        XCTAssertTrue(sandbox.setEnabled(true))
        sandbox.track(.appOpen)
        debug.track(.appOpen)
        engine(helper:true).track(.mcpConnected,host:"Claude")
        try await Task.sleep(for:.milliseconds(50))
        XCTAssertTrue(messages.isEmpty)
        XCTAssertNil(try stored()["verifiedBuild"])
        XCTAssertTrue(try XCTUnwrap(stored()["pending"] as? [Any]).isEmpty)
    }

    func testOtherBuildAndInternalClientsExcluded() async throws {
        let app = engine(), helper = engine(helper:true)
        try await activate(app)
        for name in ["Mac","here-or-there-studio","here-or-there-probe","furniture-test"] {
            helper.track(.mcpConnected,host:name)
        }
        engine(build:"5-2",helper:true).track(.mcpConnected,host:"Codex")
        engine(production:false,helper:true).track(.mcpConnected,host:"Codex")
        XCTAssertTrue(try XCTUnwrap(stored()["pending"] as? [Any]).isEmpty)
    }

    func testPendingEventCannotSurviveRevocationAndRegrant() async throws {
        let service = engine(verify:{
            try? await Task.sleep(for:.milliseconds(80))
            return true
        })
        XCTAssertTrue(service.setEnabled(true))
        service.track(.captureStarted)
        try await Task.sleep(for:.milliseconds(20))
        XCTAssertTrue(service.setEnabled(false))
        try await activate(service)
        XCTAssertTrue(messages.isEmpty)
    }

    func testAllowlistedCampaignAndManualEntryExpireAfterThirtyDays() async throws {
        let service = engine(codes:"dec_launch")
        try await activate(service)
        for query in ["code=home123","utm_campaign=name%40example.org","utm_campaign=astra&code=launch",
                      "code=astra&utm_source=alice","code=astra&utm_medium=home-photo","utm_term=ignored"] {
            XCTAssertTrue(service.acceptCampaign(URL(string:"hereorthere://campaign?"+query)!))
        }
        XCTAssertFalse(service.applyCode("astra&utm_source=chatgpt"))
        XCTAssertFalse(service.applyCode("unknown"))
        service.track(.layoutSaved)
        try await waitForMessages(1)
        XCTAssertNil(messages.first?.params["hot_campaign"])
        XCTAssertTrue(service.applyCode(" DEC_LAUNCH "))
        try await waitForMessages(2)
        XCTAssertEqual(messages.last?.event,.campaignOpen)
        XCTAssertEqual(messages.last?.params["hot_campaign"],"dec_launch")
        XCTAssertEqual(messages.last?.params["hot_source"],"direct")
        clock.advance(30*86400)
        service.track(.furnitureAdded)
        try await waitForMessages(3)
        XCTAssertNil(messages.last?.params["hot_campaign"])
    }

    func testQueueBoundedAtHundredAndExpiresAfterSevenDays() async throws {
        let app = engine(), helper = engine(helper:true)
        try await activate(app)
        helper.track(.mcpSelectCapture,host:"Codex")
        for _ in 0..<100 { helper.track(.mcpPreviewModel,host:"ChatGPT") }
        XCTAssertEqual(try XCTUnwrap(stored()["pending"] as? [Any]).count,100)
        app.flush()
        try await waitForMessages(100)
        XCTAssertTrue(messages.allSatisfy { $0.event == .mcpPreviewModel })
        helper.track(.mcpConnected,host:"Claude")
        clock.advance(7*86400)
        app.flush()
        try await Task.sleep(for:.milliseconds(30))
        XCTAssertTrue(try XCTUnwrap(stored()["pending"] as? [Any]).isEmpty)
        XCTAssertEqual(messages.count,100)
    }

    func testStoredQueueIsRevalidatedOnNextLaunch() async throws {
        let app = engine(), helper = engine(helper:true)
        try await activate(app)
        helper.track(.mcpPreviewModel,host:"Codex")
        var grant = try stored()
        var queue = try XCTUnwrap(grant["pending"] as? [[String:Any]])
        let first = try XCTUnwrap(queue.first)
        for invalid in [["host":"private address"],["event":"hot_app_open"],["event":"other"],
                        ["campaign":["source":"chatgpt","code":"secret","medium":"plugin"]]] as [[String:Any]] {
            queue.append(first.merging(invalid) { _,new in new })
        }
        grant["pending"] = queue
        try JSONSerialization.data(withJSONObject:grant).write(to:record)
        let relaunched = engine()
        relaunched.flush()
        try await waitForMessages(1)
        XCTAssertEqual(messages.first?.params["hot_client"],"codex")
        XCTAssertEqual(messages.first?.event,.mcpPreviewModel)
        try Data("{}".utf8).write(to:record)
        XCTAssertFalse(relaunched.isEnabled)
        XCTAssertTrue(relaunched.setEnabled(false))
    }
}
