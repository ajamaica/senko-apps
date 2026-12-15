import XCTest
@testable import Senko

/// Voice spec §2.1, §4.2–§4.3, §7.12, §10.3 / §17.3 G19, G21: UserDefaults keys
/// and defaults, the global output state, collection consent and the
/// recognition-language helpers.
@MainActor
final class VoiceDefaultsCharacterizationTests: XCTestCase {
    private static let keys = [
        "voice.output.readRepliesAloud", "voice.output.speedMultiplier", "voice.output.muted",
        "speechPitch", "speechVolume", "voice.recognition.lastLanguage", "composerInputModePreference",
        "voice.conversational", "voiceCorrectionCollectionEnabled", "voiceCorrectionCollectionPrompted",
    ]
    private var saved: [String: Any?] = [:]
    private var savedEnabled = false
    private var savedMuted = false

    override func setUp() async throws {
        for k in Self.keys { saved[k] = UserDefaults.standard.object(forKey: k) }
        savedEnabled = VoiceOutputState.shared.isEnabled
        savedMuted = VoiceOutputState.shared.isMuted
    }

    override func tearDown() async throws {
        VoiceOutputState.shared.isEnabled = savedEnabled
        VoiceOutputState.shared.isMuted = savedMuted
        for (k, v) in saved {
            if let v { UserDefaults.standard.set(v, forKey: k) } else { UserDefaults.standard.removeObject(forKey: k) }
        }
    }

    // MARK: §2.1 keys and defaults

    func testDefaultsWhenKeysAreAbsent() {
        for k in Self.keys { UserDefaults.standard.removeObject(forKey: k) }
        XCTAssertFalse(VoiceOutputPreferences.isEnabled)
        XCTAssertFalse(VoiceOutputPreferences.isMuted)
        XCTAssertEqual(VoiceOutputPreferences.speedMultiplier, 1.0)
        XCTAssertEqual(SystemVoicePreferences.pitch, 1.0)
        XCTAssertEqual(SystemVoicePreferences.volume, 1.0)
        XCTAssertFalse(VoiceCorrectionCollectionConsent.collectionEnabled)
    }

    func testSystemPitchAndVolumeKeys() {
        SystemVoicePreferences.pitch = 1.5
        SystemVoicePreferences.volume = 0.25
        XCTAssertEqual(UserDefaults.standard.object(forKey: "speechPitch") as? Float, 1.5)
        XCTAssertEqual(UserDefaults.standard.object(forKey: "speechVolume") as? Float, 0.25)
    }

    /// R10: the config registry writes Doubles; they should read back.
    func testPitchWrittenAsDoubleShouldReadBack() {
        UserDefaults.standard.set(Double(1.3), forKey: "speechPitch")
        XCTAssertEqual(SystemVoicePreferences.pitch, 1.3, accuracy: 1e-6)
    }

    func testCollectionConsentKeys() {
        let consent = VoiceCorrectionCollectionConsent.shared
        consent.isEnabled = true
        consent.hasPrompted = true
        XCTAssertEqual(UserDefaults.standard.object(forKey: "voiceCorrectionCollectionEnabled") as? Bool, true)
        XCTAssertEqual(UserDefaults.standard.object(forKey: "voiceCorrectionCollectionPrompted") as? Bool, true)
        XCTAssertTrue(VoiceCorrectionCollectionConsent.collectionEnabled)
        consent.isEnabled = false
        XCTAssertFalse(VoiceCorrectionCollectionConsent.collectionEnabled)
    }

    func testInputModePreferenceKey() {
        UserDefaults.standard.removeObject(forKey: "composerInputModePreference")
        SpeechRecognitionManager.saveInputModePreference("voice")
        XCTAssertEqual(UserDefaults.standard.string(forKey: "composerInputModePreference"), "voice")
        XCTAssertEqual(SpeechRecognitionManager.inputModePreferenceKey, "composerInputModePreference")
    }

    // MARK: §4.3 output state (G21)

