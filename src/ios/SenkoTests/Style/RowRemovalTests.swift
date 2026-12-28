import SwiftUI
import UIKit
import XCTest
@testable import Senko

/// Items removed from a stack or grid: the others close up with the row motion, and under Reduce Motion the
/// change lands at once.
@MainActor
final class RowRemovalTests: XCTestCase {
    private var host: ChatScreenHost!
    private var cleanup: [() -> Void] = []
    private let changes = AnimationLog()

    override func setUp() async throws {
        host = ChatScreenHost()
        try await host.waitForScene()
    }

    override func tearDown() async throws {
        host.tearDown()
        cleanup.reversed().forEach { $0() }
        cleanup = []
    }

    // MARK: Composer attachments

    func testRemovedAttachmentsCloseUp() {
        let model = Attachments(["a.txt", "b.txt", "c.txt", "d.txt"].map(document))
        let window = host.host(observed(AttachmentHarness(model: model)))
        func shown() -> [String] { labels(window, prefix: "Remove ") }
        expect(shown, ["a.txt", "b.txt", "c.txt", "d.txt"], in: window)

        changes.reset()
        press("Remove b.txt", in: window)
        expect(shown, ["a.txt", "c.txt", "d.txt"], in: window)
        XCTAssertTrue(changes.sawRowMotion)

        press("Remove a.txt", in: window, settle: 0.05)
        press("Remove d.txt", in: window, settle: 0.05)
        expect(shown, ["c.txt"], in: window)

        press("Remove c.txt", in: window)
        expect(shown, [], in: window)
        XCTAssertTrue(model.items.isEmpty)
    }

    func testAttachmentsGoAtOnceUnderReduceMotion() {
        let model = Attachments(["a.txt", "b.txt"].map(document))
        let window = host.host(observed(AttachmentHarness(model: model), reduceMotion: true))
        expect({ self.labels(window, prefix: "Remove ") }, ["a.txt", "b.txt"], in: window)
        changes.reset()
        press("Remove a.txt", in: window, settle: 0)
        turn(window)
        XCTAssertEqual(labels(window, prefix: "Remove "), ["b.txt"])
        XCTAssertFalse(changes.sawRowMotion)
    }

    // MARK: Browser tabs

    func testClosedTabsCloseUp() {
        let pool = tabs(BrowserTabPool.maxTabs)
        let window = host.host(observed(BrowserTabSwitcherView(pool: pool)), height: 1600)
        func shown() -> [String] { identifiers(window, prefix: "browser.closeTab.") }
        expect(shown, ["0", "1", "2"], in: window)

        changes.reset()
        press(id: "browser.closeTab.1", in: window)
        expect(shown, ["0", "2"], in: window)
        XCTAssertTrue(changes.sawRowMotion)

        // The second goes while the first is still fading; closing the last tab opens a fresh one.
        press(id: "browser.closeTab.0", in: window, settle: 0.05)
        press(id: "browser.closeTab.2", in: window, settle: 0.05)
        expect(shown, ["0"], in: window)
        XCTAssertEqual(pool.tabs.map(\.id), [0])
    }

    func testTabsCloseAtOnceUnderReduceMotion() {
        let window = host.host(observed(BrowserTabSwitcherView(pool: tabs(2)), reduceMotion: true))
        expect({ self.identifiers(window, prefix: "browser.closeTab.") }, ["0", "1"], in: window)
        changes.reset()
        press(id: "browser.closeTab.0", in: window, settle: 0)
        turn(window)
        XCTAssertEqual(identifiers(window, prefix: "browser.closeTab."), ["1"])
        XCTAssertFalse(changes.sawRowMotion)
    }

    // MARK: Home artifacts

