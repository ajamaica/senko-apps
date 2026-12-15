import AVFoundation
import Combine
import CoreLocation
import Foundation
import UIKit
import UserNotifications

/// Coordinates background support without doing location IPC during singleton creation.
@MainActor
final class BackgroundKeepAliveManager: ObservableObject {
    static let shared = BackgroundKeepAliveManager()

    enum BackgroundSurvivalTier: Equatable {
        case short
        case extended(location: Bool, audio: Bool)
    }

    @Published var enhancedBackgroundEnabled: Bool {
        didSet {
            defaults.set(enhancedBackgroundEnabled, forKey: "enhancedBackgroundExecution")
            if enhancedBackgroundEnabled && !oldValue { backgroundSpeakEnabled = true }
        }
    }
    @Published var backgroundSpeakEnabled: Bool {
        didSet { defaults.set(backgroundSpeakEnabled, forKey: "backgroundSpeakEnabled") }
    }
    @Published var locationTrackingEnabled: Bool {
        didSet { defaults.set(locationTrackingEnabled, forKey: "locationTrackingEnabled") }
    }
    @Published var liveActivityEnabled: Bool {
        didSet {
            guard oldValue != liveActivityEnabled else { return }
            defaults.set(liveActivityEnabled, forKey: "liveActivityEnabled")
            if liveActivityEnabled {
                let snapshots = buildLiveSessionSnapshots()
                if !snapshots.isEmpty { AgentLiveActivityManager.shared.startActivity(sessions: snapshots) }
            } else {
                AgentLiveActivityManager.shared.endActivity()
            }
        }
    }
    @Published var backgroundNotificationsEnabled: Bool {
        didSet { defaults.set(backgroundNotificationsEnabled, forKey: "backgroundNotificationsEnabled") }
    }
    @Published var liveActivityPrivacyMode: Bool {
        didSet { defaults.set(liveActivityPrivacyMode, forKey: "liveActivityPrivacyMode") }
    }
    @Published var speechRate: Float { didSet { defaults.set(speechRate, forKey: "speechRate") } }
    @Published var speechPitch: Float { didSet { defaults.set(speechPitch, forKey: "speechPitch") } }
    @Published var speechVolume: Float { didSet { defaults.set(speechVolume, forKey: "speechVolume") } }
    @Published var speechVoiceZh: String { didSet { defaults.set(speechVoiceZh, forKey: "speechVoiceZh") } }
    @Published var speechVoiceEn: String { didSet { defaults.set(speechVoiceEn, forKey: "speechVoiceEn") } }
    @Published private(set) var isActive = false
    @Published private(set) var locationAuthStatus: CLAuthorizationStatus = .notDetermined

    var enhancedBackgroundEffective: Bool { enhancedBackgroundEnabled && backgroundSpeakEnabled }
    var survivalTier: BackgroundSurvivalTier {
        let location = enhancedBackgroundEnabled && (locationAuthStatus == .authorizedAlways || locationAuthStatus == .authorizedWhenInUse)
        return location || backgroundSpeakEnabled ? .extended(location: location, audio: backgroundSpeakEnabled) : .short
    }
    var silentAudioSuspendCount: Int { audio.suspendCount }
    var silentAudioIsPlaying: Bool { audio.isPlaying }
    var audioSessionIsActive: Bool { audio.sessionIsActive }
    var stopDebouncePending: Bool { audio.stopPending }
    private(set) var lastBKAEvent: String?
    private(set) var lastBKAEventAt: Date?
    private(set) var lastLifecycle: String?
    private(set) var lastLifecycleAt: Date?
    private(set) var lastAudioInterruption = "none"
    private(set) var lastAudioInterruptionAt: Date?

    private let defaults: UserDefaults
    private let audio = KeepAliveAudio()
    private let location = KeepAliveLocation()
    private var subscriptions = Set<AnyCancellable>()
    private var configured = false
    private var background = false
    private var foregroundGeneration: UInt64 = 0
    private var foregroundPending = false
    private var foregroundRefresh: Timer?
    private var backgroundRefresh: DispatchSourceTimer?

