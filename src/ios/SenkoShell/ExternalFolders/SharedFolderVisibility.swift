import Foundation

enum SharedFolderVisibility {
    static let allFolderNames = ["shared","skills","memory"]
    private static var store: UserDefaults { UserDefaults(suiteName: "group.com.usesenko.app") ?? .standard }
    static func isVisible(_ name: String) -> Bool {
        let key = "fileProviderVisible." + name
        guard store.object(forKey: key) != nil else { return true }
        return store.bool(forKey: key)
    }
    static func setVisible(_ name: String,to visible: Bool) { store.set(visible,forKey: "fileProviderVisible." + name) }
    static var visibleFolderNames: Set<String> { Set(allFolderNames.filter(isVisible)) }
}
