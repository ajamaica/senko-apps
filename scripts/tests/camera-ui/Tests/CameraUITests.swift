import XCTest
final class CameraUITests: XCTestCase {
    @MainActor func testLibraryOCRAndDraft() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        XCTAssertTrue(app.buttons["Choose a photo"].waitForExistence(timeout: 10))
        app.buttons["Choose a photo"].tap()
        sleep(2)
        let photo = app.images.matching(NSPredicate(format: "label BEGINSWITH 'Photo'")).firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 5))
        photo.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["Read"].waitForExistence(timeout: 10))
        app.buttons["Read"].tap()
        let text = app.descendants(matching: .any).matching(identifier: "camera.recognizedText").firstMatch
        XCTAssertTrue(text.waitForExistence(timeout: 10))
        let ready = NSPredicate(format: "value CONTAINS 'CERAMICS'")
        expectation(for: ready, evaluatedWith: text)
        waitForExpectations(timeout: 30)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Camera OCR review"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        app.buttons["Translate"].tap()
        let language = app.textFields["camera.translationLanguage"]
        XCTAssertTrue(language.waitForExistence(timeout: 5))
        language.tap()
        language.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: (language.value as? String ?? "").count) + "Spanish")
        app.buttons["camera.usePhoto"].tap()
        let result = app.staticTexts["draft.result"]
        XCTAssertTrue(result.waitForExistence(timeout: 10))
        XCTAssertTrue(result.label.contains("CERAMICS"))
        XCTAssertTrue(result.label.contains("into Spanish"))
        XCTAssertTrue(result.label.contains("ATTACHMENT_EXISTS=true"))
    }
    @MainActor func testPhotoRulerAndDraft() throws {
        let app = XCUIApplication()
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        XCTAssertTrue(app.buttons["Choose a photo"].waitForExistence(timeout: 10))
        app.buttons["Choose a photo"].tap()
        let photo = app.images.matching(NSPredicate(format: "label BEGINSWITH 'Photo'")).firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 10))
        photo.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["camera.usePhoto"].waitForExistence(timeout: 10))
        app.buttons["Measure"].tap()
        let ruler = app.descendants(matching: .any).matching(identifier: "camera.ruler").firstMatch
        XCTAssertTrue(ruler.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["camera.usePhoto"].isEnabled)
        for point in [CGVector(dx: 0.1, dy: 0.3), CGVector(dx: 0.3, dy: 0.3), CGVector(dx: 0.1, dy: 0.7), CGVector(dx: 0.5, dy: 0.7)] {
            ruler.coordinate(withNormalizedOffset: point).tap()
        }
        let reference = app.textFields["camera.referenceLength"]
        reference.tap()
        reference.typeText("10")
        let result = app.staticTexts["camera.measurementResult"]
        XCTAssertTrue(result.waitForExistence(timeout: 5))
        XCTAssertTrue(result.label.contains("20.0"), result.label)
        app.buttons["camera.usePhoto"].tap()
        let draft = app.staticTexts["draft.result"]
        XCTAssertTrue(draft.waitForExistence(timeout: 10))
        XCTAssertTrue(draft.label.contains("20.0 cm"), draft.label)
        XCTAssertTrue(draft.label.contains("ATTACHMENT_EXISTS=true"))
    }

}
