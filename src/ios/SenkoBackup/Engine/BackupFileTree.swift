import CryptoKit
import Foundation

/// Content-addressed blob storage in an export's staging tree:
/// `blobs/<first two hex>/<sha256>`, each unique content stored once.
final class BackupBlobStore {
    enum Outcome: Equatable {
        case stored(sha256: String, size: Int64)
        case duplicate(sha256: String, size: Int64)
    }

    let stagingRoot: URL
    private(set) var known: [String: Int64] = [:]
    private var tempCounter = 0

    init(stagingRoot: URL) {
        self.stagingRoot = stagingRoot
    }

    func blobURL(_ sha: String) -> URL {
        stagingRoot.appendingPathComponent("blobs/\(sha.prefix(2))/\(sha)")
    }

    /// Re-adopts blobs an interrupted run already stored, trusting only those
    /// that are both listed and present with the listed size.
    func adopt(sha: String, size: Int64) {
        guard known[sha] == nil else { return }
        let attributes = try? FileManager.default.attributesOfItem(atPath: blobURL(sha).path)
        if let stored = (attributes?[.size] as? NSNumber)?.int64Value, stored == size { known[sha] = size }
    }

    /// Hashes and (if new) stores the file in one read pass.
    func add(fileAt source: URL) throws -> Outcome {
        let fm = FileManager.default
        let tempDirectory = stagingRoot.appendingPathComponent("blobs/.incoming", isDirectory: true)
        try fm.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
        tempCounter += 1
        let temp = tempDirectory.appendingPathComponent("\(ProcessInfo.processInfo.globallyUniqueString)-\(tempCounter)")
        fm.createFile(atPath: temp.path, contents: nil)
        defer { try? fm.removeItem(at: temp) }

        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        let output = try FileHandle(forWritingTo: temp)
        var hasher = SHA256()
        var size: Int64 = 0
        do {
            while true {
                let chunk = try autoreleasepool { try input.read(upToCount: 1 << 20) ?? Data() }
                if chunk.isEmpty { break }
                hasher.update(data: chunk)
                try output.write(contentsOf: chunk)
                size += Int64(chunk.count)
            }
            try output.close()
        } catch {
            try? output.close()
            throw error
        }
        let sha = BackupZipWriter.hex(hasher.finalize())
        if known[sha] != nil { return .duplicate(sha256: sha, size: size) }
        let destination = blobURL(sha)
        try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        if fm.fileExists(atPath: destination.path) { try fm.removeItem(at: destination) }
        try fm.moveItem(at: temp, to: destination)
        known[sha] = size
        return .stored(sha256: sha, size: size)
    }
}

/// Appends lines to `files.index.jsonl`, which survives an interrupted run so a
/// resume can rediscover what was already stored.
final class BackupIndexAppender {
    let url: URL
    private let handle: FileHandle
    private let encoder = BackupJSON.encoder()

    init(url: URL) throws {
        self.url = url
        if !FileManager.default.fileExists(atPath: url.path) { try Data().write(to: url) }
        handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
    }

    deinit { try? handle.close() }

    func append(_ entry: BackupFileIndexEntry) throws {
        var line = try encoder.encode(entry)
        line.append(0x0A)
        try handle.write(contentsOf: line)
    }

    func close() { try? handle.close() }

    static func read(_ url: URL) -> [BackupFileIndexEntry] {
        var entries: [BackupFileIndexEntry] = []
        let decoder = BackupJSON.decoder()
        try? BackupJSONLReader.forEachLine(in: url) { line in
            if let entry = try? decoder.decode(BackupFileIndexEntry.self, from: line) { entries.append(entry) }
        }
        return entries
    }
}

/// Walks a directory into blobs and index entries (§3.4 of the format notes):
/// skips dot-files and earlier backups, records every directory, tombstones
/// what can't be included, and never packages a cloud placeholder as an empty
/// file.
final class BackupFileTreeExporter {
    struct Result {
        var filesIncluded = 0
        var bytesIncluded: Int64 = 0
        var filesSkipped = 0
        var bytesSkipped: Int64 = 0
        var skipped: [(path: String, size: Int64)] = []
        var filesAfterSnapshot = 0
    }

    let blobs: BackupBlobStore
    let index: BackupIndexAppender
    let snapshotAt: Date
    /// nil = unlimited; 0 = no file contents.
    let maxFileBytes: Int64?
    var placeholderTimeout: TimeInterval = 20
    var pressure: BackupMemoryPressure?

    init(blobs: BackupBlobStore, index: BackupIndexAppender, snapshotAt: Date, maxFileBytes: Int64?) {
        self.blobs = blobs
        self.index = index
        self.snapshotAt = snapshotAt
        self.maxFileBytes = maxFileBytes
    }

