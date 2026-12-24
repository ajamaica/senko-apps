import SwiftUI
import UIKit
import XCTest
@testable import Senko

/// The ribbon's tab, held outside the view so a test can read and set it.
@MainActor @Observable private final class RibbonTab {
    var tab = OfficeRibbon.Tab.home
}

private struct RibbonHost: View {
    let model: OfficeEditorModel
    @Bindable var state: RibbonTab

    var body: some View {
        VStack(spacing: 0) {
            OfficeRibbon(model: model, tab: $state.tab)
            Spacer(minLength: 0)
        }
    }
}

/// Phase 6 Task 2 (SPEC "Wide layout, ribbon, shortcuts and pointer" 5 and 9; plan rulings 6–8):
/// the ribbon lays out the format sheet's own controls in one row per tab, overflowing into More,
/// with a Table tab while WordCraft's caret is in a table. Hosted in a window; the controls are found
/// through their accessibility elements, as VoiceOver and XCUITest see them. The editor is on WordCraft.
@MainActor
final class OfficeRibbonTests: XCTestCase {
    private var root: URL!
    private var store: DocumentStore!
    private var windows: [UIWindow] = []
    private var restoreAccessibility: (() -> Void)?

    override func setUp() async throws {
        try requireEnglishStrings()
        restoreAccessibility = try exposeHostedAccessibility()
        root = try OfficeFixtures.temporaryDirectory().appendingPathComponent("Documents")
        store = DocumentStore(root: root)
        UserDefaults.standard.removeObject(forKey: "officePreservedBannerSeen")
    }

    override func tearDown() async throws {
        for window in windows {
            window.rootViewController?.dismiss(animated: false)
            window.isHidden = true
        }
        windows = []
        restoreAccessibility?()
        restoreAccessibility = nil
        UserDefaults.standard.removeObject(forKey: "officePreservedBannerSeen")
        try? FileManager.default.removeItem(at: root.deletingLastPathComponent())
    }

    // MARK: Helpers

    private static let home = ["font", "size", "bold", "italic", "underline", "strike", "superscript", "subscript",
                               "highlight", "color", "clear", "left", "center", "right", "justify",
                               "bullets", "numbering", "outdent", "indent"].map { "office.format.\($0)" }
    private static let table = ["rowAbove", "rowBelow", "columnLeft", "columnRight", "deleteRow", "deleteColumn", "deleteTable"]
        .map { "office.ribbon.table.\($0)" }

    private func open(_ markdown: String) async throws -> OfficeEditorModel {
        try await WordCraftTestEditor.open(markdown, store: store)
    }

