import SwiftUI

/// A build machine's page in Settings › Build machines: its fields with the rules' messages, the mirror warning, and,
/// once saved, this device's public key with Copy, Test connection with its result, Forget saved key and Delete. There
/// is no password field: the device key is the only credential. A test's host-key question opens `BuildMachineHostKeySheet`.
/// Android twin: code/run/BuildMachineEditor.kt.
struct BuildMachineEditor: View {
    @ObservedObject var model: BuildMachinesModel
    @ObservedObject private var store: BuildMachineStore
    @State private var draft: BuildMachine
    @State private var portText: String
    @State private var issues: [BuildMachineIssue] = []
    @State private var saved: Bool
    @State private var saveProblem: String?
    @State private var confirmDelete = false
    @Environment(\.buildMachinesInSheet) private var inSheet
    @FocusState private var focus: Field?
    @Environment(\.dismiss) private var dismiss

    private enum Field: Hashable { case name, host, port, user, workFolder }

    init(model: BuildMachinesModel, machine: BuildMachine?) {
        self.model = model
        _store = ObservedObject(wrappedValue: model.store)
        let start = machine ?? BuildMachine()
        _draft = State(initialValue: start)
        _portText = State(initialValue: String(start.port))
        _saved = State(initialValue: machine != nil)
    }

    private var stored: BuildMachine? { store.machine(draft.id) }
    private var edited: BuildMachine {
        var machine = draft
        machine.name = machine.name.trimmingCharacters(in: .whitespacesAndNewlines)
        machine.host = machine.host.trimmingCharacters(in: .whitespacesAndNewlines)
        machine.user = machine.user.trimmingCharacters(in: .whitespacesAndNewlines)
        machine.workFolder = machine.workFolder.trimmingCharacters(in: .whitespacesAndNewlines)
        machine.port = Int(portText.trimmingCharacters(in: .whitespaces)) ?? 0
        return machine
    }
    private var changed: Bool { stored.map { $0 != edited } ?? true }
    private var testing: Bool { model.testing.contains(draft.id) }
    private static let resultRow = "code.machines.resultRow"

