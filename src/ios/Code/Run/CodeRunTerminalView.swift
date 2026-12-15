import SwiftUI
import UIKit

/// Under the Run tab while a run is on screen: what it is doing (saving, syncing with its count, running, how it
/// ended) with Stop while it runs; then exactly what ran: where (this device, or the machine's name, its whole
/// `user@host:port` and work folder, never cut) and the whole command (`CodeExactText`, in a box sized to it up to a
/// cap); Run again sits under all of that, and once the box is taller than its cap it waits until the command was
/// scrolled to its end. Then a notice when it failed, and the terminal. Code and terminal text read left to right.
struct CodeRunOutputPanel: View {
    let run: CodeRunController
    let openMachines: () -> Void
    let again: () -> Void

    /// The tallest the command box grows before it scrolls.
    static let commandCap: CGFloat = 120

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                if run.state.isActive { SenkoSpinner(.small) }
                VStack(alignment: .leading, spacing: 2) {
                    if let record = run.current {
                        Text(verbatim: CodeVisibleText.plain(record.command.label))
                            .senkoType(.body, emphasis: true).foregroundStyle(SenkoColor.ink)
                            .lineLimit(1)
                        statusLine(record)
                    }
                }
                Spacer(minLength: 4)
                if run.state.isActive {
                    Button { run.stop() } label: { Label("Stop", systemImage: "stop.fill") }
                        .buttonStyle(.senko(.secondary))
                        .disabled(run.state == .stopping)
                        .accessibilityIdentifier("code.run.stop")
                }
            }
            if let record = run.current {
                CodeRunShown(record: record, finished: !run.state.isActive, blocked: run.againBlock() != nil, again: again)
                    .id(record.id)
            }
            if !run.state.isActive, run.againBlock() != nil {
                Label { Text(CodeRunMessages.againChanged) } icon: { Image(systemName: "info.circle") }
                    .senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("code.run.again.reason")
            }
            if case .failed(let problem) = run.state { notice(problem) }
            if run.state == .lost { notice(nil) }
            // A run that ended before anything ran (a refused host key, a failed save) has no terminal to show.
            // The terminal keeps room for a few lines however long what ran is.
            if run.state.isActive || run.hasOutput || isFinished {
                CodeRunTerminalView(run: run).frame(minHeight: 140)
            } else { Spacer(minLength: 0) }
        }
        .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 8)
        .background(SenkoColor.paper)
        .overlay(alignment: .top) { Rectangle().fill(SenkoColor.line).frame(height: 1) }
    }

    private var isFinished: Bool { if case .finished = run.state { true } else { false } }

    /// What it is doing, or how it ended; a failure's sentence is the notice below instead.
    @ViewBuilder private func statusLine(_ record: CodeRunRecord) -> some View {
        switch record.state {
        case .failed, .lost:
            EmptyView()
        default:
            let text = Text(verbatim: CodeRunMessages.status(record))
                .senkoType(.caption).foregroundStyle(SenkoColor.secondary).lineLimit(2)
            if case .finished = record.state { text.accessibilityIdentifier("code.run.exit") }
            else { text.accessibilityIdentifier("code.run.status") }
        }
    }

    /// A failure's whole sentence (nil: the run was lost), with Open Build machines when that is where it's fixed.
    private func notice(_ problem: CodeRunProblem?) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: problem == nil ? "questionmark.circle" : "exclamationmark.triangle")
                .foregroundStyle(SenkoColor.ember).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 8) {
                Text(verbatim: problem.map { CodeRunMessages.message($0, machine: run.current?.machineName) } ?? CodeRunMessages.lost)
                    .senkoType(.footnote).foregroundStyle(SenkoColor.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("code.run.notice.\(problem?.id ?? "lost")")
                if problem?.opensMachines == true {
                    Button(action: openMachines) { Label("Open Build machines", systemImage: "server.rack") }
                        .buttonStyle(.senko(.secondary))
                        .accessibilityIdentifier("code.run.openMachines")
                }
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(SenkoColor.raised, in: RoundedRectangle(cornerRadius: SenkoRadius.md))
    }
}

