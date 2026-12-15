import SwiftUI

/// The Git pane until Phase 4: an empty state with the current branch (`.git/HEAD`) when the project has one.
struct CodeGitPane: View {
    let branch: String?

    var body: some View {
        SenkoEmptyState(title: "Git arrives soon", message: "Changes, commits, branches and pull requests come in a later update.",
                        symbol: "arrow.triangle.branch") {
            if let branch {
                Label { Text(verbatim: branch).senkoMono(.body) } icon: {
                    Image(systemName: "arrow.triangle.branch")
                }
                .foregroundStyle(SenkoColor.ink)
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(SenkoColor.raised, in: RoundedRectangle(cornerRadius: SenkoRadius.sm))
                .accessibilityElement(children: .combine)
                .accessibilityLabel(Text("Branch \(branch)"))
                .accessibilityIdentifier("code.git.branch")
            }
        }
        .accessibilityIdentifier("code.git.empty")
    }
}

/// The Run pane until Phase 4: an empty state whose Open Terminal opens the app's Terminal.
struct CodeRunPane: View {
    let openTerminal: () -> Void

    var body: some View {
        SenkoEmptyState(title: "Run arrives soon",
                        message: "Saved run commands and build machines come in a later update. Terminal works today.",
                        symbol: "play") {
            Button(action: openTerminal) { Label("Open Terminal", systemImage: "terminal") }
                .buttonStyle(.senko(.primary))
                .accessibilityIdentifier("code.run.openTerminal")
        }
        .accessibilityIdentifier("code.run.empty")
    }
}

/// Under the wide editor: the terminal's slot, collapsed (Phase 4 fills it), with Open Terminal; with a language
/// service (Phase 5), a Problems toggle that opens Problems above the slot.
struct CodeTerminalSlot: View {
    let openTerminal: () -> Void
    /// Problems' toggle (nil: none), whether it is open, and the open files' counts.
    var toggleProblems: (() -> Void)? = nil
    var problemsOpen = false
    var problems: CodeDiagnosticsModel.Counts = .init()

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "terminal").foregroundStyle(SenkoColor.secondary).accessibilityHidden(true)
            Text("Terminal").senkoType(.body).foregroundStyle(SenkoColor.secondary)
                .lineLimit(1)
            Spacer(minLength: 8)
            // The labelled actions where they fit; a narrow column (a book fold's) gets circles, labelled for VoiceOver,
            // Open Terminal first, so the slot never grows past its column.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { problemsButton(labelled: true); terminalButton(labelled: true) }
                HStack(spacing: 8) { problemsButton(labelled: true); terminalButton(labelled: false) }
                HStack(spacing: 8) { problemsButton(labelled: false); terminalButton(labelled: false) }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 6)
        .frame(minHeight: 56)
        .background(SenkoColor.paper)
        .overlay(alignment: .top) { Rectangle().fill(SenkoColor.line).frame(height: 1) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("code.terminal.slot")
    }

    @ViewBuilder private func problemsButton(labelled: Bool) -> some View {
        if let toggleProblems {
            let symbol = problemsOpen ? "chevron.down" : "exclamationmark.triangle"
            Group {
                if labelled {
                    Button(action: toggleProblems) { Label { Text("Problems").lineLimit(1) } icon: { Image(systemName: symbol) } }
                        .buttonStyle(.senko(.secondary))
                        .fixedSize()
                } else {
                    Button(action: toggleProblems) { SenkoCircleLabel(symbol: symbol) }
                        .buttonStyle(.plain).accessibilityLabel(Text("Problems"))
                }
            }
            .accessibilityValue(Text(verbatim: CodeDiagnosticsModel.label(problems) ?? ""))
            .accessibilityAddTraits(problemsOpen ? .isSelected : [])
            .accessibilityIdentifier("code.problems.toggle")
        }
    }

    @ViewBuilder private func terminalButton(labelled: Bool) -> some View {
        Group {
            if labelled {
                Button(action: openTerminal) { Label("Open Terminal", systemImage: "terminal").lineLimit(1) }
                    .buttonStyle(.senko(.secondary))
                    .fixedSize()
            } else {
                Button(action: openTerminal) { SenkoCircleLabel(symbol: "terminal") }
                    .buttonStyle(.plain).accessibilityLabel(Text("Open Terminal"))
            }
        }
        .accessibilityIdentifier("code.terminal.open")
    }
}

/// A wide pane's header: its icon (or the Senko mark) and title, then its buttons.
struct CodePaneHeader<Actions: View>: View {
    let title: LocalizedStringKey
    var symbol: String?
    var senkoMark = false
    @ViewBuilder var actions: () -> Actions

    var body: some View {
        HStack(spacing: 8) {
            Group {
                if senkoMark { SenkoMark.image(size: .control).foregroundStyle(SenkoColor.ember) }
                else if let symbol { Image(systemName: symbol).foregroundStyle(SenkoColor.secondary) }
            }
            .accessibilityHidden(true)
            Text(title).senkoType(.body, emphasis: true).foregroundStyle(SenkoColor.ink)
                .lineLimit(1).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 4)
            actions()
        }
        .padding(.leading, 14).padding(.trailing, 4)
        .frame(minHeight: 52)
        .overlay(alignment: .bottom) { Rectangle().fill(SenkoColor.line).frame(height: 1) }
    }
}

/// Files that were open last time and couldn't be opened again (gone, unreadable, refused): their tabs were closed.
/// Shown until dismissed.
struct CodeRestoreNotice: View {
    let names: [String]
    let dismiss: () -> Void

    var body: some View {
        let list = names.joined(separator: ", ")
        return SenkoBanner(text: Text("Some tabs couldn’t be opened again and were closed: \(list)"),
                     symbol: "exclamationmark.triangle") {
            Button(action: dismiss) { Label("Dismiss", systemImage: "xmark") }
                .accessibilityIdentifier("code.workspace.restoreNotice.dismiss")
        }
        .buttonStyle(.borderless).labelStyle(.titleAndIcon)
        .accessibilityIdentifier("code.workspace.restoreNotice")
    }
}

/// The app's Terminal (the kept session Home › Production › Terminal resumes), over the workspace.
struct CodeTerminalScreen: View {
    @State private var record = TerminalSessions.shared.mostRecent()

    var body: some View {
        NavigationStack {
            if let session = TerminalSessions.shared.session(for: record.id) {
                LinuxTerminalView(session: session, title: TerminalSessions.shared.title(of: record.id) ?? "",
                                  showCloseButton: true) { TerminalSessions.shared.saveOutput() }
            }
        }
        .onAppear { TerminalSessions.shared.markUsed(record.id) }
    }
}

extension View {
    /// A Code sheet's title as its New project and Clone sheets draw it: Manrope, 20 pt medium, at the bar's leading edge
    /// (the system's inline title is the bold system face). The navigation title stays for the system and VoiceOver;
    /// only its drawing is replaced.
    func codeSheetTitle(_ title: Text) -> some View {
        navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(removing: .title)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    // Its whole width, as SenkoSheetScaffold's title: a bar item is otherwise squeezed to "Co…".
                    title.senkoType(.title)
                        .foregroundStyle(SenkoColor.ink).lineLimit(1)
                        .fixedSize()
                        .accessibilityAddTraits(.isHeader)
                }.sharedBackgroundVisibility(.hidden)
            }
    }
}
