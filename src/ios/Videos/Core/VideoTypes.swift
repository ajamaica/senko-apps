import Foundation

indirect enum VideoJSON: Codable, Sendable, Equatable {
    case object([String: VideoJSON]), array([VideoJSON]), string(String), integer(Int64), number(Double), bool(Bool), null
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(Int64.self) { self = .integer(v) }
        else if let v = try? c.decode(Double.self) { self = .number(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode([VideoJSON].self) { self = .array(v) }
        else { self = .object(try c.decode([String: VideoJSON].self)) }
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self { case .object(let v): try c.encode(v); case .array(let v): try c.encode(v); case .string(let v): try c.encode(v)
        case .integer(let v): try c.encode(v); case .number(let v): try c.encode(v); case .bool(let v): try c.encode(v); case .null: try c.encodeNil() }
    }
    subscript(_ key: String) -> VideoJSON { if case .object(let v) = self { v[key] ?? .null } else { .null } }
    var array: [VideoJSON] { if case .array(let v) = self { v } else { [] } }
    var object: [String: VideoJSON] { if case .object(let v) = self { v } else { [:] } }
    var text: String { if case .string(let v) = self { v } else { "" } }
    var int: Int64 { if case .integer(let v) = self { v } else { 0 } }
    var double: Double { switch self { case .integer(let v): Double(v); case .number(let v): v; default: 0 } }
    var flag: Bool { if case .bool(let v) = self { v } else { false } }
    var mediaName: String { let name = self["name"].text; let parts = name.components(separatedBy: "__"); return parts.count > 1 && UUID(uuidString: parts[0]) != nil ? parts.dropFirst().joined(separator: "__") : name }
    func data() throws -> Data { let encoder = JSONEncoder(); encoder.outputFormatting = .sortedKeys; return try encoder.encode(self) }
}

struct VideoCommand: Codable, Identifiable, Sendable {
    let id: String; let label: String; let supported: Bool; let enabled: Bool; let reason: String?; let fields: [VideoField]
}
struct VideoField: Codable, Identifiable, Sendable {
    let name: String; let kind: String; let optional: Bool; let choices: [String]; let children: [VideoField]; let defaultValue: VideoJSON
    var id: String { name }
    enum CodingKeys: String, CodingKey { case name, kind, optional, choices, children; case defaultValue = "default" }
}
struct VideoProject: Identifiable, Sendable { let id: UUID; let title: String; let modified: Date; let root: URL; let duration: Double; let thumbnail: URL }
