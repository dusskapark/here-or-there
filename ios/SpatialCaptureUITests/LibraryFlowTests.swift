import XCTest

final class LibraryFlowTests: XCTestCase {
    @MainActor
    func testOfflinePrivacyAndSupportFromEmptyLibrary() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-LibraryUITest", UUID().uuidString]
        app.launch()
        defer { app.terminate() }
        let actions = app.buttons["library.actions"].firstMatch
        XCTAssertTrue(actions.waitForExistence(timeout: 10))
        actions.tap()
        let help = app.buttons["library.privacy"].firstMatch
        XCTAssertTrue(help.waitForExistence(timeout: 6))
        help.tap()
        XCTAssertTrue(app.navigationBars["개인정보 및 지원"].waitForExistence(timeout: 6))
        for id in ["privacy.policy", "privacy.support"] {
            XCTAssertTrue(app.descendants(matching: .any)[id].firstMatch.waitForExistence(timeout: 4))
        }
        XCTAssertTrue(app.staticTexts["기기에 저장되는 자료"].firstMatch.exists)
        app.buttons["privacy.done"].tap()
        XCTAssertTrue(actions.waitForExistence(timeout: 6))
    }
}
