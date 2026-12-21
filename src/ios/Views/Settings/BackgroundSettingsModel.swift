import Combine
import CoreLocation
import Foundation
import UserNotifications

@MainActor
final class BackgroundSettingsModel: ObservableObject {
    enum NotificationAccess: Equatable {
        case checking
        case ready(UNAuthorizationStatus)
        case requesting(UNAuthorizationStatus)

        var status: UNAuthorizationStatus {
            switch self {
            case .checking: return .notDetermined
            case .ready(let status), .requesting(let status): return status
            }
        }
    }

    @Published private(set) var notificationAccess: NotificationAccess = .checking
    @Published var notificationError = false
    @Published private(set) var focus: [String: Bool?] = [:]
    private let adapter: BackgroundSettingsAdapter
    private var subscription: AnyCancellable?

    init(adapter: BackgroundSettingsAdapter) {
        self.adapter = adapter
        subscription = adapter.changes.sink { [weak self] in
            MainActor.assumeIsolated { self?.objectWillChange.send() }
        }
    }

    var enhancedBackgroundEnabled: Bool {
        get { adapter.readToggle(.enhanced) }
        set { adapter.writeToggle(.enhanced, newValue) }
    }
    var backgroundSpeakEnabled: Bool {
        get { adapter.readToggle(.audio) }
        set { adapter.writeToggle(.audio, newValue) }
    }
    var backgroundNotificationsEnabled: Bool {
        get { adapter.readToggle(.notifications) }
        set { adapter.writeToggle(.notifications, newValue) }
    }
    var liveActivityEnabled: Bool {
        get { adapter.readToggle(.liveActivity) }
        set { adapter.writeToggle(.liveActivity, newValue) }
    }
    var liveActivityPrivacyMode: Bool {
        get { adapter.readToggle(.privacy) }
        set { adapter.writeToggle(.privacy, newValue) }
    }
    var locationTrackingEnabled: Bool {
        get { adapter.readToggle(.location) }
        set { adapter.writeToggle(.location, newValue) }
    }
    var speechRate: Float {
        get { adapter.readSpeech(.rate) }
        set { adapter.writeSpeech(.rate, newValue) }
    }
    var speechPitch: Float {
        get { adapter.readSpeech(.pitch) }
        set { adapter.writeSpeech(.pitch, newValue) }
    }
    var speechVolume: Float {
        get { adapter.readSpeech(.volume) }
        set { adapter.writeSpeech(.volume, newValue) }
    }
    var speechVoiceEn: String {
        get { adapter.readVoice("en") }
        set { adapter.writeVoice("en", newValue) }
    }
    var speechVoiceZh: String {
        get { adapter.readVoice("zh") }
        set { adapter.writeVoice("zh", newValue) }
    }
    var survivalTier: BackgroundKeepAliveManager.BackgroundSurvivalTier { adapter.survivalTier() }
    var locationAuthStatus: CLAuthorizationStatus { adapter.locationStatus() }
    var supportsLiveActivities: Bool { adapter.supportsLiveActivities() }
    var notificationStatusLoaded: Bool { notificationAccess != .checking }
    var requestingNotifications: Bool {
        if case .requesting = notificationAccess { return true }
        return false
    }
    var notificationStatusLabel: String {
        guard notificationStatusLoaded else { return "Checking device access…" }
        #if targetEnvironment(macCatalyst)
        switch notificationAccess.status {
        case .authorized: return "Allowed. Review alerts in System Settings."
        case .provisional, .ephemeral: return "Quiet delivery. Review alerts in System Settings."
        case .denied: return "Blocked in System Settings. Click to review."
        case .notDetermined: return "Not enabled yet. Click to allow notifications."
        @unknown default: return "Review access in System Settings."
        }
        #else
        switch notificationAccess.status {
        case .authorized: return "Allowed. Review alerts in iOS Settings."
        case .provisional, .ephemeral: return "Quiet delivery. Review alerts in iOS Settings."
        case .denied: return "Blocked in iOS Settings. Tap to review."
        case .notDetermined: return "Not enabled yet. Tap to allow notifications."
        @unknown default: return "Review access in iOS Settings."
        }
        #endif
    }

    func refreshNotificationStatus() async {
        let status = await adapter.notificationStatus()
        notificationAccess = requestingNotifications ? .requesting(status) : .ready(status)
    }
    func manageNotifications() async {
        guard case .ready(let status) = notificationAccess else { return }
        notificationAccess = .requesting(status)
        defer { notificationAccess = .ready(notificationAccess.status) }
        if status == .notDetermined {
            do {
                try await adapter.requestNotifications([.alert, .badge, .sound])
                await refreshNotificationStatus()
            } catch { notificationError = true }
        } else {
            adapter.openSettings()
        }
    }
    func appeared() {
        let consumed = adapter.consumeFocus()
        if !consumed.isEmpty { focus = consumed }
        adapter.refreshLocation()
    }
    func becameActive() -> Task<Void, Never> {
        adapter.refreshLocation()
        return Task { await refreshNotificationStatus() }
    }
    func locationTrackingChanged(to enabled: Bool) {
        if enabled && locationAuthStatus == .notDetermined { adapter.requestLocation() }
    }
    func shouldFocus(_ key: String, current: Bool) -> Bool {
        // Parsing/decision policy remains in the shared coordinator.
        DeepLinkCoordinator.shouldFocus(key, current: current, in: focus)
    }
    func openDeviceSettings() { adapter.openSettings() }
    func resetSpeechSettings() { adapter.resetSpeech() }
    func voices(language: String) -> [SettingsSpeechVoice] {
        adapter.voices().filter { $0.language.hasPrefix(language) }.sorted { $0.name < $1.name }
    }
    func previewSpeech() {
        let chinese = !speechVoiceZh.isEmpty && speechVoiceEn.isEmpty
        adapter.preview(SettingsSpeechPreview(
            text: chinese ? "你好，这是语音预览。" : "Hello, this is a speech preview.",
            language: chinese ? "zh-CN" : "en-US",
            rate: speechRate, pitch: speechPitch, volume: speechVolume))
    }
    func stopPreview() { adapter.stopPreview() }
}
