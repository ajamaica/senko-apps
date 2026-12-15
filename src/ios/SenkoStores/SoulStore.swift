import Foundation

extension Notification.Name {
    /// Posted on the main thread whenever `SOUL.md` is saved, synced or re-read.
    static let soulMdChanged = Notification.Name("SenkoSoulMdChanged")
}

/// `SOUL.md`: the assistant's name, icon, style, language and personality,
/// one file shared by every session, next to the memory files.
enum SoulStore {
    static let syncRecordType = "SoulV2"
    static let syncRecordId = "soul"

    /// Written when the file is missing and by "Restore default". Inbound sync
    /// compares against these exact bytes, so changing them is a migration.
    static let defaultContent = "---\nname: \"Senko\"\nstyle: \"\"\nlang: \"auto\"\n---\n"

    /// Shared with Android.
    static let bodyTokenLimit = 2000

    nonisolated static var fileURL: URL {
        SenkoPaths.memory.appendingPathComponent("SOUL.md")
    }

    // MARK: - Reading

    /// The parsed file, or nil when it is missing, unreadable or a link. The
    /// guest can write the memory folder, so the file is never read through a link.
    nonisolated static func load() -> SoulFile? {
        guard let text = GuestFolderFile.text(at: fileURL) else { return nil }
        return SoulMDParser.parse(text)
    }

    private static let cacheLock = NSLock()
    nonisolated(unsafe) private static var cache = SoulMetadata.default

    /// The last metadata read or written, for synchronous UI reads.
    nonisolated static var cachedMetadata: SoulMetadata {
        cacheLock.withLock { cache }
    }

    private static func setCache(_ metadata: SoulMetadata) {
        cacheLock.withLock { cache = metadata }
    }

    // MARK: - Writing

    @MainActor
    static func save(_ file: SoulFile) throws {
        try write(Data(SoulMDParser.serialize(file).utf8))
        setCache(file.metadata)
        announce()
        Task { await ChatStore.shared.markDirty(recordType: syncRecordType, recordId: syncRecordId) }
    }

    @MainActor
    static func refreshCache() {
        setCache(load()?.metadata ?? .default)
        announce()
    }

    /// Seeds the default file on first launch. Never overwrites a real file;
    /// a link the guest left at the name is replaced.
    @MainActor
    static func ensureExists() {
        guard !GuestFolderFile.isPlainFile(fileURL) else { return }
        try? write(Data(defaultContent.utf8))
    }

    /// Applies an inbound `SoulV2` record. The file's mtime is the sync clock,
    /// so a written file takes the remote time. Never queues an upload.
    @MainActor
    static func applyRemoteContent(_ text: String, remoteUpdatedAt: Date) {
        let fm = FileManager.default
        let url = fileURL
        let read = GuestFolderFile.read(at: url)
        // A local file that is there but was not read (too large) may be newer: keep it.
        if read.blocksUpdate { return }
        var local: Data?
        if case .bytes(let data) = read { local = data }
        if local != nil, let mtime = (try? fm.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date,
           mtime > remoteUpdatedAt {
            return
        }
        let incoming = Data(text.utf8)
        if local == incoming { return }
        if text == defaultContent, let local, local != Data(defaultContent.utf8) { return }
        do {
            try write(incoming)
            try fm.setAttributes([.modificationDate: remoteUpdatedAt], ofItemAtPath: url.path)
        } catch {
            AppLogger(category: "Soul").warning("[Soul] inbound apply failed: \(error.localizedDescription)")
            return
        }
        setCache(SoulMDParser.parse(text).metadata)
        announce()
    }

    private static func write(_ data: Data) throws {
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try GuestFolderFile.write(data, to: fileURL)
    }

    private static func announce() {
        if Thread.isMainThread {
            NotificationCenter.default.post(name: .soulMdChanged, object: nil)
        } else {
            DispatchQueue.main.async { NotificationCenter.default.post(name: .soulMdChanged, object: nil) }
        }
    }

    // MARK: - Body budget

    /// One token per CJK ideograph, kana, hangul or jamo, and per CJK or
    /// full-width punctuation mark; one per run of any other non-space text.
    static func tokenCount(_ text: String) -> Int {
        var count = 0
        var inRun = false
        for scalar in text.unicodeScalars {
            if isWideScriptUnit(scalar) {
                count += 1
                inRun = false
            } else if scalar.properties.isWhitespace {
                inRun = false
            } else if !inRun {
                count += 1
                inRun = true
            }
        }
        return count
    }

    static func isOverLimit(_ body: String) -> SoulBodyLimitCheck {
        guard !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .ok }
        let count = tokenCount(body)
        return count > bodyTokenLimit ? .overLimit(count: count, cap: bodyTokenLimit) : .ok
    }

    private static func isWideScriptUnit(_ scalar: Unicode.Scalar) -> Bool {
        if scalar.properties.isIdeographic { return true }
        switch scalar.value {
        case 0x3000...0x303F,            // CJK symbols and punctuation
             0xFF00...0xFFEF,            // half- and full-width forms
             0x3040...0x309F,            // hiragana
             0x30A0...0x30FF, 0x31F0...0x31FF, // katakana
             0x1100...0x11FF, 0x3130...0x318F, 0xA960...0xA97F, 0xD7B0...0xD7FF, // jamo
             0xAC00...0xD7AF,            // hangul syllables
             0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0x20000...0x323AF: // ideographs
            return true
        default:
            return false
        }
    }
}
