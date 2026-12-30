import SwiftUI

// What a wide window (iPad, the unfolded Duo) has around the stage in the studio shell (docs/design/senko-style.md, "Studio app
// shell"): Files' pane, the panels under the editor, Senko's column and the foot of the mode column. Widths come from
// `CodeLayout.studioColumns`; the dividers drag and save to the project's pane widths. A book fold keeps every pane and divider
// off it. The stage itself is `CodeStageView`. Android twin: code/ui/CodeWidePanes.kt.

/// The pane beside the stage: Files, or project search until it closes; then its divider.
struct CodeFilesPane: View {
    let commands: CodeCommands
    let pane: CodeStage
    let columns: CodeColumns
    let openMatch: (CodeSearchMatch) -> Void

    var body: some View {
        HStack(spacing: SenkoSpace.s0) {
            VStack(spacing: SenkoSpace.s0) {
                CodeStageBar(commands: commands, stage: pane, openTerminal: {})
                CodeStageCover(commands: commands, stage: pane, openMatch: openMatch, openTerminal: {})
                    .frame(maxHeight: .infinity)
            }
            .frame(width: max(0, columns.files))
            CodePaneGap(width: columns.filesGap, divider: columns.filesDrags && pane == .files ? divider : nil)
        }
        .background(SenkoColor.paper)
    }

    private var divider: CodePaneDivider {
        CodePaneDivider(id: "code.pane.divider.files", width: columns.files, range: CodeLayout.filesMin...CodeLayout.filesMax,
                        grows: .towardEnd) { [model = commands.model] in model.panes.files = Double($0) }
    }
}

/// Senko's column, after its divider; blank paper where only the page after a book fold is left for it and Senko is closed.
struct CodeSenkoColumn: View {
    let model: CodeWorkspaceModel
    let columns: CodeColumns
    /// What the panes share, for the most the column can take.
    let width: CGFloat

    var body: some View {
        HStack(spacing: SenkoSpace.s0) {
            CodePaneGap(width: columns.senkoGap, divider: columns.senkoDrags ? divider : nil)
            Group {
                if !model.senkoOpen {
                    SenkoColor.paper
                } else if let senko = model.senko {
                    // The panel fills the column (not the shared 360–420 side panel). Its header has the Senko mark and title.
                    CodeSenkoView(host: senko, sideRail: false)
                } else {
                    CodeSenkoLoading(loading: model.loading)
                }
            }
            .frame(width: max(0, columns.senko))
        }
    }

    private var divider: CodePaneDivider {
        CodePaneDivider(id: "code.pane.divider.senko", width: columns.senko,
                        range: CodeLayout.senkoMin...max(CodeLayout.senkoMin, (width / 2).rounded(.down)),
                        grows: .towardStart) { [model] in model.panes.senko = Double($0) }
    }
}

/// Between two panes: a divider, a line, or at a fold the fold's width of paper. It runs to the window's bottom edge, under the
/// home indicator, like the panes' backgrounds.
private struct CodePaneGap: View {
    let width: CGFloat
    let divider: CodePaneDivider?

    var body: some View {
        Group {
            if let divider {
                divider
            } else if width > CodeLayout.divider {
                SenkoColor.paper.frame(width: width)
            } else {
                Rectangle().fill(SenkoColor.line).frame(width: CodeLayout.divider)
            }
        }
        .ignoresSafeArea(.container, edges: .bottom)
    }
}

/// Under the stage: the bar that takes the person to a request while Senko is away, then with the editor Problems, while it is
/// open, and the terminal's slot, which has its toggle.
struct CodeWideWorkspace: View {
    let commands: CodeCommands
    let openTerminal: () -> Void

    private var model: CodeWorkspaceModel { commands.model }

    var body: some View {
        if !model.senkoOpen, let request = model.senko?.agentTools.broker.current {
            CodeApprovalBanner(request: request) { commands.showApproval() }.padding(.vertical, SenkoSpace.s6)
        }
        if commands.stage == .code {
            if model.problemsOpen, model.language != nil {
                VStack(spacing: 0) {
                    CodePaneHeader(title: "Problems", symbol: "exclamationmark.triangle") {
                        Button { model.problemsOpen = false } label: { SenkoCircleLabel(symbol: "xmark") }
                            .buttonStyle(.senkoCircle)
                            .accessibilityLabel(Text("Close Problems")).accessibilityIdentifier("code.problems.close")
                    }
                    CodeProblemsPanel(model: model) { diagnostic in model.senko?.askToFix(diagnostic) }
                }
                .frame(height: 260)
                .overlay(alignment: .top) { Rectangle().fill(SenkoColor.line).frame(height: 1) }
            }
            CodeTerminalSlot(openTerminal: openTerminal, toggleProblems: model.language == nil ? nil : { commands.run(.problems) },
                             problemsOpen: model.problemsOpen, problems: model.diagnostics.counts)
        }
    }
}

/// The foot of the mode column: Search while the Files pane, whose bar has it, is hidden, and Go to file while the stage has no
/// file tabs, whose bar has it. Never a second place for either.
struct CodeColumnFoot: View {
    let commands: CodeCommands

    var body: some View {
        let search = commands.pane == nil, goToFile = commands.stage != .code
        if search || goToFile {
            Rectangle().fill(SenkoColor.line).frame(height: SenkoBorder.regular).accessibilityHidden(true)
            Group {
                if goToFile {
                    SenkoIconButton("doc.text.magnifyingglass", label: "Go to file") { commands.run(.quickOpen) }
                        .accessibilityIdentifier("code.workspace.quickOpen")
                }
                if search {
                    SenkoIconButton("magnifyingglass", label: "Search") { commands.run(.projectSearch) }
                        .accessibilityIdentifier("code.files.search")
                }
            }
            .disabled(commands.model.session == nil)
            .padding(.vertical, SenkoSpace.s4)
        }
    }
}
