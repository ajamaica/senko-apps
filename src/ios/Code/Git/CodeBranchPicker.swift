import SwiftUI

/// The branches: local ones (the current one checked), then the remote-tracking ones, and New branch. A tap switches
/// (a remote branch becomes a local one of the same name). Branch names are the repository's, drawn plain and left to
/// right. Android twin: code/git/CodeBranchPicker.kt.
struct CodeBranchPicker: View {
    let git: CodeGitModel
    @Environment(\.dismiss) private var dismiss
    @State private var creating = false
    @State private var name = ""
    @FocusState private var nameFocused: Bool

    var body: some View {
        SenkoSheetScaffold(title: creating ? "New branch" : "Branches", closeID: "code.git.branches.close", close: { dismiss() }) {
            if creating {
                Text("The new branch starts at this branch’s last commit, and Code switches to it.")
                    .senkoType(.body).foregroundStyle(SenkoColor.secondary)
                SenkoField("Branch name", focused: nameFocused, fieldSpeaks: true) {
                    TextField(text: $name) { Text(verbatim: "feature/name") }
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .focused($nameFocused)
                        .onSubmit(create)
                        .accessibilityIdentifier("code.git.branch.name")
                }
                CodeGitNotices(git: git, showsMerging: false)
            } else {
                let local = git.branches.filter { !$0.remote }
                let remote = git.branches.filter(\.remote)
                CodeGitNotices(git: git, showsMerging: false)
                VStack(spacing: 0) { ForEach(local, id: \.name) { row($0) } }
                    .clipShape(RoundedRectangle(cornerRadius: SenkoRadius.md))
                if !remote.isEmpty {
                    CodeGitSectionHeader(title: "Remote branches") { EmptyView() }
                    VStack(spacing: 0) { ForEach(remote, id: \.name) { row($0) } }
                        .clipShape(RoundedRectangle(cornerRadius: SenkoRadius.md))
                }
            }
        } footer: {
            if creating {
                Button(action: create) { Label("Create and switch", systemImage: "plus").frame(maxWidth: .infinity) }
                    .buttonStyle(.senko(.primary))
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || git.busy)
                    .accessibilityIdentifier("code.git.branch.create")
            } else {
                Button {
                    creating = true
                    nameFocused = true
                } label: { Label("New branch", systemImage: "plus").frame(maxWidth: .infinity) }
                    .buttonStyle(.senko(.primary))
                    .disabled(git.status?.head == nil)
                    .accessibilityIdentifier("code.git.branch.new")
            }
        }
        .task { await git.loadBranches() }
    }

    private func create() {
        let name = name.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        Task { if await git.createBranch(name) { dismiss() } }
    }

    private func row(_ branch: GitBranch) -> some View {
        Button {
            Task {
                if branch.current { return dismiss() }
                if branch.remote { await git.checkoutRemote(branch) } else { await git.checkout(branch.name) }
                if git.status?.branch == (branch.remote ? branch.name.split(separator: "/", maxSplits: 1).last.map(String.init) : branch.name) {
                    dismiss()
                }
            }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: branch.current ? "checkmark.circle.fill" : branch.remote ? "cloud" : "arrow.triangle.branch")
                    .foregroundStyle(branch.current ? SenkoColor.ember : SenkoColor.secondary).accessibilityHidden(true)
                Text(verbatim: CodeVisibleText.plain(branch.name)).senkoMono(.body)
                    .foregroundStyle(SenkoColor.ink).lineLimit(1).truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if branch.ahead > 0 { SenkoBadge("\(branch.ahead) to push", tone: .neutral, systemImage: "arrow.up") }
                if branch.behind > 0 { SenkoBadge("\(branch.behind) to pull", tone: .neutral, systemImage: "arrow.down") }
            }
            .padding(.horizontal, 12).frame(minHeight: 48)
            .background(SenkoColor.surface)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .codeVisibleLTR()
        .disabled(git.busy)
        .accessibilityAddTraits(branch.current ? .isSelected : [])
        .accessibilityIdentifier("code.git.branch.\(branch.name)")
    }
}