/// What a run was, every character of it, and Run again under it: one per run (`id`), so the read-to-end gate starts
/// over for each.
private struct CodeRunShown: View {
    let record: CodeRunRecord
    let finished: Bool
    let blocked: Bool
    let again: () -> Void
    @State private var height: CGFloat = 0
    @State private var readEnd = false

    private var scrolls: Bool { height > CodeRunOutputPanel.commandCap }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            target
            ScrollView {
                CodeExactText(record.command.command, textStyle: .caption1, accessibilityID: "code.run.output.command")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            }
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentOffset.y + geometry.containerSize.height >= geometry.contentSize.height - 2
            } action: { _, atEnd in
                if atEnd { readEnd = true }
            }
            .frame(height: min(max(height, 18), CodeRunOutputPanel.commandCap))
            .padding(.horizontal, 8).padding(.vertical, 6)
            .background(SenkoColor.raised, in: RoundedRectangle(cornerRadius: SenkoRadius.sm))
            .accessibilityIdentifier("code.run.output.commandBox")
            if finished {
                VStack(alignment: .leading, spacing: 4) {
                    Button(action: again) { Label("Run again (Run)", systemImage: "arrow.clockwise") }
                        .buttonStyle(.senko(.secondary))
                        .disabled(blocked || (scrolls && !readEnd))
                        .accessibilityIdentifier("code.run.again")
                    if scrolls && !readEnd && !blocked {
                        Text("Scroll to the end of the command to run it again.")
                            .senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("code.run.again.readFirst")
                    }
                }
            }
        }
        .codeVisibleLTR()
    }

    /// Where it ran: this device, or the machine's name, its whole address and its work folder (wrapped, never cut).
    @ViewBuilder private var target: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: record.machine == nil ? "iphone" : "server.rack").foregroundStyle(SenkoColor.secondary)
                .accessibilityHidden(true)
            if let machine = record.machine {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: CodeVisibleText.plain(machine.name)).foregroundStyle(SenkoColor.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    CodeExactText(machine.address, textStyle: .caption1, color: SenkoColor.secondary,
                                  accessibilityID: "code.run.output.address")
                    CodeExactText(machine.workFolder, textStyle: .caption1, color: SenkoColor.secondary,
                                  accessibilityID: "code.run.output.workFolder")
                }
            } else {
                Text("This device (Run target)").foregroundStyle(SenkoColor.ink)
            }
            Spacer(minLength: 0)
        }
        .senkoType(.caption)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("code.run.output.target")
    }
}

/// The run's terminal: the shared terminal view over the run's own emulator, unchanged (the Terminal's rules: only
/// absolute http(s) links act). Output is bytes from the command or the machine, untrusted: drawn here, nowhere else.
/// A tap brings up the keyboard while the command runs; typing goes to the command.
struct CodeRunTerminalView: View {
    let run: CodeRunController
    @State private var focused = false
    @State private var focusRequest = 0

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color(TerminalPalette.defaultBackground)
            TerminalCanvasView(emulator: run.emulator, onResize: { run.resize(cols: $0, rows: $1) },
                               onPaste: { run.send($0) },
                               onTap: {
                                   guard run.acceptsInput else { return }
                                   focused.toggle()
                                   focusRequest += 1
                               })
            if run.acceptsInput {
                TerminalKeyCapture(focused: focused, focusRequest: focusRequest, ctrlActive: false,
                                   cursorKeyMode: { run.emulator.applicationCursorKeys },
                                   onInput: { run.send($0) },
                                   onPaste: { if let text = UIPasteboard.general.string { run.send(Data(text.utf8)) } },
                                   // A keyboard's multi-line insertion goes in as typed, like the Paste key here.
                                   onPasteText: { run.send(Data($0.utf8)) },
                                   onCtrlConsumed: {})
                    .frame(width: 1, height: 1).opacity(0).accessibilityHidden(true)
            }
        }
        .keepsLeftToRight()
        .clipShape(RoundedRectangle(cornerRadius: SenkoRadius.md))
        // A visible edge in dark mode too, where the terminal's black meets the page.
        .overlay(RoundedRectangle(cornerRadius: SenkoRadius.md).strokeBorder(SenkoColor.line, lineWidth: SenkoBorder.regular))
        .environment(\.colorScheme, .dark)
        .onChange(of: run.acceptsInput) { _, accepts in if !accepts { focused = false } }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("code.run.terminal")
    }
}
