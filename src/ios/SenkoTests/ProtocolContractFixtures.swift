import XCTest

@testable import Senko

// Generated from the native observations frozen at 9e362a711438.
// This is test-only data and an API probe, not production implementation.
enum ProtocolContractFixtures {
    static func assertFrozen(
        kinds: Set<String>, expectedCount: Int, file: StaticString = #filePath, line: UInt = #line
    ) throws {
        let rows = try JSONSerialization.jsonObject(with: Data(payload.utf8)) as! [[String: Any]]
        let selected = rows.filter { kinds.contains(($0["input"] as! [String: Any])["kind"] as! String) }
        XCTAssertEqual(selected.count, expectedCount, file: file, line: line)
        for row in selected {
            let input = row["input"] as! [String: Any]
            let actual = try observe(input)
            let expected = row["expected"] as! [String: Any]
            let actualBytes = try JSONSerialization.data(withJSONObject: actual, options: [.sortedKeys])
            let expectedBytes = try JSONSerialization.data(withJSONObject: expected, options: [.sortedKeys])
            XCTAssertEqual(
                actualBytes, expectedBytes, "Frozen native case: \(input["name"]!)", file: file, line: line)
        }
    }
    private static func errorRecord(_ error: Error) -> [String: Any] {
        func context(_ name: String, _ value: DecodingError.Context) -> [String: Any] {
            ["error": name, "path": value.codingPath.map(\.stringValue)]
        }
        switch error {
        case DecodingError.dataCorrupted(let value): return context("dataCorrupted", value)
        case DecodingError.keyNotFound(let key, let value):
            return context("keyNotFound:" + key.stringValue, value)
        case DecodingError.typeMismatch(_, let value): return context("typeMismatch", value)
        case DecodingError.valueNotFound(_, let value): return context("valueNotFound", value)
        default: return ["error": String(reflecting: type(of: error))]
        }
    }

    private static func encoded<T: Encodable>(_ value: T) throws -> Any {
        try JSONSerialization.jsonObject(with: JSONEncoder().encode(value), options: [.fragmentsAllowed])
    }

    private static func observe(_ row: [String: Any]) throws -> [String: Any] {
        let decoder = JSONDecoder()
        switch row["kind"] as! String {
        case "wire":
            let input = row["value"] as? String
            return [
                "nonEmpty": GeminiWireFormat.nonEmptyText(input),
                "part": GeminiWireFormat.textPart(input),
                "functionResult": GeminiWireFormat.functionResponseResult(input),
            ]
        case "thinking":
            let input = row["value"] as! String
            let level = ThinkingLevel.decoded(input)
            var result: [String: Any] = ["decoded": level.rawValue, "enabled": level.isEnabled]
            do {
                let data = try JSONSerialization.data(withJSONObject: input, options: [.fragmentsAllowed])
                let decoded = try decoder.decode(ThinkingLevel.self, from: data)
                result["codable"] = ["raw": decoded.rawValue, "encoded": try encoded(decoded)]
            } catch { result["codable"] = errorRecord(error) }
            return result
        case "order":
            let levels = ThinkingLevel.allCases
            return [
                "cases": levels.map(\.rawValue), "lessThan": levels.map { left in levels.map { left < $0 } },
                "enabled": levels.map(\.isEnabled),
            ]
        case "group":
            var object =
                try encoded(
                    ModelGroup(id: "owned-protocol-group", name: "Owned protocol group", memberEntryIds: []))
                as! [String: Any]
            if row["missing"] as? Bool == true {
                object.removeValue(forKey: "defaultThinkingLevel")
            } else {
                object["defaultThinkingLevel"] = row["value"]!
            }
            do {
                let value = try decoder.decode(
                    ModelGroup.self, from: JSONSerialization.data(withJSONObject: object))
                return [
                    "level": value.defaultThinkingLevel?.rawValue as Any? ?? NSNull(),
                    "encoded": try encoded(value),
                ]
            } catch { return errorRecord(error) }
        default:
            var object: [String: Any] = [:]
            if row["missing"] as? Bool != true { object["thinkingLevel"] = row["value"]! }
            do {
                let value = try decoder.decode(
                    SessionInferenceConfig.self, from: JSONSerialization.data(withJSONObject: object))
                return [
                    "level": value.thinkingLevel.rawValue, "enabled": value.thinkingEnabled,
                    "encoded": try encoded(value),
                ]
            } catch { return errorRecord(error) }
        }
    }

