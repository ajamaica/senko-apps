import XCTest
@testable import Senko

/// Replays src/shared/sheets/senko-core-abi-cases.json through `SheetsEngine`, so the Swift
/// wrapper must give the Rust core's answers (Android: SheetsConformanceTest.kt).
final class SheetsConformanceTests: XCTestCase {
    /// This file lives in src/ios/SenkoTests/Sheets/.
    static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("shared/sheets")

    func testEveryAbiCaseMatchesTheRustCore() async throws {
        let data = try Data(contentsOf: Self.root.appendingPathComponent("senko-core-abi-cases.json"))
        let file = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let view = Data(try XCTUnwrap(file["viewport"] as? String).utf8)
        let cases = try XCTUnwrap(file["cases"] as? [[String: Any]])
        XCTAssertEqual(cases.count, 202)
        for item in cases {
            let name = item["name"] as? String ?? "?"
            let expected = try XCTUnwrap(item["expect"] as? NSDictionary, name)
            let actual = try await answer(item, view: view)
            XCTAssertEqual(actual, expected, name)
        }
    }

    private func answer(_ item: [String: Any], view: Data) async throws -> NSDictionary {
        switch item["action"] as? String {
        case "format":
            let request = Data((item["request"] as? String ?? "").utf8)
            let shown = try await SheetsEngine.format(request).json()
            return try XCTUnwrap(shown as? NSDictionary)
        case "open":
            let engine: SheetsEngine
            do {
                engine = try await open(item)
            } catch let error as SheetsEngine.BridgeError {
                return refusal(error)
            }
            let shown = try await engine.viewport(view).json()
            let warnings = engine.openSheetWarnings.map(Self.json)
            try await engine.close()
            return ["viewport": try XCTUnwrap(shown as? NSDictionary), "warnings": warnings]
        case "view":
            let engine = try await open(item)
            let shown = try await engine.viewport(Data((item["request"] as? String ?? "").utf8)).json()
            try await engine.close()
            return ["viewport": try XCTUnwrap(shown as? NSDictionary)]
        case "layout":
            let engine = try await open(item)
            let request = item["request"] as? String ?? ""
            let answer: NSDictionary
            do {
                let shown = try await engine.layoutJSON(request.isEmpty ? nil : Data(request.utf8)).json()
                answer = ["layout": summarized(try XCTUnwrap(shown as? [String: Any]))]
            } catch let error as SheetsEngine.BridgeError {
                answer = refusal(error)
            }
            try await engine.close()
            return answer
        case "sheets":
            let engine = try await open(item)
            let shown = try await engine.inspect().json()
            let inspected = try XCTUnwrap(shown as? [String: Any])
            try await engine.close()
            return ["sheets": inspected["sheets"] ?? NSNull(), "active": inspected["active"] ?? NSNull()]
        case "save":
            let engine = try await open(item)
            let ran = try await steps(engine, item)
            let answer: NSDictionary
            do {
                let saved = try await engine.save(as: item["format"] as? String ?? "")
                answer = ["steps": ran, "save": ["format": saved.format, "warnings": saved.sheetWarnings.map(Self.json)]]
            } catch let error as SheetsEngine.BridgeError {
                answer = ["steps": ran, "save": refusal(error)]
            }
            try await engine.close()
            return answer
        case "pdf":
            // A PDF export: its metadata, first eight bytes and %%EOF, as the generator pins them.
            let engine = try await open(item)
            let answer: NSDictionary
            do {
                let saved = try await engine.save(as: item["request"] as? String ?? "")
                let meta = NSMutableDictionary(dictionary: ["format": saved.format, "warnings": saved.sheetWarnings.map(Self.json)])
                if let pages = saved.pages { meta["pages"] = pages }
                let head = String(decoding: saved.bytes.prefix(8), as: UTF8.self)
                let tail = String(decoding: saved.bytes.suffix(16), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                answer = ["save": meta, "head": head, "eof": tail.hasSuffix("%%EOF")]
            } catch let error as SheetsEngine.BridgeError {
                answer = refusal(error)
            }
            try await engine.close()
            return answer
        case "resave":
            let engine = try await open(item)
            var package = try await engine.save(as: item["format"] as? String ?? "").bytes
            try await engine.close()
            if let application = item["application"] as? String {
                package = try Self.replacingAppXML(in: package, application: application)
            }
            let name = ((item["file"] as? String ?? "") as NSString).lastPathComponent
            let again = try await SheetsEngine(name: name, file: package)
            let warnings = again.openSheetWarnings.map(Self.json)
            try await again.close()
            return ["warnings": warnings]
        case "edit":
            let engine = try await open(item)
            let answer = NSMutableDictionary(dictionary: ["steps": try await steps(engine, item)])
            if let view = item["view"] as? String {
                answer["viewport"] = try await engine.viewport(Data(view.utf8)).json()
            }
            if item["inspect"] as? Bool == true {
                let shown = try await engine.inspect().json()
                let inspected = try XCTUnwrap(shown as? [String: Any])
                answer["sheets"] = inspected["sheets"] ?? NSNull()
                answer["active"] = inspected["active"] ?? NSNull()
            }
            if let ids = item["commands"] as? [String] {
                let listed = try await engine.commands().json()
                let catalog = try XCTUnwrap(listed as? [[String: Any]])
                var enabled: [String: Any] = [:]
                for id in ids {
                    enabled[id] = catalog.first { $0["id"] as? String == id }?["enabled"] ?? NSNull()
                }
                answer["commands"] = enabled
            }
            try await engine.close()
            return answer
        default:
            XCTFail("unknown action in \(item)")
            return [:]
        }
    }

    /// A blank workbook when the case names no file.
    private func open(_ item: [String: Any]) async throws -> SheetsEngine {
        guard let path = item["file"] as? String else { return try await SheetsEngine() }
        let bytes = try Data(contentsOf: Self.root.appendingPathComponent(path))
        return try await SheetsEngine(name: (path as NSString).lastPathComponent, file: bytes)
    }

    /// Runs a case's steps from revision 1, as the Rust generator does: `edit` for a step that is
    /// a JSON array, a layout for the step `layout`, `charts` or `outline`, `agent`, `prepareEdit`,
    /// `commitEdit`, `setLocale` or `chartRender` for a step `agent {…}`, `prepare […]`, `commit`,
    /// `locale {…}`, `chart {…}` or `chart-summary {…}`, else `run`. Each answer is
    /// `{status, body}`, `{status, truncated, capped, items}`, `{status, rowHeights}`,
    /// `{status, charts}`, `{status, outline}`, `{status, xlsx}`, `{status}` or `{status, error, reason?}`.
    private func steps(_ engine: SheetsEngine, _ item: [String: Any]) async throws -> [NSDictionary] {
        var revision: UInt64 = 1
        var out: [NSDictionary] = []
        for step in item["steps"] as? [String] ?? [] {
            if let kind = ["agent ", "prepare ", "locale ", "chart ", "chart-summary ", "commit"].first(where: step.hasPrefix) {
                let input = Data(step.dropFirst(kind.count).utf8)
                do {
                    switch kind {
                    case "agent ":
                        let answer = try await engine.agent(input)
                        out.append(["status": 0, "body": try JSONSerialization.jsonObject(with: answer.data)])
                    case "prepare ":
                        let prepared = try await engine.prepareEdit(input, revision: revision)
                        revision = prepared.revision
                        out.append(["status": 0, "xlsx": prepared.bytes.starts(with: [0x50, 0x4B, 0x03, 0x04])])
                    case "locale ":
                        try await engine.setLocale(input)
                        out.append(["status": 0])
                    case "chart ":
                        let drawn = try await engine.chartRender(input)
                        out.append(["status": 0, "body": try drawn.json()])
                    case "chart-summary ":
                        // A capped chart: what was cut and how many items, as the generator pins it.
                        let rendered = try await engine.chartRender(input)
                        let drawn = try XCTUnwrap(try rendered.json() as? [String: Any])
                        let items = (drawn["items"] as? [Any])?.count ?? 0
                        out.append(["status": 0, "truncated": drawn["truncated"] ?? NSNull(), "capped": drawn["capped"] ?? NSNull(), "items": items])
                    default:
                        let committed = try await engine.commitEdit(revision: revision)
                        revision = committed.revision
                        out.append(["status": 0, "body": try committed.json()])
                    }
                } catch let error as SheetsEngine.BridgeError {
                    let refused = NSMutableDictionary(dictionary: ["status": NSNumber(value: error.status), "error": error.code])
                    if let reason = error.reason { refused["reason"] = reason }
                    out.append(refused)
                }
                continue
            }
            if step == "layout" || step == "charts" || step == "outline" {
                let shown = try await engine.layoutJSON().json()
                let layout = try XCTUnwrap(shown as? [String: Any])
                // `outline` is null for a sheet without grouped rows or columns (the layout has no such key).
                let key = step == "layout" ? "rowHeights" : step
                out.append(["status": 0, key: layout[key] ?? NSNull()])
                continue
            }
            let input = Data(step.utf8)
            do {
                let ran = step.hasPrefix("[") ? try await engine.edit(input, revision: revision) : try await engine.run(input, revision: revision)
                revision = ran.revision
                out.append(["status": 0, "body": try ran.json()])
            } catch let error as SheetsEngine.BridgeError {
                let refused = NSMutableDictionary(dictionary: ["status": NSNumber(value: error.status), "error": error.code])
                if let reason = error.reason { refused["reason"] = reason }
                out.append(refused)
            }
        }
        return out
    }

    /// The package with `docProps/app.xml` replaced by the text the Rust generator writes
    /// (`app_xml` in abi_cases.rs); every other entry is copied as it is, still compressed.
    private static func replacingAppXML(in package: Data, application: String) throws -> Data {
        let bytes = [UInt8](package)
        func le(_ at: Int, _ count: Int) -> Int {
            (0..<count).reduce(0) { $0 | (Int(bytes[at + $1]) << (8 * $1)) }
        }
        func le32(_ value: Int) -> [UInt8] { (0..<4).map { UInt8((value >> (8 * $0)) & 0xFF) } }
        func le16(_ value: Int) -> [UInt8] { (0..<2).map { UInt8((value >> (8 * $0)) & 0xFF) } }
        var crcTable = [UInt32](repeating: 0, count: 256)
        for n in 0..<256 {
            var c = UInt32(n)
            for _ in 0..<8 { c = c & 1 == 1 ? 0xEDB88320 ^ (c >> 1) : c >> 1 }
            crcTable[n] = c
        }
        func crc32(_ data: [UInt8]) -> Int {
            Int(~data.reduce(UInt32.max) { crcTable[Int(($0 ^ UInt32($1)) & 0xFF)] ^ ($0 >> 8) })
        }
        let appXML = Array(("<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Properties xmlns=\"http://schemas.openxmlformats.org/officeDocument/2006/extended-properties\"><Application>" + application + "</Application></Properties>").utf8)

        // The end record is the last 22 bytes (no archive comment), then the central directory.
        let end = bytes.count - 22
        guard end >= 0, le(end, 4) == 0x0605_4B50 else { throw CocoaError(.fileReadCorruptFile) }
        let count = le(end + 10, 2)
        var at = le(end + 16, 4)
        var out: [UInt8] = []
        var directory: [UInt8] = []
        var replaced = false
        for _ in 0..<count {
            guard le(at, 4) == 0x0201_4B50 else { throw CocoaError(.fileReadCorruptFile) }
            let method = le(at + 10, 2), crc = le(at + 16, 4), compressed = le(at + 20, 4), size = le(at + 24, 4)
            let nameLength = le(at + 28, 2), extraLength = le(at + 30, 2), commentLength = le(at + 32, 2)
            let local = le(at + 42, 4)
            let name = Array(bytes[at + 46..<at + 46 + nameLength])
            let isApp = String(decoding: name, as: UTF8.self) == "docProps/app.xml"
            let data: [UInt8]
            var entry = (method: method, crc: crc, compressed: compressed, size: size)
            if isApp {
                data = appXML
                entry = (0, crc32(appXML), appXML.count, appXML.count)
                replaced = true
            } else {
                let start = local + 30 + le(local + 26, 2) + le(local + 28, 2)
                data = Array(bytes[start..<start + compressed])
            }
            let offset = out.count
            let stamp = le16(0) + le16(0x21)
            out += le32(0x0403_4B50) + le16(20) + le16(0x0800) + le16(entry.method)
            out += stamp
            out += le32(entry.crc) + le32(entry.compressed) + le32(entry.size)
            out += le16(nameLength) + le16(0)
            out += name
            out += data
            directory += le32(0x0201_4B50) + le16(20) + le16(20) + le16(0x0800) + le16(entry.method)
            directory += stamp
            directory += le32(entry.crc) + le32(entry.compressed) + le32(entry.size)
            directory += le16(nameLength) + le16(0) + le16(0) + le16(0) + le16(0)
            directory += le32(0) + le32(offset)
            directory += name
            at += 46 + nameLength + extraLength + commentLength
        }
        guard replaced else { throw CocoaError(.fileReadCorruptFile) }
        let directoryStart = out.count
        out += directory
        out += le32(0x0605_4B50) + le16(0) + le16(0) + le16(count) + le16(count) + le32(directory.count) + le32(directoryStart) + le16(0)
        return Data(out)
    }

    /// A typed warning back as the engine's JSON object.
    private static func json(_ warning: SheetWarning) -> NSDictionary {
        let out = NSMutableDictionary(dictionary: ["code": warning.code, "message": warning.message, "effect": warning.effect.rawValue])
        if let part = warning.part { out["part"] = part }
        if let summary = warning.summary { out["summary"] = summary }
        return out
    }

    private func refusal(_ error: SheetsEngine.BridgeError) -> NSDictionary {
        ["error": error.code, "status": NSNumber(value: error.status)]
    }

    /// A layout with each axis's runs as `{count, first, last}`, as the golden file pins it.
    private func summarized(_ layout: [String: Any]) -> NSDictionary {
        var out = layout
        for key in ["rowHeights", "colWidths"] {
            let runs = layout[key] as? [Any] ?? []
            out[key] = ["count": runs.count, "first": runs.first ?? NSNull(), "last": runs.last ?? NSNull()]
        }
        return out as NSDictionary
    }
}
