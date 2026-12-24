import XCTest

@MainActor
final class SenkoWatchUITests: XCTestCase {
    func testPairedPhoneAcceptsTask() throws {
        let app = XCUIApplication()
        app.launch()
        let connectedTask = app.buttons["Add an event"]
        for _ in 0..<5 where !connectedTask.isHittable { app.swipeUp() }
        guard connectedTask.waitForExistence(timeout: 10) else {
            throw XCTSkip("Launch the paired iPhone app with its default Home pins for this integration check.")
        }
        for _ in 0..<3 where !connectedTask.isHittable { app.swipeUp() }
        connectedTask.tap()
        let send = app.buttons["Send task"]
        XCTAssertTrue(send.waitForExistence(timeout: 5))
        for _ in 0..<4 where !send.isHittable { app.swipeUp() }
        send.tap()
        let taskView = app.staticTexts["Full chat and any permission requests are on your iPhone."]
        XCTAssertTrue(taskView.waitForExistence(timeout: 30), "Phone should acknowledge and open the task view")
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Watch phone handoff"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        // This prompt asks for missing details; it must not create an event.
    }

    func testQuickTaskRequiresReviewBeforeSending() {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.buttons["Ask Senko"].waitForExistence(timeout: 10))
        // Paired, the tasks are the iPhone's Home pins; alone, the built-in ones.
        let task = app.buttons.matching(NSPredicate(format: "label IN %@", ["Add an event", "My schedule"])).firstMatch
        for _ in 0..<5 where !task.isHittable { app.swipeUp() }
        XCTAssertTrue(task.isHittable)
        task.tap()
        let send = app.buttons["Send task"]
        XCTAssertTrue(send.waitForExistence(timeout: 5))
        for _ in 0..<3 where !send.isHittable { app.swipeUp() }
        XCTAssertTrue(send.isHittable)
        XCTAssertTrue(app.staticTexts["Runs on your iPhone"].exists)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Watch task review"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        // Deliberately do not send: opening a quick task must be side-effect free.
    }

    func testPrimaryActionIsAStyleSizedTarget() {
        let app = XCUIApplication()
        app.launch()
        let ask = app.buttons["Ask Senko"]
        XCTAssertTrue(ask.waitForExistence(timeout: 10))
        XCTAssertGreaterThanOrEqual(ask.frame.height, 48)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Watch home on Senko Style"
        shot.lifetime = .keepAlways
        add(shot)
    }
}
