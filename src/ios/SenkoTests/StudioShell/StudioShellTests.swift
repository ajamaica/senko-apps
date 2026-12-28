import SwiftUI
import UIKit
import XCTest
@testable import Senko

/// The Studio app shell's container (docs/design/senko-style.md, "Studio app shell"): where each form puts the zones, the
/// tool panel's room, the keyboard, and the slots that keep their state when the form changes.
@MainActor
final class StudioShellTests: XCTestCase {
    private var hosting: SlidesHosting!

    override func setUp() async throws {
        hosting = SlidesHosting()
        try await hosting.waitForScene()
    }

    override func tearDown() async throws { await hosting.tearDown() }

    // MARK: Compact

    func testCompactOrder() throws {
        let window = host(Setup())
        let title = try frame("t.title", in: window)
        XCTAssertEqual(title.minY, 0, accuracy: 0.5)
        XCTAssertEqual(title.height, 48, accuracy: 0.5)
        try assertCompactOrder(in: window, width: 390, height: 844)
        XCTAssertNil(hosting.element("t.inspector", in: window))
        XCTAssertNil(hosting.element("t.leading", in: window))
        XCTAssertNil(hosting.element("t.foot", in: window))

        let setup = Setup()
        setup.stageBarEdge = .top
        let above = host(setup)
        let bar = try frame("t.stagebar", in: above), stage = try frame("t.stage", in: above)
        XCTAssertEqual(bar.minY, 48, accuracy: 0.5)
        XCTAssertEqual(stage.minY, bar.maxY, accuracy: 0.5)
        XCTAssertEqual(try frame("t.workspace", in: above).minY, stage.maxY, accuracy: 0.5)
    }

    /// Slots with nothing in them take no room: the stage runs from the bar to the strip.
    func testEmptySlotsTakeNoRoom() throws {
        let setup = Setup()
        setup.stageBar = false
        setup.workspace = false
        setup.context = false
        let window = host(setup)
        let stage = try frame("t.stage", in: window)
        XCTAssertEqual(stage.minY, 48, accuracy: 0.5)
        XCTAssertEqual(stage.maxY, 844 - 64, accuracy: 0.5)
    }

    func testCompactOnAWideWindow() throws {
        let window = host(Setup(), size: CGSize(width: 1024, height: 768))
        try assertCompactOrder(in: window, width: 1024, height: 768)
        _ = try frames(Self.barItems, in: window)
    }

    func testLargeTextKeepsTheBar() throws {
        let window = host(Setup(), typeSize: .accessibility3)
        let bar = try frames(Self.barItems, in: window)
        XCTAssertEqual(bar.map(\.minX), bar.map(\.minX).sorted(), "✕, title, Undo, Redo, Ask Senko")
        for (left, right) in zip(bar, bar.dropFirst()) { XCTAssertLessThanOrEqual(left.maxX, right.minX + 0.5) }
        for frame in bar {
            XCTAssertGreaterThanOrEqual(frame.width, 44)
            XCTAssertGreaterThanOrEqual(frame.height, 44)
            XCTAssertGreaterThanOrEqual(frame.minX, 0)
            XCTAssertLessThanOrEqual(frame.maxX, 390)
        }
        XCTAssertGreaterThanOrEqual(try frame("t.stage", in: window).minY, 48 - 0.5)
    }

    /// Bars that grow with the text are measured, not taken for 48.
    func testTallerBarsAreMeasured() throws {
        let setup = Setup()
        setup.barHeight = 90
        setup.panel = .fromStage(limit: 280)
        let window = host(setup)
        let stage = try frame("t.stage", in: window), bar = try frame("t.stagebar", in: window)
        let context = try frame("t.context", in: window)
        XCTAssertEqual(bar.minY, stage.maxY, accuracy: 0.5)
        XCTAssertEqual(bar.height, 90, accuracy: 0.5)
        XCTAssertEqual(context.height, 90, accuracy: 0.5)
        XCTAssertEqual(context.maxY, 844 - 64 - 280, accuracy: 0.5)
    }

    // MARK: Folded

    func testFoldedPutsTheButtonsOnTheRail() throws {
        let window = folded(Setup())
        let edge = window.bounds.width - window.safeAreaInsets.right
        XCTAssertGreaterThan(window.safeAreaInsets.right, 0, "the screen has a rail")
        let title = try frame("t.title", in: window)
        XCTAssertEqual(title.height, 44, accuracy: 0.5)
        let rail = try frames(["t.close", "t.undo", "t.redo", "t.ask"], in: window)
        for (above, below) in zip(rail, rail.dropFirst()) {
            XCTAssertEqual(above.midX, below.midX, accuracy: 0.5)
            XCTAssertEqual(below.minY - above.maxY, ShellMetrics.railGap, accuracy: 0.5)
        }
        for button in rail {
            XCTAssertGreaterThan(button.minY, title.maxY, "on the rail, not in the title line")
            XCTAssertGreaterThan(button.midX, edge)
        }
        for id in Self.barItems {
            XCTAssertEqual(hosting.elements(in: window).filter { SlidesHosting.identifier($0) == id && $0.isAccessibilityElement }.count, 1, id)
        }
        // The strip ends 17 above the window's bottom, on a surface that runs to it.
        let tile = try frame("t.tool.crop", in: window)
        XCTAssertEqual(tile.maxY, window.bounds.maxY - 17 - (64 - tile.height) / 2, accuracy: 0.5)
        XCTAssertTrue(isColour(SenkoColor.surface, in: window, x: 4, y: window.bounds.maxY - 2))
        XCTAssertTrue(isColour(SenkoColor.surface, in: window, x: edge - 4, y: window.bounds.maxY - 2))
    }

