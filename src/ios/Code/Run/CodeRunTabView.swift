import SwiftUI

/// The Run mode (the phone's stage and the wide middle column's Run): the project's saved commands, Senko's suggestions from the
/// project's files, the chosen command with its full text and where it runs, Run, then this session's runs; the
/// terminal below while a run is on screen. A run starts only from Run (`code.run.start`), which sits under the
/// command's full text and its target: what is shown is what runs, on the machine named, every time. A suggestion's
/// chip never runs anything: it opens the editor filled in, for the person to read, change and save. Untrusted text
/// (commands, machine names, suggestion names) is drawn through `CodeVisibleText`, left to right. Add command
/// and Open Terminal are at its top on wide and in the stage bar on phones (`CodeRunBar`). Android twin: code/run/CodeRunTab.kt.
struct CodeRunTab: View {
    let run: CodeRunController
    let openTerminal: () -> Void
    /// Add command and Open Terminal are in the shell's stage bar.
    var actionsInBar = false
    @Environment(\.codePresents) private var open
    @State private var selected: UUID?
    /// A target picked for a command for this session (the saved one otherwise).
    @State private var targets: [UUID: CodeRunCommand.Target] = [:]
    @State private var machinesSheet = false

    var body: some View {
        GeometryReader { proxy in
            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if !actionsInBar { header }
                        if !run.localRunsAvailable { noLocalRunsNote }
                        commandsSection
                        suggestionsSection
                        if let command = selectedCommand { runPanel(command) }
                        historySection
                    }
                    .frame(maxWidth: OfficeLayout.listMaxWidth, alignment: .leading)
                    .padding(.horizontal, 16).padding(.vertical, 12)
                    .frame(maxWidth: .infinity)
                }
                .accessibilityIdentifier("code.run.tab")
                if run.current != nil {
                    CodeRunOutputPanel(run: run, openMachines: { machinesSheet = true }, again: runAgain)
                        .frame(height: Self.outputHeight(in: proxy.size.height))
                }
            }
        }
        .background(SenkoColor.paper)
        .task { await run.loadSuggestions() }
        .sheet(item: Binding(get: { open ? run.editing : nil }, set: { run.editing = $0 })) { item in
            CodeRunCommandEditor(run: run, editing: item) { saved in
                if let saved { selected = saved.id; targets[saved.id] = nil }
            }
        }
        .sheet(isPresented: $machinesSheet) { CodeRunMachinesSheet() }
        .onChange(of: run.revealed) { _, revealed in if revealed != nil { selected = nil } }
    }

    /// The output panel's height in a tab `height` tall: half the tab, or 380 pt where that is more, but the commands
    /// above always keep `listRoom` (on a short screen such as the folded Duo's, 380 pt would leave them a sliver).
    static func outputHeight(in height: CGFloat) -> CGFloat {
        min(max(380, height * 0.5), max(height - listRoom, height * 0.5))
    }
    static let listRoom: CGFloat = 200

    private var selectedCommand: CodeRunCommand? {
        let commands = run.commands.commands
        // A card's Open in Run: its command, with its target, until the person picks a saved one.
        if selected == nil, let revealed = run.revealed { return revealed }
        return selected.flatMap { id in commands.first { $0.id == id } } ?? commands.first
    }

    private func target(of command: CodeRunCommand) -> CodeRunCommand.Target { targets[command.id] ?? command.target }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 8) {
            Label { Text("Run") } icon: { Image(systemName: "play") }
                .senkoType(.headline).foregroundStyle(SenkoColor.ink)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 4)
            // Icon and label always: side by side when they fit, else one under another.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { CodeRunActions(run: run, openTerminal: openTerminal, circle: false) }
                VStack(alignment: .trailing, spacing: 6) { CodeRunActions(run: run, openTerminal: openTerminal, circle: false) }
            }
        }
    }

    private var noLocalRunsNote: some View {
        Label { Text(CodeRunMessages.noLocalRuns) } icon: { Image(systemName: "info.circle") }
            .senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("code.run.noLocal")
    }

    // MARK: Saved commands

    @ViewBuilder private var commandsSection: some View {
        CodeGitSectionHeader(title: "Run commands") { EmptyView() }
        let commands = run.commands.commands
        if commands.isEmpty {
            Text("No run commands yet. Add one, or start from a suggestion.")
                .senkoType(.body).foregroundStyle(SenkoColor.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("code.run.empty")
        } else {
            VStack(spacing: 0) {
                ForEach(Array(commands.enumerated()), id: \.element.id) { index, command in
                    commandRow(command, index: index, selected: command.id == selectedCommand?.id)
                    if index < commands.count - 1 { Rectangle().fill(SenkoColor.line).frame(height: 1) }
                }
            }
            .background(SenkoColor.surface, in: RoundedRectangle(cornerRadius: SenkoRadius.md))
            .overlay(RoundedRectangle(cornerRadius: SenkoRadius.md).strokeBorder(SenkoColor.line, lineWidth: SenkoBorder.regular))
        }
    }

    private func commandRow(_ command: CodeRunCommand, index: Int, selected isSelected: Bool) -> some View {
        HStack(spacing: 10) {
            Button { selected = command.id; run.revealed = nil } label: {
                HStack(spacing: 10) {
                    Image(systemName: isSelected ? "largecircle.fill.circle" : "circle")
                        .foregroundStyle(isSelected ? SenkoColor.ember : SenkoColor.secondary).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: CodeVisibleText.plain(command.label))
                            .senkoType(.body, emphasis: true).foregroundStyle(SenkoColor.ink)
                            .lineLimit(2)
                        Text(verbatim: CodeRunMessages.targetName(target(of: command), run: run))
                            .senkoType(.caption).foregroundStyle(SenkoColor.secondary).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .accessibilityIdentifier("code.run.command.\(index)")
            Button { run.editing = .edit(command) } label: { Label("Edit", systemImage: "pencil") }
                .buttonStyle(.senko(.secondary)).labelStyle(.titleAndIcon)
                .disabled(run.state.isActive && run.current?.command.id == command.id)
                .accessibilityIdentifier("code.run.command.\(index).edit")
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .codeVisibleLTR()
    }

    // MARK: Suggestions

    @ViewBuilder private var suggestionsSection: some View {
        let suggestions = run.visibleSuggestions
        if !suggestions.isEmpty {
            HStack(spacing: 6) {
                SenkoMark.image(size: .small).foregroundStyle(SenkoColor.ember).accessibilityHidden(true)
                CodeGitSectionHeader(title: "Suggested from your project") { EmptyView() }
            }
            Text("Senko found these in the project’s files. Tap one to check it and save it as a run command; nothing runs until you tap Run.")
                .senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
                .fixedSize(horizontal: false, vertical: true)
            FlowChips(spacing: 8) {
                ForEach(Array(suggestions.enumerated()), id: \.element.id) { index, suggestion in
                    suggestionChip(suggestion, index: index)
                }
            }
        }
    }

    private func suggestionChip(_ suggestion: CodeRunSuggestion, index: Int) -> some View {
        let block = run.unavailableReason(suggestion)
        return VStack(alignment: .leading, spacing: 4) {
            Button { use(suggestion) } label: {
                Label { Text(verbatim: CodeRunMessages.label(suggestion)).lineLimit(1) } icon: {
                    SenkoMark.image(size: .small).foregroundStyle(SenkoColor.ember)
                }
            }
            .buttonStyle(.senko(.secondary))
            .disabled(block != nil)
            .accessibilityIdentifier("code.run.suggestion.\(index)")
            if let block {
                Text(verbatim: CodeRunMessages.blocked(block))
                    .senkoType(.micro).foregroundStyle(SenkoColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("code.run.suggestion.\(index).reason")
            }
        }
        .codeVisibleLTR()
    }

    /// The editor, filled in from the suggestion: the person reads and saves it. A machine-only suggestion with no
    /// machine yet opens Settings › Build machines instead.
    private func use(_ suggestion: CodeRunSuggestion) {
        let target: CodeRunCommand.Target
        if suggestion.runsOnDevice {
            target = .device
        } else if let first = run.availableMachines.first {
            target = .machine(first.id)
        } else {
            machinesSheet = true
            return
        }
        run.editing = .new(CodeRunCommand(label: CodeRunMessages.label(suggestion), command: suggestion.command, target: target),
                       needsEdit: suggestion.needsEdit)
    }

    // MARK: The run panel

    private func runPanel(_ command: CodeRunCommand) -> some View {
        let target = target(of: command)
        let problem = run.blocked(command, on: target)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(verbatim: CodeVisibleText.plain(command.label))
                    .senkoType(.body, emphasis: true).foregroundStyle(SenkoColor.ink).lineLimit(2)
                Spacer(minLength: 4)
                targetMenu(command, target: target)
            }
            // The whole command, every character as it will run (invisible ones shown escaped).
            CodeExactText(command.command, textStyle: .footnote, accessibilityID: "code.run.commandText")
                .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                .background(SenkoColor.raised, in: RoundedRectangle(cornerRadius: SenkoRadius.md))
            if case .machine(let id) = target, let machine = run.machine(id) {
                Text(verbatim: CodeRunMessages.runsOn(machine))
                    .senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("code.run.machineNote")
            }
            if let problem {
                Label { Text(verbatim: CodeRunMessages.message(problem, machine: nil)) } icon: { Image(systemName: "info.circle") }
                    .senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
                    .accessibilityIdentifier("code.run.blocked")
            }
            Button { run.start(command, on: target) } label: {
                Label("Run", systemImage: "play.fill").frame(maxWidth: .infinity)
            }
            .buttonStyle(.senko(.primary))
            .disabled(problem != nil || run.state.isActive)
            .accessibilityIdentifier("code.run.start")
        }
        .codeVisibleLTR()
        .padding(12)
        .background(SenkoColor.surface, in: RoundedRectangle(cornerRadius: SenkoRadius.md))
        .overlay(RoundedRectangle(cornerRadius: SenkoRadius.md).strokeBorder(SenkoColor.line, lineWidth: SenkoBorder.regular))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("code.run.panel")
    }

    private func targetMenu(_ command: CodeRunCommand, target: CodeRunCommand.Target) -> some View {
        Menu {
            Button { targets[command.id] = .device } label: { Label("This device (Run target)", systemImage: "iphone") }
                .disabled(!run.localRunsAvailable)
                .accessibilityIdentifier("code.run.target.device")
            ForEach(run.availableMachines) { machine in
                Button { targets[command.id] = .machine(machine.id) } label: {
                    Label { Text(verbatim: CodeVisibleText.plain(machine.name)) } icon: { Image(systemName: "server.rack") }
                }
                .accessibilityIdentifier("code.run.target.\(machine.name)")
            }
            Button { machinesSheet = true } label: { Label("Build machines…", systemImage: "gearshape") }
                .accessibilityIdentifier("code.run.target.machines")
        } label: {
            Label { Text(verbatim: CodeRunMessages.targetName(target, run: run)).lineLimit(1) } icon: {
                Image(systemName: target == .device ? "iphone" : "server.rack")
            }
        }
        .menuStyle(.button)
        .buttonStyle(.senko(.secondary))
        .disabled(run.state.isActive)
        .accessibilityIdentifier("code.run.target")
    }

    // MARK: This session

    @ViewBuilder private var historySection: some View {
        if !run.history.isEmpty {
            CodeGitSectionHeader(title: "This session") { EmptyView() }
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(run.history.enumerated()), id: \.element.id) { index, record in
                    HStack(spacing: 8) {
                        Image(systemName: CodeRunMessages.symbol(record.state)).foregroundStyle(SenkoColor.secondary)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: CodeVisibleText.plain(record.command.label))
                                .senkoType(.body, emphasis: true).lineLimit(1)
                            Text(verbatim: CodeRunMessages.status(record))
                                .senkoType(.caption).foregroundStyle(SenkoColor.secondary).lineLimit(2)
                        }
                        Spacer(minLength: 0)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("code.run.history.\(index)")
                }
            }
            .codeVisibleLTR()
        }
    }

    /// Run again: exactly the command text and target the output panel shows for that run (`CodeRunController.runAgain`).
    private func runAgain() { run.runAgain() }
}

