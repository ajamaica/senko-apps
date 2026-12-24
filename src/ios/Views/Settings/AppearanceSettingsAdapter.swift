import Foundation
import UIKit

@MainActor
struct AppearanceSettingsAdapter {
    let defaults: UserDefaults
    let fonts: FontSettings
    let alternateIconName: () -> String?
    let supportsAlternateIcons: () -> Bool
    let requestIcon: (String?, @escaping (Error?) -> Void) -> Void
    let enqueueCompletion: (@escaping @MainActor @Sendable () -> Void) -> Void
    let suspendForRemount: () -> Void
    let applyLanguage: (String?) -> Void
    var cancelMascotRefresh: () -> Void = {}
    var applyColorTheme: (SenkoAppTheme) -> Void = { _ in }

    static func live(suspendForRemount: @escaping () -> Void) -> Self {
        Self(defaults: .standard, fonts: .shared,
             alternateIconName: { UIApplication.shared.alternateIconName },
             supportsAlternateIcons: { UIApplication.shared.supportsAlternateIcons },
             requestIcon: { name, completion in
                 UIApplication.shared.setAlternateIconName(name) { error in
                     completion(error)
                 }
             },
             enqueueCompletion: { work in DispatchQueue.main.async { work() } },
             suspendForRemount: suspendForRemount,
             applyLanguage: { Bundle.setLanguage($0) },
             cancelMascotRefresh: { SenkoMascotStore.shared.cancelRefresh() },
             applyColorTheme: { SenkoAppTheme.current = $0 })
    }
}
