import SwiftUI
import UIKit
import XCTest
@testable import Senko

/// The app shells' menu: the order of its tiles and sections, and renaming from its name field.
@MainActor
final class ShellMenuTests: XCTestCase {
    private func row(_ id: String) -> ShellMenuRow { ShellMenuRow(id: id, title: "Export", symbol: "doc") {} }

    func testTilesKeepOrderWhenOneIsAbsent() {
        var m = ShellMenu(rename: { _ in }, delete: {}); m.share = {}; m.copy = {}; m.export = [row("pdf")]
        XCTAssertEqual(m.tiles, [.share, .export, .copy])
    }

    func testSections() {
        var m = ShellMenu(rename: { _ in }, delete: {})
        XCTAssertEqual(m.sections, [.name, .document])
        m.share = {}; m.find = {}; m.appSection = ShellMenuSection(title: "Review", rows: [row("comments")])
        XCTAssertEqual(m.sections, [.name, .actions, .view, .app, .document])
    }

    func testAcceptedName() {
        XCTAssertNil(ShellMenu.acceptedName("   ", current: "Budget"))
        XCTAssertNil(ShellMenu.acceptedName("Budget ", current: "Budget"))
        XCTAssertEqual(ShellMenu.acceptedName(" Plan ", current: "Budget"), "Plan")
    }

