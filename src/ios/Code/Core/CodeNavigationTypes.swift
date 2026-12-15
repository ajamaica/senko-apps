import Foundation

// Go to definition and find references (Phase 5 Task 7b): the engine's answers as the editor reads them (senko_code.h,
// SE_LSP_REQUEST "definition" / "references", SE_LSP_PEEK), the per-window back/forward history, and the read-only peek
// of a file outside the project. Every text here that came from a server (previews, a peeked file's text, a file name)
// is untrusted: shown plain with hidden characters visible, never logged, never handed to Senko. Android twin:
// code/core/CodeNavigationTypes.kt.

/// One place a definition or reference answer names.
enum CodeLocation: Equatable, Sendable {
    /// A project file (project-relative path), the range in it, and the line it starts on (the engine's, at most 200
    /// characters, absent when it couldn't be read).
    case project(path: String, range: CodeLspRange, preview: String?)
    /// A file outside the project: an opaque token for `SE_LSP_PEEK` (that client's only) and its file name. Never
    /// previewed, never given to Senko.
    case external(token: String, name: String, range: CodeLspRange)

    var range: CodeLspRange {
        switch self {
        case .project(_, let range, _), .external(_, _, let range): range
        }
    }
}

/// `{"locations","truncated","dropped"}`: at most 2,000 (`truncated` when the server sent more); `dropped` counts the
/// locations Senko doesn't follow (another scheme or host, `..`, control characters). A location that doesn't read is
/// dropped here too, and counted.
struct CodeLocationsAnswer: Decodable, Equatable, Sendable {
    let locations: [CodeLocation]
    let truncated: Bool
    let dropped: Int

    static let maxListed = 2_000

    init(locations: [CodeLocation], truncated: Bool = false, dropped: Int = 0) {
        self.locations = locations
        self.truncated = truncated
        self.dropped = dropped
    }

    private enum CodingKeys: String, CodingKey { case locations, truncated, dropped }

    private struct Raw: Decodable {
        let location: CodeLocation?
        private enum Keys: String, CodingKey { case path, range, preview, external, name }
        init(from decoder: Decoder) throws {
            guard let c = try? decoder.container(keyedBy: Keys.self), let range = try? c.decode(CodeLspRange.self, forKey: .range) else {
                location = nil
                return
            }
            if let path = try? c.decode(String.self, forKey: .path), !path.isEmpty {
                location = .project(path: path, range: range, preview: try? c.decodeIfPresent(String.self, forKey: .preview))
            } else if let token = try? c.decode(String.self, forKey: .external), !token.isEmpty,
                      let name = try? c.decode(String.self, forKey: .name) {
                location = .external(token: token, name: name, range: range)
            } else {
                location = nil
            }
        }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let raw = try c.decode([Raw].self, forKey: .locations)
        let read = raw.compactMap(\.location)
        // Never more than the engine's cap, whatever an answer holds.
        locations = Array(read.prefix(Self.maxListed))
        truncated = ((try? c.decodeIfPresent(Bool.self, forKey: .truncated)) ?? false) || read.count > Self.maxListed
        dropped = max(0, (try? c.decodeIfPresent(Int.self, forKey: .dropped)) ?? 0) + (raw.count - read.count)
    }
}

/// A definition or references answer on the locations panel: which request it was, the client that answered (its
/// tokens are its own), and the answer.
struct CodeLocationsShown: Equatable, Identifiable {
    enum Kind: Equatable { case definitions, references }

    let id = UUID()
    let kind: Kind
    let client: UInt64?
    let answer: CodeLocationsAnswer
    /// Grouped once, when the answer arrives (never on each draw).
    let groups: [Group]

    init(kind: Kind, client: UInt64?, answer: CodeLocationsAnswer) {
        self.kind = kind
        self.client = client
        self.answer = answer
        groups = Self.grouped(answer)
    }

    static func == (a: CodeLocationsShown, b: CodeLocationsShown) -> Bool { a.id == b.id && a.answer == b.answer }

    /// The rows by file, in the answer's order of first appearance: project files first, outside files after.
    struct Group: Equatable, Identifiable {
        let id: String
        /// A project path, or nil for a file outside the project (`name` is its file name).
        let path: String?
        let name: String
        let rows: [(number: Int, location: CodeLocation)]

        static func == (a: Group, b: Group) -> Bool {
            a.id == b.id && a.rows.map(\.number) == b.rows.map(\.number) && a.rows.map(\.location) == b.rows.map(\.location)
        }
    }

    private static func grouped(_ answer: CodeLocationsAnswer) -> [Group] {
        var order: [String] = []
        var rows: [String: [(Int, CodeLocation)]] = [:]
        var names: [String: (String?, String)] = [:]
        for (number, location) in answer.locations.enumerated() {
            let key: String
            switch location {
            case .project(let path, _, _):
                key = "p:" + path
                names[key] = (path, path)
            case .external(let token, let name, _):
                key = "x:" + token
                names[key] = (nil, name)
            }
            if rows[key] == nil { order.append(key) }
            rows[key, default: []].append((number, location))
        }
        let sorted = order.filter { $0.hasPrefix("p:") } + order.filter { $0.hasPrefix("x:") }
        return sorted.map { key in
            Group(id: key, path: names[key]?.0, name: names[key]?.1 ?? "", rows: (rows[key] ?? []).map { (number: $0.0, location: $0.1) })
        }
    }
}

