import SwiftUI
import UIKit
import XCTest
@testable import Senko

/// The delete confirmation, rename, export preview, chat preferences, erase
/// and force-sync banner views, compared against transcripts recorded before
/// the ContentView PR CV2b rewrite (label, value and traits of each
/// accessibility element; no frames).
@MainActor
final class SessionSheetsCharacterisationTests: XCTestCase {
    private var host: ChatScreenHost!
    private var log: [String] = []
    private var savedDefaults: [String: Any?] = [:]
    private var folder: URL!

    private static let pinned: [String: Any] = [
        "launchScreen": 3, "toolPreviewEnabled": true, "returnKeyBehavior": 0, "keepScreenAwakeDuringTasks": false,
        "chat.autoFocusAfterReply": true, "chat.autoExpandThinking": true, "autoGroupingEnabled": false, "cloudSync.v2.enabled": false,
    ]

    override func setUp() async throws {
        host = ChatScreenHost()
        try await host.waitForScene()
        log = []
        for (key, value) in Self.pinned {
            savedDefaults[key] = UserDefaults.standard.object(forKey: key)
            UserDefaults.standard.set(value, forKey: key)
        }
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("cv2b-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        host.tearDown()
        host = nil
        for (key, value) in savedDefaults {
            if let value { UserDefaults.standard.set(value, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
        }
        try? FileManager.default.removeItem(at: folder)
    }

    /// Lets main-actor work (SwiftUI updates, tasks hopping back) run, then captures;
    /// the capture itself walks the tree until it stops changing.
    private func view(_ window: UIWindow, pause: TimeInterval = 0.05, settle: TimeInterval = 0.1) async -> String {
        for _ in 0..<3 {
            try? await Task.sleep(nanoseconds: UInt64(pause * 1_000_000_000))
            host.settle(window, settle)
        }
        return transcript(window)
    }

    private static func hasScrollView(_ view: UIView) -> Bool {
        view is UIScrollView || view.subviews.contains { hasScrollView($0) }
    }

    /// Hosts an export preview and waits until its spinner has given way to
    /// the scrolling content (the file is read off the main thread).
    private func hostExport(_ sheet: ExportPreviewSheet) async -> UIWindow {
        let window = host.host(sheet, settleFor: 0.1)
        let deadline = Date().addingTimeInterval(2.5)
        while !Self.hasScrollView(window), Date() < deadline {
            try? await Task.sleep(nanoseconds: 20_000_000)
            host.settle(window, 0.05)
        }
        return window
    }

    private func transcript(_ window: UIWindow) -> String {
        _ = host.dump(window)
        return host.nodes(in: window).map { node in
            var line = "- " + node.label
            if !node.value.isEmpty { line += " = " + node.value }
            if !node.identifier.isEmpty { line += " #" + node.identifier }
            let traits = ChatScreenHost.traitNames(node.traits)
            if !traits.isEmpty { line += " [\(traits)]" }
            return line
        }.joined(separator: "\n")
    }

    private func reset() async throws {
        host.tearDown()
        host = ChatScreenHost()
        try await host.waitForScene()
    }

    private func tap(_ label: String, in window: UIWindow, settle: TimeInterval = 0.2) {
        _ = host.dump(window)
        let all = host.nodes(in: window)
        guard let node = all.first(where: { $0.label == label && $0.traits.contains(.button) }) ?? all.first(where: { $0.label == label })
        else { return XCTFail("no \(label)") }
        _ = node.object.accessibilityActivate()
        host.settle(window, settle)
    }

    private func field(_ window: UIWindow) -> UITextField? {
        func find(_ view: UIView) -> UITextField? {
            if let field = view as? UITextField { return field }
            for sub in view.subviews { if let f = find(sub) { return f } }
            return nil
        }
        return find(window)
    }

    // MARK: Delete and rename

    private struct DeleteProbe: View {
        @State var info: SessionDeleteInfo?
        let loading: Bool
        let record: (Set<String>) -> Void
        var body: some View { DeleteConfirmSheet(info: $info, isLoading: loading, onDelete: record) }
    }

    private static func artifact(_ name: String, folder: String = "workspace", files: Int = 1, chat: String = "s1") -> ChatArtifact {
        ChatArtifact(sessionId: chat, chatTitle: "Trip \(chat)", folder: folder, name: name, isDirectory: files > 1,
                     fileCount: files, size: Int64(files) * 1024)
    }

    func testDeleteConfirmAndRename() async throws {
        var lines: [String] = []
        let cases: [(String, SessionDeleteInfo?, Bool)] = [
            ("loading", nil, true),
            ("no info", nil, false),
            ("one chat", .init(sessionCount: 1, fileNames: [], totalFileCount: 0, totalSize: 0), false),
            ("one chat, one file", .init(sessionCount: 1, fileNames: ["a.png"], totalFileCount: 1, totalSize: 10), false),
            ("three chats, files", .init(sessionCount: 3, fileNames: ["a.png", "b.pdf", "c.txt"], totalFileCount: 7, totalSize: 99), false),
            ("loading with info", .init(sessionCount: 2, fileNames: [], totalFileCount: 0, totalSize: 0), true),
            ("one chat, artifacts", .init(sessionCount: 1, fileNames: [], totalFileCount: 3, totalSize: 0,
                                          artifacts: [Self.artifact("trip", files: 2), Self.artifact("a.png", folder: "attachments")]), false),
            ("two chats, artifacts", .init(sessionCount: 2, fileNames: [], totalFileCount: 2, totalSize: 0,
                                           artifacts: [Self.artifact("report.pdf"), Self.artifact("notes.md", chat: "s2")]), false),
        ]
        let record: (Set<String>) -> Void = { [weak self] in self?.log.append("delete\($0.sorted())") }
        for (label, info, loading) in cases {
            try await reset()
            log = []
            let window = host.host(DeleteProbe(info: info, loading: loading, record: record), settleFor: 0.2)
            lines.append("== \(label)\n" + (await view(window)))
            tap("Delete", in: window)
            lines.append("tapped Delete: \(log)")
        }
        // Ticking one file deletes it; "Delete all" then "Keep all" toggles every file.
        let ticks = SessionDeleteInfo(sessionCount: 1, fileNames: [], totalFileCount: 3, totalSize: 0,
                                      artifacts: [Self.artifact("trip", files: 2), Self.artifact("a.png", folder: "attachments")])
        try await reset()
        log = []
        var window = host.host(DeleteProbe(info: ticks, loading: false, record: record), settleFor: 0.2)
        tap("trip, 2 files · 2 KB", in: window)
        lines.append("== ticked trip\n" + (await view(window)))
        tap("Delete", in: window)
        lines.append("tapped Delete: \(log)")
        try await reset()
        log = []
        window = host.host(DeleteProbe(info: ticks, loading: false, record: record), settleFor: 0.2)
        tap("Delete all", in: window)
        lines.append("== delete all\n" + (await view(window)))
        tap("Delete", in: window)
        tap("Keep all", in: window)
        tap("Delete", in: window)
        lines.append("tapped Delete twice: \(log)")
        try await reset()
        log = []
        let session = ChatSession(id: "s1", title: "  Old title ", category: "code", modelId: "m", createdAt: .distantPast, updatedAt: .distantPast)
        window = host.host(NavigationStack { SessionEditSheet(session: session) { [weak self] in self?.log.append("save(\($0.debugDescription), \($1.debugDescription))") } })
        lines.append("== rename\n" + (await view(window, pause: 0.3, settle: 0.2)) + "\nfield=\(field(window)?.text.debugDescription ?? "nil")")
        if let f = field(window) { f.text = ""; f.sendActions(for: .editingChanged); f.insertText("   "); host.settle(window, 0.4) }
        lines.append("== blank\n" + (await view(window, pause: 0.3, settle: 0.2)))
        tap("Save", in: window, settle: 0.6)
        if let f = field(window) { f.text = ""; f.sendActions(for: .editingChanged); f.insertText("  New name  "); host.settle(window, 0.4) }
        tap("Save", in: window, settle: 0.6)
        lines.append("saved: \(log)")
        XCTAssertEqual(lines.joined(separator: "\n"), Self.deleteGolden, "golden delete")
    }

    // MARK: Export preview

    func testExportPreview() async throws {
        var lines: [String] = []
        let text = folder.appendingPathComponent("chat.txt")
        try "Hello export\nSecond line".write(to: text, atomically: true, encoding: .utf8)
        let zip = folder.appendingPathComponent("chats.zip")
        try Data(repeating: 0x50, count: 2048).write(to: zip)
        let long = folder.appendingPathComponent("long.txt")
        try (String(repeating: "é", count: 12000)).write(to: long, atomically: true, encoding: .utf8)
        var cut = Data(String(repeating: "a", count: 10).utf8)
        cut.append(contentsOf: [0xE2, 0x82])
        let broken = folder.appendingPathComponent("broken.txt")
        try cut.write(to: broken)
        let summary = ExportSummary(format: "JSON", sessionCount: 4, totalMessages: 120, attachmentCount: 3,
                                    earliest: Self.localDate(2023, 11, 14, 16, 13), latest: Self.localDate(2023, 11, 15, 17, 13),
                                    fileSizeBytes: 1_234_567)
        let cases: [(String, URL?, URL?, ExportSummary?)] = [
            ("text file", text, nil, nil),
            ("zip with text preview", zip, text, nil),
            ("zip alone", zip, nil, nil),
            ("long text", long, nil, nil),
            ("cut mid-character", broken, nil, nil),
            ("no file", nil, nil, nil),
            ("summary", zip, nil, summary),
            ("summary without dates", nil, nil, ExportSummary(format: "TXT", sessionCount: 2)),
        ]
        for (label, file, preview, summary) in cases {
            try await reset()
            let window = await hostExport(ExportPreviewSheet(fileURL: file, previewURL: preview, summary: summary))
            let dump = (await view(window)).components(separatedBy: "\n").map { line -> String in
                line.count > 160 ? String(line.prefix(80)) + "…(\(line.count) chars, ends \(String(line.suffix(20)).debugDescription))" : line
            }.joined(separator: "\n")
            lines.append("== \(label)\n" + dump)
        }
        try await reset()
        UIPasteboard.general.string = "before"
        let window = await hostExport(ExportPreviewSheet(fileURL: zip, previewURL: text, summary: nil))
        tap("Copy", in: window)
        lines.append("copied: \(UIPasteboard.general.string.debugDescription)\n" + transcript(window).components(separatedBy: "\n").filter { $0.contains("Cop") }.joined(separator: "\n"))
        let resetBy = Date().addingTimeInterval(2.1)
        while host.node("Copy", in: window) == nil, Date() < resetBy {
            try? await Task.sleep(nanoseconds: 50_000_000)
            host.settle(window, 0.05)
        }
        lines.append("after 1.8s: " + (await view(window)).components(separatedBy: "\n").filter { $0.contains("Cop") }.joined(separator: "\n"))
        XCTAssertEqual(lines.joined(separator: "\n"), Self.exportGolden, "golden export")
    }

    // MARK: Settings pages and banner

    func testPreferencesEraseAndBanner() async throws {
        var lines: [String] = []
        let prefs = host.host(NavigationStack { ChatPreferencesSettingsView() }, height: 1600, settleFor: 0.2)
        lines.append("== preferences\n" + (await view(prefs)))
        _ = host.dump(prefs)
        if let toggle = host.nodes(in: prefs).first(where: { $0.label == "Group new chats" }) {
            _ = toggle.object.accessibilityActivate()
            host.settle(prefs, 0.4)
        }
        lines.append("auto-grouping stored: \(UserDefaults.standard.bool(forKey: "autoGroupingEnabled"))")
        try await reset()
        let erase = host.host(NavigationStack { SenkoEraseLocalConversationsView() }, height: 1200, settleFor: 0.2)
        lines.append("== erase, sync off, idle\n" + (await view(erase)))
        try await reset()
        UserDefaults.standard.set(true, forKey: "cloudSync.v2.enabled")
        let erasingWithSync = host.host(NavigationStack { SenkoEraseLocalConversationsView() }, height: 1200, settleFor: 0.2)
        lines.append("== erase, sync on\n" + (await view(erasingWithSync)))
        UserDefaults.standard.set(false, forKey: "cloudSync.v2.enabled")
        try await reset()
        SessionActivityTracker.shared.setActive("cv2b-running", source: "test")
        let erasingBusy = host.host(NavigationStack { SenkoEraseLocalConversationsView() }, height: 1200, settleFor: 0.2)
        lines.append("== erase, a task running\n" + (await view(erasingBusy)))
        SessionActivityTracker.shared.setInactive("cv2b-running", source: "test")
        try await reset()
        XCTAssertEqual(lines.joined(separator: "\n"), Self.settingsGolden, "golden settings")
    }

    // MARK: Goldens

    static let deleteGolden = """
        == loading
        - Delete chat? [header,text]
        - Preparing… [updates]
        - Cancel #history.delete.cancel [button]
        - Delete #history.delete.confirm [button,disabled]
        tapped Delete: []
        == no info
        - Delete chat? [header,text]
        - Preparing… [updates]
        - Cancel #history.delete.cancel [button]
        - Delete #history.delete.confirm [button,disabled]
        tapped Delete: []
        == one chat
        - Delete chat? [header,text]
        - This chat and its messages will be permanently deleted. This can’t be undone. [text]
        - Cancel #history.delete.cancel [button]
        - Delete #history.delete.confirm [button]
        tapped Delete: ["delete[]"]
        == one chat, one file
        - Delete chat? [header,text]
        - This chat and its messages will be permanently deleted. This can’t be undone. [text]
        - Cancel #history.delete.cancel [button]
        - Delete #history.delete.confirm [button]
        tapped Delete: ["delete[]"]
        == three chats, files
        - Delete 3 chats? [header,text]
        - These chats and their messages will be permanently deleted. This can’t be undone. [text]
        - Cancel #history.delete.cancel [button]
        - Delete #history.delete.confirm [button]
        tapped Delete: ["delete[]"]
        == loading with info
        - Delete 2 chats? [header,text]
        - Preparing… [updates]
        - Cancel #history.delete.cancel [button]
        - Delete #history.delete.confirm [button,disabled]
        tapped Delete: []
        == one chat, artifacts
        - Delete chat? [header,text]
        - This chat and its messages will be permanently deleted. This can’t be undone. [text]
        - Files from this chat [header,text]
        - Delete all #history.delete.toggleAll [button]
        - trip, 2 files · 2 KB = Will be kept #history.delete.file [button]
        - a.png, 1 KB = Will be kept #history.delete.file [button]
        - Unticked files move to Files › Senko › shared › Kept from chats. [text]
        - Cancel #history.delete.cancel [button]
        - Delete #history.delete.confirm [button]
        tapped Delete: ["delete[]"]
        == two chats, artifacts
        - Delete 2 chats? [header,text]
        - These chats and their messages will be permanently deleted. This can’t be undone. [text]
        - Files from these chats [header,text]
        - Delete all #history.delete.toggleAll [button]
        - report.pdf, 1 KB = Will be kept #history.delete.file [button]
        - notes.md, 1 KB = Will be kept #history.delete.file [button]
        - Unticked files move to Files › Senko › shared › Kept from chats. [text]
        - Cancel #history.delete.cancel [button]
        - Delete #history.delete.confirm [button]
        tapped Delete: ["delete[]"]
        == ticked trip
        - Delete chat? [header,text]
        - This chat and its messages will be permanently deleted. This can’t be undone. [text]
        - Files from this chat [header,text]
        - Delete all #history.delete.toggleAll [button]
        - trip, 2 files · 2 KB = Will be deleted #history.delete.file [button,selected]
        - a.png, 1 KB = Will be kept #history.delete.file [button]
        - Unticked files move to Files › Senko › shared › Kept from chats. [text]
        - Cancel #history.delete.cancel [button]
        - Delete #history.delete.confirm [button]
        tapped Delete: ["delete[\\"s1/workspace/trip\\"]"]
        == delete all
        - Delete chat? [header,text]
        - This chat and its messages will be permanently deleted. This can’t be undone. [text]
        - Files from this chat [header,text]
        - Keep all #history.delete.toggleAll [button]
        - trip, 2 files · 2 KB = Will be deleted #history.delete.file [button,selected]
        - a.png, 1 KB = Will be deleted #history.delete.file [button,selected]
        - Ticked files are deleted with the chat. [text]
        - Cancel #history.delete.cancel [button]
        - Delete #history.delete.confirm [button]
        tapped Delete twice: ["delete[\\"s1/attachments/a.png\\", \\"s1/workspace/trip\\"]", "delete[]"]
        == rename
        - Conversation title [header,text]
        -  =   Old title  #Session title
        - Cancel #xmark [button]
        - Save #checkmark [button]
        -  #Rename chat
        - Rename chat [header,text]
        - Toolbar #Toolbar
        field=Optional("  Old title ")
        == blank
        - Conversation title [header,text]
        -  =     #Session title
        - Cancel #xmark [button]
        - Save #checkmark [button,disabled]
        -  #Rename chat
        - Rename chat [header,text]
        - Toolbar #Toolbar
        saved: ["save(\\"New name\\", Optional(\\"code\\"))"]
        """
    /// A date at this wall-clock time in the machine's time zone, so the
    /// summary's time range reads the same on every machine.
    static func localDate(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int) -> Date {
        Calendar.current.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    static let exportGolden = """
        == text file
        - 
        - Hello export
        Second line [text]
        - Done #export.preview.done [button]
        - 24 bytes [text]
        - Copy [button]
        - Share [button]
        - Save to Files [button]
        -  #Export Preview
        - Export Preview [header,text]
        - Toolbar #Toolbar
        == zip with text preview
        - 
        - Hello export
        Second line [text]
        - Done #export.preview.done [button]
        - 2 KB [text]
        - Copy [button]
        - Share [button]
        - Save to Files [button]
        -  #Export Preview
        - Export Preview [header,text]
        - Toolbar #Toolbar
        == zip alone
        - 
        - PPPPPPPPPPPPPPPPPPPPPPPPPPPPPPPPPPPPPPPPPPPPPPPPPPPPPPPPPPPPPPPPPPPPPPPPPPPPPP…(2057 chars, ends "PPPPPPPPPPPPP [text]")
        - Done #export.preview.done [button]
        - 2 KB [text]
        - Share [button]
        - Save to Files [button]
        -  #Export Preview
        - Export Preview [header,text]
        - Toolbar #Toolbar
        == long text
        - 
        - éééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééééé…(10002 chars, ends "éééééééééééééééééééé")
        
        … [text]
        - Done #export.preview.done [button]
        - 24 KB [text]
        - Copy [button]
        - Share [button]
        - Save to Files [button]
        -  #Export Preview
        - Export Preview [header,text]
        - Toolbar #Toolbar
        == cut mid-character
        - 
        - aaaaaaaaaa [text]
        - Done #export.preview.done [button]
        - 12 bytes [text]
        - Copy [button]
        - Share [button]
        - Save to Files [button]
        -  #Export Preview
        - Export Preview [header,text]
        - Toolbar #Toolbar
        == no file
        - 
        - Done #export.preview.done [button]
        - Copy [button]
        - Share [button]
        - Save to Files [button]
        -  #Export Preview
        - Export Preview [header,text]
        - Toolbar #Toolbar
        == summary
        - Format [text]
        - JSON [text]
        - Sessions [text]
        - 4 [text]
        - Messages [text]
        - 120 [text]
        - Time range [text]
        - Nov 14, 2023 at 4:13 PM ~ Nov 15, 2023 at 5:13 PM [text]
        - Attachments [text]
        - 3 [text]
        - Estimated size [text]
        - 1.2 MB [text]
        - Done #export.preview.done [button]
        - 2 KB [text]
        - Share [button]
        - Save to Files [button]
        -  #Export Preview
        - Export Preview [header,text]
        - Toolbar #Toolbar
        == summary without dates
        - Format [text]
        - TXT [text]
        - Sessions [text]
        - 2 [text]
        - Messages [text]
        - 0 [text]
        - Time range [text]
        - — [text]
        - Attachments [text]
        - 0 [text]
        - Estimated size [text]
        - Zero KB [text]
        - Done #export.preview.done [button]
        - Share [button]
        - Save to Files [button]
        -  #Export Preview
        - Export Preview [header,text]
        - Toolbar #Toolbar
        copied: Optional("Hello export\\nSecond line")
        - Copied [button]
        after 1.8s: - Copy [button]
        """
    static let settingsGolden = """
        == preferences
        - When Senko opens [header,text]
        - Open to, Home [button]
        - Up and down Chevrons #chevron.up.chevron.down [image]
        - Home [text]
        - Automatic starts a new chat after 15 minutes away. [text]
        - Typing [header,text]
        - Send [button]
        - Send [text]
        - New line [button,selected]
        - New line [text]
        -  = 1 [button]
        - Open the keyboard after a reply = 1 [button]
        - Shift+Return always adds a new line. [text]
        - While Senko works [header,text]
        -  = 0 [button]
        - Keep the screen awake = 0 [button]
        -  = 1 [button]
        - Show tool previews = 1 [button]
        -  = 1 [button]
        - Show thinking as it happens = 1 [button]
        - Keeping the screen awake while a task runs uses more battery. Previews appear beside the task status. You can always open thinking yourself. [text]
        - History [header,text]
        -  = 0 [button]
        - Group new chats = 0 [button]
        - Sort new chats into matching groups you already created. [text]
        -  #Chat preferences
        - Chat preferences [header,text]
        - Toolbar #Toolbar
        auto-grouping stored: true
        == erase, sync off, idle
        - Start with a clear history [text]
        - Erase conversations, their messages, attachments and files stored by Senko on this device, plus their saved artifact links. [text]
        - What stays [header,text]
        - Your settings, connections, skills, memories and device environment stay in place. Files saved outside conversations and backups are kept. [text]
        - This does not delete backend records, cancel a subscription, reset usage or erase your iCloud copies. Turning sync back on or restoring a backup can bring conversations back. [text]
        - Erase conversations on this device [button]
        - This cannot be undone. Export a backup first if you want to keep a copy. [text]
        -  #Erase local conversations
        - Erase local conversations [header,text]
        - Toolbar #Toolbar
        == erase, sync on
        - Start with a clear history [text]
        - Erase conversations, their messages, attachments and files stored by Senko on this device, plus their saved artifact links. [text]
        - What stays [header,text]
        - Your settings, connections, skills, memories and device environment stay in place. Files saved outside conversations and backups are kept. [text]
        - This does not delete backend records, cancel a subscription, reset usage or erase your iCloud copies. Turning sync back on or restoring a backup can bring conversations back. [text]
        - Turn off iCloud sync first [button]
        - Erase conversations on this device [button,disabled]
        - This cannot be undone. Export a backup first if you want to keep a copy. [text]
        -  #Erase local conversations
        - Erase local conversations [header,text]
        - Toolbar #Toolbar
        == erase, a task running
        - Start with a clear history [text]
        - Erase conversations, their messages, attachments and files stored by Senko on this device, plus their saved artifact links. [text]
        - What stays [header,text]
        - Your settings, connections, skills, memories and device environment stay in place. Files saved outside conversations and backups are kept. [text]
        - This does not delete backend records, cancel a subscription, reset usage or erase your iCloud copies. Turning sync back on or restoring a backup can bring conversations back. [text]
        - Stop active tasks before erasing conversations. [text]
        - Erase conversations on this device [button,disabled]
        - This cannot be undone. Export a backup first if you want to keep a copy. [text]
        -  #Erase local conversations
        - Erase local conversations [header,text]
        - Toolbar #Toolbar
        """
}
