import SwiftUI
import UIKit
import XCTest
@testable import Senko

@MainActor @Observable private final class SheetTab { var tab = SlidesFormatTab.slide }

private struct PanelHost: View {
    let model: DeckModel
    @Bindable var state: SheetTab
    var group = "format"
    var body: some View { SlidesPanel(model: model, group: group, tab: $state.tab) }
}

/// The tool panel's groups (spec §4.3): Format's tabs follow the selection, its controls run commands, a tab the selection
/// lost falls back (Review Focus 1), it stays inside a phone's width at the largest text size, and Insert has every insert.
@MainActor
final class SlidesPanelTests: XCTestCase {
    private var hosting: SlidesHosting!

    override func setUp() async throws {
        try requireEnglishStrings()
        hosting = SlidesHosting()
        try await hosting.waitForScene()
    }

    override func tearDown() async throws { await hosting.tearDown() }

    /// Waits up to ~10 s, sleeping between layout passes so the control's command Task (main actor) can run.
    private func wait(_ window: UIWindow, _ condition: () -> Bool) async throws -> Bool {
        for _ in 0..<100 where !condition() {
            hosting.settle(window, turns: 1)
            try await Task.sleep(for: .milliseconds(50))
        }
        return condition()
    }

    private func segments(_ window: UIWindow) -> UISegmentedControl? {
        func find(_ view: UIView) -> UISegmentedControl? { (view as? UISegmentedControl) ?? view.subviews.lazy.compactMap(find).first }
        return find(window)
    }

    private func titles(_ window: UIWindow) -> [String] {
        guard let control = segments(window) else { return [] }
        return (0..<control.numberOfSegments).compactMap(control.titleForSegment(at:))
    }

    func testNothingSelectedShowsTheSlidesToolsWithNoTabs() async throws {
        let model = try await hosting.model()
        let window = hosting.host(PanelHost(model: model, state: SheetTab()), width: 393)
        let ids = hosting.ids(in: window)
        XCTAssertNil(segments(window), "one tab: nothing to switch")
        for id in ["slides.format.sheet", "slides.format.newslide", "slides.format.moretools"] { XCTAssertTrue(ids.contains(id), id) }
    }

    /// Design and Animate are groups of the panel: each shows its own tools whatever is selected, and Format never lists them.
    func testDesignAndAnimateAreGroups() async throws {
        let model = try await hosting.model(textBox: true)
        for (group, tab) in [("design", SlidesFormatTab.design), ("animate", .animate)] {
            let window = hosting.host(PanelHost(model: model, state: SheetTab(), group: group), width: 393, height: 1400)
            XCTAssertNil(segments(window), group)
            for tool in SlideRibbon.phoneRows(tab).joined() {
                XCTAssertNotNil(hosting.element("slides.format." + tool.rawValue, in: window), "\(group) \(tool)")
            }
            XCTAssertFalse(SlidesPanel.formatTabs(model.selectionFormat).contains(tab))
        }
    }

    func testATextBoxShowsTextShapeArrangeAndBoldWorks() async throws {
        let model = try await hosting.model(textBox: true)
        let state = SheetTab()
        state.tab = .text
        let window = hosting.host(PanelHost(model: model, state: state), width: 393)
        XCTAssertEqual(titles(window), ["Text", "Shape", "Arrange"])
        // phoneRows leaves More Tools out; the panel appends it after the tab's last row.
        XCTAssertFalse(SlideRibbon.phoneRows(.text).joined().contains(.moreTools))
        XCTAssertNotNil(hosting.element("slides.format.moretools", in: window), "More Tools ends the Text tab")
        let bold = try XCTUnwrap(hosting.element("slides.format.bold", in: window))
        XCTAssertEqual(bold.accessibilityValue, "Off")
        XCTAssertTrue(bold.accessibilityActivate())
        let bolded = try await wait(window) { model.selectionFormat.bold }
        XCTAssertTrue(bolded, "Bold ran format.bold")
    }

