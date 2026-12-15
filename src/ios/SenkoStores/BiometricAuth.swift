import Foundation
import LocalAuthentication

/// Device-owner authentication (Face ID, Touch ID or Optic ID, falling back
/// to the passcode) for the app and session locks.
///
/// The first capability probe wakes the LocalAuthentication daemon, which can
/// take half a second, so it runs once off the main thread at launch. Until it
/// lands, `isAvailable` is false and the name is the generic one.
enum BiometricAuth {
    private struct Probe {
        var available: Bool
        var name: String
        var iconName: String
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var probe: Probe?

    private static var current: Probe? { lock.withLock { probe } }

    /// Biometrics or a passcode can unlock.
    static var isAvailable: Bool { current?.available ?? false }

    /// "Face ID", "Touch ID", "Optic ID", or a generic localised name.
    static var biometryDisplayName: String { current?.name ?? genericName }

    /// SF Symbol for the sensor.
    static var biometryIconName: String { current?.iconName ?? "lock.fill" }

    private static var genericName: String { AppLocalized("Biometrics") }

    /// Runs the capability probe in the background.
    static func prewarm() {
        DispatchQueue.global(qos: .userInitiated).async {
            let result = measure()
            lock.withLock { probe = result }
        }
    }

    /// Replaces the probe result; nil means "not probed yet".
    static func setProbeForTesting(_ value: (Bool, String)?) {
        lock.withLock {
            probe = value.map { Probe(available: $0.0, name: $0.1, iconName: "lock.fill") }
        }
    }

    private static func measure() -> Probe {
        let available = LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil)
        let biometrics = LAContext()
        _ = biometrics.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        switch biometrics.biometryType {
        case .faceID: return Probe(available: available, name: "Face ID", iconName: "faceid")
        case .touchID: return Probe(available: available, name: "Touch ID", iconName: "touchid")
        case .opticID: return Probe(available: available, name: "Optic ID", iconName: "opticid")
        default: return Probe(available: available, name: genericName, iconName: "lock.fill")
        }
    }

    /// Asks for biometrics, with the system passcode as the fallback.
    /// Returns false on failure or cancellation; never throws.
    static func authenticate(reason: String) async -> Bool {
        do {
            return try await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
        } catch {
            return false
        }
    }

    /// False only when the device has no passcode, so nothing could unlock.
    static func canUnlock() -> Bool {
        var error: NSError?
        if LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) { return true }
        guard let error else { return true }
        return error.code != LAError.Code.passcodeNotSet.rawValue
    }
}
