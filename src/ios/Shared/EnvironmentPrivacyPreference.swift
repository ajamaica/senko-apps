import Foundation
import Combine

@MainActor
final class EnvVarPrivacyStore: ObservableObject {
    static let shared = EnvVarPrivacyStore()
    nonisolated static let userDefaultsKey = "envvar.privacy_mode_enabled"
    nonisolated static let defaultEnabled = true

    @Published var enabled: Bool {
        didSet { UserDefaults.standard.set(enabled, forKey: Self.userDefaultsKey) }
    }

    init() { enabled = Self.isEnabled() }

    nonisolated static func isEnabled() -> Bool {
        guard UserDefaults.standard.object(forKey: userDefaultsKey) != nil else { return defaultEnabled }
        return UserDefaults.standard.bool(forKey: userDefaultsKey)
    }
}
