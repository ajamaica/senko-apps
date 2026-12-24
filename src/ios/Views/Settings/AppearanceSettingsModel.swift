import Combine
import Foundation

@MainActor
final class AppearanceSettingsModel: ObservableObject {
    enum FontTarget { case chatInput, message, app }
    @Published private(set) var isChangingIcon = false
    @Published private(set) var iconError: String?
    private let adapter: AppearanceSettingsAdapter

    init(adapter: AppearanceSettingsAdapter) { self.adapter = adapter }
    var fonts: FontSettings { adapter.fonts }
    var themeMode: Int { adapter.defaults.integer(forKey: "appearanceMode") }
    var colorTheme: SenkoAppTheme {
        SenkoAppTheme(rawValue: adapter.defaults.integer(forKey: SenkoAppTheme.defaultsKey)) ?? .senko
    }
    var language: String { adapter.defaults.string(forKey: "appLanguage") ?? "" }
    var supportsAlternateIcons: Bool { adapter.supportsAlternateIcons() }
    var selectedIconID: Int {
        switch adapter.alternateIconName() {
        case "AppIcon-Light", "AppIcon-LegacyLight": return 1
        case "AppIcon-Dark", "AppIcon-LegacyDark": return 2
        // The cat was a separate choice before it became the app's own icon;
        // someone who picked it then already has the default look.
        default: return 0
        }
    }
    func selectTheme(_ mode: Int) { adapter.defaults.set(mode, forKey: "appearanceMode") }
    /// The windows rebuild their views to take the new colours, as they do for a language, so the same marker
    /// brings the person back to this page.
    func selectColorTheme(_ theme: SenkoAppTheme) {
        guard theme != colorTheme else { return }
        adapter.defaults.set("appearance", forKey: "pendingSettingsReopen")
        adapter.suspendForRemount()
        adapter.applyColorTheme(theme)
        adapter.defaults.set(theme.rawValue, forKey: SenkoAppTheme.defaultsKey)
    }
    func selectIcon(id: Int, name: String?) {
        guard selectedIconID != id, !isChangingIcon else { return }
        isChangingIcon = true
        let enqueueCompletion = adapter.enqueueCompletion
        adapter.requestIcon(name) { [self] error in
            enqueueCompletion {
                self.isChangingIcon = false
                if error != nil {
                    self.iconError = "The app icon could not be changed. Please try again."
                } else {
                    self.adapter.defaults.set(id, forKey: "appIconMode")
                }
            }
        }
    }
    func dismissIconError() { iconError = nil }
    func setShowMascot(_ show: Bool) {
        adapter.defaults.set(show, forKey: SenkoMascotStore.enabledKey)
        if !show { adapter.cancelMascotRefresh() }
    }
    func selectLanguage(_ code: String) {
        adapter.defaults.set("appearance", forKey: "pendingSettingsReopen")
        adapter.suspendForRemount()
        adapter.defaults.set(code, forKey: "appLanguage")
        adapter.applyLanguage(code.isEmpty ? nil : code)
    }
    func setFont(_ target: FontTarget, _ level: FontScaleLevel) {
        switch target {
        case .chatInput: fonts.chatInputScale = level
        case .message: fonts.messageBaseScale = level
        case .app: fonts.appBaseScale = level
        }
    }
    func resetFonts() { fonts.resetToDefaults() }
}
