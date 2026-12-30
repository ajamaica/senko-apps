import SwiftUI
import UIKit
import XCTest
@testable import Senko

/// The Office app shell's container: what each layout shows and where, the Document menu, the tool panel and the
/// folded rail with the keyboard up.
@MainActor
final class OfficeShellTests: XCTestCase {
    private var hosting: SlidesHosting!

    override func setUp() async throws {
        hosting = SlidesHosting()
        try await hosting.waitForScene()
    }

    override func tearDown() async throws { await hosting.tearDown() }

    // MARK: Phone

    func testThePhoneBarHoldsTheFiveItems() throws {
        let window = phone()
        let bar = try frames(Self.barItems, in: window)
        let canvas = try frame("canvas", in: window)
        let title = try frame("office.title", in: window)
        XCTAssertEqual(title.height, 48, accuracy: 0.5)
        // The bar starts at the top and the top strip (30 and its hairline) starts under its 48.
        XCTAssertEqual(title.minY, 0, accuracy: 0.5)
        XCTAssertEqual(try frame("top", in: window).minY, 48, accuracy: 0.5)
        XCTAssertEqual(canvas.minY, 48 + 30 + SenkoBorder.regular, accuracy: 0.5)
        XCTAssertEqual(bar.map(\.minX), bar.map(\.minX).sorted(), "✕, title, Undo, Redo, Ask Senko")
        for frame in bar {
            XCTAssertGreaterThanOrEqual(frame.width, 44)
            XCTAssertGreaterThanOrEqual(frame.height, 44)
        }
        XCTAssertEqual(label("office.close", in: window), "Close")
        XCTAssertNotNil(hosting.element("office.dock.format", in: window))
        // The action is the dock's, not the bar's, and the ribbon slot isn't drawn.
        XCTAssertGreaterThan(try frame("office.action", in: window).minY, canvas.maxY)
        XCTAssertNil(hosting.element("ribbon", in: window))
        XCTAssertEqual(label("canvas", in: window), "phone 0")
    }

    func testAnEmptyStripHasNoHairline() throws {
        let log = Log()
        log.strips = false
        let window = phone(log)
        XCTAssertEqual(try frame("canvas", in: window).minY, 48, accuracy: 0.1)
        XCTAssertEqual(try frame("canvas", in: window).maxY, 844 - 52, accuracy: 0.1)
    }

    func testEditingTextHidesTheDockAndKeepsTheBar() throws {
        let window = phone(editing: true)
        XCTAssertNil(hosting.element("office.dock.format", in: window))
        XCTAssertNil(hosting.element("office.action", in: window))
        _ = try frames(Self.barItems, in: window)
    }

    func testTheLargestTextKeepsTheFiveItemsApart() throws {
        let window = phone(typeSize: .accessibility5)
        let bar = try frames(Self.barItems, in: window)
        for (index, frame) in bar.enumerated() {
            XCTAssertGreaterThanOrEqual(frame.minX, 0)
            XCTAssertLessThanOrEqual(frame.maxX, 390)
            for other in bar[(index + 1)...] {
                XCTAssertFalse(frame.insetBy(dx: 0.1, dy: 0.1).intersects(other), "\(frame) \(other)")
            }
        }
        // The title gives way: the buttons keep their size.
        XCTAssertEqual(bar.filter { $0.width >= 48 && $0.height >= 44 }.count, 5)
        XCTAssertEqual(try frame("top", in: window).minY, 48, accuracy: 0.5)
    }

    // MARK: Folded

    func testFoldedHasATitleLineAndTheRail() throws {
        let window = folded()
        XCTAssertNil(hosting.element("stack.item", in: window), "the shell hides the bar of the stack it is in")
        let title = try frame("office.title", in: window)
        XCTAssertEqual(title.minY, window.safeAreaInsets.top, accuracy: 1)
        XCTAssertEqual(title.height, 44, accuracy: 0.5)
        XCTAssertNotNil(hosting.element("office.dock.format", in: window))
        let rail = try frames(["office.close", "office.undo", "office.redo", "office.ask"], in: window)
        for (above, below) in zip(rail, rail.dropFirst()) {
            XCTAssertEqual(above.midX, below.midX, accuracy: 0.5)
            XCTAssertEqual(below.minY - above.maxY, ShellMetrics.railGap, accuracy: 0.5)
        }
        XCTAssertGreaterThan(try XCTUnwrap(rail.first).minY, title.maxY, "on the rail, not in the title line")
        XCTAssertEqual(label("canvas", in: window), "folded 0")
    }

    /// The title line starts where reading starts, the dock is mirrored and the rail stays on the physical right.
    func testFoldedRightToLeft() throws {
        let window = folded(direction: .rightToLeft)
        let canvas = try frame("canvas", in: window)
        XCTAssertEqual(try frame("office.title", in: window).maxX, canvas.maxX, accuracy: 20)
        XCTAssertGreaterThan(try frame("office.dock.format", in: window).minX, try frame("office.dock.insert", in: window).minX)
        XCTAssertGreaterThan(try frame("office.dock.insert", in: window).minX, try frame("office.action", in: window).minX)
        XCTAssertEqual(try frame("office.close", in: window).midX, WindowMetrics.sideRailSlot(window).midX, accuracy: 1)
    }

