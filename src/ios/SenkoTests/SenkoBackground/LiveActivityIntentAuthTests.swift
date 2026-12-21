import CoreFoundation
import XCTest
@testable import Senko

/// The Live Activity buttons (narration play/pause, meeting Stop) used to reach
/// the app as Darwin notifications, which any process on the device can post.
/// Their intents are `LiveActivityIntent`s, so `perform()` already runs in the
/// app process and now calls the app directly: the old names carry no authority.
@MainActor
final class LiveActivityIntentAuthTests: XCTestCase {
    private final class FakeSpeech: SpeechControlling {
        var toggles = 0
        var onToggle: (() -> Void)?
        func toggleSpeechPause() { toggles += 1; onToggle?() }
        func stopSpeech() {}
        func nextSpeechSpeed() {}
        func disableSpeech(resetSpeed: Bool) {}
    }

    private var savedController: (any SpeechControlling)?
    private var savedReading = false
    private var savedPaused = false
    private var savedSpeed: Float = 1
    private var savedOnStop: (() -> Void)?

    override func setUp() async throws {
        let s = VoiceOutputState.shared
        savedController = s.activeController
        (savedReading, savedPaused, savedSpeed) = (s.isReadingAloud, s.speechPaused, s.speechSpeed)
        savedOnStop = MeetingRecordingActivity.shared.onStop
    }

    override func tearDown() async throws {
        let s = VoiceOutputState.shared
        s.activeController = savedController
        s.syncState(reading: savedReading, paused: savedPaused, speed: savedSpeed)
        MeetingRecordingActivity.shared.onStop = savedOnStop
    }

    private func post(_ name: String) {
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                             CFNotificationName(name as CFString), nil, nil, true)
    }

    private func readingWithFake() -> FakeSpeech {
        let fake = FakeSpeech()
        let s = VoiceOutputState.shared
        s.registerActive(fake)
        s.syncState(reading: true, paused: false, speed: s.speechSpeed)
        return fake
    }

    func testForeignDarwinPostNoLongerTogglesNarration() {
        let fake = readingWithFake()
        let toggled = expectation(description: "narration toggled")
        toggled.isInverted = true
        fake.onToggle = { toggled.fulfill() }
        post("com.usesenko.app.liveActivity.audioToggle")
        wait(for: [toggled], timeout: 1)
        XCTAssertEqual(fake.toggles, 0)
    }

    func testAudioToggleIntentTogglesThroughTheController() async throws {
        let fake = readingWithFake()
        _ = try await AudioTogglePlaybackIntent().perform()
        XCTAssertEqual(fake.toggles, 1, "perform() toggles in-process, before it returns")
        _ = try await AudioTogglePlaybackIntent().perform()
        XCTAssertEqual(fake.toggles, 2)
    }

    func testAudioToggleIntentDoesNothingWhileNotReading() async throws {
        let fake = readingWithFake()
        VoiceOutputState.shared.syncState(reading: false, paused: false, speed: VoiceOutputState.shared.speechSpeed)
        _ = try await AudioTogglePlaybackIntent().perform()
        XCTAssertEqual(fake.toggles, 0)
    }

    func testForeignDarwinPostNoLongerStopsMeetingRecording() {
        let stopped = expectation(description: "meeting stopped")
        stopped.isInverted = true
        MeetingRecordingActivity.shared.onStop = { stopped.fulfill() }
        post("com.usesenko.app.liveActivity.meetingStop")
        wait(for: [stopped], timeout: 1)
    }

    #if !targetEnvironment(macCatalyst)
    func testStopMeetingIntentStopsThroughTheModel() async throws {
        var stops = 0
        MeetingRecordingActivity.shared.onStop = { stops += 1 }
        _ = try await StopMeetingRecordingIntent().perform()
        XCTAssertEqual(stops, 1)
    }
    #endif
}
