import CoreGraphics
import XCTest
@testable import Senko

/// SlideCanvas and SlideContextMenu against src/shared/decks/ui/canvas-cases.json (spec §5.1–5.2). Android twin: SlideCanvasTest.kt.
final class SlideCanvasTests: XCTestCase {
    private func json(_ path: String) throws -> DeckValue { try SlidesSharedCases.json(path) }
    private func cases() throws -> DeckValue { try json("shared/decks/ui/canvas-cases.json") }

    func testTheToolsMatchTheSharedCases() throws {
        let c = try cases()
        XCTAssertEqual(SlideCanvas.Tool.allCases.map(\.rawValue), c["tools"].array.map { $0["tool"].text })
        for entry in c["tools"].array {
            let tool = try XCTUnwrap(SlideCanvas.Tool(rawValue: entry["tool"].text))
            XCTAssertEqual(tool.touchTool, entry["touchTool"].text)
            XCTAssertEqual(tool.isDraw, entry["draw"].flag)
            XCTAssertEqual(tool.id, entry["id"].text)
        }
        XCTAssertEqual(SlideCanvas.drawTools.map(\.rawValue), c["drawTools"].array.map(\.text))
        for entry in c["fromTouchTool"].array {
            XCTAssertEqual(SlideCanvas.tool(touchTool: entry["touchTool"].text).rawValue, entry["tool"].text, entry["touchTool"].text)
        }
        for entry in c["drawFace"].array {
            let current = try XCTUnwrap(SlideCanvas.Tool(rawValue: entry["current"].text))
            let last = entry["last"] == .null ? nil : SlideCanvas.Tool(rawValue: entry["last"].text)
            XCTAssertEqual(SlideCanvas.drawFace(current: current, last: last).rawValue, entry["face"].text)
        }
        // Spec §5.1 / ruling 10: shapes and text boxes come from Insert; the control can't select Shape, Text or Pan.
        XCTAssertTrue(Set(SlideCanvas.Tool.allCases.map(\.touchTool)).isDisjoint(with: ["Shape", "Text", "Pan"]))
    }

    /// S4 critique #5: a near-zero selection (a picture on its way in) draws no handles; a line still does.
    func testANearZeroSelectionDrawsNoHandles() {
        let dot = (0..<8).map { CGPoint(x: 200 + CGFloat($0 % 3), y: 120 + CGFloat($0 % 2)) }
        XCTAssertFalse(SlideCanvas.drawsHandles(dot))
        XCTAssertTrue(SlideCanvas.drawsHandles([CGPoint(x: 10, y: 10), CGPoint(x: 10, y: 90)]), "a vertical line")
        XCTAssertTrue(SlideCanvas.drawsHandles([CGPoint(x: 0, y: 0), CGPoint(x: 16, y: 4)]))
        XCTAssertTrue(SlideCanvas.drawsHandles([]), "no handles: nothing to hide")
    }

    func testZoomStepsAndPinch() throws {
        let c = try cases()
        for entry in c["zoom"].array {
            let step = try XCTUnwrap(SlideCanvas.Zoom(rawValue: entry["step"].text))
            let from = entry["from"].number
            XCTAssertEqual(SlideCanvas.zoom(step, from: from), entry["to"].number, accuracy: 1e-9, "\(step) from \(from)")
            XCTAssertEqual(SlideCanvas.canZoom(step, from: from), entry["enabled"].flag, "\(step) from \(from) enabled")
        }
        for entry in c["pinch"].array {
            XCTAssertEqual(SlideCanvas.pinch(entry["start"].number, scale: entry["scale"].number), entry["to"].number, accuracy: 1e-9)
        }
        XCTAssertEqual(SlideCanvas.Zoom.zoomIn.id, "slides.canvas.tool.zoom.in")
    }

    /// Review Focus 4 (S4 carry; ruling 16): a pinch keeps the point under the fingers still, with the clamped zoom.
    func testAPinchKeepsItsFocalPoint() throws {
        for entry in try cases()["focalPinch"].array {
            let to = SlideCanvas.pinch(entry["start"].number, scale: entry["scale"].number)
            let shift = SlideCanvas.focalShift(entry["offset"].array[0].number, entry["offset"].array[1].number, from: entry["start"].number, to: to)
            XCTAssertEqual(shift.dx, entry["shift"].array[0].number, accuracy: 1e-9, entry["name"].text)
            XCTAssertEqual(shift.dy, entry["shift"].array[1].number, accuracy: 1e-9, entry["name"].text)
        }
    }

    /// An item as the cases write it: "cut", or "arrange:front,forward,…".
    private func written(_ item: SlideContextMenu.Item) -> String {
        item.children.isEmpty ? item.action.rawValue : item.action.rawValue + ":" + item.children.map(\.rawValue).joined(separator: ",")
    }
    private func written(_ value: DeckValue) -> String {
        if case .object(let nested) = value, let first = nested.first { return first.key + ":" + first.value.array.map(\.text).joined(separator: ",") }
        return value.text
    }

