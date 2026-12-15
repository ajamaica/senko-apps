import XCTest

/// Loads `src/shared/blocks/<type>/fixtures/<name>` (shared with the Android tests).
enum SharedBlockFixtures {
    static func text(_ type: String, _ name: String) throws -> String {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("shared/blocks/\(type)/fixtures/\(name)")
        return try String(contentsOf: url, encoding: .utf8)
    }

    /// The `cases` array of a fixture file.
    static func cases(_ type: String, _ name: String) throws -> [Any] {
        let obj = try JSONSerialization.jsonObject(with: Data(text(type, name).utf8)) as? [String: Any]
        return try XCTUnwrap(obj?["cases"] as? [Any])
    }

    /// `{"name", "body", "expect"}` entries of `cases.json`; `expect` nil means "renders as a code block".
    static func blockCases(_ type: String) throws -> [(name: String, body: String, expect: [String: Any]?)] {
        try cases(type, "cases.json").map { entry in
            let c = try XCTUnwrap(entry as? [String: Any])
            return (try XCTUnwrap(c["name"] as? String), try XCTUnwrap(c["body"] as? String), c["expect"] as? [String: Any])
        }
    }
}

extension Dictionary where Key == String, Value == Any {
    /// String value, nil for JSON null or a missing key.
    func fixtureString(_ key: String) -> String? { self[key] as? String }
}
