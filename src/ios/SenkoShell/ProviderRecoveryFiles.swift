import Foundation
import Darwin

/// File operations shared by reset preparation and recovery. Links are copied,
/// never traversed, so a mounted folder cannot expand the recovery snapshot.
enum ProviderRecoveryFiles {
    static let folders = ["memory", "skills", "shared"]
    private static let manager = FileManager.default

    static func snapshot(root: URL, backup: URL) throws -> (files: Int, bytes: Int64) {
        try directory(backup)
        for name in folders {
            let source = root.appendingPathComponent(name)
            let target = backup.appendingPathComponent(name)
            if try exists(source) { try merge(source, into: target) }
            else { try directory(target) }
        }
        return try inventory(backup)
    }

    static func restore(backup: URL, root: URL) throws {
        for name in folders {
            let source = backup.appendingPathComponent(name)
            if try exists(source) { try merge(source, into: root.appendingPathComponent(name)) }
        }
    }

    /// Every saved path must survive, including empty directories. Counts alone
    /// would accept unrelated live files in place of missing recovery files.
    static func containsSnapshot(root: URL, backup: URL) throws -> Bool {
        guard try exists(backup) else { return false }
        for name in folders {
            let source = backup.appendingPathComponent(name)
            if try exists(source), try !contains(source, at: root.appendingPathComponent(name)) { return false }
        }
        return true
    }

    static func exists(_ url: URL) throws -> Bool {
        do { _ = try attributes(url); return true }
        catch let error as NSError where error.domain == NSCocoaErrorDomain &&
            (error.code == NSFileNoSuchFileError || error.code == NSFileReadNoSuchFileError) { return false }
    }

    private static func attributes(_ url: URL) throws -> [FileAttributeKey: Any] {
        try manager.attributesOfItem(atPath: url.path)
    }

    private static func directory(_ url: URL) throws {
        if try exists(url) {
            guard try attributes(url)[.type] as? FileAttributeType == .typeDirectory else {
                throw CocoaError(.fileWriteFileExists)
            }
        } else {
            try manager.createDirectory(at: url, withIntermediateDirectories: true)
        }
    }

    private static func children(_ url: URL) throws -> [URL] {
        try manager.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)
    }

    private static func merge(_ source: URL, into target: URL) throws {
        let saved = try attributes(source)
        if saved[.type] as? FileAttributeType == .typeDirectory {
            try directory(target)
            for child in try children(source) {
                try merge(child, into: target.appendingPathComponent(child.lastPathComponent))
            }
            return
        }
        if try exists(target) {
            let live = try attributes(target)
            guard live[.type] as? FileAttributeType == saved[.type] as? FileAttributeType else {
                throw CocoaError(.fileWriteFileExists)
            }
            if let liveDate = live[.modificationDate] as? Date,
               let savedDate = saved[.modificationDate] as? Date, liveDate >= savedDate { return }
        }
        try directory(target.deletingLastPathComponent())
        let temporary = target.deletingLastPathComponent().appendingPathComponent(".senko-recovery-" + UUID().uuidString)
        defer { try? manager.removeItem(at: temporary) }
        try manager.copyItem(at: source, to: temporary)
        // rename replaces a leaf atomically, retaining the destination if it fails.
        guard rename(temporary.path, target.path) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }

    private static func contains(_ source: URL, at target: URL) throws -> Bool {
        guard try exists(target) else { return false }
        let saved = try attributes(source), live = try attributes(target)
        guard saved[.type] as? FileAttributeType == live[.type] as? FileAttributeType else { return false }
        if saved[.type] as? FileAttributeType == .typeDirectory {
            for child in try children(source) {
                if try !contains(child, at: target.appendingPathComponent(child.lastPathComponent)) { return false }
            }
            return true
        }
        // A newer live file is intentionally preserved, even if its size changed.
        if let a = live[.modificationDate] as? Date, let b = saved[.modificationDate] as? Date, a >= b { return true }
        return false
    }

    private static func inventory(_ root: URL) throws -> (files: Int, bytes: Int64) {
        var files = 0, bytes: Int64 = 0
        for child in try children(root) {
            let info = try attributes(child)
            if info[.type] as? FileAttributeType == .typeDirectory {
                let nested = try inventory(child)
                files += nested.files; bytes += nested.bytes
            } else {
                files += 1; bytes += (info[.size] as? NSNumber)?.int64Value ?? 0
            }
        }
        return (files, bytes)
    }
}