    var body: some View {
        // A finished test's result is brought on screen (the form's later rows are made only as they scroll in).
        ScrollViewReader { proxy in
        Form {
            Section {
                field(.name, AppLocalized("Name"), text: $draft.name, prompt: AppLocalized("Mac mini"), issues: [.emptyName, .badName])
                field(.host, AppLocalized("Address"), text: $draft.host, prompt: AppLocalized("mac.local or 192.168.1.20"),
                      issues: [.badHost], technical: true)
                field(.port, AppLocalized("Port"), text: $portText, prompt: "", issues: [.badPort], technical: true)
                    .keyboardType(.numberPad)
                field(.user, AppLocalized("User name"), text: $draft.user, prompt: AppLocalized("account name"), issues: [.emptyUser, .badUser],
                      technical: true)
                field(.workFolder, AppLocalized("Work folder"), text: $draft.workFolder, prompt: BuildMachine.defaultWorkFolder,
                      issues: [.workFolderUnsafe], technical: true)
                // The warning glyph sits on the first line of the text, not in the middle of it.
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(SenkoColor.ember).accessibilityHidden(true)
                    Text(mirrorWarning).fixedSize(horizontal: false, vertical: true)
                }
                .senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("code.machines.mirrorWarning")
                Button { save() } label: {
                    Label(saved ? AppLocalized("Save changes") : AppLocalized("Save"), systemImage: "checkmark")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.senko(.primary))
                .disabled(!changed)
                .accessibilityIdentifier("code.machines.save")
                if let saveProblem {
                    Text(saveProblem).senkoType(.footnote).foregroundStyle(SenkoColor.ember)
                        .accessibilityIdentifier("code.machines.saveProblem")
                }
            } header: {
                Text(AppLocalized("Machine")).senkoType(.footnote, emphasis: true)
            }.listRowBackground(SenkoColor.surface)

            if saved {
                Section {
                    BuildMachineKeyView(model: model, user: stored?.user)
                } header: {
                    Text(AppLocalized("This device’s key")).senkoType(.footnote, emphasis: true)
                }.listRowBackground(SenkoColor.surface)

                Section {
                    Button { Task { await model.test(draft.id) } } label: {
                        HStack {
                            Label(testing ? AppLocalized("Testing…") : AppLocalized("Test connection"), systemImage: "bolt.horizontal")
                            Spacer()
                            if testing { SenkoSpinner() }
                        }.frame(minHeight: 32)
                    }
                    .disabled(testing || changed)
                    .accessibilityIdentifier("code.machines.test")
                    BuildMachineResultView(check: model.checks[draft.id], note: model.notes[draft.id], user: stored?.user ?? "")
                        .id(Self.resultRow)
                } header: {
                    Text(AppLocalized("Connection")).senkoType(.footnote, emphasis: true)
                } footer: {
                    if changed { Text(AppLocalized("Save your changes to test them.")) }
                }.listRowBackground(SenkoColor.surface)

                Section {
                    Button { Task { await model.forgetKey(draft.id) } } label: {
                        Label(AppLocalized("Forget saved key"), systemImage: "trash")
                    }
                    .disabled(testing)
                    .accessibilityIdentifier("code.machines.forgetKey")
                    Button(role: .destructive) { confirmDelete = true } label: {
                        Label(AppLocalized("Delete machine"), systemImage: "trash")
                    }
                    .disabled(testing)
                    .accessibilityIdentifier("code.machines.delete")
                } footer: {
                    Text(AppLocalized("Forget saved key when the machine was reinstalled or its keys changed: the next test shows its new fingerprint for you to check."))
                }.listRowBackground(SenkoColor.surface)
            }
        }
        .onChange(of: testing) { _, now in
            if !now { withAnimation { proxy.scrollTo(Self.resultRow, anchor: .bottom) } }
        }
        }
        .senkoSettingsChrome(editorRole: !inSheet)
        .tint(SenkoColor.ember)
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(saved ? CodeVisibleText.plain(stored?.name ?? draft.name) : AppLocalized("New build machine"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text(verbatim: saved ? CodeVisibleText.plain(stored?.name ?? draft.name) : AppLocalized("New build machine"))
                    .senkoType(.headline).foregroundStyle(SenkoColor.ink)
                    .lineLimit(1).accessibilityAddTraits(.isHeader)
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button { focus = nil } label: { Label(AppLocalized("Done"), systemImage: "keyboard.chevron.compact.down") }
                    .labelStyle(.titleAndIcon)
                    .accessibilityIdentifier("code.machines.keyboard.done")
            }
        }
        .sheet(item: promptBinding) { prompt in
            BuildMachineHostKeySheet(prompt: prompt, model: model)
        }
        .confirmationDialog(AppLocalized("Delete this build machine?"), isPresented: $confirmDelete, titleVisibility: .visible) {
            Button(role: .destructive) {
                let id = draft.id
                Task { await model.delete(id) }
                dismiss()
            } label: { Label(AppLocalized("Delete machine"), systemImage: "trash") }
            Button(role: .cancel) {} label: { Label(AppLocalized("Cancel"), systemImage: "xmark") }
        } message: {
            Text(AppLocalized("Its saved key is forgotten too. Files Senko Code put on the machine stay there."))
        }
    }

    /// The prompt for this machine only (another page's question isn't shown here).
    private var promptBinding: Binding<BuildMachineHostKeyPrompt?> {
        Binding(get: { model.prompt?.machine == draft.id ? model.prompt : nil },
                set: { if $0 == nil { model.dismissPrompt() } })
    }

    /// The warning the brief words: what a run does to the work folder, and that runs use the project's code with the
    /// machine's account.
    private var mirrorWarning: String {
        let folder = edited.workFolder.isEmpty ? BuildMachine.defaultWorkFolder : edited.workFolder
        // Paths and names keep their own left-to-right order inside a right-to-left sentence (isolated).
        let shownFolder = CodeHostKeySheet.isolated(CodeVisibleText.plain(folder.hasSuffix("/") ? String(folder.dropLast()) : folder))
        let user = edited.user.isEmpty ? AppLocalized("this account") : CodeHostKeySheet.isolated(CodeVisibleText.plain(edited.user))
        return AppLocalized("Senko Code replaces the contents of \(shownFolder)/<project> on every run. Keep your own work somewhere else.")
            + " " + AppLocalized("Commands you run there use your project’s code, including changes Senko made, with the access \(user) has on that machine.")
    }

    @ViewBuilder
    private func field(_ which: Field, _ title: String, text: Binding<String>, prompt: String, issues fieldIssues: [BuildMachineIssue],
                       technical: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).senkoType(.footnote, emphasis: true).foregroundStyle(SenkoColor.secondary)
                .accessibilityHidden(true)
            TextField(title, text: text, prompt: Text(prompt))
                .modifier(BuildMachineFieldType(technical: technical))
                .textInputAutocapitalization(technical ? .never : .words)
                .autocorrectionDisabled(technical)
                .modifier(TechnicalDirection(technical: technical))
                .focused($focus, equals: which)
                .submitLabel(.next)
                .accessibilityIdentifier("code.machines.field.\(fieldID(which))")
            ForEach(fieldIssues.filter(issues.contains), id: \.self) { issue in
                Label(issue.message, systemImage: "exclamationmark.circle")
                    .senkoType(.caption).foregroundStyle(SenkoColor.ember)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("code.machines.issue.\(issue.rawValue)")
            }
        }.padding(.vertical, 4)
    }

    private func fieldID(_ field: Field) -> String {
        switch field {
        case .name: "name"
        case .host: "host"
        case .port: "port"
        case .user: "user"
        case .workFolder: "workFolder"
        }
    }

    private func save() {
        focus = nil
        let machine = edited
        do {
            try model.save(machine)
            draft = machine
            portText = String(machine.port)
            issues = []
            saveProblem = nil
            saved = true
        } catch BuildMachineStore.Failure.invalid(let found) {
            issues = found
            saveProblem = nil
        } catch BuildMachineStore.Failure.tooMany {
            saveProblem = AppLocalized("You can keep up to 64 build machines.")
        } catch {
            saveProblem = AppLocalized("Couldn’t save the machine on this device.")
        }
    }
}