    func testRemovedArtifactsCloseUp() throws {
        let ids = artifacts(["a", "b", "c", "d"])
        let window = host.host(observed(SenkoHomeArtifacts(expanded: true)))
        func shown() -> [String] { identifiers(window, prefix: "home.artifact.").filter(ids.contains) }
        expect(shown, ids, in: window)

        changes.reset()
        try unpin(ids[1], in: window)
        expect(shown, [ids[0], ids[2], ids[3]], in: window)
        XCTAssertTrue(changes.sawRowMotion)

        try unpin(ids[0], in: window, settle: 0.05)
        try unpin(ids[3], in: window, settle: 0.05)
        expect(shown, [ids[2]], in: window)

        try unpin(ids[2], in: window)
        expect(shown, [], in: window)
        XCTAssertFalse(SenkoArtifactStore.shared.items.contains { ids.contains(SenkoArtifactStore.widgetID($0.id)) })
    }

    func testArtifactsGoAtOnceUnderReduceMotion() throws {
        let ids = artifacts(["a", "b"])
        let window = host.host(observed(SenkoHomeArtifacts(expanded: true), reduceMotion: true))
        expect({ self.identifiers(window, prefix: "home.artifact.").filter(ids.contains) }, ids, in: window)
        changes.reset()
        try unpin(ids[0], in: window, settle: 0)
        turn(window)
        XCTAssertEqual(identifiers(window, prefix: "home.artifact.").filter(ids.contains), [ids[1]])
        XCTAssertFalse(changes.sawRowMotion)
    }

    // MARK: Saved voice notes

    func testDeletedSavedNotesCloseUp() throws {
        let titles = ["Row removal A", "Row removal B", "Row removal C", "Row removal D"]
        let entries = try notes(titles)
        let (model, window) = try savedNotes()
        func shown() -> [String] { sheetNotes(window) }
        expect(shown, titles, in: window)

        changes.reset()
        try delete(entries[1], model: model, in: window)
        expect(shown, [titles[0], titles[2], titles[3]], in: window)
        XCTAssertTrue(changes.sawRowMotion)

        try delete(entries[0], model: model, in: window)
        try delete(entries[3], model: model, in: window)
        expect(shown, [titles[2]], in: window)

        try delete(entries[2], model: model, in: window)
        expect(shown, [], in: window)
        XCTAssertFalse(model.recent.contains { titles.contains($0.title) })
    }

    func testSavedNotesGoAtOnceUnderReduceMotion() throws {
        let titles = ["Row removal A", "Row removal B"]
        let entries = try notes(titles)
        let (model, window) = try savedNotes(reduceMotion: true)
        changes.reset()
        try delete(entries[0], model: model, in: window, settle: 0)
        turn(window)
        XCTAssertEqual(model.recent.map(\.title).filter(titles.contains), [titles[1]])
        XCTAssertFalse(changes.sawRowMotion)
        expect({ self.sheetNotes(window) }, [titles[1]], in: window)
    }

    // MARK: Support

    private final class AnimationLog {
        private var seen: [Animation] = []
        func record(_ animation: Animation?) { if let animation { seen.append(animation) } }
        func reset() { seen = [] }
        var sawRowMotion: Bool { SenkoMotion.animation(.emphasized, reduceMotion: false).map(seen.contains) ?? false }
    }

    private final class Attachments: ObservableObject {
        @Published var items: [InputAttachment]
        init(_ items: [InputAttachment]) { self.items = items }
    }

    private struct AttachmentHarness: View {
        @ObservedObject var model: Attachments
        var body: some View {
            InputAttachmentGridView(attachments: model.items,
                                    onRemove: { removed in model.items.removeAll { $0.id == removed.id } })
        }
    }

    private func observed(_ view: some View, reduceMotion: Bool = false) -> some View {
        view.transaction { [changes] in changes.record($0.animation) }
            .environment(\.senkoReduceMotionPreview, reduceMotion)
    }

    private func document(_ name: String) -> InputAttachment {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("removal-\(UUID().uuidString)-\(name)")
        try? Data("x".utf8).write(to: url)
        cleanup.append { try? FileManager.default.removeItem(at: url) }
        return InputAttachment(fileName: name, cacheURL: url, kind: .document, loadState: .ready)
    }

