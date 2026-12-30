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
        XCTAssertEqual(rowIDs(menu), ["menu.info", "history", "menu.preferences", "menu.delete"])
    }

    func testNoDeleteRowWithoutDelete() {
        var menu = ShellMenu(rename: { _ in }, delete: nil)
        menu.preferences = {}
        XCTAssertEqual(rowIDs(menu), ["menu.preferences"])
    }

    /// With nothing in it the last section is left out, header and all, as every other section is.
    func testAnEmptyLastSectionIsLeftOut() {
        var menu = ShellMenu(rename: { _ in }, delete: nil)
        XCTAssertEqual(menu.sections, [.name])
        menu.projectRows = [ShellMenuRow(id: "history", title: "History", symbol: "clock") {}]
        XCTAssertEqual(menu.sections, [.name, .document])
    }

    /// Every control of the menu and of the keyboard cluster begins with the app's own prefix.
    func testTheMenuAndTheClusterHaveTheAppsIdentifiers() {
        var menu = ShellMenu(rename: { _ in }, delete: {})
        menu.share = {}; menu.print = {}; menu.copy = {}; menu.find = {}; menu.preferences = {}; menu.about = {}
        menu.export = [ShellMenuRow(id: "png", title: "Export", symbol: "photo") {}]
        menu.info = { [] }
        menu.zoom = ShellZoom(percent: 100, canZoomOut: true, canZoomIn: true, zoomOut: {}, zoomIn: {})
        let rows = ["name", "share", "export", "print", "copy", "zoomOut", "zoomIn", "find", "info", "preferences", "about", "delete"]
        for isPopover in [true, false] {
            let view = ShellMenuView(document: ShellDocument(app: .photos, name: "Beach", state: "Saved"), menu: menu,
                                     ids: Self.ids, isPopover: isPopover, dismiss: {})
            let found = hosting.ids(in: hosting.host(view, width: 400, height: 1200, safeArea: false))
            let expected = Set((rows + (isPopover ? [] : ["close"])).map { "menu." + $0 })
            XCTAssertTrue(found.isSuperset(of: expected), "\(expected.subtracting(found))")
            XCTAssertFalse(found.contains { $0.hasPrefix("office.") }, "\(found)")
        }
        let commands = ShellCommands(close: {}, undo: {}, redo: {}, canUndo: true, canRedo: true, ask: {})
        let cluster = ShellKeyboardClusterView(dropped: ShellRail.Tool.allCases, commands: commands, ids: Self.ids, hide: {})
        XCTAssertEqual(cluster.buttons.map(\.accessibilityIdentifier), ["keyboard.ask", "keyboard.undo", "keyboard.redo", "keyboard.hide"])
    }

    /// The Office apps have documents; Photos, Videos and Code have projects: in the menu's title, its last section and the
    /// hint of the title that opens it.
    func testTheMenuIsNamedForWhatTheAppOpens() throws {
        let document = AppLocalized("Document"), project = AppLocalized("Project")
        let nouns: [(apps: [SenkoEditorTitle.App], noun: String, other: String, hint: String)] = [
            ([.docs, .sheets, .slides], document, project, AppLocalized("Document menu")),
            ([.photos, .videos, .code], project, document, AppLocalized("Project menu")),
        ]
        for (apps, noun, other, hint) in nouns {
            for app in apps {
                let document = ShellDocument(app: app, name: "Notes", state: "Saved")
                for (isPopover, count) in [(true, 1), (false, 2)] {
                    let view = ShellMenuView(document: document, menu: ShellMenu(rename: { _ in }, delete: {}), ids: Self.ids,
                                             isPopover: isPopover, dismiss: {})
                    let window = hosting.host(view, width: 400, safeArea: false)
                    let headers = hosting.elements(in: window).filter { $0.accessibilityTraits.contains(.header) }
                    let labels = headers.compactMap(\.accessibilityLabel)
                    XCTAssertGreaterThanOrEqual(labels.filter { $0 == noun }.count, count, "\(app) \(labels)")
                    XCTAssertFalse(labels.contains(other), "\(app) \(labels)")
                }
                for form in [ShellTopForm.phone, .folded, .wide] {
                    let title = hosting.element("title", in: hosting.host(shellBar(form, ask: .none, app: app), width: 600, safeArea: false))
                    XCTAssertEqual(title?.accessibilityHint, hint, "\(app) \(form)")
                }
            }
        }
    }

    /// What is off for now keeps its place, and a note over Export's rows says why, as Share's hint.
    func testWhatIsOffInTheMenuKeepsItsPlace() throws {
        var menu = ShellMenu(rename: { _ in }, delete: {})
        menu.share = {}; menu.copy = {}
        menu.export = [ShellMenuRow(id: "mov", title: "Movie", symbol: "film", enabled: false) {}, ShellMenuRow(id: "png", title: "Image", symbol: "photo") {}]
        menu.projectRows = [ShellMenuRow(id: "history", title: "History", symbol: "clock", enabled: false) {}]
        let on = menuWindow(menu)
        for id in ["menu.share", "menu.export", "menu.copy", "menu.delete"] { XCTAssertTrue(try isOn(id, in: on), id) }
        XCTAssertFalse(try isOn("history", in: on))
        XCTAssertTrue(try XCTUnwrap(hosting.element("menu.share", in: on)).accessibilityHint?.isEmpty ?? true)

        menu.exportNote = "Add a clip to export a video"
        menu.tilesOff = [.share, .copy]
        menu.canDelete = false
        let off = menuWindow(menu)
        for id in ["menu.share", "menu.copy", "menu.delete"] { XCTAssertFalse(try isOn(id, in: off), id) }
        XCTAssertTrue(try isOn("menu.export", in: off))
        XCTAssertEqual(try XCTUnwrap(hosting.element("menu.share", in: off)).accessibilityHint, AppLocalized("Add a clip to export a video"))
        XCTAssertEqual(menu.tiles, [.share, .export, .copy])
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
            XCTAssertEqual(long.name.width, short.name.width, accuracy: 0.5, "\(form): a short name stays whole")
        }
    }

    /// On the folded line a long name and a long detail share the room: neither squeezes the other away.
    func testALongNameAndALongDetailShareTheFoldedLine() throws {
        let long = String(repeating: "a-long-name-", count: 8)
        let parts = try title(.folded, name: long, detail: long)
        let room = parts.state.minX - parts.name.minX
        XCTAssertGreaterThanOrEqual(parts.name.width, room * 0.4, "the name")
        XCTAssertGreaterThanOrEqual(parts.detail.width, room * 0.2, "the detail")
        XCTAssertLessThanOrEqual(parts.name.maxX, parts.detail.minX)
        XCTAssertLessThanOrEqual(parts.detail.maxX, parts.state.minX)
        XCTAssertEqual(parts.state.width, try title(.folded, detail: "main").state.width, accuracy: 0.5, "the state stays whole")
        XCTAssertLessThanOrEqual(parts.state.maxX, parts.bar.maxX)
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

    /// The pill shows the panel open only where it also puts it away (Code): elsewhere a tap changes nothing.
    func testThePillLooksOnWhereItPutsThePanelAway() throws {
        func picture(open: Bool, toggles: Bool) -> Data? {
            var commands = ShellCommands(close: {}, undo: {}, redo: {}, canUndo: true, canRedo: true, ask: {})
            commands.askOpen = open
            commands.askToggles = toggles
            let window = hosting.host(shellBar(.wide, ask: .pill, commands: commands), width: 700, height: 200, safeArea: false)
            return UIGraphicsImageRenderer(bounds: window.bounds).image { window.layer.render(in: $0.cgContext) }.pngData()
        }
        let closed = try XCTUnwrap(picture(open: false, toggles: true))
        XCTAssertNotEqual(picture(open: true, toggles: true), closed)
        XCTAssertEqual(picture(open: true, toggles: false), closed)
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

    /// Close and Ask Senko can be off, wherever the form puts them; the other commands are as they were.
    func testCloseAndAskCanBeOff() throws {
        for off in [false, true] {
            var commands = ShellCommands(close: {}, undo: {}, redo: {}, canUndo: true, canRedo: true, ask: {})
            if off { commands.canClose = false; commands.canAsk = false }
            for (form, ask, width) in [(ShellTopForm.phone, ShellAskForm.button, 390.0), (.wide, .pill, 700), (.wide, .pill, 560)] {
                let window = hosting.host(shellBar(form, ask: ask, commands: commands), width: width, height: 200, safeArea: false)
                XCTAssertEqual(try isOn("close", in: window), !off, "\(form) \(width)")
                XCTAssertEqual(try isOn("ask", in: window), !off, "\(form) \(width)")
                XCTAssertTrue(try isOn("undo", in: window), "\(form) \(width)")
            }
            let rail = hosting.host(VStack {
                ShellRailClose(id: "close", commands: commands)
                ShellRailTools(tools: ShellRail.Tool.allCases, commands: commands, ids: Self.ids)
            }, width: 200, safeArea: false)
            XCTAssertEqual(try isOn("close", in: rail), !off)
            XCTAssertEqual(try isOn("ask", in: rail), !off)
            XCTAssertTrue(try isOn("undo", in: rail))
            let cluster = ShellKeyboardClusterView(dropped: ShellRail.Tool.allCases, commands: commands, ids: Self.ids, hide: {})
            XCTAssertEqual(cluster.buttons.filter(\.isEnabled).map(\.accessibilityIdentifier),
                           (off ? [] : ["keyboard.ask"]) + ["keyboard.undo", "keyboard.redo", "keyboard.hide"])
        }
    }

    // MARK: Identifiers

    func testTheBarHasTheAppsIdentifiers() {
        XCTAssertEqual(ShellIDs.office, ShellIDs(close: "office.close", title: "office.title", undo: "office.undo",
                                                 redo: "office.redo", ask: "office.ask", action: "office.action",
                                                 menu: "office.menu", keyboard: "office.keyboard"))
        let ids = hosting.ids(in: bar(.phone, ask: .button, width: 390))
        XCTAssertTrue(ids.isSuperset(of: ["close", "title", "undo", "redo", "ask"]), "\(ids)")
        XCTAssertTrue(hosting.ids(in: bar(.wide, ask: .none, width: 700)).isDisjoint(with: ["ask"]))
    }

    // MARK: The state's life

    /// What an editor's model is to a shell: its commands and menu keep it.
    private final class Model {}

    /// A shell as the apps build one: what goes through its `afterPanel` reads the shell, its state included.
    private struct Shell: View {
        let model: Model
        let found: (ShellTopState) -> Void
        @State private var top = ShellTopState()

        private var form: ShellTopForm { top.hasSideRail ? .folded : .phone }

        var body: some View {
            let commands = ShellCommands(close: { _ = model }, undo: {}, redo: {}, canUndo: true, canRedo: true, ask: {})
            let menu = ShellMenu(rename: { _ in _ = model })
            let document = ShellDocument(app: .photos, name: "Beach", state: "Saved")
            VStack(spacing: 0) {
                ShellBar(form: form, document: document, commands: commands, ids: ShellTopTests.ids, ask: .button, action: nil,
                         openInWindow: nil, state: top, menu: menu)
                Color.clear.accessibilityElement().accessibilityLabel(Text(verbatim: "\(form)")).accessibilityIdentifier("form")
            }
            .shellTop(form: form, commands: commands, ids: ShellTopTests.ids, state: top, menu: menu, document: document,
                      afterPanel: ShellAfterPanel(perform: leavingPanel))
            .onAppear { found(top) }
        }

        private func leavingPanel(_ action: () -> Void) {
            guard top.menuIsUp || !top.menuIsUp else { return }
            action()
        }
    }

    /// Runs the main loop until `done`, for up to 5 seconds.
    private func wait(_ window: UIWindow, _ done: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(5)
        while !done(), Date() < deadline {
            hosting.settle(window, turns: 1)
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    /// Closing the editor lets go of the shell's state and of the editor's model.
    func testAClosedShellLetsGoOfItsStateAndTheModel() async throws {
        weak var model: Model?
        weak var state: ShellTopState?
        let window = autoreleasepool {
            let made = Model()
            model = made
            return hosting.host(Shell(model: made) { state = $0 }, width: 390)
        }
        XCTAssertNotNil(model)
        XCTAssertNotNil(state)
        window.rootViewController = nil
        try await wait(window) { model == nil && state == nil }
        XCTAssertNil(model, "the editor's model")
        XCTAssertNil(state, "the shell's state")
    }

    /// The same for the Office shell, whose commands, menu and canvas have the editor's model.
    func testAClosedOfficeShellLetsGoOfTheModel() async throws {
        weak var model: Model?
        let window = autoreleasepool {
            let made = Model()
            model = made
            let commands = ShellCommands(close: { _ = made }, undo: {}, redo: {}, canUndo: true, canRedo: true, ask: {})
            return hosting.host(OfficeShell(document: ShellDocument(app: .docs, name: "Plan", state: "Saved"), commands: commands,
                                            menu: ShellMenu(rename: { _ in _ = made }), groups: [], selectedGroup: .constant(nil),
                                            isEditingText: false) {} canvas: {
                Color.clear.onTapGesture { _ = made }
            } bottomStrip: {} ribbon: {} panel: { _ in EmptyView() }, width: 390)
        }
        XCTAssertNotNil(model)
        window.rootViewController = nil
        try await wait(window) { model == nil }
        XCTAssertNil(model)
    }

    // MARK: The side rail

    /// A window whose insets the test sets: the rail's on the right, or none.
    private final class RailWindow: UIWindow {
        var hasRail = false
        override var safeAreaInsets: UIEdgeInsets { UIEdgeInsets(top: 0, left: 0, bottom: 0, right: hasRail ? 84 : 0) }
    }

    /// Only the window's right inset changes, not its size (an unfolded Duo turned the other way round, or insets that come
    /// after the first layout): the form follows, the first change included.
    func testTheFormFollowsTheWindowsSideRail() async throws {
        for startsWithRail in [false, true] {
            let window = try XCTUnwrap(hosting.host(Shell(model: Model()) { _ in }, width: 466, makeWindow: { scene in
                let window = RailWindow(windowScene: scene)
                window.hasRail = startsWithRail
                return window
            }) as? RailWindow)
            func form() -> String? { hosting.element("form", in: window)?.accessibilityLabel }
            XCTAssertEqual(form(), startsWithRail ? "folded" : "phone")
            for rail in [!startsWithRail, startsWithRail] {
                window.hasRail = rail
                // What UIKit does with a new inset: the content's safe area moves (with a rail, still as far as the rail).
                window.rootViewController?.additionalSafeAreaInsets.right = rail == startsWithRail ? 0 : rail ? -20 : 20
                let expected = rail ? "folded" : "phone"
                try await wait(window) { form() == expected }
                XCTAssertEqual(form(), expected, "starting \(startsWithRail ? "with" : "without") the rail")
            }
        }
    }

    // MARK: Helpers

    fileprivate static let ids = ShellIDs(close: "close", title: "title", undo: "undo", redo: "redo", ask: "ask", action: "action",
                                           menu: "menu", keyboard: "keyboard")

    private func shellBar(_ form: ShellTopForm, ask: ShellAskForm, app: SenkoEditorTitle.App = .code, name: String = "Notes",
                          detail: String? = nil,
                          commands: ShellCommands = ShellCommands(close: {}, undo: {}, redo: {}, canUndo: true, canRedo: true, ask: {})) -> ShellBar {
        ShellBar(form: form, document: ShellDocument(app: app, name: name, detail: detail, state: "Saved"),
                 commands: commands, ids: Self.ids, ask: ask, action: nil, openInWindow: nil, state: ShellTopState(),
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
    private func title(_ form: ShellTopForm, name: String = "Notes", detail: String) throws -> Title {
        #if DEBUG
        let parts = Parts()
        let view = shellBar(form, ask: .button, name: name, detail: detail)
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

    private func menuWindow(_ menu: ShellMenu) -> UIWindow {
        let view = ShellMenuView(document: ShellDocument(app: .photos, name: "Beach", state: "Saved"), menu: menu,
                                 ids: Self.ids, isPopover: true, dismiss: {})
        return hosting.host(view, width: 400, height: 900, safeArea: false)
    }

    private func isOn(_ id: String, in window: UIWindow) throws -> Bool {
        try !XCTUnwrap(hosting.element(id, in: window), id).accessibilityTraits.contains(.notEnabled)
    }

    /// The identifiers of the menu's rows, top to bottom.
    private func rowIDs(_ menu: ShellMenu) -> [String] {
        let window = menuWindow(menu)
        let rows = hosting.elements(in: window).compactMap { element -> (id: String, y: CGFloat)? in
            guard let id = SlidesHosting.identifier(element), element.isAccessibilityElement,
                  element.accessibilityTraits.contains(.button) else { return nil }
            return (id, element.accessibilityFrame.minY)
        }
        return rows.sorted { $0.y < $1.y }.map(\.id).reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }
}
