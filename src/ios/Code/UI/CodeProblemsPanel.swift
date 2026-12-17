import SwiftUI

/// Problems: the open files' diagnostics, grouped by file (files with errors first), worst first. A tap on a row opens
/// the file at the problem; a swipe or the row's menu has "Ask Senko to fix" (the ember Senko mark), which puts the
/// problem on the conversation's chip and brings Senko into view. A sheet on phones (`CodeProblemsSheet`), under the
/// editor on wide layouts (`CodeWidePanes`). Messages are the server's text, shown plain (`CodeServerText`); paths and
/// positions are the engine's. Rows are lazy (1,000 per file scroll smoothly). `code.problems`. Android twin:
/// code/ui/CodeProblemsPanel.kt.
struct CodeProblemsPanel: View {
    let model: CodeWorkspaceModel
    /// A row was tapped (the phone's sheet closes).
    var jumped: () -> Void = {}
    /// "Ask Senko to fix" (the phone's sheet closes first, then the chip goes on).
    var ask: (CodeDiagnostic) -> Void

    var body: some View {
        let groups = model.diagnostics.groups
        Group {
            if groups.isEmpty {
                SenkoEmptyState(title: "No problems", message: "Problems a language server finds in your open files show here.",
                                symbol: "checkmark.circle") { EmptyView() }
                    .accessibilityIdentifier("code.problems.empty")
            } else {
                list(groups)
            }
        }
        .background(SenkoColor.paper)
        .accessibilityIdentifier("code.problems")
    }

    private func list(_ groups: [CodeDiagnosticsModel.Group]) -> some View {
        List {
            ForEach(Array(groups.enumerated()), id: \.element.id) { groupIndex, group in
                Section {
                    ForEach(Array(group.items.enumerated()), id: \.offset) { index, diagnostic in
                        row(diagnostic, number: Self.offset(groups, groupIndex) + index)
                    }
                } header: {
                    HStack(spacing: 6) {
                        Image(systemName: "doc.text").accessibilityHidden(true)
                        Text(verbatim: CodeVisibleText.plain(group.path)).senkoMono(.footnote)
                            .lineLimit(1).truncationMode(.middle).environment(\.layoutDirection, .leftToRight)
                        Spacer(minLength: 4)
                        Text(verbatim: "\(group.items.count)").senkoType(.caption).monospacedDigit()
                    }
                    .foregroundStyle(SenkoColor.secondary)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("code.problems.file.\(groupIndex)")
                }
            }
            if model.diagnostics.truncated {
                Text("Only the first problems are shown.").senkoType(.caption)
                    .foregroundStyle(SenkoColor.secondary).listRowBackground(SenkoColor.paper)
                    .accessibilityIdentifier("code.problems.truncated")
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, 44)
        .accessibilityIdentifier("code.problems.list")
    }

    private static func offset(_ groups: [CodeDiagnosticsModel.Group], _ index: Int) -> Int {
        groups.prefix(index).reduce(0) { $0 + $1.items.count }
    }

    private func row(_ diagnostic: CodeDiagnostic, number: Int) -> some View {
        Button {
            jumped()
            Task { await model.jump(to: diagnostic) }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: diagnostic.severity.symbol).foregroundStyle(diagnostic.severity.color)
                    .frame(width: 18).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: Self.message(diagnostic)).senkoType(.body)
                        .foregroundStyle(SenkoColor.ink).lineLimit(3).multilineTextAlignment(.leading)
                    Text(verbatim: Self.place(diagnostic)).senkoType(.caption)
                        .foregroundStyle(SenkoColor.secondary).lineLimit(1)
                }
                .opacity(diagnostic.stale ? 0.6 : 1)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(SenkoColor.paper)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(verbatim: "\(diagnostic.severity.title), \(Self.message(diagnostic)), \(Self.place(diagnostic))"))
        .accessibilityIdentifier("code.problems.row.\(number)")
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button { ask(diagnostic) } label: { askLabel }
                .tint(SenkoColor.ember)
                .accessibilityIdentifier("code.problems.ask.\(number)")
        }
        .contextMenu {
            Button { ask(diagnostic) } label: { askLabel }
            Button {
                jumped()
                Task { await model.jump(to: diagnostic) }
            } label: {
                Label {
                    Text("Go to problem")
                } icon: {
                    // direction: absolute (mirrored by mirroredInRightToLeft)
                    Image(systemName: "arrow.turn.down.right").mirroredInRightToLeft()
                }
            }
        }
    }

    private var askLabel: some View {
        Label { Text("Ask Senko to fix") } icon: { SenkoMark.image(size: .control) }
    }

    /// A diagnostic's message as shown: the server's text, plain, cut at 4 KiB.
    static func message(_ diagnostic: CodeDiagnostic) -> String {
        CodeServerText.shown(diagnostic.message, bytes: CodeServerText.diagnosticBytes)
    }

    /// "Ln 10, Col 4 · fake E0001": the place (the engine's) and the server's source and code (plain).
    static func place(_ diagnostic: CodeDiagnostic) -> String {
        let position = AppLocalized("Ln \(Int(diagnostic.start.line) + 1), Col \(Int(diagnostic.start.col) + 1)")
        let origin = [diagnostic.source, diagnostic.code].compactMap { $0 }.filter { !$0.isEmpty }
            .map { CodeServerText.shown($0, bytes: 256) }.joined(separator: " ")
        // l10n-ok: a separator between the place and the server's own source and code.
        return origin.isEmpty ? position : position + " · " + origin
    }
}

/// Problems on phones: a sheet (✕ in Duo's side rail, as every Code sheet). A row closes it and shows the file; "Ask
/// Senko to fix" closes it and shows Senko with the chip.
struct CodeProblemsSheet: View {
    let model: CodeWorkspaceModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            CodeProblemsPanel(model: model, jumped: { dismiss() }, ask: { diagnostic in
                dismiss()
                model.senko?.askToFix(diagnostic)
            })
            .senkoNavigationTitle(Text("Problems"))
            .senkoSheetClose(accessibilityID: "code.problems.close") { dismiss() }
        }
        .tint(SenkoColor.ember)
    }
}
