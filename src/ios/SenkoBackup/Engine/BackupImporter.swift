import CryptoKit
import Foundation

private let logger = AppLogger(category: "Backup")

struct BackupImportOptions {
    /// nil = every category in the manifest this build knows.
    var categories: [BackupCategory]?
    /// Diagnostics only.
    var skipIntegrityCheck = false
    var passphrase: String?
}

struct BackupCategoryReport: Equatable {
    var imported = 0
    var updated = 0
    var skipped = 0
    var unreadable = 0
    var filesWritten = 0
    var bytesWritten: Int64 = 0
    var sizeSkippedInPackage = 0
    var notDownloadedInPackage = 0
    var missingBlobs = 0
    var credentialsRestored = 0
    var credentialsKept = 0
    /// Connected services that came back waiting for the user's review.
    var waitingForReview = 0
    /// Names (never values) of what this category left out: connected services
    /// a review could not show, environment variables a backup may not set.
    var notRestoredNames: [String] = []
    var failed: String?
}

struct BackupImportReport {
    var backupId = ""
    var createdAt = Date(timeIntervalSince1970: 0)
    var sourcePlatform = "unknown"
    var integrityChecked = 0
    var integrityFailed: [String] = []
    var rolledBack: [BackupCategory] = []
    var wasEncrypted = false
    var warnings: [String] = []
    var duration: TimeInterval = 0
    var categories: [BackupCategory: BackupCategoryReport] = [:]

    var totalImported: Int { categories.values.reduce(0) { $0 + $1.imported } }
    var totalUpdated: Int { categories.values.reduce(0) { $0 + $1.updated } }
    var totalSkipped: Int { categories.values.reduce(0) { $0 + $1.skipped } }
    var totalUnreadable: Int { categories.values.reduce(0) { $0 + $1.unreadable } }
}

/// Restores a package in Merge mode: nothing local is deleted, and conflicts
/// resolve per category (see BackupImporter+Categories).
///
/// Order: space preflight (from the archive's own directory, before anything
/// is unpacked) → unpack → manifest → format → integrity → decryption →
/// categories in restore order, each with its rollback snapshot.
final class BackupImporter {
    let packageURL: URL
    let options: BackupImportOptions
    let progress: BackupProgressHandler
    let fm = FileManager.default

    var root: URL!
    var fileIndex: [BackupFileIndexEntry] = []
    var dataDirectory: URL { root.appendingPathComponent("data", isDirectory: true) }

    init(packageURL: URL, options: BackupImportOptions, progress: @escaping BackupProgressHandler = { _ in }) {
        self.packageURL = packageURL
        self.options = options
        self.progress = progress
    }

    // MARK: - Inspect

    /// The manifest, read straight from the archive's central directory
    /// (bare or wrapped). No format check, no integrity pass, no passphrase.
    static func inspect(_ url: URL) throws -> BackupManifest {
        let reader = try BackupZipReader(url: url)
        guard let entry = reader.entry(named: "manifest.json") else { throw BackupError.missingManifest }
        let data = try reader.data(of: entry, limit: 16 * 1024 * 1024)
        do {
            return try BackupJSON.decode(BackupManifest.self, from: data)
        } catch {
            throw BackupError.unreadablePackage(error.localizedDescription)
        }
    }

    // MARK: - Run

