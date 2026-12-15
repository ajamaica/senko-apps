import Foundation

/// Everything a Senko Code shortcut, keyboard-bar key or palette row can run: one id per shortcut and bar key
/// (spec §4.3; Phase 2 Task 9). Raw values are the `command`s of src/shared/code/shortcuts/cases.json and the bar's ids
/// in src/shared/code/ui/keyboard-bar.json. The palette lists them in this order. Android twin: code/core/CodeShortcuts.kt.
enum CodeCommandID: String, CaseIterable, Sendable {
    case quickOpen, commandPalette, projectSearch, find, replace
    case toggleComment, moveLineUp, moveLineDown, duplicateLine, selectNextMatch, indent, outdent
    case save, closeTab, nextTab, previousTab, undo, redo
    case goToDefinition, codeActions, askSenko
    // Phase 5: the file's outline (on this device) and the language-server sheet; the hover card at the caret (the
    // keyboard bar's Info key) and Problems.
    case outline, languageServer, hover, problems
    // Phase 5 Tasks 7b–9b: references and this window's back/forward through definitions; rename, formatting and
    // organize imports (code actions are above).
    case findReferences, navigateBack, navigateForward, rename, formatDocument, organizeImports
    // The keyboard bar's own keys (Tab, inserts through SE_COMMAND, caret moves).
    case tab, braceOpen, braceClose, parenOpen, parenClose, bracketOpen, bracketClose, quote, semicolon
    case caretLeft, caretRight, caretUp, caretDown
}

/// The hardware-keyboard shortcuts, read from the bundled src/shared/code/shortcuts/cases.json (one file for both
/// apps; `CodeShortcutsTests` holds them equal). `primary` is ⌘ here and Ctrl on Android; `alt` is ⌥.
enum CodeShortcuts {
    enum Modifier: String, Sendable { case primary, shift, alt }

    struct Shortcut: Equatable, Sendable {
        var id: String
        /// The key's own character, lowercase, or a name: up, down, left, right, f2, f12.
        var key: String
        var modifiers: Set<Modifier>
        var command: CodeCommandID
        /// A working alternate that the overlay and the palette don't list.
        var hidden = false
        var platforms: Set<String> = ["ios", "android"]
        /// Platforms whose own key handling runs it (iOS: ⌘Z and ⇧⌘Z reach `EngineUndoManager` through UIKit).
        var system: Set<String> = []
    }

    /// The Senko Code phase this build ships (bar keys of a later phase stay hidden, and so do keys whose command is
    /// `unavailable` yet).
    static let phase = 5

    /// The one place that decides what runs now (listed, shown disabled while in it). Empty since Phase 5's last editor
    /// commands landed (iOS-C); a command that needs a running server says so when it runs without one.
    static let unavailable: Set<CodeCommandID> = []

    static func isAvailable(_ id: CodeCommandID) -> Bool { !unavailable.contains(id) }

    /// The bundled table (`shortcuts/cases.json`).
    static let all: [Shortcut] = Bundle.main.url(forResource: "cases", withExtension: "json", subdirectory: "shortcuts")
        .flatMap { try? Data(contentsOf: $0) }.map(parse) ?? []

