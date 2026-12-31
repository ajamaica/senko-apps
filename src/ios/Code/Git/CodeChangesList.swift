import SwiftUI

/// Staged and unstaged files, each with its status badge and Stage or Unstage; a row opens its diff. Paths are the
/// repository's, drawn plain and left to right. Android twin: code/git/CodeChangesList.kt.
struct CodeChangesList: View {
    let git: CodeGitModel

    var body: some View {
        if let status = git.status {
            VStack(alignment: .leading, spacing: 8) {
                if status.files.isEmpty {
                    CodeGitCard(symbol: "checkmark.seal", text: Text("Nothing to commit. The folder matches the last commit."),
                                paths: []) { EmptyView() }
                        .accessibilityIdentifier("code.git.clean")
                }
                if !status.staged.isEmpty {
                    CodeGitSectionHeader(title: "Staged") {
                        Button { Task { await git.unstageAll() } } label: { Label("Unstage all", systemImage: "minus.circle") }
                            .disabled(git.busy)
                            .accessibilityIdentifier("code.git.unstageAll")
                    }
                    // Lazy: up to 5,000 rows are made only as they scroll into view.
                    LazyVStack(spacing: 0) {
                        ForEach(status.staged, id: \.path) { file in row(file, staged: true) }
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("code.git.staged")
                }
                if !status.unstaged.isEmpty {
                    CodeGitSectionHeader(title: "Changes") {
                        stashMenu
                        Button { Task { await git.stageAll() } } label: { Label("Stage all", systemImage: "plus.circle") }
                            .disabled(git.busy)
                            .accessibilityIdentifier("code.git.stageAll")
                    }
                    LazyVStack(spacing: 0) {
                        ForEach(status.unstaged, id: \.path) { file in row(file, staged: false) }
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("code.git.changes")
                }
                if status.truncated {
                    Text("Showing the first 5,000 files.").senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                }
            }
        }
    }

    private var stashMenu: some View {
        Menu {
            Button { Task { await git.stash(.push(message: nil, includeUntracked: false)) } } label: {
                Label("Stash changes", systemImage: "tray.and.arrow.down")
            }
            .accessibilityIdentifier("code.git.stash.push")
            Button { Task { await git.stash(.push(message: nil, includeUntracked: true)) } } label: {
                Label("Stash with new files", systemImage: "tray.full")
            }
            .accessibilityIdentifier("code.git.stash.pushUntracked")
        } label: { Label("Stash", systemImage: "tray.and.arrow.down") }
            .menuStyle(.button)
            .disabled(git.busy || git.status?.merging == true)
            .accessibilityIdentifier("code.git.stash")
    }

    private func row(_ file: GitFileStatus, staged: Bool) -> some View {
        let change = staged ? file.index : file.worktree
        let id = (staged ? "code.git.staged." : "code.git.file.") + file.path
        return HStack(spacing: 10) {
            Button { Task { await git.openDiff(file.path, staged: staged) } } label: {
                HStack(spacing: 10) {
                    CodeGitChangeBadge(change: change)
                    Text(verbatim: CodeVisibleText.plain(file.path)).senkoMono(.body)
                        .foregroundStyle(SenkoColor.ink).lineLimit(1).truncationMode(.middle)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .codeVisibleLTR()
            .accessibilityLabel(Text(verbatim: CodeVisibleText.plain(file.path) + ", " + CodeGitChangeBadge.name(change)))
            .accessibilityIdentifier(id)
            Button { Task { staged ? await git.unstage(file.path) : await git.stage(file.path) } } label: {
                Label(staged ? "Unstage" : "Stage", systemImage: staged ? "minus.circle" : "plus.circle")
            }
            .buttonStyle(.senko(.secondary)).labelStyle(.titleAndIcon)
            .disabled(git.busy)
            .accessibilityIdentifier(id + (staged ? ".unstage" : ".stage"))
        }
        // Room above and below, so one row's Stage button never touches the next row's.
        .padding(.horizontal, 12).padding(.vertical, SenkoSpace.s4)
        .background(SenkoColor.surface)
        .overlay(alignment: .bottom) { Rectangle().fill(SenkoColor.line).frame(height: 0.5) }
    }
}

/// A file's change as git's letter (M, A, D, R, T, U for new): the letter plus its name for VoiceOver.
struct CodeGitChangeBadge: View {
    let change: GitChange

    var body: some View {
        Text(verbatim: Self.letter(change))
            .senkoMono(.caption, emphasis: true)
            .foregroundStyle(change == .deleted ? SenkoColor.error : SenkoColor.ember)
            .frame(width: 22, height: 22)
            .background(SenkoColor.raised, in: RoundedRectangle(cornerRadius: SenkoRadius.sm))
            .accessibilityHidden(true)
    }

    static func letter(_ change: GitChange) -> String {
        switch change {
        case .added: "A"
        case .modified, .none: "M"
        case .deleted: "D"
        case .renamed: "R"
        case .typechange: "T"
        case .untracked: "U"
        }
    }

    static func name(_ change: GitChange) -> String {
        switch change {
        case .added: AppLocalized("Added")
        case .modified, .none: AppLocalized("Modified (Git change)")
        case .deleted: AppLocalized("Deleted")
        case .renamed: AppLocalized("Renamed")
        case .typechange: AppLocalized("Type changed")
        case .untracked: AppLocalized("New (Git change)")
        }
    }
}

/// The stash's entries, newest first; each opens Apply, Pop and Drop.
struct CodeStashList: View {
    let git: CodeGitModel

    var body: some View {
        if !git.stashes.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                CodeGitSectionHeader(title: "Stashes") { EmptyView() }
                ForEach(git.stashes, id: \.oid) { entry in
                    Menu {
                        Button { Task { await git.stash(.apply(entry.index)) } } label: { Label("Apply", systemImage: "tray.and.arrow.up") }
                            .accessibilityIdentifier("code.git.stash.\(entry.index).apply")
                        Button { Task { await git.stash(.pop(entry.index)) } } label: { Label("Apply and remove", systemImage: "tray.and.arrow.up.fill") }
                            .accessibilityIdentifier("code.git.stash.\(entry.index).pop")
                        Button(role: .destructive) { Task { await git.stash(.drop(entry.index)) } } label: { Label("Remove", systemImage: "trash") }
                            .accessibilityIdentifier("code.git.stash.\(entry.index).drop")
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "tray").foregroundStyle(SenkoColor.secondary).accessibilityHidden(true)
                            Text(verbatim: CodeVisibleText.plain(entry.message)).senkoType(.body)
                                .foregroundStyle(SenkoColor.ink).lineLimit(2).multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                            Image(systemName: "ellipsis").foregroundStyle(SenkoColor.secondary).accessibilityHidden(true)
                        }
                        .padding(12).frame(minHeight: 44)
                        .background(SenkoColor.surface, in: RoundedRectangle(cornerRadius: SenkoRadius.md))
                    }
                    .disabled(git.busy)
                    .accessibilityIdentifier("code.git.stash.\(entry.index)")
                }
            }
        }
    }
}
