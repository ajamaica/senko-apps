import Foundation

enum AgentParamType: String, Sendable { case string, integer, boolean }
struct AgentToolParam: Sendable {
    let type: AgentParamType
    let description: String
    let enumValues: [String]?
    init(type: AgentParamType, description: String, enumValues: [String]? = nil) {
        self.type = type; self.description = description; self.enumValues = enumValues
    }
}

struct AgentToolDefinition: Sendable {
    let name: String
    let description: String
    let parameters: [String: AgentToolParam]
    let required: [String]
    let propertyOrdering: [String]?
    init(name: String, description: String, parameters: [String: AgentToolParam], required: [String], propertyOrdering: [String]? = nil) {
        self.name = name; self.description = description; self.parameters = parameters
        self.required = required; self.propertyOrdering = propertyOrdering
    }
}

