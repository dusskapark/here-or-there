import XCTest
@testable import SpatialCaptureMac

final class AIConnectionFlowTests: XCTestCase {
    func testLaunchChoicesAreIndependentOfCurrentAccess() {
        for previous in [false,true] {
            XCTAssertEqual(ServerLaunch.remember.desired(previous:previous),previous)
            XCTAssertTrue(ServerLaunch.start.desired(previous:previous))
            XCTAssertFalse(ServerLaunch.stop.desired(previous:previous))
        }
    }

    @MainActor func testSettingsReopenAndStatusDoNotClaimLiveConnection() throws {
        let key = UUID().uuidString
        let prefs = try XCTUnwrap(UserDefaults(suiteName:key))
        defer {prefs.removePersistentDomain(forName:key)}
        let first = AIControl(preferences:prefs)
        XCTAssertEqual(first.launchMode,.remember)
        first.launchMode = .stop
        first.stopAtQuit = true
        first.preferredHost = .claude
        let second = AIControl(preferences:prefs)
        XCTAssertEqual(second.launchMode,.stop)
        XCTAssertEqual(second.preferredHost,.claude)
        XCTAssertTrue(second.stopAtQuit)
        XCTAssertFalse(second.live(.codex))
        XCTAssertFalse(second.live(.claude))
        XCTAssertTrue(PluginHost.codex.recognizes("ChatGPT"))
        XCTAssertTrue(PluginHost.claude.recognizes("Claude"))
        XCTAssertFalse(PluginHost.claude.recognizes("MCP"))
    }

    func testBundledLocalExampleWithoutServer() throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource:"LivingRoom",withExtension:"glb"))
        let data = try Data(contentsOf:url)
        let parts = try SceneGeometry.loadGLB(data)
        XCTAssertTrue(parts.contains { $0.layer == "furniture" })
        XCTAssertTrue(parts.contains { $0.layer == "base" })
        XCTAssertNil(data.range(of:Data("SampleLayout".utf8)))
    }
}

extension AIConnectionFlowTests {
    @MainActor func testSettingsKeepCurrentWorkAndClientSeparate() {
        let studio = Studio()
        let ai = studio.ai
        let client = ai.preferredHost
        studio.panel = .assistant
        studio.aiAction = .mirror
        studio.inspectedHost = client == .codex ? .claude : .codex
        XCTAssertEqual(StudioSettingsPage.licenses.path, [.about, .licenses])
        XCTAssertEqual(StudioSettingsPage.privacy.path, [.about, .privacy])
        XCTAssertEqual(StudioSettingsPage.data.path, [.about, .data])
        for page in [StudioSettingsPage.plugins, .diagnostics, .about, .privacy, .licenses] {
            studio.settingsPath = page.path
            XCTAssertEqual(studio.panel, .assistant)
            XCTAssertEqual(studio.aiAction, .mirror)
            XCTAssertNil(studio.sheet)
            XCTAssertTrue(studio.ai === ai)
            XCTAssertEqual(studio.ai.preferredHost, client)
        }
    }

    @MainActor func testOfflineSettingsDocumentsAreBundled() throws {
        let policy = try XCTUnwrap(PrivacyPolicyDocument.policy)
        XCTAssertTrue(policy.contains(L10n.language == "ko" ? "개인정보 처리방침" : "Privacy Policy"))
        XCTAssertTrue(policy.contains(L10n.language == "ko" ? "외부 AI 연결 중지" : "Stop external AI connections"))
        let notices = OpenSourceNotice.all
        XCTAssertEqual(Set(notices.map(\.id)).count, notices.count)
        let names = Set(notices.flatMap { $0.packages.map(\.name) })
        XCTAssertTrue(names.isSuperset(of: ["ZIPFoundation", "Firebase Apple SDK"]))
        XCTAssertTrue(names.isDisjoint(with: ["react", "three", "@modelcontextprotocol/ext-apps"]))
        for item in notices {
            XCTAssertFalse(item.packages.isEmpty)
            XCTAssertTrue(item.text.localizedCaseInsensitiveContains("copyright"), item.title)
            XCTAssertTrue(item.packages.allSatisfy { !$0.version.isEmpty && !$0.license.isEmpty })
        }
    }
}