    /// Nothing of the strip, the bars or the panel is drawn under the side rail; its hairline is.
    func testNothingIsDrawnUnderTheRail() throws {
        for direction in [LayoutDirection.leftToRight, .rightToLeft] {
            let setup = Setup()
            setup.panel = .fromStage(limit: 200)
            let window = folded(setup, direction: direction)
            let edge = window.bounds.width - window.safeAreaInsets.right
            for id in ["t.stage", "t.stagebar", "t.workspace", "t.context"] {
                XCTAssertEqual(try frame(id, in: window).maxX, edge, accuracy: 0.5, id)
            }
            let ys = [try frame("t.stagebar", in: window).midY, try frame("t.context", in: window).midY,
                      try frame("t.context", in: window).maxY + 100, try frame("t.tool.crop", in: window).midY, window.bounds.maxY - 2]
            for y in ys {
                XCTAssertTrue(isColour(SenkoColor.paper, in: window, x: edge + 4, y: y), "under the rail, y \(y)")
                XCTAssertTrue(isColour(SenkoColor.line, in: window, x: edge - SenkoBorder.regular / 2, y: y), "the hairline, y \(y)")
            }
        }
    }

    /// Wide keeps its buttons in the bar, and the empty rail beside it has the same hairline, from edge to edge, which the
    /// bar's and the inspector's rules meet. No rail, no hairline.
    func testTheWideFormHasTheRailsHairline() throws {
        for direction in [LayoutDirection.leftToRight, .rightToLeft] {
            let setup = Setup()
            setup.form = .wide
            setup.sideRail = true
            let size = CGSize(width: 951, height: 669)
            let window = hosting.host(Editor(setup: setup).environment(\.layoutDirection, direction), width: size.width, height: size.height,
                                      insets: UIEdgeInsets(top: 24, left: 0, bottom: 20, right: 84))
            let edge = size.width - 84, inspector = try frame("t.inspector", in: window), bar = try frame("t.close", in: window).maxY
            let ys: [CGFloat] = [2, 24 + 20, bar - SenkoBorder.regular / 2, inspector.midY, inspector.maxY - 1, size.height - 2]
            for y in ys {
                XCTAssertTrue(isColour(SenkoColor.line, in: window, x: edge - SenkoBorder.regular / 2, y: y), "\(direction) the hairline, y \(y)")
                XCTAssertTrue(isColour(SenkoColor.paper, in: window, x: edge + 4, y: y), "\(direction) under the rail, y \(y)")
            }
            XCTAssertTrue(isColour(SenkoColor.line, in: window, x: edge - 4, y: bar - SenkoBorder.regular / 2), "the bar's rule reaches it")
            for id in ["t.close", "t.undo", "t.redo", "t.ask"] { XCTAssertLessThanOrEqual(try frame(id, in: window).maxX, edge, id) }

            setup.sideRail = false
            let plain = hosting.host(Editor(setup: setup).environment(\.layoutDirection, direction), width: size.width, height: size.height,
                                     safeArea: false, insets: .zero)
            for y in [CGFloat(20), try frame("t.inspector", in: plain).midY] {
                XCTAssertFalse(isColour(SenkoColor.line, in: plain, x: size.width - SenkoBorder.regular / 2, y: y), "\(direction) no rail, y \(y)")
            }
        }
    }

    // MARK: Panel

    func testPanelFromStage() throws {
        let closed = host(Setup())
        let setup = Setup()
        setup.panel = .fromStage(limit: 280)
        let open = host(setup)
        for id in ["t.workspace", "t.context"] {
            XCTAssertEqual(try frame(id, in: open).height, try frame(id, in: closed).height, accuracy: 0.5, id)
        }
        XCTAssertEqual(try frame("t.stage", in: open).height, try frame("t.stage", in: closed).height - 280, accuracy: 0.5)
        XCTAssertEqual(try frame("t.context", in: open).maxY, 844 - 64 - 280, accuracy: 0.5)
        var panel = try panelFrame(in: open)
        XCTAssertEqual(panel.height, 280, accuracy: 0.5)
        XCTAssertEqual(panel.maxY, 844 - 64, accuracy: 0.5)
        XCTAssertEqual(setup.placement, .inPlace)
        // Short content: the panel is as tall as its header and its content.
        setup.panelContent = 60
        hosting.settle(open)
        panel = try panelFrame(in: open)
        XCTAssertLessThan(panel.height, 200)
        XCTAssertGreaterThan(panel.height, 60)
        XCTAssertEqual(try frame("t.context", in: open).maxY, panel.minY, accuracy: 0.5)
        // Closed again, the stage has its room back.
        setup.panel = nil
        hosting.settle(open)
        XCTAssertNil(hosting.element("t.panel", in: open))
        XCTAssertEqual(try frame("t.stage", in: open), try frame("t.stage", in: closed))
    }

