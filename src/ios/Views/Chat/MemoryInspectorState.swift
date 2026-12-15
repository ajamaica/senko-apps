import Foundation

/// Presentation values; no chat, sync or UI framework dependencies.
enum MemoryInspector {
    struct File: Identifiable {
        var id: String { name }
        let name: String
        let daysAgo: Int?
        let text: String
        var lines: Int { text.isEmpty ? 0 : text.components(separatedBy: "\n").count }
        var available: Int { daysAgo == nil ? lines : min(200, lines) }
    }

    struct Activity: Identifiable {
        let id: UUID
        let title: String
        let output: String
        let isWrite: Bool
        var written: String?
        let keywords: String?

        init(id: UUID, action: String, title: String?, output: String, arguments: String?) {
            self.id = id
            self.title = title ?? action
            self.output = output
            isWrite = action == "memory_write"
            let object = arguments.flatMap { $0.data(using: .utf8) }
                .flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
            written = isWrite ? object?["content"] as? String : nil
            keywords = isWrite ? nil : object?["keywords"] as? String
        }

        var preview: String {
            if let written, isWrite {
                return String((written.components(separatedBy: "\n").first { !$0.isEmpty } ?? "").prefix(100))
            }
            if !isWrite {
                let lines = output.components(separatedBy: "\n").filter { !$0.isEmpty }
                if let keywords, !keywords.isEmpty {
                    let count = lines.filter { $0.hasPrefix("---") || $0.hasPrefix("## ") }.count
                    return count == 0 ? AppLocalized("Search: \(keywords)")
                        : AppLocalized("Search: \(keywords) (\(count) files)")
                }
                return String((lines.first ?? "").prefix(100))
            }
            return String(output.prefix(100))
        }
    }

    struct Editor {
        private(set) var saved: String
        var draft: String?
        init(_ text: String) { saved = text }
        mutating func begin() { draft = saved }
        mutating func cancel() { draft = nil }
        mutating func commit() {
            guard let draft else { return }
            saved = draft
            self.draft = nil
        }
    }
}

/// Native file adapter. The injected root/clock also allow tests without user data.
struct MemoryInspectorFiles {
    let root: URL
    var now: Date = Date()

    func name(daysAgo: Int) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: now.addingTimeInterval(-86400 * Double(daysAgo))) + ".md"
    }

    /// For showing: a link the guest left, or a file that could not be read, shows as empty.
    func read(_ name: String) -> String {
        GuestFolderFile.text(at: root.appendingPathComponent(name)) ?? ""
    }

    /// For a rewrite: "" when nothing or a link is there; throws when the file is
    /// there but was not read (too large, not UTF-8), so it is never rewritten from empty.
    func readForUpdate(_ name: String) throws -> String {
        try GuestFolderFile.textForUpdate(at: root.appendingPathComponent(name))
    }

    func context() -> [MemoryInspector.File] {
        var files = ["SOUL.md", "GLOBAL.md"].map { MemoryInspector.File(name: $0, daysAgo: nil, text: read($0)) }
        let recent = (0..<30).lazy.compactMap { day -> MemoryInspector.File? in
            let file = name(daysAgo: day)
            let text = read(file)
            return text.isEmpty ? nil : MemoryInspector.File(name: file, daysAgo: day, text: text)
        }.prefix(3)
        files.append(contentsOf: recent)
        return files
    }

    func save(_ name: String, text: String) throws {
        // The guest can write this folder: a link at the name is replaced, never written through.
        try GuestFolderFile.write(Data(text.utf8), to: root.appendingPathComponent(name))
    }

    enum Failure: LocalizedError {
        case missing, empty
        var errorDescription: String? {
            switch self {
            case .missing: return AppLocalized("Entry not found in recent daily logs.")
            case .empty: return AppLocalized("No written content to revoke.")
            }
        }
    }

    /// Nil replacement removes a complete entry; otherwise only its body changes.
    func mutate(_ original: String, replacement: String?) throws -> String {
        let target = original.trimmingCharacters(in: .whitespacesAndNewlines)
        if replacement == nil && target.isEmpty { throw Failure.empty }
        for file in [name(daysAgo: 0), name(daysAgo: 1)] {
            let text = try readForUpdate(file)
            guard let changed = Self.replacing(text, target: target, replacement: replacement) else { continue }
            try save(file, text: changed)
            return file
        }
        throw Failure.missing
    }

    static func replacing(_ text: String, target: String, replacement: String?) -> String? {
        // A boundary is the timestamp comment and its LF, not a Markdown heading.
        let marker = try! NSRegularExpression(pattern: #"<!-- \d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2} -->\n"#)
        let source = text as NSString
        let boundaries = marker.matches(in: text, range: NSRange(location: 0, length: source.length)).map(\.range)
        let ends = boundaries.dropFirst().map(\.location) + [source.length]
        for (header, end) in zip(boundaries, ends) {
            let body = NSRange(location: NSMaxRange(header), length: end - NSMaxRange(header))
            guard source.substring(with: body).trimmingCharacters(in: .whitespacesAndNewlines) == target else { continue }
            let range = replacement == nil ? NSRange(location: header.location, length: end - header.location) : body
            return source.replacingCharacters(in: range, with: replacement.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) + "\n\n" } ?? "")
        }
        return nil
    }
}