    private func tabs(_ count: Int) -> BrowserTabPool {
        let pool = BrowserTabPool()
        for _ in 0..<count { _ = pool.newTab(forAgent: false) }
        cleanup.append { for tab in pool.tabs { _ = pool.closeTab(id: tab.id) } }
        return pool
    }

    /// Pins the pages so that they show in the order given, and returns their identifiers' digests.
    private func artifacts(_ names: [String]) -> [String] {
        let store = SenkoArtifactStore.shared
        let run = UUID().uuidString
        let pages = names.map { (url: URL(string: "https://example.com/\(run)/\($0)")!, title: "Page \($0)") }
        for page in pages.reversed() { store.toggle(page.url, title: page.title) }
        cleanup.append { for page in pages where store.contains(page.url) { store.toggle(page.url, title: page.title) } }
        return pages.map { SenkoArtifactStore.widgetID(SenkoArtifactStore.identity($0.url)) }
    }

    private func unpin(_ digest: String, in window: UIWindow, settle: TimeInterval = 0.3) throws {
        let node = try XCTUnwrap(host.node(id: "home.artifact.\(digest)", in: window))
        try chooseRemove(at: CGPoint(x: node.frame.midX, y: node.frame.midY), in: window)
        if settle > 0 { host.settle(window, settle) }
    }

    /// A context menu has no public way to be chosen from a unit test: ask its interaction for the menu at the
    /// tile and run the destructive action.
    private func chooseRemove(at screenPoint: CGPoint, in window: UIWindow) throws {
        var interactions: [(UIView, UIContextMenuInteraction)] = []
        func walk(_ view: UIView) {
            interactions += view.interactions.compactMap { $0 as? UIContextMenuInteraction }.map { (view, $0) }
            view.subviews.forEach(walk)
        }
        walk(window)
        let configuration = try XCTUnwrap(interactions.lazy.compactMap { view, interaction in
            interaction.delegate?.contextMenuInteraction(interaction,
                                                         configurationForMenuAtLocation: view.convert(screenPoint, from: nil))
        }.first, "no context menu at \(screenPoint)")
        typealias Provider = @convention(block) ([UIMenuElement]) -> UIMenu?
        let provider = try XCTUnwrap(configuration.value(forKey: "actionProvider") as AnyObject?)
        let menu = try XCTUnwrap(unsafeBitCast(provider, to: Provider.self)([]))
        func actions(_ menu: UIMenu) -> [UIAction] {
            menu.children.flatMap { ($0 as? UIMenu).map(actions) ?? [$0 as? UIAction].compactMap { $0 } }
        }
        let action = try XCTUnwrap(actions(menu).first { $0.attributes.contains(.destructive) })
        typealias Handler = @convention(block) (UIAction) -> Void
        let handler = try XCTUnwrap(action.value(forKey: "handler") as AnyObject?)
        unsafeBitCast(handler, to: Handler.self)(action)
    }