/// Addresses, user names and paths are typed left to right in every language.
private struct TechnicalDirection: ViewModifier {
    let technical: Bool
    func body(content: Content) -> some View {
        if technical { content.codeVisibleLTR() } else { content }
    }
}

/// The last test's result on the machine's page: Connected with the machine's `uname` line and work folder (its text,
/// shown plain), or why it didn't connect.
private struct BuildMachineResultView: View {
    let check: BuildMachineCheck?
    let note: BuildMachineNote?
    let user: String

    var body: some View {
        if let note {
            switch note {
            case .keyForgotten:
                Label(AppLocalized("Saved key forgotten. Test the connection to check the machine’s new key."), systemImage: "trash")
                    .senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("code.machines.note.keyForgotten")
            }
        } else if let check {
            switch check {
            case .connected(let uname, let workFolder):
                VStack(alignment: .leading, spacing: 6) {
                    Label(AppLocalized("Connected"), systemImage: "checkmark.circle")
                        .senkoType(.body, emphasis: true).foregroundStyle(SenkoColor.ink)
                        .accessibilityIdentifier("code.machines.result")
                    Text(verbatim: CodeVisibleText.plain(uname)).codeVisibleLTR()
                        .senkoMono(.caption).foregroundStyle(SenkoColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("code.machines.uname")
                    // The sentence follows the reading direction; the path inside it stays left to right (isolated).
                    Text(AppLocalized("Work folder: \(CodeHostKeySheet.isolated(CodeVisibleText.plain(workFolder)))"))
                        .senkoMono(.caption).foregroundStyle(SenkoColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("code.machines.workFolder")
                }.padding(.vertical, 4)
            case .hostKeyUnknown:
                failure(AppLocalized("This machine’s key isn’t trusted yet. Test again to check it."))
            case .hostKeyChanged:
                failure(AppLocalized("The build machine’s key changed, so Senko didn’t connect."))
            case .failed(let problem):
                failure(problem.message(user: user))
            }
        }
    }

    private func failure(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle")
            .senkoType(.footnote).foregroundStyle(SenkoColor.ember)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("code.machines.failure")
    }
}

/// A technical field (an address, a user, a port, a folder) in `headline`'s 17 regular fixed-width face, as the system
/// body monospaced it had; other fields in `body`.
private struct BuildMachineFieldType: ViewModifier {
    let technical: Bool

    func body(content: Content) -> some View {
        if technical { content.senkoMono(.headline, plain: true) } else { content.senkoType(.body) }
    }
}