    func testPanelReplacesTheWorkspace() throws {
        let setup = Setup()
        let window = host(setup)
        let stage = try frame("t.stage", in: window), bar = try frame("t.stagebar", in: window)
        let workspace = try frame("t.workspace", in: window), context = try frame("t.context", in: window)
        for content in [500, 40] as [CGFloat] {
            setup.panelContent = content
            setup.panel = .replacesWorkspace
            hosting.settle(window)
            XCTAssertEqual(try frame("t.stage", in: window), stage)
            XCTAssertEqual(try frame("t.stagebar", in: window), bar)
            XCTAssertNil(hosting.element("t.workspace", in: window))
            XCTAssertNil(hosting.element("t.context", in: window))
            XCTAssertEqual((try panelFrame(in: window)).minY, workspace.minY, accuracy: 0.5)
            XCTAssertEqual((try panelFrame(in: window)).maxY, context.maxY, accuracy: 0.5)
        }
        setup.panel = nil
        hosting.settle(window)
        XCTAssertEqual(try frame("t.workspace", in: window), workspace)
        XCTAssertEqual(setup.workspaceTokens.count, 1, "the workspace keeps its state behind the panel")
    }

    // MARK: Keyboard

    func testKeyboardHidesTheStripAndKeepsThePanel() throws {
        for room in [StudioPanelRoom.fromStage(limit: 280), .replacesWorkspace] {
            let setup = Setup()
            setup.panel = room
            setup.keyboardUp = true
            // Short enough for the panel's least height to count.
            let window = host(setup, size: CGSize(width: 390, height: 678), keyboard: 300)
            XCTAssertNil(hosting.element("t.tool.crop", in: window))
            XCTAssertGreaterThanOrEqual((try panelFrame(in: window)).height, 120 - 0.5, "\(room)")
            XCTAssertEqual((try panelFrame(in: window)).maxY, 678 - 300, accuracy: 0.5, "\(room)")
            XCTAssertGreaterThanOrEqual(try frame("t.stage", in: window).height, 0)
            XCTAssertNotNil(hosting.element("t.panel.content", in: window), "\(room)")
            setup.keyboardUp = false
            hosting.settle(window)
            XCTAssertNotNil(hosting.element("t.tool.crop", in: window))
        }
    }

    /// A real keyboard on Duo folded: the panel rides on it, the stage gives way, the strip is gone and the rail drops the
    /// tools the keyboard covers.
    func testFoldedKeyboardWithAPanelOpen() async throws {
        let setup = Setup()
        setup.panel = .replacesWorkspace
        let window = folded(setup)
        let before = try frame("t.stage", in: window).height
        let keyboardTop = try await raiseKeyboard(setup, in: window)
        XCTAssertLessThanOrEqual(keyboardTop, 678 - 300, "all of it")
        XCTAssertEqual((try panelFrame(in: window)).maxY, keyboardTop, accuracy: 1)
        XCTAssertGreaterThanOrEqual((try panelFrame(in: window)).height, 120 - 0.5)
        XCTAssertLessThan(try frame("t.stage", in: window).height, before, "the stage gives way")
        XCTAssertNil(hosting.element("t.tool.crop", in: window))
        XCTAssertNotNil(hosting.element("t.close", in: window))
        let toolsTop = WindowMetrics.sideRailSlot(window).minY + ShellRail.step
        let shown = ShellRail.shown(toolsTop: toolsTop, step: ShellRail.step, keyboardTop: keyboardTop)
        for (tool, id) in [(ShellRail.Tool.undo, "t.undo"), (.redo, "t.redo"), (.ask, "t.ask")] {
            XCTAssertEqual(hosting.element(id, in: window) != nil, shown.contains(tool), id)
        }
        setup.field.resignFirstResponder()
    }

    func testStripCoveredKeepsItsRoom() throws {
        let setup = Setup()
        let window = host(setup)
        let stage = try frame("t.stage", in: window), tile = try frame("t.tool.crop", in: window)
        XCTAssertTrue(isColour(SenkoColor.surface, in: window, x: 2, y: tile.midY))
        setup.stripCovered = true
        hosting.settle(window)
        XCTAssertNil(hosting.element("t.tool.crop", in: window), "hidden from accessibility")
        XCTAssertNil(hosting.element("t.tools", in: window))
        XCTAssertTrue(isColour(SenkoColor.paper, in: window, x: 2, y: tile.midY), "not drawn")
        XCTAssertEqual(try frame("t.stage", in: window), stage)
        let point = CGPoint(x: tile.midX, y: tile.midY)
        XCTAssertFalse(hitsAScroller(point, in: window), "not hittable")
        setup.stripCovered = false
        hosting.settle(window)
        XCTAssertTrue(hitsAScroller(point, in: window))
    }

    // MARK: Wide and landscape