    func run() async throws -> BackupImportReport {
        try BackupActivityLock.shared.acquire(.restore)
        defer { BackupActivityLock.shared.release() }
        let assertion = await BackupExporter.beginBackgroundAssertion("SenkoBackupRestore")
        defer { Task { @MainActor in BackupExporter.endBackgroundAssertion(assertion) } }
        let started = Date()
        let work = fm.temporaryDirectory.appendingPathComponent("senkobak-import-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: work) }

        progress(.permanent(AppLocalized("Opening backup…")))
        let reader = try BackupZipReader(url: packageURL)
        // Refuse a package that can't fit before unpacking any of it.
        let peeked = reader.entry(named: "manifest.json").flatMap { try? reader.data(of: $0, limit: 16 * 1024 * 1024) }
            .flatMap { try? BackupJSON.decode(BackupManifest.self, from: $0) }
        if let peeked, !BackupFormat.accepts(peeked.format) {
            throw BackupError.incompatibleFormat(found: peeked.format, supported: BackupFormat.current)
        }
        progress(.permanent(AppLocalized("Checking free space…")))
        try Self.checkSpace(unpackedBytes: Int64(clamping: reader.uncompressedTotal),
                            categoryBytes: peeked?.totalCategoryBytes ?? 0)
        try reader.extractAll(to: work)
        root = Self.packageRoot(in: work)

        progress(.permanent(AppLocalized("Reading manifest…")))
        let manifestURL = root.appendingPathComponent("manifest.json")
        guard let raw = try? Data(contentsOf: manifestURL) else { throw BackupError.missingManifest }
        let manifest: BackupManifest
        do {
            manifest = try BackupJSON.decode(BackupManifest.self, from: raw)
        } catch {
            throw BackupError.unreadablePackage(error.localizedDescription)
        }
        guard BackupFormat.accepts(manifest.format) else {
            throw BackupError.incompatibleFormat(found: manifest.format, supported: BackupFormat.current)
        }

        var report = BackupImportReport(backupId: manifest.backupId, createdAt: manifest.createdAt,
                                        sourcePlatform: manifest.app.platform, wasEncrypted: manifest.isEncrypted)
        if !options.skipIntegrityCheck {
            progress(.permanent(AppLocalized("Verifying…")))
            let failures = Self.verifyIntegrity(root: root, integrity: manifest.integrity)
            report.integrityChecked = manifest.integrity.count
            report.integrityFailed = failures
            if !failures.isEmpty {
                throw BackupError.integrityFailed(count: failures.count, firstPaths: Array(failures.prefix(3)))
            }
        }

        if let encryption = manifest.encryption {
            progress(.permanent(AppLocalized("Decrypting…")))
            let keys = try Self.unlock(encryption: encryption, passphrase: options.passphrase)
            let sidecar = (try? String(contentsOf: root.appendingPathComponent("manifest.mac"), encoding: .utf8))
            try BackupManifestAuth.verify(raw: raw, manifest: manifest, sidecar: sidecar, keys: keys)
            try Self.decryptMembers(root: root, keys: keys)
        } else if Self.containsEncryptedMembers(root: root) {
            throw BackupError.undeclaredEncryption
        }

        fileIndex = BackupIndexAppender.read(root.appendingPathComponent("files.index.jsonl"))
        let selected = (options.categories ?? manifest.knownCategories)
        let order = BackupCategory.restoreOrder.filter { selected.contains($0) && manifest.stat($0) != nil }
        let journal = try BackupRestoreJournal(backupId: manifest.backupId, categories: order)
        defer { journal.close() }

        for category in order {
            try Task.checkCancellation()
            progress(.permanent(String(format: AppLocalized("Restoring %@…"), category.displayName)))
            var categoryReport = BackupCategoryReport()
            var snapshot: URL?
            do {
                snapshot = try await takeSnapshot(category, journal: journal)
                try await restore(category, into: &categoryReport)
                journal.markCompleted(category, snapshot: snapshot)
            } catch is CancellationError {
                if let snapshot { BackupRestoreJournal.rollBack(snapshot) }
                throw CancellationError()
            } catch {
                categoryReport.failed = error.localizedDescription
                logger.error("[Restore] \(category.rawValue) failed: \(error.localizedDescription)")
                if let snapshot, BackupRestoreJournal.rollBack(snapshot) {
                    report.rolledBack.append(category)
                    if category == .providers { await ProviderConfigStore.shared.reloadFromDisk() }
                }
                journal.markCompleted(category, snapshot: nil)
            }
            let tombstones = fileIndex.filter { $0.category == category.rawValue }
            categoryReport.sizeSkippedInPackage = tombstones.filter { $0.skipReason == .size }.count
            categoryReport.notDownloadedInPackage = tombstones.filter { $0.skipReason == .notDownloaded }.count
            report.categories[category] = categoryReport
        }

        progress(.permanent(AppLocalized("Reloading…")))
        await MainActor.run {
            if order.contains(.skills) { SkillStore.shared.reload() }
            if order.contains(.chats) { NotificationCenter.default.post(name: .cloudSyncDidFetchChanges, object: nil) }
        }
        report.duration = Date().timeIntervalSince(started)
        logger.info("[Restore] \(manifest.backupId) imported=\(report.totalImported) updated=\(report.totalUpdated) skipped=\(report.totalSkipped) unreadable=\(report.totalUnreadable) rolledBack=\(report.rolledBack.map(\.rawValue))")
        return report
    }

    // MARK: - Steps

    /// The extraction root, or the single wrapper folder inside it that holds the manifest.
    static func packageRoot(in extracted: URL) -> URL {
        let children = ((try? FileManager.default.contentsOfDirectory(at: extracted, includingPropertiesForKeys: nil)) ?? [])
        if children.count == 1, let only = children.first {
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: only.path, isDirectory: &isDirectory), isDirectory.boolValue,
               FileManager.default.fileExists(atPath: only.appendingPathComponent("manifest.json").path) {
                return only
            }
        }
        return extracted
    }

