import Foundation

/// String lookups use the same selected bundle as the app's Bundle override.
enum AppBundle {
    private static let localeLock = NSLock()
    private static var cachedLocale: (language: String, region: String?, value: Locale)?

    static var current: Bundle { Bundle.main.languageBundle ?? .main }

    static var locale: Locale {
        guard let selected = Bundle.main.languageBundle else { return .current }
        let language = selected.bundleURL.deletingPathExtension().lastPathComponent
        let region = Locale.current.region
        localeLock.lock()
        defer { localeLock.unlock() }
        if let cachedLocale, cachedLocale.language == language, cachedLocale.region == region?.identifier {
            return cachedLocale.value
        }
        var components = Locale.Components(identifier: language)
        components.region = region
        let value = Locale(components: components)
        cachedLocale = (language, region?.identifier, value)
        return value
    }
}

func AppLocalized(_ key: String.LocalizationValue, comment: StaticString? = nil) -> String {
    String(localized: key, bundle: AppBundle.current, locale: AppBundle.locale, comment: comment)
}

@_disfavoredOverload
func AppLocalized(_ resource: LocalizedStringResource) -> String {
    let missing = "senko.missing-localization." + UUID().uuidString
    let result = AppBundle.current.localizedString(forKey: resource.key, value: missing, table: resource.table)
    return result == missing ? String(localized: resource) : result
}
