import Foundation

struct ThinkingRule: Identifiable, Equatable, Sendable {
    enum Kind: String, Sendable { case custom, officialVendor, providerTypeDefault }
    enum Scope: Equatable, Sendable {
        case allModels
        case modelPattern(String)

        func matches(_ modelId: String) -> Bool {
            switch self {
            case .allModels: true
            case .modelPattern(let pattern): Self.glob(pattern, matches: modelId)
            }
        }
        static func glob(_ pattern: String, matches input: String) -> Bool {
            func normalized(_ value: String) -> String { value.lowercased().replacingOccurrences(of: ".", with: "-") }
            let pattern = normalized(pattern), input = normalized(input)
            guard pattern.contains("*") else { return pattern == input }
            let pieces = pattern.components(separatedBy: "*")
            guard input.hasPrefix(pieces[0]) else { return false }
            var cursor = input.index(input.startIndex, offsetBy: pieces[0].count)
            for piece in pieces.dropFirst().dropLast() where !piece.isEmpty {
                guard let found = input.range(of: piece, range: cursor..<input.endIndex) else { return false }
                cursor = found.upperBound
            }
            return input[cursor...].hasSuffix(pieces.last!)
        }
    }
    var id: String
    var kind: Kind
    var scope: Scope
    var wireFormat: ThinkingWireFormat?
    var reasoningEcho: ReasoningEchoPolicy?
    var label: String
    var isEditable: Bool { kind == .custom }

    init(kind: Kind, scope: Scope, wireFormat: ThinkingWireFormat?, reasoningEcho: ReasoningEchoPolicy? = nil, label: String, id: String? = nil) {
        self.kind = kind; self.scope = scope; self.wireFormat = wireFormat
        self.reasoningEcho = reasoningEcho; self.label = label
        self.id = id ?? (kind == .custom ? UUID().uuidString : "builtin:\(label):\(scope.persistedKind):\(scope.persistedPattern ?? "*")")
    }
}