    /// Exports everything under `root` as `<logicalPrefix>/<relative path>`.
    func export(root: URL, logicalPrefix: String, category: BackupCategory) throws -> Result {
        var result = Result()
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: root.path, isDirectory: &isDirectory), isDirectory.boolValue,
              !BackupPaths.isSymlink(root) else { return result }
        try walk(directory: root, relative: [], logicalPrefix: logicalPrefix, category: category, result: &result)
        return result
    }

    private func walk(directory: URL, relative: [String], logicalPrefix: String, category: BackupCategory,
                      result: inout Result) throws {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey,
                                      .contentModificationDateKey, .isUbiquitousItemKey,
                                      .ubiquitousItemDownloadingStatusKey]
        let children = ((try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys, options: [])) ?? [])
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        for child in children {
            try Task.checkCancellation()
            pressure?.yieldIfNeeded()
            let name = child.lastPathComponent
            let path = relative + [name]
            let logical = ([logicalPrefix] + path).joined(separator: "/")
            if name.hasPrefix(".") {
                try exportLegacyPlaceholder(child, path: path, logicalPrefix: logicalPrefix, category: category,
                                            result: &result)
                continue
            }
            if Self.isBackupArtifact(path) { continue }
            let values = try? child.resourceValues(forKeys: Set(keys))
            if values?.isSymbolicLink == true { continue }
            if values?.isDirectory == true {
                try index.append(.directory(logical, category: category))
                try walk(directory: child, relative: path, logicalPrefix: logicalPrefix, category: category, result: &result)
                continue
            }
            guard values?.isRegularFile == true else { continue }
            if let modified = values?.contentModificationDate, modified.timeIntervalSince(snapshotAt) > 1 {
                result.filesAfterSnapshot += 1
                continue
            }
            let size = Int64(values?.fileSize ?? 0)
            if values?.isUbiquitousItem == true, values?.ubiquitousItemDownloadingStatus != .current,
               !waitForDownload(child) {
                try index.append(.tombstone(logical, size: size, reason: .notDownloaded, category: category))
                record(skip: logical, size: size, into: &result)
                continue
            }
            try exportFile(child, logical: logical, size: size, category: category, result: &result)
        }
    }

    private func exportFile(_ url: URL, logical: String, size: Int64, category: BackupCategory, result: inout Result) throws {
        if let cap = maxFileBytes, size > cap {
            try index.append(.tombstone(logical, size: size, reason: .size, category: category))
            record(skip: logical, size: size, into: &result)
            return
        }
        do {
            let outcome = try autoreleasepool { try blobs.add(fileAt: url) }
            switch outcome {
            case .stored(let sha, let stored), .duplicate(let sha, let stored):
                // A file that grew past the cap while being read is still a size skip.
                if let cap = maxFileBytes, stored > cap {
                    try index.append(.tombstone(logical, size: stored, reason: .size, category: category))
                    record(skip: logical, size: stored, into: &result)
                    return
                }
                try index.append(.file(logical, size: stored, sha256: sha, category: category))
                result.filesIncluded += 1
                result.bytesIncluded += stored
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            try index.append(.tombstone(logical, size: size, reason: .unreadable, category: category))
            record(skip: logical, size: size, into: &result)
        }
    }

    /// Old-style iCloud stubs (`.name.icloud`) stand for a file that isn't local.
    private func exportLegacyPlaceholder(_ stub: URL, path: [String], logicalPrefix: String, category: BackupCategory,
                                         result: inout Result) throws {
        let stubName = stub.lastPathComponent
        guard stubName.hasSuffix(".icloud"), stubName.count > ".x.icloud".count - 1 else { return }
        let realName = String(stubName.dropFirst().dropLast(".icloud".count))
        guard !realName.isEmpty, !Self.isBackupArtifact(Array(path.dropLast()) + [realName]) else { return }
        let real = stub.deletingLastPathComponent().appendingPathComponent(realName)
        let logical = ([logicalPrefix] + path.dropLast() + [realName]).joined(separator: "/")
        if FileManager.default.fileExists(atPath: real.path) { return } // exported under its own name
        try? FileManager.default.startDownloadingUbiquitousItem(at: real)
        if waitForDownload(real), let size = (try? real.resourceValues(forKeys: [.fileSizeKey]))?.fileSize {
            try exportFile(real, logical: logical, size: Int64(size), category: category, result: &result)
            return
        }
        let size = Int64((try? real.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
        try index.append(.tombstone(logical, size: size, reason: .notDownloaded, category: category))
        record(skip: logical, size: size, into: &result)
    }

    /// Requests the download and waits a bounded time for the bytes to be local.
    private func waitForDownload(_ url: URL) -> Bool {
        try? FileManager.default.startDownloadingUbiquitousItem(at: url)
        let deadline = Date().addingTimeInterval(placeholderTimeout)
        while Date() < deadline {
            var fresh = url
            fresh.removeAllCachedResourceValues()
            let status = (try? fresh.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]))?.ubiquitousItemDownloadingStatus
            if status == .current || (status == nil && FileManager.default.fileExists(atPath: url.path)) { return true }
            if Task.isCancelled { return false }
            Thread.sleep(forTimeInterval: 0.25)
        }
        return false
    }

    private func record(skip path: String, size: Int64, into result: inout Result) {
        result.filesSkipped += 1
        result.bytesSkipped += size
        result.skipped.append((path, size))
    }

    /// `*.senkobak`, `*.minisbak`, or anything under a top-level `Backups` folder.
    static func isBackupArtifact(_ relative: [String]) -> Bool {
        if relative.first == "Backups" { return true }
        guard let last = relative.last else { return false }
        let ext = (last as NSString).pathExtension.lowercased()
        return ext == "senkobak" || ext == "minisbak"
    }
}

/// Slows a long walk down while the system reports memory pressure, so a large
/// export is paced rather than killed.
final class BackupMemoryPressure {
    private let source: DispatchSourceMemoryPressure
    private let lock = NSLock()
    private var underPressure = false

    init() {
        source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical, .normal], queue: .global(qos: .utility))
        source.setEventHandler { [weak self] in
            guard let self else { return }
            let event = self.source.data
            self.lock.lock()
            self.underPressure = !event.contains(.normal)
            self.lock.unlock()
        }
        source.activate()
    }

    deinit { source.cancel() }

    func yieldIfNeeded() {
        lock.lock()
        let pressed = underPressure
        lock.unlock()
        if pressed { Thread.sleep(forTimeInterval: 0.2) }
    }
}