    func testWide() throws {
        let setup = Setup()
        setup.form = .wide
        setup.panel = .fromStage(limit: 280)
        let window = host(setup, size: Self.wideSize)
        let stage = try frame("t.stage", in: window), inspector = try frame("t.inspector", in: window)
        let leading = try frame("t.leading", in: window)
        XCTAssertEqual(inspector.width, 320, accuracy: 0.5)
        XCTAssertEqual(inspector.maxX, 1024, accuracy: 0.5)
        XCTAssertEqual(inspector.minY, 48, accuracy: 0.5)
        XCTAssertEqual(inspector.maxY, 768, accuracy: 0.5)
        XCTAssertEqual(leading.minX, 60, accuracy: 0.5, "beside a 60 column")
        XCTAssertEqual(leading.width, 100, accuracy: 0.5)
        XCTAssertEqual(stage.minX, leading.maxX, accuracy: 0.5)
        XCTAssertEqual(stage.maxX, inspector.minX, accuracy: 0.5)
        let tile = try frame("t.column.erase", in: window)
        XCTAssertEqual(tile.midX, 30, accuracy: 0.5)
        XCTAssertEqual(tile.width, 52, accuracy: 0.5)
        XCTAssertNil(hosting.element("t.tool.crop", in: window), "no strip")
        XCTAssertNil(hosting.element("t.context", in: window))
        XCTAssertNil(hosting.element("t.panel", in: window))
        XCTAssertEqual(setup.inspectorPlacement, .inspector)
        // The workspace is under the stage and its bar, no wider than them.
        let workspace = try frame("t.workspace", in: window)
        XCTAssertEqual(workspace.minY, try frame("t.stagebar", in: window).maxY, accuracy: 0.5)
        XCTAssertEqual(workspace.minX, stage.minX, accuracy: 0.5)
        XCTAssertEqual(workspace.maxX, stage.maxX, accuracy: 0.5)
        XCTAssertEqual(workspace.maxY, 768, accuracy: 0.5)
        XCTAssertTrue(isColour(SenkoColor.line, in: window, x: inspector.minX + SenkoBorder.regular / 2, y: 766), "the inspector's")
        XCTAssertTrue(isColour(SenkoColor.line, in: window, x: stage.midX, y: workspace.minY + SenkoBorder.regular / 2), "the workspace's")
        // The column's surface and hairline run past its foot to the bottom.
        let foot = try frame("t.foot", in: window)
        XCTAssertEqual(foot.maxY, 768, accuracy: 0.5)
        for y in [tile.midY, foot.midY, 766] {
            XCTAssertTrue(isColour(SenkoColor.line, in: window, x: 60 - SenkoBorder.regular / 2, y: y), "y \(y)")
            XCTAssertTrue(isColour(SenkoColor.surface, in: window, x: 2, y: y), "y \(y)")
        }

        setup.wide = StudioWide(inspectorWidth: 280, workspaceUnderInspector: true)
        hosting.settle(window)
        let under = try frame("t.workspace", in: window), beside = try frame("t.inspector", in: window)
        XCTAssertEqual(beside.width, 280, accuracy: 0.5)
        XCTAssertEqual(beside.maxY, under.minY, accuracy: 0.5)
        XCTAssertEqual(under.minX, try frame("t.stage", in: window).minX, accuracy: 0.5)
        XCTAssertEqual(under.maxX, beside.maxX, accuracy: 0.5)
        XCTAssertEqual(setup.stageTokens.count, 1)
    }

    /// `columnTools: nil` shows the strip's tools; an empty list draws no column, its foot included.
    func testTheColumnsTools() throws {
        let setup = Setup()
        setup.form = .wide
        setup.columnTools = nil
        let window = host(setup, size: Self.wideSize)
        XCTAssertEqual(try frame("t.tool.crop", in: window).midX, 30, accuracy: 0.5)
        setup.columnTools = []
        hosting.settle(window)
        XCTAssertNil(hosting.element("t.tool.crop", in: window))
        XCTAssertNil(hosting.element("t.foot", in: window))
        XCTAssertEqual(try frame("t.leading", in: window).minX, 0, accuracy: 0.5)
    }

    func testLandscape() throws {
        let setup = Setup()
        setup.form = .landscape
        setup.panel = .replacesWorkspace
        setup.wide.landscapeStageWidth = 354
        let window = host(setup, size: CGSize(width: 844, height: 390))
        let stage = try frame("t.stage", in: window), bar = try frame("t.stagebar", in: window)
        let workspace = try frame("t.workspace", in: window), tile = try frame("t.tool.crop", in: window)
        XCTAssertEqual(stage.minX, 0, accuracy: 0.5)
        XCTAssertEqual(stage.width, 354, accuracy: 0.5)
        XCTAssertEqual(stage.minY, 48, accuracy: 0.5)
        XCTAssertEqual(bar.width, 354, accuracy: 0.5)
        XCTAssertEqual(bar.minY, stage.maxY, accuracy: 0.5)
        XCTAssertEqual(bar.maxY, 390, accuracy: 0.5)
        XCTAssertEqual(workspace.minX, 354, accuracy: 0.5)
        XCTAssertEqual(workspace.maxX, 844 - 80, accuracy: 0.5)
        XCTAssertEqual(workspace.minY, 48, accuracy: 0.5)
        XCTAssertEqual(tile.midX, 844 - 40, accuracy: 0.5)
        XCTAssertNil(hosting.element("t.panel", in: window))
        XCTAssertNil(hosting.element("t.context", in: window))
        XCTAssertNil(hosting.element("t.inspector", in: window))
        XCTAssertEqual(setup.placement, .sheet)

        // Over the home indicator the rail's rule runs to the window's bottom edge, as the stage's does.
        let phone = hosting.host(Editor(setup: setup), width: 844, height: 390, insets: UIEdgeInsets(top: 0, left: 0, bottom: 21, right: 0))
        for x: CGFloat in [354, 844 - 80] {
            for y: CGFloat in [200, 388] {
                XCTAssertTrue(isColour(SenkoColor.line, in: phone, x: x + SenkoBorder.regular / 2, y: y), "x \(x), y \(y)")
            }
        }
    }

    // MARK: Tabletop

