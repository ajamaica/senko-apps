import XCTest

/// Add scripts/tests/camera-ui/flyer.jpg as the newest photo on a dedicated simulator.
/// Run this class with TEST_RUNNER_SENKO_CAMERA_REVIEW=1 before the xcodebuild command.
@MainActor
final class SenkoCameraReviewUITests: XCTestCase {
    private func capture(_ name: String, _ app: XCUIApplication) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func openReview() throws -> XCUIApplication {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SENKO_CAMERA_REVIEW"] == "1",
                          "Requires a simulator seeded with the camera test flyer")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3", "-permissionWelcomeCompletedV2", "YES"]
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        let camera = app.buttons["home.camera"]
        XCTAssertTrue(camera.waitForExistence(timeout: 30))
        camera.tap()
        let picker = app.buttons["Choose a photo"].firstMatch
        XCTAssertTrue(picker.waitForExistence(timeout: 10))
        picker.tap()
        let photo = app.images.matching(NSPredicate(format: "label BEGINSWITH 'Photo'")).firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 25))
        photo.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["camera.usePhoto"].waitForExistence(timeout: 15))
        return app
    }

    func testQuestionKeepsThePhotoAndActionVisible() throws {
        let app = try openReview()
        let field = app.descendants(matching: .any).matching(identifier: "camera.question").firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        capture("portrait", app)
        field.tap()
        field.typeText("How often should I water it?")
        XCTAssertTrue(app.buttons["camera.usePhoto"].isHittable)
        XCTAssertTrue(app.buttons["camera.retake"].isHittable)
        capture("typing", app)
        app.buttons["Dismiss keyboard"].tap()
        app.buttons["camera.expand"].tap()
        capture("prompts", app)
        app.buttons["camera.mode.read"].tap()
        app.buttons["camera.mode.ask"].tap()
        XCTAssertEqual(field.value as? String, "How often should I water it?")
    }

    func testReviewEditsReachTheChatDraft() throws {
        let app = try openReview()
        capture("ask", app)
        app.buttons["camera.full"].tap()
        XCTAssertTrue(app.buttons["camera.full.close"].waitForExistence(timeout: 5))
        app.buttons["camera.full.close"].tap()
        app.buttons["What is this?"].firstMatch.tap()
        app.buttons["camera.mode.read"].tap()
        let source = app.staticTexts["camera.source"]
        XCTAssertTrue(source.waitForExistence(timeout: 20))
        XCTAssertTrue(source.label.contains("CERAMICS"), source.label)
        capture("read", app)
        app.buttons["camera.editText"].tap()
        let editor = app.textViews["camera.recognizedText"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        editor.tap()
        editor.typeText("Updated: ")
        app.buttons["camera.saveEdit"].tap()
        XCTAssertTrue(source.waitForExistence(timeout: 5))
        XCTAssertTrue(source.label.contains("Updated:"))
        app.buttons["camera.mode.translate"].tap()
        let language = app.descendants(matching: .any).matching(identifier: "camera.translationLanguage").firstMatch
        XCTAssertTrue(language.waitForExistence(timeout: 5))
        capture("translate", app)
        app.buttons["camera.expand"].tap()
        capture("expanded", app)
        app.buttons["camera.usePhoto"].tap()
        let draft = app.textViews.firstMatch
        XCTAssertTrue(draft.waitForExistence(timeout: 15))
        let text = try XCTUnwrap(draft.value as? String)
        XCTAssertTrue(text.contains("Updated:"))
        XCTAssertTrue(text.contains("What is this?"))
        XCTAssertTrue(text.contains("Translate the text"))
    }

    func testReferenceMeasurement() throws {
        let app = try openReview()
        app.buttons["camera.mode.measure"].tap()
        let ruler = app.descendants(matching: .any).matching(identifier: "camera.ruler").firstMatch
        XCTAssertTrue(ruler.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["camera.usePhoto"].isEnabled)
        let originalBounds = ruler.frame
        for point in [CGVector(dx: 0.1, dy: 0.3), CGVector(dx: 0.3, dy: 0.3),
                      CGVector(dx: 0.1, dy: 0.7), CGVector(dx: 0.5, dy: 0.7)] {
            XCTAssertEqual(ruler.frame, originalBounds, "The photo must stay put between reference and object marks")
            ruler.coordinate(withNormalizedOffset: point).tap()
        }
        let reference = app.textFields["camera.referenceLength"]
        reference.tap()
        reference.typeText("10")
        capture("reference", app)
        if app.buttons["Dismiss keyboard"].exists { app.buttons["Dismiss keyboard"].tap() }
        let result = app.staticTexts["camera.measurementResult"]
        XCTAssertTrue(result.waitForExistence(timeout: 5))
        XCTAssertTrue(result.label.contains("20.0 cm"), result.label)
        capture("measure", app)
        XCTAssertTrue(app.buttons["camera.usePhoto"].isEnabled)
        app.buttons["camera.expand"].tap()
        XCTAssertTrue(result.label.contains("20.0 cm"))
        app.buttons["camera.expand"].tap()
        app.buttons["camera.retake"].tap()
        XCTAssertTrue(app.buttons["camera.close"].waitForExistence(timeout: 5))
    }
}
