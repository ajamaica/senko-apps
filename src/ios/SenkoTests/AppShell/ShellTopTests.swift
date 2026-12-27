import SwiftUI
import UIKit
import XCTest
@testable import Senko

/// The top the app shells share, where it does more than the Office apps need (docs/design/senko-style.md, "App shell
/// top"): the title's detail, the app's own rows in the menu, the identifiers and the Ask Senko pill.
@MainActor
final class ShellTopTests: XCTestCase {
    private var hosting: SlidesHosting!

    override func setUp() async throws {
        hosting = SlidesHosting()
        try await hosting.waitForScene()
    }

    override func tearDown() async throws { await hosting.tearDown() }

    // MARK: The menu

    func testProjectRowsSitBetweenInfoAndPreferences() {
        var menu = ShellMenu(rename: { _ in }, delete: {})
        menu.info = { [] }
        menu.projectRows = [ShellMenuRow(id: "history", title: "History", symbol: "clock") {}]
        menu.preferences = {}
        XCTAssertEqual(rowIDs(menu), ["office.menu.info", "history", "office.menu.preferences", "office.menu.delete"])
    }

    func testNoDeleteRowWithoutDelete() {
        var menu = ShellMenu(rename: { _ in }, delete: nil)
        menu.preferences = {}
        XCTAssertEqual(rowIDs(menu), ["office.menu.preferences"])
    }

    /// With nothing in it the last section is left out, header and all, as every other section is.
    func testAnEmptyLastSectionIsLeftOut() {
        var menu = ShellMenu(rename: { _ in }, delete: nil)
        XCTAssertEqual(menu.sections, [.name])
        menu.projectRows = [ShellMenuRow(id: "history", title: "History", symbol: "clock") {}]
        XCTAssertEqual(menu.sections, [.name, .document])
    }

    // MARK: The title

    /// The detail is before the state: beside it under the name in the bar, and on the folded title's one line.
    func testDetailSitsBetweenNameAndState() throws {
        let phone = try title(.phone, detail: "main")
        XCTAssertEqual(phone.name.minX, phone.detail.minX, accuracy: 0.5)
        XCTAssertLessThan(phone.name.midY, phone.detail.midY, "under the name")
        XCTAssertEqual(phone.detail.midY, phone.state.midY, accuracy: 0.5)
        XCTAssertLessThan(phone.detail.maxX, phone.state.minX)
        XCTAssertEqual(phone.bar.height, 48, accuracy: 0.5)
        XCTAssertEqual(phone.label, "Notes, main, Saved")

        let folded = try title(.folded, detail: "main")
        XCTAssertLessThan(folded.name.maxX, folded.detail.minX)
        XCTAssertLessThan(folded.detail.maxX, folded.state.minX)
        for part in [folded.detail, folded.state] { XCTAssertEqual(part.midY, folded.name.midY, accuracy: 3, "one line") }
        XCTAssertEqual(folded.bar.height, 44, accuracy: 0.5)
        XCTAssertEqual(folded.label, "Notes, main, Saved")
    }

    /// A long branch gives way before the state does.
    func testALongDetailLeavesTheStateWhole() throws {
        let branch = String(repeating: "feature/a-long-branch-", count: 4)
        for form in [ShellTopForm.phone, .folded] {
            let short = try title(form, detail: "main"), long = try title(form, detail: branch)
            XCTAssertEqual(long.state.width, short.state.width, accuracy: 0.5, "\(form)")
            XCTAssertLessThanOrEqual(long.state.maxX, long.bar.maxX, "\(form)")
            XCTAssertGreaterThan(long.detail.width, short.detail.width, "\(form): as much of it as fits")
            XCTAssertLessThanOrEqual(long.detail.maxX, long.state.minX, "\(form)")
            XCTAssertGreaterThan(long.name.width, 20, "\(form)")
        }
    }

    // MARK: Ask Senko

    /// The pill has its label where the bar has room, and is the mark alone under 600.
    func testPillOnWide() throws {
        let wide = bar(.wide, ask: .pill, width: 700)
        let pill = try XCTUnwrap(hosting.element("ask", in: wide))
        XCTAssertEqual(pill.accessibilityLabel, AppLocalized("Ask Senko"))
        XCTAssertTrue(pill.accessibilityTraits.contains(.button))
        XCTAssertGreaterThan(pill.accessibilityFrame.width, 100, "the mark and its label")
        XCTAssertEqual(pill.accessibilityFrame.maxX, 700 - SenkoSpace.s8, accuracy: 0.5, "at the trailing end")
        let redo = try XCTUnwrap(hosting.element("redo", in: wide))
        XCTAssertGreaterThanOrEqual(pill.accessibilityFrame.minX, redo.accessibilityFrame.maxX)

        let narrow = bar(.wide, ask: .pill, width: 560)
        let mark = try XCTUnwrap(hosting.element("ask", in: narrow))
        XCTAssertEqual(mark.accessibilityLabel, AppLocalized("Ask Senko"))
        XCTAssertLessThanOrEqual(mark.accessibilityFrame.width, SenkoControl.hitArea, "the mark alone")
        XCTAssertEqual(mark.accessibilityFrame.maxX, 560 - SenkoSpace.s8, accuracy: 0.5)
    }