    /// The `shortcuts` of a cases file; an entry naming an unknown command or modifier is left out.
    static func parse(_ data: Data) -> [Shortcut] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entries = root["shortcuts"] as? [[String: Any]] else { return [] }
        return entries.compactMap { entry in
            guard let id = entry["id"] as? String, let key = entry["key"] as? String,
                  let names = entry["modifiers"] as? [String], let raw = entry["command"] as? String,
                  let command = CodeCommandID(rawValue: raw) else { return nil }
            let modifiers = names.compactMap(Modifier.init(rawValue:))
            guard modifiers.count == names.count else { return nil }
            return Shortcut(id: id, key: key, modifiers: Set(modifiers), command: command, hidden: entry["hidden"] as? Bool ?? false,
                            platforms: Set(entry["platforms"] as? [String] ?? ["ios", "android"]),
                            system: Set(entry["system"] as? [String] ?? []))
        }
    }

    /// The command for a key on `platform` ("ios" / "android"); the modifiers must match exactly. Alternates match.
    static func match(key: String, modifiers: Set<Modifier>, platform: String) -> CodeCommandID? {
        let key = key.lowercased()
        return all.first { $0.key == key && $0.modifiers == modifiers && $0.platforms.contains(platform) }?.command
    }

    /// The listed shortcut of `id` on `platform` (what the palette shows), if it has one.
    static func listed(_ id: CodeCommandID, platform: String = "ios") -> Shortcut? {
        all.first { $0.command == id && !$0.hidden && $0.platforms.contains(platform) }
    }

    /// How the iPad writes a chord: ⌥⇧⌘ order, then the key (arrows as arrows, F12, letters uppercase).
    static func label(_ shortcut: Shortcut) -> String {
        var out = ""
        if shortcut.modifiers.contains(.alt) { out += "⌥" }
        if shortcut.modifiers.contains(.shift) { out += "⇧" }
        if shortcut.modifiers.contains(.primary) { out += "⌘" }
        switch shortcut.key {
        case "up": out += "↑"
        case "down": out += "↓"
        case "left": out += "←"
        case "right": out += "→"
        case "f12": out += "F12"
        case "f2": out += "F2"
        default: out += shortcut.key.uppercased()
        }
        return out
    }

    /// A held key repeats; these run once per press (opening a sheet, saving, closing, a toggle).
    static func repeats(_ id: CodeCommandID) -> Bool {
        switch id {
        case .quickOpen, .commandPalette, .projectSearch, .find, .replace, .toggleComment, .save, .closeTab,
             .goToDefinition, .codeActions, .askSenko, .outline, .languageServer, .hover, .problems, .findReferences, .rename,
             .formatDocument, .organizeImports: false
        default: true
        }
    }

    /// The localized title: the key-command overlay, the palette row and the bar key's label.
    static func title(_ id: CodeCommandID) -> String {
        switch id {
        case .quickOpen: AppLocalized("Go to file")
        case .commandPalette: AppLocalized("Command palette")
        case .projectSearch: AppLocalized("Search in project")
        case .find: AppLocalized("Find")
        case .replace: AppLocalized("Replace")
        case .toggleComment: AppLocalized("Toggle comment")
        case .moveLineUp: AppLocalized("Move line up")
        case .moveLineDown: AppLocalized("Move line down")
        case .duplicateLine: AppLocalized("Duplicate line")
        case .selectNextMatch: AppLocalized("Select next match")
        case .indent: AppLocalized("Indent")
        case .outdent: AppLocalized("Outdent")
        case .save: AppLocalized("Save now")
        case .closeTab: AppLocalized("Close tab")
        case .nextTab: AppLocalized("Next tab")
        case .previousTab: AppLocalized("Previous tab")
        case .undo: AppLocalized("Undo")
        case .redo: AppLocalized("Redo")
        case .goToDefinition: AppLocalized("Go to definition")
        case .codeActions: AppLocalized("Code actions")
        case .askSenko: AppLocalized("Ask Senko")
        case .outline: AppLocalized("Outline")
        case .languageServer: AppLocalized("Language server…")
        case .hover: AppLocalized("Show info")
        case .problems: AppLocalized("Problems")
        case .findReferences: AppLocalized("Find references")
        case .navigateBack: AppLocalized("Go back")
        case .navigateForward: AppLocalized("Go forward")
        case .rename: AppLocalized("Rename symbol…")
        case .formatDocument: AppLocalized("Format document")
        case .organizeImports: AppLocalized("Organize imports")
        case .tab: AppLocalized("Tab (key)")
        case .braceOpen: AppLocalized("Open brace")
        case .braceClose: AppLocalized("Close brace")
        case .parenOpen: AppLocalized("Open parenthesis")
        case .parenClose: AppLocalized("Close parenthesis")
        case .bracketOpen: AppLocalized("Open bracket")
        case .bracketClose: AppLocalized("Close bracket")
        case .quote: AppLocalized("Quote (key)")
        case .semicolon: AppLocalized("Semicolon")
        case .caretLeft: AppLocalized("Left (arrow key)")
        case .caretRight: AppLocalized("Right (arrow key)")
        case .caretUp: AppLocalized("Up (arrow key)")
        case .caretDown: AppLocalized("Down (arrow key)")
        }
    }
}

/// One keyboard-bar key (src/shared/code/ui/keyboard-bar.json): its test id `code.keys.<id>`, its icon on each
/// platform, and what it does: `insert` through SE_COMMAND Insert (with `close`, both through `insertPair`), or `command`.
struct CodeBarKey: Equatable, Sendable {
    var id: String
    var ios: String
    var android: String
    var insert: String?
    /// The closer an opening key puts in with `insert`, the caret between them.
    var close: String?
    var command: CodeCommandID
    var phase: Int
    /// A thin line before the key (between the punctuation, the arrows and the history keys).
    var divider: Bool
}

/// The keyboard bar's keys, in order, from the bundled keyboard-bar.json. Android twin: CodeKeyboardBarLayout.
enum CodeKeyboardBarLayout {
    static let all: [CodeBarKey] = Bundle.main.url(forResource: "keyboard-bar", withExtension: "json")
        .flatMap { try? Data(contentsOf: $0) }.map(parse) ?? []

    /// The keys this phase shows: of this phase or earlier, and runnable here (go to definition waits for its task).
    static var shown: [CodeBarKey] { all.filter { $0.phase <= CodeShortcuts.phase && CodeShortcuts.isAvailable($0.command) } }

