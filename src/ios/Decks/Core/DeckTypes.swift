import Foundation

indirect enum DeckValue: Codable, Sendable, Equatable, Hashable {
    case object([String: DeckValue]), array([DeckValue]), string(String), number(Double), bool(Bool), null
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(Double.self) { self = .number(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode([DeckValue].self) { self = .array(v) }
        else { self = .object(try c.decode([String: DeckValue].self)) }
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .object(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        case .string(let v): try c.encode(v)
        case .number(let v): try c.encode(v)
        case .bool(let v): try c.encode(v)
        case .null: try c.encodeNil()
        }
    }
    subscript(_ key: String) -> DeckValue { if case .object(let v) = self { return v[key] ?? .null }; return .null }
    var array: [DeckValue] { if case .array(let v) = self { return v }; return [] }
    var text: String { if case .string(let v) = self { return v }; return "" }
    var number: Double { if case .number(let v) = self { return v }; return 0 }
    var flag: Bool { if case .bool(let v) = self { return v }; return false }
    func data() throws -> Data { try JSONEncoder().encode(self) }
}
/// A presentation file in the Documents folder; `id` stays with it across renames.
struct DeckProject: Identifiable, Sendable, Hashable {
    let id: UUID
    var title: String
    var modified: Date
    var url: URL
}
struct DeckSnapshot: Sendable {
    let projectID: UUID
    let title: String
    let state: DeckValue
    let png: Data
    let commands: DeckValue
    let catalog: DeckValue
}
struct DeckGestureSnapshot: Sendable { let state: DeckValue; let png: Data }
struct DeckShowSnapshot: Sendable { let state: DeckValue; let png: Data; let next: Data }

extension Notification.Name {
    static let senkoDecksChanged = Notification.Name("SenkoDecksChanged")
    static let senkoDecksOpen = Notification.Name("SenkoDecksOpen")
}

extension Notification {
    /// A request to open a presentation; `session` is the chat that asked, so only its window shows it.
    static func senkoDecksOpen(_ project: UUID, from session: String?, ask: Bool = false) -> Notification {
        var info: [String: Any] = [:]
        if let session { info["origin"] = session }
        if ask { info["ask"] = true }
        return Notification(name: .senkoDecksOpen, object: project, userInfo: info.isEmpty ? nil : info)
    }
}

func senkoDecksOpenOrigin(_ note: Notification) -> String? { note.userInfo?["origin"] as? String }

/// The request came from a document chat: the editor opens with Ask Senko's panel.
func senkoDecksOpenAsk(_ note: Notification) -> Bool { note.userInfo?["ask"] as? Bool == true }
