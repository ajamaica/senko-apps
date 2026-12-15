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

    private struct Host: View {
        @Bindable var model: DeckModel
        @State var zoom: CGFloat = 1
        @State var pan: CGSize = .zero
        var body: some View { SlidesCanvasTools(model: model, zoom: $zoom, pan: $pan) }
    }

    func testTheControlsIdsLabelsAndState() async throws {
        let model = try await hosting.model()
        let window = hosting.host(Host(model: model), width: 400, height: 200)
        let select = try XCTUnwrap(hosting.element("slides.canvas.tool.select", in: window))
        XCTAssertEqual(select.accessibilityLabel, "Select")
        XCTAssertTrue(select.accessibilityTraits.contains(.selected))
        let draw = try XCTUnwrap(hosting.element("slides.canvas.tool.draw", in: window))
        XCTAssertEqual(draw.accessibilityLabel, "Draw")
        XCTAssertEqual(draw.accessibilityValue, "Pen", "Draw shows Pen until another tool is used")
        let zoom = try XCTUnwrap(hosting.element("slides.canvas.tool.zoom", in: window))
        XCTAssertEqual(zoom.accessibilityValue, "100%")
        XCTAssertGreaterThanOrEqual(select.accessibilityFrame.height, 44)
        model.touchTool = SlideCanvas.Tool.eraser.touchTool
        hosting.settle(window)
        let drawn = try XCTUnwrap(hosting.element("slides.canvas.tool.draw", in: window))
        XCTAssertEqual(drawn.accessibilityValue, "Eraser")
        XCTAssertTrue(drawn.accessibilityTraits.contains(.selected))
        XCTAssertFalse(try XCTUnwrap(hosting.element("slides.canvas.tool.select", in: window)).accessibilityTraits.contains(.selected))
    }

    /// Ruling (review I2): Select Multiple shows its state, is one tap away (a visible toggle), and a plain tap on Select
    /// ends it. Select's face changes while it is on.
    func testSelectMultipleShowsItsStateAndSelectEndsIt() async throws {
        let model = try await hosting.model()
        model.touchTool = SlideCanvas.Tool.pen.touchTool
        let window = hosting.host(Host(model: model), width: 400, height: 200)
        let multiple = try XCTUnwrap(hosting.element("slides.canvas.tool.select.multiple", in: window), "a visible toggle, no hold needed")
        XCTAssertEqual(multiple.accessibilityLabel, "Select Multiple")
        XCTAssertEqual(multiple.accessibilityValue, "Off")
        XCTAssertEqual(try XCTUnwrap(hosting.element("slides.canvas.tool.select", in: window)).accessibilityValue, "Off")
        XCTAssertGreaterThanOrEqual(multiple.accessibilityFrame.height, 44)
        XCTAssertTrue(multiple.accessibilityActivate())
        hosting.settle(window)
        XCTAssertTrue(model.multiselect)
        XCTAssertEqual(model.touchTool, SlideCanvas.Tool.select.touchTool, "turning it on chooses Select")
        let on = try XCTUnwrap(hosting.element("slides.canvas.tool.select.multiple", in: window))
        XCTAssertEqual(on.accessibilityValue, "On")
        XCTAssertTrue(on.accessibilityTraits.contains(.selected))
        let select = try XCTUnwrap(hosting.element("slides.canvas.tool.select", in: window))
        XCTAssertEqual(select.accessibilityValue, "On")
        XCTAssertTrue(select.accessibilityTraits.contains(.selected))
        XCTAssertNotEqual(SlidesCanvasWords.selectSymbol(multiple: true), SlidesCanvasWords.selectSymbol(multiple: false), "a distinct face")
        XCTAssertTrue(select.accessibilityActivate(), "a plain tap on Select")
        hosting.settle(window)
        XCTAssertFalse(model.multiselect, "a plain tap on Select ends Select Multiple")
        XCTAssertEqual(try XCTUnwrap(hosting.element("slides.canvas.tool.select.multiple", in: window)).accessibilityValue, "Off")
        // A draw tool chosen from Draw ▾ ends it too: nothing about Select is lit beside the draw tool.
        XCTAssertTrue(try XCTUnwrap(hosting.element("slides.canvas.tool.select.multiple", in: window)).accessibilityActivate())
        hosting.settle(window)
        XCTAssertTrue(model.multiselect)
        SlidesCanvasTools.choose(.highlighter, in: model)
        hosting.settle(window)
        XCTAssertFalse(model.multiselect, "choosing a draw tool ends Select Multiple")
        XCTAssertEqual(model.touchTool, SlideCanvas.Tool.highlighter.touchTool)
        let afterDraw = try XCTUnwrap(hosting.element("slides.canvas.tool.select.multiple", in: window))
        XCTAssertEqual(afterDraw.accessibilityValue, "Off")
        XCTAssertFalse(afterDraw.accessibilityTraits.contains(.selected))
        let selectAfterDraw = try XCTUnwrap(hosting.element("slides.canvas.tool.select", in: window))
        XCTAssertEqual(selectAfterDraw.accessibilityValue, "Off")
        XCTAssertFalse(selectAfterDraw.accessibilityTraits.contains(.selected))
        XCTAssertTrue(try XCTUnwrap(hosting.element("slides.canvas.tool.draw", in: window)).accessibilityTraits.contains(.selected))
    }

    func testTheZoomFaceShowsTheLevel() {
        XCTAssertEqual(SlidesCanvasWords.percent(1), "100%")
        XCTAssertEqual(SlidesCanvasWords.percent(1.25), "125%")
        XCTAssertEqual(SlidesCanvasWords.percent(0.1), "10%")
    }

    /// Review M1/M2: the fitted slide never sits under the control (or the path row under it) at zoom 1, on the canvas
    /// areas the phone actually lays out (measured on Senko Slides Phone S2, iPhone 18 Pro) and across a sweep of window
    /// sizes, with the control's real size at the default and the largest text size.
    func testTheFittedSlideKeepsClearOfTheControl() async throws {
        let model = try await hosting.model()
        let aspect: CGFloat = 16 / 9
        let control = Self.size(Host(model: model), .large)
        let bigControl = Self.size(Host(model: model), .accessibility5)
        let row = Self.size(SlidesPathRow(model: model), .large)
        let withRow = CGSize(width: max(control.width, row.width), height: control.height + 8 + row.height)
        XCTAssertGreaterThanOrEqual(control.height, 44)
        XCTAssertLessThan(bigControl.width, 402 - 24, "the control fits a phone at the largest text size: \(bigControl)")

        let portrait = CGSize(width: 402, height: 607.7)
        let landscape = CGSize(width: 582, height: 304)
        let landscapeBesideFormat = CGSize(width: 261.7, height: 304)
        XCTAssertEqual(DeckCanvas.toolsBand(area: portrait, aspect: aspect, tools: control), 0, "a phone in portrait keeps the whole width")
        XCTAssertEqual(DeckCanvas.slideFrame(area: portrait, aspect: aspect, tools: control).width, 370, accuracy: 0.5)
        XCTAssertEqual(DeckCanvas.toolsBand(area: CGSize(width: 1600, height: 600), aspect: aspect, tools: control), 0, "a wide window's side margin holds it")
        XCTAssertGreaterThan(DeckCanvas.toolsBand(area: landscape, aspect: aspect, tools: control), 0, "a phone in landscape makes room")

        var areas = [portrait, landscape, landscapeBesideFormat]
        for width in stride(from: 240.0, through: 1400, by: 37) {
            for height in stride(from: 200.0, through: 1000, by: 41) { areas.append(CGSize(width: width, height: height)) }
        }
        for tools in [control, bigControl, withRow] {
            for area in areas {
                let slide = DeckCanvas.slideFrame(area: area, aspect: aspect, tools: tools)
                let overlay = DeckCanvas.toolsFrame(area: area, tools: tools)
                XCTAssertFalse(slide.intersects(overlay), "\(area) with \(tools): slide \(slide) under \(overlay)")
                XCTAssertGreaterThanOrEqual(slide.minX, 15.9, "\(area)")
                XCTAssertLessThanOrEqual(slide.maxY, area.height - 15.9, "\(area)")
            }
        }
    }

    /// Review round 2: the path row's room is kept from the moment Freeform or Curve is chosen, so the slide settles then,
    /// not mid-path. A phone-landscape canvas (582 × 304, measured): the slide is placed lower and smaller with a path tool
    /// than with Select or Pen, before any point is drawn, and stays clear of the row's room.
    func testAPathToolKeepsTheRowsRoomBeforeThePathStarts() async throws {
        XCTAssertEqual(SlideCanvas.Tool.allCases.filter(DeckCanvas.reservesPathRow), [.freeform, .curve])
        let model = try await hosting.model()
        let window = hosting.host(DeckCanvas(model: model), width: 582, height: 304)
        func slideFrame() throws -> CGRect { try XCTUnwrap(hosting.element("slides.canvas.slide", in: window)).accessibilityFrame }
        func overlay() throws -> CGRect { try XCTUnwrap(hosting.element("slides.canvas.tools", in: window)).accessibilityFrame }
        let plain = try slideFrame()
        for tool in [SlideCanvas.Tool.freeform, .curve] {
            SlidesCanvasTools.choose(tool, in: model)
            hosting.settle(window)
            XCTAssertFalse(model.state["canvas"]["drawingFreeform"].flag, "no path started yet")
            let reserved = try slideFrame()
            XCTAssertGreaterThan(reserved.minY, plain.minY + 20, "\(tool): the slide makes room now: \(plain) → \(reserved)")
            XCTAssertLessThan(reserved.width, plain.width, "\(tool)")
            let rowHeight = Self.size(SlidesPathRow(model: model), .large).height
            XCTAssertGreaterThanOrEqual(reserved.minY, try overlay().maxY + 8 + rowHeight - 1, "\(tool): below the row's room")
        }
        SlidesCanvasTools.choose(.pen, in: model)
        hosting.settle(window)
        XCTAssertEqual(try slideFrame(), plain, "Pen keeps no room for the row")
    }

    private static func size<V: View>(_ view: V, _ typeSize: DynamicTypeSize) -> CGSize {
        let controller = UIHostingController(rootView: view.dynamicTypeSize(typeSize))
        return controller.sizeThatFits(in: CGSize(width: 1000, height: 1000))
    }

    func testEverySymbolExists() {
        for tool in SlideCanvas.Tool.allCases { XCTAssertNotNil(UIImage(systemName: SlidesCanvasWords.symbol(tool)), tool.rawValue) }
        for step in SlideCanvas.Zoom.allCases { XCTAssertNotNil(UIImage(systemName: SlidesCanvasWords.symbol(step)), step.rawValue) }
        for multiple in [false, true] { XCTAssertNotNil(UIImage(systemName: SlidesCanvasWords.selectSymbol(multiple: multiple))) }
        XCTAssertNotNil(UIImage(systemName: SlidesCanvasWords.multipleSymbol))
    }
}
