import Foundation
import Security

private let logger = AppLogger(category: "Backup")

/// Where finished packages go: first the Files-visible `Backups` folder at the
/// App Group root (outside the guest-mounted `shared/` folder, so a backup is
/// never itself backed up), then a copy to the destination the user picked.
enum BackupDelivery {
    static let iCloudContainer = "iCloud.com.usesenko.app"

    static var localBackupsDirectory: URL {
        AIChatViewModel.senkoAppGroupRoot.appendingPathComponent("Backups", isDirectory: true)
    }

    /// Moves the package out of tmp, replacing any file of the same name.
    static func moveToLocalBackups(_ package: URL) throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: localBackupsDirectory, withIntermediateDirectories: true)
        let target = localBackupsDirectory.appendingPathComponent(package.lastPathComponent)
        if fm.fileExists(atPath: target.path) { try fm.removeItem(at: target) }
        try fm.moveItem(at: package, to: target)
        return target
    }

    struct SizeMismatch: LocalizedError {
        let expected: Int64
        let actual: Int64
        var errorDescription: String? {
            String(format: AppLocalized("The copy is incomplete (%1$@ of %2$@)."),
                   ByteCountFormatter.string(fromByteCount: actual, countStyle: .file),
                   ByteCountFormatter.string(fromByteCount: expected, countStyle: .file))
        }
    }

    /// Copies `package` into `folder` as `.<name>.partial`, checks the size,
    /// then renames it into place. Security-scoped and coordinated, so
    /// FileProviders (iCloud, SMB, WebDAV, cloud apps) see the write.
    static func copy(_ package: URL, toFolder folder: URL) throws -> URL {
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = package.lastPathComponent
        let partial = folder.appendingPathComponent(".\(name).partial")
        let final = folder.appendingPathComponent(name)
        try? fm.removeItem(at: partial)

        var coordinationError: NSError?
        var copyError: Error?
        NSFileCoordinator().coordinate(readingItemAt: package, options: [], writingItemAt: partial,
                                       options: .forReplacing, error: &coordinationError) { source, destination in
            do { try fm.copyItem(at: source, to: destination) } catch { copyError = error }
        }
        if let error = coordinationError ?? copyError { throw error }

        let expected = Int64((try? BackupZipWriter.fileSize(package)) ?? 0)
        let actual = Int64((try? BackupZipWriter.fileSize(partial)) ?? 0)
        guard expected == actual else {
            try? fm.removeItem(at: partial)
            throw SizeMismatch(expected: expected, actual: actual)
        }
        NSFileCoordinator().coordinate(writingItemAt: partial, options: .forMoving, writingItemAt: final,
                                       options: .forReplacing, error: &coordinationError) { from, to in
            do {
                if fm.fileExists(atPath: to.path) { try fm.removeItem(at: to) }
                try fm.moveItem(at: from, to: to)
            } catch { copyError = error }
        }
        if let error = coordinationError ?? copyError {
            try? fm.removeItem(at: partial)
            throw error
        }
        return final
    }

    struct ICloudUnavailable: LocalizedError {
        var errorDescription: String? {
            AppLocalized("iCloud Drive is not available. Turn on iCloud Drive for Senko in Settings and try again.")
        }
    }

    /// `Documents/Backups` inside the app's ubiquity container. Blocks while the
    /// container is resolved; call off the main thread.
    static func iCloudBackupsFolder() throws -> URL {
        guard let container = FileManager.default.url(forUbiquityContainerIdentifier: iCloudContainer) else {
            throw ICloudUnavailable()
        }
        let folder = container.appendingPathComponent("Documents/Backups", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// One-time move of packages an older build delivered into `shared/Backups/`
    /// (which the agent can see and which the Shared Files category would back up).
    static func migrateLegacySharedBackups() {
        let fm = FileManager.default
        let legacy = AIChatViewModel.senkoSharedPersistentDir.appendingPathComponent("Backups", isDirectory: true)
        guard let names = try? fm.contentsOfDirectory(atPath: legacy.path) else { return }
        for name in names where BackupPackageName.isPackage(URL(fileURLWithPath: name)) {
            let source = legacy.appendingPathComponent(name)
            do {
                _ = try moveToLocalBackups(source)
                logger.info("[Backup] moved legacy package \(name) out of shared/")
            } catch {
                logger.warning("[Backup] could not move legacy package \(name): \(error.localizedDescription)")
            }
        }
        if (try? fm.contentsOfDirectory(atPath: legacy.path))?.isEmpty == true {
            try? fm.removeItem(at: legacy)
        }
    }
}

/// Removes what the retired server destinations (rclone) left behind, once per install.
enum BackupLegacyRemoteCleanup {
    static let doneKey = "backup.legacyRemoteCleanup.done"
    static let remotesKey = "backup.rclone.remotes"
    static let keychainService = "com.usesenko.app.rclone"

    static func runAtLaunch(defaults: UserDefaults = .standard) {
        guard !defaults.bool(forKey: doneKey) else { return }
        defaults.removeObject(forKey: remotesKey)
        try? FileManager.default.removeItem(at: FileManager.default.temporaryDirectory.appendingPathComponent("rclone-ephemeral.conf"))
        let status = SecItemDelete([kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: keychainService] as CFDictionary)
        if status == errSecSuccess || status == errSecItemNotFound {
            defaults.set(true, forKey: doneKey)
        } else {
            logger.warning("[Backup] legacy server credential cleanup failed (\(status)); will retry")
        }
    }
}
