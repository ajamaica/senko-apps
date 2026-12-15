import Combine
import Foundation

/// "Allow senko-config" in Settings › Permissions. When off, every
/// `senko-config` command except `--help` answers `permission_denied`.
/// UserDefaults is the source of truth, so a change made anywhere is seen
/// immediately; absent means on.
final class SenkoConfigPermissionStore: ObservableObject {
    static let shared = SenkoConfigPermissionStore()

    static let defaultsKey = "permissions.senkoConfig.enabled"

    static func isEnabled() -> Bool {
        UserDefaults.standard.object(forKey: defaultsKey) as? Bool ?? true
    }

    var enabled: Bool {
        get { Self.isEnabled() }
        set {
            objectWillChange.send()
            UserDefaults.standard.set(newValue, forKey: Self.defaultsKey)
        }
    }
}

/// Secret masking and image collapsing applied to everything the sheet, the
/// audit log and the CLI response show. Only the field writer ever sees the
/// real value.
enum ConfigRedaction {
    static let mask = "••• (hidden)"
    static let imagePlaceholder = "<image>"
    static let secretKeys: Set<String> = ["apiKey", "oauthToken", "manualOAuthToken"]

    /// True when a field write at `path` carries a secret.
    static func isSecretPath(_ path: String) -> Bool {
        secretKeys.contains(String(path.split(separator: ".").last ?? ""))
    }

    /// A non-empty literal becomes the mask; `$$NAME` references pass through.
    static func maskSecret(_ value: ConfigValue) -> ConfigValue {
        guard case .string(let s) = value, !s.isEmpty, !s.hasPrefix("$$") else { return value }
        return .string(mask)
    }

    /// Masks secret keys anywhere inside an add payload.
    static func redactPayload(_ value: ConfigValue) -> ConfigValue {
        switch value {
        case .object(let object):
            var out: [String: ConfigValue] = [:]
            for (key, inner) in object {
                out[key] = secretKeys.contains(key) ? maskSecret(inner) : redactPayload(inner)
            }
            return .object(out)
        case .array(let items):
            return .array(items.map(redactPayload))
        default:
            return value
        }
    }

    /// Replaces a stored image (data URI) with `<image>`.
    static func collapseImage(_ value: ConfigValue) -> ConfigValue {
        if case .string(let s) = value, s.hasPrefix("data:") { return .string(imagePlaceholder) }
        return value
    }

    /// The sheet shows the image placeholder bare; the response and audit log
    /// keep it quoted like any other string.
    static func sheetText(_ display: String) -> String {
        display == "\"\(imagePlaceholder)\"" ? imagePlaceholder : display
    }
}
