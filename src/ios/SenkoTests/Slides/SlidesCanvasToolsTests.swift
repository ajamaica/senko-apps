import SwiftUI
import UIKit
import XCTest
@testable import Senko

/// The canvas control (spec §5.1). Insert's shapes (S2 carry: drawPreset) are pinned in SlidesS3CarryTests. Android twin:
/// SlidesFlowTest's canvas-tool tests.
@MainActor
final class SlidesCanvasToolsTests: XCTestCase {
    private var hosting: SlidesHosting!

    override func setUp() async throws {
        try requireEnglishStrings()
        hosting = SlidesHosting()
        try await hosting.waitForScene()
    }

    override func tearDown() async throws { await hosting.tearDown() }

    func testTheControlsIdsLabelsAndState() async throws {
        let model = try await hosting.model()
        let window = hosting.host(SlidesCanvasTools(model: model), width: 400, height: 200)
        XCTAssertEqual(hosting.ids(in: window).filter { $0.hasPrefix("slides.canvas.tool.") }.sorted(),
                       ["slides.canvas.tool.draw", "slides.canvas.tool.select.multiple"], "Select Multiple and Draw only")
        let draw = try XCTUnwrap(hosting.element("slides.canvas.tool.draw", in: window))
        XCTAssertEqual(draw.accessibilityLabel, "Draw")
        XCTAssertEqual(draw.accessibilityValue, "Pen", "Draw shows Pen until another tool is used")
        XCTAssertGreaterThanOrEqual(draw.accessibilityFrame.height, 44)
        XCTAssertFalse(draw.accessibilityTraits.contains(.selected))
        model.touchTool = SlideCanvas.Tool.eraser.touchTool
        hosting.settle(window)
        let drawn = try XCTUnwrap(hosting.element("slides.canvas.tool.draw", in: window))
        XCTAssertEqual(drawn.accessibilityValue, "Eraser")
        XCTAssertTrue(drawn.accessibilityTraits.contains(.selected))
    }

    /// The Pencil's palette is Draw ▾'s list: Select heads it while a draw tool is on, and goes back to selecting.
    func testSelectIsTheWayBackFromDrawing() async throws {
        let model = try await hosting.model()
        let window = hosting.host(SlidesCanvasTools(model: model), width: 400, height: 600)
        func items() -> Set<String> { hosting.ids(in: window).filter { $0.hasPrefix("slides.canvas.pencil.") } }
        func open() async throws {
            model.showsPencilTools = true
            for _ in 0..<60 where items().isEmpty {
                hosting.settle(window, turns: 1)
                try await Task.sleep(for: .milliseconds(20))
            }
        }
        try await open()
        XCTAssertEqual(items().count, SlideCanvas.drawTools.count)
        XCTAssertFalse(items().contains("slides.canvas.pencil.select"), "nothing to go back from")
        model.touchTool = SlideCanvas.Tool.pen.touchTool
        hosting.settle(window)
        let select = try XCTUnwrap(hosting.element("slides.canvas.pencil.select", in: window))
        XCTAssertTrue(select.accessibilityActivate())
        XCTAssertEqual(model.touchTool, SlideCanvas.Tool.select.touchTool)
        XCTAssertFalse(model.showsPencilTools)
    }

    /// Ruling (review I2): Select Multiple shows its state and is one tap away; choosing it goes back to Select, and a
    /// draw tool ends it.
    func testSelectMultipleShowsItsStateAndADrawToolEndsIt() async throws {
        let model = try await hosting.model()
        model.touchTool = SlideCanvas.Tool.pen.touchTool
        let window = hosting.host(SlidesCanvasTools(model: model), width: 400, height: 200)
        func multiple() throws -> NSObject { try XCTUnwrap(hosting.element("slides.canvas.tool.select.multiple", in: window)) }
        XCTAssertEqual(try multiple().accessibilityLabel, "Select Multiple")
        XCTAssertEqual(try multiple().accessibilityValue, "Off")
        XCTAssertGreaterThanOrEqual(try multiple().accessibilityFrame.height, 44)
        XCTAssertTrue(try multiple().accessibilityActivate())
        hosting.settle(window)
        XCTAssertTrue(model.multiselect)
        XCTAssertEqual(model.touchTool, SlideCanvas.Tool.select.touchTool, "turning it on chooses Select")
        XCTAssertEqual(try multiple().accessibilityValue, "On")
        XCTAssertTrue(try multiple().accessibilityTraits.contains(.selected))
        SlidesCanvasTools.choose(.highlighter, in: model)
        hosting.settle(window)
        XCTAssertFalse(model.multiselect, "choosing a draw tool ends Select Multiple")
        XCTAssertEqual(model.touchTool, SlideCanvas.Tool.highlighter.touchTool)
        XCTAssertEqual(try multiple().accessibilityValue, "Off")
        XCTAssertFalse(try multiple().accessibilityTraits.contains(.selected))
        XCTAssertTrue(try XCTUnwrap(hosting.element("slides.canvas.tool.draw", in: window)).accessibilityTraits.contains(.selected))
    }

    /// No band is kept for the control: the slide is centred with its 16-pt margin in every canvas, and choosing a path
    /// tool doesn't move it.
    func testTheSlideKeepsTheWholeCanvas() async throws {
        let aspect: CGFloat = 16 / 9
        for area in [CGSize(width: 402, height: 607.7), CGSize(width: 582, height: 304), CGSize(width: 1000, height: 700)] {
            let slide = DeckCanvas.slideFrame(area: area, aspect: aspect)
            XCTAssertEqual(slide.midX, area.width / 2, accuracy: 0.01)
            XCTAssertEqual(slide.midY, area.height / 2, accuracy: 0.01)
            XCTAssertEqual(min(slide.minX, slide.minY), 16, accuracy: 0.01, "\(area)")
        }
        let model = try await hosting.model()
        let window = hosting.host(DeckCanvas(model: model), width: 582, height: 304)
        func frame() throws -> CGRect { try XCTUnwrap(hosting.element("slides.canvas.slide", in: window)).accessibilityFrame }
        let plain = try frame()
        SlidesCanvasTools.choose(.freeform, in: model)
        hosting.settle(window)
        XCTAssertEqual(try frame(), plain)
    }

    func testTheControlFitsAPhoneAtTheLargestText() async throws {
        let model = try await hosting.model()
        let size = Self.size(SlidesCanvasTools(model: model), .accessibility5)
        XCTAssertLessThan(size.width, 402 - 24, "\(size)")
        XCTAssertLessThan(Self.size(SlidesPathRow(model: model), .accessibility5, width: 402 - 24).width, 402 - 24 + 0.5)
    }

    private static func size<V: View>(_ view: V, _ typeSize: DynamicTypeSize, width: CGFloat = 1000) -> CGSize {
        let controller = UIHostingController(rootView: view.dynamicTypeSize(typeSize))
        return controller.sizeThatFits(in: CGSize(width: width, height: 1000))
    }

    func testEverySymbolExists() {
        for tool in SlideCanvas.Tool.allCases { XCTAssertNotNil(UIImage(systemName: SlidesCanvasWords.symbol(tool)), tool.rawValue) }
        XCTAssertNotNil(UIImage(systemName: SlidesCanvasWords.multipleSymbol))
    }
}
