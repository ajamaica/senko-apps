import Foundation
import CoreFoundation

extension AIChatViewModel {
    struct ToolArgsRepairOutcome {
        var args: [String: Any]
        var repairs: [String]
    }

    nonisolated static let preflightNonBlockingFields: Set<String> = ["tool_title"]
    nonisolated static let preflightEmptyStringAllowedFields: [String: Set<String>] = [
        "file_edit": ["new_string"]
    ]

    nonisolated static func preflightEmptyStringAllowed(tool: String, field: String) -> Bool {
        preflightEmptyStringAllowedFields[tool]?.contains(field) == true
    }

    nonisolated static func preflightValidateToolCall(
        name: String, args: [String: Any], tools: [AgentToolDefinition]
    ) -> String? {
        guard let schema = tools.first(where: { $0.name == name }) else { return nil }
        let required = schema.required.filter { !preflightNonBlockingFields.contains($0) }
        if args.isEmpty, !required.isEmpty {
            return "Tool '\(name)' was called with empty arguments {} but requires: \(required.joined(separator: ", "))."
        }
        let missing = required.filter { field in
            guard let value = args[field], !(value is NSNull) else { return true }
            guard let text = value as? String else { return false }
            return text.isEmpty && !preflightEmptyStringAllowed(tool: name, field: field)
        }
        return missing.isEmpty ? nil : "Tool '\(name)' is missing required parameter(s): \(missing.joined(separator: ", "))."
    }

    static func repairToolArgs(
        name: String, args: [String: Any], rawTail: String?, tools: [AgentToolDefinition]
    ) -> ToolArgsRepairOutcome {
        var result = ToolArgsRepairOutcome(args: args, repairs: [])
        guard let schema = tools.first(where: { $0.name == name }) else { return result }

        if args.isEmpty, let raw = rawTail?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            for ending in ["", "\"", "\"}", "\"]}", "}", "}}", "]}", "]}}", "]", "]]"] {
                if let recovered = ToolArgumentsJSON.object(raw + ending) {
                    result.args = recovered
                    result.repairs.append("truncation+" + (ending.isEmpty ? "noop" : ending))
                    break
                }
            }
        }

        for field in schema.required {
            guard let value = result.args[field] else { continue }
            if value is NSNull {
                result.args.removeValue(forKey: field)
                result.repairs.append("null-strip:\(field)")
                continue
            }
            if value is String || value is [Any] || value is [String: Any] { continue }
            let text: String
            if let number = value as? NSNumber {
                text = CFGetTypeID(number) == CFBooleanGetTypeID()
                    ? (number.boolValue ? "true" : "false") : number.stringValue
            } else {
                text = String(describing: value)
            }
            if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                result.args[field] = text
                result.repairs.append("type-coerce:\(field)")
            }
        }

        for field in schema.required where result.args[field] == nil {
            let candidate = result.args.keys.sorted().first {
                schema.parameters[$0] == nil && toolArgumentSpellingMatches($0, field)
            }
            if let candidate {
                result.args[field] = result.args.removeValue(forKey: candidate)
                result.repairs.append("fuzzy:\(candidate)->\(field)")
            }
        }
        return result
    }

    // At most one insertion, removal or substitution, measured in Characters.
    private static func toolArgumentSpellingMatches(_ supplied: String, _ expected: String) -> Bool {
        let left = Array(supplied.lowercased()), right = Array(expected.lowercased())
        guard abs(left.count - right.count) <= 1 else { return false }
        var i = 0, j = 0, edits = 0
        while i < left.count && j < right.count {
            if left[i] == right[j] { i += 1; j += 1; continue }
            edits += 1
            if edits > 1 { return false }
            if left.count >= right.count { i += 1 }
            if right.count >= left.count { j += 1 }
        }
        return edits + (left.count - i) + (right.count - j) <= 1
    }
}
