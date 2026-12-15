import SwiftUI

/// A merge's conflicts, file by file: both versions, then Take mine, Take theirs, Edit in Code (the file in the editor,
/// to settle by hand) and Mark resolved (the folder's copy, refused while conflict markers remain); and Abort merge,
/// which asks first. The texts are the repository's, drawn plain. When the last one is settled the sheet closes and the
/// merge commit waits in the Git tab. Android twin: code/git/CodeConflictView.kt.
struct CodeConflictView: View {
    let git: CodeGitModel
    @Environment(\.dismiss) private var dismiss
    @State private var abortAsk = false

    var body: some View {
        SenkoSheetScaffold(title: "Conflicts", closeID: "code.git.conflicts.close", close: { dismiss() }) {
            VStack(alignment: .leading, spacing: 14) {
                Text("Choose a version for each file, or edit it in Code and mark it resolved. Then commit the merge.")
                    .senkoType(.body).foregroundStyle(SenkoColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                CodeGitNotices(git: git, showsMerging: false)
                ForEach(git.conflicts, id: \.path) { conflict in card(conflict) }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("code.git.conflicts")
        } footer: {
            Button(role: .destructive) { abortAsk = true } label: {
                Label("Abort merge", systemImage: "xmark.octagon").frame(maxWidth: .infinity)
            }
            .buttonStyle(.senko(.secondary))
            .disabled(git.busy)
            .accessibilityIdentifier("code.git.abortMerge")
            .alert("Abort the merge?", isPresented: $abortAsk) {
                Button(role: .destructive) {
                    Task {
                        await git.abortMerge()
                        dismiss()
                    }
                } label: { Label("Abort merge", systemImage: "xmark.octagon") }
                    .accessibilityIdentifier("code.git.abortMerge.confirm")
                Button(role: .cancel) {} label: { Label("Cancel", systemImage: "xmark") }
                    .accessibilityIdentifier("code.git.abortMerge.cancel")
            } message: {
                Text("The branch and its files go back to how they were before the pull. Files you edited since are kept as they are.")
            }
        }
        .task { await git.refresh() }
    }

    private func card(_ conflict: GitConflict) -> some View {
        let id = "code.git.conflict.\(conflict.path)"
        return VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: CodeVisibleText.plain(conflict.path)).senkoMono(.body, emphasis: true)
                .foregroundStyle(SenkoColor.ink).lineLimit(2).truncationMode(.middle).codeVisibleLTR()
            if conflict.binary || conflict.truncated {
                Text("This file isn’t text, so there’s nothing to show line by line.").senkoType(.footnote)
                    .foregroundStyle(SenkoColor.secondary)
            } else {
                side("Mine", conflict.present.ours ? conflict.ours : nil)
                side("Theirs", conflict.present.theirs ? conflict.theirs : nil)
            }
            // Each button on one line: two columns when they fit, else one under another (never a wrapped label).
            ViewThatFits(in: .horizontal) {
                Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 8) {
                    GridRow {
                        Button { Task { await git.resolve(conflict.path, take: .ours) } } label: { Label("Take mine", systemImage: "arrow.backward.circle") }
                            .accessibilityIdentifier(id + ".ours")
                        Button { Task { await git.resolve(conflict.path, take: .theirs) } } label: { Label("Take theirs", systemImage: "arrow.forward.circle") }
                            .accessibilityIdentifier(id + ".theirs")
                    }
                    GridRow {
                        if !conflict.binary {
                            Button { Task { await git.edit(conflict.path) } } label: {
                                Label("Edit in Code", systemImage: "chevron.left.forwardslash.chevron.right")
                            }
                            .accessibilityIdentifier(id + ".edit")
                        }
                        Button { Task { await git.resolve(conflict.path, take: .working) } } label: { Label("Mark resolved", systemImage: "checkmark.circle") }
                            .accessibilityIdentifier(id + ".resolved")
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    Button { Task { await git.resolve(conflict.path, take: .ours) } } label: { Label("Take mine", systemImage: "arrow.backward.circle") }
                        .accessibilityIdentifier(id + ".ours")
                    Button { Task { await git.resolve(conflict.path, take: .theirs) } } label: { Label("Take theirs", systemImage: "arrow.forward.circle") }
                        .accessibilityIdentifier(id + ".theirs")
                    if !conflict.binary {
                        Button { Task { await git.edit(conflict.path) } } label: {
                            Label("Edit in Code", systemImage: "chevron.left.forwardslash.chevron.right")
                        }
                        .accessibilityIdentifier(id + ".edit")
                    }
                    Button { Task { await git.resolve(conflict.path, take: .working) } } label: { Label("Mark resolved", systemImage: "checkmark.circle") }
                        .accessibilityIdentifier(id + ".resolved")
                }
            }
            .buttonStyle(.senko(.secondary)).labelStyle(.titleAndIcon)
            .disabled(git.busy)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SenkoColor.surface, in: RoundedRectangle(cornerRadius: SenkoRadius.md))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(id)
    }

    /// One version's first lines (a side that deleted the file says so).
    private func side(_ title: LocalizedStringKey, _ text: String?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).senkoType(.caption, emphasis: true).foregroundStyle(SenkoColor.secondary)
            if let text {
                let lines = text.split(separator: "\n", omittingEmptySubsequences: false).prefix(8)
                Text(verbatim: lines.map { CodeVisibleText.plain(String($0)) }.joined(separator: "\n"))
                    // style: exception (Markdown and code: a conflict side's lines are file text, in a fixed-width face)
                    .font(.system(size: 12, design: .monospaced)).foregroundStyle(Color(CodeSyntaxPalette.shared.text))
                    .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(CodeSyntaxPalette.shared.background), in: RoundedRectangle(cornerRadius: SenkoRadius.sm))
                    .codeVisibleLTR()
            } else {
                Text("Deleted").senkoType(.caption).foregroundStyle(SenkoColor.secondary)
            }
        }
    }
}
