import SwiftUI

/// The status line: the file's path, the problem count and the language-server chip, the caret's line and
/// column, the language as shown (`languageName`), and a lock while read-only. The path takes the room the rest leaves, is
/// cut at its start, and shows the file in Files on a tap; where less than `leastPath` remains its folder icon stays as the
/// button. Whether the edits are saved is under the project's name. On phones it is the shell's context bar, on wide it is
/// under the editor. Android twin: code/ui/CodeStatusLine.kt.
struct CodeStatusLine: View {
    let language: String
    let caret: CodePos?
    let readOnly: Bool
    var path: String? = nil
    var showInFiles: () -> Void = {}
    /// The active file's language-server chip (Phase 5), while `CodeFeature` is on.
    var server: CodeServerStatus? = nil
    var openServer: () -> Void = {}
    /// The open files' problem counts (Phase 5), shown when there are any; a tap opens Problems.
    var problems: CodeDiagnosticsModel.Counts = .init()
    var openProblems: () -> Void = {}

    static let leastPath: CGFloat = 80

    var body: some View {
        SenkoStageBar(.status) {
            // The path's text goes first; then the counts become one number and the chip its icon (each keeps its full words for
            // VoiceOver), never a word cut in half.
            ViewThatFits(in: .horizontal) {
                if path != nil { row(showsPath: true, compactCounts: false, compactChip: false) }
                row(showsPath: false, compactCounts: false, compactChip: false)
                row(showsPath: false, compactCounts: true, compactChip: false)
                row(showsPath: false, compactCounts: true, compactChip: true)
            }
            .padding(.horizontal, SenkoSpace.s14)
        }
        .senkoType(.caption)
        .foregroundStyle(SenkoColor.secondary)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("code.editor.status")
    }

    private func row(showsPath: Bool, compactCounts: Bool, compactChip: Bool) -> some View {
        HStack(spacing: SenkoSpace.s12) {
            if let path {
                Button(action: showInFiles) {
                    HStack(spacing: SenkoSpace.s4) {
                        Image(systemName: "folder").senkoIcon(SenkoIconSize.small).accessibilityHidden(true)
                        if showsPath {
                            Text(verbatim: CodeVisibleText.plain(path)).lineLimit(1).truncationMode(.head).codeVisibleLTR()
                        }
                    }
                    .frame(minWidth: showsPath ? Self.leastPath : StudioShellMetrics.statusLine,
                           idealWidth: showsPath ? Self.leastPath : StudioShellMetrics.statusLine,
                           maxWidth: showsPath ? .infinity : nil, alignment: .leading)
                    .frame(minHeight: StudioShellMetrics.statusLine)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityLabel(Text(verbatim: CodeVisibleText.plain(path)))
                .accessibilityHint(Text("Show in Files"))
                .accessibilityIdentifier("code.status.path")
            } else {
                Spacer(minLength: SenkoSpace.s0)
            }
            if let label = CodeDiagnosticsModel.label(problems) {
                Button(action: openProblems) {
                    Label {
                        Text(verbatim: compactCounts ? "\(problems.errors + problems.warnings + problems.others)" : label)
                            .lineLimit(1).monospacedDigit()
                    } icon: { Image(systemName: "exclamationmark.triangle") }
                        .labelStyle(.titleAndIcon)
                        .foregroundStyle(problems.errors > 0 ? SenkoColor.error : SenkoColor.secondary)
                        .frame(minHeight: StudioShellMetrics.statusLine)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .fixedSize()
                .accessibilityLabel(Text(verbatim: label))
                .accessibilityHint(Text("Opens Problems"))
                .accessibilityIdentifier("code.status.problems")
            }
            if let server { CodeServerStatusChip(status: server, open: openServer, compact: compactChip).fixedSize() }
            if let caret {
                Text("Ln \(Int(caret.line) + 1), Col \(Int(caret.col) + 1)").monospacedDigit()
                    .accessibilityIdentifier("code.editor.status.caret")
            }
            Text(verbatim: language).accessibilityIdentifier("code.editor.status.language")
            if readOnly {
                Label("Read-only", systemImage: "lock").labelStyle(.titleAndIcon)
                    .foregroundStyle(SenkoColor.ink).fontWeight(.medium)
            }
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

extension CodeStatusLine {
    /// The line for the file shown in the editor; nil with no file open, and for a file outside the project.
    @MainActor init?(commands: CodeCommands) {
        let model = commands.model
        guard !model.peekShown, let tab = model.active else { return nil }
        let binary = tab.kind == .binary
        self.init(language: binary ? AppLocalized("Binary") : Self.languageName(tab.language),
                  caret: binary ? nil : tab.selections.first?.head, readOnly: tab.kind == .readOnly,
                  path: tab.path, showInFiles: { commands.showInFiles(tab.path) },
                  server: binary ? nil : model.language?.status(forLanguage: tab.language),
                  openServer: { commands.run(.languageServer) },
                  problems: model.diagnostics.counts, openProblems: { commands.run(.problems) })
    }
}
