import UIKit
import XCTest
@testable import Senko

/// Ask Senko in Images, the pure parts (plan 2026-10-19 Task 2): the shared prompt texts word for word, the first message
/// and the fill geometry. Android twin: images/ask/ImagesAskTest.kt.
final class ImagesAskTests: XCTestCase {
    private func prompts() throws -> DeckValue { try SlidesSharedCases.json("shared/images/agent-prompts.json") }
    private func fillCases() throws -> [DeckValue] { try SlidesSharedCases.json("shared/images/ask-fill-cases.json")["cases"].array }
    private func keys(_ value: DeckValue) -> Set<String> {
        if case .object(let object) = value { return Set(object.keys.filter { !$0.hasPrefix("_") }) }
        return []
    }
    private func ints(_ value: DeckValue) -> [Int] { value.array.map { Int($0.number) } }

    func testLookMeasuresAsTheSharedCases() throws {
        for test in try SlidesSharedCases.json("shared/images/look-cases.json")["cases"].array {
            let bytes = test["pixels"].array.flatMap { ints($0).map { UInt8($0) } }
            let measured = bytes.withUnsafeBytes { ImagesLook.measure($0) }
            guard case .object(let expected) = test["expected"] else { return XCTFail(test["name"].text) }
            XCTAssertEqual(measured, expected.mapValues { Int($0.number) }, test["name"].text)
        }
    }

