import SwiftUI
import UIKit
import XCTest
@testable import Senko

/// The folder picker sheet, the rename / duplicate-name / dissolve alerts,
/// the picker's row data and the folder icons, compared against transcripts
/// recorded before the ContentView PR CV2a rewrite. Transcripts are each
/// accessibility element's label, value and traits (no frames, so they
/// don't depend on the device).
@MainActor
final class FolderUICharacterisationTests: XCTestCase {
    private var host: ChatScreenHost!
    private var log: [String] = []

    override func setUp() async throws {
        host = ChatScreenHost()
        try await host.waitForScene()
        log = []
    }

    override func tearDown() async throws {
        host.tearDown()
        host = nil
    }

    // MARK: Helpers

    private func transcript(_ window: UIWindow) -> String {
        _ = host.dump(window)
        return host.nodes(in: window).map { node in
            var line = "- " + node.label
            if !node.value.isEmpty { line += " = " + node.value }
            let traits = ChatScreenHost.traitNames(node.traits)
            if !traits.isEmpty { line += " [\(traits)]" }
            return line
        }.joined(separator: "\n")
    }

    /// Text inputs (fields and multi-line views) in the window and anything it presents, in tree order.
    private func inputs(_ window: UIWindow) -> [UIView] {
        var found: [UIView] = []
        var seen = Set<ObjectIdentifier>()
        func walk(_ view: UIView) {
            if (view is UITextField || view is UITextView), !view.isHidden, seen.insert(ObjectIdentifier(view)).inserted { found.append(view) }
            view.subviews.forEach(walk)
        }
        walk(window)
        var presented = window.rootViewController?.presentedViewController
        while let controller = presented {
            walk(controller.view)
            presented = controller.presentedViewController
        }
        return found
    }

    /// Replaces the text of the `index`th input as if typed.
    private func type(_ text: String, into index: Int, in window: UIWindow) {
        let all = inputs(window)
        guard all.indices.contains(index) else { return XCTFail("no input #\(index) (found \(all.count))") }
        let input = all[index]
        _ = input.becomeFirstResponder()
        if let field = input as? UITextField {
            field.text = ""
            field.sendActions(for: .editingChanged)
            field.insertText(text)
        } else if let view = input as? UITextView {
            view.selectAll(nil)
            view.insertText(text)
        }
        host.settle(window, 0.4)
    }

    private func values(_ window: UIWindow) -> String {
        inputs(window).map { ($0 as? UITextField)?.text ?? ($0 as? UITextView)?.text ?? "?" }.debugDescription
    }

    /// Presses the button titled `title` of the alert on screen.
    private func tapAlert(_ title: String, in window: UIWindow) {
        var controller = window.rootViewController?.presentedViewController
        while let c = controller, !(c is UIAlertController) { controller = c.presentedViewController }
        guard let alert = controller as? UIAlertController,
              let action = alert.actions.first(where: { $0.title == title }),
              let handler = action.value(forKey: "handler") else { return XCTFail("no alert button \(title)") }
        typealias Handler = @convention(block) (UIAlertAction) -> Void
        let run = unsafeBitCast(handler as AnyObject, to: Handler.self)
        alert.dismiss(animated: false) { run(action) }
        host.settle(window, 0.8)
    }

    /// Activates the first button labelled exactly `label` (else the first element starting with it).
    @discardableResult
    private func tap(prefix: String, in window: UIWindow) -> Bool {
        _ = host.dump(window)
        let all = host.nodes(in: window)
        guard let node = all.first(where: { $0.label == prefix && $0.traits.contains(.button) })
                ?? all.first(where: { $0.label.hasPrefix(prefix) }) else {
            XCTFail("no element starting with \(prefix)")
            return false
        }
        let ok = node.object.accessibilityActivate()
        host.settle(window, 0.6)
        return ok
    }

    private func folder(_ id: String, _ name: String, desc: String? = nil) -> ChatFolder {
        ChatFolder(id: id, name: name, desc: desc, createdAt: Date(timeIntervalSince1970: 0), updatedAt: Date(timeIntervalSince1970: 0))
    }