    /// Typing only spaces (or the same name) and pressing Return renames nothing and puts the name back.
    func testCommittingABlankOrUnchangedNameDoesNotRename() throws {
        var renamed: [String] = []
        let menu = ShellMenu(rename: { renamed.append($0) }, delete: {})
        let view = ShellMenuView(document: ShellDocument(app: .sheets, name: "Budget", state: "Saved"),
                                 menu: menu, ids: .office, isPopover: true, dismiss: {})
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 700))
        window.rootViewController = UIHostingController(rootView: view)
        window.makeKeyAndVisible()
        addTeardownBlock { @MainActor in window.isHidden = true }
        settle(window)
        let field = try XCTUnwrap(textField(in: window))

        type("   ", into: field)
        settle(window)
        XCTAssertEqual(renamed, [])
        XCTAssertEqual(field.text, "Budget")

        type("Budget ", into: field)
        settle(window)
        XCTAssertEqual(renamed, [])
        XCTAssertEqual(field.text, "Budget")

        // The same steps with a real name do rename, so the checks above are not passing by never committing.
        type(" Plan ", into: field)
        settle(window)
        XCTAssertEqual(renamed, ["Plan"])
        XCTAssertEqual(field.text, "Plan")
    }

    /// A name the app couldn't give: the open menu's field shows the document's own again, and it can be tried again.
    func testARefusedNameGoesFromTheField() throws {
        let names = Names()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 700))
        window.rootViewController = UIHostingController(rootView: Refusing(names: names))
        window.makeKeyAndVisible()
        addTeardownBlock { @MainActor in window.isHidden = true }
        settle(window)
        let field = try XCTUnwrap(textField(in: window))
        for count in 1...2 {
            type("Taken", into: field)
            settle(window)
            XCTAssertEqual(names.asked, Array(repeating: "Taken", count: count))
            XCTAssertEqual(field.text, "Budget")
        }
    }

    @Observable @MainActor final class Names {
        var asked: [String] = []
    }

    /// A menu whose app refuses every name.
    private struct Refusing: View {
        let names: Names

        var body: some View {
            ShellMenuView(document: ShellDocument(app: .code, name: "Budget", state: "Saved"),
                          menu: ShellMenu(rename: { names.asked.append($0) }, renamesRefused: names.asked.count),
                          ids: .office, isPopover: true, dismiss: {})
        }
    }

    /// A row closes the menu first, and its action runs only once the menu has gone.
    func testARowRunsItsActionAfterTheMenuHasGone() throws {
        try exposeAccessibility()
        let log = Log()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 700))
        window.rootViewController = UIHostingController(rootView: Presenter(log: log))
        window.makeKeyAndVisible()
        addTeardownBlock { @MainActor in window.isHidden = true }
        settle(window)
        let row = try XCTUnwrap(element("office.menu.preferences", in: window))

        XCTAssertTrue(row.accessibilityActivate())
        settle(window)
        XCTAssertEqual(log.events, ["dismiss", "gone", "action"])
    }

    /// Info's lines cost a look at the file: the menu reads them once the row is open, not with the editor or the menu.
    func testInfoIsReadOnlyWhileItsRowIsOpen() throws {
        try exposeAccessibility()
        var reads = 0
        var menu = ShellMenu(rename: { _ in }, delete: {})
        menu.info = {
            reads += 1
            return [(label: "Size", value: "12 KB")]
        }
        let view = ShellMenuView(document: ShellDocument(app: .sheets, name: "Budget", state: "Saved"),
                                 menu: menu, ids: .office, isPopover: true, dismiss: {})
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 700))
        window.rootViewController = UIHostingController(rootView: view)
        window.makeKeyAndVisible()
        addTeardownBlock { @MainActor in window.isHidden = true }
        settle(window)
        XCTAssertEqual(reads, 0)
        XCTAssertTrue(try XCTUnwrap(element("office.menu.info", in: window)).accessibilityActivate())
        settle(window)
        XCTAssertGreaterThan(reads, 0)
        let open = reads
        XCTAssertTrue(try XCTUnwrap(element("office.menu.info", in: window)).accessibilityActivate())
        settle(window)
        XCTAssertEqual(reads, open, "closed again")
    }

    /// The Info row says whether it is open, and its lines are read only while it is.
    func testInfoLinesAreReadOnlyWhileOpen() throws {
        try exposeAccessibility()
        var menu = ShellMenu(rename: { _ in }, delete: {})
        menu.info = { [(label: "Size", value: "12 KB")] }
        let view = ShellMenuView(document: ShellDocument(app: .sheets, name: "Budget", state: "Saved"),
                                 menu: menu, ids: .office, isPopover: true, dismiss: {})
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 700))
        window.rootViewController = UIHostingController(rootView: view)
        window.makeKeyAndVisible()
        addTeardownBlock { @MainActor in window.isHidden = true }
        settle(window)
        let row = { try XCTUnwrap(self.element("office.menu.info", in: window)) }
        XCTAssertEqual(try row().accessibilityValue, AppLocalized("Collapsed"))
        XCTAssertFalse(reads("12 KB", in: window))

        XCTAssertTrue(try row().accessibilityActivate())
        settle(window)
        XCTAssertEqual(try row().accessibilityValue, AppLocalized("Expanded"))
        XCTAssertTrue(reads("12 KB", in: window))

        XCTAssertTrue(try row().accessibilityActivate())
        settle(window)
        XCTAssertEqual(try row().accessibilityValue, AppLocalized("Collapsed"))
        XCTAssertFalse(reads("12 KB", in: window))
    }

    private func reads(_ text: String, in root: NSObject) -> Bool {
        if root.isAccessibilityElement, root.accessibilityLabel?.contains(text) == true { return true }
        var children: [Any] = (root as? UIView)?.subviews ?? []
        children += root.accessibilityElements ?? []
        let count = root.accessibilityElementCount()
        if count != NSNotFound { children += (0..<count).compactMap { root.accessibilityElement(at: $0) } }
        return children.contains { ($0 as? NSObject).map { self.reads(text, in: $0) } == true }
    }

    private final class Log { var events: [String] = [] }

    /// Takes the menu away when it asks to be dismissed.
    private struct Presenter: View {
        let log: Log
        @State private var shown = true

        var body: some View {
            if shown {
                ShellMenuView(document: ShellDocument(app: .docs, name: "Plan", state: "Saved"),
                              menu: menu, ids: .office, isPopover: true,
                              dismiss: { log.events.append("dismiss"); shown = false })
                    .background(Color.clear.onDisappear { log.events.append("gone") })
            }
        }

        private var menu: ShellMenu {
            var menu = ShellMenu(rename: { _ in }, delete: {})
            menu.preferences = { log.events.append("action") }
            return menu
        }
    }

    /// Hosted unit tests expose no accessibility nodes without this (as `StyleComponentTests`; tests only).
    private func exposeAccessibility() throws {
        let root = ProcessInfo.processInfo.environment["IPHONE_SIMULATOR_ROOT"] ?? ""
        guard let handle = dlopen(root + "/usr/lib/libAccessibility.dylib", RTLD_LOCAL),
              let get = dlsym(handle, "_AXSAutomationEnabled"), let set = dlsym(handle, "_AXSSetAutomationEnabled") else {
            throw XCTSkip("accessibility automation symbols are not available")
        }
        let enabled = unsafeBitCast(get, to: (@convention(c) () -> Int32).self)
        let enable = unsafeBitCast(set, to: (@convention(c) (Int32) -> Void).self)
        let previous = enabled()
        enable(1)
        addTeardownBlock { enable(previous); dlclose(handle) }
    }

    /// The accessibility element with `identifier` under `root`.
    private func element(_ identifier: String, in root: NSObject) -> NSObject? {
        if root.responds(to: Selector(("accessibilityIdentifier"))),
           root.value(forKey: "accessibilityIdentifier") as? String == identifier, root.isAccessibilityElement {
            return root
        }
        var children: [Any] = (root as? UIView)?.subviews ?? []
        children += root.accessibilityElements ?? []
        let count = root.accessibilityElementCount()
        if count != NSNotFound { children += (0..<count).compactMap { root.accessibilityElement(at: $0) } }
        return children.lazy.compactMap { ($0 as? NSObject).flatMap { self.element(identifier, in: $0) } }.first
    }

    /// Replaces the field's text as typing does, then presses Return.
    private func type(_ text: String, into field: UITextField) {
        XCTAssertTrue(field.becomeFirstResponder())
        field.selectAll(nil)
        field.insertText(text)
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        field.sendActions(for: .primaryActionTriggered)   // Return: what SwiftUI's `onSubmit` listens to
    }

    private func settle(_ window: UIWindow) {
        window.layoutIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
    }

    private func textField(in view: UIView) -> UITextField? {
        (view as? UITextField) ?? view.subviews.lazy.compactMap { self.textField(in: $0) }.first
    }
}
