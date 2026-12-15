import Foundation

/// Whether this is an internal build: the `SenkoInternalBuild` Info.plist key, set from the `SENKO_INTERNAL_BUILD`
/// build setting, is "1". Store builds leave the setting unset (an empty value), so features behind it stay hidden.
/// Android twin: InternalBuild.kt (`BuildConfig.SENKO_INTERNAL`).
enum InternalBuild {
    static let infoKey = "SenkoInternalBuild"

    /// The key alone; a debug build is not an internal build by itself.
    static var isEnabled: Bool {
        resolve(debug: false, key: Bundle.main.object(forInfoDictionaryKey: infoKey) as? String)
    }

    /// On for a debug build, or when the key is exactly "1".
    static func resolve(debug: Bool, key: String?) -> Bool {
        debug || key?.trimmingCharacters(in: .whitespaces) == "1"
    }
}
