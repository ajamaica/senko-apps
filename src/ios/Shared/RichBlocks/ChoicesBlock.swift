import Foundation

struct ChoiceOption: Equatable {
    var label: String
    var send: String
}

/// Parsed ```choices fenced block. Contract: src/shared/blocks/choices/README.md.
struct ChoicesBlock: Equatable {
    static let maxBytes = 4096, maxOptions = 6, maxPrompt = 200, maxLabel = 40, maxSend = 500

    var prompt: String?
    var options: [ChoiceOption]
    var multi: Bool

    private struct Raw: Decodable {
        var prompt: String?
        var options: [Failable<RawOption>]?
        var multi: Bool?

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Keys.self)
            prompt = try? c.decode(String.self, forKey: .prompt)
            options = try? c.decode([Failable<RawOption>].self, forKey: .options)
            multi = try? c.decode(Bool.self, forKey: .multi)
        }
        enum Keys: String, CodingKey { case prompt, options, multi }
    }

    private struct RawOption: Decodable {
        var label: String
        var send: String?

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Keys.self)
            label = try c.decode(String.self, forKey: .label)
            send = try? c.decode(String.self, forKey: .send)
        }
        enum Keys: String, CodingKey { case label, send }
    }

    static func parse(_ text: String) -> ChoicesBlock? {
        guard text.utf8.count <= maxBytes, let data = text.data(using: .utf8),
              let raw = try? JSONDecoder().decode(Raw.self, from: data) else { return nil }
        let options = (raw.options ?? []).compactMap(\.value).compactMap { o -> ChoiceOption? in
            let trimmed = o.label.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            let label = String(trimmed.prefix(maxLabel))
            let send = (o.send ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return ChoiceOption(label: label, send: send.isEmpty ? label : String(send.prefix(maxSend)))
        }.prefix(maxOptions)
        guard !options.isEmpty else { return nil }
        let prompt = raw.prompt?.trimmingCharacters(in: .whitespacesAndNewlines)
        return ChoicesBlock(prompt: prompt.flatMap { $0.isEmpty ? nil : String($0.prefix(maxPrompt)) },
                            options: Array(options), multi: raw.multi ?? false)
    }

    /// What the card sends for the chosen options: their `send` values in option order, joined with "; ".
    func text(for indices: Set<Int>) -> String {
        indices.sorted().filter(options.indices.contains).map { options[$0].send }.joined(separator: "; ")
    }
}

/// Which options a choices card sent, per card instance (message id + block body), for this app session.
@MainActor
enum ChoicesLockStore {
    static let maxEntries = 200
    private static var entries: [String: Set<Int>] = [:]
    private static var order: [String] = []

    static func key(messageId: UUID?, body: String) -> String {
        "\(messageId?.uuidString ?? "")\u{0}\(body)"
    }

    static func selection(for key: String) -> Set<Int>? { entries[key] }

    static func lock(_ key: String, selection: Set<Int>) {
        if entries.updateValue(selection, forKey: key) == nil { order.append(key) }
        while order.count > maxEntries { entries.removeValue(forKey: order.removeFirst()) }
    }

    /// Tests only.
    static func reset() {
        entries = [:]
        order = []
    }
}