    func testTheMenuPerSelectionKind() throws {
        for entry in try cases()["menu"].array {
            let kind = try XCTUnwrap(SlideSelectionFormat.Kind(rawValue: entry["kind"].text), entry["name"].text)
            XCTAssertEqual(SlideContextMenu.items(kind: kind, onObject: entry["onObject"].flag).map(written), entry["items"].array.map(written), entry["name"].text)
        }
        XCTAssertEqual(SlideContextMenu.Action.allCases.map(\.id), ["cut", "copy", "paste", "duplicate", "delete", "arrange", "front", "forward", "backward", "back", "group", "ungroup", "edittext", "alttext", "asksenko"].map { "slides.menu." + $0 })
        for kind in [SlideSelectionFormat.Kind.shape, .picture, .mixed] {
            for item in SlideContextMenu.items(kind: kind, onObject: true) where item.action != .arrange { XCTAssertTrue(item.children.isEmpty, "\(item.action)") }
        }
    }

    func testEveryMenuCommandIsInTheCatalog() throws {
        let commands = try cases()["commands"]
        let catalog = Set(try json("shared/core/decks/engine/controls.json")["controls"].array.map { $0["id"].text })
        for action in SlideContextMenu.Action.allCases {
            XCTAssertEqual(action.command ?? "", commands[action.rawValue].text, action.rawValue)
            if let command = action.command { XCTAssertTrue(catalog.contains(command), "\(action) runs \(command)") }
        }
    }

    /// With two or more objects selected a press inside one of them keeps the selection; the engine decides every other press.
    func testWhichPressesKeepTheSelection() throws {
        let cases = try cases()["keepsSelection"].array
        XCTAssertEqual(cases.count, 7)
        for entry in cases {
            let press = CGPoint(x: entry["press"].array[0].number, y: entry["press"].array[1].number)
            XCTAssertEqual(SlideContextMenu.keepsSelection(press: press, selection: entry["selection"].array), entry["keeps"].flag, entry["name"].text)
        }
    }

    /// The finger trail (DeckCanvas) is drawn only for the ink tools, which get no engine preview; a Select drag shows the
    /// engine preview, with no trail.
    func testOnlyTheInkToolsDrawTheFingerTrail() {
        for tool in ["Pen", "Highlighter", "Eraser"] { XCTAssertTrue(DeckModel.drawsTrail(tool), tool) }
        for tool in ["Select", "Shape", "Text", "Scribble", "Freeform", "Curve", "Pan"] { XCTAssertFalse(DeckModel.drawsTrail(tool), tool) }
        for tool in SlideCanvas.Tool.allCases { XCTAssertEqual(DeckModel.drawsTrail(tool.touchTool), [.pen, .highlighter, .eraser].contains(tool), tool.rawValue) }
    }
}

/// `DeckModel.selectAt` (S3 plan ruling 25): the context-menu press is the engine's own Select-tool tap.
@MainActor
final class SlideSelectAtTests: XCTestCase {
    private var hosting: SlidesHosting!

    override func setUp() async throws {
        try requireEnglishStrings()
        hosting = SlidesHosting()
        try await hosting.waitForScene()
    }

    override func tearDown() async throws { await hosting.tearDown() }

    func testSelectAtSendsSelectToolOpsAndDoesNotBeginText() async throws {
        let model = try await hosting.model(textBox: true)
        model.touchTool = "Pen"
        model.multiselect = true
        let ops = model.gestureOps([CGPoint(x: 3, y: 4)], tolerance: 6, complete: true, forceSelect: true)
        XCTAssertEqual(ops.map { $0["kind"].text }, ["tool", "pointer", "pointer", "pointer"])
        XCTAssertEqual(ops[0]["tool"]["kind"].text, "select")
        XCTAssertEqual(ops.dropFirst().map { $0["event"]["kind"].text }, ["down", "drag", "up"])
        XCTAssertTrue(ops.dropFirst().allSatisfy { !$0["event"]["mods"]["shift"].flag }, "multiselect is off")

        // Against the engine: a press on empty area clears the selection, a press on the text box selects it without editing it.
        await model.selectAt(CGPoint(x: 1, y: 1), tolerance: 4)
        XCTAssertNil(model.error)
        XCTAssertEqual(model.selectionFormat.kind, .none)
        let box = model.state["slide"]["shapes"].array.last!["box"].array.map(\.number)
        await model.selectAt(CGPoint(x: box[0] + box[2] / 2, y: box[1] + box[3] / 2), tolerance: 4)
        XCTAssertNil(model.error)
        XCTAssertEqual(model.selectionFormat.kind, .text, "the engine's own tap puts a text box under a caret")
        XCTAssertEqual(model.textDraft, .null, "beginText was not run")
        XCTAssertEqual(model.touchTool, "Pen", "the tool is left alone")
    }
}
