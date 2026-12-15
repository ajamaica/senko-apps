import Foundation

enum VoiceOutputPreferences {
    static let speedSteps: [Float] = [1, 1.25, 1.5, 2]
    static var isEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: "voice.output.readRepliesAloud") }
        set { UserDefaults.standard.set(newValue, forKey: "voice.output.readRepliesAloud") }
    }
    static var isMuted: Bool {
        get { UserDefaults.standard.bool(forKey: "voice.output.muted") }
        set { UserDefaults.standard.set(newValue, forKey: "voice.output.muted") }
    }
    static var speedMultiplier: Float {
        get {
            let stored = UserDefaults.standard.double(forKey: "voice.output.speedMultiplier")
            return speedSteps.first(where: { Double($0) == stored }) ?? 1
        }
        set { UserDefaults.standard.set(newValue, forKey: "voice.output.speedMultiplier") }
    }
}