    func testLookIsASmallJPEGOnWhite() throws {
        // 2,048 x 512: the left half red, the right half see-through.
        var rgba = Data(count: 2048 * 512 * 4)
        for y in 0..<512 {
            for x in 0..<1024 { rgba.replaceSubrange((y * 2048 + x) * 4..<(y * 2048 + x) * 4 + 4, with: [200, 30, 30, 255]) }
        }
        let look = try XCTUnwrap(ImagesLook.render(rgba: rgba, width: 2048, height: 512))
        XCTAssertTrue(look.jpeg.starts(with: [0xFF, 0xD8, 0xFF]))
        XCTAssertEqual(ImagesAskRaster.size(look.jpeg).map { "\($0.0)x\($0.1)" }, "1024x256")
        XCTAssertEqual(look.measurements["transparent"], .number(50))
        XCTAssertEqual(look.measurements["red"], .number(200))
        let image = try XCTUnwrap(UIImage(data: look.jpeg)?.cgImage)
        var corner = [UInt8](repeating: 0, count: 4)
        let context = CGContext(data: &corner, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        context?.draw(image, in: CGRect(x: -1000, y: -100, width: 1024, height: 256))
        XCTAssertGreaterThan(corner[1], 245, "see-through parts are white, not black")
        XCTAssertNil(ImagesLook.render(rgba: Data(), width: 0, height: 0))
    }

    func testTheCanvasKeepsThePhotoAboveASheet() {
        typealias Tools = ImagesCanvasTools
        XCTAssertEqual(Tools.band(0, covered: 0, height: 500), 0)
        XCTAssertEqual(Tools.band(68, covered: 0, height: 500), 68)
        XCTAssertEqual(Tools.band(68, covered: 200, height: 500), 216, "the sheet covers the toolbar's band too")
        XCTAssertEqual(Tools.band(0, covered: 480, height: 500), 500 - Tools.leastShown, "a tall sheet still leaves a small picture")
        let canvas = CGSize(width: 360, height: 500), image = CGSize(width: 1000, height: 2000), band = Tools.band(0, covered: 200, height: 500)
        let fit = Tools.fit(canvas: canvas, image: image, band: band)
        let centre = canvas.height / 2 + Tools.lift(band: band)
        XCTAssertEqual(centre + image.height * fit / 2, 300 - 16, accuracy: 0.01, "the picture ends above the sheet")
        XCTAssertEqual(centre - image.height * fit / 2, 16, accuracy: 0.01, "and is centred in what is left")
    }

    func testPromptsMatchSharedJSON() throws {
        let f = try prompts()
        XCTAssertEqual(keys(f), ["askSystemPrompt", "askTool", "pictureTool", "askFirstMessage", "notes", "refusals"])
        XCTAssertEqual(f["askSystemPrompt"].text, ImagesAsk.systemPrompt)
        XCTAssertEqual(f["askTool"]["name"].text, ImagesAsk.toolName)
        XCTAssertEqual(f["pictureTool"]["name"].text, ImagesAsk.pictureToolName)
        for (key, tool) in [("askTool", ImagesAsk.tool), ("pictureTool", ImagesAsk.pictureTool)] {
            let spec = f[key]
            XCTAssertEqual(spec["name"].text, tool.name, key)
            XCTAssertEqual(spec["description"].text, tool.description, key)
            let parameters = spec["parameters"].array
            XCTAssertEqual(parameters.map { $0["name"].text }, tool.propertyOrdering, "\(key): the parameters, in order")
            XCTAssertEqual(Set(parameters.map { $0["name"].text }), Set(tool.parameters.keys), key)
            for parameter in parameters {
                let mine = try XCTUnwrap(tool.parameters[parameter["name"].text])
                XCTAssertEqual(parameter["type"].text, mine.type.rawValue, parameter["name"].text)
                XCTAssertEqual(parameter["description"].text, mine.description, parameter["name"].text)
                XCTAssertEqual(parameter["enum"] == .null ? nil : parameter["enum"].array.map(\.text), mine.enumValues, parameter["name"].text)
            }
            XCTAssertEqual(spec["required"].array.map(\.text), tool.required, key)
        }
        let message: [String: String] = [
            "image": ImagesAsk.imageLine, "layers": ImagesAsk.layersLine, "layerItem": ImagesAsk.layerItem,
            "layerHidden": ImagesAsk.layerHidden, "layerLocked": ImagesAsk.layerLocked, "layerSeparator": ImagesAsk.layerSeparator,
            "layerMore": ImagesAsk.layerMore, "active": ImagesAsk.activeLine, "selection": ImagesAsk.selectionLine, "crop": ImagesAsk.cropLine,
            "request": ImagesAsk.requestLine,
        ]
        XCTAssertEqual(keys(f["askFirstMessage"]), Set(message.keys))
        for (key, mine) in message { XCTAssertEqual(f["askFirstMessage"][key].text, mine, key) }
        let notes: [String: String] = ["outlineCut": ImagesAsk.Note.outlineCut, "commandsCut": ImagesAsk.Note.commandsCut,
                                       "commandNames": ImagesAsk.Note.commandNames, "unseen": ImagesAsk.Note.unseen]
        XCTAssertEqual(keys(f["notes"]), Set(notes.keys))
        for (key, mine) in notes { XCTAssertEqual(f["notes"][key].text, mine, key) }
        let refusals: [String: String] = [
            "unknownTool": ImagesAsk.Refusal.unknownTool, "badCommands": ImagesAsk.Refusal.badCommands,
            "notAllowed": ImagesAsk.Refusal.notAllowed, "staleRetry": ImagesAsk.Refusal.staleRetry,
            "staleStop": ImagesAsk.Refusal.staleStop, "badPrompt": ImagesAsk.Refusal.badPrompt,
            "noSelection": ImagesAsk.Refusal.noSelection, "imageUnavailable": ImagesAsk.Refusal.imageUnavailable,
            "imageFailed": ImagesAsk.Refusal.imageFailed,
        ]
        XCTAssertEqual(keys(f["refusals"]), Set(refusals.keys))
        for (key, mine) in refusals { XCTAssertEqual(f["refusals"][key].text, mine, key) }
        XCTAssertEqual(ImagesAsk.maxTurns, 8)
        XCTAssertEqual(ImagesAsk.readCap, 24_000)
    }

    /// A group (Sky active inside it, a hidden position-locked adjustment), a text layer and the locked Background.
    private func document(name: String = "Tree", layers: String? = nil, selection: String = "[2,3,4,5]") throws -> ImagesDocument {
        let tree = layers ?? """
        [{"id":5,"name":"Group 1","kind":"Group","visible":true,"opacity":1,"blend":"Pass Through","hasMask":false,"selected":false,
          "children":[
           {"id":3,"name":"Sky","kind":"Pixel","visible":true,"opacity":0.6,"blend":"Multiply","hasMask":true,"selected":true},
           {"id":4,"name":"Tone","kind":"Adjustment","visible":false,"opacity":1,"blend":"Normal","hasMask":false,"selected":false,
            "locks":{"all":false,"position":true,"pixels":false,"transparency":false}}]},
         {"id":2,"name":"Logo","kind":"Type","visible":true,"opacity":1,"blend":"Screen","hasMask":false,"selected":false},
         {"id":1,"name":"Background","kind":"Pixel","visible":true,"opacity":1,"blend":"Normal","hasMask":false,"selected":false,
          "locks":{"all":false,"position":true,"pixels":false,"transparency":true}}]
        """
        let nameJSON = String(decoding: try JSONEncoder().encode(name), as: UTF8.self)
        let json = """
        {"name":\(nameJSON),"width":1200,"height":800,"mode":"RGB","depth":8,"activeLayer":3,"canUndo":false,"canRedo":false,
         "history":["New"],"hasSelection":true,"selectionBounds":\(selection),"revision":4,"warnings":[],"layers":\(tree)}
        """
        return try JSONDecoder().decode(ImagesDocument.self, from: Data(json.utf8))
    }

    func testFirstMessageListsLayersAndSelection() throws {
        let doc = try document()
        let layers = "Layers (top first): Group 1 (Group, id 5); Sky (Pixel, id 3); Tone (Adjustment, id 4, hidden, locked); "
            + "Logo (Type, id 2); Background (Pixel, id 1, locked)\n"
        XCTAssertEqual(ImagesAsk.firstMessage(document: doc, request: "Make the sky warmer", selection: true),
                       "Image: Tree, 1200x800 px\n" + layers + "Active layer: Sky (Pixel, id 3)\n"
                       + "Selection: 4x5 px at x 2, y 3\n\nRequest: Make the sky warmer")
        XCTAssertEqual(ImagesAsk.firstMessage(document: doc, request: "Make the sky warmer", selection: false),
                       "Image: Tree, 1200x800 px\n" + layers + "Active layer: Sky (Pixel, id 3)\n\nRequest: Make the sky warmer",
                       "the chip removed: no selection, though the image has one")
        // Braces in a name or the request are never filled.
        let braces = try document(name: "Q3 {width}")
        let text = ImagesAsk.firstMessage(document: braces, request: "Pon {layers} aquí 👍", selection: false)
        XCTAssertTrue(text.hasPrefix("Image: Q3 {width}, 1200x800 px\n"), text)
        XCTAssertTrue(text.hasSuffix("\nRequest: Pon {layers} aquí 👍"), text)
        // The image name is cut like a layer name: whole code points, never half a surrogate pair, then "…".
        let long = try document(name: String(repeating: "a", count: 99) + "😀😀")
        XCTAssertTrue(ImagesAsk.firstMessage(document: long, request: "x", selection: false)
            .hasPrefix("Image: " + String(repeating: "a", count: 99) + "…, 1200x800 px\n"))
    }

    func testFirstMessageCapsTheLayerList() throws {
        let rows = (0..<45).map { i in
            "{\"id\":\(100 + i),\"name\":\"Layer \(i)\",\"kind\":\"Pixel\",\"visible\":true,\"opacity\":1,\"blend\":\"Normal\",\"hasMask\":false,\"selected\":false}"
        }
        let doc = try document(layers: "[" + rows.joined(separator: ",") + "]")
        let text = ImagesAsk.firstMessage(document: doc, request: "x", selection: true)
        XCTAssertTrue(text.contains("; Layer 29 (Pixel, id 129); +15 more\n"), text)
        XCTAssertFalse(text.contains("Layer 30 "))
        XCTAssertFalse(text.contains("Active layer:"), "id 3 is not a layer here")
        let long = try document(layers: "[{\"id\":1,\"name\":\"" + String(repeating: "a", count: 300)
            + "\",\"kind\":\"Pixel\",\"visible\":true,\"opacity\":1,\"blend\":\"Normal\",\"hasMask\":false,\"selected\":false}]")
        XCTAssertTrue(ImagesAsk.firstMessage(document: long, request: "x", selection: false)
            .contains(String(repeating: "a", count: 100) + "… (Pixel, id 1)"), "a long name is cut to 100 units")
    }

    func testFillPlanMatchesSharedCases() throws {
        let cases = try fillCases()
        XCTAssertGreaterThanOrEqual(cases.count, 12)
        for c in cases {
            let canvas = ints(c["canvas"])
            let plan = ImagesAsk.fillPlan(canvas: (canvas[0], canvas[1]), selection: ints(c["selection"]))
            XCTAssertEqual(plan, ImagesAsk.FillPlan(rect: ints(c["rect"]), pad: ints(c["pad"]), size: c["size"].text,
                                                    feather: Int(c["feather"].number)), c["name"].text)
        }
    }

    func testFillPlanNeverShrinksSelection() throws {
        for c in try fillCases() {
            let canvas = ints(c["canvas"]), raw = ints(c["selection"])
            let plan = ImagesAsk.fillPlan(canvas: (canvas[0], canvas[1]), selection: raw)
            // The selection as the rules clamp it: inside the canvas and at least 1×1.
            let x0 = min(max(raw[0], 0), canvas[0] - 1), y0 = min(max(raw[1], 0), canvas[1] - 1)
            let s = [x0, y0, min(max(raw[2], x0 + 1), canvas[0]), min(max(raw[3], y0 + 1), canvas[1])]
            let r = plan.rect, name = c["name"].text
            XCTAssertLessThanOrEqual(r[0], s[0], name); XCTAssertLessThanOrEqual(r[1], s[1], name)
            XCTAssertGreaterThanOrEqual(r[0] + r[2], s[2], name); XCTAssertGreaterThanOrEqual(r[1] + r[3], s[3], name)
            XCTAssertGreaterThanOrEqual(r[0], 0, name); XCTAssertGreaterThanOrEqual(r[1], 0, name)
            XCTAssertLessThanOrEqual(r[0] + r[2], canvas[0], name); XCTAssertLessThanOrEqual(r[1] + r[3], canvas[1], name)
            // The padded crop has the chosen size's aspect, give or take the one pixel ceil adds.
            let size = plan.size.split(separator: "x").map { Double($0)! }
            let w = Double(r[2] + plan.pad[0] + plan.pad[2]), h = Double(r[3] + plan.pad[1] + plan.pad[3])
            XCTAssertEqual(w / h, size[0] / size[1], accuracy: 2 / min(w, h), name)
        }
    }

    /// The engine's selectionBounds is [x, y, width, height]; fillPlan takes [x0, y0, x1, y1].
    func testFillSelectionConvertsTheEngineBox() throws {
        XCTAssertEqual(ImagesAsk.fillSelection(try document()), [2, 3, 6, 8])
        XCTAssertNil(ImagesAsk.fillSelection(try document(selection: "[2,3,0,5]")), "an empty width")
        XCTAssertNil(ImagesAsk.fillSelection(try document(selection: "[2,3,4,-1]")), "a negative height")
        XCTAssertNil(ImagesAsk.fillSelection(try document(selection: "null")), "no box")
    }
}