    private init() {
        let settings = UserDefaults.standard
        defaults = settings
        enhancedBackgroundEnabled = settings.bool(forKey: "enhancedBackgroundExecution")
        backgroundSpeakEnabled = settings.bool(forKey: "backgroundSpeakEnabled")
        locationTrackingEnabled = settings.bool(forKey: "locationTrackingEnabled")
        liveActivityEnabled = settings.object(forKey: "liveActivityEnabled") as? Bool ?? true
        backgroundNotificationsEnabled = settings.object(forKey: "backgroundNotificationsEnabled") as? Bool ?? true
        liveActivityPrivacyMode = settings.bool(forKey: "liveActivityPrivacyMode")
        speechRate = (defaults.object(forKey: "speechRate") as? NSNumber)?.floatValue ?? AVSpeechUtteranceDefaultSpeechRate
        speechPitch = (defaults.object(forKey: "speechPitch") as? NSNumber)?.floatValue ?? 1
        speechVolume = (defaults.object(forKey: "speechVolume") as? NSNumber)?.floatValue ?? 1
        speechVoiceZh = settings.string(forKey: "speechVoiceZh") ?? ""
        speechVoiceEn = settings.string(forKey: "speechVoiceEn") ?? ""
    }

    func setup() {
        guard !configured else { return }
        configured = true
        audio.didChange = { [weak self] in self?.refreshTimers() }
        audio.didRecordEvent = { [weak self] event in self?.recordEvent(event) }
        location.didAuthorize = { [weak self] status in self?.locationAuthStatus = status }
        location.didUpdate = { [weak self] in self?.updateLiveActivityIfNeeded(source: "location") }
        location.setup()
        AgentLiveActivityManager.shared.cleanupStaleActivities(source: "BKA.setup")

        watch(UIApplication.didEnterBackgroundNotification) { $0.didEnterBackground() }
        watch(UIApplication.willEnterForegroundNotification) { $0.willEnterForeground() }
        watch(UIApplication.didBecomeActiveNotification) { manager in
            manager.lifecycle("didBecomeActive")
            manager.location.retractOrphan()
        }
        watch(UIApplication.willResignActiveNotification) { $0.lifecycle("willResignActive") }
        watch(UIApplication.willTerminateNotification) { $0.terminate() }
        NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)
            .receive(on: DispatchQueue.main).sink { [weak self] event in
                guard let self, let raw = event.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                      let kind = AVAudioSession.InterruptionType(rawValue: raw) else { return }
                self.lastAudioInterruptionAt = Date()
                self.lastAudioInterruption = kind == .began ? "began" : "ended"
                if kind == .ended { self.audio.interruptionEnded() }
            }.store(in: &subscriptions)
        watch(AVAudioSession.routeChangeNotification) { $0.audio.routeChanged() }
        watch(AVAudioSession.silenceSecondaryAudioHintNotification) { $0.audio.routeChanged() }

