import Foundation

/// Shared projection for providers that consume JSON tool definitions. Dialects
/// control schema fields and wrapping without changing tool or parameter identity.
enum AgentToolJSONEncoder {
    enum Format: Equatable { case chatCompletions, responses, gemini }

    static func encode(_ tools: [AgentToolDefinition], format: Format) -> [[String: Any]] {
        tools.map { tool in
            var definition: [String: Any] = [
                "name": tool.name, "description": tool.description,
                "parameters": parameters(tool, format: format),
            ]
            switch format {
            case .chatCompletions:
                return ["type": "function", "function": definition]
            case .responses:
                definition["type"] = "function"
                return definition
            case .gemini:
                return definition
            }
        }
    }

    private static func parameters(_ tool: AgentToolDefinition, format: Format) -> [String: Any] {
        let properties = tool.parameters.mapValues { parameter -> [String: Any] in
            var fields: [String: Any] = [
                "type": typeName(parameter.type, format: format),
                "description": parameter.description,
            ]
            if let values = parameter.enumValues {
                if format == .gemini {
                    fields["description"] = parameter.description + " (values: " + values.joined(separator: ", ") + ")"
                } else {
                    fields["enum"] = values
                }
            }
            return fields
        }
        var schema: [String: Any] = [
            "type": format == .gemini ? "OBJECT" : "object",
            "properties": properties, "required": tool.required,
        ]
        if format == .gemini, let order = tool.propertyOrdering { schema["propertyOrdering"] = order }
        return schema
    }

    private static func typeName(_ type: AgentParamType, format: Format) -> String {
        guard format == .gemini else { return type.rawValue }
        switch type {
        case .string: return "STRING"
        case .integer: return "INTEGER"
        case .boolean: return "BOOLEAN"
        }
    }
}
