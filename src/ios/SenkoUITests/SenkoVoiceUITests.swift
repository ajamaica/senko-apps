import XCTest

final class SenkoVoiceUITests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    /// Screenshots land in SENKO_VOICE_SHOTS_DIR when it's set (design review), and as attachments.
    @MainActor
    private func capture(_ name: String, _ app: XCUIApplication) {
        let shot = app.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let dir = ProcessInfo.processInfo.environment["SENKO_VOICE_SHOTS_DIR"], !dir.isEmpty {
            try? shot.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png"))
        }
    }

    @MainActor
    private func element(_ id: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    @MainActor
    private func openVoiceFromHome(_ app: XCUIApplication) {
        let voice = app.buttons["home.voice"]
        XCTAssertTrue(voice.waitForExistence(timeout: 30))
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == true"), object: voice)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 30), .completed)
        voice.tap()
    }

    /// Tap the inset beside the editor to exercise its background gesture.
    @MainActor
    private func tapOutsideComposer(_ app: XCUIApplication) {
        let surface = element("voice.composer.surface", in: app)
        XCTAssertTrue(surface.waitForExistence(timeout: 5))
        let point = surface.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5))
            .withOffset(CGVector(dx: -8, dy: 0))
        point.tap()
        XCTAssertTrue(surface.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertFalse(element("voice.status", in: app).exists, "A background tap must never start listening")
        XCTAssertNotEqual(app.buttons["voice.auto"].label, "Pause")
        XCTAssertFalse(app.alerts.firstMatch.exists, "Dismissal must not request microphone permission")
        XCTAssertFalse(XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch.exists)
    }

    @MainActor
    private func selectSpeaker(_ side: String, in app: XCUIApplication) {
        let speaker = app.buttons["voice.speaker.\(side)"]
        XCTAssertTrue(speaker.waitForExistence(timeout: 5))
        if !speaker.isSelected { speaker.tap() }
        XCTAssertTrue(speaker.isSelected)
    }

    @MainActor
    private func type(_ text: String, side: String, in app: XCUIApplication) {
        selectSpeaker(side, in: app)
        let composer = element("voice.composer.\(side)", in: app)
        XCTAssertTrue(composer.waitForExistence(timeout: 10))
        composer.tap()
        let field = element("voice.input.\(side)", in: app)
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText(text + "\n")
    }

    /// When on-device translation isn't available the cloud fallback may ask for
    /// AI data-sharing permission first; decline so the turn settles offline.
    @MainActor
    private func settleTranslation(_ translating: XCUIElement, in app: XCUIApplication) {
        let notNow = app.buttons["aiDataSharing.notNow"]
        if notNow.waitForExistence(timeout: 4) { notNow.tap() }
        _ = translating.waitForNonExistence(timeout: 30)
    }

    @MainActor
    func testVoiceTabsAndTypedTranslation() throws {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3",
                                "-permissionWelcomeCompletedV2", "YES",
                                "-voice.translate.first", "en-US", "-voice.translate.second", "es-ES",
                                "-voice.playTranslations", "NO"]
        app.launch()
        openVoiceFromHome(app)

        for id in ["voice.tab.notes", "voice.tab.translate", "voice.tab.senko"] {
            XCTAssertTrue(app.buttons[id].waitForExistence(timeout: 10), "missing \(id)")
        }
        // The last tab is remembered; start from Translate.
        app.buttons["voice.tab.translate"].tap()
        XCTAssertTrue(app.buttons["voice.auto"].exists)
        XCTAssertTrue(element("voice.composer.first", in: app).exists)
        XCTAssertTrue(element("voice.speaker.second", in: app).exists)
        capture("1-translate-empty", app)

        type("hello", side: "first", in: app)
        let turn = element("voice.turn", in: app)
        XCTAssertTrue(turn.waitForExistence(timeout: 10), "a typed turn should appear as a bubble")
        // On-device translation may need a download the simulator can't do; the cloud fallback or a
        // failure bubble are both fine here — the bubble itself is what this test checks.
        let translating = app.staticTexts["Translating…"]
        settleTranslation(translating, in: app)
        type("¿Dónde está la estación?", side: "second", in: app)
        settleTranslation(translating, in: app)
        let online = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Translated online"))
        print("VOICE_TRANSLATION_PATH: \(online.count > 0 ? "cloud fallback" : "on-device or failed")")
        capture("2-translate-turns", app)

        element("voice.language.first", in: app).tap()
        XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 5))
        capture("3-language-picker", app)
        app.buttons["Done"].tap()
        XCTAssertTrue(app.searchFields.firstMatch.waitForNonExistence(timeout: 5))

        app.buttons["voice.tab.notes"].tap()
        XCTAssertTrue(element("voice.mic", in: app).waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["voice.mic"].label.contains("Record a note"))
        capture("4-notes", app)

        app.buttons["voice.tab.senko"].tap()
        XCTAssertTrue(app.staticTexts["Talk to Senko"].waitForExistence(timeout: 5))
        capture("5-senko", app)

        app.buttons["voice.tab.translate"].tap()
        XCTAssertTrue(element("voice.turn", in: app).waitForExistence(timeout: 5), "turns survive tab switches")
        app.buttons["voice.close"].tap()
        XCTAssertTrue(app.buttons["home.camera"].waitForExistence(timeout: 10))
    }

    /// Notes, Translate and Senko share one mic: same size, same spot above the tab bar.
    @MainActor
    func testMicMatchesAcrossTabs() throws {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3",
                                "-permissionWelcomeCompletedV2", "YES", "-voice.playTranslations", "NO"]
        app.launch()
        openVoiceFromHome(app)
        XCTAssertTrue(app.buttons["voice.tab.translate"].waitForExistence(timeout: 10))
        var frames: [String: CGRect] = [:]
        for (tab, mic) in [("translate", "voice.auto"), ("notes", "voice.mic"), ("senko", "voice.mic")] {
            app.buttons["voice.tab.\(tab)"].tap()
            let button = app.buttons[mic]
            XCTAssertTrue(button.waitForExistence(timeout: 5), tab)
            frames[tab] = button.frame
            capture("mic-\(tab)", app)
        }
        XCTAssertGreaterThan(frames["notes"]!.width, frames["translate"]!.width, "Record a note fills the action row")
        for tab in ["senko"] {
            XCTAssertEqual(frames["translate"]!.midX, frames[tab]!.midX, accuracy: 1, tab)
            XCTAssertEqual(frames["translate"]!.midY, frames[tab]!.midY, accuracy: 1, tab)
            XCTAssertEqual(frames["translate"]!.width, frames[tab]!.width, accuracy: 1, tab)
        }
    }

    @MainActor
    func testCompactKeyboardDismissalAndHandsFreeAccess() throws {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3",
                                "-permissionWelcomeCompletedV2", "YES", "-voice.selectedTab", "translate",
                                "-voice.translate.first", "en-US", "-voice.translate.second", "es-ES"]
        app.launch()
        openVoiceFromHome(app)
        defer { XCUIDevice.shared.orientation = .portrait }
        for orientation in [UIDeviceOrientation.portrait, .landscapeLeft] {
            XCUIDevice.shared.orientation = orientation
            Thread.sleep(forTimeInterval: 1) // Let the rotation settle before tapping.
            selectSpeaker("first", in: app)
            element("voice.composer.first", in: app).tap()
            let field = element("voice.input.first", in: app)
            XCTAssertTrue(field.waitForExistence(timeout: 5))
            field.tap()
            field.typeText("A draft that stays editable")
            XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
            XCTAssertFalse(element("voice.input.second", in: app).exists, "Only the bubble being typed in stays")
            XCTAssertFalse(app.buttons["voice.auto"].exists, "The mic steps aside while typing, like Apple Translate")
            XCTAssertTrue(element("voice.composer.surface", in: app).frame.contains(field.frame))
            XCTAssertLessThanOrEqual(field.frame.maxY, app.keyboards.firstMatch.frame.minY + 1)
            if orientation == .portrait {
                XCTAssertTrue(app.buttons["voice.close"].isHittable, "The workspace header remains available while typing")
                XCTAssertGreaterThanOrEqual(app.buttons["voice.close"].frame.minY, app.frame.minY)
            }
            capture(orientation == .portrait ? "keyboard-portrait" : "keyboard-landscape", app)
            tapOutsideComposer(app)
            XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
            XCTAssertTrue(app.buttons["voice.auto"].isHittable)
            XCTAssertTrue(app.buttons["voice.tab.notes"].isHittable)
            if orientation == .landscapeLeft { XCUIDevice.shared.orientation = .portrait }
            selectSpeaker("second", in: app)
            element("voice.composer.second", in: app).tap()
            let secondField = element("voice.input.second", in: app)
            XCTAssertTrue(secondField.waitForExistence(timeout: 5))
            XCTAssertFalse((secondField.value as? String ?? "").contains("A draft that stays editable"))
            XCTAssertTrue(element("voice.composer.identity", in: app).label.contains("Spain"))
            if orientation == .portrait {
                secondField.typeText("\n")
                XCTAssertTrue(secondField.exists, "An empty draft cannot send")
                secondField.typeText("   \n")
                XCTAssertTrue(secondField.exists, "Whitespace cannot send")
                XCTAssertFalse(element("voice.turn", in: app).exists)
                XCTAssertFalse((secondField.value as? String ?? "").contains("\n"), "A rejected Return leaves no line break")
                secondField.typeText("Otro borrador")
            }
            XCTAssertTrue((secondField.value as? String ?? "").contains("Otro borrador"))
            element("voice.composer.surface", in: app).coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.95)).tap()
            XCTAssertTrue(secondField.exists, "Tapping inside the composer keeps it open")
            tapOutsideComposer(app)
            selectSpeaker("first", in: app)
            element("voice.composer.first", in: app).tap()
            XCTAssertTrue(element("voice.input.first", in: app).waitForExistence(timeout: 5))
            XCTAssertTrue((element("voice.input.first", in: app).value as? String ?? "").contains("A draft that stays editable"))
            tapOutsideComposer(app)
        }
        XCUIDevice.shared.orientation = .portrait
        selectSpeaker("first", in: app)
        element("voice.composer.first", in: app).tap()
        XCTAssertTrue(element("voice.input.first", in: app).waitForExistence(timeout: 5))
        tapOutsideComposer(app)
        app.buttons["voice.auto"].tap()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for label in ["Allow", "OK"] {
            if springboard.buttons[label].waitForExistence(timeout: 2) { springboard.buttons[label].tap() }
        }
        XCTAssertTrue(element("voice.input.first", in: app).waitForNonExistence(timeout: 5),
                      "Hands-free must leave typing mode even when permissions are presented")
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["voice.tab.notes"].isHittable)
        let status = element("voice.status", in: app)
        let unavailable = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Microphone input unavailable")).firstMatch
        let attemptedCapture = NSPredicate { _, _ in status.exists || unavailable.exists }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: attemptedCapture, object: nil)], timeout: 10), .completed,
                       "The mic must start capture or surface the simulator's explicit hardware error")
        capture("keyboard-dismissed", app)
        if status.exists {
            XCTAssertEqual(app.buttons["voice.auto"].label, "Pause")
            app.buttons["voice.auto"].tap()
            XCTAssertTrue(status.waitForNonExistence(timeout: 5))
        }
        for (side, text) in [("first", "A draft that stays editable"), ("second", "Otro borrador")] {
            selectSpeaker(side, in: app)
            element("voice.composer.\(side)", in: app).tap()
            let field = element("voice.input.\(side)", in: app)
            XCTAssertTrue(field.waitForExistence(timeout: 5))
            XCTAssertTrue((field.value as? String ?? "").contains(text), "The mic preserves each language's draft")
            tapOutsideComposer(app)
        }
    }

    /// Static DEBUG fixture, not evidence of a live translation service result.
    @MainActor
    func testTranslateFixtureHierarchyAndControls() throws {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3",
                                "-permissionWelcomeCompletedV2", "YES", "-voice.selectedTab", "translate",
                                "-voice.translate.first", "es-419", "-voice.translate.second", "en-US",
                                "-voiceTranslateFixture"]
        app.launch()
        openVoiceFromHome(app)
        let first = app.buttons["voice.language.first"]
        let second = app.buttons["voice.language.second"]
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        XCTAssertTrue(first.label.contains("Latin America"))
        XCTAssertTrue(second.label.contains("United States"))
        let turn = element("voice.turn", in: app)
        XCTAssertTrue(turn.exists)
        let mic = app.buttons["voice.auto"]
        XCTAssertLessThanOrEqual(turn.frame.maxY, first.frame.minY, "The transcript is above both language selectors")
        XCTAssertLessThan(first.frame.midX, second.frame.midX)
        XCTAssertEqual(first.frame.midY, second.frame.midY, accuracy: 2)
        XCTAssertLessThan(second.frame.maxY, mic.frame.minY)
        // Centered in the conversation column (the iPhone Duo side rail narrows the window).
        XCTAssertEqual(mic.frame.midX, app.buttons["voice.tab.translate"].frame.midX, accuracy: 3, "Single mic is centered")
        XCTAssertEqual(app.buttons.matching(identifier: "voice.auto").count, 1)
        for id in ["voice.language.first", "voice.language.second", "voice.auto",
                   "voice.speaker.first", "voice.speaker.second", "voice.composer.first", "voice.sound"] {
            let button = element(id, in: app)
            XCTAssertTrue(button.isHittable, id)
            // Rounded: inside the scroll view, a fractional offset can report 47.999…
            XCTAssertGreaterThanOrEqual(button.frame.height.rounded(), 48, id)
            XCTAssertGreaterThanOrEqual(button.frame.width.rounded(), 48, id)
        }
        let secondBubble = element("voice.speaker.second", in: app)
        secondBubble.tap()
        XCTAssertTrue(secondBubble.isSelected)
        XCTAssertFalse(element("voice.input.second", in: app).exists,
                       "Selecting the speaker must not open the keyboard")
        capture("translate-fixture-portrait", app)
        for side in ["first", "second"] {
            selectSpeaker(side, in: app)
            app.buttons["voice.composer.\(side)"].tap()
            XCTAssertTrue(element("voice.input.\(side)", in: app).waitForExistence(timeout: 5))
            XCTAssertFalse(app.buttons["voice.auto"].exists)
            tapOutsideComposer(app)
        }
        // A transcript's own long press still opens its menu while the composer is visible.
        selectSpeaker("first", in: app)
        app.buttons["voice.composer.first"].tap()
        XCTAssertTrue(element("voice.input.first", in: app).waitForExistence(timeout: 5))
        let latestTurn = app.descendants(matching: .any).matching(identifier: "voice.turn").allElementsBoundByIndex.last!
        latestTurn.press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["Copy original"].waitForExistence(timeout: 5))
        app.buttons["Copy original"].tap()
        if element("voice.composer.surface", in: app).exists { tapOutsideComposer(app) }
        XCTAssertFalse(element("voice.status", in: app).exists)
        app.buttons["voice.swap"].tap()
        XCTAssertTrue(first.label.contains("United States"))
        for picker in [first, second] {
            picker.tap()
            XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 5))
            app.buttons["Done"].tap()
            XCTAssertTrue(app.searchFields.firstMatch.waitForNonExistence(timeout: 5))
            XCTAssertFalse(element("voice.input.first", in: app).exists)
            XCTAssertFalse(element("voice.input.second", in: app).exists)
        }
        app.buttons["voice.menu"].tap()
        XCTAssertTrue(app.buttons["Copy conversation"].waitForExistence(timeout: 5))
        app.buttons["Clear conversation"].tap()
        XCTAssertTrue(app.staticTexts["Clear this conversation?"].waitForExistence(timeout: 5))
        XCTAssertTrue(turn.exists)
        app.buttons["Clear conversation"].tap()
        XCTAssertTrue(turn.waitForNonExistence(timeout: 5))
    }

    /// The mic remains pinned. The jump button returns to the latest message and
    /// never shows over the editor while typing.
    @MainActor
    func testTranslateJumpToBottom() throws {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3",
                                "-permissionWelcomeCompletedV2", "YES", "-voice.selectedTab", "translate",
                                "-voice.translate.first", "es-419", "-voice.translate.second", "en-US",
                                "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryXXXL",
                                "-voiceTranslateFixture", "-voiceLongTranslateFixture"]
        app.launch()
        openVoiceFromHome(app)
        let mic = app.buttons["voice.auto"]
        let jump = app.buttons["voice.scrollToBottom"]
        XCTAssertTrue(mic.waitForExistence(timeout: 10))
        let scroll = app.scrollViews["voice.transcript"].exists ? app.scrollViews["voice.transcript"] : app.scrollViews.firstMatch
        for _ in 0..<8 where !jump.exists { scroll.swipeDown() }
        XCTAssertTrue(jump.waitForExistence(timeout: 3), "Scrolling up shows the jump button")
        XCTAssertTrue(mic.isHittable, "The mic stays pinned when viewing older turns")
        XCTAssertGreaterThanOrEqual(jump.frame.width.rounded(), 48)
        jump.tap()
        let back = NSPredicate(format: "exists == false")
        expectation(for: back, evaluatedWith: jump)
        waitForExpectations(timeout: 5)
        XCTAssertTrue(mic.isHittable, "The jump returns to the mic")
        selectSpeaker("first", in: app)
        app.buttons["voice.composer.first"].tap()
        XCTAssertTrue(element("voice.input.first", in: app).waitForExistence(timeout: 5))
        XCTAssertFalse(jump.exists, "No jump button over the editor")
    }

    @MainActor
    func testTranslateFixtureAtAccessibilityTextSize() throws {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3",
                                "-permissionWelcomeCompletedV2", "YES", "-voice.selectedTab", "translate",
                                "-voice.translate.first", "es-419", "-voice.translate.second", "en-US",
                                "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
                                "-voiceTranslateFixture"]
        app.launch()
        openVoiceFromHome(app)
        XCTAssertTrue(app.buttons["voice.language.first"].waitForExistence(timeout: 10))
        capture("translate-fixture-accessibility-header", app)
        let scroll = app.scrollViews.firstMatch
        for _ in 0..<12 {
            if app.buttons["voice.auto"].isHittable { break }
            scroll.swipeUp()
        }
        XCTAssertTrue(app.buttons["voice.auto"].isHittable)
        XCTAssertTrue(app.buttons["voice.composer.first"].isHittable)
        let resume = app.buttons["voice.auto"]
        XCTAssertEqual(resume.frame.height, resume.frame.width, accuracy: 2,
                       "The microphone stays circular at accessibility text sizes")
        for (id, label) in [("voice.tab.notes", "Notes"), ("voice.tab.translate", "Translate"), ("voice.tab.senko", "Senko")] {
            XCTAssertEqual(app.buttons[id].label, label)
            XCTAssertTrue(app.buttons[id].isHittable)
        }
        capture("translate-fixture-accessibility-controls", app)
        selectSpeaker("second", in: app)
        app.buttons["voice.composer.second"].tap()
        let field = element("voice.input.second", in: app)
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("Large text draft")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(field.isHittable)
        XCTAssertLessThanOrEqual(field.frame.maxY, app.keyboards.firstMatch.frame.minY + 1)
        capture("translate-composer-accessibility-keyboard", app)
        tapOutsideComposer(app)
    }

    /// Meeting notes keep recording past the generic 15s background auto-stop,
    /// behind a Live Activity. Needs microphone access (simctl privacy grant).
    @MainActor
    func testMeetingKeepsRecordingInBackground() throws {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3",
                                "-permissionWelcomeCompletedV2", "YES", "-voice.selectedTab", "meeting"]
        app.launch()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        openVoiceFromHome(app)
        app.buttons["voice.tab.notes"].tap()
        app.buttons["voice.mic"].tap()
        // Speech recognition, then microphone permission, if this simulator hasn't answered them yet.
        for _ in 0..<4 {
            guard let allow = ["Allow", "OK"].lazy.map({ springboard.buttons[$0] })
                .first(where: { $0.waitForExistence(timeout: 3) }) else { break }
            allow.tap()
        }
        let status = element("voice.status", in: app)
        let listening = NSPredicate(format: "label == %@", "Recording")
        expectation(for: listening, evaluatedWith: status)
        waitForExpectations(timeout: 15)

        XCUIDevice.shared.press(.home)
        sleep(25)
        capture("6-meeting-background-activity", springboard)

        app.activate()
        XCTAssertTrue(status.waitForExistence(timeout: 10))
        XCTAssertEqual(status.label, "Recording", "the meeting should still be recording after 25s in the background")

        // Stop from the expanded Dynamic Island.
        XCUIDevice.shared.press(.home)
        springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.035)).press(forDuration: 1.2)
        let stop = springboard.buttons["Stop recording"]
        XCTAssertTrue(stop.waitForExistence(timeout: 5), "expanded Dynamic Island should offer Stop")
        capture("7-meeting-island-expanded", springboard)
        stop.tap()
        sleep(2)
        app.activate()
        expectation(for: NSPredicate(format: "label != %@", "Recording"), evaluatedWith: status)
        waitForExpectations(timeout: 15)
        app.buttons["voice.notes.back"].tap()
        app.buttons["voice.close"].tap()
    }
}
