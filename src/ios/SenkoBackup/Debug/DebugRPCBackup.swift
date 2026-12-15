#if DEBUG
import Foundation

/// `debug.backup.*` JSON-RPC methods: drive export, restore and inspection
/// from a test harness without the UI.
enum DebugRPCBackup {
    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    private static func categories(_ params: [String: Any]) -> [BackupCategory]? {
        guard let raw = params["categories"] as? [String] else { return nil }
        return raw.compactMap(BackupCategory.init(rawValue:))
    }

    private static func path(_ params: [String: Any]) throws -> URL {
        guard let path = params["path"] as? String, !path.isEmpty else { throw Failure(message: "Missing required param: path") }
        return URL(fileURLWithPath: path)
    }

    private static var keptDirectory: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    /// `debug.backup.export`
    static func export(params: [String: Any]) async throws -> Any {
        var options = BackupExportOptions()
        if let categories = categories(params) { options.categories = categories }
        if let cap = params["maxFileBytes"] as? NSNumber { options.maxFileBytes = cap.int64Value }
        options.includeCredentials = params["includeCredentials"] as? Bool ?? true
        options.passphrase = params["passphrase"] as? String
        if let iterations = params["kdfIterations"] as? Int { options.kdfIterations = iterations }
        options.allowResume = params["resume"] as? Bool ?? false
        let result = try await BackupExporter(options: options).run()
        var url = result.packageURL
        if params["deliver"] as? Bool == true {
            url = try BackupDelivery.moveToLocalBackups(url)
        } else if params["keep"] as? Bool == true {
            let target = keptDirectory.appendingPathComponent(url.lastPathComponent)
            try? FileManager.default.removeItem(at: target)
            try FileManager.default.moveItem(at: url, to: target)
            url = target
        }
        return [
            "backupId": result.backupId,
            "path": url.path,
            "bytes": result.totalBytes,
            "durationMs": Int(result.duration * 1000),
            "categories": Dictionary(uniqueKeysWithValues: result.categories.map { ($0.key.rawValue, ["entries": $0.value.entries, "bytes": $0.value.bytes]) }),
            "skippedFiles": result.skippedFiles,
            "skippedBytes": result.skippedBytes,
            "skippedPaths": result.skipped.prefix(200).map(\.path),
        ]
    }

    /// `debug.backup.restore`
    static func restore(params: [String: Any]) async throws -> Any {
        let options = BackupImportOptions(categories: categories(params),
                                          skipIntegrityCheck: params["skipIntegrityCheck"] as? Bool ?? false,
                                          passphrase: params["passphrase"] as? String)
        let report = try await BackupImporter(packageURL: try path(params), options: options).run()
        return [
            "backupId": report.backupId,
            "durationMs": Int(report.duration * 1000),
            "integrityChecked": report.integrityChecked,
            "integrityFailed": report.integrityFailed,
            "rolledBack": report.rolledBack.map(\.rawValue),
            "totals": ["imported": report.totalImported, "updated": report.totalUpdated,
                       "skipped": report.totalSkipped, "unreadable": report.totalUnreadable],
            "categories": Dictionary(uniqueKeysWithValues: report.categories.map { key, value in
                (key.rawValue, [
                    "imported": value.imported, "updated": value.updated, "skipped": value.skipped,
                    "unreadable": value.unreadable, "filesWritten": value.filesWritten, "bytesWritten": value.bytesWritten,
                    "missingBlobs": value.missingBlobs, "credentialsRestored": value.credentialsRestored,
                    "credentialsKept": value.credentialsKept, "failed": value.failed ?? NSNull(),
                ] as [String: Any])
            }),
            "warnings": report.warnings,
        ]
    }

    /// `debug.backup.inspect`
    static func inspect(params: [String: Any]) async throws -> Any {
        let url = try path(params)
        let reader = try BackupZipReader(url: url)
        let manifest = try BackupImporter.inspect(url)
        let manifestJSON = try JSONSerialization.jsonObject(with: BackupJSON.encode(manifest))
        return [
            "path": url.path,
            "entryCount": reader.entries.count,
            "entries": reader.entries.prefix(500).map { ["name": $0.name, "size": $0.uncompressedSize, "method": $0.method] },
            "manifest": manifestJSON,
        ]
    }

    /// `debug.backup.cleanup`: packages left in Documents by `keep`.
    static func cleanup(params: [String: Any]) async throws -> Any {
        let fm = FileManager.default
        var removed: [String] = []
        var freed: Int64 = 0
        for url in (try? fm.contentsOfDirectory(at: keptDirectory, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        where BackupPackageName.isPackage(url) {
            freed += Int64((try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
            try? fm.removeItem(at: url)
            removed.append(url.lastPathComponent)
        }
        return ["removed": removed, "count": removed.count, "freedBytes": freed]
    }

    /// `debug.backup.open`: drives the "opened from Files" entry point.
    static func open(params: [String: Any]) async throws -> Any {
        let url = try path(params)
        return await MainActor.run { () -> [String: Any] in
            let handled = BackupOpenRouter.handle(url)
            return [
                "recognisedAsPackage": BackupPackageName.isPackage(url),
                "handled": handled,
                "appIsLocked": SessionLockStore.shared.isLockDueNow,
                "sheetWouldPresent": handled && !SessionLockStore.shared.isLockDueNow,
            ]
        }
    }

    /// `debug.backup.destinations`: the saved mounted-folder destinations.
    static func destinations(params: [String: Any]) async throws -> Any {
        try await MainActor.run { () -> [String: Any] in
            if let select = params["select"] as? [String] {
                BackupDestinations.setSelected(select.compactMap(UUID.init(uuidString:)))
            }
            var result: [String: Any] = [
                "mounts": MountedFoldersManager.shared.entries.map { ["id": $0.id.uuidString, "name": $0.name] },
                "selectedIds": BackupDestinations.selectedMountIds().map(\.uuidString),
                "packagesInDestinations": BackupDestinations.listPackages().map(\.lastPathComponent),
            ]
            if let deliver = params["deliver"] as? String {
                let package = URL(fileURLWithPath: deliver)
                result["delivered"] = try BackupDestinations.selectedFolders().map { folder in
                    try BackupDelivery.copy(package, toFolder: folder.url).path
                }
            }
            return result
        }
    }
}
#endif
