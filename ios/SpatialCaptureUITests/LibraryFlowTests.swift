import XCTest

final class LibraryFlowTests: XCTestCase {
    @MainActor
    func testOfflinePrivacyAndSupportFromEmptyLibrary() {
        checkPrivacy(language:"ko", title:"개인정보 및 지원", heading:"기기에 저장되는 자료")
    }

    @MainActor
    func testEnglishPrivacyAndSupport() {
        checkPrivacy(language:"en", title:"Privacy and Support", heading:"Data on this device")
    }

    @MainActor
    func testAnalyticsRequiresOptInAndValidCampaign() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_GB",
                               "-LibraryUITest", UUID().uuidString, "-AnalyticsUITest"]
        app.launch()
        defer { app.terminate() }
        let actions = app.buttons["library.actions"].firstMatch
        XCTAssertTrue(actions.waitForExistence(timeout: 12))
        actions.tap()
        app.buttons["library.privacy"].firstMatch.tap()
        let toggle = app.switches["analytics.enabled"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 8))
        let code = app.textFields["analytics.code"].firstMatch
        XCTAssertFalse(code.exists)
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5)).tap()
        XCTAssertTrue(code.waitForExistence(timeout: 4))
        code.tap()
        code.typeText("astra")
        app.buttons["analytics.apply"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Campaign code applied."].firstMatch.waitForExistence(timeout: 6))
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        if !toggle.isHittable { app.swipeDown() }
        XCTAssertTrue(toggle.isHittable)
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5)).tap()
        XCTAssertTrue(code.waitForNonExistence(timeout: 4))
    }

    @MainActor
    private func checkPrivacy(language:String, title:String, heading:String) {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(\(language))", "-AppleLocale", language == "ko" ? "ko_KR" : "en_GB", "-LibraryUITest", UUID().uuidString]
        app.launch()
        defer { app.terminate() }
        let actions = app.buttons["library.actions"].firstMatch
        XCTAssertTrue(actions.waitForExistence(timeout: 10))
        actions.tap()
        let help = app.buttons["library.privacy"].firstMatch
        XCTAssertTrue(help.waitForExistence(timeout: 6))
        help.tap()
        XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 6))
        for id in ["privacy.policy", "privacy.support"] {
            XCTAssertTrue(app.descendants(matching: .any)[id].firstMatch.waitForExistence(timeout: 4))
        }
        XCTAssertTrue(app.staticTexts[heading].firstMatch.exists)
        app.buttons["privacy.done"].tap()
        XCTAssertTrue(actions.waitForExistence(timeout: 6))
    }

    @MainActor
    func testCreateReturnRelaunchAndSwitchProjects() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        let namespace = UUID().uuidString
        app.launchArguments = ["-AppleLanguages", "(ko)", "-AppleLocale", "ko_KR", "-LibraryUITest", namespace, "-LegacyProjectFixture"]
        let sampleLayout = "예제 공간"
        let other = "Oak House"

        func snapshot(_ name: String) {
            let attachment = XCTAttachment(screenshot: app.screenshot())
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }

        func button(_ id: String) -> XCUIElement {
            app.buttons.matching(identifier: id).firstMatch
        }

        func tap(_ control: XCUIElement) {
            XCTAssertTrue(control.waitForExistence(timeout: 8), "Missing \(control)")
            // Compact windows may put the last form control below the keyboard.
            if !control.isHittable {
                let form = app.scrollViews.firstMatch
                if form.exists && form.isHittable { form.swipeUp() }
            }
            XCTAssertTrue(control.isHittable, "Not hittable: \(control)")
            control.tap()
        }

        func verifyLibrary(includesNewProject: Bool) {
            XCTAssertTrue(app.navigationBars["내 공간"].waitForExistence(timeout: 8))
            XCTAssertTrue(button("project.open.\(sampleLayout)").waitForExistence(timeout: 8))
            XCTAssertTrue(button("project.add").exists)
            if includesNewProject {
                XCTAssertTrue(button("project.open.\(other)").waitForExistence(timeout: 8))
            } else {
                XCTAssertFalse(button("project.open.\(other)").exists)
            }
            XCTAssertFalse(button("capture.start").exists)
        }

        func verifyDetail(_ name: String) {
            XCTAssertTrue(button("capture.start").waitForExistence(timeout: 8))
            XCTAssertTrue(app.staticTexts[name].firstMatch.waitForExistence(timeout: 5))
        }

        func backToLibrary() {
            // Use the native leading navigation action regardless of system language.
            let back = app.buttons.matching(NSPredicate(
                format: "identifier IN %@ OR label IN %@", ["Back", "BackButton"], ["Back", "뒤로", "내 공간"]
            )).firstMatch
            tap(back)
            verifyLibrary(includesNewProject: true)
        }

        app.launch()
        verifyLibrary(includesNewProject: false)
        snapshot("01 · 내 공간")
        tap(button("project.add"))
        let name = app.textFields.matching(identifier: "project.name").firstMatch
        tap(name)
        name.typeText(other)
        snapshot("02 · 새 공간")
        tap(button("project.create"))
        verifyDetail(other)
        snapshot("03 · 생성한 공간")
        backToLibrary()
        snapshot("04 · 두 프로젝트")

        app.terminate()
        app.launch()
        verifyLibrary(includesNewProject: true)
        tap(button("project.open.\(sampleLayout)"))
        verifyDetail(sampleLayout)
        snapshot("05 · 예제 공간")
        backToLibrary()
        tap(button("project.open.\(other)"))
        verifyDetail(other)
        snapshot("06 · 다시 연 공간")
    }

    #if targetEnvironment(simulator)
    @MainActor
    func testOpenOfflineModelAndReturnToCapture() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(ko)", "-AppleLocale", "ko_KR", "-LibraryUITest", UUID().uuidString, "-LegacyProjectFixture"]
        app.launch()
        func tap(_ id: String) {
            let button = app.buttons[id].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 10), id)
            button.tap()
        }
        tap("project.open.예제 공간")
        tap("model.open")
        let close = app.buttons["model.close"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 10))
        // An unlinked space never implicitly shows a bundled residential model.
        XCTAssertTrue(app.buttons["model.import"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertFalse(app.webViews.firstMatch.exists)
        XCTAssertFalse(app.descendants(matching: .any)["model.failure"].exists)
        tap("model.planner")
        tap("layout.addRoom")
        tap("room.create")
        tap("layout.spaces")
        tap("layout.manage.새 집")
        tap("공간 삭제…")
        let confirmation = app.alerts["이 공간과 배치한 가구를 삭제할까요?"]
        XCTAssertTrue(confirmation.waitForExistence(timeout: 5))
        confirmation.buttons["공간 삭제"].tap()
        XCTAssertTrue(app.buttons["layout.manage.새 집"].firstMatch.waitForNonExistence(timeout: 5))
        tap("panel.close")
        XCTAssertTrue(app.buttons["layout.addRoom"].firstMatch.waitForExistence(timeout: 5))
        close.tap()
        XCTAssertTrue(app.buttons["capture.start"].firstMatch.waitForExistence(timeout: 10))
    }

    @MainActor
    func testDeleteCapturedDataBySpaceAndAcrossLibrary() {
        continueAfterFailure = false
        let app = XCUIApplication()
        // Always use an isolated, ephemeral store with synthetic simulator-only photos.
        app.launchArguments = ["-AppleLanguages", "(ko)", "-AppleLocale", "ko_KR", "-LibraryUITest", UUID().uuidString, "-LegacyProjectFixture", "-CapturePreview"]

        func tap(_ id: String) {
            let button = app.buttons[id].firstMatch
            XCTAssertTrue(button.exists || button.waitForExistence(timeout: 8), id)
            if !button.isHittable {
                let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: button)
                XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 5), .completed, id)
            }
            button.tap()
        }
        func back() {
            let button = app.buttons.matching(NSPredicate(
                format: "identifier IN %@ OR label IN %@", ["Back", "BackButton"], ["Back", "뒤로", "내 공간", "촬영 준비"]
            )).firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 5))
            button.tap()
        }
        func verifyCount(_ name: String, _ shots: Int) {
            let card = app.buttons["project.open." + name].firstMatch
            let settled = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "label CONTAINS %@", "\(shots)장"), object: card)
            XCTAssertEqual(XCTWaiter.wait(for: [settled], timeout: 6), .completed, name)
        }
        func review(_ target: String, _ count: Int) {
            let name = app.staticTexts["deletion.scope"].firstMatch
            XCTAssertTrue(name.waitForExistence(timeout: 6))
            XCTAssertEqual(name.label, target)
            let shots = app.descendants(matching: .any)["deletion.shots"].firstMatch
            XCTAssertEqual(shots.value as? String, "\(count)장")
            let button = app.buttons["deletion.request"].firstMatch
            if count == 4 {
                let image = XCTAttachment(screenshot: app.screenshot())
                image.name = "deletion-preview"
                image.lifetime = .keepAlways
                add(image)
            }
            if !button.isHittable { app.swipeUp() }
            tap("deletion.request")
            XCTAssertTrue(app.alerts["촬영 데이터를 삭제할까요?"].waitForExistence(timeout: 5))
            XCTAssertTrue(app.alerts.buttons["영구 삭제"].exists)
        }
        func openAll() {
            tap("library.actions")
            tap("모든 공간의 촬영 데이터 삭제")
        }
        func confirm() {
            app.alerts.buttons["영구 삭제"].tap()
            XCTAssertTrue(app.buttons["deletion.cancel"].firstMatch.waitForNonExistence(timeout: 8))
        }

        func record() {
            tap("capture.start")
            tap("capture.done")
            XCTAssertTrue(app.buttons["거실 사진"].firstMatch.waitForExistence(timeout: 8))
            back()
            XCTAssertTrue(app.buttons["capture.start"].firstMatch.waitForExistence(timeout: 5))
            back()
            XCTAssertTrue(app.navigationBars["내 공간"].waitForExistence(timeout: 5))
        }

        app.launch()
        tap("project.open.예제 공간")
        record()
        tap("project.add")
        let field = app.textFields["project.name"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("Oak")
        tap("project.create")
        record()
        verifyCount("예제 공간", 2)
        verifyCount("Oak", 2)

        openAll()
        review("모든 공간", 4)
        app.alerts.buttons["취소"].tap()
        tap("deletion.cancel")
        verifyCount("예제 공간", 2)
        verifyCount("Oak", 2)

        tap("project.open.Oak")
        tap("project.actions")
        tap("이 공간의 촬영 데이터 삭제")
        review("Oak", 2)
        app.alerts.buttons["취소"].tap()
        tap("deletion.cancel")
        back()
        tap("project.manage.Oak")
        tap("촬영 데이터만 삭제")
        review("Oak", 2)
        confirm()
        tap("project.open.Oak")
        XCTAssertEqual(app.buttons["capture.start"].firstMatch.label, "촬영 시작")
        back()
        verifyCount("예제 공간", 2)
        verifyCount("Oak", 0)

        openAll()
        review("모든 공간", 2)
        confirm()
        app.terminate()
        app.launch()
        verifyCount("예제 공간", 0)
        verifyCount("Oak", 0)
        openAll()
        XCTAssertTrue(app.staticTexts["삭제할 촬영 데이터가 없어요"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["deletion.request"].exists)
    }

    @MainActor
    func testContinuousScanOverlayLensesAndReviewWithoutCamera() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(ko)", "-AppleLocale", "ko_KR", "-LibraryUITest", UUID().uuidString, "-LegacyProjectFixture", "-CapturePreview"]
        app.launch()
        func tap(_ id: String) {
            let control = app.buttons[id].firstMatch
            XCTAssertTrue(control.exists || control.waitForExistence(timeout: 8), id)
            if !control.isHittable && id == "침실" {
                app.buttons["거실"].firstMatch.swipeUp()
            }
            if !control.isHittable {
                let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: control)
                XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 4), .completed, id)
            }
            control.tap()
        }
        func save(_ name: String) {
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = name
            shot.lifetime = .keepAlways
            add(shot)
        }
        func exists(_ id: String) -> Bool {
            app.descendants(matching: .any).matching(identifier: id).firstMatch.waitForExistence(timeout: 4)
        }
        tap("project.open.예제 공간")
        XCTAssertTrue(app.buttons["capture.start"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["시작 공간"].exists)
        tap("capture.start")
        XCTAssertTrue(exists("capture.coverage"))
        XCTAssertTrue(exists("capture.room"))
        XCTAssertFalse(app.buttons["현재 공간"].exists)
        let map = app.buttons["capture.map"].firstMatch
        XCTAssertTrue(map.waitForExistence(timeout: 5))
        XCTAssertEqual(map.value as? String, "축소")
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@ OR label CONTAINS %@", "%", "시점")).firstMatch.exists)
        save("scan-1x")
        tap("capture.map")
        XCTAssertEqual(map.value as? String, "확대")
        save("scan-map")
        XCTAssertFalse(app.segmentedControls["capture.map.mode"].exists)
        XCTAssertEqual(map.label, "실시간 미니맵")
        tap("capture.map")
        XCTAssertEqual(map.value as? String, "축소")
        tap("capture.zoom.2×")
        XCTAssertTrue(app.buttons["capture.zoom.2×"].isSelected)
        save("scan-2x")
        tap("capture.overlay")
        XCTAssertFalse(app.descendants(matching: .any)["capture.coverage"].exists)
        XCTAssertTrue(map.exists)
        save("scan-clean")
        tap("capture.overlay")
        tap("capture.zoom.0.5×")
        XCTAssertTrue(exists("capture.supplemental"))
        // A supplemental lens has no tracked pose. The public example has no plan.
        XCTAssertTrue(map.waitForNonExistence(timeout: 4))
        XCTAssertFalse(app.descendants(matching: .any)["capture.coverage"].exists)
        save("scan-ultra")
        tap("capture.zoom.1×")
        XCTAssertTrue(map.waitForExistence(timeout: 4))
        XCTAssertEqual(map.label, "실시간 미니맵")
        XCTAssertTrue(exists("capture.coverage"))
        tap("capture.auto")
        XCTAssertEqual(app.buttons["capture.auto"].value as? String, "끔")
        tap("capture.pause")
        XCTAssertTrue(exists("capture.notice"))
        tap("capture.pause")
        XCTAssertTrue(exists("capture.coverage"))
        tap("capture.done")
        XCTAssertTrue(app.navigationBars["촬영 검토"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["거실 사진"].firstMatch.waitForExistence(timeout: 5))
        tap("거실 사진")
        save("scan-edit")
        tap("review.room")
        save("scan-choices")
        tap("침실")
        XCTAssertTrue(app.buttons["침실 사진"].firstMatch.waitForExistence(timeout: 5))
        save("scan-review")
    }
    #endif
}
