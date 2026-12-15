import XCTest
@testable import Senko

/// VideoCommandLabels mirrors src/shared/videos/ui/command-labels.json field for field (Android's twin is checked against
/// the same file), so both platforms label and control the curated commands alike.
final class VideoCommandLabelsTests: XCTestCase {
    private func object(_ value: DeckValue) -> [String: DeckValue] {
        if case .object(let map) = value { return map }
        return [:]
    }
    private func optionalNumber(_ value: DeckValue) -> Double? {
        if case .number(let number) = value { return number }
        return nil
    }
    private func optionalText(_ value: DeckValue) -> String? {
        if case .string(let text) = value { return text }
        return nil
    }

    func testTableMatchesSharedJSON() throws {
        let json = try SlidesSharedCases.json("shared/videos/ui/command-labels.json")
        let commands = object(json["commands"])
        XCTAssertFalse(commands.isEmpty)
        XCTAssertEqual(Set(commands.keys), Set(VideoCommandLabels.table.keys), "the same curated commands")
        for (id, body) in commands {
            guard let entry = VideoCommandLabels.table[id] else { continue }
            XCTAssertEqual(entry.titleText, body["title"].text, "\(id) title")
            XCTAssertEqual(entry.symbol, body["symbol"].text, "\(id) symbol")
            XCTAssertEqual(entry.icon, body["icon"].text, "\(id) icon")
            let params = object(body["params"])
            XCTAssertEqual(Set(params.keys), Set(entry.params.keys), "\(id) params")
            XCTAssertEqual(entry.order.count, entry.params.count, "\(id) order")
            for (name, spec) in params {
                guard let param = entry.params[name] else { continue }
                let at = "\(id).\(name)"
                XCTAssertEqual(param.labelText, spec["label"].text, "\(at) label")
                XCTAssertEqual(param.control.rawValue, spec["control"].text, "\(at) control")
                XCTAssertEqual(param.min, optionalNumber(spec["min"]), "\(at) min")
                XCTAssertEqual(param.max, optionalNumber(spec["max"]), "\(at) max")
                XCTAssertEqual(param.step, optionalNumber(spec["step"]), "\(at) step")
                XCTAssertEqual(param.unit, optionalText(spec["unit"]), "\(at) unit")
                XCTAssertEqual(param.choicesFrom, optionalText(spec["choicesFrom"]), "\(at) choicesFrom")
                XCTAssertEqual(param.bound, optionalText(spec["bound"]), "\(at) bound")
                let choices = object(spec["choices"]).mapValues(\.text)
                XCTAssertEqual(Dictionary(uniqueKeysWithValues: param.choiceList.map { ($0.value, $0.label) }), choices, "\(at) choices")
                XCTAssertEqual(param.choiceList.count, choices.count, "\(at) no duplicate choices")
            }
        }
    }

    /// The forms show parameters in the JSON's order: the key order of each `params` object.
    func testParamOrderMatchesSharedJSON() throws {
        var dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        while !FileManager.default.fileExists(atPath: dir.appendingPathComponent("src/shared/videos/ui/command-labels.json").path) {
            dir = dir.deletingLastPathComponent(); XCTAssertNotEqual(dir.path, "/"); if dir.path == "/" { return }
        }
        let text = try String(contentsOf: dir.appendingPathComponent("src/shared/videos/ui/command-labels.json"), encoding: .utf8)
        for (id, entry) in VideoCommandLabels.table {
            let start = try XCTUnwrap(text.range(of: "\"\(id)\": {"), id)
            let params = try XCTUnwrap(text.range(of: "\"params\": {", range: start.upperBound..<text.endIndex), id)
            XCTAssertEqual(Self.keys(of: text[text.index(before: params.upperBound)...]), entry.order, "\(id) order")
        }
    }

    /// The top-level keys of the JSON object that starts `text`, in order.
    private static func keys(of text: Substring) -> [String] {
        var keys: [String] = [], depth = 0, inString = false, escaped = false, current = "", pending: String?
        for character in text {
            if inString {
                if escaped { escaped = false; current.append(character) }
                else if character == "\\" { escaped = true }
                else if character == "\"" { inString = false; if depth == 1 { pending = current } }
                else { current.append(character) }
                continue
            }
            switch character {
            case "\"": inString = true; current = ""
            case ":": if depth == 1, let key = pending { keys.append(key) }; pending = nil
            case "{", "[": depth += 1; pending = nil
            case "}", "]": depth -= 1; pending = nil; if depth == 0 { return keys }
            case ",": pending = nil
            default: break
            }
        }
        return keys
    }

    /// Every slider has a range it can draw: a min, and a max or the frame bound.
    func testEverySliderHasARange() {
        for (id, entry) in VideoCommandLabels.table {
            for (name, param) in entry.params where param.control == .slider {
                XCTAssertNotNil(param.min, "\(id).\(name) min")
                XCTAssertTrue(param.max != nil || ["frame", "source"].contains(param.bound ?? ""), "\(id).\(name) max or a frame/source bound")
                XCTAssertNotNil(param.step, "\(id).\(name) step")
            }
            for (name, param) in entry.params where param.control == .menu {
                XCTAssertTrue(!param.choiceList.isEmpty || param.choicesFrom != nil, "\(id).\(name) has choices")
            }
        }
    }
}