/// Run's stage bar on phones: Add command and Open Terminal, labelled where they fit. Nothing here runs a command.
struct CodeRunBar: View {
    let run: CodeRunController
    let openTerminal: () -> Void

    var body: some View {
        SenkoStageBar(line: .bottom) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: SenkoSpace.s8) { CodeRunActions(run: run, openTerminal: openTerminal, circle: false) }
                HStack(spacing: SenkoSpace.s8) { CodeRunActions(run: run, openTerminal: openTerminal, circle: true) }
            }
            .padding(.horizontal, SenkoSpace.s12)
        }
        .environment(\.codeCompactActions, true)
    }
}

/// Add command (its editor, `CodeRunController.editing`) and Open Terminal, as labelled pills or circles.
struct CodeRunActions: View {
    let run: CodeRunController
    let openTerminal: () -> Void
    let circle: Bool

    var body: some View {
        Button { run.editing = .new(CodeRunCommand(label: "", command: "", target: defaultTarget), needsEdit: false) } label: {
            if circle { SenkoCircleLabel(symbol: "plus") } else { Label("Add command", systemImage: "plus") }
        }
        .codeBarActionStyle(circle: circle, .secondary)
        .accessibilityLabel(Text("Add command"))
        .accessibilityIdentifier("code.run.add")
        // The project's own terminal: the person's shell, started in the project's folder (not confined to it).
        Button(action: openTerminal) {
            if circle { SenkoCircleLabel(symbol: "terminal") } else { Label("Open Terminal", systemImage: "terminal") }
        }
        .codeBarActionStyle(circle: circle, .secondary)
        .accessibilityLabel(Text("Open Terminal"))
        .accessibilityIdentifier("code.run.openTerminal")
    }