    /// Saved notes on disk, newest first in the order given.
    private func notes(_ titles: [String]) throws -> [VoiceNoteArchive] {
        let directory = AIChatViewModel.senkoSharedPersistentDir.appendingPathComponent("Voice")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return try titles.enumerated().map { index, title in
            let url = directory.appendingPathComponent("meeting-\(UUID().uuidString).md")
            try "# \(title)\n\nbody".write(to: url, atomically: true, encoding: .utf8)
            let modified = Date(timeIntervalSinceNow: TimeInterval(-60 * index))
            try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: url.path)
            cleanup.append { try? FileManager.default.removeItem(at: url) }
            return VoiceNoteArchive(url: url, title: title, preview: "body", modified: modified)
        }
    }

    /// The notes page with its saved-notes sheet open.
    private func savedNotes(reduceMotion: Bool = false) throws -> (VoiceWorkspaceModel, UIWindow) {
        let io = VoiceWorkspaceModel.IO(listen: {}, translate: { text, _, _ in text }, speak: { _ in })
        let model = VoiceWorkspaceModel(mode: .meeting, io: io)
        let window = host.host(observed(VoiceNotesTab(model: model, input: model.input), reduceMotion: reduceMotion))
        wait(window) { !model.recent.isEmpty && self.host.node(id: "voice.files", in: window) != nil }
        press(id: "voice.files", in: window)
        wait(window) { !self.sheetNotes(window).isEmpty }
        return (model, window)
    }

    private func sheetNotes(_ window: UIWindow) -> [String] {
        guard let sheet = window.rootViewController?.presentedViewController else { return [] }
        let prefix = "More for Row removal"
        var found: [String] = []
        var seen = Set<ObjectIdentifier>()
        func walk(_ object: NSObject) {
            guard seen.insert(ObjectIdentifier(object)).inserted else { return }
            if let label = object.accessibilityLabel, label.hasPrefix(prefix), !found.contains(String(label.dropFirst(9))) {
                found.append(String(label.dropFirst(9)))
            }
            (object as? UIView)?.subviews.forEach(walk)
            (object.accessibilityElements ?? []).compactMap { $0 as? NSObject }.forEach(walk)
        }
        walk(sheet.view)
        return found
    }

    /// Asks to delete a note and presses the sheet's own confirmation.
    private func delete(_ entry: VoiceNoteArchive, model: VoiceWorkspaceModel, in window: UIWindow,
                        settle: TimeInterval = 0.05) throws {
        func alert() -> UIAlertController? {
            var top = window.rootViewController
            while let next = top?.presentedViewController { top = next }
            guard let alert = top as? UIAlertController, !alert.isBeingDismissed, !alert.isBeingPresented else { return nil }
            return alert
        }
        // The previous alert can still be up: wait for the one that names this note.
        func asking() -> UIAlertController? { alert().flatMap { $0.title?.contains(entry.title) == true ? $0 : nil } }
        wait(window) { alert() == nil }
        model.requestDelete(.archived(entry))
        wait(window) { asking() != nil }
        let shown = try XCTUnwrap(asking())
        let action = try XCTUnwrap(shown.actions.first { $0.style == .destructive })
        typealias Handler = @convention(block) (UIAlertAction) -> Void
        let block = try XCTUnwrap(action.value(forKey: "handler") as AnyObject?)
        unsafeBitCast(block, to: Handler.self)(action)
        shown.dismiss(animated: false)
        if settle > 0 { host.settle(window, settle) }
    }

    private func press(_ label: String, in window: UIWindow, settle: TimeInterval = 0.3) {
        host.activate(label, in: window, settle: settle)
    }

    private func press(id: String, in window: UIWindow, settle: TimeInterval = 0.3,
                       file: StaticString = #filePath, line: UInt = #line) {
        guard let node = host.node(id: id, in: window) else {
            return XCTFail("no element \(id)", file: file, line: line)
        }
        XCTAssertTrue(node.object.accessibilityActivate(), file: file, line: line)
        if settle > 0 { host.settle(window, settle) }
    }

    private func labels(_ window: UIWindow, prefix: String) -> [String] {
        unique(host.nodes(in: window).map(\.label).filter { $0.hasPrefix(prefix) }.map { String($0.dropFirst(prefix.count)) })
    }

    private func identifiers(_ window: UIWindow, prefix: String) -> [String] {
        unique(host.nodes(in: window).map(\.identifier).filter { $0.hasPrefix(prefix) }.map { String($0.dropFirst(prefix.count)) })
    }

    private func unique(_ values: [String]) -> [String] {
        var seen = Set<String>()
        return values.filter { seen.insert($0).inserted }
    }

    private func turn(_ window: UIWindow) {
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        window.layoutIfNeeded()
    }

    private func wait(_ window: UIWindow, until done: () -> Bool) {
        let end = Date().addingTimeInterval(5)
        while !done() && Date() < end { host.settle(window, 0.05) }
    }

    /// The final state, waited for so that a slow host does not fail on a fade still running.
    private func expect(_ shown: () -> [String], _ expected: [String], in window: UIWindow,
                        file: StaticString = #filePath, line: UInt = #line) {
        wait(window) { shown() == expected }
        XCTAssertEqual(shown(), expected, file: file, line: line)
    }
}
