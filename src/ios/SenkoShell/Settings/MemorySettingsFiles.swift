import SwiftUI
import Observation

// Settings owns this projection; agent memory and sync retain their existing owners.
struct MemoryFileItem: Identifiable {
    let name: String
    let isGlobal: Bool
    let modifiedDate: String
    let fileSize: String
    let preview: String
    var id: String { name }
}

@MainActor
struct MemorySettingsFiles {
    let root: URL
    var now: () -> Date = Date.init
    var didSave: (String, Bool) -> Void = { _, _ in }
    var sync: () async -> Int = { 0 }

    static var live: Self {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-memorySettingsFixture") {
            return fixture
        }
        #endif
        return Self(root: AIChatViewModel.senkoMemoryPersistentDir, didSave: { name, global in
            SenkoToast.show(AppLocalized("Saved"))
            let record = record(for: name, isGlobal: global)
            // Enqueue before publishing; notification observers do not wait for cloud work.
            Task { await ChatStore.shared.markDirty(recordType: record.type, recordId: record.id) }
            NotificationCenter.default.post(name: .memoryFilesDidChange, object: nil)
        }, sync: {
            let count = await ForceSyncHelper.markMemoryDirty()
            await ForceSyncHelper.bidirectionalSync(recordTypes: ["MemoryGlobalV2", "MemoryDailyV2"])
            return count
        })
    }

    static func record(for name: String, isGlobal: Bool) -> (type: String, id: String) {
        isGlobal ? ("MemoryGlobalV2", "memory-global")
            : ("MemoryDailyV2", (name as NSString).deletingPathExtension)
    }

    /// The guest can write this folder: a link it left reads as empty and is
    /// replaced by a write, never followed.
    func read(_ name: String) -> String {
        GuestFolderFile.text(at: root.appendingPathComponent(name)) ?? ""
    }

    /// True when the file is there but cannot be shown (too large, not a file,
    /// not UTF-8): it shows as empty and is never saved over.
    func cannotShow(_ name: String) -> Bool {
        (try? GuestFolderFile.textForUpdate(at: root.appendingPathComponent(name))) == nil
    }

    struct CannotShow: LocalizedError {
        var errorDescription: String? { AppLocalized("Couldn't read this file") }
    }

    func write(_ name: String, content: String) throws {
        guard !cannotShow(name) else { throw CannotShow() }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try GuestFolderFile.write(Data(content.utf8), to: root.appendingPathComponent(name))
    }

    func remove(_ name: String) throws {
        guard name != "GLOBAL.md" else { return }
        try FileManager.default.removeItem(at: root.appendingPathComponent(name))
    }

    func list() -> [MemoryFileItem] {
        let fm = FileManager.default
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
        let others = ((try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil,
                                                   options: [.skipsHiddenFiles])) ?? [])
            .filter { $0.pathExtension == "md" && $0.lastPathComponent != "GLOBAL.md" }
            .map(\.lastPathComponent).sorted(by: >)
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return (["GLOBAL.md"] + others).map { name in
            let attributes = try? fm.attributesOfItem(atPath: root.appendingPathComponent(name).path)
            let bytes = (attributes?[.size] as? Int) ?? 0
            let size = bytes < 1024 ? "\(bytes) B" : bytes < 1024 * 1024
                ? String(format: "%.1f KB", Double(bytes) / 1024)
                : String(format: "%.1f MB", Double(bytes) / (1024 * 1024))
            let preview = read(name).components(separatedBy: "\n").first {
                !$0.hasPrefix("<!--") && !$0.trimmingCharacters(in: .whitespaces).isEmpty
            } ?? ""
            return MemoryFileItem(name: name, isGlobal: name == "GLOBAL.md",
                modifiedDate: formatter.string(from: (attributes?[.modificationDate] as? Date) ?? now()),
                fileSize: size, preview: String(preview.prefix(100)))
        }
    }

    #if DEBUG
    // Synthetic fixture only. It never resolves the agent memory directory or invokes cloud sync.
    private static var fixture: Self {
        let root = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MemorySettingsFixture")
        let fm = FileManager.default
        if !fm.fileExists(atPath: root.path) {
            try? fm.createDirectory(at: root, withIntermediateDirectories: true)
            try? Data("Fixture daily note\n".utf8).write(to: root.appendingPathComponent("2026-10-19.md"))
            try? Data("Keep sibling\n日本語\n".utf8).write(to: root.appendingPathComponent("notes.md"))
            try? Data("Keep unrelated bytes\n".utf8).write(to: root.appendingPathComponent("keep.txt"))
        }
        return Self(root: root, didSave: { _, _ in
            SenkoToast.show(AppLocalized("Saved"))
            NotificationCenter.default.post(name: .memoryFilesDidChange, object: nil)
        }, sync: { 2 })
    }
    #endif
}

@MainActor @Observable
final class MemorySettingsState {
    let access: MemorySettingsFiles
    var files: [MemoryFileItem]
    var error: String?

    init(access: MemorySettingsFiles) {
        self.access = access
        files = access.list()
    }

    func reload() { files = access.list() }

    func remove(_ name: String) {
        do {
            try access.remove(name)
            error = nil
            reload()
        } catch { self.error = error.localizedDescription }
    }
}

@MainActor @Observable
final class MemorySettingsEditor {
    let name: String
    let isGlobal: Bool
    let access: MemorySettingsFiles
    private var loaded: String
    var draft: String
    var error: String?
    var isDirty: Bool { draft != loaded }

    init(name: String, isGlobal: Bool, access: MemorySettingsFiles) {
        self.name = name
        self.isGlobal = isGlobal
        self.access = access
        let content = access.read(name)
        loaded = content
        draft = content
        error = access.cannotShow(name) ? CannotShowText.message : nil
    }

    func refresh() {
        guard !isDirty else { return }
        let content = access.read(name)
        loaded = content
        draft = content
        error = access.cannotShow(name) ? CannotShowText.message : nil
    }

    /// The existing message for a file that cannot be shown; saving over it is refused in write.
    private enum CannotShowText {
        static var message: String { AppLocalized("Couldn't read this file") }
    }

    func save() {
        do {
            try access.write(name, content: draft)
            loaded = draft // Before didSave, including synchronous self-notification.
            error = nil
            access.didSave(name, isGlobal)
        } catch { self.error = error.localizedDescription }
    }
}





extension Notification.Name {
    /// Local editor, memory tools and inbound sync publish the same notification.
    static let memoryFilesDidChange = Notification.Name("com.usesenko.app.memoryFilesDidChange")
}
