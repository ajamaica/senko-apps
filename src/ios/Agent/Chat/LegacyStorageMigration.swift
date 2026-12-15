import Foundation
import os

/// One-time renames of host storage that still carried the old "minis" names.
///
/// Runs first thing at launch (SenkoApp's first stored property), before
/// ChatStore, the file router or the sync engines open anything. Every step is
/// idempotent and only moves an item onto a free name, so a relaunch, or a
/// launch after a partial run, finishes the job without touching data that is
/// already in place. Nothing here throws: a step that fails leaves the old item
/// where it was and is retried next launch.
///
///   SenkoChat/minis/                 → merged into SenkoChat/senko/
///   SenkoChat/minis.db (-wal, -shm)  → SenkoChat/senko.db
///   SenkoChat/minis-config-audit.db  → SenkoChat/senko-config-audit.db
///   UserDefaults permissions.minisConfig.enabled → permissions.senkoConfig.enabled
///
/// SenkoChat/minis/ held the runtime's per-chat files (attachments, workspace,
/// offloads, browser) while ChatStore's message media had already moved to
/// SenkoChat/senko/ — merging gives both one directory again.
enum LegacyStorageMigration {
    private static let log = Logger(subsystem: "com.usesenko.app", category: "LegacyStorageMigration")

    static let chatDatabaseName = "senko.db"
    static let legacyChatDatabaseName = "minis.db"
    static let configAuditDatabaseName = "senko-config-audit.db"
    static let legacyConfigAuditDatabaseName = "minis-config-audit.db"

    static func runAtLaunch() {
        guard let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first else { return }
        run(library: library, defaults: .standard)
    }

    static func run(library: URL, defaults: UserDefaults) {
        let chat = library.appendingPathComponent("SenkoChat", isDirectory: true)
        mergeDirectory(chat.appendingPathComponent("minis", isDirectory: true),
                       into: chat.appendingPathComponent("senko", isDirectory: true))
        moveDatabase(chat.appendingPathComponent(legacyChatDatabaseName),
                     to: chat.appendingPathComponent(chatDatabaseName))
        moveDatabase(chat.appendingPathComponent(legacyConfigAuditDatabaseName),
                     to: chat.appendingPathComponent(configAuditDatabaseName))
        moveDefault("permissions.minisConfig.enabled", to: "permissions.senkoConfig.enabled", in: defaults)
    }

    /// The chat database to open in `base` (Library/SenkoChat). This is
    /// senko.db unless a legacy minis.db could not be renamed yet; opening a
    /// fresh senko.db then would hide the user's chats and block the retry.
    static func chatDatabase(in base: URL) -> URL {
        resolved(base.appendingPathComponent(chatDatabaseName), legacy: base.appendingPathComponent(legacyChatDatabaseName))
    }

    static func configAuditDatabase(in base: URL) -> URL {
        resolved(base.appendingPathComponent(configAuditDatabaseName),
                 legacy: base.appendingPathComponent(legacyConfigAuditDatabaseName))
    }

    private static func resolved(_ url: URL, legacy: URL) -> URL {
        let fm = FileManager.default
        return !fm.fileExists(atPath: url.path) && fm.fileExists(atPath: legacy.path) ? legacy : url
    }

    /// Moves every entry of `old` that is missing from `new`, recursing into
    /// directories present in both. An entry present in both stays put in `old`
    /// (the new copy wins); `old` is removed once it is empty.
    static func mergeDirectory(_ old: URL, into new: URL) {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: old.path, isDirectory: &isDir), isDir.boolValue else { return }
        if !fm.fileExists(atPath: new.path) {
            do { try fm.moveItem(at: old, to: new); log.info("moved \(old.lastPathComponent, privacy: .public) to \(new.lastPathComponent, privacy: .public)") }
            catch { log.error("move \(old.path, privacy: .public) failed: \(error.localizedDescription, privacy: .public)") }
            return
        }
        guard let entries = try? fm.contentsOfDirectory(at: old, includingPropertiesForKeys: [.isDirectoryKey]) else { return }
        for entry in entries {
            let target = new.appendingPathComponent(entry.lastPathComponent)
            let entryIsDir = (try? entry.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            var targetIsDir: ObjCBool = false
            if fm.fileExists(atPath: target.path, isDirectory: &targetIsDir) {
                if entryIsDir && targetIsDir.boolValue { mergeDirectory(entry, into: target) }
                continue
            }
            do { try fm.moveItem(at: entry, to: target) }
            catch { log.error("move \(entry.path, privacy: .public) failed: \(error.localizedDescription, privacy: .public)") }
        }
        if (try? fm.contentsOfDirectory(atPath: old.path))?.isEmpty == true { try? fm.removeItem(at: old) }
    }

    /// Renames a SQLite database with its -wal/-shm sidecars, only when the
    /// new name is free. Sidecars move first so the main file is never visible
    /// under the new name without its WAL; a failure rolls them back.
    static func moveDatabase(_ old: URL, to new: URL) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: old.path), !fm.fileExists(atPath: new.path) else { return }
        var moved: [(URL, URL)] = []
        do {
            for suffix in ["-wal", "-shm"] {
                let from = URL(fileURLWithPath: old.path + suffix), to = URL(fileURLWithPath: new.path + suffix)
                // Sidecars without their main file are stale; they would be read as this database's WAL.
                if fm.fileExists(atPath: to.path) { try fm.removeItem(at: to) }
                guard fm.fileExists(atPath: from.path) else { continue }
                try fm.moveItem(at: from, to: to)
                moved.append((from, to))
            }
            try fm.moveItem(at: old, to: new)
            log.info("renamed \(old.lastPathComponent, privacy: .public) to \(new.lastPathComponent, privacy: .public)")
        } catch {
            for (from, to) in moved.reversed() { try? fm.moveItem(at: to, to: from) }
            log.error("rename \(old.lastPathComponent, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    static func moveDefault(_ old: String, to new: String, in defaults: UserDefaults) {
        guard let value = defaults.object(forKey: old) else { return }
        if defaults.object(forKey: new) == nil { defaults.set(value, forKey: new) }
        defaults.removeObject(forKey: old)
    }
}
