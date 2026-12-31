import SwiftUI

/// One file's diff (unstaged: the folder against the index; staged: the index against HEAD), hunk by hunk, each with
/// Stage or Unstage by the id it was shown with (a hunk that changed meanwhile is refused and the diff read again).
/// Diff text is the repository's: plain, in the editor's monospaced face and palette, left to right. When nothing is
/// left to show the sheet closes. Android twin: code/git/CodeDiffView.kt.
struct CodeDiffView: View {
    let git: CodeGitModel

    private var staged: Bool { git.diffTarget?.staged ?? false }

    var body: some View {
        SenkoSheetScaffold(title: staged ? "Staged" : "Changes", closeID: "code.git.diff.close", close: { git.diffTarget = nil }) {
            VStack(alignment: .leading, spacing: 14) {
                if let target = git.diffTarget {
                    Text(verbatim: CodeVisibleText.plain(target.path)).senkoMono(.body, emphasis: true)
                        .foregroundStyle(SenkoColor.ink).lineLimit(2).truncationMode(.middle).codeVisibleLTR()
                }
                if let diff = git.diff {
                    if diff.binary {
                        Label("This file isn’t text, so there’s nothing to show line by line.", systemImage: "doc")
                            .senkoType(.body).foregroundStyle(SenkoColor.secondary)
                    }
                    ForEach(Array(diff.hunks.enumerated()), id: \.element.id) { index, hunk in
                        hunkView(hunk, index: index)
                    }
                    if diff.truncated {
                        Text("The rest of this diff is too long to show.").senkoType(.caption)
                            .foregroundStyle(SenkoColor.secondary)
                    }
                } else {
                    SenkoSpinner().frame(maxWidth: .infinity)
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("code.git.diff")
        } footer: {
            if let target = git.diffTarget {
                Button {
                    Task {
                        if staged { await git.unstage(target.path) } else { await git.stage(target.path) }
                        git.diffTarget = nil
                    }
                } label: {
                    Label(staged ? "Unstage file" : "Stage file", systemImage: staged ? "minus.circle" : "plus.circle")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.senko(.primary))
                .disabled(git.busy)
                .accessibilityIdentifier("code.git.diff.file")
            }
        }
    }

    private func hunkView(_ hunk: GitHunk, index: Int) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                // style: exception (Markdown and code: a diff hunk's header is diff text, in a fixed-width face)
                Text(verbatim: CodeVisibleText.plain(hunk.header)).font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(SenkoColor.secondary).lineLimit(1).truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button { Task { await git.toggle(hunk) } } label: {
                    Label(staged ? "Unstage" : "Stage", systemImage: staged ? "minus.circle" : "plus.circle")
                }
                .buttonStyle(.senko(.secondary)).labelStyle(.titleAndIcon)
                .disabled(git.busy)
                .accessibilityIdentifier("code.git.hunk.\(index).\(staged ? "unstage" : "stage")")
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            // Long lines wrap (no sideways scrolling on a phone), each row tinted across the whole width.
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(Array(hunk.lines.enumerated()), id: \.offset) { _, line in lineView(line) }
            }
        }
        .codeVisibleLTR()
        .background(Color(CodeSyntaxPalette.shared.background), in: RoundedRectangle(cornerRadius: SenkoRadius.md))
        .overlay(RoundedRectangle(cornerRadius: SenkoRadius.md).strokeBorder(SenkoColor.line, lineWidth: SenkoBorder.regular))
        .clipShape(RoundedRectangle(cornerRadius: SenkoRadius.md))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("code.git.hunk.\(index)")
    }

    private func lineView(_ line: GitDiffLine) -> some View {
        let number = line.kind == "-" ? line.old : line.new
        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(verbatim: number.map(String.init) ?? "").frame(width: 36, alignment: .trailing)
                .foregroundStyle(Color(CodeSyntaxPalette.shared.gutter))
            Text(verbatim: line.kind == " " ? " " : line.kind).foregroundStyle(SenkoColor.secondary)
            Text(verbatim: CodeVisibleText.plain(line.text)).foregroundStyle(Color(CodeSyntaxPalette.shared.text))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        // style: exception (Markdown and code: diff lines draw at the editor's code size, in a fixed-width face)
        .font(.system(size: CodeEditorFont.base, design: .monospaced))
        .padding(.trailing, 10).padding(.vertical, 1)
        .frame(maxWidth: .infinity, alignment: .leading)
        // A plain rectangle, named: the tint runs edge to edge, row against row, with square ends.
        .background(Rectangle().fill(line.kind == "+" ? SenkoColor.sage : line.kind == "-" ? SenkoColor.peach : .clear))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(verbatim: (line.kind == "+" ? AppLocalized("Added") : line.kind == "-" ? AppLocalized("Removed")
                                            : AppLocalized("Unchanged")) + ": " + CodeVisibleText.plain(line.text)))
    }
}