    private var defaultTarget: CodeRunCommand.Target {
        if run.localRunsAvailable { return .device }
        return run.availableMachines.first.map { .machine($0.id) } ?? .device
    }
}

/// What the editor sheet edits.
enum CodeRunEditing: Identifiable {
    case new(CodeRunCommand, needsEdit: Bool)
    case edit(CodeRunCommand)

    var id: UUID {
        switch self {
        case .new(let command, _), .edit(let command): command.id
        }
    }
    var command: CodeRunCommand {
        switch self {
        case .new(let command, _), .edit(let command): command
        }
    }
}

/// Chips in rows that wrap.
struct FlowChips: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.init(width: width, height: nil))
            if x > 0, x + size.width > width { x = 0; y += line + spacing; line = 0 }
            x += size.width + spacing
            line = max(line, size.height)
            widest = max(widest, min(x - spacing, width))
        }
        return CGSize(width: proposal.width ?? widest, height: y + line)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, line: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.init(width: bounds.width, height: nil))
            if x > bounds.minX, x + size.width > bounds.maxX { x = bounds.minX; y += line + spacing; line = 0 }
            view.place(at: CGPoint(x: x, y: y), proposal: .init(width: min(size.width, bounds.width), height: size.height))
            x += size.width + spacing
            line = max(line, size.height)
        }
    }
}

/// Settings › Build machines over the Run tab (adding a machine, trusting or forgetting a host key happen there,
/// never from a run).
struct CodeRunMachinesSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            BuildMachinesView()
                .environment(\.buildMachinesInSheet, true)
                .senkoSheetClose(accessibilityID: "code.run.machines.close") { dismiss() }
        }
        .tint(SenkoColor.ember)
    }
}