    /// Review Focus 1: the selection goes while the Shape tab is open: the panel shows the new first tab.
    func testATabTheSelectionLostFallsBack() async throws {
        let model = try await hosting.model(textBox: true)
        let state = SheetTab()
        state.tab = .shape
        let window = hosting.host(PanelHost(model: model, state: state), width: 393)
        await model.command("edit.deselect")
        let fellBack = try await wait(window) { hosting.element("slides.format.newslide", in: window) != nil && segments(window) == nil }
        XCTAssertTrue(fellBack, "the lost Shape tab fell back to Slide, with no tabs to pick")
    }

    /// The largest text size on an iPhone: every Text control is inside the panel's width.
    func testTheLargestTextFitsAPhone() async throws {
        let model = try await hosting.model(textBox: true)
        let state = SheetTab()
        state.tab = .text
        let window = hosting.host(PanelHost(model: model, state: state), width: 393, height: 3000, typeSize: .accessibility5)
        for tool in SlideRibbon.phoneRows(.text).joined() {
            let item = try XCTUnwrap(hosting.element("slides.format." + tool.rawValue, in: window), tool.rawValue)
            XCTAssertLessThanOrEqual(item.accessibilityFrame.maxX, 393.5, "\(tool) inside the width")
            // A 44-point button at a fractional y measures 43.99994: allow float rounding only.
            XCTAssertGreaterThanOrEqual(item.accessibilityFrame.height, 44 - 0.01, "\(tool) target")
        }
        XCTAssertLessThanOrEqual(try XCTUnwrap(segments(window)).accessibilityFrame.maxX, 393.5)
    }

    func testTheInsertGridHasEveryInsert() async throws {
        let model = try await hosting.model()
        let window = hosting.host(PanelHost(model: model, state: SheetTab(), group: "insert"), width: 393, height: 1200)
        XCTAssertNotNil(hosting.element("slides.insert", in: window))
        for tool in SlideRibbon.insertGrid {
            let tile = try XCTUnwrap(hosting.element("slides.insert." + tool.rawValue, in: window), tool.rawValue)
            XCTAssertFalse((tile.accessibilityLabel ?? "").isEmpty)
            XCTAssertGreaterThanOrEqual(tile.accessibilityFrame.height, 88)
        }
    }

    /// Every insert closes the panel's sheet, in the editor: Text Box (a one-shot run) and Chart (a form, which
    /// opens once the sheet has gone).
    func testAnInsertClosesThePanel() async throws {
        for tool in [SlideRibbon.Tool.textBox, .chart] {
            let model = try await hosting.model()
            let size = CGSize(width: 402, height: 874)
            let window = hosting.host(DeckScreen(sideRailOverride: false, model: model)
                .environment(\.windowSize, size).environment(\.horizontalSizeClass, .compact), width: size.width, height: size.height, safeArea: false)
            let ready = try await wait(window) { hosting.element("slides.canvas", in: window) != nil && !model.busy }
            XCTAssertTrue(ready, "the editor")
            model.openGroup = "insert"
            let id = "slides.insert." + tool.rawValue
            let up = try await wait(window) { hosting.element(id, in: window) != nil }
            XCTAssertTrue(up, "the Insert panel")
            hosting.settle(window, turns: 12)
            let free = try await wait(window) { !model.busy }
            XCTAssertTrue(free, "nothing is running")
            hosting.settle(window, turns: 2)
            let tile = try XCTUnwrap(hosting.element(id, in: window))
            XCTAssertFalse(tile.accessibilityTraits.contains(.notEnabled), "\(tool) enabled")
            XCTAssertTrue(tile.accessibilityActivate(), tool.rawValue)
            let closed = try await wait(window) { model.openGroup == nil && hosting.element("slides.insert", in: window) == nil }
            XCTAssertTrue(closed, "\(tool) closed the panel")
            if tool == .chart {
                let form = try await wait(window) { window.rootViewController?.presentedViewController != nil }
                XCTAssertTrue(form, "the chart's form opened after the panel")
            }
            window.rootViewController?.dismiss(animated: false)
        }
    }
}
