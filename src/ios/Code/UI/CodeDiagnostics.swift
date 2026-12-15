import SwiftUI

/// The open files' diagnostics, as the engine has them (SE_LSP_DIAGNOSTICS: positions moved with edits and clamped into
/// the open text). Read again, off the main thread, when the language service says they changed and shortly after an edit
/// to a file that has some; with no server running they are simply absent. Feeds the editor's underlines and gutter dots,
/// the status line's counts, Problems and the hover card, and is the conversation chip's `CodeDiagnosticsSource`.
/// Messages are the server's text: shown plain (`CodeServerText`), never logged. Android twin:
/// code/ui/CodeDiagnostics.kt.
@MainActor @Observable
final class CodeDiagnosticsModel: CodeDiagnosticsSource {
    /// Problems' rows for one file.
    struct Group: Equatable, Identifiable {
        let path: String
        let items: [CodeDiagnostic]
        var id: String { path }
    }

    struct Counts: Equatable {
        var errors = 0
        var warnings = 0
        /// Info and hints.
        var others = 0
        var isEmpty: Bool { errors == 0 && warnings == 0 && others == 0 }
    }

    /// What the engine answered (every file it knows).
    private(set) var all: [CodeDiagnostic] = []
    /// The engine cut the list (2,000, or 1,000 in a file).
    private(set) var truncated = false
    /// The open tabs' paths, in tab order: only these files' diagnostics show.
    var openPaths: [String] = []

    func set(_ answer: CodeDiagnosticsAnswer?) {
        all = answer?.diagnostics ?? []
        truncated = answer?.truncated ?? false
    }

    /// `path`'s diagnostics in text order (only while it is open).
    func file(_ path: String) -> [CodeDiagnostic] {
        guard openPaths.contains(path) else { return [] }
        return all.filter { $0.path == path }.sorted { ($0.start, $0.end, $0.severity) < ($1.start, $1.end, $1.severity) }
    }

    /// Problems: open files with diagnostics, files with errors first (then tab order), each file's worst first, then
    /// in text order.
    var groups: [Group] {
        let open = Dictionary(openPaths.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        let byPath = Dictionary(grouping: all.filter { open[$0.path] != nil }, by: \.path)
        return byPath.map { path, items in
            Group(path: path, items: items.sorted { ($0.severity, $0.start, $0.end) < ($1.severity, $1.start, $1.end) })
        }
        .sorted { a, b in
            let aErrors = a.items.contains { $0.severity == .error }, bErrors = b.items.contains { $0.severity == .error }
            if aErrors != bErrors { return aErrors }
            return (open[a.path] ?? 0) < (open[b.path] ?? 0)
        }
    }

    /// The open files' counts.
    var counts: Counts {
        var counts = Counts()
        let open = Set(openPaths)
        for item in all where open.contains(item.path) {
            switch item.severity {
            case .error: counts.errors += 1
            case .warning: counts.warnings += 1
            case .info, .hint: counts.others += 1
            }
        }
        return counts
    }

    /// The first, worst diagnostic on 1-based `line` of `path` (the chip's source).
    func diagnostic(at path: String, line: Int) -> CodeDiagnostic? {
        file(path).filter { Int($0.start.line) + 1 == line }.min { ($0.severity, $0.start) < ($1.severity, $1.start) }
    }

    /// The diagnostics at `pos` in `path` (the hover card's): those whose range holds it, worst first.
    func at(path: String, pos: CodePos) -> [CodeDiagnostic] {
        file(path).filter { $0.start <= pos && pos <= $0.end }.sorted { $0.severity < $1.severity }
    }

    /// "2 errors, 3 warnings" (notes when there is nothing else), nil with none.
    static func label(_ counts: Counts) -> String? {
        var parts: [String] = []
        if counts.errors > 0 { parts.append(AppLocalized("\(counts.errors) errors")) }
        if counts.warnings > 0 { parts.append(AppLocalized("\(counts.warnings) warnings")) }
        if parts.isEmpty, counts.others > 0 { parts.append(AppLocalized("\(counts.others) notes")) }
        // l10n-ok: a list separator between two counts.
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    /// The editor's marks for `path`.
    func marks(_ path: String) -> [CodeDiagnosticMark] {
        file(path).map { CodeDiagnosticMark(start: $0.start, end: $0.end, severity: $0.severity, stale: $0.stale) }
    }
}

extension CodeDiagnostic.Severity {
    /// The theme's colour for the severity (error: the theme's error token; warning: amber; info: blue; hint: the
    /// secondary ink), in both appearances.
    var color: Color {
        switch self {
        case .error: SenkoColor.error
        case .warning: Color(uiColor: Self.warningColor)
        case .info: Color(uiColor: Self.infoColor)
        case .hint: SenkoColor.secondary
        }
    }

    var uiColor: UIColor {
        switch self {
        case .error: UIColor(SenkoColor.error)
        case .warning: Self.warningColor
        case .info: Self.infoColor
        case .hint: UIColor(SenkoColor.secondary)
        }
    }

    private static let warningColor = UIColor(SenkoColor.warning)
    private static let infoColor = UIColor { $0.userInterfaceStyle == .dark
        // style: exception (Markdown and code: diagnostic info colour, on the code's underline and its Problems and hover icons; no Style token (dark))
        ? UIColor(red: 0x93 / 255, green: 0xBA / 255, blue: 0xE9 / 255, alpha: 1)
        // style: exception (Markdown and code: diagnostic info colour, on the code's underline and its Problems and hover icons; no Style token (light))
        : UIColor(red: 0x2F / 255, green: 0x57 / 255, blue: 0x8A / 255, alpha: 1) }

    /// The severity's icon.
    var symbol: String {
        switch self {
        case .error: "xmark.octagon"
        case .warning: "exclamationmark.triangle"
        case .info: "info.circle"
        case .hint: "lightbulb"
        }
    }

    /// The severity as read aloud and on the hover card.
    var title: String {
        switch self {
        case .error: AppLocalized("Error")
        case .warning: AppLocalized("Warning")
        case .info: AppLocalized("Info (severity)")
        case .hint: AppLocalized("Hint")
        }
    }
}
