import XCTest
@testable import Senko

@MainActor
final class CanvasPencilTests: XCTestCase {
    func testPressureKeepsLightStrokesVisibleAndFirmOnesFull() {
        let style = { CanvasStylus(force: $0, maximum: 4, altitude: .pi / 2, azimuth: 0) }
        XCTAssertEqual(style(0).pressure, 0.25, accuracy: 0.001)
        XCTAssertEqual(style(2).pressure, 1, accuracy: 0.001)
        XCTAssertEqual(style(4).pressure, 1, accuracy: 0.001)
        XCTAssertEqual(CanvasStylus(force: 0, maximum: 0, altitude: 1, azimuth: 0).pressure, 1, "no force sensor")
    }

    func testTiltLeansAlongTheAzimuth() {
        let upright = CanvasStylus(force: 1, maximum: 4, altitude: .pi / 2, azimuth: 0)
        XCTAssertEqual(upright.tiltX, 0, accuracy: 0.01)
        let right = CanvasStylus(force: 1, maximum: 4, altitude: .pi / 4, azimuth: 0)
        XCTAssertEqual(right.tiltX, 45, accuracy: 0.01)
        XCTAssertEqual(right.tiltY, 0, accuracy: 0.01)
        let down = CanvasStylus(force: 1, maximum: 4, altitude: .pi / 4, azimuth: .pi / 2)
        XCTAssertEqual(down.tiltY, 45, accuracy: 0.01)
        XCTAssertEqual(CanvasStylus(force: 1, maximum: 4, altitude: 0, azimuth: 0).tiltX, 90, accuracy: 1, "flat: finite")
    }

    func testPenStrokesAreOneInkOpWithTheirPressure() throws {
        let model = DeckModel()
        let points = (0..<500).map { CGPoint(x: Double($0), y: 0) }
        XCTAssertNil(model.inkOps(points, pressures: [], tolerance: 4), "Select is a gesture")
        model.touchTool = "Eraser"
        XCTAssertNil(model.inkOps(points, pressures: [], tolerance: 4), "the eraser stays a gesture")
        model.touchTool = "Pen"
        let ops = try XCTUnwrap(model.inkOps(points, pressures: Array(repeating: 0.5, count: 500), tolerance: 4))
        XCTAssertEqual(ops.map { $0["kind"].text }, ["tool", "ink"])
        XCTAssertEqual(ops[1]["points"].array.count, 500)
        XCTAssertEqual(ops[1]["points"].array[3].array.map(\.number), [3, 0, 0.5])
        let finger = try XCTUnwrap(model.inkOps(points, pressures: [], tolerance: 4))
        XCTAssertEqual(finger[1]["points"].array[3].array.count, 2)
        let long = Array(repeating: CGPoint.zero, count: DeckCanvas.maxStrokePoints + 1)
        XCTAssertEqual(try XCTUnwrap(model.inkOps(long, pressures: [], tolerance: 4))[1]["points"].array.count, DeckCanvas.maxStrokePoints)
    }

    func testSettingsActionsMapToTheCanvas() {
        XCTAssertEqual(CanvasPencilAction(preferred: .switchEraser), .eraser)
        XCTAssertEqual(CanvasPencilAction(preferred: .switchPrevious), .previousTool)
        XCTAssertEqual(CanvasPencilAction(preferred: .showColorPalette), .palette)
        XCTAssertEqual(CanvasPencilAction(preferred: .showInkAttributes), .palette)
        XCTAssertEqual(CanvasPencilAction(preferred: .showContextualPalette), .palette)
        XCTAssertNil(CanvasPencilAction(preferred: .ignore))
        XCTAssertNil(CanvasPencilAction(preferred: .runSystemShortcut))
    }

    func testASqueezeDuringAStrokeChangesNothing() {
        let input = CanvasPencilInput()
        var actions: [CanvasPencilAction] = []
        input.onAction = { actions.append($0) }
        input.isDrawing = { true }
        input.perform(.switchEraser)
        XCTAssertEqual(actions, [])
        input.isDrawing = { false }
        input.perform(.switchEraser)
        XCTAssertEqual(actions, [.eraser])
    }

    func testHoverIsThePencilsOnly() {
        let point = CGPoint(x: 4, y: 8)
        XCTAssertEqual(CanvasHover.location(state: .changed, zOffset: 0.3, at: point, preview: true), point)
        XCTAssertNil(CanvasHover.location(state: .changed, zOffset: 0, at: point, preview: true), "a pointer")
        XCTAssertNil(CanvasHover.location(state: .ended, zOffset: 0.3, at: point, preview: true))
        XCTAssertNil(CanvasHover.location(state: .changed, zOffset: 0.3, at: point, preview: false), "preview off in Settings")
    }

    func testAFingerPansWhileOnlyThePencilDraws() {
        typealias View = SlidesCanvasInputView
        XCTAssertTrue(View.fingerPans(pencilOnly: true, drawing: true))
        XCTAssertFalse(View.fingerPans(pencilOnly: true, drawing: false), "Select, Shape and Text keep their fingers")
        XCTAssertFalse(View.fingerPans(pencilOnly: false, drawing: true))
        XCTAssertEqual(View.start(tracking: nil, new: .direct, sameTypeDown: 1, fingerPans: true), .ignore)
        XCTAssertEqual(View.start(tracking: nil, new: .pencil, sameTypeDown: 1, fingerPans: true), .track)
        XCTAssertEqual(View.start(tracking: nil, new: .indirectPointer, sameTypeDown: 1, fingerPans: true), .track)
    }

    func testOneFingerPansOnlyWhileItCantDraw() {
        let view = SlidesCanvasInputView(frame: .zero)
        view.pencilOnly = { true }
        view.drawing = true
        _ = view.gestureRecognizer(view.panRecognizer, shouldReceive: UITouch())
        XCTAssertEqual(view.panRecognizer.minimumNumberOfTouches, 1)
        view.drawing = false
        XCTAssertTrue(view.gestureRecognizer(view.panRecognizer, shouldReceive: UITouch()))
        XCTAssertEqual(view.panRecognizer.minimumNumberOfTouches, 2)
    }

    func testSlidesEraserSwitchGoesBackToItsTool() {
        let model = DeckModel()
        model.touchTool = "Highlighter"
        model.multiselect = true
        model.pencil(.eraser)
        XCTAssertEqual(model.touchTool, "Eraser")
        XCTAssertFalse(model.multiselect)
        model.pencil(.eraser)
        XCTAssertEqual(model.touchTool, "Highlighter")
    }

    func testSlidesPreviousToolSwapsAndThePaletteOpens() {
        let model = DeckModel()
        model.pencil(.previousTool)
        XCTAssertEqual(model.touchTool, "Pen", "nothing before Select: the pen")
        model.pencil(.previousTool)
        XCTAssertEqual(model.touchTool, "Select")
        model.pencil(.palette)
        XCTAssertTrue(model.showsPencilTools)
    }

    func testCloseSamplesAddNothingAndAStrokeStops() {
        var points = [CGPoint.zero]
        XCTAssertFalse(DeckCanvas.add(CGPoint(x: 0.5, y: 0), to: &points))
        XCTAssertTrue(DeckCanvas.add(CGPoint(x: 2, y: 0), to: &points))
        XCTAssertEqual(points.count, 2)
        points = Array(repeating: .zero, count: DeckCanvas.maxStrokePoints - 2)
        XCTAssertTrue(DeckCanvas.add(CGPoint(x: 9, y: 9), to: &points))
        XCTAssertFalse(DeckCanvas.add(CGPoint(x: 18, y: 9), to: &points), "the last place is the lift's")
    }
}
