import SwiftUI

/// The branch's history, newest first, a page at a time; a shallow clone's ends with Fetch full history. Messages and
/// authors are the repository's, drawn plain. Android twin: code/git/CodeHistoryView.kt.
struct CodeHistoryView: View {
    let git: CodeGitModel

    var body: some View {
        if !git.history.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                CodeGitSectionHeader(title: "History") { EmptyView() }
                VStack(spacing: 0) {
                    ForEach(Array(git.history.enumerated()), id: \.element.oid) { index, commit in row(commit, index: index) }
                }
                .clipShape(RoundedRectangle(cornerRadius: SenkoRadius.md))
                if !git.historyEnded {
                    Button { Task { await git.loadHistory(reset: false) } } label: { Label("Show older commits", systemImage: "arrow.down") }
                        .buttonStyle(.senko(.secondary))
                        .accessibilityIdentifier("code.git.history.more")
                } else if git.status?.shallow == true {
                    Text("This clone’s history stops here.").senkoType(.footnote)
                        .foregroundStyle(SenkoColor.secondary)
                    Button { git.fetch(unshallow: true) } label: { Label("Fetch full history", systemImage: "clock.arrow.circlepath") }
                        .buttonStyle(.senko(.secondary))
                        .disabled(!git.canFetch)
                        .accessibilityIdentifier("code.git.fetchFullHistory")
                }
            }
        }
    }

    private func row(_ commit: GitCommit, index: Int) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(verbatim: CodeVisibleText.plain(commit.summary)).senkoType(.body)
                .foregroundStyle(SenkoColor.ink).lineLimit(2)
            HStack(spacing: 6) {
                Text(verbatim: String(commit.oid.prefix(7))).senkoMono(.caption)
                Text(verbatim: CodeVisibleText.plain(commit.authorName)).lineLimit(1)
                // Read again each minute: "1 second ago" would otherwise stay until the list next reloads.
                TimelineView(.everyMinute) { _ in
                    Text(Date(timeIntervalSince1970: TimeInterval(commit.time)), format: .relative(presentation: .named))
                }
                if commit.parents.count > 1 {
                    Label("Merge (Git pull)", systemImage: "arrow.triangle.merge").labelStyle(.titleAndIcon)
                }
            }
            .senkoType(.caption).foregroundStyle(SenkoColor.secondary)
        }
        .codeVisibleLTR()
        .padding(.horizontal, 12).padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SenkoColor.surface)
        .overlay(alignment: .bottom) { Rectangle().fill(SenkoColor.line).frame(height: 0.5) }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("code.git.history.\(index)")
    }
}

/// The remotes: the ones Code uses (stored for the project), and the ones only the repository's config names, which
/// Code doesn't use until the person checks where they go ("Use this remote?").
struct CodeRemotesList: View {
    let git: CodeGitModel

    var body: some View {
        let unstored = git.repoRemotes.filter { git.storedRemotes[$0.name] == nil }
        if !git.storedRemotes.isEmpty || !unstored.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                CodeGitSectionHeader(title: "Remotes") { EmptyView() }
                ForEach(git.storedRemotes.keys.sorted(), id: \.self) { name in
                    remoteRow(name: name, url: git.storedRemotes[name] ?? "", note: nil)
                        .accessibilityIdentifier("code.git.remote.\(name)")
                }
                ForEach(unstored, id: \.name) { remote in
                    VStack(alignment: .leading, spacing: 8) {
                        remoteRow(name: remote.name, url: remote.url, note: Text("Not used by Code yet"))
                        Button { git.askRemote = remote } label: { Label("Check and use", systemImage: "checkmark.shield") }
                            .buttonStyle(.senko(.secondary))
                            .accessibilityIdentifier("code.git.remote.\(remote.name).use")
                    }
                }
            }
        }
    }

    private func remoteRow(name: String, url: String, note: Text?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Image(systemName: "network").foregroundStyle(SenkoColor.secondary).accessibilityHidden(true)
                Text(verbatim: CodeVisibleText.plain(name)).senkoType(.body, emphasis: true)
                if let note { note.senkoType(.caption).foregroundStyle(SenkoColor.ember) }
            }
            Text(verbatim: CodeVisibleText.plain(url)).senkoMono(.caption)
                .foregroundStyle(SenkoColor.secondary).lineLimit(2).truncationMode(.middle)
        }
        .codeVisibleLTR()
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(SenkoColor.surface, in: RoundedRectangle(cornerRadius: SenkoRadius.md))
        .accessibilityElement(children: .combine)
    }
}

extension GitRemote: Identifiable {
    var id: String { name }
}

/// "Use this remote?": a remote the repository's own config names, shown part by part (scheme, user, host, port, path),
/// every character exactly as stored (`CodeExactText`), before Code connects to it; Use stores exactly that address for
/// the project. The config is never trusted on its own: the project can change it. An address that can't be shown
/// exactly part by part, or that names no host, is never offered.
struct CodeRemoteAsk: View {
    let remote: GitRemote
    let use: (GitRemote) -> Void
    let cancel: () -> Void

    var body: some View {
        let parts = GitRemoteParts(remote.url)
        SenkoSheetScaffold(title: "Use this remote?", closeID: "code.git.remote.close", close: cancel) {
            VStack(alignment: .leading, spacing: 14) {
                Text("This repository names a remote Code hasn’t used yet. Check where it goes before Code connects to it.")
                    .senkoType(.body).foregroundStyle(SenkoColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                VStack(spacing: 0) {
                    part("Name", remote.name, id: "code.git.remote.name")
                    part("Scheme", parts?.scheme ?? "", id: "code.git.remote.scheme")
                    part("User (remote address)", parts?.user ?? "", id: "code.git.remote.user")
                    part("Host", parts?.host ?? "", id: "code.git.remote.host")
                    part("Port", parts?.port ?? "", id: "code.git.remote.port")
                    part("Path", parts?.path ?? "", id: "code.git.remote.path")
                }
                .clipShape(RoundedRectangle(cornerRadius: SenkoRadius.md))
                if parts?.usable != true {
                    Label { Text("Code can’t use this address: it names no host, or it can’t be shown exactly.") }
                        icon: { Image(systemName: "exclamationmark.triangle") }
                        .senkoType(.footnote).foregroundStyle(SenkoColor.ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("code.git.remote.unusable")
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("code.git.remote.ask")
        } footer: {
            Button { use(remote) } label: { Label("Use this remote", systemImage: "checkmark").frame(maxWidth: .infinity) }
                .buttonStyle(.senko(.primary))
                .disabled(parts?.usable != true)
                .accessibilityIdentifier("code.git.remote.use")
        }
        .interactiveDismissDisabled()
    }

    /// One part: its label, and the value exactly (an empty part reads "None").
    private func part(_ label: LocalizedStringKey, _ value: String, id: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(label).senkoType(.footnote, emphasis: true).foregroundStyle(SenkoColor.secondary)
                .frame(width: 70, alignment: .leading)
            Group {
                if value.isEmpty {
                    Text("None").senkoType(.footnote)
                        .foregroundStyle(SenkoColor.secondary)
                } else {
                    CodeExactText(value, textStyle: .footnote)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(SenkoColor.surface)
        .overlay(alignment: .bottom) { Rectangle().fill(SenkoColor.line).frame(height: 0.5) }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(id)
    }
}