    static func parse(_ data: Data) -> [CodeBarKey] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let keys = root["keys"] as? [[String: Any]] else { return [] }
        return keys.compactMap { row in
            guard let id = row["id"] as? String, let ios = row["ios"] as? String, let android = row["android"] as? String,
                  let command = CodeCommandID(rawValue: (row["command"] as? String) ?? id) else { return nil }
            return CodeBarKey(id: id, ios: ios, android: android, insert: row["insert"] as? String, close: row["close"] as? String,
                              command: command,
                              phase: row["phase"] as? Int ?? 0, divider: row["divider"] as? Bool ?? false)
        }
    }

    /// The bar key that runs `id` (the palette runs insert keys too).
    static func key(for id: CodeCommandID) -> CodeBarKey? { all.first { $0.command == id } }

    /// A key's accessibility label: its command's title.
    static func label(_ key: CodeBarKey) -> String { CodeShortcuts.title(key.command) }
}

/// The command palette's filter: a case-insensitive subsequence match scored with the engine's quick-open bonus rules
/// (the engine scores project paths only, and the bridge has no scorer for other strings, so this is its title twin).
/// Pinned by cases.json's `palette` for both apps. Android twin: CodePaletteFilter.
enum CodePaletteFilter {
    private static let match = 16, consecutive = 24, wordStart = 16, short = 64

    /// The score and the UTF-16 indexes of the matched characters, or nil when `query` (whitespace skipped) isn't a
    /// subsequence of `title`. An empty query matches with score 0.
    static func score(_ query: String, _ title: String) -> (score: Int, hits: [Int])? {
        let q = query.unicodeScalars.filter { !$0.properties.isWhitespace }.map(fold)
        guard !q.isEmpty else { return (0, []) }
        let chars = Array(title.unicodeScalars)
        let folded = chars.map(fold)
        var next = 0
        for c in folded where next < q.count && c == q[next] { next += 1 }
        guard next == q.count else { return nil }
        let m = q.count, n = chars.count
        // scores[i * n + j]: best score with q[i] matched at j (0 = impossible); from: where q[i - 1] was, plus one.
        var scores = [Int](repeating: 0, count: m * n), from = [Int](repeating: 0, count: m * n)
        for i in 0..<m {
            var best = 0, bestAt = 0
            for j in 0..<n {
                if i > 0, j >= 2, scores[(i - 1) * n + j - 2] > best {
                    best = scores[(i - 1) * n + j - 2]
                    bestAt = j - 1
                }
                guard folded[j] == q[i] else { continue }
                let b = bonus(chars, j)
                if i == 0 { scores[j] = b; continue }
                var s = 0, at = 0
                if best != 0 { s = best + b; at = bestAt }
                if j >= 1 {
                    let prev = scores[(i - 1) * n + j - 1]
                    if prev != 0, prev + b + consecutive > s { s = prev + b + consecutive; at = j }
                }
                scores[i * n + j] = s
                from[i * n + j] = at
            }
        }
        var j = 0, total = 0
        for k in 0..<n where scores[(m - 1) * n + k] > total { total = scores[(m - 1) * n + k]; j = k }
        guard total != 0 else { return nil }
        var at = [Int](repeating: 0, count: m)
        for i in stride(from: m - 1, through: 0, by: -1) {
            at[i] = j
            if i > 0 { j = from[i * n + j] - 1 }
        }
        total += max(0, short - n)
        var utf16: [Int] = [], offset = 0
        for c in chars { utf16.append(offset); offset += c.utf16.count }
        return (total, at.map { utf16[$0] })
    }

    /// `ids` whose titles match `query`, best first (ties keep `ids`' order); all of them for an empty query.
    static func filter(_ query: String, _ ids: [CodeCommandID], title: (CodeCommandID) -> String = CodeShortcuts.title) -> [CodeCommandID] {
        ids.enumerated().compactMap { index, id in score(query, title(id)).map { (id, $0.score, index) } }
            .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.2 < $1.2 }.map(\.0)
    }

    private static func fold(_ c: Unicode.Scalar) -> Unicode.Scalar { String(c).lowercased().unicodeScalars.first ?? c }

    private static func bonus(_ chars: [Unicode.Scalar], _ j: Int) -> Int {
        guard j > 0 else { return match + wordStart }
        let p = chars[j - 1], c = chars[j]
        if " _-./".unicodeScalars.contains(p) { return match + wordStart }
        if p.properties.isLowercase && c.properties.isUppercase { return match + wordStart }
        let alnum = CharacterSet.alphanumerics
        if !alnum.contains(p) && alnum.contains(c) { return match + wordStart }
        return match
    }
}
