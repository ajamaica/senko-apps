import SwiftUI

/// Adds or edits a saved run command: its name, the command line and where it runs. A suggestion opens here filled in;
/// nothing runs from this sheet, Save only stores it. Android twin: code/run/CodeRunCommandEditor.kt.
struct CodeRunCommandEditor: View {
    let run: CodeRunController
    let editing: CodeRunEditing
    let done: (CodeRunCommand?) -> Void
    @Environment(\.dismiss) private var dismiss
    /// Build machines… opens over this sheet, so the draft stays (never one sheet swapped for another).
    @State private var machinesSheet = false
    @State private var label: String
    @State private var command: String
    @State private var target: CodeRunCommand.Target
    @State private var problem: CodeRunCommandProblem?
    @State private var saveFailed = false
    @FocusState private var focus: Field?

    private enum Field { case label, command }

    init(run: CodeRunController, editing: CodeRunEditing, done: @escaping (CodeRunCommand?) -> Void) {
        self.run = run
        self.editing = editing
        self.done = done
        _label = State(initialValue: editing.command.label)
        _command = State(initialValue: editing.command.command)
        _target = State(initialValue: editing.command.target)
    }

    private var isNew: Bool { if case .new = editing { true } else { false } }

    var body: some View {
        SenkoSheetScaffold(title: isNew ? "New run command" : "Edit run command", closeID: "code.run.editor.close",
                           close: { dismiss(); done(nil) }) {
            if case .new(_, let needsEdit) = editing, needsEdit {
                Label { Text("Replace the part in angle brackets, such as <simulator>, before you run it.") } icon: {
                    Image(systemName: "pencil")
                }
                .senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("code.run.editor.needsEdit")
            }
            SenkoField("Name", focused: focus == .label, fieldSpeaks: true) {
                TextField(text: $label) { Text("Tests") }
                    .focused($focus, equals: .label)
                    .accessibilityIdentifier("code.run.editor.label")
            }
            SenkoField("Command", focused: focus == .command, fieldSpeaks: true) {
                TextField(text: $command, axis: .vertical) { Text(verbatim: "npm test") }
                    .senkoMono(.body)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .lineLimit(1...8)
                    .padding(.vertical, 12)
                    .focused($focus, equals: .command)
                    .codeVisibleLTR()
                    .accessibilityIdentifier("code.run.editor.command")
            }
            if let problem {
                Text(verbatim: CodeRunMessages.commandProblem(problem))
                    .senkoType(.footnote).foregroundStyle(SenkoColor.ember)
                    .accessibilityIdentifier("code.run.editor.problem")
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("Runs on").senkoType(.footnote, emphasis: true)
                    .foregroundStyle(SenkoColor.secondary)
                targetRow(.device, title: AppLocalized("This device (Run target)"), symbol: "iphone", enabled: run.localRunsAvailable,
                          id: "code.run.editor.target.device")
                ForEach(run.availableMachines) { machine in
                    targetRow(.machine(machine.id), title: CodeVisibleText.plain(machine.name), symbol: "server.rack",
                              enabled: true, id: "code.run.editor.target.\(machine.name)")
                }
                Button { machinesSheet = true } label: { Label("Build machines…", systemImage: "gearshape") }
                    .buttonStyle(.senko(.secondary))
                    .accessibilityIdentifier("code.run.editor.machines")
                    .sheet(isPresented: $machinesSheet) { CodeRunMachinesSheet() }
            }
            if saveFailed {
                Text("The command couldn’t be saved.")
                    .senkoType(.footnote).foregroundStyle(SenkoColor.ember)
            }
        } footer: {
            HStack(spacing: 10) {
                if case .edit(let original) = editing {
                    Button(role: .destructive) {
                        run.commands.delete(original.id)
                        dismiss()
                        done(nil)
                    } label: { Label("Delete", systemImage: "trash") }
                        .buttonStyle(.senko(.secondary))
                        .accessibilityIdentifier("code.run.editor.delete")
                }
                Button(action: save) { Label("Save", systemImage: "checkmark").frame(maxWidth: .infinity) }
                    .buttonStyle(.senko(.primary))
                    .accessibilityIdentifier("code.run.editor.save")
            }
        }
    }

    private func targetRow(_ value: CodeRunCommand.Target, title: String, symbol: String, enabled: Bool, id: String) -> some View {
        Button { target = value } label: {
            HStack(spacing: 10) {
                Image(systemName: target == value ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(target == value ? SenkoColor.ember : SenkoColor.secondary)
                Label { Text(verbatim: title).lineLimit(1) } icon: { Image(systemName: symbol) }
                    .foregroundStyle(SenkoColor.ink)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12).frame(minHeight: 44)
            .background(SenkoColor.surface, in: RoundedRectangle(cornerRadius: SenkoRadius.md))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : SenkoOpacity.disabled)
        .accessibilityAddTraits(target == value ? .isSelected : [])
        .accessibilityIdentifier(id)
    }

    private func save() {
        if let found = CodeRunCommand.problem(command: command) {
            problem = found
            return
        }
        problem = nil
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
        let firstLine = command.split(whereSeparator: \.isNewline).first.map(String.init) ?? command
        let name = trimmed.isEmpty ? String(firstLine.prefix(40)) : String(trimmed.prefix(CodeRunCommand.maxLabelCharacters))
        let saved = CodeRunCommand(id: editing.command.id, label: name, command: command, target: target)
        guard run.commands.save(saved) else { saveFailed = true; return }
        dismiss()
        done(saved)
    }
}