    private static let payload = #"""
        [
            {"expected":{"functionResult":{"result":" "},"nonEmpty":" ","part":{"text":" "}},"input":{"kind":"wire","name":"wire-nil","value":null}},
            {"expected":{"functionResult":{"result":" "},"nonEmpty":" ","part":{"text":" "}},"input":{"kind":"wire","name":"wire-0","value":""}},
            {"expected":{"functionResult":{"result":" "},"nonEmpty":" ","part":{"text":" "}},"input":{"kind":"wire","name":"wire-1","value":" "}},
            {"expected":{"functionResult":{"result":"\t"},"nonEmpty":"\t","part":{"text":"\t"}},"input":{"kind":"wire","name":"wire-2","value":"\t"}},
            {"expected":{"functionResult":{"result":"\n"},"nonEmpty":"\n","part":{"text":"\n"}},"input":{"kind":"wire","name":"wire-3","value":"\n"}},
            {"expected":{"functionResult":{"result":"\r\n"},"nonEmpty":"\r\n","part":{"text":"\r\n"}},"input":{"kind":"wire","name":"wire-4","value":"\r\n"}},
            {"expected":{"functionResult":{"result":"\u00a0"},"nonEmpty":"\u00a0","part":{"text":"\u00a0"}},"input":{"kind":"wire","name":"wire-5","value":"\u00a0"}},
            {"expected":{"functionResult":{"result":"\u200b"},"nonEmpty":"\u200b","part":{"text":"\u200b"}},"input":{"kind":"wire","name":"wire-6","value":"\u200b"}},
            {"expected":{"functionResult":{"result":"\u0000"},"nonEmpty":"\u0000","part":{"text":"\u0000"}},"input":{"kind":"wire","name":"wire-7","value":"\u0000"}},
            {"expected":{"functionResult":{"result":"owned response"},"nonEmpty":"owned response","part":{"text":"owned response"}},"input":{"kind":"wire","name":"wire-8","value":"owned response"}},
            {"expected":{"functionResult":{"result":"\ud83e\udd8a Senko"},"nonEmpty":"\ud83e\udd8a Senko","part":{"text":"\ud83e\udd8a Senko"}},"input":{"kind":"wire","name":"wire-9","value":"\ud83e\udd8a Senko"}},
            {"expected":{"functionResult":{"result":"\u6587\n\u672c"},"nonEmpty":"\u6587\n\u672c","part":{"text":"\u6587\n\u672c"}},"input":{"kind":"wire","name":"wire-10","value":"\u6587\n\u672c"}},
            {"expected":{"functionResult":{"result":"a\u0301"},"nonEmpty":"a\u0301","part":{"text":"a\u0301"}},"input":{"kind":"wire","name":"wire-11","value":"a\u0301"}},
            {"expected":{"functionResult":{"result":"\u00e1"},"nonEmpty":"\u00e1","part":{"text":"\u00e1"}},"input":{"kind":"wire","name":"wire-12","value":"\u00e1"}},
            {"expected":{"functionResult":{"result":"  preserved  "},"nonEmpty":"  preserved  ","part":{"text":"  preserved  "}},"input":{"kind":"wire","name":"wire-13","value":"  preserved  "}},
            {"expected":{"functionResult":{"result":"off"},"nonEmpty":"off","part":{"text":"off"}},"input":{"kind":"wire","name":"wire-14","value":"off"}},
            {"expected":{"functionResult":{"result":"OFF"},"nonEmpty":"OFF","part":{"text":"OFF"}},"input":{"kind":"wire","name":"wire-15","value":"OFF"}},
            {"expected":{"functionResult":{"result":" off"},"nonEmpty":" off","part":{"text":" off"}},"input":{"kind":"wire","name":"wire-16","value":" off"}},
            {"expected":{"functionResult":{"result":"off "},"nonEmpty":"off ","part":{"text":"off "}},"input":{"kind":"wire","name":"wire-17","value":"off "}},
            {"expected":{"functionResult":{"result":"low"},"nonEmpty":"low","part":{"text":"low"}},"input":{"kind":"wire","name":"wire-18","value":"low"}},
            {"expected":{"functionResult":{"result":"LOW"},"nonEmpty":"LOW","part":{"text":"LOW"}},"input":{"kind":"wire","name":"wire-19","value":"LOW"}},
            {"expected":{"functionResult":{"result":" low"},"nonEmpty":" low","part":{"text":" low"}},"input":{"kind":"wire","name":"wire-20","value":" low"}},
            {"expected":{"functionResult":{"result":"low "},"nonEmpty":"low ","part":{"text":"low "}},"input":{"kind":"wire","name":"wire-21","value":"low "}},
            {"expected":{"functionResult":{"result":"medium"},"nonEmpty":"medium","part":{"text":"medium"}},"input":{"kind":"wire","name":"wire-22","value":"medium"}},
            {"expected":{"functionResult":{"result":"MEDIUM"},"nonEmpty":"MEDIUM","part":{"text":"MEDIUM"}},"input":{"kind":"wire","name":"wire-23","value":"MEDIUM"}},
            {"expected":{"functionResult":{"result":" medium"},"nonEmpty":" medium","part":{"text":" medium"}},"input":{"kind":"wire","name":"wire-24","value":" medium"}},
            {"expected":{"functionResult":{"result":"medium "},"nonEmpty":"medium ","part":{"text":"medium "}},"input":{"kind":"wire","name":"wire-25","value":"medium "}},
            {"expected":{"functionResult":{"result":"high"},"nonEmpty":"high","part":{"text":"high"}},"input":{"kind":"wire","name":"wire-26","value":"high"}},
            {"expected":{"functionResult":{"result":"HIGH"},"nonEmpty":"HIGH","part":{"text":"HIGH"}},"input":{"kind":"wire","name":"wire-27","value":"HIGH"}},
            {"expected":{"functionResult":{"result":" high"},"nonEmpty":" high","part":{"text":" high"}},"input":{"kind":"wire","name":"wire-28","value":" high"}},
            {"expected":{"functionResult":{"result":"high "},"nonEmpty":"high ","part":{"text":"high "}},"input":{"kind":"wire","name":"wire-29","value":"high "}},
            {"expected":{"functionResult":{"result":"xhigh"},"nonEmpty":"xhigh","part":{"text":"xhigh"}},"input":{"kind":"wire","name":"wire-30","value":"xhigh"}},
            {"expected":{"functionResult":{"result":"XHIGH"},"nonEmpty":"XHIGH","part":{"text":"XHIGH"}},"input":{"kind":"wire","name":"wire-31","value":"XHIGH"}},
            {"expected":{"functionResult":{"result":" xhigh"},"nonEmpty":" xhigh","part":{"text":" xhigh"}},"input":{"kind":"wire","name":"wire-32","value":" xhigh"}},
            {"expected":{"functionResult":{"result":"xhigh "},"nonEmpty":"xhigh ","part":{"text":"xhigh "}},"input":{"kind":"wire","name":"wire-33","value":"xhigh "}},
            {"expected":{"functionResult":{"result":"max"},"nonEmpty":"max","part":{"text":"max"}},"input":{"kind":"wire","name":"wire-34","value":"max"}},
            {"expected":{"functionResult":{"result":"MAX"},"nonEmpty":"MAX","part":{"text":"MAX"}},"input":{"kind":"wire","name":"wire-35","value":"MAX"}},
            {"expected":{"functionResult":{"result":" max"},"nonEmpty":" max","part":{"text":" max"}},"input":{"kind":"wire","name":"wire-36","value":" max"}},
            {"expected":{"functionResult":{"result":"max "},"nonEmpty":"max ","part":{"text":"max "}},"input":{"kind":"wire","name":"wire-37","value":"max "}},
            {"expected":{"functionResult":{"result":"ultra"},"nonEmpty":"ultra","part":{"text":"ultra"}},"input":{"kind":"wire","name":"wire-38","value":"ultra"}},
            {"expected":{"functionResult":{"result":"ULTRA"},"nonEmpty":"ULTRA","part":{"text":"ULTRA"}},"input":{"kind":"wire","name":"wire-39","value":"ULTRA"}},
            {"expected":{"functionResult":{"result":" ultra"},"nonEmpty":" ultra","part":{"text":" ultra"}},"input":{"kind":"wire","name":"wire-40","value":" ultra"}},
            {"expected":{"functionResult":{"result":"ultra "},"nonEmpty":"ultra ","part":{"text":"ultra "}},"input":{"kind":"wire","name":"wire-41","value":"ultra "}},
            {"expected":{"functionResult":{"result":"future-level"},"nonEmpty":"future-level","part":{"text":"future-level"}},"input":{"kind":"wire","name":"wire-42","value":"future-level"}},
            {"expected":{"functionResult":{"result":"FUTURE-LEVEL"},"nonEmpty":"FUTURE-LEVEL","part":{"text":"FUTURE-LEVEL"}},"input":{"kind":"wire","name":"wire-43","value":"FUTURE-LEVEL"}},
            {"expected":{"functionResult":{"result":" future-level"},"nonEmpty":" future-level","part":{"text":" future-level"}},"input":{"kind":"wire","name":"wire-44","value":" future-level"}},
            {"expected":{"functionResult":{"result":"future-level "},"nonEmpty":"future-level ","part":{"text":"future-level "}},"input":{"kind":"wire","name":"wire-45","value":"future-level "}},
            {"expected":{"codable":{"error":"dataCorrupted","path":[]},"decoded":"xhigh","enabled":true},"input":{"kind":"thinking","name":"thinking-0","value":""}},
            {"expected":{"codable":{"error":"dataCorrupted","path":[]},"decoded":"xhigh","enabled":true},"input":{"kind":"thinking","name":"thinking-1","value":" "}},
            {"expected":{"codable":{"error":"dataCorrupted","path":[]},"decoded":"xhigh","enabled":true},"input":{"kind":"thinking","name":"thinking-2","value":"\t"}},
            {"expected":{"codable":{"error":"dataCorrupted","path":[]},"decoded":"xhigh","enabled":true},"input":{"kind":"thinking","name":"thinking-3","value":"\n"}},
            {"expected":{"codable":{"error":"dataCorrupted","path":[]},"decoded":"xhigh","enabled":true},"input":{"kind":"thinking","name":"thinking-4","value":"\r\n"}},
            {"expected":{"codable":{"error":"dataCorrupted","path":[]},"decoded":"xhigh","enabled":true},"input":{"kind":"thinking","name":"thinking-5","value":"\u00a0"}},
            {"expected":{"codable":{"error":"dataCorrupted","path":[]},"decoded":"xhigh","enabled":true},"input":{"kind":"thinking","name":"thinking-6","value":"\u200b"}},
            {"expected":{"codable":{"error":"dataCorrupted","path":[]},"decoded":"xhigh","enabled":true},"input":{"kind":"thinking","name":"thinking-7","value":"\u0000"}},
            {"expected":{"codable":{"error":"dataCorrupted","path":[]},"decoded":"xhigh","enabled":true},"input":{"kind":"thinking","name":"thinking-8","value":"owned response"}},
            {"expected":{"codable":{"error":"dataCorrupted","path":[]},"decoded":"xhigh","enabled":true},"input":{"kind":"thinking","name":"thinking-9","value":"\ud83e\udd8a Senko"}},
            {"expected":{"codable":{"error":"dataCorrupted","path":[]},"decoded":"xhigh","enabled":true},"input":{"kind":"thinking","name":"thinking-10","value":"\u6587\n\u672c"}},
            {"expected":{"codable":{"error":"dataCorrupted","path":[]},"decoded":"xhigh","enabled":true},"input":{"kind":"thinking","name":"thinking-11","value":"a\u0301"}},
            {"expected":{"codable":{"error":"dataCorrupted","path":[]},"decoded":"xhigh","enabled":true},"input":{"kind":"thinking","name":"thinking-12","value":"\u00e1"}},
            {"expected":{"codable":{"error":"dataCorrupted","path":[]},"decoded":"xhigh","enabled":true},"input":{"kind":"thinking","name":"thinking-13","value":"  preserved  "}},
            {"expected":{"codable":{"encoded":"off","raw":"off"},"decoded":"off","enabled":false},"input":{"kind":"thinking","name":"thinking-14","value":"off"}},
            {"expected":{"codable":{"error":"dataCorrupted","path":[]},"decoded":"xhigh","enabled":true},"input":{"kind":"thinking","name":"thinking-15","value":"OFF"}},
            {"expected":{"codable":{"error":"dataCorrupted","path":[]},"decoded":"xhigh","enabled":true},"input":{"kind":"thinking","name":"thinking-16","value":" off"}},
            {"expected":{"codable":{"error":"dataCorrupted","path":[]},"decoded":"xhigh","enabled":true},"input":{"kind":"thinking","name":"thinking-17","value":"off "}},
            {"expected":{"codable":{"encoded":"low","raw":"low"},"decoded":"low","enabled":true},"input":{"kind":"thinking","name":"thinking-18","value":"low"}},
            {"expected":{"codable":{"error":"dataCorrupted","path":[]},"decoded":"xhigh","enabled":true},"input":{"kind":"thinking","name":"thinking-19","value":"LOW"}},
            {"expected":{"codable":{"error":"dataCorrupted","path":[]},"decoded":"xhigh","enabled":true},"input":{"kind":"thinking","name":"thinking-20","value":" low"}},
            {"expected":{"codable":{"error":"dataCorrupted","path":[]},"decoded":"xhigh","enabled":true},"input":{"kind":"thinking","name":"thinking-21","value":"low "}},
            {"expected":{"codable":{"encoded":"medium","raw":"medium"},"decoded":"medium","enabled":true},"input":{"kind":"thinking","name":"thinking-22","value":"medium"}},
            {"expected":{"codable":{"error":"dataCorrupted","path":[]},"decoded":"xhigh","enabled":true},"input":{"kind":"thinking","name":"thinking-23","value":"MEDIUM"}},
            {"expected":{"codable":{"error":"dataCorrupted","path":[]},"decoded":"xhigh","enabled":true},"input":{"kind":"thinking","name":"thinking-24","value":" medium"}},
            {"expected":{"codable":{"error":"dataCorrupted","path":[]},"decoded":"xhigh","enabled":true},"input":{"kind":"thinking","name":"thinking-25","value":"medium "}},
            {"expected":{"codable":{"encoded":"high","raw":"high"},"decoded":"high","enabled":true},"input":{"kind":"thinking","name":"thinking-26","value":"high"}},
            {"expected":{"codable":{"error":"dataCorrupted","path":[]},"decoded":"xhigh","enabled":true},"input":{"kind":"thinking","name":"thinking-27","value":"HIGH"}},
            {"expected":{"codable":{"error":"dataCorrupted","path":[]},"decoded":"xhigh","enabled":true},"input":{"kind":"thinking","name":"thinking-28","value":" high"}},
            {"expected":{"codable":{"error":"dataCorrupted","path":[]},"decoded":"xhigh","enabled":true},"input":{"kind":"thinking","name":"thinking-29","value":"high "}},
            {"expected":{"codable":{"encoded":"xhigh","raw":"xhigh"},"decoded":"xhigh","enabled":true},"input":{"kind":"thinking","name":"thinking-30","value":"xhigh"}},
            {"expected":{"codable":{"error":"dataCorrupted","path":[]},"decoded":"xhigh","enabled":true},"input":{"kind":"thinking","name":"thinking-31","value":"XHIGH"}},
            {"expected":{"codable":{"error":"dataCorrupted","path":[]},"decoded":"xhigh","enabled":true},"input":{"kind":"thinking","name":"thinking-32","value":" xhigh"}},
            {"expected":{"codable":{"error":"dataCorrupted","path":[]},"decoded":"xhigh","enabled":true},"input":{"kind":"thinking","name":"thinking-33","value":"xhigh "}},
            {"expected":{"codable":{"encoded":"max","raw":"max"},"decoded":"max","enabled":true},"input":{"kind":"thinking","name":"thinking-34","value":"max"}},
            {"expected":{"codable":{"error":"dataCorrupted","path":[]},"decoded":"xhigh","enabled":true},"input":{"kind":"thinking","name":"thinking-35","value":"MAX"}},
            {"expected":{"codable":{"error":"dataCorrupted","path":[]},"decoded":"xhigh","enabled":true},"input":{"kind":"thinking","name":"thinking-36","value":" max"}},
            {"expected":{"codable":{"error":"dataCorrupted","path":[]},"decoded":"xhigh","enabled":true},"input":{"kind":"thinking","name":"thinking-37","value":"max "}},
            {"expected":{"codable":{"encoded":"ultra","raw":"ultra"},"decoded":"ultra","enabled":true},"input":{"kind":"thinking","name":"thinking-38","value":"ultra"}},
            {"expected":{"codable":{"error":"dataCorrupted","path":[]},"decoded":"xhigh","enabled":true},"input":{"kind":"thinking","name":"thinking-39","value":"ULTRA"}},
            {"expected":{"codable":{"error":"dataCorrupted","path":[]},"decoded":"xhigh","enabled":true},"input":{"kind":"thinking","name":"thinking-40","value":" ultra"}},
            {"expected":{"codable":{"error":"dataCorrupted","path":[]},"decoded":"xhigh","enabled":true},"input":{"kind":"thinking","name":"thinking-41","value":"ultra "}},
            {"expected":{"codable":{"error":"dataCorrupted","path":[]},"decoded":"xhigh","enabled":true},"input":{"kind":"thinking","name":"thinking-42","value":"future-level"}},
            {"expected":{"codable":{"error":"dataCorrupted","path":[]},"decoded":"xhigh","enabled":true},"input":{"kind":"thinking","name":"thinking-43","value":"FUTURE-LEVEL"}},
            {"expected":{"codable":{"error":"dataCorrupted","path":[]},"decoded":"xhigh","enabled":true},"input":{"kind":"thinking","name":"thinking-44","value":" future-level"}},
            {"expected":{"codable":{"error":"dataCorrupted","path":[]},"decoded":"xhigh","enabled":true},"input":{"kind":"thinking","name":"thinking-45","value":"future-level "}},
            {"expected":{"encoded":{"addedMembers":{},"defaultThinkingLevel":"xhigh","fallbackStrategy":"limited","id":"owned-protocol-group","memberEntryIds":[],"name":"Owned protocol group","removedMembers":{},"strategy":"fallback"},"level":"xhigh"},"input":{"kind":"group","name":"group-0","value":""}},
            {"expected":{"enabled":true,"encoded":{"thinkingLevel":"xhigh"},"level":"xhigh"},"input":{"kind":"session","name":"session-0","value":""}},
            {"expected":{"encoded":{"addedMembers":{},"defaultThinkingLevel":"xhigh","fallbackStrategy":"limited","id":"owned-protocol-group","memberEntryIds":[],"name":"Owned protocol group","removedMembers":{},"strategy":"fallback"},"level":"xhigh"},"input":{"kind":"group","name":"group-1","value":" "}},
            {"expected":{"enabled":true,"encoded":{"thinkingLevel":"xhigh"},"level":"xhigh"},"input":{"kind":"session","name":"session-1","value":" "}},
            {"expected":{"encoded":{"addedMembers":{},"defaultThinkingLevel":"xhigh","fallbackStrategy":"limited","id":"owned-protocol-group","memberEntryIds":[],"name":"Owned protocol group","removedMembers":{},"strategy":"fallback"},"level":"xhigh"},"input":{"kind":"group","name":"group-2","value":"\t"}},
            {"expected":{"enabled":true,"encoded":{"thinkingLevel":"xhigh"},"level":"xhigh"},"input":{"kind":"session","name":"session-2","value":"\t"}},
            {"expected":{"encoded":{"addedMembers":{},"defaultThinkingLevel":"xhigh","fallbackStrategy":"limited","id":"owned-protocol-group","memberEntryIds":[],"name":"Owned protocol group","removedMembers":{},"strategy":"fallback"},"level":"xhigh"},"input":{"kind":"group","name":"group-3","value":"\n"}},
            {"expected":{"enabled":true,"encoded":{"thinkingLevel":"xhigh"},"level":"xhigh"},"input":{"kind":"session","name":"session-3","value":"\n"}},
            {"expected":{"encoded":{"addedMembers":{},"defaultThinkingLevel":"xhigh","fallbackStrategy":"limited","id":"owned-protocol-group","memberEntryIds":[],"name":"Owned protocol group","removedMembers":{},"strategy":"fallback"},"level":"xhigh"},"input":{"kind":"group","name":"group-4","value":"\r\n"}},
            {"expected":{"enabled":true,"encoded":{"thinkingLevel":"xhigh"},"level":"xhigh"},"input":{"kind":"session","name":"session-4","value":"\r\n"}},
            {"expected":{"encoded":{"addedMembers":{},"defaultThinkingLevel":"xhigh","fallbackStrategy":"limited","id":"owned-protocol-group","memberEntryIds":[],"name":"Owned protocol group","removedMembers":{},"strategy":"fallback"},"level":"xhigh"},"input":{"kind":"group","name":"group-5","value":"\u00a0"}},
            {"expected":{"enabled":true,"encoded":{"thinkingLevel":"xhigh"},"level":"xhigh"},"input":{"kind":"session","name":"session-5","value":"\u00a0"}},
            {"expected":{"encoded":{"addedMembers":{},"defaultThinkingLevel":"xhigh","fallbackStrategy":"limited","id":"owned-protocol-group","memberEntryIds":[],"name":"Owned protocol group","removedMembers":{},"strategy":"fallback"},"level":"xhigh"},"input":{"kind":"group","name":"group-6","value":"\u200b"}},
            {"expected":{"enabled":true,"encoded":{"thinkingLevel":"xhigh"},"level":"xhigh"},"input":{"kind":"session","name":"session-6","value":"\u200b"}},
            {"expected":{"encoded":{"addedMembers":{},"defaultThinkingLevel":"xhigh","fallbackStrategy":"limited","id":"owned-protocol-group","memberEntryIds":[],"name":"Owned protocol group","removedMembers":{},"strategy":"fallback"},"level":"xhigh"},"input":{"kind":"group","name":"group-7","value":"\u0000"}},
            {"expected":{"enabled":true,"encoded":{"thinkingLevel":"xhigh"},"level":"xhigh"},"input":{"kind":"session","name":"session-7","value":"\u0000"}},
            {"expected":{"encoded":{"addedMembers":{},"defaultThinkingLevel":"xhigh","fallbackStrategy":"limited","id":"owned-protocol-group","memberEntryIds":[],"name":"Owned protocol group","removedMembers":{},"strategy":"fallback"},"level":"xhigh"},"input":{"kind":"group","name":"group-8","value":"owned response"}},
            {"expected":{"enabled":true,"encoded":{"thinkingLevel":"xhigh"},"level":"xhigh"},"input":{"kind":"session","name":"session-8","value":"owned response"}},
            {"expected":{"encoded":{"addedMembers":{},"defaultThinkingLevel":"xhigh","fallbackStrategy":"limited","id":"owned-protocol-group","memberEntryIds":[],"name":"Owned protocol group","removedMembers":{},"strategy":"fallback"},"level":"xhigh"},"input":{"kind":"group","name":"group-9","value":"\ud83e\udd8a Senko"}},
            {"expected":{"enabled":true,"encoded":{"thinkingLevel":"xhigh"},"level":"xhigh"},"input":{"kind":"session","name":"session-9","value":"\ud83e\udd8a Senko"}},
            {"expected":{"encoded":{"addedMembers":{},"defaultThinkingLevel":"xhigh","fallbackStrategy":"limited","id":"owned-protocol-group","memberEntryIds":[],"name":"Owned protocol group","removedMembers":{},"strategy":"fallback"},"level":"xhigh"},"input":{"kind":"group","name":"group-10","value":"\u6587\n\u672c"}},
            {"expected":{"enabled":true,"encoded":{"thinkingLevel":"xhigh"},"level":"xhigh"},"input":{"kind":"session","name":"session-10","value":"\u6587\n\u672c"}},
            {"expected":{"encoded":{"addedMembers":{},"defaultThinkingLevel":"xhigh","fallbackStrategy":"limited","id":"owned-protocol-group","memberEntryIds":[],"name":"Owned protocol group","removedMembers":{},"strategy":"fallback"},"level":"xhigh"},"input":{"kind":"group","name":"group-11","value":"a\u0301"}},
            {"expected":{"enabled":true,"encoded":{"thinkingLevel":"xhigh"},"level":"xhigh"},"input":{"kind":"session","name":"session-11","value":"a\u0301"}},
            {"expected":{"encoded":{"addedMembers":{},"defaultThinkingLevel":"xhigh","fallbackStrategy":"limited","id":"owned-protocol-group","memberEntryIds":[],"name":"Owned protocol group","removedMembers":{},"strategy":"fallback"},"level":"xhigh"},"input":{"kind":"group","name":"group-12","value":"\u00e1"}},
            {"expected":{"enabled":true,"encoded":{"thinkingLevel":"xhigh"},"level":"xhigh"},"input":{"kind":"session","name":"session-12","value":"\u00e1"}},
            {"expected":{"encoded":{"addedMembers":{},"defaultThinkingLevel":"xhigh","fallbackStrategy":"limited","id":"owned-protocol-group","memberEntryIds":[],"name":"Owned protocol group","removedMembers":{},"strategy":"fallback"},"level":"xhigh"},"input":{"kind":"group","name":"group-13","value":"  preserved  "}},
            {"expected":{"enabled":true,"encoded":{"thinkingLevel":"xhigh"},"level":"xhigh"},"input":{"kind":"session","name":"session-13","value":"  preserved  "}},
            {"expected":{"encoded":{"addedMembers":{},"defaultThinkingLevel":"off","fallbackStrategy":"limited","id":"owned-protocol-group","memberEntryIds":[],"name":"Owned protocol group","removedMembers":{},"strategy":"fallback"},"level":"off"},"input":{"kind":"group","name":"group-14","value":"off"}},
            {"expected":{"enabled":false,"encoded":{"thinkingLevel":"off"},"level":"off"},"input":{"kind":"session","name":"session-14","value":"off"}},
            {"expected":{"encoded":{"addedMembers":{},"defaultThinkingLevel":"xhigh","fallbackStrategy":"limited","id":"owned-protocol-group","memberEntryIds":[],"name":"Owned protocol group","removedMembers":{},"strategy":"fallback"},"level":"xhigh"},"input":{"kind":"group","name":"group-15","value":"OFF"}},
            {"expected":{"enabled":true,"encoded":{"thinkingLevel":"xhigh"},"level":"xhigh"},"input":{"kind":"session","name":"session-15","value":"OFF"}},
            {"expected":{"encoded":{"addedMembers":{},"defaultThinkingLevel":"xhigh","fallbackStrategy":"limited","id":"owned-protocol-group","memberEntryIds":[],"name":"Owned protocol group","removedMembers":{},"strategy":"fallback"},"level":"xhigh"},"input":{"kind":"group","name":"group-16","value":" off"}},
            {"expected":{"enabled":true,"encoded":{"thinkingLevel":"xhigh"},"level":"xhigh"},"input":{"kind":"session","name":"session-16","value":" off"}},
            {"expected":{"encoded":{"addedMembers":{},"defaultThinkingLevel":"xhigh","fallbackStrategy":"limited","id":"owned-protocol-group","memberEntryIds":[],"name":"Owned protocol group","removedMembers":{},"strategy":"fallback"},"level":"xhigh"},"input":{"kind":"group","name":"group-17","value":"off "}},
            {"expected":{"enabled":true,"encoded":{"thinkingLevel":"xhigh"},"level":"xhigh"},"input":{"kind":"session","name":"session-17","value":"off "}},
            {"expected":{"encoded":{"addedMembers":{},"defaultThinkingLevel":"low","fallbackStrategy":"limited","id":"owned-protocol-group","memberEntryIds":[],"name":"Owned protocol group","removedMembers":{},"strategy":"fallback"},"level":"low"},"input":{"kind":"group","name":"group-18","value":"low"}},
            {"expected":{"enabled":true,"encoded":{"thinkingLevel":"low"},"level":"low"},"input":{"kind":"session","name":"session-18","value":"low"}},
            {"expected":{"encoded":{"addedMembers":{},"defaultThinkingLevel":"xhigh","fallbackStrategy":"limited","id":"owned-protocol-group","memberEntryIds":[],"name":"Owned protocol group","removedMembers":{},"strategy":"fallback"},"level":"xhigh"},"input":{"kind":"group","name":"group-19","value":"LOW"}},
            {"expected":{"enabled":true,"encoded":{"thinkingLevel":"xhigh"},"level":"xhigh"},"input":{"kind":"session","name":"session-19","value":"LOW"}},
            {"expected":{"encoded":{"addedMembers":{},"defaultThinkingLevel":"xhigh","fallbackStrategy":"limited","id":"owned-protocol-group","memberEntryIds":[],"name":"Owned protocol group","removedMembers":{},"strategy":"fallback"},"level":"xhigh"},"input":{"kind":"group","name":"group-20","value":" low"}},
            {"expected":{"enabled":true,"encoded":{"thinkingLevel":"xhigh"},"level":"xhigh"},"input":{"kind":"session","name":"session-20","value":" low"}},
            {"expected":{"encoded":{"addedMembers":{},"defaultThinkingLevel":"xhigh","fallbackStrategy":"limited","id":"owned-protocol-group","memberEntryIds":[],"name":"Owned protocol group","removedMembers":{},"strategy":"fallback"},"level":"xhigh"},"input":{"kind":"group","name":"group-21","value":"low "}},
            {"expected":{"enabled":true,"encoded":{"thinkingLevel":"xhigh"},"level":"xhigh"},"input":{"kind":"session","name":"session-21","value":"low "}},
            {"expected":{"encoded":{"addedMembers":{},"defaultThinkingLevel":"medium","fallbackStrategy":"limited","id":"owned-protocol-group","memberEntryIds":[],"name":"Owned protocol group","removedMembers":{},"strategy":"fallback"},"level":"medium"},"input":{"kind":"group","name":"group-22","value":"medium"}},
            {"expected":{"enabled":true,"encoded":{"thinkingLevel":"medium"},"level":"medium"},"input":{"kind":"session","name":"session-22","value":"medium"}},
            {"expected":{"encoded":{"addedMembers":{},"defaultThinkingLevel":"xhigh","fallbackStrategy":"limited","id":"owned-protocol-group","memberEntryIds":[],"name":"Owned protocol group","removedMembers":{},"strategy":"fallback"},"level":"xhigh"},"input":{"kind":"group","name":"group-23","value":"MEDIUM"}},
            {"expected":{"enabled":true,"encoded":{"thinkingLevel":"xhigh"},"level":"xhigh"},"input":{"kind":"session","name":"session-23","value":"MEDIUM"}},
            {"expected":{"encoded":{"addedMembers":{},"defaultThinkingLevel":"xhigh","fallbackStrategy":"limited","id":"owned-protocol-group","memberEntryIds":[],"name":"Owned protocol group","removedMembers":{},"strategy":"fallback"},"level":"xhigh"},"input":{"kind":"group","name":"group-24","value":" medium"}},
            {"expected":{"enabled":true,"encoded":{"thinkingLevel":"xhigh"},"level":"xhigh"},"input":{"kind":"session","name":"session-24","value":" medium"}},
            {"expected":{"encoded":{"addedMembers":{},"defaultThinkingLevel":"xhigh","fallbackStrategy":"limited","id":"owned-protocol-group","memberEntryIds":[],"name":"Owned protocol group","removedMembers":{},"strategy":"fallback"},"level":"xhigh"},"input":{"kind":"group","name":"group-25","value":"medium "}},
            {"expected":{"enabled":true,"encoded":{"thinkingLevel":"xhigh"},"level":"xhigh"},"input":{"kind":"session","name":"session-25","value":"medium "}},
            {"expected":{"encoded":{"addedMembers":{},"defaultThinkingLevel":"high","fallbackStrategy":"limited","id":"owned-protocol-group","memberEntryIds":[],"name":"Owned protocol group","removedMembers":{},"strategy":"fallback"},"level":"high"},"input":{"kind":"group","name":"group-26","value":"high"}},
            {"expected":{"enabled":true,"encoded":{"thinkingLevel":"high"},"level":"high"},"input":{"kind":"session","name":"session-26","value":"high"}},
            {"expected":{"encoded":{"addedMembers":{},"defaultThinkingLevel":"xhigh","fallbackStrategy":"limited","id":"owned-protocol-group","memberEntryIds":[],"name":"Owned protocol group","removedMembers":{},"strategy":"fallback"},"level":"xhigh"},"input":{"kind":"group","name":"group-27","value":"HIGH"}},
            {"expected":{"enabled":true,"encoded":{"thinkingLevel":"xhigh"},"level":"xhigh"},"input":{"kind":"session","name":"session-27","value":"HIGH"}},
            {"expected":{"encoded":{"addedMembers":{},"defaultThinkingLevel":"xhigh","fallbackStrategy":"limited","id":"owned-protocol-group","memberEntryIds":[],"name":"Owned protocol group","removedMembers":{},"strategy":"fallback"},"level":"xhigh"},"input":{"kind":"group","name":"group-28","value":" high"}},
            {"expected":{"enabled":true,"encoded":{"thinkingLevel":"xhigh"},"level":"xhigh"},"input":{"kind":"session","name":"session-28","value":" high"}},
            {"expected":{"encoded":{"addedMembers":{},"defaultThinkingLevel":"xhigh","fallbackStrategy":"limited","id":"owned-protocol-group","memberEntryIds":[],"name":"Owned protocol group","removedMembers":{},"strategy":"fallback"},"level":"xhigh"},"input":{"kind":"group","name":"group-29","value":"high "}},
            {"expected":{"enabled":true,"encoded":{"thinkingLevel":"xhigh"},"level":"xhigh"},"input":{"kind":"session","name":"session-29","value":"high "}},
            {"expected":{"encoded":{"addedMembers":{},"defaultThinkingLevel":"xhigh","fallbackStrategy":"limited","id":"owned-protocol-group","memberEntryIds":[],"name":"Owned protocol group","removedMembers":{},"strategy":"fallback"},"level":"xhigh"},"input":{"kind":"group","name":"group-30","value":"xhigh"}},
            {"expected":{"enabled":true,"encoded":{"thinkingLevel":"xhigh"},"level":"xhigh"},"input":{"kind":"session","name":"session-30","value":"xhigh"}},
            {"expected":{"encoded":{"addedMembers":{},"defaultThinkingLevel":"xhigh","fallbackStrategy":"limited","id":"owned-protocol-group","memberEntryIds":[],"name":"Owned protocol group","removedMembers":{},"strategy":"fallback"},"level":"xhigh"},"input":{"kind":"group","name":"group-31","value":"XHIGH"}},
            {"expected":{"enabled":true,"encoded":{"thinkingLevel":"xhigh"},"level":"xhigh"},"input":{"kind":"session","name":"session-31","value":"XHIGH"}},
            {"expected":{"encoded":{"addedMembers":{},"defaultThinkingLevel":"xhigh","fallbackStrategy":"limited","id":"owned-protocol-group","memberEntryIds":[],"name":"Owned protocol group","removedMembers":{},"strategy":"fallback"},"level":"xhigh"},"input":{"kind":"group","name":"group-32","value":" xhigh"}},
            {"expected":{"enabled":true,"encoded":{"thinkingLevel":"xhigh"},"level":"xhigh"},"input":{"kind":"session","name":"session-32","value":" xhigh"}},
            {"expected":{"encoded":{"addedMembers":{},"defaultThinkingLevel":"xhigh","fallbackStrategy":"limited","id":"owned-protocol-group","memberEntryIds":[],"name":"Owned protocol group","removedMembers":{},"strategy":"fallback"},"level":"xhigh"},"input":{"kind":"group","name":"group-33","value":"xhigh "}},
            {"expected":{"enabled":true,"encoded":{"thinkingLevel":"xhigh"},"level":"xhigh"},"input":{"kind":"session","name":"session-33","value":"xhigh "}},
            {"expected":{"encoded":{"addedMembers":{},"defaultThinkingLevel":"max","fallbackStrategy":"limited","id":"owned-protocol-group","memberEntryIds":[],"name":"Owned protocol group","removedMembers":{},"strategy":"fallback"},"level":"max"},"input":{"kind":"group","name":"group-34","value":"max"}},
            {"expected":{"enabled":true,"encoded":{"thinkingLevel":"max"},"level":"max"},"input":{"kind":"session","name":"session-34","value":"max"}},
            {"expected":{"encoded":{"addedMembers":{},"defaultThinkingLevel":"xhigh","fallbackStrategy":"limited","id":"owned-protocol-group","memberEntryIds":[],"name":"Owned protocol group","removedMembers":{},"strategy":"fallback"},"level":"xhigh"},"input":{"kind":"group","name":"group-35","value":"MAX"}},
            {"expected":{"enabled":true,"encoded":{"thinkingLevel":"xhigh"},"level":"xhigh"},"input":{"kind":"session","name":"session-35","value":"MAX"}},
            {"expected":{"encoded":{"addedMembers":{},"defaultThinkingLevel":"xhigh","fallbackStrategy":"limited","id":"owned-protocol-group","memberEntryIds":[],"name":"Owned protocol group","removedMembers":{},"strategy":"fallback"},"level":"xhigh"},"input":{"kind":"group","name":"group-36","value":" max"}},
            {"expected":{"enabled":true,"encoded":{"thinkingLevel":"xhigh"},"level":"xhigh"},"input":{"kind":"session","name":"session-36","value":" max"}},
            {"expected":{"encoded":{"addedMembers":{},"defaultThinkingLevel":"xhigh","fallbackStrategy":"limited","id":"owned-protocol-group","memberEntryIds":[],"name":"Owned protocol group","removedMembers":{},"strategy":"fallback"},"level":"xhigh"},"input":{"kind":"group","name":"group-37","value":"max "}},
            {"expected":{"enabled":true,"encoded":{"thinkingLevel":"xhigh"},"level":"xhigh"},"input":{"kind":"session","name":"session-37","value":"max "}},
            {"expected":{"encoded":{"addedMembers":{},"defaultThinkingLevel":"ultra","fallbackStrategy":"limited","id":"owned-protocol-group","memberEntryIds":[],"name":"Owned protocol group","removedMembers":{},"strategy":"fallback"},"level":"ultra"},"input":{"kind":"group","name":"group-38","value":"ultra"}},
            {"expected":{"enabled":true,"encoded":{"thinkingLevel":"ultra"},"level":"ultra"},"input":{"kind":"session","name":"session-38","value":"ultra"}},
            {"expected":{"encoded":{"addedMembers":{},"defaultThinkingLevel":"xhigh","fallbackStrategy":"limited","id":"owned-protocol-group","memberEntryIds":[],"name":"Owned protocol group","removedMembers":{},"strategy":"fallback"},"level":"xhigh"},"input":{"kind":"group","name":"group-39","value":"ULTRA"}},
            {"expected":{"enabled":true,"encoded":{"thinkingLevel":"xhigh"},"level":"xhigh"},"input":{"kind":"session","name":"session-39","value":"ULTRA"}},
            {"expected":{"encoded":{"addedMembers":{},"defaultThinkingLevel":"xhigh","fallbackStrategy":"limited","id":"owned-protocol-group","memberEntryIds":[],"name":"Owned protocol group","removedMembers":{},"strategy":"fallback"},"level":"xhigh"},"input":{"kind":"group","name":"group-40","value":" ultra"}},
            {"expected":{"enabled":true,"encoded":{"thinkingLevel":"xhigh"},"level":"xhigh"},"input":{"kind":"session","name":"session-40","value":" ultra"}},
            {"expected":{"encoded":{"addedMembers":{},"defaultThinkingLevel":"xhigh","fallbackStrategy":"limited","id":"owned-protocol-group","memberEntryIds":[],"name":"Owned protocol group","removedMembers":{},"strategy":"fallback"},"level":"xhigh"},"input":{"kind":"group","name":"group-41","value":"ultra "}},
            {"expected":{"enabled":true,"encoded":{"thinkingLevel":"xhigh"},"level":"xhigh"},"input":{"kind":"session","name":"session-41","value":"ultra "}},
            {"expected":{"encoded":{"addedMembers":{},"defaultThinkingLevel":"xhigh","fallbackStrategy":"limited","id":"owned-protocol-group","memberEntryIds":[],"name":"Owned protocol group","removedMembers":{},"strategy":"fallback"},"level":"xhigh"},"input":{"kind":"group","name":"group-42","value":"future-level"}},
            {"expected":{"enabled":true,"encoded":{"thinkingLevel":"xhigh"},"level":"xhigh"},"input":{"kind":"session","name":"session-42","value":"future-level"}},
            {"expected":{"encoded":{"addedMembers":{},"defaultThinkingLevel":"xhigh","fallbackStrategy":"limited","id":"owned-protocol-group","memberEntryIds":[],"name":"Owned protocol group","removedMembers":{},"strategy":"fallback"},"level":"xhigh"},"input":{"kind":"group","name":"group-43","value":"FUTURE-LEVEL"}},
            {"expected":{"enabled":true,"encoded":{"thinkingLevel":"xhigh"},"level":"xhigh"},"input":{"kind":"session","name":"session-43","value":"FUTURE-LEVEL"}},
            {"expected":{"encoded":{"addedMembers":{},"defaultThinkingLevel":"xhigh","fallbackStrategy":"limited","id":"owned-protocol-group","memberEntryIds":[],"name":"Owned protocol group","removedMembers":{},"strategy":"fallback"},"level":"xhigh"},"input":{"kind":"group","name":"group-44","value":" future-level"}},
            {"expected":{"enabled":true,"encoded":{"thinkingLevel":"xhigh"},"level":"xhigh"},"input":{"kind":"session","name":"session-44","value":" future-level"}},
            {"expected":{"encoded":{"addedMembers":{},"defaultThinkingLevel":"xhigh","fallbackStrategy":"limited","id":"owned-protocol-group","memberEntryIds":[],"name":"Owned protocol group","removedMembers":{},"strategy":"fallback"},"level":"xhigh"},"input":{"kind":"group","name":"group-45","value":"future-level "}},
            {"expected":{"enabled":true,"encoded":{"thinkingLevel":"xhigh"},"level":"xhigh"},"input":{"kind":"session","name":"session-45","value":"future-level "}},
            {"expected":{"encoded":{"addedMembers":{},"fallbackStrategy":"limited","id":"owned-protocol-group","memberEntryIds":[],"name":"Owned protocol group","removedMembers":{},"strategy":"fallback"},"level":null},"input":{"kind":"group","name":"group-46","value":null}},
            {"expected":{"enabled":false,"encoded":{"thinkingLevel":"off"},"level":"off"},"input":{"kind":"session","name":"session-46","value":null}},
            {"expected":{"error":"typeMismatch","path":["defaultThinkingLevel"]},"input":{"kind":"group","name":"group-47","value":17}},
            {"expected":{"error":"typeMismatch","path":["thinkingLevel"]},"input":{"kind":"session","name":"session-47","value":17}},
            {"expected":{"error":"typeMismatch","path":["defaultThinkingLevel"]},"input":{"kind":"group","name":"group-48","value":true}},
            {"expected":{"error":"typeMismatch","path":["thinkingLevel"]},"input":{"kind":"session","name":"session-48","value":true}},
            {"expected":{"error":"typeMismatch","path":["defaultThinkingLevel"]},"input":{"kind":"group","name":"group-49","value":[]}},
            {"expected":{"error":"typeMismatch","path":["thinkingLevel"]},"input":{"kind":"session","name":"session-49","value":[]}},
            {"expected":{"error":"typeMismatch","path":["defaultThinkingLevel"]},"input":{"kind":"group","name":"group-50","value":{}}},
            {"expected":{"error":"typeMismatch","path":["thinkingLevel"]},"input":{"kind":"session","name":"session-50","value":{}}},
            {"expected":{"encoded":{"addedMembers":{},"fallbackStrategy":"limited","id":"owned-protocol-group","memberEntryIds":[],"name":"Owned protocol group","removedMembers":{},"strategy":"fallback"},"level":null},"input":{"kind":"group","missing":true,"name":"group-missing"}},
            {"expected":{"enabled":false,"encoded":{"thinkingLevel":"off"},"level":"off"},"input":{"kind":"session","missing":true,"name":"session-missing"}},
            {"expected":{"cases":["off","low","medium","high","xhigh","max","ultra"],"enabled":[false,true,true,true,true,true,true],"lessThan":[[false,true,true,true,true,true,true],[false,false,true,true,true,true,true],[false,false,false,true,true,true,true],[false,false,false,false,true,true,true],[false,false,false,false,false,true,true],[false,false,false,false,false,false,true],[false,false,false,false,false,false,false]]},"input":{"kind":"order","name":"thinking-order"}}
        ]
        """#
}
