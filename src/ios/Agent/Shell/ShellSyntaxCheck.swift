import Foundation

enum BashismDetector {
    enum Tier: String { case S, E, T1 }
    struct Rule {
        let name: String
        let tier: Tier
        let regex: NSRegularExpression
        let behaviorNote: String
        let fixHint: String
    }
    struct Hit {
        let line: Int
        let ruleName: String
        let tier: Tier
        let matchedText: String
        let behaviorNote: String
        let fixHint: String
    }
    struct Result {
        let hits: [Hit]
        var needsBash: Bool { !hits.isEmpty }
        var mustSwitchInterpreter: Bool { hits.contains { $0.tier != .T1 } }
        var hasSilent: Bool { hits.contains { $0.tier == .S } }
    }
    private static let configuredRules: [Rule] = {
        guard let url = Bundle.main.url(forResource: "bashism_rules", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let rows = object["rules"] as? [[String: Any]] else { return [] }
        return rows.compactMap { row in
            guard let name = row["name"] as? String, let rawTier = row["tier"] as? String,
                  let tier = Tier(rawValue: rawTier), let pattern = row["pattern"] as? String,
                  let regex = try? NSRegularExpression(pattern: pattern),
                  let note = row["behaviorNote"] as? String, let hint = row["fixHint"] as? String else { return nil }
            return Rule(name: name, tier: tier, regex: regex, behaviorNote: note, fixHint: hint)
        }
    }()
    static let rulesByName = Dictionary(configuredRules.map { ($0.name, $0) }, uniquingKeysWith: { _, last in last })

    static func shellLayerLines(_ script: String) -> [(line: Int, text: String?)] {
        var pendingDelimiters: [String] = []
        return script.components(separatedBy: "\n").enumerated().map { offset, text in
            if let delimiter = pendingDelimiters.first {
                if text.trimmingCharacters(in: .whitespaces) == delimiter { pendingDelimiters.removeFirst() }
                return (offset + 1, nil)
            }
            // Match the established lexical contract, including recognition in
            // quoted/comment text. This is a detector, not a shell parser.
            let characters = Array(text)
            var cursor = 0
            while cursor + 1 < characters.count {
                guard characters[cursor] == "<", characters[cursor + 1] == "<" else { cursor += 1; continue }
                var start = cursor + 2
                if start < characters.count, characters[start] == "-" { start += 1 }
                while start < characters.count && (characters[start] == " " || characters[start] == "\t") { start += 1 }
                if start < characters.count && (characters[start] == "'" || characters[start] == "\"") { start += 1 }
                var end = start
                while end < characters.count && characters[end].unicodeScalars.allSatisfy({
                    (48...57).contains($0.value) || (65...90).contains($0.value) || (97...122).contains($0.value) || $0.value == 95
                }) { end += 1 }
                if end > start { pendingDelimiters.append(String(characters[start..<end])); cursor = end }
                else { cursor += 1 }
            }
            return (offset + 1, text)
        }
    }

    static func detect(_ script: String, fuseMs: Double = 50) -> Result {
        let started = ProcessInfo.processInfo.systemUptime
        var hits: [Hit] = []
        for row in shellLayerLines(script) {
            guard let text = row.text else { continue }
            for rule in configuredRules {
                if (ProcessInfo.processInfo.systemUptime - started) * 1000 >= fuseMs { return Result(hits: hits) }
                if rule.regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil {
                    hits.append(Hit(line: row.line, ruleName: rule.name, tier: rule.tier,
                                    matchedText: text.trimmingCharacters(in: .whitespaces),
                                    behaviorNote: rule.behaviorNote, fixHint: rule.fixHint))
                }
            }
        }
        return Result(hits: hits)
    }
}
