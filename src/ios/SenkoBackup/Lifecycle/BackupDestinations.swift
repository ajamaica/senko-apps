import Foundation

/// Mounted folders that older builds used as backup destinations. The current
/// UI picks iCloud Drive or a folder per visit instead, but the saved choice is
/// still honoured where a package has to be found again: "Delete Record and
/// Files" and the debug RPCs.
@MainActor
enum BackupDestinations {
    static let selectedKey = "backup.destinations.mountIds"
    static let registeredKey = "backup.destinations.registeredIds"

    /// Selected mount ids that still exist.
    static func selectedMountIds(defaults: UserDefaults = .standard) -> [UUID] {
        let existing = Set(MountedFoldersManager.shared.entries.map(\.id))
        return (defaults.stringArray(forKey: selectedKey) ?? []).compactMap(UUID.init(uuidString:)).filter(existing.contains)
    }

    static func setSelected(_ ids: [UUID], defaults: UserDefaults = .standard) {
        defaults.set(ids.map(\.uuidString), forKey: selectedKey)
        let registered = Set((defaults.stringArray(forKey: registeredKey) ?? []) + ids.map(\.uuidString))
        defaults.set(registered.sorted(), forKey: registeredKey)
    }

    /// Resolved folders of the selected mounts that are reachable now.
    static func selectedFolders() -> [(name: String, url: URL)] {
        let entries = MountedFoldersManager.shared.entries
        return selectedMountIds().compactMap { id in
            guard let entry = entries.first(where: { $0.id == id }),
                  let url = MountedFoldersManager.shared.resolvedURL(for: id) else { return nil }
            return (entry.name, url)
        }
    }

    /// Packages in the selected destinations, newest first. An unreachable
    /// mount contributes nothing.
    static func listPackages() -> [URL] {
        let fm = FileManager.default
        var found: [(URL, Date)] = []
        for folder in selectedFolders() {
            let items = (try? fm.contentsOfDirectory(at: folder.url, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
            for item in items where BackupPackageName.isPackage(item) {
                found.append((item, (try? item.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast))
            }
        }
        return found.sorted { $0.1 > $1.1 }.map(\.0)
    }

    /// Every copy of `packageName` this app can still delete: the local
    /// Backups folder and the selected mounted destinations.
    static func deletableCopies(of packageName: String) -> [URL] {
        let fm = FileManager.default
        var urls: [URL] = []
        let local = BackupDelivery.localBackupsDirectory.appendingPathComponent(packageName)
        if fm.fileExists(atPath: local.path) { urls.append(local) }
        for folder in selectedFolders() {
            let candidate = folder.url.appendingPathComponent(packageName)
            if fm.fileExists(atPath: candidate.path) { urls.append(candidate) }
        }
        return urls
    }

    /// Deletes the copies; returns how many went away.
    @discardableResult
    static func deleteCopies(of packageName: String) -> Int {
        var removed = 0
        for url in deletableCopies(of: packageName) {
            do {
                if MountedFolderCoordinator.isUnderMount(url) {
                    try MountedFolderCoordinator.remove(at: url)
                } else {
                    try FileManager.default.removeItem(at: url)
                }
                removed += 1
            } catch {
                AppLogger(category: "Backup").warning("[Backup] could not delete \(url.lastPathComponent): \(error.localizedDescription)")
            }
        }
        return removed
    }
}