    func testOutputStateDisableClearsMuteAndPersists() {
        let s = VoiceOutputState.shared
        s.isEnabled = true
        s.isMuted = true
        XCTAssertFalse(s.canPlay)
        XCTAssertEqual(UserDefaults.standard.object(forKey: "voice.output.muted") as? Bool, true)
        s.isEnabled = false
        XCTAssertFalse(s.isMuted, "turning read-aloud off clears mute")
        XCTAssertEqual(UserDefaults.standard.object(forKey: "voice.output.readRepliesAloud") as? Bool, false)
        XCTAssertEqual(UserDefaults.standard.object(forKey: "voice.output.muted") as? Bool, false)
        s.isEnabled = true
        XCTAssertTrue(s.canPlay)
        s.isMuted = true
        XCTAssertTrue(s.isEnabled, "muting keeps read-aloud enabled")
    }

    func testSyncStateAndStop() {
        let s = VoiceOutputState.shared
        s.syncState(reading: true, paused: true, speed: 1.5)
        XCTAssertTrue(s.isReadingAloud)
        XCTAssertTrue(s.speechPaused)
        XCTAssertEqual(s.speechSpeed, 1.5)
        s.stop()
        XCTAssertFalse(s.isReadingAloud)
        XCTAssertFalse(s.speechPaused)
    }

    func testLiveActivityToggleIgnoredWhenNotReading() {
        let s = VoiceOutputState.shared
        VoiceOutputPlayer.shared.stopAll()
        s.syncState(reading: false, paused: false, speed: 1)
        s.handleLiveActivityToggle()
        XCTAssertFalse(VoiceOutputPlayer.shared.isPaused)
    }

    func testTogglePauseWithoutControllerFlipsCloudPlayer() {
        let s = VoiceOutputState.shared
        guard s.activeController == nil else { return }
        VoiceOutputPlayer.shared.stopAll()
        s.togglePause()
        XCTAssertTrue(VoiceOutputPlayer.shared.isPaused)
        s.togglePause()
        XCTAssertFalse(VoiceOutputPlayer.shared.isPaused)
    }

    // MARK: §4.2 mode preference (in memory)

    func testModePreferenceDefaults() {
        let m = VoiceModePreference.shared
        let saved = (m.isVoiceActive, m.enteredFromText, m.isCapturing)
        defer { (m.isVoiceActive, m.enteredFromText, m.isCapturing) = saved }
        m.isCapturing = true
        XCTAssertNil(UserDefaults.standard.object(forKey: "isCapturing"), "not persisted")
    }

    // MARK: §7.12 recognition languages (G19)

    func testBestSupportedMatch() {
        XCTAssertEqual(VoiceLanguages.bestSupportedMatch(for: "zh-Hans-CN", in: ["zh-CN", "zh-TW"]), "zh-CN")
        XCTAssertEqual(VoiceLanguages.bestSupportedMatch(for: "en-MX", in: ["en-AE", "en-US"]), "en-US")
        XCTAssertEqual(VoiceLanguages.bestSupportedMatch(for: "pt", in: ["pt-BR", "pt-PT"]), "pt-BR")
        XCTAssertEqual(VoiceLanguages.bestSupportedMatch(for: "EN-us", in: ["en-US"]), "en-US")
        XCTAssertNil(VoiceLanguages.bestSupportedMatch(for: "xx", in: ["en-US"]))
    }

    func testLastUsedFallsBackForUnsupportedIds() {
        UserDefaults.standard.set("xx-YY", forKey: "voice.recognition.lastLanguage")
        XCTAssertEqual(VoiceLanguages.lastUsed, VoiceLanguages.systemDefault)
        VoiceLanguages.lastUsed = "en-US"
        XCTAssertEqual(UserDefaults.standard.string(forKey: "voice.recognition.lastLanguage"), "en-US")
        XCTAssertFalse(VoiceLanguages.options.isEmpty)
    }

    func testShortLabels() {
        XCTAssertEqual(VoiceLanguages.option(for: "zh-CN").shortLabel, "中")
        XCTAssertEqual(VoiceLanguages.option(for: "ja-JP").shortLabel, "日")
        XCTAssertEqual(VoiceLanguages.option(for: "ko-KR").shortLabel, "한")
        XCTAssertEqual(VoiceLanguages.option(for: "en-US").shortLabel, "EN")
        XCTAssertEqual(VoiceLanguages.option(for: "fr-FR").code, "fr-FR")
    }
}