    /// Paths whose file is missing, unreadable or doesn't match its hash.
    static func verifyIntegrity(root: URL, integrity: [String: String]) -> [String] {
        var failures: [String] = []
        for (path, expected) in integrity.sorted(by: { $0.key < $1.key }) {
            guard let parts = BackupPaths.components(of: path), !parts.isEmpty else { failures.append(path); continue }
            let url = parts.reduce(root) { $0.appendingPathComponent($1) }
            guard let actual = try? autoreleasepool(invoking: { try sha256(of: url) }),
                  actual == expected.lowercased() else {
                failures.append(path)
                continue
            }
        }
        return failures
    }

    static func sha256(of url: URL) throws -> String {
        let input = try FileHandle(forReadingFrom: url)
        defer { try? input.close() }
        var hasher = CryptoKitSHA256()
        while true {
            let chunk = try autoreleasepool { try input.read(upToCount: 4 << 20) ?? Data() }
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        return hasher.hex()
    }

    /// Scheme → passphrase → keys → verifier, in that order, so a wrong
    /// passphrase is reported as such and never as tampering.
    static func unlock(encryption: BackupManifest.Encryption, passphrase: String?) throws -> BackupCrypto.Keys {
        _ = try BackupCrypto.labelPrefix(forScheme: encryption.scheme)
        guard let passphrase, !passphrase.isEmpty else { throw BackupError.passphraseRequired }
        let keys = try BackupCrypto.deriveKeys(passphrase: passphrase, kdf: encryption.kdf, scheme: encryption.scheme)
        guard keys.verifierMatches(encryption.verifier) else { throw BackupError.incorrectPassphrase }
        return keys
    }

    /// Replaces every `<path>.enc` with its plaintext `<path>`.
    static func decryptMembers(root: URL, keys: BackupCrypto.Keys) throws {
        let fm = FileManager.default
        for member in encryptedMembers(root: root) {
            try Task.checkCancellation()
            let source = root.appendingPathComponent(member)
            let target = root.appendingPathComponent(String(member.dropLast(BackupCrypto.encryptedSuffix.count)))
            try autoreleasepool {
                try BackupCrypto.decryptFile(at: source, to: target, key: keys.key(forMember: member), memberPath: member)
            }
            try fm.removeItem(at: source)
        }
    }

    static func containsEncryptedMembers(root: URL) -> Bool { !encryptedMembers(root: root).isEmpty }

    private static func encryptedMembers(root: URL) -> [String] {
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey]) else { return [] }
        var members: [String] = []
        for case let url as URL in walker where url.pathExtension == "enc" {
            if let relative = BackupPaths.relativePath(of: url, under: root) { members.append(relative) }
        }
        return members.sorted()
    }

    /// Needs room to unpack the package plus 1.2× what its categories will write.
    static func checkSpace(unpackedBytes: Int64, categoryBytes: Int64, available: Int64? = nil) throws {
        let needed = unpackedBytes + Int64((Double(categoryBytes) * 1.2).rounded(.up))
        let free = available ?? availableBytes()
        guard let free, free < needed else { return }
        throw BackupError.insufficientSpace(neededBytes: needed, availableBytes: free)
    }

    static func availableBytes() -> Int64? {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return (try? documents.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
            .volumeAvailableCapacityForImportantUsage
    }

    /// The plaintext member at a package-relative path, if the package has it.
    func member(_ path: String) -> URL? {
        let url = root.appendingPathComponent(path)
        return fm.fileExists(atPath: url.path) ? url : nil
    }
}

/// A streaming SHA-256 that reports lowercase hex.
struct CryptoKitSHA256 {
    private var hasher = SHA256()
    mutating func update(data: Data) { hasher.update(data: data) }
    func hex() -> String { BackupZipWriter.hex(hasher.finalize()) }
}
