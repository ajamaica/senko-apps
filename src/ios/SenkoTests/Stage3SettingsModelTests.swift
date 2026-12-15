import AVFoundation
import Combine
import CoreLocation
import Foundation
import UserNotifications
import XCTest
@testable import Senko

@MainActor
final class Stage3SettingsModelTests: XCTestCase {
    final class PermissionFixture {
        let suite = "Stage3PermissionTests.\(UUID())"
        let defaults: UserDefaults
        let notifications = NotificationCenter()
        let changes = PassthroughSubject<Void, Never>()
        var config = true
        var learning = false
        var prompted = false
        var opens = 0
        var tables = ["confusion_dictionary": ["pair"], "typed_vocabulary": ["term"],
                      "correction_events": ["event"], "unrelated": ["keep"]]
        var clearOrder: [String] = []
        var clear: ((String) async -> Bool)?
        var databaseAvailable = true
        var clearSessions = 0
        let commands = [
            OffloadCommandInfo(name: "apple-calendar", displayLabel: "Calendar", description: "Events",
                               category: .privacy, showInSettings: true),
            OffloadCommandInfo(name: "senko-docs", displayLabel: "Documents", description: "Documents",
                               category: .privacy, showInSettings: true, defaultLevel: .askOnce),
            OffloadCommandInfo(name: "apple-device", displayLabel: "Device", description: "",
                               category: .system, showInSettings: false)
        ]
        init() { defaults = UserDefaults(suiteName: suite)! }
        func adapter() -> PermissionSettingsAdapter {
            PermissionSettingsAdapter(defaults: defaults, notifications: notifications,
                commands: commands, changes: changes.eraseToAnyPublisher(),
                writeLevel: { self.defaults.set($0.rawValue, forKey: "offloadPermission.\($1)") },
                readConfigEnabled: { self.config },
                writeConfigEnabled: { self.changes.send(); self.config = $0 },
                readLearningEnabled: { self.learning },
                writeLearningEnabled: { self.changes.send(); self.learning = $0 },
                beginClearSession: {
                    self.clearSessions += 1
                    guard self.databaseAvailable else { return nil }
                    let operation = self.clear
                    return { table in
                        self.clearOrder.append(table)
                        if let operation { return await operation(table) }
                        self.tables[table] = []
                        return true
                    }
                }, openSettings: { self.opens += 1 })
        }
        func cleanup() { defaults.removePersistentDomain(forName: suite) }
    }

    final class BackgroundFixture {
        let changes = PassthroughSubject<Void, Never>()
        var toggles: [BackgroundToggle: Bool] = [.notifications: true, .liveActivity: true]
        var speech: [SpeechParameter: Float] = [.rate: 0.5, .pitch: 1, .volume: 1]
        var voices: [String: String] = [:]
        var availableVoices: [SettingsSpeechVoice] = []
        var tier: BackgroundKeepAliveManager.BackgroundSurvivalTier = .short
        var supported = true
        var location: CLAuthorizationStatus = .notDetermined
        var pendingFocus: [String: Bool?] = [:]
        var status: UNAuthorizationStatus = .notDetermined
        var calls: [String] = []
        var options: [UNAuthorizationOptions] = []
        var previewRequests: [SettingsSpeechPreview] = []
        var pending: CheckedContinuation<Void, Error>?
        var request: ((UNAuthorizationOptions) async throws -> Void)?
        var resetOrder: [String] = []
        func adapter() -> BackgroundSettingsAdapter {
            BackgroundSettingsAdapter(changes: changes.eraseToAnyPublisher(),
                readToggle: { self.toggles[$0] ?? false },
                writeToggle: { key, value in
                    self.changes.send()
                    self.toggles[key] = value
                    self.calls.append("toggle")
                    // This models the unchanged owner's documented side effect.
                    if key == .enhanced && value { self.toggles[.audio] = true }
                },
                readSpeech: { self.speech[$0]! },
                writeSpeech: { self.changes.send(); self.speech[$0] = $1 },
                readVoice: { self.voices[$0] ?? "" },
                writeVoice: { self.changes.send(); self.voices[$0] = $1 },
                resetSpeech: {
                    self.changes.send()
                    self.speech = [.rate: AVSpeechUtteranceDefaultSpeechRate, .pitch: 1, .volume: 1]
                    self.voices = ["zh": "", "en": ""]
                    self.resetOrder = ["rate", "pitch", "volume", "zh", "en"]
                },
                survivalTier: { self.tier }, supportsLiveActivities: { self.supported },
                locationStatus: { self.location },
                refreshLocation: { self.calls.append("location.refresh") },
                requestLocation: { self.calls.append("location.request") },
                consumeFocus: {
                    self.calls.append("focus.consume")
                    let result = self.pendingFocus
                    self.pendingFocus = [:]
                    return result
                },
                notificationStatus: { self.calls.append("notification.read"); return self.status },
                requestNotifications: { options in
                    self.options.append(options)
                    self.calls.append("notification.request")
                    if let request = self.request { try await request(options) }
                },
                openSettings: { self.calls.append("settings.open") },
                voices: { self.availableVoices },
                preview: { self.previewRequests.append($0) },
                stopPreview: { self.calls.append("preview.stop") })
        }
    }