    private func picker(_ items: [FolderPickerSheet.FolderItem], ids: [String], anyFiled: Bool) -> UIWindow {
        host.host(FolderPickerSheet(items: items, sessionIds: ids, anyFiled: anyFiled) { [weak self] choice in
            switch choice {
            case .existing(let id): self?.log.append("existing(\(id))")
            case .create(let name, let desc): self?.log.append("create(\(name.debugDescription), \(desc.debugDescription))")
            case .removeFromFolder: self?.log.append("removeFromFolder")
            }
        })
    }

    private func items() -> [FolderPickerSheet.FolderItem] {
        let work = folder("f-work", "Work", desc: "Office things")
        let home = folder("f-home", "Home")
        let empty = folder("f-empty", "Empty")
        return [
            .init(folder: work, glyphs: [FolderGlyph(systemName: "terminal.fill", color: .orange)], count: 2, subtitle: "Office things"),
            .init(folder: home, glyphs: [], count: 1, subtitle: "Newest title"),
            .init(folder: empty, glyphs: [], count: 0, subtitle: nil),
        ]
    }

    // MARK: Picker

    func testPickerStatesAndChoices() async throws {
        var lines: [String] = []
        let bare = picker([], ids: ["a"], anyFiled: false)
        lines.append("== no groups, unfiled\n" + transcript(bare))
        host.tearDown()
        host = ChatScreenHost()
        try await host.waitForScene()

        let window = picker(items(), ids: ["a", "b", "c"], anyFiled: true)
        lines.append("== groups, filed\n" + transcript(window))
        tap(prefix: "No Group", in: window)
        tap(prefix: "Home", in: window)
        lines.append("chose: \(log)")
        log = []
        type("  work ", into: 0, in: window)
        lines.append("== duplicate name\n" + transcript(window))
        tap(prefix: "Create", in: window)
        lines.append("create while duplicate: \(log)")
        tap(prefix: "“Work”", in: window)
        lines.append("chose duplicate: \(log)")
        log = []
        type("Trips", into: 0, in: window)
        type(String(repeating: "d", count: 120), into: 1, in: window)
        lines.append("== new name, long description\n" + transcript(window) + "\nvalues=\(values(window))")
        tap(prefix: "Create", in: window)
        lines.append("chose: \(log)")
        log = []
        type("   ", into: 1, in: window)
        type("  Trips 2 ", into: 0, in: window)
        tap(prefix: "Create", in: window)
        type("", into: 0, in: window)
        tap(prefix: "Create", in: window)
        lines.append("blank description, then empty name: \(log)")
        XCTAssertEqual(lines.joined(separator: "\n"), Self.pickerGolden, "golden picker")
    }