    func testTabletopKeepsOffTheCrease() throws {
        for room in [nil, StudioPanelRoom.fromStage(limit: 120), .replacesWorkspace] {
            let setup = Setup()
            setup.form = Self.tabletop
            setup.panel = room
            // A panel that takes height has the flat half's free room, which a fixed workspace would fill.
            if case .fromStage = room { setup.workspace = false }
            let window = host(setup, size: CGSize(width: 669, height: 700))
            XCTAssertEqual(try frame("t.stage", in: window).maxY, 320, accuracy: 0.5)
            XCTAssertEqual(try frame("t.stagebar", in: window).minY, 336, accuracy: 0.5)
            var frames = ["t.title", "t.stage", "t.stagebar", "t.workspace", "t.context", "t.tool.crop"]
                .compactMap { hosting.element($0, in: window)?.accessibilityFrame }
            XCTAssertEqual(frames.count, room == nil ? 6 : room == .replacesWorkspace ? 4 : 5)
            if room != nil {
                frames.append((try panelFrame(in: window)))
                XCTAssertEqual((try panelFrame(in: window)).maxY, 700 - 64, accuracy: 0.5)
            }
            let crease = CGRect(x: 0, y: 320.5, width: 669, height: 15)
            for frame in frames { XCTAssertFalse(frame.intersects(crease), "\(String(describing: room)) \(frame)") }
        }
    }

    /// What covers the strip has the keyboard: the shell's own zones stay where they were.
    func testStripCoveredWithTheKeyboardUpMovesNothing() throws {
        let setup = Setup()
        let window = host(setup)
        for panel in [nil, StudioPanelRoom.fromStage(limit: 100)] {
            setup.panel = panel
            setup.stripCovered = false
            setup.keyboardUp = false
            hosting.settle(window)
            let zones = try frames(["t.stage", "t.workspace", "t.context"], in: window)
            let panelBefore = try panel.map { _ in try panelFrame(in: window) }
            setup.stripCovered = true
            setup.keyboardUp = true
            hosting.settle(window)
            XCTAssertEqual(try frames(["t.stage", "t.workspace", "t.context"], in: window), zones, "\(String(describing: panel))")
            XCTAssertEqual(try panel.map { _ in try panelFrame(in: window) }, panelBefore)
            XCTAssertNil(hosting.element("t.tool.crop", in: window), "still covered")
        }
    }

    // MARK: A stage with a least and a greatest height

    /// Videos' monitor: its greatest height while the workspace keeps its least, then what that leaves.
    func testCappedStageSplit() throws {
        let setup = cappedStage()
        for (height, stage, workspace) in [(844.0, 240.0, 396.0), (508, 200, 100)] {
            let window = host(setup, size: CGSize(width: 390, height: height))
            let zones = try frames(["t.stage", "t.stagebar", "t.workspace", "t.context"], in: window)
            XCTAssertEqual(zones[0].height, stage, accuracy: 0.5)
            XCTAssertEqual(zones[2].height, workspace, accuracy: 0.5)
            XCTAssertEqual(zones[0].minY, 48, accuracy: 0.5)
            for (above, below) in zip(zones, zones.dropFirst()) { XCTAssertEqual(below.minY, above.maxY, accuracy: 0.5) }
        }
    }

    /// Duo folded with its keyboard up: the monitor and the panel both keep 120, and neither covers the other.
    func testFoldedKeyboardKeepsTheCappedStagesLeast() async throws {
        let setup = cappedStage()
        setup.panel = .replacesWorkspace
        let window = folded(setup)
        try await raiseKeyboard(setup, in: window)
        try assertStageAndPanelKeepTheirLeast(in: window)
        setup.field.resignFirstResponder()
    }

    /// A panel that takes from the stage takes from the workspace too, before the stage goes under its least.
    func testKeyboardWithAPanelFromACappedStage() throws {
        let setup = cappedStage()
        setup.panel = .fromStage(limit: 280)
        setup.keyboardUp = true
        let window = host(setup, size: CGSize(width: 390, height: 760), keyboard: 300)
        try assertStageAndPanelKeepTheirLeast(in: window)
    }

    private func cappedStage() -> Setup {
        let setup = Setup()
        setup.stageHeights = (120, 240)
        setup.workspaceHeights = (100, .infinity)
        return setup
    }

    /// The stage's own frame never goes under its least, so its slot is read from the bar under it.
    private func assertStageAndPanelKeepTheirLeast(in window: UIWindow, line: UInt = #line) throws {
        let stage = try frame("t.stage", in: window, line: line), bar = try frame("t.stagebar", in: window, line: line)
        let title = try frame("t.title", in: window, line: line), panel = try panelFrame(in: window, line: line)
        XCTAssertGreaterThanOrEqual(stage.height, 120 - 0.5, line: line)
        XCTAssertGreaterThanOrEqual(bar.minY - title.maxY, 120 - 0.5, "the stage's room", line: line)
        XCTAssertGreaterThanOrEqual(panel.height, 120 - 0.5, line: line)
        XCTAssertLessThanOrEqual(bar.maxY, panel.minY + 0.5, line: line)
    }

    // MARK: Identity

