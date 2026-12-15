import AVFoundation
import Combine
import CoreLocation
import Foundation
import UIKit
import UserNotifications

enum BackgroundToggle: CaseIterable, Hashable {
    case enhanced, audio, notifications, liveActivity, privacy, location
    @MainActor var path: ReferenceWritableKeyPath<BackgroundKeepAliveManager, Bool> {
        switch self {
        case .enhanced: return \.enhancedBackgroundEnabled
        case .audio: return \.backgroundSpeakEnabled
        case .notifications: return \.backgroundNotificationsEnabled
        case .liveActivity: return \.liveActivityEnabled
        case .privacy: return \.liveActivityPrivacyMode
        case .location: return \.locationTrackingEnabled
        }
    }
}

enum SpeechParameter: CaseIterable, Hashable {
    case rate, pitch, volume
    @MainActor var path: ReferenceWritableKeyPath<BackgroundKeepAliveManager, Float> {
        switch self {
        case .rate: return \.speechRate
        case .pitch: return \.speechPitch
        case .volume: return \.speechVolume
        }
    }
}

struct SettingsSpeechVoice: Identifiable, Equatable {
    enum Quality: Equatable { case standard, enhanced, premium }
    let id: String
    let name: String
    let language: String
    let quality: Quality
    var identifier: String { id }
}

struct SettingsSpeechPreview: Equatable {
    let text: String
    let language: String
    let rate: Float
    let pitch: Float
    let volume: Float
}

@MainActor
struct BackgroundSettingsAdapter {
    let changes: AnyPublisher<Void, Never>
    let readToggle: (BackgroundToggle) -> Bool
    let writeToggle: (BackgroundToggle, Bool) -> Void
    let readSpeech: (SpeechParameter) -> Float
    let writeSpeech: (SpeechParameter, Float) -> Void
    let readVoice: (String) -> String
    let writeVoice: (String, String) -> Void
    let resetSpeech: () -> Void
    let survivalTier: () -> BackgroundKeepAliveManager.BackgroundSurvivalTier
    let supportsLiveActivities: () -> Bool
    let locationStatus: () -> CLAuthorizationStatus
    let refreshLocation: () -> Void
    let requestLocation: () -> Void
    let consumeFocus: () -> [String: Bool?]
    let notificationStatus: () async -> UNAuthorizationStatus
    let requestNotifications: (UNAuthorizationOptions) async throws -> Void
    let openSettings: () -> Void
    let voices: () -> [SettingsSpeechVoice]
    let preview: (SettingsSpeechPreview) -> Void
    let stopPreview: () -> Void

    static func live() -> Self {
        let manager = BackgroundKeepAliveManager.shared
        let player = SpeechPreviewPlayer()
        return Self(
            changes: manager.objectWillChange.eraseToAnyPublisher(),
            readToggle: { manager[keyPath: $0.path] },
            writeToggle: { manager[keyPath: $0.path] = $1 },
            readSpeech: { manager[keyPath: $0.path] },
            writeSpeech: { manager[keyPath: $0.path] = $1 },
            readVoice: { $0 == "zh" ? manager.speechVoiceZh : manager.speechVoiceEn },
            writeVoice: { language, value in
                if language == "zh" { manager.speechVoiceZh = value }
                else { manager.speechVoiceEn = value }
            },
            resetSpeech: { manager.resetSpeechSettings() },
            survivalTier: { manager.survivalTier },
            supportsLiveActivities: { AgentLiveActivityManager.isLiveActivitySupported },
            locationStatus: { manager.locationAuthStatus },
            refreshLocation: { manager.refreshLocationAuthStatus() },
            requestLocation: { manager.requestLocationPermission() },
            consumeFocus: { DeepLinkCoordinator.shared.consumeFocus() },
            notificationStatus: {
                await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
            },
            requestNotifications: { options in
                _ = try await UNUserNotificationCenter.current().requestAuthorization(options: options)
            },
            openSettings: {
                guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
                UIApplication.shared.open(url)
            },
            voices: {
                AVSpeechSynthesisVoice.speechVoices().map { voice in
                    let quality: SettingsSpeechVoice.Quality
                    switch voice.quality {
                    case .enhanced: quality = .enhanced
                    case .premium: quality = .premium
                    default: quality = .standard
                    }
                    return SettingsSpeechVoice(id: voice.identifier, name: voice.name,
                                               language: voice.language, quality: quality)
                }
            },
            preview: { request in
                let utterance = AVSpeechUtterance(string: request.text)
                utterance.voice = manager.voiceForLanguage(request.language)
                utterance.rate = request.rate
                utterance.pitchMultiplier = request.pitch
                utterance.volume = request.volume
                player.speak(utterance)
            },
            stopPreview: { player.stop() })
    }
}
