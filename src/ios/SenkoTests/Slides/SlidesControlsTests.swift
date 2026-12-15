import SwiftUI
import UIKit
import XCTest
@testable import Senko

/// The Slides controls: the model's selection format from the engine, every tool drawn with its id, label and
/// declared width, the symbols and words, gallery placeholders and swatch ids. Android twin: SlidesControlsTest (Task 12).
@MainActor
final class SlidesControlsTests: XCTestCase {
    private var hosting: SlidesHosting!

    override func setUp() async throws {
        try requireEnglishStrings()
        hosting = SlidesHosting()
        try await hosting.waitForScene()
    }

    override func tearDown() async throws { await hosting.tearDown() }

    /// Plan ruling 7: `format.state` follows a selected (not edited) text box, and Bold through the ribbon's
    /// params turns it on. If this fails, the engine doesn't report a selected shape's runs: stop and report it.
    func testTheSelectionFormatFollowsTheEngine() async throws {
        let model = try await hosting.model(textBox: true)
        XCTAssertEqual(model.selectionFormat.kind, .shape)
        XCTAssertEqual(model.selectionFormat.context, .shape)
        XCTAssertNotNil(model.selectionFormat.font, "the theme font is reported")
        XCTAssertFalse(model.selectionFormat.bold)
        await model.command("format.bold", SlideRibbon.params(.bold, model.selectionFormat))
        XCTAssertNil(model.error)
        XCTAssertTrue(model.selectionFormat.bold)
        await model.command("format.bold", SlideRibbon.params(.bold, model.selectionFormat))
        XCTAssertFalse(model.selectionFormat.bold, "the toggle sends the state it sets")
        await model.command("edit.deselect")
        XCTAssertEqual(model.selectionFormat.kind, .none)
    }

    /// S4 critique #2 and #18: each of the engine's transitions has a glyph of its own, every glyph exists, and nothing on
    /// Animate is a sparkle (the Senko-mark rule). Android twin: SlidesGlyphsTest.
    func testTransitionsHaveTheirOwnGlyphsAndAnimateHasNoSparkle() {
        let engine = ["none", "morph", "fade", "push", "wipe", "split", "reveal", "cut", "randomBar", "shape", "uncover", "cover",
                      "flash", "fallOver", "drape", "curtains", "wind", "prestige", "fracture", "crush", "peelOff", "pageCurlDouble",
                      "airplane", "origami", "dissolve", "checker", "blinds", "clock", "ripple", "honeycomb", "glitter", "vortex",
                      "shred", "switch", "flip", "gallery", "cube", "doors", "box", "comb", "zoom", "random", "pan", "ferris",
                      "conveyor", "rotate", "window", "orbit", "flythrough"]
        let symbols = engine.map(SlidesTileArt.transitionSymbol)
        XCTAssertEqual(Set(symbols).count, engine.count, "one glyph per transition")
        XCTAssertEqual(Set(SlidesTileArt.transitionSymbols.keys), Set(engine))
        for (id, symbol) in zip(engine, symbols) { XCTAssertNotNil(UIImage(systemName: symbol), "\(id): \(symbol)") }
        let animate = ["entrance", "emphasis", "exit", "motionPath"].map(SlidesTileArt.animationClassSymbol) + [SlidesSymbols.tool(.animation)]
        for symbol in animate {
            XCTAssertNotNil(UIImage(systemName: symbol), symbol)
            XCTAssertFalse(symbol.contains("sparkle") || symbol.contains("wand") || symbol.contains("stars"), symbol)
        }
    }

    func testEverySymbolAndWordExists() {
        for tool in SlideRibbon.Tool.allCases {
            XCTAssertNotNil(UIImage(systemName: SlidesSymbols.tool(tool)), "\(tool): \(SlidesSymbols.tool(tool))")
            XCTAssertFalse(SlidesWords.tool(tool).name.isEmpty, "\(tool) name")
            XCTAssertFalse(SlidesWords.tool(tool).short.isEmpty, "\(tool) short label")
        }
        for item in SlideRibbon.arrangeItems {
            XCTAssertNotNil(UIImage(systemName: SlidesSymbols.arrange(item.id)), item.id)
            XCTAssertFalse(SlidesWords.arrange(item.id).isEmpty)
        }
        for tab in SlideRibbon.Tab.allCases { XCTAssertFalse(SlidesWords.tab(tab).isEmpty) }
        for tab in SlidesFormatTab.allCases { XCTAssertFalse(SlidesWords.phoneTab(tab).isEmpty) }
        XCTAssertEqual(SlidesWords.tab(.home), "Home")
        XCTAssertEqual(SlidesWords.tab(.slideShow), "Slide Show")
    }