/// One place in the per-window navigation history: a project file and where its caret was.
struct CodeNavigationStep: Equatable, Sendable {
    let path: String
    let selection: CodeSel
    let scrollLine: UInt32
}

/// Back and forward through the places definitions took the person, per window (one per workspace): a jump records
/// where it left from; Back returns there and keeps the place it left for Forward; a new jump clears Forward. Bounded.
/// Android twin: code/core/CodeNavigationTypes.kt `CodeNavigationHistory`.
struct CodeNavigationHistory: Equatable, Sendable {
    static let limit = 50

    private(set) var back: [CodeNavigationStep] = []
    private(set) var forward: [CodeNavigationStep] = []

    var canGoBack: Bool { !back.isEmpty }
    var canGoForward: Bool { !forward.isEmpty }

    /// A jump left `from`: it goes on the back list (not twice in a row), and Forward is forgotten.
    mutating func leave(_ from: CodeNavigationStep) {
        if back.last != from { back.append(from) }
        if back.count > Self.limit { back.removeFirst(back.count - Self.limit) }
        forward = []
    }

    /// Back from `current`: the place to show, `current` kept for Forward. Nil with nothing to go back to.
    mutating func goBack(from current: CodeNavigationStep?) -> CodeNavigationStep? {
        guard let step = back.popLast() else { return nil }
        if let current { forward.append(current) }
        return step
    }

    /// Forward from `current`: the place to show, `current` kept for Back.
    mutating func goForward(from current: CodeNavigationStep?) -> CodeNavigationStep? {
        guard let step = forward.popLast() else { return nil }
        if let current { back.append(current) }
        return step
    }

    /// The next Back (`back`) or Forward step couldn't be opened (its file is gone): it leaves the history, and nothing
    /// is added to the other list.
    mutating func drop(back: Bool) {
        if back { _ = self.back.popLast() } else { _ = forward.popLast() }
    }

    /// A file moved or was renamed: its steps follow it.
    mutating func renamed(from: String, to: String) {
        func move(_ step: CodeNavigationStep) -> CodeNavigationStep {
            guard codePath(step.path, isWithin: from) else { return step }
            return CodeNavigationStep(path: to + step.path.dropFirst(from.count), selection: step.selection, scrollLine: step.scrollLine)
        }
        back = back.map(move)
        forward = forward.map(move)
    }
}

/// A file outside the project, read from the build machine by the person's tap (`SE_LSP_PEEK`): shown read-only as plain
/// text, never saved, never added to the project, never searchable by Senko's tools, never in any context sent to Senko,
/// and gone when its tab closes. One at a time.
struct CodePeekTab: Equatable, Identifiable {
    enum State: Equatable {
        case loading
        /// The file's lines as drawn: every hidden, bidi or control character a visible escape, tabs as spaces; and the
        /// location's range in those drawn lines.
        case ready(lines: [String], selection: CodeSel)
        case failed(String)
    }

    let id = UUID()
    /// The display file name (the engine's; untrusted).
    let name: String
    let range: CodeLspRange
    var state: State

    /// The engine reads at most 1 MiB; never more is kept here, whatever an answer holds.
    static let maxBytes = 1 << 20

    /// The file's text as the peek draws it, line by line: cut at `maxBytes`, every hidden character escaped
    /// (`CodeServerText`), so what is drawn is what the file holds and nothing in it can reorder or hide text; and
    /// `range` moved onto the drawn lines (clamped into them).
    static func shown(_ text: String, range: CodeLspRange) -> (lines: [String], selection: CodeSel) {
        let kept = CodeServerText.cut(text, bytes: maxBytes)
        let normalized = kept.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let raw = normalized.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        func place(_ point: CodeLspPoint) -> CodePos {
            let line = min(Int(point.line), raw.count - 1)
            let col = point.line > UInt32(line) ? UInt32(raw[line].utf16.count) : point.character
            return CodePos(line: UInt32(line), col: shownColumn(col, in: raw[line]))
        }
        let selection = CodeSel(anchor: place(range.start), head: place(range.end))
        return (raw.map(shownLine), selection)
    }

    /// One line as drawn (no line breaks in it).
    static func shownLine(_ line: String) -> String {
        CodeServerText.shown(line, bytes: maxBytes)
    }

    /// The drawn column of the file's column `col` on `line` (UTF-16): the escapes before it move it.
    static func shownColumn(_ col: UInt32, in line: String) -> UInt32 {
        let utf16 = Array(line.utf16)
        let end = min(Int(col), utf16.count)
        let prefix = String(decoding: utf16[0..<end], as: UTF16.self)
        return UInt32(shownLine(prefix).utf16.count)
    }
}