    /// A window `width` wide showing `view`.
    @discardableResult
    private func host<V: View>(_ view: V, width: CGFloat) -> UIWindow {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: width, height: 834))
        let controller = UIHostingController(rootView: view)
        window.rootViewController = controller
        window.makeKeyAndVisible()
        windows.append(window)
        settle(window)
        return window
    }

    private func settle(_ window: UIWindow) {
        for _ in 0..<6 {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            window.layoutIfNeeded()
        }
    }

    private static func identifier(_ object: NSObject) -> String? {
        object.responds(to: Selector(("accessibilityIdentifier"))) ? object.value(forKey: "accessibilityIdentifier") as? String : nil
    }

    /// Every accessibility element under `window` (its views and SwiftUI's nodes), presented popovers included.
    private func elements(in window: UIWindow) -> [NSObject] {
        var found: [NSObject] = []
        func walk(_ object: NSObject, _ depth: Int) {
            guard depth < 60 else { return }
            found.append(object)
            if let view = object as? UIView { view.subviews.forEach { walk($0, depth + 1) } }
            for child in object.accessibilityElements ?? [] { if let child = child as? NSObject { walk(child, depth + 1) } }
        }
        walk(window, 0)
        return found
    }

    private func element(_ id: String, in window: UIWindow) -> NSObject? {
        elements(in: window).first { Self.identifier($0) == id }
    }

    private func ids(in window: UIWindow) -> Set<String> {
        Set(elements(in: window).compactMap(Self.identifier))
    }

    private func activate(_ id: String, in window: UIWindow, file: StaticString = #filePath, line: UInt = #line) {
        guard let element = element(id, in: window) else { return XCTFail("no \(id)", file: file, line: line) }
        XCTAssertTrue(element.accessibilityActivate(), "\(id) activates", file: file, line: line)
        settle(window)
    }

    // MARK: Tests

    /// Final review, parked 5: the font field's pointer tooltip (`.help`) shows the whole name, but VoiceOver
    /// reads the name once, as the value, not again as a hint.
    func testTheFontNameIsReadOnce() async throws {
        let model = try await open("Hello")
        try await WordCraftTestEditor.select(model, block: 0, from: 0, to: 5)
        model.setFont("Georgia")
        try await WordCraftTestEditor.select(model, block: 0, from: 2, to: 2)
        let window = host(RibbonHost(model: model, state: RibbonTab()), width: 1194)
        XCTAssertEqual(model.format.font, "Georgia")
        let font = try XCTUnwrap(element("office.format.font", in: window))
        XCTAssertEqual(font.accessibilityValue, "Georgia")
        XCTAssertFalse((font.accessibilityHint ?? "").contains("Georgia"), "the hint is \(font.accessibilityHint ?? "nil")")
    }

    func testTheRibbonShowsTheSheetsControlsInOneRow() async throws {
        let model = try await open("Hello")
        let window = host(RibbonHost(model: model, state: RibbonTab()), width: 1194)
        let found = ids(in: window)
        XCTAssertNotNil(element("office.ribbon", in: window), "the ribbon")
        for id in ["home", "insert", "styles"] { XCTAssertTrue(found.contains("office.ribbon.tab.\(id)"), id) }
        XCTAssertFalse(found.contains("office.ribbon.tab.table"), "no Table tab outside a table")
        var rows: [String: CGFloat] = [:]
        for id in Self.home {
            guard let item = element(id, in: window) else {
                XCTFail("no \(id)")
                continue
            }
            XCTAssertFalse((item.accessibilityLabel ?? "").isEmpty, "\(id) has a label")
            rows[id] = item.accessibilityFrame.midY
        }
        let mid = try XCTUnwrap(rows["office.format.bold"])
        for (id, y) in rows { XCTAssertEqual(y, mid, accuracy: 1, "\(id) is in the row") }
        XCTAssertFalse(found.contains("office.ribbon.more"), "everything fits at 1194")
        // Fix round 1 M6: a tab bar to VoiceOver ("Home, tab, 1 of 6"): the row has the tab-bar trait and
        // exactly its tabs as its elements, in order, the chosen one selected.
        let strip = try XCTUnwrap(element("office.ribbon.tabs", in: window))
        XCTAssertTrue(strip.accessibilityTraits.contains(.tabBar))
        let tabs = try XCTUnwrap(strip.accessibilityElements as? [NSObject])
        XCTAssertEqual(tabs.compactMap(Self.identifier), ["home", "insert", "styles", "layout", "review", "view"].map { "office.ribbon.tab.\($0)" })
        XCTAssertEqual(tabs.map { $0.accessibilityTraits.contains(.selected) }, [true, false, false, false, false, false])
        XCTAssertEqual(tabs.map(\.accessibilityLabel), ["Home", "Insert", "Styles", "Layout", "Review", "View"])
        // Toggles report their state (SPEC "Wide layout…" 9).
        XCTAssertEqual(element("office.format.bold", in: window)?.accessibilityValue, "Off")
    }

    func testOverflowMovesTrailingGroupsToMore() async throws {
        let model = try await open("Hello")
        let wide = host(RibbonHost(model: model, state: RibbonTab()), width: 1194)
        // The items' own widths, as the ribbon measures them.
        let groups = OfficeFormatControls.groups(.home, model: model)
        let ids = groups.map { $0.map(OfficeFormatControls.identifier) }
        let widths = try ids.map { group in
            try group.map { id in Double(try XCTUnwrap(element(id, in: wide), id).accessibilityFrame.width) }
        }
        wide.isHidden = true
        let fit = OfficeRibbonFit.fit(widths, available: 700 - 32)
        XCTAssertTrue(fit.more, "700 is too narrow for the whole Home row")
        let shown = fit.groups > 0 ? Array(ids.prefix(fit.groups).joined()) : Array(ids[0].prefix(fit.items))
        let moved = Set(ids.joined()).subtracting(shown)

        let window = host(RibbonHost(model: model, state: RibbonTab()), width: 700)
        let found = self.ids(in: window)
        XCTAssertTrue(found.contains("office.ribbon.more"), "More shows")
        XCTAssertEqual(Set(ids.joined()).subtracting(found), moved, "exactly the trailing groups are missing")
        for id in shown { XCTAssertTrue(found.contains(id), "\(id) stays in the row") }
        XCTAssertEqual(element("office.ribbon.more", in: window)?.accessibilityLabel, "More")
        XCTAssertEqual(element("office.ribbon.more", in: window)?.accessibilityValue, "Collapsed")

        activate("office.ribbon.more", in: window)
        XCTAssertEqual(element("office.ribbon.more", in: window)?.accessibilityValue, "Expanded")
        let opened = self.ids(in: window)
        for id in moved { XCTAssertTrue(opened.contains(id), "\(id) is in More") }
    }

    func testTheTableTabAppearsOnlyInATable() async throws {
        let model = try await open("Before\n\n| A | B |\n|---|---|\n| C | D |\n\nAfter")
        let canvas = try XCTUnwrap(model.wordcraft)
        let state = RibbonTab()
        let window = host(RibbonHost(model: model, state: state), width: 1194)
        XCTAssertFalse(ids(in: window).contains("office.ribbon.tab.table"), "not in the body")

        // The caret into the table's second row, first cell: block 1, row 1, cell 0, its first paragraph.
        canvas.select(anchor: DocsPos(path: [1, 1, 0, 0], off: 0), focus: DocsPos(path: [1, 1, 0, 0], off: 0))
        await canvas.idle()
        settle(window)
        XCTAssertTrue(model.tableTabAvailable)
        XCTAssertTrue(ids(in: window).contains("office.ribbon.tab.table"), "in a table")
        activate("office.ribbon.tab.table", in: window)
        XCTAssertEqual(state.tab, .table)
        for (id, command) in zip(Self.table, OfficeEditorModel.TableCommand.allCases) {
            guard let item = element(id, in: window) else {
                XCTFail("no \(id)")
                continue
            }
            XCTAssertFalse(item.accessibilityTraits.contains(.notEnabled), id)
            XCTAssertEqual(item.accessibilityLabel, command.title)
        }
        // A command runs on WordCraft's table: a row below the caret's.
        activate("office.ribbon.table.rowBelow", in: window)
        await canvas.idle()
        let markdown = try await WordCraftTestEditor.markdown(model)
        XCTAssertEqual(markdown.components(separatedBy: "\n").filter { $0.hasPrefix("|") }.count, 4, markdown)

        canvas.select(anchor: DocsPos(path: [0], off: 0), focus: DocsPos(path: [0], off: 0))
        await canvas.idle()
        settle(window)
        XCTAssertFalse(model.tableTabAvailable)
        XCTAssertEqual(state.tab, .home, "leaving the table selects Home")
        XCTAssertFalse(ids(in: window).contains("office.ribbon.tab.table"))
    }

    func testRibbonButtonsCallTheSameCommandsAsTheSheet() async throws {
        let cases: [(name: String, tab: OfficeRibbon.Tab, sheet: OfficeFormatSheet.Tab, id: String)] = [
            ("Bold", .home, .home, "office.format.bold"),
            ("Center", .home, .home, "office.format.center"),
            ("Bullets", .home, .home, "office.format.bullets"),
            ("Heading 1", .styles, .styles, "office.format.style.Heading1"),
        ]
        for (name, tab, sheetTab, id) in cases {
            let ribbonModel = try await open("Hello world\n\nSecond")
            let sheetModel = try await open("Hello world\n\nSecond")
            for model in [ribbonModel, sheetModel] { try await WordCraftTestEditor.select(model, block: 0, from: 0, to: 5) }
            let state = RibbonTab()
            state.tab = tab
            let ribbon = host(RibbonHost(model: ribbonModel, state: state), width: 1194)
            let sheet = host(OfficeFormatSheet(model: sheetModel, presentation: .sheet, tab: .constant(sheetTab)), width: 402)
            let before = try await WordCraftTestEditor.markdown(ribbonModel)
            let formatBefore = ribbonModel.format
            activate(id, in: ribbon)
            activate(id, in: sheet)
            let ribbonMarkdown = try await WordCraftTestEditor.markdown(ribbonModel)
            let sheetMarkdown = try await WordCraftTestEditor.markdown(sheetModel)
            XCTAssertTrue(ribbonMarkdown != before || ribbonModel.format != formatBefore, "\(name) changed the document")
            XCTAssertEqual(ribbonMarkdown, sheetMarkdown, name)
            XCTAssertEqual(ribbonModel.format, sheetModel.format, name)
            XCTAssertEqual(ribbonModel.canUndo, sheetModel.canUndo, name)
            ribbon.isHidden = true
            sheet.isHidden = true
        }
    }

    // MARK: Task 6 fix round 1

    /// Problems with the ribbon in `window`: wider than the window, or a placed item outside it.
    private func overflow(_ window: UIWindow, _ name: String) -> [String] {
        var found: [String] = []
        guard let ribbon = element("office.ribbon", in: window) else { return ["\(name): no ribbon"] }
        let bounds = window.bounds.insetBy(dx: -0.5, dy: -0.5)
        if !bounds.contains(ribbon.accessibilityFrame) { found.append("\(name): the ribbon \(ribbon.accessibilityFrame) is wider than the window \(window.bounds)") }
        // The width the ribbon fits to is the window's, never its content's (a latch would leave it wider).
        if OfficeRibbonLabelProbe.width > window.bounds.width + 0.5 {
            found.append("\(name): the ribbon fits to \(OfficeRibbonLabelProbe.width) in a \(window.bounds.width) window")
        }
        for id in Self.home {
            guard let item = element(id, in: window) else { continue }
            if !bounds.contains(item.accessibilityFrame) { found.append("\(name): \(id) at \(item.accessibilityFrame) is off the window") }
        }
        return found
    }

    /// F1: the ribbon fits the room it is offered, every time. Shown wide (no More), then narrowed as a rotation
    /// or a smaller Stage Manager window does, then widened again: it never stays wider than the window, More
    /// comes back when Home doesn't fit, and the groups come back from More when it does.
    func testTheRibbonRefitsWhenTheWindowNarrowsAndWidens() async throws {
        let model = try await open("Hello")
        let window = host(RibbonHost(model: model, state: RibbonTab()), width: 1194)
        XCTAssertNil(element("office.ribbon.more", in: window), "Home fits at 1194")
        var found: [String] = []
        for width in [834.0, 668.0] {
            window.frame = CGRect(x: 0, y: 0, width: width, height: 834)
            settle(window)
            found += overflow(window, "\(Int(width))")
            if element("office.ribbon.more", in: window) == nil { found.append("\(Int(width)): no More") }
        }
        window.frame = CGRect(x: 0, y: 0, width: 1194, height: 834)
        settle(window)
        found += overflow(window, "1194 again")
        if element("office.ribbon.more", in: window) != nil { found.append("1194 again: More stays") }
        for id in Self.home where element(id, in: window) == nil { found.append("1194 again: \(id) didn't come back from More") }
        XCTAssertTrue(found.isEmpty, found.joined(separator: "\n"))
    }

    /// F2: a document's font name is data of any length. At the narrowest page width (668) a 60-character name
    /// is cut at its tail inside a field at most 200 pt wide, the ribbon fits, Home isn't emptied into More
    /// (its first group stays in the row; before, the field took the whole row), and VoiceOver still says the whole name.
    func testALongFontNameIsCutAtItsTailAndKeepsHomeInTheRow() async throws {
        let name = String(repeating: "Wide Font Name ", count: 4).trimmingCharacters(in: .whitespaces) + " Bold"
        XCTAssertGreaterThanOrEqual(name.count, 60)
        let model = try await open("Hello world")
        try await WordCraftTestEditor.select(model, block: 0, from: 0, to: 5)
        model.setFont(name)
        await model.wordcraft?.idle()
        XCTAssertEqual(model.format.font, name)
        let window = host(RibbonHost(model: model, state: RibbonTab()), width: 668)
        var found = overflow(window, "668")
        let font = try XCTUnwrap(element("office.format.font", in: window))
        XCTAssertLessThanOrEqual(font.accessibilityFrame.width, 200.5, "the field is at most 200 wide")
        XCTAssertGreaterThanOrEqual(font.accessibilityFrame.width, 119.5)
        XCTAssertEqual(font.accessibilityValue, name, "VoiceOver says the whole name")
        for id in ["office.format.size"] where element(id, in: window) == nil {
            found.append("\(id) left the row")
        }
        XCTAssertTrue(found.isEmpty, found.joined(separator: "\n"))
    }
}