    /// Every tool, as the ribbon draws it: its id, a label, and its declared width (the fields at least theirs).
    func testEveryToolIsDrawnWithItsIdLabelAndWidth() async throws {
        let model = try await hosting.model(textBox: true)
        let tools = SlideRibbon.Tool.allCases
        let window = hosting.host(VStack(alignment: .leading) {
            ScrollView { VStack(alignment: .leading, spacing: 4) { ForEach(tools, id: \.self) { SlidesToolView(model: model, tool: $0).fixedSize() } } }
        }, width: 600, height: 6000)
        for tool in tools {
            guard let item = hosting.element(tool.id, in: window) else { XCTFail("no \(tool.id)"); continue }
            XCTAssertFalse((item.accessibilityLabel ?? "").isEmpty, "\(tool.id) has a label")
            let drawn = item.accessibilityFrame.width
            if tool.action == .field {
                XCTAssertGreaterThanOrEqual(drawn, CGFloat(tool.width) - 0.5, "\(tool.id) at least its minimum")
            } else {
                XCTAssertEqual(drawn, CGFloat(tool.width), accuracy: 1, "\(tool.id) at its declared width")
            }
        }
        XCTAssertEqual(hosting.element(SlideRibbon.Tool.bold.id, in: window)?.accessibilityValue, "Off")
        XCTAssertEqual(hosting.element(SlideRibbon.Tool.size.id, in: window)?.accessibilityLabel, "Font Size")
    }

    /// Review Focus 4: a placeholder tile is labelled; an empty gallery says so.
    func testGalleryTilesAndTheEmptyState() throws {
        let catalog = try JSONDecoder().decode(DeckValue.self, from: Data(SlideGalleryTests.catalogJSON.utf8))
        let tiles = SlideGallery.tiles(.shapes, catalog: catalog)
        let window = hosting.host(VStack {
            SlidesGalleryGrid(tiles: tiles, owner: "slides.ribbon.shape", wide: true) { _ in }
            SlidesGalleryGrid(tiles: [], owner: "slides.ribbon.theme", wide: true) { _ in }
        }, width: 800)
        XCTAssertEqual(hosting.element("slides.ribbon.shape.mysteryShape", in: window)?.accessibilityLabel, "Mystery Shape")
        XCTAssertEqual(hosting.element("slides.ribbon.shape.rect", in: window)?.accessibilityLabel, "Rectangle")
        XCTAssertEqual(hosting.element("slides.ribbon.theme.empty", in: window)?.accessibilityLabel, "No items")
    }

    func testSwatchIdsAndTheCurrentFill() async throws {
        let model = try await hosting.model(textBox: true)
        let window = hosting.host(SlidesSwatchGrid(model: model, kind: .fill, owner: "slides.format.fill", current: "4472C4"), width: 400)
        for id in ["slides.format.fill.none", "slides.format.fill.4472C4", "slides.format.fill.custom"] {
            XCTAssertNotNil(hosting.element(id, in: window), id)
        }
        XCTAssertTrue(hosting.element("slides.format.fill.4472C4", in: window)?.accessibilityTraits.contains(.selected) ?? false)
        XCTAssertEqual(hosting.element("slides.format.fill.none", in: window)?.accessibilityLabel, "No Fill")
    }

    /// The + grid closes only after an insert that ran and succeeded: a field-less "Symbol" (the engine refuses an
    /// empty insert) fails and leaves the grid open; "Slide Number" succeeds and closes it. Android twin:
    /// SlidesFormatSheetTest.aFailedInsertLeavesTheGridOpen.
    func testAFailedInsertLeavesTheGridOpen() async throws {
        let model = try await hosting.model(textBox: true)
        let snapshot = try XCTUnwrap(model.snapshot)
        guard case .object(var catalog) = snapshot.catalog, case .array(var controls) = catalog["controls"] else { return XCTFail("catalog") }
        for (index, control) in controls.enumerated() where control["id"].text == "insert.symbol" {
            guard case .object(var fields) = control else { continue }
            fields["fields"] = .array([])
            fields["params"] = .object([:])
            controls[index] = .object(fields)
        }
        catalog["controls"] = .array(controls)
        model.snapshot = DeckSnapshot(projectID: snapshot.projectID, title: snapshot.title, state: snapshot.state, png: snapshot.png,
                                      commands: snapshot.commands, catalog: .object(catalog))
        var dismissed = 0
        var router = SlidesRouter()
        router.dismiss = { dismissed += 1 }
        let window = hosting.host(VStack {
            SlidesToolView(model: model, tool: .symbol, style: .grid, owner: "slides.insert")
            SlidesToolView(model: model, tool: .slideNumber, style: .grid, owner: "slides.insert")
        }.environment(\.slidesRouter, router), width: 393)
        func waitIdle() async throws {
            for _ in 0..<100 {
                try await Task.sleep(for: .milliseconds(50))
                hosting.settle(window, turns: 1)
                if !model.busy { break }
            }
        }
        XCTAssertTrue(try XCTUnwrap(hosting.element("slides.insert.symbol", in: window)).accessibilityActivate())
        try await waitIdle()
        XCTAssertNotNil(model.error, "the field-less Symbol insert fails")
        XCTAssertEqual(dismissed, 0, "a failed insert leaves the grid open")
        model.error = nil
        XCTAssertTrue(try XCTUnwrap(hosting.element("slides.insert.slidenumber", in: window)).accessibilityActivate())
        try await waitIdle()
        XCTAssertNil(model.error, "Slide Number inserts")
        XCTAssertEqual(dismissed, 1, "a successful insert closes the grid")
    }
}