    func testStageKeepsItsIdentity() throws {
        let setup = Setup()
        setup.columnTools = nil   // the strip's tools in every form
        setup.panel = .fromStage(limit: 200)
        let window = host(setup, size: Self.wideSize)
        let stage = try XCTUnwrap(label("t.stage", in: window)), workspace = try XCTUnwrap(label("t.workspace", in: window))
        var inspector: String?
        for form in [StudioForm.wide, Self.tabletop, .landscape, .compact, .wide] {
            setup.form = form
            hosting.settle(window)
            XCTAssertEqual(label("t.stage", in: window), stage, "\(form)")
            XCTAssertEqual(label("t.workspace", in: window), workspace, "\(form)")
            let place = StudioShellRules.panel(form: form)
            XCTAssertEqual(setup.placement, place, "\(form)")
            XCTAssertEqual(hosting.element("t.panel.content", in: window) != nil, place == .inPlace, "\(form)")
            XCTAssertEqual(isSelected("t.tool.crop", in: window), true, "\(form)")
            XCTAssertEqual(isSelected("t.tool.brush", in: window), false, "\(form)")
            if form == .wide {
                let now = try XCTUnwrap(label("t.inspector", in: window))
                XCTAssertEqual(now, inspector ?? now, "the inspector's too")
                inspector = now
            }
        }
        // The rail comes and goes with a fold.
        for rail in [true, false] {
            setup.form = rail ? .compact : .wide
            setup.sideRail = rail
            hosting.settle(window)
            XCTAssertEqual(label("t.stage", in: window), stage)
            XCTAssertEqual(label("t.workspace", in: window), workspace)
        }
        XCTAssertEqual(setup.stageTokens.count, 1)
        XCTAssertEqual(setup.workspaceTokens.count, 1)
    }

    /// A typed name isn't lost when the form changes under the open menu: the menu closes and renames with it.
    func testAFormChangeKeepsATypedName() async throws {
        for (from, to) in [(StudioForm.compact, StudioForm.wide), (.wide, .compact)] {
            let setup = Setup()
            setup.form = from
            let window = host(setup, size: Self.wideSize)
            XCTAssertTrue(try XCTUnwrap(hosting.element("t.title", in: window)).accessibilityActivate())
            try await wait(window) { self.menuField(in: window) != nil }
            let field = try XCTUnwrap(menuField(in: window))
            XCTAssertTrue(field.becomeFirstResponder())
            field.selectAll(nil)
            field.insertText("Plan")
            hosting.settle(window, turns: 2)
            XCTAssertEqual(setup.renamed, [], "not before the form changes")
            setup.form = to
            try await wait(window) { !setup.renamed.isEmpty }
            XCTAssertEqual(setup.renamed, ["Plan"], "\(from) to \(to)")
            try await wait(window) { self.menuField(in: window) == nil }
        }
    }

    // MARK: Right to left

    func testRightToLeft() throws {
        let setup = Setup()
        setup.form = .wide
        let window = host(setup, size: Self.wideSize, direction: .rightToLeft)
        let tile = try frame("t.column.erase", in: window)
        XCTAssertEqual(tile.midX, 1024 - 30, accuracy: 0.5)
        XCTAssertEqual(try frame("t.inspector", in: window).minX, 0, accuracy: 0.5)
        XCTAssertEqual(try frame("t.leading", in: window).maxX, 1024 - 60, accuracy: 0.5)
        XCTAssertTrue(isColour(SenkoColor.line, in: window, x: 1024 - 60 + SenkoBorder.regular / 2, y: tile.midY))

        let folded = folded(Setup(), direction: .rightToLeft)
        let edge = folded.bounds.width - folded.safeAreaInsets.right
        XCTAssertTrue(isColour(SenkoColor.line, in: folded, x: edge - SenkoBorder.regular / 2, y: try frame("t.stage", in: folded).midY))
        XCTAssertGreaterThan(try frame("t.close", in: folded).midX, edge)
        XCTAssertGreaterThan(try frame("t.tool.crop", in: folded).minX, try frame("t.tool.brush", in: folded).minX)
    }

    #if DEBUG
    /// The gallery's shell states draw (and are saved with SENKO_SHOT_DIR).
    func testTheGalleryShellStates() throws {
        for state in StyleGalleryView.StudioState.allCases where state.shellForm != nil {
            let folded = state.isFolded
            let size = folded ? CGSize(width: 466, height: 678) : state.shellForm == .wide ? Self.wideSize : CGSize(width: 390, height: 844)
            let window = hosting.host(StyleGalleryStudioShell(state: state, close: {}), width: size.width, height: size.height, safeArea: folded)
            XCTAssertNotNil(hosting.element("style-studio-title", in: window), state.rawValue)
            hosting.shot(window, state.rawValue)
        }
    }
    #endif

    // MARK: Helpers

    private static let barItems = ["t.close", "t.title", "t.undo", "t.redo", "t.ask"]
    private static let wideSize = CGSize(width: 1024, height: 768)
    private static let tabletop = StudioForm.tabletop(upper: 320, flatTop: 336)

    /// Bar, stage, stage bar, workspace, context bar and strip, each under the one before, `width` wide.
    private func assertCompactOrder(in window: UIWindow, width: CGFloat, height: CGFloat, line: UInt = #line) throws {
        let zones = try frames(["t.stage", "t.stagebar", "t.workspace", "t.context"], in: window, line: line)
        XCTAssertEqual(zones[0].minY, 48, accuracy: 0.5, line: line)
        for (above, below) in zip(zones, zones.dropFirst()) { XCTAssertEqual(below.minY, above.maxY, accuracy: 0.5, line: line) }
        XCTAssertEqual(zones[1].height, 48, accuracy: 0.5, line: line)
        XCTAssertEqual(zones[2].height, 150, accuracy: 0.5, line: line)
        XCTAssertEqual(zones[3].height, 48, accuracy: 0.5, line: line)
        XCTAssertEqual(zones[3].maxY, height - 64, accuracy: 0.5, line: line)
        for zone in zones { XCTAssertEqual(zone.width, width, accuracy: 0.5, line: line) }
        let tile = try frame("t.tool.crop", in: window, line: line)
        XCTAssertEqual(tile.midY, height - 32, accuracy: 0.5, line: line)
    }

