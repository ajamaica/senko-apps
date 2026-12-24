import XCTest
import SenkoDocs
@testable import Senko

/// Replays src/shared/docs/senko-core-abi-cases.json through `DocsEngine`, so the Swift wrapper
/// must give the Rust core's answers (spec ruling 16; Android: DocsConformanceTest.kt).
final class DocsConformanceTests: XCTestCase {
    /// This file lives in src/ios/SenkoTests/Docs/.
    static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("shared/docs")

    func testEveryAbiCaseMatchesTheRustCore() async throws {
        let data = try Data(contentsOf: Self.root.appendingPathComponent("senko-core-abi-cases.json"))
        let file = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let request = Data(try XCTUnwrap(file["request"] as? String).utf8)
        let cases = try XCTUnwrap(file["cases"] as? [[String: Any]])
        XCTAssertEqual(cases.count, 120)
        for item in cases {
            let name = item["name"] as? String ?? "?"
            let expected = try XCTUnwrap(item["expect"] as? NSDictionary, name)
            let actual = try await answer(item, request: request)
            XCTAssertEqual(actual, expected, name)
        }
    }

    /// The D3 cases (the `ai` list, written by docs/bridge/tests/ai_cases.rs): each opens a shared
    /// file or a blank document (then `setup` Markdown), runs its steps at the current revision and
    /// must give the recorded answers. `reopen` saves as .docx and opens the saved bytes again.
    func testEveryAiCaseMatchesTheRustCore() async throws {
        let data = try Data(contentsOf: Self.root.appendingPathComponent("senko-core-abi-cases.json"))
        let file = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let cases = try XCTUnwrap(file["ai"] as? [[String: Any]])
        XCTAssertGreaterThan(cases.count, 150)
        for item in cases {
            let name = item["name"] as? String ?? "?"
            var engine: DocsEngine
            if let path = item["open"] as? String {
                let bytes = try Data(contentsOf: Self.root.appendingPathComponent(path))
                engine = try await DocsEngine(name: (path as NSString).lastPathComponent, file: bytes)
            } else {
                engine = try await DocsEngine()
            }
            var revision: UInt64 = 1
            if let setup = item["setup"] as? String {
                revision = try await engine.setMarkdown(setup, revision: revision).revision
            }
            let closed = item["closed"] as? Bool == true
            if closed { try await engine.close() }
            for step in try XCTUnwrap(item["steps"] as? [[String: Any]], name) {
                let action = try XCTUnwrap(step["action"] as? String, name)
                let expected = try XCTUnwrap(step["expect"] as? NSDictionary, name)
                if action == "reopen" {
                    let saved = try await engine.save(as: "docx")
                    try await engine.close()
                    engine = try await DocsEngine(name: "document.docx", file: saved.bytes)
                    revision = 1
                    XCTAssertEqual(["status": 0] as NSDictionary, expected, name)
                    continue
                }
                let number = try XCTUnwrap(Self.actions[action], "\(name): \(action)")
                let input = Data((step["input"] as? String ?? "").utf8)
                let at = (step["revision"] as? NSNumber)?.uint64Value ?? revision
                let answer: NSDictionary
                do {
                    let output = step["session"] as? Bool == false
                        ? try await DocsEngine.raw(number, input)
                        : try await engine.raw(number, revision: at, input)
                    if step["session"] as? Bool != false { revision = output.revision }
                    answer = try Self.answer(action, output.bytes)
                } catch let error as DocsEngine.BridgeError {
                    var refused: [String: Any] = ["status": NSNumber(value: error.status), "error": error.code]
                    if !error.code.isEmpty { refused["message"] = error.message }
                    if !error.ids.isEmpty { refused["ids"] = error.ids }
                    // An error leaves the revision where it was; the core says which it is.
                    answer = refused as NSDictionary
                }
                XCTAssertEqual(answer, expected, "\(name): \(action)")
            }
            if !closed { try await engine.close() }
        }
    }

