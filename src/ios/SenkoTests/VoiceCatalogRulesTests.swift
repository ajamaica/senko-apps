import AVFoundation
import Combine
import XCTest
@testable import Senko

final class VoiceCatalogRulesTests: XCTestCase {
    private func voice(_ id: String, _ language: String = "en-US", quality: SystemVoiceRecord.Quality = .standard,
                       name: String? = nil, novelty: Bool = false) -> SystemVoiceRecord {
        .init(identifier: id, name: name ?? id, language: language, quality: quality, isNovelty: novelty)
    }

    func testQualityPrecedesLanguageAndName() {
        let rows = [voice("standard", "de-DE"), voice("enhanced", "de-DE", quality: .enhanced),
                    voice("premium-z", "zh-CN", quality: .premium), voice("premium-b", quality: .premium, name: "B"),
                    voice("premium-a", quality: .premium, name: "A")]
        XCTAssertEqual(SystemVoiceCatalogRules.select(rows, allowed: ["de", "en", "zh"]).map(\.identifier),
                       ["premium-a", "premium-b", "premium-z", "enhanced", "standard"])
    }

    func testNoveltyEloquenceAndUnsupportedLanguagesAreFiltered() {
        let rows = [voice("ordinary"), voice("novelty", novelty: true), voice("Vendor.ELOQUENCE.voice"),
                    voice("excluded", "sv-SE"), voice("underscores", "ZH_hans_CN"), voice("unknown", "")]
        XCTAssertEqual(SystemVoiceCatalogRules.select(rows, allowed: ["en", "zh"]).map(\.identifier), ["underscores", "ordinary"])
        XCTAssertTrue(SystemVoiceCatalogRules.select(rows, allowed: []).isEmpty)
    }

    func testPreferredLanguagesExtendTheUILanguageSet() {
        let base = SystemVoiceCatalogRules.allowedLanguages(preferred: [])
        let extended = SystemVoiceCatalogRules.allowedLanguages(preferred: ["SV_se", "AR-EG", "ZH-Hans", "sv-SE"])
        XCTAssertEqual(extended.subtracting(base), ["sv", "ar"])
        XCTAssertEqual(SystemVoiceCatalogRules.select([voice("swedish", "sv-SE")], allowed: extended).count, 1)
    }

    func testLabelsKeepQualityAndOptionalGender() {
        let locale = Locale(identifier: "en_US")
        let premium = SystemVoiceRecord(identifier: "v", name: "Voice", language: "en-US", quality: .premium, gender: "Female voice")
        XCTAssertEqual(SystemVoiceCatalogRules.label(premium, locale: locale), "Voice (English, Female voice) ★★★")
        let enhanced = SystemVoiceRecord(identifier: "v", name: "Voice", language: "ja-JP", quality: .enhanced)
        XCTAssertEqual(SystemVoiceCatalogRules.label(enhanced, locale: locale), "Voice (Japanese) ★★")
        XCTAssertFalse(SystemVoiceCatalogRules.label(voice("Voice"), locale: locale).contains("★"))
    }

    @MainActor
    func testPreferencesReadDoubleValuesFromConfigRegistry() {
        let defaults = UserDefaults.standard
        let keys = ["speechPitch", "speechVolume"]
        let saved = keys.map { defaults.object(forKey: $0) }
        defer { for (key, value) in zip(keys, saved) { defaults.set(value, forKey: key) } }
        defaults.set(Double(1.3), forKey: "speechPitch")
        defaults.set(Double(0.7), forKey: "speechVolume")
        XCTAssertEqual(SystemVoicePreferences.pitch, 1.3, accuracy: 0.000001)
        XCTAssertEqual(SystemVoicePreferences.volume, 0.7, accuracy: 0.000001)
        defaults.set("invalid", forKey: "speechPitch")
        defaults.removeObject(forKey: "speechVolume")
        XCTAssertEqual(SystemVoicePreferences.pitch, 1)
        XCTAssertEqual(SystemVoicePreferences.volume, 1)
    }

    @MainActor
    func testRosterReceivesBackgroundNotificationsOnMainActor() async {
        let roster = SystemVoiceRoster.shared
        roster.startObserving()
        let before = roster.revision
        let changed = expectation(description: "Background roster event delivered")
        let subscription = roster.$revision.dropFirst().sink { _ in
            XCTAssertTrue(Thread.isMainThread)
            changed.fulfill()
        }
        await Task.detached {
            NotificationCenter.default.post(name: AVSpeechSynthesizer.availableVoicesDidChangeNotification, object: nil)
        }.value
        await fulfillment(of: [changed], timeout: 2)
        XCTAssertEqual(roster.revision, before + 1)
        withExtendedLifetime(subscription) {}
    }
}