    /// The panel's laid-out frame: its accessibility container's takes in the scroll view's foot margin too, so the bottom
    /// is the scroll view's.
    private func panelFrame(in window: UIWindow, line: UInt = #line) throws -> CGRect {
        let container = try frame("t.panel", in: window, line: line)
        let close = try frame("studio.panel.close", in: window, line: line)
        let scrollers = hosting.elements(in: window).compactMap { $0 as? UIScrollView }
            .map { (view: $0, frame: $0.convert($0.bounds, to: window)) }
        let body = try XCTUnwrap(scrollers.filter { $0.frame.minY >= close.midY }.min { $0.frame.minY < $1.frame.minY }, line: line)
        // Where it touches the safe area the scroll view runs on into it, with an inset for that beside its foot margin.
        let bottom = body.frame.maxY - (body.view.adjustedContentInset.bottom - SenkoSpace.s8)
        return CGRect(x: container.minX, y: container.minY, width: container.width, height: bottom - container.minY)
    }

    /// The keyboard's top, once it is up and the panel sits on it; a loaded Mac takes its time.
    @discardableResult
    private func raiseKeyboard(_ setup: Setup, in window: UIWindow) async throws -> CGFloat {
        let keyboard = ShellKeyboardTop()
        setup.keyboardUp = true
        // As far up the window on a screen taller than it.
        setup.field.inputView?.frame.size.height = window.screen.bounds.height - window.bounds.height + 300
        XCTAssertTrue(setup.field.becomeFirstResponder())
        for _ in 0..<200 where try abs(panelFrame(in: window).maxY - (keyboard.top ?? 0)) > 1 {
            hosting.settle(window, turns: 1)
            try await Task.sleep(for: .milliseconds(50))
        }
        hosting.settle(window)
        return try XCTUnwrap(keyboard.top, "the keyboard shows")
    }

    private func isSelected(_ id: String, in window: UIWindow) -> Bool? {
        hosting.element(id, in: window)?.accessibilityTraits.contains(.selected)
    }

    /// The name field of the menu `window` presents; the test host's own window can have fields too.
    private func menuField(in window: UIWindow) -> UITextField? {
        func find(_ view: UIView) -> UITextField? {
            (view as? UITextField) ?? view.subviews.lazy.compactMap(find).first
        }
        return window.rootViewController?.presentedViewController.flatMap { find($0.view) }
    }

    private func wait(_ window: UIWindow, _ done: () -> Bool, line: UInt = #line) async throws {
        for _ in 0..<200 where !done() {
            hosting.settle(window, turns: 1)
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertTrue(done(), line: line)
    }

    private func hitsAScroller(_ point: CGPoint, in window: UIWindow) -> Bool {
        var view = window.hitTest(point, with: nil)
        while let next = view {
            if next is UIScrollView { return true }
            view = next.superview
        }
        return false
    }

    private func frame(_ id: String, in window: UIWindow, line: UInt = #line) throws -> CGRect {
        try XCTUnwrap(hosting.element(id, in: window), id, line: line).accessibilityFrame
    }

    private func frames(_ ids: [String], in window: UIWindow, line: UInt = #line) throws -> [CGRect] {
        try ids.map { try frame($0, in: window, line: line) }
    }

    private func label(_ id: String, in window: UIWindow) -> String? { hosting.element(id, in: window)?.accessibilityLabel }

    /// The shell edge to edge in a window, so sizes are exact; `keyboard`: a bottom inset of that height.
    private func host(_ setup: Setup, size: CGSize = CGSize(width: 390, height: 844), keyboard: CGFloat = 0,
                      typeSize: DynamicTypeSize = .large, direction: LayoutDirection = .leftToRight) -> UIWindow {
        // A window with a phone's size on its side is turned upright on that phone; one as tall as it is wide isn't.
        hosting.host(Editor(setup: setup).safeAreaPadding(.bottom, keyboard).environment(\.layoutDirection, direction)
                         .frame(width: size.width, height: size.height).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top),
                     width: size.width, height: max(size.width, size.height), typeSize: typeSize, safeArea: false, insets: .zero)
    }

    /// The shell on Duo folded: its insets, the rail's included, on any screen.
    private func folded(_ setup: Setup, direction: LayoutDirection = .leftToRight) -> UIWindow {
        setup.sideRail = true
        return hosting.host(Editor(setup: setup).environment(\.layoutDirection, direction), width: 466, height: 678,
                            insets: .duoFolded)
    }