    func testPickerAISuggest() async throws {
        let h = AgentLoopHarness()
        await h.start()
        let titler = ScriptedAgentProvider(model: h.entries[0].model, name: "Titler")
        let saved = AIChatViewModel.titleProvider
        AIChatViewModel.titleProvider = { _ in titler }
        let existing = await ChatStore.shared.createFolder(name: "CVTest Work \(UUID().uuidString.prefix(4))")
        defer { AIChatViewModel.titleProvider = saved }
        titler.script(
            .reply(AgentScript.text("{\"decision\": \"merge\", \"folder\": \"\(existing.name)\"}") + [AgentScript.endTurn]),
            .reply(AgentScript.text("{\"decision\": \"create\", \"name\": \"Trips\", \"description\": \"Travel plans\"}") + [AgentScript.endTurn]),
            .refuse(URLError(.timedOut)))
        let window = picker([], ids: [h.sid], anyFiled: false)
        var lines: [String] = []
        func suggest(_ label: String, until done: @escaping (String) -> Bool) async {
            tap(prefix: "AI Suggest", in: window)
            for _ in 0..<50 {
                let now = transcript(window) + values(window)
                if done(now) && !now.contains("[button,disabled,updates]") { break }
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            host.settle(window, 0.5)
            lines.append("== \(label)\n" + transcript(window).replacingOccurrences(of: existing.name, with: "<existing>") + "\nvalues=\(values(window))")
        }
        await suggest("merge suggested") { $0.contains("Move into") }
        tap(prefix: "Move into", in: window)
        lines.append("chose: \(log.map { $0.replacingOccurrences(of: existing.id, with: "<existing>") })")
        await suggest("create suggested") { $0.contains("Travel plans") }
        await suggest("suggest failed") { $0.contains("failed") }
        _ = await ChatStore.shared.dissolveFolder(existing.id)
        await h.stop()
        XCTAssertEqual(lines.joined(separator: "\n"), Self.suggestGolden, "golden suggest")
    }

    // MARK: Alerts

    private struct AlertsProbe: View {
        let folders: [ChatFolder]
        let record: (String) -> Void
        @State private var rename: ChatFolder?
        @State private var text = ""
        @State private var desc = ""
        @State private var dissolve: ChatFolder?

        var body: some View {
            VStack {
                Button("Open Rename") { rename = folders[0]; text = folders[0].name; desc = folders[0].desc ?? "" }
                Button("Open Dissolve") { dissolve = folders[1] }
            }
            .modifier(FolderAlertsModifier(
                folderToRename: $rename, renameFolderText: $text, renameFolderDesc: $desc, folderToDissolve: $dissolve,
                allFolders: folders, memberCount: { $0 == "f-home" ? 4 : 0 },
                onRename: { record("rename(\($0.id), \($1.debugDescription), \($2.debugDescription))") },
                onDissolve: { record("dissolve(\($0.id))") },
                onMergeInto: { record("merge(\($0.id) → \($1.id))") }))
        }
    }

    func testRenameDuplicateAndDissolveAlerts() {
        let folders = [folder("f-work", "Work", desc: "Office"), folder("f-home", "Home")]
        let window = host.host(AlertsProbe(folders: folders) { [weak self] in self?.log.append($0) })
        var lines: [String] = []
        func open() { host.activate("Open Rename", in: window, settle: 0.8) }
        open()
        lines.append("== rename open\n" + transcript(window) + "\nvalues=\(values(window))")
        type("Renamed", into: 0, in: window)
        type("New desc", into: 1, in: window)
        tapAlert("Rename", in: window)
        lines.append("renamed: \(log)")
        log = []
        open()
        type("  home ", into: 0, in: window)
        tapAlert("Rename", in: window)
        lines.append("== duplicate\n" + transcript(window) + "\nlog=\(log)")
        tapAlert("Change Name", in: window)
        lines.append("== change name\n" + transcript(window) + "\nvalues=\(values(window))")
        tapAlert("Rename", in: window)
        tapAlert("Move Chats There", in: window)
        lines.append("merged: \(log)")
        log = []
        open()
        type("work", into: 0, in: window)
        tapAlert("Rename", in: window)
        open()
        type("   ", into: 0, in: window)
        tapAlert("Rename", in: window)
        lines.append("own name, then blank: \(log)")
        log = []
        open()
        tapAlert("Cancel", in: window)
        lines.append("cancel: \(log)")
        host.activate("Open Dissolve", in: window, settle: 0.8)
        lines.append("== dissolve\n" + transcript(window))
        tapAlert("Dissolve", in: window)
        lines.append("dissolved: \(log)")
        XCTAssertEqual(lines.joined(separator: "\n"), Self.alertsGolden, "golden alerts")
    }

    // MARK: Data and icons

    func testPickerItemsAndIcons() {
        func session(_ id: String, folder: String?, category: String?, at t: TimeInterval, title: String?) -> ChatSession {
            ChatSession(id: id, title: title, category: category, modelId: "m", createdAt: Date(timeIntervalSince1970: t),
                        updatedAt: Date(timeIntervalSince1970: t), folderId: folder)
        }
        let folders = [folder("f1", "Code", desc: "  "), folder("f2", "Mixed", desc: " Life admin "), folder("f3", "Empty")]
        let sessions = [
            session("a", folder: "f1", category: "code", at: 10, title: "Older"),
            session("b", folder: "f1", category: "code", at: 20, title: "Newest code"),
            session("c", folder: "f2", category: "travel", at: 5, title: "Trip"),
            session("d", folder: "f2", category: nil, at: 6, title: nil),
            session("e", folder: "f2", category: "math", at: 7, title: "Sums"),
            session("f", folder: "f2", category: "health", at: 8, title: "Run"),
            session("g", folder: "f2", category: "math", at: 9, title: "More sums"),
            session("h", folder: nil, category: "chat", at: 30, title: "Loose"),
            session("i", folder: "gone", category: "chat", at: 40, title: "Orphan"),
        ]
        var lines = FolderPickerSheet.FolderItem.rows(folders: folders, sessions: sessions).map { item in
            "\(item.folder.name): count=\(item.count) subtitle=\(item.subtitle.debugDescription) glyphs=\(item.glyphs.map(\.systemName))"
        }
        let categories: [String?] = [nil, "code", "writing", "research", "analysis", "creative", "chat", "math", "translation",
                                     "health", "finance", "travel", "education", "design", "productivity", "support", "other", "unknown", ""]
        lines += categories.map { c in
            let icon = sessionCategoryIcon(for: c)
            return "\(c.debugDescription) -> \(icon.systemName) \(icon.color.description)"
        }
        lines.append("glyph path: " + GroupGlyphShape().path(in: CGRect(x: 0, y: 0, width: 100, height: 100)).description)
        XCTAssertEqual(lines.joined(separator: "\n"), Self.dataGolden, "golden data")
    }

    // MARK: Goldens

    static let pickerGolden = """
        == no groups, unfiled
        -  = New Group Name
        - New Group Name [text]
        - New Folder [image]
        -  = Description (optional, guides auto-grouping)
        - AI Suggest [button]
        - Create [button,disabled]
        - 
        - Move 1 to Group [header,text]
        - Cancel [button]
        - Toolbar
        == groups, filed
        -  = New Group Name
        - New Group Name [text]
        - New Folder [image]
        -  = Description (optional, guides auto-grouping)
        - AI Suggest [button]
        - Create [button,disabled]
        - Groups [header,text]
        - No Group [button]
        - Work, 2 chats · Office things [button]
        - Home, 1 chats · Newest title [button]
        - Empty, Empty group [button]
        - 
        - Change Group for 3 [header,text]
        - Cancel [button]
        - Toolbar
        chose: ["removeFromFolder", "existing(f-home)"]
        == duplicate name
        -  =   work 
        - New Folder [image]
        -  = Description (optional, guides auto-grouping)
        - AI Suggest [button]
        - Create [button,disabled]
        - “Work” already exists, Rename to something else, or tap to use it [button]
        - Groups [header,text]
        - No Group [button]
        - Work, 2 chats · Office things [button]
        - Home, 1 chats · Newest title [button]
        - Empty, Empty group [button]
        - 
        - Change Group for 3 [header,text]
        - Cancel [button]
        - Toolbar
        create while duplicate: []
        chose duplicate: ["existing(f-work)"]
        == new name, long description
        -  = Trips
        - New Folder [image]
        -  = dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd
        - AI Suggest [button]
        - Create [button]
        - Groups [header,text]
        - No Group [button]
        - Work, 2 chats · Office things [button]
        - Home, 1 chats · Newest title [button]
        - Empty, Empty group [button]
        - 
        - Change Group for 3 [header,text]
        - Cancel [button]
        - Toolbar
        values=["Trips", "dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd"]
        chose: ["create(\\"Trips\\", Optional(\\"dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd\\"))"]
        blank description, then empty name: ["create(\\"Trips 2\\", nil)"]
        """
    static let suggestGolden = """
        == merge suggested
        -  = New Group Name
        - New Group Name [text]
        - New Folder [image]
        -  = Description (optional, guides auto-grouping)
        - AI Suggest [button]
        - Create [button,disabled]
        - Move into “<existing>”? [button]
        - 
        - Move 1 to Group [header,text]
        - Cancel [button]
        - Toolbar
        values=["", ""]
        chose: ["existing(<existing>)"]
        == create suggested
        -  = Trips
        - New Folder [image]
        -  = Travel plans
        - AI Suggest [button]
        - Create [button]
        - 
        - Move 1 to Group [header,text]
        - Cancel [button]
        - Toolbar
        values=["Trips", "Travel plans"]
        == suggest failed
        -  = Trips
        - New Folder [image]
        -  = Travel plans
        - AI Suggest (failed — try again) [button]
        - Create [button]
        - 
        - Move 1 to Group [header,text]
        - Cancel [button]
        - Toolbar
        values=["Trips", "Travel plans"]
        """
    static let alertsGolden = """
        == rename open
        - Open Rename [button]
        - Open Dissolve [button]
        - Rename Group [text]
        -  = Work
        -  = Office
        - Rename [button]
        - Rename [button]
        - Rename [text]
        - Cancel [button]
        - Cancel [button]
        - Cancel [text]
        values=["Work", "Office"]
        renamed: ["rename(f-work, \\"Renamed\\", \\"New desc\\")"]
        == duplicate
        - Open Rename [button]
        - Open Dissolve [button]
        - Group Already Exists [text]
        - A group named “Home” already exists. Choose a different name, or move this group's chats into it. [text]
        - Change Name [button]
        - Change Name [button]
        - Change Name [text]
        - Move Chats There [button]
        - Move Chats There [button]
        - Move Chats There [text]
        - Cancel [button]
        - Cancel [button]
        - Cancel [text]
        log=[]
        == change name
        - Open Rename [button]
        - Open Dissolve [button]
        - Rename Group [text]
        -  =   home 
        -  = Office
        - Rename [button]
        - Rename [button]
        - Rename [text]
        - Cancel [button]
        - Cancel [button]
        - Cancel [text]
        values=["  home ", "Office"]
        merged: ["merge(f-work → f-home)"]
        own name, then blank: ["rename(f-work, \\"work\\", \\"Office\\")"]
        cancel: []
        == dissolve
        - Open Rename [button]
        - Open Dissolve [button]
        - Dissolve Group? [text]
        - 4 sessions will move back to the main list. No session will be deleted. [text]
        - Dissolve [button]
        - Dissolve [button]
        - Dissolve [text]
        - Cancel [button]
        - Cancel [button]
        - Cancel [text]
        dissolved: ["dissolve(f-home)"]
        """
    static let dataGolden = """
        Code: count=2 subtitle=Optional("Newest code") glyphs=["terminal.fill"]
        Mixed: count=5 subtitle=Optional("Life admin") glyphs=["number.circle.fill", "heart.fill", "bubble.fill"]
        Empty: count=0 subtitle=nil glyphs=[]
        nil -> bubble.fill gray
        Optional("code") -> terminal.fill orange
        Optional("writing") -> doc.text.fill blue
        Optional("research") -> globe.americas.fill teal
        Optional("analysis") -> chart.pie.fill indigo
        Optional("creative") -> paintbrush.pointed.fill pink
        Optional("chat") -> bubble.fill green
        Optional("math") -> number.circle.fill purple
        Optional("translation") -> character.bubble cyan
        Optional("health") -> heart.fill red
        Optional("finance") -> banknote.fill mint
        Optional("travel") -> map.fill orange
        Optional("education") -> book.closed.fill blue
        Optional("design") -> paintpalette.fill pink
        Optional("productivity") -> calendar.badge.checkmark yellow
        Optional("support") -> gearshape.fill brown
        Optional("other") -> square.grid.2x2.fill gray
        Optional("unknown") -> bubble.fill gray
        Optional("") -> bubble.fill gray
        glyph path: 45.4492 29.541 m 45.4492 31.5658 l 45.4492 35.5635 45.4492 37.5623 44.7689 39.714 c 43.9138 42.0632 42.0632 43.9138 39.714 44.7689 c 37.5623 45.4492 35.5635 45.4492 31.5658 45.4492 c 27.5162 45.4492 l 23.5185 45.4492 21.5197 45.4492 19.3681 44.7689 c 17.0188 43.9138 15.1682 42.0632 14.3132 39.714 c 13.6328 37.5623 13.6328 35.5635 13.6328 31.5658 c 13.6328 27.5162 l 13.6328 23.5185 13.6328 21.5197 14.3132 19.3681 c 15.1682 17.0188 17.0188 15.1682 19.3681 14.3132 c 21.5197 13.6328 23.5185 13.6328 27.5162 13.6328 c 31.5658 13.6328 l 35.5635 13.6328 37.5623 13.6328 39.714 14.3132 c 42.0632 15.1682 43.9138 17.0188 44.7689 19.3681 c 45.4492 21.5197 45.4492 23.5185 45.4492 27.5162 c h 40.9082 29.541 m 40.9082 33.9665 l 40.9082 35.9654 40.9082 36.9648 40.568 38.0406 c 40.1405 39.2152 39.2152 40.1405 38.0406 40.568 c 36.9648 40.9082 35.9654 40.9082 33.9665 40.9082 c 25.1155 40.9082 l 23.1167 40.9082 22.1173 40.9082 21.0415 40.568 c 19.8668 40.1405 18.9415 39.2152 18.514 38.0406 c 18.1738 36.9648 18.1738 35.9654 18.1738 33.9665 c 18.1738 25.1155 l 18.1738 23.1167 18.1738 22.1173 18.514 21.0415 c 18.9415 19.8668 19.8668 18.9415 21.0415 18.514 c 22.1173 18.1738 23.1167 18.1738 25.1155 18.1738 c 33.9665 18.1738 l 35.9654 18.1738 36.9648 18.1738 38.0406 18.514 c 39.2152 18.9415 40.1405 19.8668 40.568 21.0415 c 40.9082 22.1173 40.9082 23.1167 40.9082 25.1155 c h 45.4492 65.8984 m 45.4492 67.9233 l 45.4492 71.9209 45.4492 73.9197 44.7689 76.0714 c 43.9138 78.4206 42.0632 80.2712 39.714 81.1263 c 37.5623 81.8066 35.5635 81.8066 31.5658 81.8066 c 27.5162 81.8066 l 23.5185 81.8066 21.5197 81.8066 19.3681 81.1263 c 17.0188 80.2712 15.1682 78.4206 14.3132 76.0714 c 13.6328 73.9197 13.6328 71.9209 13.6328 67.9233 c 13.6328 63.8736 l 13.6328 59.8759 13.6328 57.8771 14.3132 55.7255 c 15.1682 53.3762 17.0188 51.5256 19.3681 50.6706 c 21.5197 49.9902 23.5185 49.9902 27.5162 49.9902 c 31.5658 49.9902 l 35.5635 49.9902 37.5623 49.9902 39.714 50.6706 c 42.0632 51.5256 43.9138 53.3762 44.7689 55.7255 c 45.4492 57.8771 45.4492 59.8759 45.4492 63.8736 c h 40.9082 65.8984 m 40.9082 70.3239 l 40.9082 72.3228 40.9082 73.3222 40.568 74.398 c 40.1405 75.5726 39.2152 76.4979 38.0406 76.9255 c 36.9648 77.2656 35.9654 77.2656 33.9665 77.2656 c 25.1155 77.2656 l 23.1167 77.2656 22.1173 77.2656 21.0415 76.9255 c 19.8668 76.4979 18.9415 75.5726 18.514 74.398 c 18.1738 73.3222 18.1738 72.3228 18.1738 70.3239 c 18.1738 61.4729 l 18.1738 59.4741 18.1738 58.4747 18.514 57.3989 c 18.9415 56.2242 19.8668 55.299 21.0415 54.8714 c 22.1173 54.5312 23.1167 54.5312 25.1155 54.5312 c 33.9665 54.5312 l 35.9654 54.5312 36.9648 54.5312 38.0406 54.8714 c 39.2152 55.299 40.1405 56.2242 40.568 57.3989 c 40.9082 58.4747 40.9082 59.4741 40.9082 61.4729 c h 86.3574 20.457 m 86.3574 20.457 l 86.3574 20.5479 86.3574 20.8657 86.1873 21.2937 c 85.9736 21.881 85.5109 22.3437 84.9236 22.5575 c 84.3857 22.7275 83.886 22.7275 82.8866 22.7275 c 58.0119 22.7275 l 57.0124 22.7275 56.5127 22.7275 55.9748 22.5575 c 55.3875 22.3437 54.9249 21.881 54.7111 21.2937 c 54.541 20.8657 54.541 20.5479 54.541 20.457 c 54.541 20.457 l 54.541 20.3662 54.541 20.0483 54.7111 19.6203 c 54.9249 19.033 55.3875 18.5704 55.9748 18.3566 c 56.5127 18.1865 57.0124 18.1865 58.0119 18.1865 c 82.8866 18.1865 l 83.886 18.1865 84.3857 18.1865 84.9236 18.3566 c 85.5109 18.5704 85.9736 19.033 86.1873 19.6203 c 86.3574 20.0483 86.3574 20.3662 86.3574 20.457 c h 86.3574 38.6309 m 86.3574 38.6309 l 86.3574 38.7217 86.3574 39.0396 86.1873 39.4676 c 85.9736 40.0549 85.5109 40.5175 84.9236 40.7313 c 84.3857 40.9014 83.886 40.9014 82.8866 40.9014 c 58.0119 40.9014 l 57.0124 40.9014 56.5127 40.9014 55.9748 40.7313 c 55.3875 40.5175 54.9249 40.0549 54.7111 39.4676 c 54.541 39.0396 54.541 38.7217 54.541 38.6309 c 54.541 38.6309 l 54.541 38.54 54.541 38.2222 54.7111 37.7942 c 54.9249 37.2069 55.3875 36.7442 55.9748 36.5304 c 56.5127 36.3604 57.0124 36.3604 58.0119 36.3604 c 82.8866 36.3604 l 83.886 36.3604 84.3857 36.3604 84.9236 36.5304 c 85.5109 36.7442 85.9736 37.2069 86.1873 37.7942 c 86.3574 38.2222 86.3574 38.54 86.3574 38.6309 c h 86.3574 56.8145 m 86.3574 56.8145 l 86.3574 56.9053 86.3574 57.2231 86.1873 57.6511 c 85.9736 58.2385 85.5109 58.7011 84.9236 58.9149 c 84.3857 59.085 83.886 59.085 82.8866 59.085 c 58.0119 59.085 l 57.0124 59.085 56.5127 59.085 55.9748 58.9149 c 55.3875 58.7011 54.9249 58.2385 54.7111 57.6511 c 54.541 57.2231 54.541 56.9053 54.541 56.8145 c 54.541 56.8145 l 54.541 56.7236 54.541 56.4058 54.7111 55.9778 c 54.9249 55.3904 55.3875 54.9278 55.9748 54.714 c 56.5127 54.5439 57.0124 54.5439 58.0119 54.5439 c 82.8866 54.5439 l 83.886 54.5439 84.3857 54.5439 84.9236 54.714 c 85.5109 54.9278 85.9736 55.3904 86.1873 55.9778 c 86.3574 56.4058 86.3574 56.7236 86.3574 56.8145 c h 86.3574 74.998 m 86.3574 74.998 l 86.3574 75.0889 86.3574 75.4067 86.1873 75.8347 c 85.9736 76.4221 85.5109 76.8847 84.9236 77.0985 c 84.3857 77.2686 83.886 77.2686 82.8866 77.2686 c 58.0119 77.2686 l 57.0124 77.2686 56.5127 77.2686 55.9748 77.0985 c 55.3875 76.8847 54.9249 76.4221 54.7111 75.8347 c 54.541 75.4067 54.541 75.0889 54.541 74.998 c 54.541 74.998 l 54.541 74.9072 54.541 74.5894 54.7111 74.1614 c 54.9249 73.574 55.3875 73.1114 55.9748 72.8976 c 56.5127 72.7275 57.0124 72.7275 58.0119 72.7275 c 82.8866 72.7275 l 83.886 72.7275 84.3857 72.7275 84.9236 72.8976 c 85.5109 73.1114 85.9736 73.574 86.1873 74.1614 c 86.3574 74.5894 86.3574 74.9072 86.3574 74.998 c h
        """
}