    /// The `ai` steps' action names, as in senko_docs.h.
    static let actions: [String: Int] = [
        "WD_COMMIT_EDIT": Int(WD_COMMIT_EDIT), "WD_CANCEL_EDIT": Int(WD_CANCEL_EDIT), "WD_INSPECT": Int(WD_INSPECT),
        "WD_READ_BLOCKS": Int(WD_READ_BLOCKS), "WD_OUTLINE": Int(WD_OUTLINE), "WD_AGENT_EDIT": Int(WD_AGENT_EDIT),
        "WD_PREPARE_AGENT_EDIT": Int(WD_PREPARE_AGENT_EDIT), "WD_MARKDOWN": Int(WD_MARKDOWN), "WD_SET_MARKDOWN": Int(WD_SET_MARKDOWN),
        "WD_PARSE_MARKDOWN": Int(WD_PARSE_MARKDOWN), "WD_DRAFT_REQUEST": Int(WD_DRAFT_REQUEST), "WD_DRAFT_KEEP": Int(WD_DRAFT_KEEP),
        "WD_DRAFT_TEXT": Int(WD_DRAFT_TEXT), "WD_FONT_NEEDS": Int(WD_FONT_NEEDS), "WD_SET_LANGUAGES": Int(WD_SET_LANGUAGES),
        "WD_HIT": Int(WD_HIT), "WD_HISTORY_MARK": Int(WD_HISTORY_MARK), "WD_HISTORY_SQUASH": Int(WD_HISTORY_SQUASH),
        "WD_HISTORY_UNMARK": Int(WD_HISTORY_UNMARK),
    ]

    /// A successful step's answer as ai_cases.rs records it: `text` for WD_MARKDOWN, the packet's
    /// `meta` and whether a .docx follows for WD_PREPARE_AGENT_EDIT, else the JSON (if any).
    static func answer(_ action: String, _ bytes: Data) throws -> NSDictionary {
        var answer: [String: Any] = ["status": 0]
        switch action {
        case "WD_MARKDOWN":
            answer["text"] = String(decoding: bytes, as: UTF8.self)
        case "WD_PREPARE_AGENT_EDIT":
            let length = bytes.prefix(4).enumerated().reduce(0) { $0 | (Int($1.element) << ($1.offset * 8)) }
            let start = bytes.startIndex + 4
            answer["meta"] = try JSONSerialization.jsonObject(with: bytes.subdata(in: start..<start + length))
            answer["docx"] = bytes.subdata(in: start + length..<bytes.endIndex).starts(with: [0x50, 0x4B])
        default:
            if !bytes.isEmpty { answer["json"] = try JSONSerialization.jsonObject(with: bytes, options: [.fragmentsAllowed]) }
        }
        return answer as NSDictionary
    }

