import SwiftUI
import UIKit
import XCTest
@testable import Senko

@MainActor @Observable private final class SheetTab { var tab = SlidesFormatTab.slide }

private struct SheetHost: View {
    let model: DeckModel
    @Bindable var state: SheetTab
    var presentation = SlidesFormatSheet.Presentation.sheet
    var body: some View { SlidesFormatSheet(model: model, presentation: presentation, tab: $state.tab) {} }
}

/// The Aa sheet's tabs follow the selection (spec §4.3), its controls run commands, a tab the selection lost falls
/// back (Review Focus 1), it stays inside a phone's width at the largest text size, and the + grid has every insert.
@MainActor
final class SlidesFormatSheetTests: XCTestCase {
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

    func testNothingSelectedShowsSlideDesignAnimate() async throws {
        let model = try await hosting.model()
        let state = SheetTab()
        let window = hosting.host(SheetHost(model: model, state: state), width: 393)
        let ids = hosting.ids(in: window)
        for tab in [SlidesFormatTab.slide, .design, .animate] { XCTAssertTrue(ids.contains(tab.id), tab.id) }
        XCTAssertFalse(ids.contains(SlidesFormatTab.text.id))
        XCTAssertTrue(hosting.element(SlidesFormatTab.slide.id, in: window)?.accessibilityTraits.contains(.selected) ?? false)
        for id in ["slides.format.sheet", "slides.format.undo", "slides.format.redo", "slides.format.close", "slides.format.newslide", "slides.format.moretools"] {
            XCTAssertTrue(ids.contains(id), id)
        }
    }

    func testATextBoxShowsTextShapeArrangeAndBoldWorks() async throws {
        let model = try await hosting.model(textBox: true)
        let state = SheetTab()
        state.tab = .text
        let window = hosting.host(SheetHost(model: model, state: state), width: 393)
        for tab in [SlidesFormatTab.text, .shape, .arrange] { XCTAssertNotNil(hosting.element(tab.id, in: window), tab.id) }
        // phoneRows leaves More Tools out; the sheet appends it after the tab's last row.
        XCTAssertFalse(SlideRibbon.phoneRows(.text).joined().contains(.moreTools))
        XCTAssertNotNil(hosting.element("slides.format.moretools", in: window), "More Tools ends the Text tab")
        let bold = try XCTUnwrap(hosting.element("slides.format.bold", in: window))
        XCTAssertEqual(bold.accessibilityValue, "Off")
        XCTAssertTrue(bold.accessibilityActivate())
        let bolded = try await wait(window) { model.selectionFormat.bold }
        XCTAssertTrue(bolded, "Bold ran format.bold")
    }

    /// Review Focus 1: the selection goes while the Shape tab is open: the sheet shows the new first tab.
    func testATabTheSelectionLostFallsBack() async throws {
        let model = try await hosting.model(textBox: true)
        let state = SheetTab()
        state.tab = .shape
        let window = hosting.host(SheetHost(model: model, state: state), width: 393)
        await model.command("edit.deselect")
        let fellBack = try await wait(window) { state.tab == .slide }
        XCTAssertTrue(fellBack, "the lost Shape tab fell back to Slide")
        XCTAssertNotNil(hosting.element(SlidesFormatTab.slide.id, in: window))
    }

    /// The largest text size on an iPhone: every Text control is inside the sheet's width (the tabs go under the
    /// header buttons when they don't fit beside them).
    func testTheLargestTextFitsAPhone() async throws {
        let model = try await hosting.model(textBox: true)
        let state = SheetTab()
        state.tab = .text
        let window = hosting.host(SheetHost(model: model, state: state), width: 393, height: 3000, typeSize: .accessibility5)
        for tool in SlideRibbon.phoneRows(.text).joined() {
            let item = try XCTUnwrap(hosting.element("slides.format." + tool.rawValue, in: window), tool.rawValue)
            XCTAssertLessThanOrEqual(item.accessibilityFrame.maxX, 393.5, "\(tool) inside the width")
            // A 44-point button at a fractional y measures 43.99994: allow float rounding only.
            XCTAssertGreaterThanOrEqual(item.accessibilityFrame.height, 44 - 0.01, "\(tool) target")
        }
        for id in ["slides.format.close", SlidesFormatTab.arrange.id] {
            XCTAssertLessThanOrEqual(try XCTUnwrap(hosting.element(id, in: window)).accessibilityFrame.maxX, 393.5, id)
        }
    }

    func testThePanelHasItsOwnId() async throws {
        let model = try await hosting.model()
        let window = hosting.host(SheetHost(model: model, state: SheetTab(), presentation: .panel), width: 320, height: 800)
        XCTAssertNotNil(hosting.element("slides.format.panel", in: window))
    }

    func testTheInsertGridHasEveryInsert() async throws {
        let model = try await hosting.model()
        let window = hosting.host(SlidesInsertGrid(model: model) {}, width: 393, height: 1200)
        XCTAssertNotNil(hosting.element("slides.insert", in: window))
        for tool in SlideRibbon.insertGrid {
            let tile = try XCTUnwrap(hosting.element("slides.insert." + tool.rawValue, in: window), tool.rawValue)
            XCTAssertFalse((tile.accessibilityLabel ?? "").isEmpty)
            XCTAssertGreaterThanOrEqual(tile.accessibilityFrame.height, 88)
        }
    }

    /// Every insert closes the + grid: Text Box (insertText), Slide Number (a one-shot run), Chart (a form hand-off)
    /// and Picture (an importer hand-off).
    func testAnInsertFromTheGridClosesIt() async throws {
        for tool in [SlideRibbon.Tool.textBox, .slideNumber, .chart, .picture] {
            let model = try await hosting.model()
            var closed = 0
            let window = hosting.host(SlidesInsertGrid(model: model) { closed += 1 }, width: 393, height: 1200)
            let tile = try XCTUnwrap(hosting.element("slides.insert." + tool.rawValue, in: window), tool.rawValue)
            XCTAssertFalse(tile.accessibilityTraits.contains(.notEnabled), "\(tool) enabled")
            XCTAssertTrue(tile.accessibilityActivate(), tool.rawValue)
            let ran = try await wait(window) { closed > 0 }
            XCTAssertTrue(ran, "\(tool) closed the grid")
            XCTAssertEqual(closed, 1, "\(tool) closed it once")
        }
    }
}