    /// A hairline between the content and the rail, from the top of the screen to its bottom edge, on the rail's side in
    /// right-to-left too and with the keyboard up; it takes no width. Phones and the wide layout have none.
    func testOnlyFoldedHasAHairlineAtTheRail() throws {
        for window in [folded(), folded(direction: .rightToLeft)] {
            let edge = window.bounds.width - window.safeAreaInsets.right
            XCTAssertEqual(try frame("canvas", in: window).maxX, edge, accuracy: 0.5)
            let dock = try frame("office.dock.format", in: window)
            let title = try frame("office.title", in: window)
            for y in [1, title.midY, try frame("canvas", in: window).midY, dock.midY, dock.maxY + 2, window.bounds.maxY - 1] {
                XCTAssertTrue(isLine(in: window, x: edge - SenkoBorder.regular / 2, y: y), "y \(y)")
                XCTAssertFalse(isLine(in: window, x: edge - 4, y: y), "only the hairline, y \(y)")
            }
        }
        let editing = folded(editing: true)
        let edge = editing.bounds.width - editing.safeAreaInsets.right
        XCTAssertTrue(isLine(in: editing, x: edge - SenkoBorder.regular / 2, y: try frame("canvas", in: editing).midY))
        // A real keyboard with an editor's bar on it (Docs' is an input accessory): the line runs on behind both.
        let log = Log()
        let typing = host(log, size: CGSize(width: 466, height: 678), sideRail: true, editing: true, safeArea: true)
        let canvasBottom = try frame("canvas", in: typing).maxY
        XCTAssertTrue(log.field.becomeFirstResponder())
        hosting.settle(typing, turns: 20)
        let bar = AccessoryField.barHeight
        XCTAssertLessThan(try frame("canvas", in: typing).maxY, canvasBottom - bar / 2, "the keyboard pushes the content up")
        XCTAssertTrue(isLine(in: typing, x: edge - SenkoBorder.regular / 2, y: try frame("canvas", in: typing).maxY - 10))
        for y in [try frame("bottom", in: typing).maxY + 2, try frame("bottom", in: typing).maxY + bar / 2, typing.bounds.maxY - 1] {
            XCTAssertTrue(isLine(in: typing, x: edge - SenkoBorder.regular / 2, y: y), "behind the keyboard bar, y \(y)")
        }
        log.field.resignFirstResponder()
        for window in [phone(), wide()] {
            let canvas = try frame("canvas", in: window)
            XCTAssertFalse(isLine(in: window, x: canvas.maxX - SenkoBorder.regular / 2, y: canvas.midY))
        }
    }

    /// Folded, whatever is last (the dock, or the bottom strip while it is hidden) sits just clear of the home
    /// indicator, not above the whole bottom safe area; on the keyboard while that is up. A phone keeps the safe area.
    func testFoldedSitsJustAboveTheHomeIndicator() throws {
        let window = folded()
        XCTAssertGreaterThan(window.safeAreaInsets.bottom, ShellMetrics.foldedBottom, "the screen has an inset")
        let bottom = window.bounds.maxY - ShellMetrics.foldedBottom
        let item = try frame("office.dock.format", in: window)
        XCTAssertGreaterThanOrEqual(item.height, 44)
        XCTAssertGreaterThanOrEqual(item.width, 44)
        XCTAssertEqual(item.maxY, bottom - (OfficeShellMetrics.dock - item.height) / 2, accuracy: 0.5)
        XCTAssertEqual(item.minY - (try frame("bottom", in: window)).maxY, (OfficeShellMetrics.dock - item.height) / 2, accuracy: 0.5)

        let editing = folded(editing: true)
        XCTAssertEqual(try frame("bottom", in: editing).maxY, bottom, accuracy: 0.5)
        postKeyboard(CGRect(x: 0, y: 400, width: editing.bounds.width, height: editing.bounds.height - 400))
        hosting.settle(editing)
        XCTAssertEqual(try frame("bottom", in: editing).maxY, editing.bounds.maxY, accuracy: 0.5, "no gap over a keyboard")
        NotificationCenter.default.post(name: UIResponder.keyboardWillHideNotification, object: nil)
        hosting.settle(editing)
        XCTAssertEqual(try frame("bottom", in: editing).maxY, bottom, accuracy: 0.5)

        let phone = host(Log(), size: CGSize(width: 390, height: 844), sideRail: false, safeArea: true)
        let phoneItem = try frame("office.dock.format", in: phone)
        XCTAssertEqual(phoneItem.maxY, phone.bounds.maxY - phone.safeAreaInsets.bottom - (OfficeShellMetrics.dock - phoneItem.height) / 2,
                       accuracy: 0.5)
    }

    /// What the keyboard covers leaves the rail and reaches the slots, Ask Senko and then Redo first.
    func testTheKeyboardDropsRailToolsIntoTheSlots() throws {
        let window = folded(editing: true)
        let toolsTop = WindowMetrics.sideRailSlot(window).minY + ShellRail.step
        let top = toolsTop + ShellRail.step
        postKeyboard(CGRect(x: 0, y: top, width: window.bounds.width, height: window.bounds.height - top))
        hosting.settle(window)
        XCTAssertNotNil(hosting.element("office.close", in: window))
        XCTAssertNotNil(hosting.element("office.undo", in: window))
        XCTAssertNil(hosting.element("office.redo", in: window))
        XCTAssertNil(hosting.element("office.ask", in: window))
        XCTAssertEqual(label("canvas", in: window), "folded 2")
        NotificationCenter.default.post(name: UIResponder.keyboardWillHideNotification, object: nil)
        hosting.settle(window)
        XCTAssertNotNil(hosting.element("office.ask", in: window))
    }

