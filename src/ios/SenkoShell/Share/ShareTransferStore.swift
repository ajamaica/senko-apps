import Foundation
import UserNotifications
import os

enum SharedContainerStore {
    static let appGroupID = "group.com.usesenko.app"
    static let inlineTextLimit = 1000
    static let openAppFallbackNotificationID = "share-open-fallback"
    static let notificationRouteKey = "senkoRoute"
    static let shareRoute = "share"
    private static let recordKey = "pendingShare"
    private static let access = NSRecursiveLock()
    private static let log = Logger(subsystem: "com.usesenko.app", category: "ShareTransfer")

    static var sharedDefaults: UserDefaults? {
        #if targetEnvironment(macCatalyst)
        .standard
        #else
        UserDefaults(suiteName: appGroupID)
        #endif
    }
    static var sharedFileDirectory: URL? {
        #if targetEnvironment(macCatalyst)
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("SenkoAppGroup/ShareExtension", isDirectory: true)
        #else
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID)?
            .appendingPathComponent("ShareExtension", isDirectory: true)
        #endif
    }

    static func savePendingShare(_ share: PendingShare) {
        access.lock(); defer { access.unlock() }
        guard let defaults = sharedDefaults else { return }
        do {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            defaults.set(try encoder.encode(share), forKey: recordKey)
        } catch { log.error("Cannot encode pending share: \(error.localizedDescription, privacy: .public)") }
    }

    static func loadPendingShare() -> PendingShare? {
        access.lock(); defer { access.unlock() }
        guard let data = sharedDefaults?.data(forKey: recordKey) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(PendingShare.self, from: data)
    }

    /// Adds to a share still waiting for the app, when both came from the Senko icon. A row's share
    /// ("Open in Senko", "Ask Senko") stands alone: it replaces what waits and nothing joins it.
    static func commitPendingShare(_ items: [PendingShare.Item], action: PendingShare.Action? = nil) -> Bool {
        access.lock(); defer { access.unlock() }
        guard !items.isEmpty, sharedDefaults != nil else { return false }
        let now = Date()
        var combined = items
        if action == nil, let previous = loadPendingShare(), previous.action == nil,
           now.timeIntervalSince(previous.timestamp) < 300 {
            combined = previous.items + items
        }
        savePendingShare(PendingShare(items: combined, timestamp: now, action: action))
        return true
    }

    static func clearPendingShare() {
        access.lock(); defer { access.unlock() }
        sharedDefaults?.removeObject(forKey: recordKey)
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [openAppFallbackNotificationID])
    }

    static func stageText(_ text: String) -> PendingShare.Item? {
        if text.count <= inlineTextLimit { return .init(kind: .inlineText, value: text) }
        return stageAttachment(Data(text.utf8), fileName: "shared-text-\(UUID().uuidString.prefix(8)).txt")
    }

    static func stageAttachment(_ data: Data, fileName: String) -> PendingShare.Item? {
        access.lock(); defer { access.unlock() }
        guard let destination = destination(named: fileName) else { return nil }
        do {
            try data.write(to: destination, options: .atomic)
            return .init(kind: .attachment, value: fileName)
        } catch {
            log.error("Cannot stage shared data: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    static func stageAttachment(copying url: URL, fileName: String) -> PendingShare.Item? {
        access.lock(); defer { access.unlock() }
        guard let destination = destination(named: fileName) else { return nil }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            try FileManager.default.copyItem(at: url, to: destination)
            return .init(kind: .attachment, value: fileName)
        } catch {
            log.error("Cannot copy shared file: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    // MARK: Save to Senko Files

    /// Where "Save to Senko Files" leaves files for the app: one folder per share, so names stay as they were.
    static var savedFilesDirectory: URL? {
        #if targetEnvironment(macCatalyst)
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("SenkoAppGroup/SavedToFiles", isDirectory: true)
        #else
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID)?
            .appendingPathComponent("SavedToFiles", isDirectory: true)
        #endif
    }

    static func stageSavedFile(_ data: Data, fileName: String, batch: String) -> Bool {
        guard let destination = savedDestination(named: fileName, batch: batch) else { return false }
        do { try data.write(to: destination, options: .atomic); return true }
        catch {
            log.error("Cannot stage saved data: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    static func stageSavedFile(copying url: URL, fileName: String, batch: String) -> Bool {
        guard let destination = savedDestination(named: fileName, batch: batch) else { return false }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do { try FileManager.default.copyItem(at: url, to: destination); return true }
        catch {
            log.error("Cannot copy saved file: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    /// A free name in the share's folder: "Report.pdf", then "Report 2.pdf".
    private static func savedDestination(named name: String, batch: String) -> URL? {
        guard validName(name), validName(batch), let root = savedFilesDirectory else { return nil }
        let directory = root.appendingPathComponent(batch, isDirectory: true)
        do { try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true) }
        catch {
            log.error("Cannot create saved files directory: \(error.localizedDescription, privacy: .public)")
            return nil
        }
        return freeURL(for: name, in: directory)
    }

    /// `name` in `directory`, or the first "name 2", "name 3"… that isn't taken.
    static func freeURL(for name: String, in directory: URL) -> URL {
        let first = directory.appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: first.path) else { return first }
        let suffix = first.pathExtension.isEmpty ? "" : "." + first.pathExtension
        let stem = first.deletingPathExtension().lastPathComponent
        var number = 2
        while true {
            let candidate = directory.appendingPathComponent("\(stem) \(number)\(suffix)")
            if !FileManager.default.fileExists(atPath: candidate.path) { return candidate }
            number += 1
        }
    }

    private static func validName(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && !name.contains("/") && !name.contains("\0")
    }

    private static func destination(named name: String) -> URL? {
        guard validName(name), let directory = sharedFileDirectory else { return nil }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            return directory.appendingPathComponent(name)
        } catch {
            log.error("Cannot create share transfer directory: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    static func cleanSharedFiles() {
        access.lock(); defer { access.unlock() }
        guard let directory = sharedFileDirectory,
              let children = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return }
        for child in children {
            do { try FileManager.default.removeItem(at: child) }
            catch { log.error("Cannot remove staged share: \(error.localizedDescription, privacy: .public)") }
        }
    }
}
