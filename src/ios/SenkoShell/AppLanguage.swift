import Foundation
import ObjectiveC

private enum AppLanguageState {
    static let lock = NSRecursiveLock()
    static var selected: Bundle?
    static let install: Void = {
        guard let original = class_getInstanceMethod(Bundle.self, #selector(Bundle.localizedString(forKey:value:table:))),
              let replacement = class_getInstanceMethod(Bundle.self, #selector(Bundle.shellLocalizedString(forKey:value:table:))) else {
            return
        }
        method_exchangeImplementations(original, replacement)
    }()
}

extension Bundle {
    static func enableLanguageOverride() { _ = AppLanguageState.install }

    static func setLanguage(_ code: String?) {
        enableLanguageOverride()
        AppLanguageState.lock.lock()
        defer { AppLanguageState.lock.unlock() }
        let selected: Bundle?
        if let code, !code.isEmpty, let path = main.path(forResource: code, ofType: "lproj") {
            selected = Bundle(path: path)
        } else {
            selected = nil
        }
        AppLanguageState.selected = selected
        if selected != nil, let code {
            UserDefaults.standard.set([code], forKey: "AppleLanguages")
            SharedLanguage.store(code)
        } else {
            UserDefaults.standard.removeObject(forKey: "AppleLanguages")
            SharedLanguage.store(nil)
        }
    }

    var languageBundle: Bundle? {
        get {
            guard self === Bundle.main else { return nil }
            AppLanguageState.lock.lock()
            defer { AppLanguageState.lock.unlock() }
            return AppLanguageState.selected
        }
        set {
            guard self === Bundle.main else { return }
            AppLanguageState.lock.lock()
            defer { AppLanguageState.lock.unlock() }
            AppLanguageState.selected = newValue
        }
    }

    @objc fileprivate dynamic func shellLocalizedString(forKey key: String, value: String?, table tableName: String?) -> String {
        if let localized = languageBundle {
            return localized.localizedString(forKey: key, value: value, table: tableName)
        }
        // After installation, this selector invokes Foundation's original method.
        return shellLocalizedString(forKey: key, value: value, table: tableName)
    }
}