    /// Whether the pixel at the point has `colour`.
    private func isColour(_ colour: Color, in window: UIWindow, x: CGFloat, y: CGFloat) -> Bool {
        var pixel = [UInt8](repeating: 0, count: 4)
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        let scale = image.scale
        guard let cropped = image.cgImage?.cropping(to: CGRect(x: floor(x * scale), y: floor(y * scale), width: 1, height: 1)),
              let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        context.draw(cropped, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        var (red, green, blue): (CGFloat, CGFloat, CGFloat) = (0, 0, 0)
        UIColor(colour).resolvedColor(with: window.traitCollection).getRed(&red, green: &green, blue: &blue, alpha: nil)
        return zip(pixel, [red, green, blue]).allSatisfy { abs(CGFloat($0) - $1 * 255) <= 4 }
    }

    /// What the shell is given, and what its slots saw.
    @MainActor @Observable final class Setup {
        var form = StudioForm.compact
        var panel: StudioPanelRoom?
        var panelContent: CGFloat = 500
        var stageBarEdge = VerticalEdge.bottom
        var stripCovered = false
        var keyboardUp = false
        var wide = StudioWide()
        var sideRail = false
        var stageBar = true
        var workspace = true
        var context = true
        var barHeight: CGFloat = 48
        var stageHeights: (least: CGFloat?, most: CGFloat?) = (nil, nil)
        var workspaceHeights: (least: CGFloat, most: CGFloat) = (150, 150)
        var columnTools: [SenkoToolStrip.Item]? = [tool("t.column.erase", "eraser")]
        @ObservationIgnored var renamed: [String] = []
        @ObservationIgnored var stageTokens: Set<UUID> = []
        @ObservationIgnored var workspaceTokens: Set<UUID> = []
        @ObservationIgnored var placement: StudioPanelPlacement?
        @ObservationIgnored var inspectorPlacement: StudioPanelPlacement?
        /// Its keyboard is 300 tall (`raiseKeyboard`) whether or not the simulator has a hardware keyboard.
        @ObservationIgnored let field: UITextField = {
            let field = UITextField()
            field.inputView = UIView(frame: CGRect(x: 0, y: 0, width: 100, height: 300))
            field.inputAssistantItem.leadingBarButtonGroups = []
            field.inputAssistantItem.trailingBarButtonGroups = []
            return field
        }()
    }

    private static func tool(_ id: String, _ symbol: String, selected: Bool = false) -> SenkoToolStrip.Item {
        SenkoToolStrip.Item(id: id, title: "Crop", symbol: symbol, selected: selected) {}
    }

    private struct FieldView: UIViewRepresentable {
        let field: UITextField
        func makeUIView(context: Context) -> UITextField { field }
        func updateUIView(_ view: UITextField, context: Context) {}
    }

    /// A box that speaks a token made with its state.
    private struct Token: View {
        let id: String
        let made: (UUID) -> Void
        @State private var token = UUID()

        var body: some View {
            Color.clear
                .onAppear { made(token) }
                .accessibilityElement()
                .accessibilityLabel(Text(verbatim: token.uuidString))
                .accessibilityIdentifier(id)
        }
    }

    /// Says where the open panel's content goes, as its slot reads it.
    private struct Placement: View {
        let seen: (StudioPanelPlacement) -> Void
        @Environment(\.studioPanelPlacement) private var placement

        var body: some View {
            Color.clear
                .onChange(of: placement, initial: true) { _, placement in seen(placement) }
        }
    }

    private struct Editor: View {
        let setup: Setup

        var body: some View {
            StudioShell(document: ShellDocument(app: .photos, name: "A picture with a very long name", state: "Saved"),
                        commands: ShellCommands(close: {}, undo: {}, redo: {}, canUndo: true, canRedo: true, ask: {}),
                        menu: ShellMenu(rename: { setup.renamed.append($0) }, delete: {}),
                        ids: ShellIDs(close: "t.close", title: "t.title", undo: "t.undo", redo: "t.redo", ask: "t.ask",
                                      action: "t.action", menu: "t.menu", keyboard: "t.keyboard"),
                        form: setup.form,
                        tools: [tool("t.tool.crop", "crop", selected: true), tool("t.tool.brush", "paintbrush")], columnTools: setup.columnTools,
                        toolsLabel: "Tools", toolsID: "t.tools",
                        panel: setup.panel.map { StudioPanel(id: "t.panel", title: "Format", room: $0, close: {}) },
                        stageBarEdge: setup.stageBarEdge, stripCovered: setup.stripCovered, keyboardUp: setup.keyboardUp,
                        wide: setup.wide, sideRailOverride: setup.sideRail) {
                EmptyView()
            } stage: {
                Token(id: "t.stage") { setup.stageTokens.insert($0) }
                    .background { Placement { setup.placement = $0 } }
                    .background { FieldView(field: setup.field).frame(width: 10, height: 10) }
                    .frame(minHeight: setup.stageHeights.least, maxHeight: setup.stageHeights.most)
            } stageBar: {
                if setup.stageBar { bar("t.stagebar") }
            } workspace: {
                if setup.workspace {
                    Token(id: "t.workspace") { setup.workspaceTokens.insert($0) }
                        .frame(minHeight: setup.workspaceHeights.least, maxHeight: setup.workspaceHeights.most)
                }
            } contextBar: {
                if setup.context { bar("t.context") }
            } panelAccessory: {
                EmptyView()
            } panelBody: {
                box("t.panel.content").frame(height: setup.panelContent)
            } columnFoot: {
                box("t.foot").frame(height: 60)
            } leadingPane: {
                box("t.leading").frame(width: 100)
            } inspector: {
                Token(id: "t.inspector") { _ in }
                    .background { Placement { setup.inspectorPlacement = $0 } }
            }
        }

        private func box(_ id: String) -> some View {
            Color.clear.accessibilityElement().accessibilityIdentifier(id)
        }

        private func bar(_ id: String) -> some View {
            SenkoStageBar { box(id).frame(height: setup.barHeight) }
        }
    }
}