    func testPermissionDefaultsUnknownIntegerAndSelectionsNeverNormalizeOnRead() {
        let f = PermissionFixture(); defer { f.cleanup() }
        let m = PermissionSettingsModel(adapter: f.adapter())
        XCTAssertEqual(m.commands.map(\.name), ["apple-calendar", "senko-docs"])
        XCTAssertEqual(m.level(for: f.commands[0]), .bypass)
        XCTAssertEqual(m.level(for: f.commands[1]), .askOnce)
        XCTAssertNil(f.defaults.object(forKey: "offloadPermission.senko-docs"))
        f.defaults.set(77, forKey: "offloadPermission.senko-docs")
        XCTAssertEqual(m.level(for: f.commands[1]), .bypass)
        XCTAssertEqual(f.defaults.integer(forKey: "offloadPermission.senko-docs"), 77)
        let key = "offloadPermission.senko-docs"
        let characterizedValues: [(Any, OffloadPermissionLevel)] = [
            ("2", .notAllowed), ("invalid", .bypass), (Data([0x02]), .bypass),
            (true, .askOnce), (1.75, .askOnce)
        ]
        for (stored, expected) in characterizedValues {
            f.defaults.set(stored, forKey: key)
            let before = f.defaults.object(forKey: key) as! NSObject
            XCTAssertEqual(m.level(for: f.commands[1]), expected)
            XCTAssertEqual(f.defaults.object(forKey: key) as? NSObject, before,
                           "Reading a characterized value must preserve its stored representation")
        }
        for level in OffloadPermissionLevel.allCases {
            m.select(level, for: f.commands[1])
            let reopened = PermissionSettingsModel(adapter: f.adapter())
            XCTAssertEqual(reopened.level(for: f.commands[1]), level)
            XCTAssertEqual(f.defaults.integer(forKey: "offloadPermission.senko-docs"), level.rawValue)
        }
    }

    func testExternalDefaultsAndOwnerUpdatesAreObservedWithoutActions() async {
        let f = PermissionFixture(); defer { f.cleanup() }
        let m = PermissionSettingsModel(adapter: f.adapter())
        let changed = expectation(description: "defaults invalidates settings")
        let token = m.objectWillChange.first().sink { changed.fulfill() }
        f.defaults.set(2, forKey: "offloadPermission.apple-calendar")
        f.notifications.post(name: UserDefaults.didChangeNotification, object: f.defaults)
        await fulfillment(of: [changed], timeout: 1)
        XCTAssertEqual(m.level(for: f.commands[0]), .notAllowed)
        withExtendedLifetime(token) {}
        f.changes.send(); f.config = false; f.learning = true
        XCTAssertFalse(m.configEnabled)
        XCTAssertTrue(m.learningEnabled)
        XCTAssertEqual(f.opens, 0)
        XCTAssertTrue(f.clearOrder.isEmpty)
    }

    func testConsentAndClearCancelDoNotChangePromptHistoryOrDeleteData() {
        let f = PermissionFixture(); defer { f.cleanup() }
        let m = PermissionSettingsModel(adapter: f.adapter())
        m.learningEnabled = true
        m.learningEnabled = false
        XCTAssertFalse(f.prompted)
        XCTAssertFalse(f.tables["correction_events"]!.isEmpty)
        m.requestClear()
        XCTAssertTrue(m.showClearConfirmation)
        m.cancelClear()
        XCTAssertFalse(m.showClearConfirmation)
        XCTAssertFalse(m.showClearedAlert)
        XCTAssertTrue(f.clearOrder.isEmpty)
        m.openSettings()
        XCTAssertEqual(f.opens, 1)
    }