    /// The answer the Rust generator (docs/bridge/tests/abi_cases.rs) records for one case; its header
    /// describes each action.
    private func answer(_ item: [String: Any], request: Data) async throws -> NSDictionary {
        switch item["action"] as? String {
        case "open":
            let path = item["file"] as? String ?? ""
            let bytes = try Data(contentsOf: Self.root.appendingPathComponent(path))
            let engine: DocsEngine
            do {
                let name = item["as"] as? String ?? (path as NSString).lastPathComponent
                engine = try await DocsEngine(name: name, file: bytes, password: item["password"] as? String)
            } catch let error as DocsEngine.BridgeError {
                return refusal(error)
            }
            let ran = try await engine.run(request, revision: 1).json()
            let text = ((ran as? [String: Any])?["result"] as? [String: Any])?["text"] ?? NSNull()
            try await engine.close()
            return ["text": text, "encrypted": engine.encrypted, "warnings": engine.openWarnings]
        case "run":
            let revision = (item["revision"] as? NSNumber)?.uint64Value ?? 1
            return try await blank { engine in
                let ran = try await engine.run(Data(self.requestText(item).utf8), revision: revision).json()
                return ["revision": (ran as? [String: Any])?["revision"] ?? NSNull()]
            }
        case "closed":
            let engine = try await DocsEngine()
            try await engine.close()
            do {
                _ = try await engine.run(Data(requestText(item).utf8), revision: 1)
                return ["error": "answered"]
            } catch let error as DocsEngine.BridgeError {
                return refusal(error)
            }
        case "page":
            let asked = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(requestText(item).utf8)) as? [String: Any])
            let page = asked["page"] as? Int ?? 0
            return try await blank { engine in
                if let area = asked["raster"] as? [String: Double] {
                    let raster = try await engine.raster(page: page, x: area["x"] ?? 0, y: area["y"] ?? 0, width: area["width"] ?? 0,
                                                         height: area["height"] ?? 0, scale: area["scale"] ?? 0)
                    // `raster` refuses any format but rgba8.
                    return ["width": raster.width, "height": raster.height, "format": "rgba8", "premultiplied": raster.premultiplied]
                }
                let output = try await engine.page(page)
                let shown = try XCTUnwrap(try output.json() as? [String: Any])
                return ["pages": shown["pages"] ?? NSNull(), "width": shown["width"] ?? NSNull(), "height": shown["height"] ?? NSNull()]
            }
        case "save":
            return try await blank { engine in
                let saved = try await engine.save(as: item["format"] as? String ?? "")
                return ["format": saved.format, "warnings": saved.warnings, "encrypted": saved.encrypted]
            }
        case "sessions":
            var taken: [DocsEngine] = []
            for _ in 0..<4 { taken.append(try await DocsEngine()) }
            let answer: NSDictionary
            do {
                let extra = try await DocsEngine()
                try await extra.close()
                answer = ["error": "answered"]
            } catch let error as DocsEngine.BridgeError {
                answer = refusal(error)
            }
            for engine in taken { try await engine.close() }
            return answer
        case "font":
            do {
                return ["faces": try await DocsEngine.addFont(Data(requestText(item).utf8))]
            } catch let error as DocsEngine.BridgeError {
                return refusal(error)
            }
        case "languages":
            // Sessionless and process-wide: the user's own languages go back afterwards (DocsEngine's feed).
            let answer: NSDictionary
            do {
                let output = try await DocsEngine.raw(Int(WD_SET_LANGUAGES), Data(requestText(item).utf8))
                answer = try XCTUnwrap(try output.json() as? NSDictionary)
            } catch let error as DocsEngine.BridgeError {
                answer = refusal(error)
            }
            let own = try JSONSerialization.data(withJSONObject: Array(Locale.preferredLanguages.prefix(32)))
            _ = try await DocsEngine.raw(Int(WD_SET_LANGUAGES), own)
            return answer
        case "needs":
            return try await blank { engine in
                _ = try await engine.run(Data(self.requestText(item).utf8), revision: 1)
                let needs = try await engine.raw(Int(WD_FONT_NEEDS), revision: 0, Data())
                return try XCTUnwrap(try needs.json() as? NSDictionary)
            }
        case "selection":
            return try await blank { engine in
                _ = try await engine.run(Data(#"{"id":"text.insert","params":{"text":"Hello world"}}"#.utf8), revision: 1)
                let hit = try await engine.hit(Data(self.requestText(item).utf8))
                let rects = (try hit.json() as? [String: Any])?["rects"] as? [[String: Any]] ?? []
                var pages: [Int] = []
                for page in rects.compactMap({ $0["page"] as? Int }) where pages.last != page { pages.append(page) }
                return ["rects": rects.count, "pages": pages]
            }
        default:
            XCTFail("unknown action in \(item)")
            return [:]
        }
    }

    private func requestText(_ item: [String: Any]) -> String { item["request"] as? String ?? "" }

    /// Runs `work` on a blank document, closed afterwards; a refusal becomes `{error, status}`.
    private func blank(_ work: (DocsEngine) async throws -> NSDictionary) async throws -> NSDictionary {
        let engine = try await DocsEngine()
        let answer: NSDictionary
        do {
            answer = try await work(engine)
        } catch let error as DocsEngine.BridgeError {
            answer = refusal(error)
        }
        try await engine.close()
        return answer
    }

    private func refusal(_ error: DocsEngine.BridgeError) -> NSDictionary {
        ["error": error.code, "status": NSNumber(value: error.status)]
    }
}