        SessionActivityTracker.shared.$activeSessions.combineLatest($enhancedBackgroundEnabled)
            .receive(on: DispatchQueue.main).sink { [weak self] _ in self?.refreshActivation() }
            .store(in: &subscriptions)
        SessionActivityTracker.shared.$activeSessions.combineLatest($backgroundNotificationsEnabled)
            .receive(on: DispatchQueue.main).sink { [weak self] _ in self?.refreshActiveTaskBadge() }
            .store(in: &subscriptions)
        $backgroundSpeakEnabled.receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.evaluateSilentAudioFromDelegate() }.store(in: &subscriptions)
        $locationTrackingEnabled.receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refreshLocation() }.store(in: &subscriptions)
        VoiceOutputState.shared.$isReadingAloud.combineLatest(VoiceOutputState.shared.$speechPaused)
            .removeDuplicates { $0.0 == $1.0 && $0.1 == $1.1 }.dropFirst()
            .receive(on: DispatchQueue.main).sink { [weak self] _ in
                self?.audioPlaybackStateChanged(source: "speech state")
            }.store(in: &subscriptions)

        if UIApplication.shared.applicationState == .background { didEnterBackground() }
        refreshActivation()
    }

    private func watch(_ name: Notification.Name, _ action: @escaping (BackgroundKeepAliveManager) -> Void) {
        NotificationCenter.default.publisher(for: name).receive(on: DispatchQueue.main)
            .sink { [weak self] _ in if let self { action(self) } }.store(in: &subscriptions)
    }

    private func lifecycle(_ value: String) {
        lastLifecycle = value
        lastLifecycleAt = Date()
    }

    private func recordEvent(_ event: String) {
        lastBKAEvent = event
        lastBKAEventAt = Date()
    }

    private func didEnterBackground() {
        foregroundGeneration &+= 1
        foregroundPending = false
        background = true
        lifecycle("didEnterBackground")
        SandboxKernel.shared.beginBackgroundCPUGovernor()
        location.enterBackground()
        evaluateSilentAudioFromDelegate()
    }

    private func willEnterForeground() {
        lifecycle("willEnterForeground")
        foregroundGeneration &+= 1
        let generation = foregroundGeneration
        foregroundPending = true
        Task { @MainActor [weak self] in
            await Task.yield()
            guard let self, self.foregroundPending, self.foregroundGeneration == generation else { return }
            self.foregroundPending = false
            self.background = false
            SandboxKernel.shared.endBackgroundCPUGovernor()
            self.location.enterForeground()
            self.refreshActivation()
            self.updateLiveActivityIfNeeded(source: "foreground")
        }
    }

    private func refreshActivation() {
        if foregroundPending {
            Task { @MainActor [weak self] in
                await Task.yield()
                guard let self, !self.foregroundPending else { return }
                self.refreshActivation()
            }
            return
        }
        let next = enhancedBackgroundEnabled && !SessionActivityTracker.shared.activeSessions.isEmpty
        let changed = next != isActive
        if changed {
            isActive = next
            recordEvent(next ? "activated" : "deactivated")
        }
        if changed && next {
            AgentLiveActivityManager.shared.startActivity(sessions: buildLiveSessionSnapshots())
        }
        refreshLocation()
        evaluateSilentAudioFromDelegate()
        refreshTimers()
        if changed && !next {
            Task { @MainActor [weak self] in
                guard let self, !self.isActive else { return }
                await AgentLiveActivityManager.shared.finishActivity()
            }
        }
    }

    private func refreshLocation() {
        location.evaluate(active: isActive, periodicEnabled: locationTrackingEnabled)
        if background && isActive { location.enterBackground() }
    }

    func evaluateSilentAudioFromDelegate() {
        audio.evaluate(.init(active: isActive, background: background, enabled: backgroundSpeakEnabled,
                             sessions: SessionActivityTracker.shared.activeSessions.count))
    }

    func stopSilentAudio(reason: String = "external stop") { audio.stop(reason: reason) }
    func suspendSilentAudioForMedia(caller: String = "media playback") { audio.suspend() }
    func resumeSilentAudioForMedia(caller: String = "media playback") { audio.resume() }
    func refreshLocationAuthStatus() { location.refreshAuthorization() }
    func requestLocationPermission() { location.requestPermission() }

    func armEagerlyForShortcut(sessionId: String, caller: String) -> (armed: Bool, skipReason: String?) {
        var missing: [String] = []
        if !enhancedBackgroundEnabled { missing.append("enhancedBackgroundEnabled=false") }
        if !backgroundSpeakEnabled { missing.append("backgroundSpeakEnabled=false") }
        guard missing.isEmpty else { return (false, missing.joined(separator: ";")) }
        SessionActivityTracker.shared.setActive(sessionId, source: caller)
        // Intent entry cannot wait for the Combine delivery to arm audio.
        refreshActivation()
        evaluateSilentAudioFromDelegate()
        return (true, nil)
    }

    private func refreshTimers() {
        if audio.isPlaying {
            foregroundRefresh?.invalidate()
            foregroundRefresh = nil
            guard backgroundRefresh == nil else { return }
            let timer = DispatchSource.makeTimerSource(queue: .main)
            timer.schedule(deadline: .now() + 10, repeating: 10)
            timer.setEventHandler { [weak self] in
                MainActor.assumeIsolated { self?.updateLiveActivityIfNeeded(source: "background timer") }
            }
            backgroundRefresh = timer
            timer.resume()
        } else {
            backgroundRefresh?.cancel()
            backgroundRefresh = nil
            if isActive {
                guard foregroundRefresh == nil else { return }
                let timer = Timer(timeInterval: 10, repeats: true) { [weak self] _ in
                    MainActor.assumeIsolated { self?.updateLiveActivityIfNeeded(source: "foreground timer") }
                }
                foregroundRefresh = timer
                RunLoop.main.add(timer, forMode: .common)
            } else {
                foregroundRefresh?.invalidate()
                foregroundRefresh = nil
            }
        }
    }

    func buildLiveSessionSnapshots() -> [LiveSessionSnapshot] {
        let tracker = SessionActivityTracker.shared
        return tracker.activeSessions.sorted().map { id in
            let info = tracker.sessionToolInfo[id]
            let title = info?.title ?? ""
            let tool = info?.toolName ?? ""
            return LiveSessionSnapshot(sessionId: id,
                title: title.isEmpty ? AppLocalized("Agent Task") : title,
                toolIcon: AgentLiveActivityManager.sfSymbol(forTool: tool),
                toolStatus: tool.isEmpty ? AppLocalized("Working...") : AgentLiveActivityManager.snapshotStatus(toolName: tool, toolStatus: info?.toolStatus ?? ""),
                loopIteration: info?.loopIteration ?? 0)
        }
    }

    func updateLiveActivityIfNeeded(source: String) {
        guard isActive else { return }
        AgentLiveActivityManager.shared.updateActivity(sessions: buildLiveSessionSnapshots(), source: source)
    }

    func audioPlaybackStateChanged(source: String) { AgentLiveActivityManager.shared.audioStateChanged(source: source) }

    func refreshActiveTaskBadge() {
        UIApplication.shared.applicationIconBadgeNumber = backgroundNotificationsEnabled ? SessionActivityTracker.shared.activeSessions.count : 0
    }

    func resetSpeechSettings() {
        speechRate = AVSpeechUtteranceDefaultSpeechRate
        speechPitch = 1
        speechVolume = 1
        speechVoiceZh = ""
        speechVoiceEn = ""
    }

    func voiceForLanguage(_ language: String) -> AVSpeechSynthesisVoice? {
        let selection = language.hasPrefix("zh") ? speechVoiceZh : speechVoiceEn
        return AVSpeechSynthesisVoice(identifier: selection) ?? AVSpeechSynthesisVoice(language: language)
    }

    private func terminate() {
        foregroundGeneration &+= 1
        foregroundPending = false
        location.terminate()
        audio.terminate()
        foregroundRefresh?.invalidate()
        foregroundRefresh = nil
        backgroundRefresh?.cancel()
        backgroundRefresh = nil
        SandboxKernel.shared.endBackgroundCPUGovernor()
    }

    func postBackgroundTaskNotification(sessionTitle: String, responseSummary: String, sessionId: String,
                                        isError: Bool = false, wasBackground: Bool? = nil) {
        guard backgroundNotificationsEnabled,
              wasBackground ?? (UIApplication.shared.applicationState != .active) else { return }
        let content = UNMutableNotificationContent()
        let symbol = isError ? "❌" : "✅"
        if liveActivityPrivacyMode {
            content.title = isError ? AppLocalized("❌ Task failed") : AppLocalized("✅ Task completed")
            content.body = isError ? AppLocalized("1 task failed") : AppLocalized("1 task completed")
            if let start = AgentLiveActivityManager.shared.taskStartTime, Date().timeIntervalSince(start) > 0 {
                content.body += " · " + Self.formatElapsed(Int(Date().timeIntervalSince(start)), locale: AppBundle.locale)
            }
        } else {
            content.title = symbol + " " + sessionTitle
            content.body = responseSummary
        }
        content.categoryIdentifier = "BACKGROUND_TASK"
        content.sound = .default
        content.userInfo = ["sessionId": sessionId]
        UIApplication.shared.applicationIconBadgeNumber += 1
        content.badge = NSNumber(value: UIApplication.shared.applicationIconBadgeNumber)
        let center = UNUserNotificationCenter.current()
        let request = UNNotificationRequest(identifier: "bg-task-\(sessionId)-\(Date().timeIntervalSince1970)", content: content, trigger: nil)
        center.getNotificationCategories { categories in
            var merged = categories
            merged.insert(UNNotificationCategory(identifier: "BACKGROUND_TASK", actions: [], intentIdentifiers: []))
            center.setNotificationCategories(merged)
            center.add(request, withCompletionHandler: nil)
        }
    }

    static func formatElapsed(_ seconds: Int, locale: Locale = AppBundle.locale) -> String {
        let formatter = DateComponentsFormatter()
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = locale
        formatter.calendar = calendar
        formatter.unitsStyle = .abbreviated
        formatter.allowedUnits = seconds >= 3600 ? [.hour, .minute] : [.minute, .second]
        formatter.maximumUnitCount = 2
        formatter.zeroFormattingBehavior = .dropAll
        return formatter.string(from: TimeInterval(seconds)) ?? "\(seconds)s"
    }
}
