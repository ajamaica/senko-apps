import SwiftUI

/// The line under the editor: the file's language (as shown, `languageName`), the caret's line and column, a lock
/// while read-only, and whether the edits are saved. Android twin: code/ui/CodeStatusLine.kt.
struct CodeStatusLine: View {
    let language: String
    let caret: CodePos?
    let readOnly: Bool
    let state: SaveState
    /// The active file's language-server chip (Phase 5), while `CodeFeature` is on.
    var server: CodeServerStatus? = nil
    var openServer: () -> Void = {}
    /// The open files' problem counts (Phase 5), shown when there are any; a tap opens Problems.
    var problems: CodeDiagnosticsModel.Counts = .init()
    var openProblems: () -> Void = {}

    enum SaveState { case saved, edited, notSaved, none }

    var body: some View {
        // One line while everything fits; in a narrow editor column each part wraps onto a second line instead of
        // being cut short (no measuring: nothing here changes size in a loop).
        HStack(spacing: 12) {
            details
            Spacer(minLength: 0)
            // Whole words where they fit; on a narrow line the counts become one number and then the chip its icon
            // (each keeps its full words for VoiceOver), never a word cut in half.
            ViewThatFits(in: .horizontal) {
                trailing(compactCounts: false, compactChip: false)
                trailing(compactCounts: true, compactChip: false)
                trailing(compactCounts: true, compactChip: true)
            }
            saveText
        }
        .senkoType(.caption)
        .foregroundStyle(SenkoColor.secondary)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 14).padding(.vertical, 4)
        .frame(minHeight: 30)
        .background(SenkoColor.paper)
        .overlay(alignment: .top) { Rectangle().fill(SenkoColor.line).frame(height: 1) }
        .accessibilityElement(children: server == nil && problems.isEmpty ? .combine : .contain)
        .accessibilityIdentifier("code.editor.status")
    }

    private func trailing(compactCounts: Bool, compactChip: Bool) -> some View {
        HStack(spacing: 12) {
            if let label = CodeDiagnosticsModel.label(problems) {
                Button(action: openProblems) {
                    Label {
                        Text(verbatim: compactCounts ? "\(problems.errors + problems.warnings + problems.others)" : label)
                            .lineLimit(1).monospacedDigit()
                    } icon: { Image(systemName: "exclamationmark.triangle") }
                        .labelStyle(.titleAndIcon)
                        .foregroundStyle(problems.errors > 0 ? SenkoColor.error : SenkoColor.secondary)
                        .frame(minHeight: 30)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .fixedSize()
                .accessibilityLabel(Text(verbatim: label))
                .accessibilityHint(Text("Opens Problems"))
                .accessibilityIdentifier("code.status.problems")
            }
            if let server { CodeServerStatusChip(status: server, open: openServer, compact: compactChip).fixedSize() }
        }
    }

    @ViewBuilder private var details: some View {
        Text(verbatim: language)
        if let caret {
            Text("Ln \(Int(caret.line) + 1), Col \(Int(caret.col) + 1)").monospacedDigit()
                .accessibilityIdentifier("code.editor.status.caret")
        }
        if readOnly {
            Label("Read-only", systemImage: "lock").labelStyle(.titleAndIcon)
                .foregroundStyle(SenkoColor.ink).fontWeight(.medium)
        }
    }

    @ViewBuilder private var saveText: some View {
        switch state {
        case .saved: Text("Saved")
        case .edited: Text("Edited")
        case .notSaved: Text("Not saved")
        case .none: EmptyView()
        }
    }

    /// The engine's language id as shown. Language names are proper nouns and stay as they are in every locale.
    static func languageName(_ id: String) -> String {
        switch id {
        case "swift": "Swift"
        case "kotlin": "Kotlin"
        case "rust": "Rust"
        case "typescript": "TypeScript"
        case "tsx": "TSX"
        case "javascript": "JavaScript"
        case "python": "Python"
        case "json": "JSON"
        case "yaml": "YAML"
        case "toml": "TOML"
        case "markdown": "Markdown"
        case "html": "HTML"
        case "css": "CSS"
        case "bash": "Bash"
        case "c": "C"
        case "objc": "Objective-C"
        case "java": "Java"
        case "go": "Go"
        case "sql": "SQL"
        default: AppLocalized("Plain text")
        }
    }
}