    func testThePillStartsAt600() {
        XCTAssertFalse(ShellAskForm.pill.showsPill(barWidth: 599))
        XCTAssertTrue(ShellAskForm.pill.showsPill(barWidth: 600))
        XCTAssertFalse(ShellAskForm.button.showsPill(barWidth: 900))
        XCTAssertFalse(ShellAskForm.none.showsPill(barWidth: 900))
    }

    /// At the largest text the pill stays inside the bar's 48.
    func testThePillFitsTheBarAtTheLargestText() throws {
        let window = bar(.wide, ask: .pill, width: 1000, typeSize: .accessibility5)
        let pill = try XCTUnwrap(hosting.element("ask", in: window)).accessibilityFrame
        XCTAssertGreaterThan(pill.width, 100)
        XCTAssertLessThanOrEqual(pill.height, ShellMetrics.bar)
    }

    // MARK: Identifiers

    func testTheBarHasTheAppsIdentifiers() {
        XCTAssertEqual(ShellIDs.office, ShellIDs(close: "office.close", title: "office.title", undo: "office.undo",
                                                 redo: "office.redo", ask: "office.ask", action: "office.action"))
        let ids = hosting.ids(in: bar(.phone, ask: .button, width: 390))
        XCTAssertTrue(ids.isSuperset(of: ["close", "title", "undo", "redo", "ask"]), "\(ids)")
        XCTAssertTrue(hosting.ids(in: bar(.wide, ask: .none, width: 700)).isDisjoint(with: ["ask"]))
    }

    // MARK: Helpers

    private static let ids = ShellIDs(close: "close", title: "title", undo: "undo", redo: "redo", ask: "ask", action: "action")

    private func shellBar(_ form: ShellTopForm, ask: ShellAskForm, detail: String? = nil) -> ShellBar {
        ShellBar(form: form, document: ShellDocument(app: .code, name: "Notes", detail: detail, state: "Saved"),
                 commands: ShellCommands(close: {}, undo: {}, redo: {}, canUndo: true, canRedo: true, ask: {}),
                 ids: Self.ids, ask: ask, action: nil, openInWindow: nil, state: ShellTopState(),
                 menu: ShellMenu(rename: { _ in }))
    }

    private func bar(_ form: ShellTopForm, ask: ShellAskForm, width: CGFloat, typeSize: DynamicTypeSize = .large) -> UIWindow {
        hosting.host(shellBar(form, ask: ask), width: width, height: 200, typeSize: typeSize, safeArea: false)
    }

    private struct Title {
        var name = CGRect.zero, detail = CGRect.zero, state = CGRect.zero
        /// The title's button.
        var bar = CGRect.zero
        var label: String?
    }

    private final class Parts { var title = Title() }

    /// Where the title's parts are, from the anchors it reports (it is one button to accessibility).
    private func title(_ form: ShellTopForm, detail: String) throws -> Title {
        #if DEBUG
        let parts = Parts()
        let view = shellBar(form, ask: .button, detail: detail)
            .overlayPreferenceValue(SenkoEditorTitleNameKey.self) { Probe(anchor: $0) { parts.title.name = $0 } }
            .overlayPreferenceValue(SenkoEditorTitleDetailKey.self) { Probe(anchor: $0) { parts.title.detail = $0 } }
            .overlayPreferenceValue(SenkoEditorTitleStateKey.self) { Probe(anchor: $0) { parts.title.state = $0 } }
        let window = hosting.host(view, width: 390, height: 200, safeArea: false)
        let button = try XCTUnwrap(hosting.element("title", in: window))
        parts.title.bar = button.accessibilityFrame
        parts.title.label = button.accessibilityLabel
        return parts.title
        #else
        throw XCTSkip("the title reports its parts in debug builds")
        #endif
    }

    private struct Probe: View {
        let anchor: Anchor<CGRect>?
        let found: (CGRect) -> Void

        var body: some View {
            GeometryReader { proxy in
                let frame = anchor.map { proxy[$0] } ?? .zero
                Color.clear.onChange(of: frame, initial: true) { found($1) }
            }
            .allowsHitTesting(false)
        }
    }

    /// The identifiers of the menu's rows, top to bottom.
    private func rowIDs(_ menu: ShellMenu) -> [String] {
        let view = ShellMenuView(document: ShellDocument(app: .photos, name: "Beach", state: "Saved"), menu: menu,
                                 isPopover: true, dismiss: {})
        let window = hosting.host(view, width: 400, height: 900, safeArea: false)
        let rows = hosting.elements(in: window).compactMap { element -> (id: String, y: CGFloat)? in
            guard let id = SlidesHosting.identifier(element), element.isAccessibilityElement,
                  element.accessibilityTraits.contains(.button) else { return nil }
            return (id, element.accessibilityFrame.minY)
        }
        return rows.sorted { $0.y < $1.y }.map(\.id).reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }
}