    /// Ask Senko open: ✕, two free places for the panel's Model and Minimize, then Undo; no dock.
    func testAskOpenLeavesRoomForThePanelOnTheRail() throws {
        let window = folded(askOpen: true)
        let rail = try frames(["office.close", "office.undo"], in: window)
        XCTAssertEqual(rail[1].minY - rail[0].minY, ShellRail.step * 3, accuracy: 0.5)
        XCTAssertNil(hosting.element("office.redo", in: window))
        XCTAssertNil(hosting.element("office.ask", in: window))
        XCTAssertNil(hosting.element("office.dock.format", in: window))
        XCTAssertEqual(ShellRail.askPanelTopInset(layout: .folded), ShellRail.step)
        XCTAssertEqual(ShellRail.askPanelTopInset(layout: .wide), 0)
    }

    /// Ask Senko's keyboard: under a sheet the shell doesn't make room for it; under a panel that covers the stage in the
    /// shell's own window it ends where it does for the editor's own keyboard.
    func testOnlyAPanelInTheShellMovesItAboveTheKeyboard() throws {
        func bottom(askOpen: Bool, askCovers: Bool = false) throws -> CGFloat {
            let log = Log()
            let window = host(log, size: CGSize(width: 466, height: 678), sideRail: true, editing: true, askOpen: askOpen,
                              askCovers: askCovers, safeArea: true)
            XCTAssertTrue(log.field.becomeFirstResponder())
            hosting.settle(window, turns: 20)
            defer { log.field.resignFirstResponder() }
            return try frame("bottom", in: window).maxY
        }
        // The test process's first keyboard comes up at another height than the ones after it.
        _ = try bottom(askOpen: false)
        let typing = try bottom(askOpen: false)
        XCTAssertGreaterThan(try bottom(askOpen: true), typing + AccessoryField.barHeight, "on under the keyboard")
        XCTAssertEqual(try bottom(askOpen: true, askCovers: true), typing, accuracy: 0.5, "on the keyboard, with no gap")
    }

    // MARK: Wide

    func testWideHasTheRibbonAndTheActionInTheBar() throws {
        let window = wide()
        XCTAssertNil(hosting.element("office.dock.format", in: window))
        let bar = try frames(["office.close", "office.title", "office.undo", "office.redo", "office.action"], in: window)
        XCTAssertEqual(bar.map(\.minX), bar.map(\.minX).sorted())
        XCTAssertNil(hosting.element("office.ask", in: window), "Ask Senko is the ribbon's pill")
        let ribbon = try frame("ribbon", in: window)
        XCTAssertGreaterThanOrEqual(ribbon.minY, 48 - 0.5)
        XCTAssertLessThan(ribbon.minY, try frame("top", in: window).minY)
        XCTAssertEqual(label("canvas", in: window), "wide 0")
    }

    /// Wide with the side rail (Duo unfolded): the bar, and nothing on the rail.
    func testWideKeepsItsBarBesideTheRail() throws {
        let window = wide(sideRail: true)
        XCTAssertEqual(try frame("office.close", in: window).midY, try frame("office.title", in: window).midY, accuracy: 0.5)
        XCTAssertEqual(label("canvas", in: window), "wide 0")
    }

    // MARK: Presentations

    /// The dock opens the panel on its group; a bar command that presents waits until the panel has gone.
    func testTheDockOpensThePanelAndTheTitleReplacesIt() async throws {
        let log = Log()
        let window = phone(log)
        try activate("office.dock.insert", in: window)
        XCTAssertEqual(log.selection, "insert")
        try await wait(window) { self.presented("office.panel.close") != nil }
        try activate("office.title", in: window)
        XCTAssertNil(log.selection)
        try await wait(window) { self.presented("office.menu.preferences") != nil }
        XCTAssertNil(presented("office.panel.close"))
    }

