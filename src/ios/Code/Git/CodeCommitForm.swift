import SwiftUI

/// The commit form: the message, who the commit is by (the project's identity, with Edit), the commit's parents when it
/// will be a merge (only those the engine's own pull recorded; a MERGE_HEAD made outside Senko shows the discard notice
/// instead), and Commit, which goes only for the index, parents and branch the form shows (`CodeGitModel.commit`).
/// Android twin: code/git/CodeCommitForm.kt.
struct CodeCommitForm: View {
    @Bindable var git: CodeGitModel
    @State private var editing = false
    @FocusState private var focused: Bool

    private var merging: Bool { git.status?.merging == true }
    /// A `.git/MERGE_HEAD` Senko's own pull didn't make: no parents are shown or used; the person discards it first.
    private var outsideMerge: Bool { git.status?.outsideMerge == true }

    private var canCommit: Bool {
        guard let status = git.status, !git.busy, git.identity != nil, !outsideMerge,
              !git.message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        return merging ? git.conflicts.isEmpty : !status.staged.isEmpty
    }

    var body: some View {
        if let status = git.status, !status.staged.isEmpty || merging || outsideMerge {
            VStack(alignment: .leading, spacing: 10) {
                CodeGitSectionHeader(title: "Commit") { EmptyView() }
                SenkoField("Message", focused: focused, fieldSpeaks: true) {
                    TextField("What this commit does", text: $git.message, axis: .vertical)
                        .lineLimit(1...6)
                        .focused($focused)
                        .padding(.vertical, 12)
                        .accessibilityIdentifier("code.git.commitMessage")
                        .toolbar {
                            ToolbarItemGroup(placement: .keyboard) {
                                Spacer()
                                Button { focused = false } label: { Label("Done", systemImage: "keyboard.chevron.compact.down") }
                                    .labelStyle(.titleAndIcon)
                                    .accessibilityIdentifier("code.git.keyboard.done")
                            }
                        }
                }
                if outsideMerge { outsideMergeNotice } else if merging || git.mergeParents.count > 1 { parents }
                identity
                Button { Task { await git.commit() } } label: { Label("Commit", systemImage: "checkmark.circle") }
                    .buttonStyle(.senko(.primary))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .disabled(!canCommit)
                    .accessibilityIdentifier("code.git.commit")
            }
            .sheet(isPresented: $editing) {
                CodeIdentitySheet(identity: git.identity) { name, email in git.saveIdentity(name: name, email: email) }
            }
        } else {
            identity.sheet(isPresented: $editing) {
                CodeIdentitySheet(identity: git.identity) { name, email in git.saveIdentity(name: name, email: email) }
            }
        }
    }

    private var identity: some View {
        HStack(spacing: 10) {
            Image(systemName: "person.crop.circle").foregroundStyle(SenkoColor.secondary).accessibilityHidden(true)
            Group {
                if let identity = git.identity {
                    Text(verbatim: CodeVisibleText.plain("\(identity.name) <\(identity.email)>"))
                } else {
                    Text("No author yet")
                }
            }
            .senkoType(.footnote).foregroundStyle(SenkoColor.ink).lineLimit(1).truncationMode(.middle)
            .frame(maxWidth: .infinity, alignment: .leading)
            .codeVisibleLTR()
            .accessibilityIdentifier("code.git.identity")
            Button { editing = true } label: {
                Label(git.identity == nil ? "Add author" : "Edit", systemImage: git.identity == nil ? "person.crop.circle.badge.plus" : "pencil")
            }
            .buttonStyle(.senko(.secondary)).labelStyle(.titleAndIcon)
            .accessibilityIdentifier("code.git.identity.edit")
        }
    }

    /// A merge started outside Senko: what it is, and the person's Discard outside merge state (never any parents).
    private var outsideMergeNotice: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label { Text(verbatim: CodeGitMessages.outsideMerge) } icon: { Image(systemName: "exclamationmark.triangle") }
                .senkoType(.footnote).foregroundStyle(SenkoColor.ink)
                .fixedSize(horizontal: false, vertical: true)
            Button { Task { await git.discardOutsideMerge() } } label: {
                Label { Text(verbatim: AppLocalized("Discard outside merge state")) } icon: { Image(systemName: "trash") }
            }
            .buttonStyle(.senko(.secondary))
            .disabled(git.busy)
            .accessibilityIdentifier("code.git.discardOutsideMerge")
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SenkoColor.raised, in: RoundedRectangle(cornerRadius: SenkoRadius.md))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("code.git.outsideMerge")
    }

    /// A merge commit's parents: this branch's head and each commit the merge brings in.
    private var parents: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("This is a merge commit. Its parents:").senkoType(.footnote, emphasis: true)
                .foregroundStyle(SenkoColor.secondary)
            ForEach(git.mergeParents, id: \.oid) { parent in
                Text(verbatim: CodeVisibleText.plain(String(parent.oid.prefix(7)) + "  " + parent.summary))
                    .senkoMono(.caption).foregroundStyle(SenkoColor.ink).lineLimit(1)
            }
        }
        .codeVisibleLTR()
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SenkoColor.raised, in: RoundedRectangle(cornerRadius: SenkoRadius.md))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("code.git.commit.parents")
    }
}

/// Who the project's commits are by: a name and an email, kept in the project's settings (app data).
struct CodeIdentitySheet: View {
    let identity: CodeCommitIdentity?
    let save: (String, String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var email = ""

    private var valid: Bool {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines), email = email.trimmingCharacters(in: .whitespacesAndNewlines)
        return !name.isEmpty && !email.isEmpty && name.utf8.count <= 256 && email.utf8.count <= 256
            && !(name + email).contains(where: { $0 == "<" || $0 == ">" || $0.isNewline })
    }

    var body: some View {
        SenkoSheetScaffold(title: "Commit author", closeID: "code.git.identity.close", close: { dismiss() }) {
            Text("This project’s commits are made with this name and email.")
                .senkoType(.body).foregroundStyle(SenkoColor.secondary)
            SenkoField("Name") {
                TextField("Name", text: $name).textContentType(.name).accessibilityIdentifier("code.git.identity.name")
            }
            SenkoField("Email") {
                TextField("Email", text: $email).textContentType(.emailAddress).keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .accessibilityIdentifier("code.git.identity.email")
            }
        } footer: {
            Button {
                save(name, email)
                dismiss()
            } label: { Label("Save", systemImage: "checkmark").frame(maxWidth: .infinity) }
                .buttonStyle(.senko(.primary))
                .disabled(!valid)
                .accessibilityIdentifier("code.git.identity.save")
        }
        .onAppear {
            name = identity?.name ?? ""
            email = identity?.email ?? ""
        }
    }
}