    func testClearDeletesOnlyThreeTablesInOrderAndPreservesConsent() async {
        let f = PermissionFixture(); defer { f.cleanup() }
        f.learning = true; f.prompted = true
        let m = PermissionSettingsModel(adapter: f.adapter())
        await m.clearSavedCorrections()
        XCTAssertEqual(f.clearOrder, ["confusion_dictionary", "typed_vocabulary", "correction_events"])
        XCTAssertEqual(f.tables["unrelated"], ["keep"])
        for table in f.clearOrder { XCTAssertEqual(f.tables[table], []) }
        XCTAssertTrue(f.learning); XCTAssertTrue(f.prompted)
        XCTAssertTrue(m.showClearedAlert)
        XCTAssertEqual(m.clearResults.map(\.succeeded), [true, true, true])
    }

    func testConfirmedClearRemovesIsolatedSQLiteRowsAndPreservesMetadata() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Stage3Clear-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // VoiceCorrectionDB intentionally holds its SQLite handle until process exit.
        // Keep this unique temporary fixture for OS cleanup; unlinking it here would
        // invalidate the live handle and produce SQLite API-violation diagnostics.
        let fixtureAttachment = XCTAttachment(string: folder.path)
        fixtureAttachment.name = "Isolated correction database fixture (cleanup after host exit)"
        fixtureAttachment.lifetime = .keepAlways
        add(fixtureAttachment)
        let db = try VoiceCorrectionDB(url: folder.appendingPathComponent("corrections.db"))
        await db.upsertConfusion(phoneticKey: "senko", originalVariant: "sen co", correctedTerm: "Senko",
                                locale: "en", contextSample: nil, asrProvider: "stage3-test")
        await db.upsertVocabulary(term: "Senko", phoneticKey: "senko", locale: "en", posTag: nil,
                                  backgroundRank: nil, occurrences: 1, day: "2026-10-19")
        await db.recordCorrectionEvent(original: "sen co", corrected: "Senko", outcome: "accepted", sourceSummary: nil)
        await db.setMetaValue("stage3-sentinel", "preserve")
        let f = PermissionFixture(); defer { f.cleanup() }
        f.learning = true; f.prompted = true
        f.clear = { table in await db.clearTable(table) }
        let model = PermissionSettingsModel(adapter: f.adapter())
        model.requestClear()
        model.cancelClear()
        let tables = ["confusion_dictionary", "typed_vocabulary", "correction_events"]
        for table in tables {
            let count = await db.rowCount(table: table)
            XCTAssertEqual(count, 1, "Cancel must retain actual SQLite rows in \(table)")
        }
        model.requestClear()
        await model.clearSavedCorrections()
        for table in tables {
            let count = await db.rowCount(table: table)
            XCTAssertEqual(count, 0, "Confirm must delete actual SQLite rows in \(table)")
        }
        let sentinel = await db.metaValue("stage3-sentinel")
        XCTAssertEqual(sentinel, "preserve")
        XCTAssertTrue(f.learning); XCTAssertTrue(f.prompted)
        XCTAssertEqual(model.clearResults.map(\.succeeded), [true, true, true])
    }

    func testClearWaitsForEachCompletionAndExposesFailuresWithoutNewAlert() async {
        let f = PermissionFixture(); defer { f.cleanup() }
        var resume: CheckedContinuation<Bool, Never>?
        f.clear = { table in
            if table == "confusion_dictionary" {
                return await withCheckedContinuation { resume = $0 }
            }
            return false
        }
        let m = PermissionSettingsModel(adapter: f.adapter())
        let operation = Task { await m.clearSavedCorrections() }
        for _ in 0..<100 where resume == nil { await Task.yield() }
        XCTAssertNotNil(resume)
        XCTAssertEqual(f.clearOrder, ["confusion_dictionary"])
        XCTAssertFalse(m.showClearedAlert)
        // The started operation keeps its DB/session identity across suspension.
        f.databaseAvailable = false
        f.clear = { _ in XCTFail("Must retain the original clear session"); return true }
        resume?.resume(returning: true)
        await operation.value
        XCTAssertEqual(f.clearSessions, 1)
        XCTAssertEqual(f.clearOrder, ["confusion_dictionary", "typed_vocabulary", "correction_events"])
        XCTAssertEqual(m.clearResults.map(\.succeeded), [true, false, false])
        XCTAssertTrue(m.showClearedAlert)
        XCTAssertEqual(f.tables["unrelated"], ["keep"])
    }

    func testAbsentCorrectionDatabaseStillCompletesWithoutChangingConsent() async {
        let f = PermissionFixture(); defer { f.cleanup() }
        f.databaseAvailable = false
        let m = PermissionSettingsModel(adapter: f.adapter())
        await m.clearSavedCorrections()
        XCTAssertEqual(m.clearResults.map(\.succeeded), [nil, nil, nil])
        XCTAssertEqual(f.clearSessions, 1)
        XCTAssertTrue(f.clearOrder.isEmpty)
        XCTAssertTrue(m.showClearedAlert)
        XCTAssertFalse(m.learningEnabled)
        XCTAssertFalse(f.prompted)
        XCTAssertEqual(f.tables["unrelated"], ["keep"])
    }

    func testNotificationRequestReentryAndActualDeniedCompletion() async {
        let f = BackgroundFixture()
        f.request = { _ in try await withCheckedThrowingContinuation { f.pending = $0 } }
        let m = BackgroundSettingsModel(adapter: f.adapter())
        XCTAssertFalse(m.notificationStatusLoaded)
        XCTAssertEqual(m.notificationStatusLabel, "Checking device access…")
        await m.manageNotifications()
        XCTAssertTrue(f.options.isEmpty)
        await m.refreshNotificationStatus()
        let operation = Task { await m.manageNotifications() }
        for _ in 0..<100 where f.pending == nil { await Task.yield() }
        XCTAssertNotNil(f.pending)
        XCTAssertTrue(m.requestingNotifications)
        await m.manageNotifications()
        XCTAssertEqual(f.options, [[.alert, .badge, .sound]])
        f.status = .denied
        f.pending?.resume(); f.pending = nil
        await operation.value
        XCTAssertEqual(m.notificationAccess, .ready(.denied))
        XCTAssertFalse(m.notificationError)
        XCTAssertEqual(f.calls, ["notification.read", "notification.request", "notification.read"])
    }

    func testNotificationThrowPreservesStatusAndRefreshDuringRequestPreservesBusy() async {
        enum Failure: Error { case rejected }
        let f = BackgroundFixture()
        f.request = { _ in try await withCheckedThrowingContinuation { f.pending = $0 } }
        let m = BackgroundSettingsModel(adapter: f.adapter())
        await m.refreshNotificationStatus()
        let operation = Task { await m.manageNotifications() }
        for _ in 0..<100 where f.pending == nil { await Task.yield() }
        XCTAssertNotNil(f.pending)
        f.status = .authorized
        await m.refreshNotificationStatus()
        XCTAssertEqual(m.notificationAccess, .requesting(.authorized))
        f.pending?.resume(throwing: Failure.rejected); f.pending = nil
        await operation.value
        XCTAssertEqual(m.notificationAccess, .ready(.authorized))
        XCTAssertTrue(m.notificationError)
        XCTAssertFalse(m.requestingNotifications)
        m.notificationError = false
        XCTAssertFalse(m.notificationError)
    }

    func testAllDeterminedNotificationStatusesOpenSettingsWithoutRequest() async {
        let cases: [(UNAuthorizationStatus, String)] = [
            (.authorized, "Allowed. Review alerts in iOS Settings."),
            (.denied, "Blocked in iOS Settings. Tap to review."),
            (.provisional, "Quiet delivery. Review alerts in iOS Settings."),
            (.ephemeral, "Quiet delivery. Review alerts in iOS Settings.")
        ]
        for (status, label) in cases {
            let f = BackgroundFixture(); f.status = status
            let m = BackgroundSettingsModel(adapter: f.adapter())
            await m.refreshNotificationStatus()
            XCTAssertEqual(m.notificationStatusLabel, label)
            await m.manageNotifications()
            XCTAssertTrue(f.options.isEmpty)
            XCTAssertEqual(f.calls, ["notification.read", "settings.open"])
            XCTAssertEqual(m.notificationAccess, .ready(status))
        }
    }

    func testOwnerProjectionPreservesSideEffectsAndDoesNotRequestNotifications() {
        let f = BackgroundFixture()
        let m = BackgroundSettingsModel(adapter: f.adapter())
        m.enhancedBackgroundEnabled = true
        XCTAssertTrue(m.backgroundSpeakEnabled)
        m.enhancedBackgroundEnabled = false
        XCTAssertTrue(m.backgroundSpeakEnabled)
        m.backgroundSpeakEnabled = false
        m.backgroundNotificationsEnabled = false
        XCTAssertTrue(f.options.isEmpty)
        f.changes.send(); f.toggles[.privacy] = true
        XCTAssertTrue(m.liveActivityPrivacyMode)
        f.supported = false
        XCTAssertFalse(m.supportsLiveActivities)
        f.tier = .extended(location: true, audio: false)
        XCTAssertEqual(m.survivalTier, .extended(location: true, audio: false))
        // Model forwards the owner tier; it must not infer one from toggles.
        XCTAssertFalse(m.locationTrackingEnabled)
    }

    func testLifecycleFocusAndLocationDecisionOrder() async {
        let f = BackgroundFixture()
        f.toggles[.location] = true
        f.pendingFocus = ["locationTrackingEnabled": true, "bare": nil]
        let m = BackgroundSettingsModel(adapter: f.adapter())
        XCTAssertTrue(f.calls.isEmpty, "No location IPC during construction")
        m.appeared()
        XCTAssertEqual(f.calls, ["focus.consume", "location.refresh"])
        XCTAssertTrue(f.pendingFocus.isEmpty)
        XCTAssertFalse(m.shouldFocus("locationTrackingEnabled", current: true))
        XCTAssertTrue(m.shouldFocus("locationTrackingEnabled", current: false))
        XCTAssertTrue(m.shouldFocus("bare", current: false))
        XCTAssertTrue(m.shouldFocus("bare", current: true))
        m.appeared()
        XCTAssertTrue(m.shouldFocus("locationTrackingEnabled", current: false), "Speech return retains focus")
        let plain = BackgroundSettingsModel(adapter: f.adapter())
        plain.appeared()
        XCTAssertFalse(plain.shouldFocus("locationTrackingEnabled", current: false))
        m.locationTrackingEnabled = false
        m.locationTrackingChanged(to: false)
        m.locationTrackingEnabled = true
        m.locationTrackingChanged(to: true)
        XCTAssertEqual(Array(f.calls.suffix(2)), ["toggle", "location.request"])
        for status in [CLAuthorizationStatus.denied, .restricted, .authorizedAlways, .authorizedWhenInUse] {
            f.location = status
            let count = f.calls.filter { $0 == "location.request" }.count
            m.locationTrackingChanged(to: true)
            XCTAssertEqual(f.calls.filter { $0 == "location.request" }.count, count)
        }
        f.calls = []
        let refresh = m.becameActive()
        XCTAssertEqual(f.calls, ["location.refresh"])
        await refresh.value
        XCTAssertEqual(f.calls, ["location.refresh", "notification.read"])
    }

    func testSpeechProjectionResetVoiceSortingAndPreviewLanguageMatrix() {
        let f = BackgroundFixture()
        f.availableVoices = [
            .init(id: "b", name: "Beta", language: "en-GB", quality: .enhanced),
            .init(id: "z", name: "Chinese", language: "zh-CN", quality: .premium),
            .init(id: "a", name: "Alpha", language: "en-US", quality: .standard)
        ]
        let m = BackgroundSettingsModel(adapter: f.adapter())
        XCTAssertEqual(m.voices(language: "en").map(\.id), ["a", "b"])
        XCTAssertEqual(m.voices(language: "zh").map(\.id), ["z"])
        m.speechRate = 0.7; m.speechPitch = 1.4; m.speechVolume = 0.3
        for (en, zh, language) in [("", "", "en-US"), ("", "missing-zh", "zh-CN"),
                                   ("missing-en", "", "en-US"), ("missing-en", "missing-zh", "en-US")] {
            m.speechVoiceEn = en; m.speechVoiceZh = zh
            m.previewSpeech()
            XCTAssertEqual(m.speechVoiceEn, en)
            XCTAssertEqual(m.speechVoiceZh, zh)
            let request = f.previewRequests.last!
            XCTAssertEqual(request.language, language)
            XCTAssertEqual(request.text, language == "zh-CN" ? "你好，这是语音预览。" : "Hello, this is a speech preview.")
            XCTAssertEqual(request.rate, 0.7); XCTAssertEqual(request.pitch, 1.4); XCTAssertEqual(request.volume, 0.3)
        }
        m.stopPreview()
        XCTAssertEqual(f.calls.last, "preview.stop")
        m.resetSpeechSettings()
        XCTAssertEqual(f.resetOrder, ["rate", "pitch", "volume", "zh", "en"])
        XCTAssertEqual(m.speechRate, AVSpeechUtteranceDefaultSpeechRate)
        XCTAssertEqual(m.speechPitch, 1); XCTAssertEqual(m.speechVolume, 1)
        XCTAssertEqual(m.speechVoiceEn, ""); XCTAssertEqual(m.speechVoiceZh, "")
    }
}