    /// Taps on the title while a sheet of the editor's own leaves open the menu once: closed, it stays closed.
    func testTapsWhileTheMenuWaitsOpenItOnce() async throws {
        let log = Log()
        let window = phone(log)
        log.sheet = true
        try await wait(window) { self.presenter(in: window)?.presentedViewController?.isBeingPresented == false }
        let title = try XCTUnwrap(hosting.element("office.title", in: window))
        // Until the menu is up and once more: the menu isn't taken for the sheet in the way.
        var menu: UIViewController?
        for _ in 0..<300 where menu == nil {
            XCTAssertTrue(title.accessibilityActivate())
            try await Task.sleep(for: .milliseconds(7))
            if presented("office.menu.close") != nil { menu = presenter(in: window)?.presentedViewController }
        }
        XCTAssertTrue(title.accessibilityActivate())
        try await Task.sleep(for: .seconds(1))
        XCTAssertNotNil(menu)
        XCTAssertTrue(presenter(in: window)?.presentedViewController === menu, "the same menu stays up")
        XCTAssertEqual(menu?.isBeingDismissed, false)
        XCTAssertFalse(log.sheet)
        XCTAssertTrue(try XCTUnwrap(presented("office.menu.close")).accessibilityActivate())
        try await wait(window) { self.presenter(in: window)?.presentedViewController == nil }
        // Longer than the shell waits.
        let end = Date().addingTimeInterval(3.5)
        while Date() < end {
            hosting.settle(window, turns: 1)
            XCTAssertNil(presenter(in: window)?.presentedViewController, "the menu doesn't come back")
            if presenter(in: window)?.presentedViewController != nil { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        // A later tap opens it again.
        try activate("office.title", in: window)
        try await wait(window) { self.presented("office.menu.close") != nil }
    }

    /// An alert raised while the menu still waits for the editor's own sheet to leave comes once that has gone, and stays;
    /// the menu doesn't open under it or over it.
    func testAnAlertRaisedWhileTheMenuWaitsIsNotLost() async throws {
        let log = Log()
        let window = phone(log)
        log.form = true
        try await wait(window) { self.presenter(in: window)?.presentedViewController?.isBeingPresented == false }
        try activate("office.title", in: window)
        log.alert = true
        try await wait(window) { self.presenter(in: window)?.presentedViewController is UIAlertController }
        // Longer than the shell waits.
        let end = Date().addingTimeInterval(3.5)
        while Date() < end {
            hosting.settle(window, turns: 1)
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertTrue(presenter(in: window)?.presentedViewController is UIAlertController)
        XCTAssertTrue(log.alert, "still wanted")
        XCTAssertFalse(log.form)
        XCTAssertNil(presented("office.menu.close"))
        log.alert = false
        try await wait(window) { self.presenter(in: window)?.presentedViewController == nil }
        try activate("office.title", in: window)
        try await wait(window) { self.presented("office.menu.close") != nil }
    }

    /// The same with the tool panel's sheet in the way.
    func testAnAlertRaisedWhileThePanelLeavesForTheMenuIsNotLost() async throws {
        let log = Log()
        let window = phone(log)
        try activate("office.dock.insert", in: window)
        try await wait(window) { self.presented("office.panel.close") != nil }
        try activate("office.title", in: window)
        log.alert = true
        try await wait(window) { self.presenter(in: window)?.presentedViewController is UIAlertController }
        hosting.settle(window, turns: 20)
        XCTAssertTrue(presenter(in: window)?.presentedViewController is UIAlertController)
        XCTAssertTrue(log.alert)
        XCTAssertNil(presented("office.menu.close"))
        log.alert = false
        try await wait(window) { self.presenter(in: window)?.presentedViewController == nil }
    }

    /// With a gated sheet and nothing else wanted, the title takes the sheet away and opens the menu.
    func testTheTitleTakesAGatedSheetAway() async throws {
        let log = Log()
        let window = phone(log)
        log.form = true
        try await wait(window) { self.presenter(in: window)?.presentedViewController?.isBeingPresented == false }
        try activate("office.title", in: window)
        try await wait(window) { self.presented("office.menu.close") != nil }
        XCTAssertFalse(log.form)
        XCTAssertTrue(try XCTUnwrap(presented("office.menu.close")).accessibilityActivate())
        try await wait(window) { self.presenter(in: window)?.presentedViewController == nil }
        hosting.settle(window, turns: 10)
        XCTAssertNil(presenter(in: window)?.presentedViewController, "the sheet doesn't come back")
    }

    func testAMenuRowRunsAfterTheMenuHasGone() async throws {
        let log = Log()
        let window = phone(log)
        try activate("office.title", in: window)
        try await wait(window) { self.presented("office.menu.preferences") != nil }
        XCTAssertTrue(try XCTUnwrap(presented("office.menu.preferences")).accessibilityActivate())
        try await wait(window) { log.events == ["preferences"] }
        XCTAssertNil(presented("office.menu.preferences"))
    }

    /// A panel body opens the editor's own sheet through `shellAfterPanel`: the panel leaves, then the sheet comes.
    func testAnEditorSheetFromAPanelBodyComesAfterThePanelHasGone() async throws {
        let log = Log()
        let window = phone(log)
        try activate("office.dock.format", in: window)
        try await wait(window) { self.presented("panel.present") != nil }
        log.whenRun = { log.runs.append(self.presenter(in: window)?.presentedViewController == nil) }
        XCTAssertTrue(try XCTUnwrap(presented("panel.present")).accessibilityActivate())
        XCTAssertEqual(log.runs, [], "it waits while the panel leaves")
        try await wait(window) { self.presented("editor.sheet") != nil }
        XCTAssertEqual(log.runs, [true], "once, with nothing presented any more")
        XCTAssertNil(log.selection)
        XCTAssertNil(presented("office.panel.close"))
    }

    /// With no panel sheet up (none open, or the side panel) it runs at once, and the side panel stays.
    func testAfterPanelRunsAtOnceWithoutASheet() throws {
        let closed = Log()
        _ = phone(closed)
        let closedAction = try XCTUnwrap(closed.afterPanel)
        closedAction { closed.runs.append(true) }
        XCTAssertEqual(closed.runs, [true])

        let beside = Log()
        beside.selection = "format"
        _ = host(beside, size: CGSize(width: 820, height: 700), sizeClass: .regular, sideRail: false, supportsWide: false)
        let besideAction = try XCTUnwrap(beside.afterPanel)
        besideAction { beside.runs.append(true) }
        XCTAssertEqual(beside.runs, [true])
        XCTAssertEqual(beside.selection, "format")
    }

    /// "Open in new window" saves and closes the editor (`leave`) only once the panel's sheet has gone, so an alert about a
    /// failed save can show. iPhone draws no such button: this is the step the shell puts around the editor's `leave`.
    func testOpenInNewWindowLeavesAfterThePanelHasGone() async throws {
        let log = Log()
        let window = phone(log)
        try activate("office.dock.format", in: window)
        try await wait(window) { self.presented("panel.present") != nil }
        let opens = ShellWindow(route: { nil }, leave: {
            log.runs.append(self.presenter(in: window)?.presentedViewController == nil)
            return false
        }).leaving(after: try XCTUnwrap(log.afterPanel))
        let left = await opens.leave()
        XCTAssertFalse(left, "the editor's answer")
        XCTAssertEqual(log.runs, [true])
        XCTAssertNil(log.selection)
    }

    /// A window at least 700 wide without the ribbon: the panel is a 320 column beside the content.
    func testAWideWindowWithoutTheRibbonPutsThePanelBeside() throws {
        let log = Log()
        log.selection = "format"
        let window = host(log, size: CGSize(width: 820, height: 700), sizeClass: .regular, sideRail: false, supportsWide: false)
        let canvas = try frame("canvas", in: window)
        let panel = try frame("panel", in: window)
        XCTAssertEqual(panel.width, 320, accuracy: 0.5)
        XCTAssertGreaterThanOrEqual(panel.minX, canvas.maxX)
        XCTAssertEqual(canvas.width, 820 - 320 - SenkoBorder.regular, accuracy: 0.5)
        try activate("office.panel.close", in: window)
        hosting.settle(window)
        XCTAssertNil(log.selection)
        XCTAssertNil(hosting.element("panel", in: window))
    }

    /// Folding with the menu open closes it (its presentation never swaps under it), and the canvas is the same view.
    func testFoldingClosesTheMenuAndKeepsTheCanvas() async throws {
        let log = Log()
        let window = hosting.host(Folding(log: log), width: 669, height: 951, safeArea: false)
        XCTAssertEqual(label("canvas", in: window), "wide 0")
        try activate("office.title", in: window)
        try await wait(window) { self.presented("office.menu.preferences") != nil }
        log.folded = true
        try await wait(window) { self.presented("office.menu.preferences") == nil }
        XCTAssertEqual(label("canvas", in: window), "folded 0")
        XCTAssertEqual(log.canvases, 1)
        try activate("office.dock.format", in: window)
        try await wait(window) { self.presented("office.panel.close") != nil }
        // Unfolding: the ribbon takes over from the panel.
        log.folded = false
        try await wait(window) { log.selection == nil && self.presented("office.panel.close") == nil }
        XCTAssertEqual(log.canvases, 1)
    }

    /// Editing would put the keyboard over the tool panel's sheet: the shell closes it, unless the editor keeps it open.
    func testEditingClosesThePanelSheet() async throws {
        for closes in [true, false] {
            let log = Log()
            log.closesPanelOnEdit = closes
            let window = host(log, size: CGSize(width: 390, height: 844), sideRail: false)
            log.selection = "format"
            try await wait(window) { self.presented("panel") != nil }
            log.editing = true
            if closes {
                try await wait(window) { log.selection == nil && self.presented("panel") == nil }
            } else {
                hosting.settle(window, turns: 20)
                XCTAssertEqual(log.selection, "format")
                XCTAssertNotNil(presented("panel"))
                log.selection = nil
                try await wait(window) { self.presenter(in: window)?.presentedViewController == nil }
            }
        }
    }

    /// Beside the content the panel covers nothing: it stays while text is edited.
    func testEditingKeepsTheSidePanel() throws {
        let log = Log()
        log.selection = "format"
        let window = host(log, size: CGSize(width: 820, height: 700), sideRail: false)
        XCTAssertNotNil(hosting.element("panel", in: window))
        log.editing = true
        hosting.settle(window, turns: 10)
        XCTAssertEqual(log.selection, "format")
        XCTAssertNotNil(hosting.element("panel", in: window))
    }

    /// Docs' real bar clear of Duo's rail: 466 is the folded screen's width and 86 the side rail's. The row and the cluster
    /// don't both fit once two tools are dropped, so the cluster stays whole and the row scrolls beside it.
    func testTheRowScrollsBesideAWholeClusterAtTheFoldedWidth() throws {
        for dropped in [[], [.redo, .ask], [.undo, .redo, .ask]] as [[ShellRail.Tool]] {
            let (bar, scroller) = try foldedBar(dropped)
            let label = "\(dropped)"
            let shown = scroller.convert(scroller.bounds, to: bar)
            let cluster = bar.clusterButtons.map { $0.convert($0.bounds, to: bar) }
            XCTAssertEqual(cluster.count, dropped.count + 1, label)
            for frame in cluster {
                XCTAssertEqual(frame.width, ShellMetrics.keyboardTool, accuracy: 0.5, label)
                XCTAssertTrue(bar.bounds.contains(frame), "\(label): \(frame)")
                XCTAssertGreaterThanOrEqual(frame.minX, shown.maxX, "\(label): the row ends before the cluster")
            }
            let buttons = bar.formattingRow.arrangedSubviews.map { $0.convert($0.bounds, to: bar) }
            for frame in buttons { XCTAssertGreaterThan(frame.width, 30, "\(label): not squeezed") }
            XCTAssertTrue(shown.insetBy(dx: -0.5, dy: -0.5).contains(try XCTUnwrap(buttons.first)), "\(label): Bold is whole")
            let length = bar.formattingRow.bounds.width
            XCTAssertEqual(scroller.contentSize.width, length, accuracy: 0.5, label)
            if dropped.isEmpty {
                XCTAssertEqual(shown.width, length, accuracy: 0.5, "nothing dropped: the whole row")
            } else {
                XCTAssertLessThan(shown.width, length - 1, "\(label): the row scrolls")
                // Scrolled to its end, the last button is whole.
                scroller.contentOffset.x = length - shown.width
                let last = try XCTUnwrap(bar.formattingRow.arrangedSubviews.last)
                XCTAssertTrue(shown.insetBy(dx: -0.5, dy: -0.5).contains(last.convert(last.bounds, to: bar)), "\(label): Bullets")
            }
        }
    }

    /// Docs' bar is Slides': its one item without the glass capsule, and the same appearance.
    func testTheTextBarsArePlain() throws {
        let editor = OfficeEditorModel(url: FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).docx"))
        for bar in [DocsKeyboardBar(editor: editor), SlidesKeyboardBar()] as [UIToolbar] {
            let label = "\(type(of: bar))"
            XCTAssertEqual(bar.items?.count, 1, label)
            XCTAssertTrue(try XCTUnwrap(bar.items?.first).hidesSharedBackground, label)
            let traits = bar.traitCollection
            for appearance in [bar.standardAppearance, bar.compactAppearance, bar.scrollEdgeAppearance, bar.compactScrollEdgeAppearance] {
                XCTAssertEqual(appearance?.backgroundColor?.resolvedColor(with: traits), UIColor(SenkoColor.surface).resolvedColor(with: traits), label)
                XCTAssertEqual(appearance?.shadowColor?.resolvedColor(with: traits), UIColor(SenkoColor.line).resolvedColor(with: traits), label)
            }
        }
    }

    /// Right to left the cut row shows its first button, Bold, at the right, and the cluster is at the left.
    func testTheCutRowStartsAtTheReadingStartRightToLeft() throws {
        let (bar, scroller) = try foldedBar([.undo, .redo, .ask], direction: .rightToLeft)
        let shown = scroller.convert(scroller.bounds, to: bar)
        XCTAssertLessThan(shown.width, bar.formattingRow.bounds.width - 1, "the row is cut")
        let buttons = bar.formattingRow.arrangedSubviews.map { $0.convert($0.bounds, to: bar) }
        let bold = try XCTUnwrap(buttons.first)
        XCTAssertEqual(bold.maxX, shown.maxX, accuracy: 0.5, "Bold at the reading start")
        XCTAssertTrue(shown.insetBy(dx: -0.5, dy: -0.5).contains(bold))
        XCTAssertLessThan(try XCTUnwrap(buttons.last).minX, shown.minX, "Bullets is past the cut")
        for button in bar.clusterButtons { XCTAssertLessThanOrEqual(button.convert(button.bounds, to: bar).maxX, shown.minX) }
    }

    /// The cluster is as wide as it says, whatever is dropped.
    func testTheClustersWidth() {
        let commands = ShellCommands(close: {}, undo: {}, redo: {}, canUndo: true, canRedo: true, ask: {})
        for dropped in [[], [.ask], [.redo, .ask], [.undo, .redo, .ask]] as [[ShellRail.Tool]] {
            let view = ShellKeyboardClusterView(dropped: dropped, commands: commands, ids: .office, hide: {})
            XCTAssertEqual(view.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize).width,
                           ShellKeyboardClusterView.width(dropped: dropped.count), accuracy: 0.5, "\(dropped)")
        }
    }

    /// Docs' bar at the folded width clear of the side rail, and the row's scroll view.
    private func foldedBar(_ dropped: [ShellRail.Tool], direction: UITraitEnvironmentLayoutDirection = .leftToRight)
        throws -> (DocsKeyboardBar, UIScrollView) {
        let editor = OfficeEditorModel(url: FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).docx"))
        let bar = DocsKeyboardBar(editor: editor)
        let window = hosting.host(Color.clear, width: 466, height: 678, safeArea: true)
        window.traitOverrides.layoutDirection = direction
        bar.dropped = dropped
        bar.frame = CGRect(x: 0, y: 0, width: 466 - 86, height: ShellMetrics.keyboardBar)
        window.addSubview(bar)
        hosting.settle(window, turns: 4)
        XCTAssertEqual(bar.safeAreaInsets.left + bar.safeAreaInsets.right, 0, "clear of the rail")
        return (bar, try XCTUnwrap(bar.formattingRow.superview as? UIScrollView))
    }

    func testTheCommandsRun() throws {
        let log = Log()
        let window = phone(log)
        for id in ["office.undo", "office.ask", "office.action", "office.close"] { try activate(id, in: window) }
        XCTAssertEqual(log.events, ["undo", "ask", "action", "close"])
        XCTAssertTrue(try XCTUnwrap(hosting.element("office.redo", in: window)).accessibilityTraits.contains(.notEnabled))
        // Holding the action opens its menu, which VoiceOver has as custom actions.
        let held = try XCTUnwrap(hosting.element("office.action", in: window)).accessibilityCustomActions ?? []
        XCTAssertTrue(held.map(\.name).contains(AppLocalized("Rename")), "\(held.map(\.name))")
    }

    #if DEBUG
    /// The gallery's shell states draw (and are saved with SENKO_SHOT_DIR).
    func testTheGalleryShellStates() throws {
        for state in [StyleGalleryView.ShellState.shellPhone, .shellFolded, .shellWide] {
            let size = state == .shellWide ? CGSize(width: 669, height: 951)
                : state == .shellFolded ? CGSize(width: 466, height: 678) : CGSize(width: 390, height: 844)
            let window = hosting.host(StyleGalleryShell(state: state, close: {}), width: size.width, height: size.height,
                                      safeArea: state == .shellFolded)
            XCTAssertNotNil(hosting.element("office.title", in: window), state.rawValue)
            hosting.shot(window, state.rawValue)
        }
    }
    #endif

    // MARK: Helpers

    /// Whether the pixel at the point has the hairlines' colour.
    private func isLine(in window: UIWindow, x: CGFloat, y: CGFloat) -> Bool {
        var pixel = [UInt8](repeating: 0, count: 4)
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        let scale = image.scale
        guard let cropped = image.cgImage?.cropping(to: CGRect(x: floor(x * scale), y: floor(y * scale), width: 1, height: 1)),
              let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        context.draw(cropped, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        var (red, green, blue): (CGFloat, CGFloat, CGFloat) = (0, 0, 0)
        UIColor(SenkoColor.line).resolvedColor(with: window.traitCollection).getRed(&red, green: &green, blue: &blue, alpha: nil)
        return zip(pixel, [red, green, blue]).allSatisfy { abs(CGFloat($0) - $1 * 255) <= 4 }
    }

    private static let barItems = ["office.close", "office.title", "office.undo", "office.redo", "office.ask"]

    @MainActor @Observable final class Log {
        var selection: String?
        var strips = true
        var folded = false
        /// Text editing begun after the shell shows, and whether it closes the panel's sheet.
        var editing = false
        var closesPanelOnEdit = true
        /// How many times a canvas was made.
        @ObservationIgnored var canvases = 0
        @ObservationIgnored var events: [String] = []
        /// The editor's own sheet is up.
        var sheet = false
        /// A sheet and an alert of the editor's own, presented through the shell's gate.
        var form = false
        var alert = false
        var gate = false
        /// The shell's action, as the canvas slot has it.
        @ObservationIgnored var afterPanel: ShellAfterPanel?
        /// One entry per run of an action that waited: whether nothing was presented then.
        @ObservationIgnored var runs: [Bool] = []
        @ObservationIgnored var whenRun: () -> Void = {}
        @ObservationIgnored let field = AccessoryField()
    }

    /// A text field with a clear bar on its keyboard.
    final class AccessoryField: UITextField {
        static let barHeight: CGFloat = 60
        private let bar = UIView(frame: CGRect(x: 0, y: 0, width: 100, height: barHeight))
        override var inputAccessoryView: UIView? { get { bar } set {} }
    }

    private struct FieldView: UIViewRepresentable {
        let field: AccessoryField
        func makeUIView(context: Context) -> AccessoryField { field }
        func updateUIView(_ view: AccessoryField, context: Context) {}
    }

    /// The canvas: speaks the layout and how many rail tools the shell dropped.
    private struct Canvas: View {
        @Bindable var log: Log
        @Environment(\.officeShellLayout) private var layout
        @Environment(\.shellDroppedRailTools) private var dropped
        @Environment(\.shellAfterPanel) private var afterPanel

        var body: some View {
            Color.clear
                .background { FieldView(field: log.field).frame(width: 10, height: 10) }
                .onAppear { log.canvases += 1; log.afterPanel = afterPanel }
                .accessibilityElement()
                .accessibilityLabel(Text(verbatim: "\(layout) \(dropped.count)"))
                .accessibilityIdentifier("canvas")
                .modifier(ShellPanelGate(wanted: log.form || log.alert, open: $log.gate))
        }
    }

    private struct Editor: View {
        @Bindable var log: Log
        var editing: Bool
        var askOpen: Bool
        var askCovers = false
        var supportsWide: Bool
        var sideRail: Bool

        var body: some View {
            OfficeShell(document: ShellDocument(app: .sheets, name: "A trip budget with a very long name", state: "Saved"),
                        commands: commands, menu: menu,
                        groups: [OfficeToolGroup(id: "format", title: "Format", symbol: "textformat"),
                                 OfficeToolGroup(id: "insert", title: "Insert", symbol: "plus")],
                        action: ShellAction(id: "play", title: "Play", symbol: "play", action: { log.events.append("action") },
                                            menu: [ShellMenuRow(id: "row", title: "Rename", symbol: "pencil") {}]),
                        selectedGroup: $log.selection, isEditingText: editing || log.editing,
                        closesPanelOnEdit: log.closesPanelOnEdit, supportsWide: supportsWide,
                        sideRailOverride: sideRail) {
                if log.strips { slot("top") }
            } canvas: {
                Canvas(log: log)
            } bottomStrip: {
                if log.strips { slot("bottom") }
            } ribbon: {
                slot("ribbon")
            } panel: { _ in
                PanelBody(log: log)
            }
            .sheet(isPresented: $log.sheet) {
                Color.clear.accessibilityElement().accessibilityIdentifier("editor.sheet")
            }
            .sheet(isPresented: Binding(get: { log.gate && log.form }, set: { if !$0 { log.form = false } })) {
                Color.clear.accessibilityElement().accessibilityIdentifier("editor.form")
            }
            .alert(Text(verbatim: "Alert"), isPresented: Binding(get: { log.gate && log.alert }, set: { if !$0 { log.alert = false } })) {
                Button(role: .cancel) {} label: { Text(verbatim: "OK") }
            }
        }

        private func slot(_ id: String) -> some View {
            Color.clear.frame(height: 30).accessibilityElement().accessibilityIdentifier(id)
        }

        private var commands: ShellCommands {
            ShellCommands(close: { log.events.append("close") }, undo: { log.events.append("undo") }, redo: {},
                          canUndo: true, canRedo: false, ask: { log.events.append("ask") }, askOpen: askOpen,
                          askCovers: askCovers)
        }

        private var menu: ShellMenu {
            var menu = ShellMenu(rename: { _ in }, delete: {})
            menu.preferences = { log.events.append("preferences") }
            return menu
        }
    }

    /// A group's tools: one of them opens the editor's own sheet.
    private struct PanelBody: View {
        let log: Log
        @Environment(\.shellAfterPanel) private var afterPanel

        var body: some View {
            VStack {
                Color.clear.accessibilityElement().accessibilityIdentifier("panel")
                Button { afterPanel { log.whenRun(); log.sheet = true } } label: { Text(verbatim: "Present") }
                    .accessibilityIdentifier("panel.present")
            }
        }
    }

    /// An editor whose window folds while it is open.
    private struct Folding: View {
        let log: Log

        var body: some View {
            Editor(log: log, editing: false, askOpen: false, supportsWide: true, sideRail: log.folded)
                .environment(\.windowSize, log.folded ? CGSize(width: 466, height: 678) : CGSize(width: 669, height: 951))
                .environment(\.horizontalSizeClass, log.folded ? .compact : .regular)
        }
    }

    private func phone(_ log: Log = Log(), editing: Bool = false, typeSize: DynamicTypeSize = .large) -> UIWindow {
        host(log, size: CGSize(width: 390, height: 844), sideRail: false, editing: editing, typeSize: typeSize)
    }

    private func folded(editing: Bool = false, askOpen: Bool = false, direction: LayoutDirection = .leftToRight) -> UIWindow {
        host(Log(), size: CGSize(width: 466, height: 678), sideRail: true, editing: editing, askOpen: askOpen,
             direction: direction, safeArea: true)
    }

    private func wide(sideRail: Bool = false) -> UIWindow {
        host(Log(), size: CGSize(width: 669, height: 951), sizeClass: .regular, sideRail: sideRail)
    }

    private func host(_ log: Log, size: CGSize, sizeClass: UserInterfaceSizeClass = .compact, sideRail: Bool,
                      supportsWide: Bool = true, editing: Bool = false, askOpen: Bool = false, askCovers: Bool = false,
                      typeSize: DynamicTypeSize = .large, direction: LayoutDirection = .leftToRight,
                      safeArea: Bool = false) -> UIWindow {
        let shell = Editor(log: log, editing: editing, askOpen: askOpen, askCovers: askCovers, supportsWide: supportsWide, sideRail: sideRail)
        // With the window's insets, in a navigation stack (as an editor may be): the shell hides that stack's bar. The
        // stack brings the insets back, so the exact widths and heights are measured without it.
        let editor = (safeArea ? AnyView(NavigationStack { shell.navigationTitle(Text(verbatim: "Stack")).toolbar { stackItem } }) : AnyView(shell))
            .environment(\.windowSize, size)
            .environment(\.horizontalSizeClass, sizeClass)
            .environment(\.layoutDirection, direction)
        return hosting.host(editor, width: size.width, height: size.height, typeSize: typeSize, safeArea: safeArea)
    }

    private func frame(_ id: String, in window: UIWindow, line: UInt = #line) throws -> CGRect {
        try XCTUnwrap(hosting.element(id, in: window), id, line: line).accessibilityFrame
    }

    private func frames(_ ids: [String], in window: UIWindow, line: UInt = #line) throws -> [CGRect] {
        try ids.map { try frame($0, in: window, line: line) }
    }

    private func label(_ id: String, in window: UIWindow) -> String? { hosting.element(id, in: window)?.accessibilityLabel }

    private func activate(_ id: String, in window: UIWindow) throws {
        XCTAssertTrue(try XCTUnwrap(hosting.element(id, in: window), id).accessibilityActivate(), id)
        hosting.settle(window, turns: 2)
    }

    /// The element in what the shell presents, over every window of the scene.
    private func presented(_ id: String) -> NSObject? {
        let windows = hosting.windows.last?.windowScene?.windows ?? []
        return windows.lazy.compactMap { self.hosting.element(id, in: $0) }.first
    }

    /// The controller the shell is in.
    private func presenter(in window: UIWindow) -> UIViewController? { window.rootViewController }

    private func wait(_ window: UIWindow, _ done: () -> Bool, line: UInt = #line) async throws {
        for _ in 0..<60 where !done() {
            hosting.settle(window, turns: 1)
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertTrue(done(), line: line)
    }

    /// A bar item of the stack the shell is in.
    private var stackItem: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button {} label: { Text(verbatim: "Item") }.accessibilityIdentifier("stack.item")
        }
    }

    private func postKeyboard(_ frame: CGRect) {
        NotificationCenter.default.post(name: UIResponder.keyboardWillChangeFrameNotification, object: nil,
                                        userInfo: [UIResponder.keyboardFrameEndUserInfoKey: NSValue(cgRect: frame)])
    }
}
