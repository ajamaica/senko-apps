import SwiftUI

// The phone layout's slots in the studio shell (docs/design/senko-style.md, "Studio app shell"): one mode at a time, chosen
// in the tool strip, with Senko's panel, project search or the replace preview in its place (`CodeStage`). Android twin:
// code/ui/CodePhoneTabs.kt.

/// The stage. The editor stays there under everything else, so a change of mode keeps its caret, its scroll place and what is
/// being typed; covered, it is unseen, untouchable and out of the accessibility tree.
struct CodePhoneStage: View {
    let commands: CodeCommands
    let hardwareKeyboard: Bool
    /// The keyboard's frame in the window; nil: none.
    let keyboard: CGRect?
    let sideRail: Bool?
    let openMatch: (CodeSearchMatch) -> Void
    let openTerminal: () -> Void

    private var model: CodeWorkspaceModel { commands.model }

    var body: some View {
        let stage = commands.stage
        ZStack {
            CodeEditorView(model: model, commands: commands, hardwareKeyboard: hardwareKeyboard, showsStatusLine: false,
                           onScreen: stage == .code)
                .opacity(stage == .code ? 1 : 0)
                .disabled(stage != .code)
                .allowsHitTesting(stage == .code)
                .accessibilityHidden(stage != .code)
            cover(stage)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(SenkoColor.paper, ignoresSafeAreaEdges: [])
    }

    @ViewBuilder private func cover(_ stage: CodeStage) -> some View {
        switch stage {
        case .code: EmptyView()
        case .senko:
            // The shell keeps still under an open panel's keyboard, so the panel makes its own room for it.
            GeometryReader { proxy in
                senko.padding(.bottom, EditorChatKeyboard.overlap(keyboard: keyboard, container: proxy.frame(in: .global)))
            }
        case .search:
            CodeSearchPane(search: commands.search, commands: commands, open: openMatch, close: commands.closeSearch)
        case .replacePreview:
            if let plan = commands.search.plan { CodeReplacePreview(search: commands.search, plan: plan) }
        case .files:
            CodeFileTree(model: model, search: { commands.run(.projectSearch) }, opened: { model.choose(.code) }, actionsInBar: true)
        case .git:
            if let git = model.git { CodeGitTab(git: git, actionsInBar: true) } else { CodeGitPane(branch: model.gitBranch) }
        case .run:
            if let run = model.run {
                CodeRunTab(run: run, openTerminal: openTerminal, actionsInBar: true)
            } else {
                CodeRunPane(openTerminal: openTerminal)
            }
        }
    }

    @ViewBuilder private var senko: some View {
        if let senko = model.senko {
            CodeSenkoView(host: senko, minimize: { commands.toggleSenko() }, sideRail: sideRail)
        } else {
            CodeSenkoLoading(loading: model.loading)
        }
    }
}

/// The stage bar, above the stage: the open files and Go to file, or the top actions of Files, Git or Run; none under
/// Senko's panel.
struct CodePhoneStageBar: View {
    let commands: CodeCommands
    let openTerminal: () -> Void

    private var model: CodeWorkspaceModel { commands.model }

    var body: some View {
        switch commands.stage {
        case .senko: EmptyView()
        case .code: CodeTabStrip(model: model) { commands.run(.quickOpen) }
        case .files:
            SenkoStageBar(line: .bottom) {
                CodeFileActions(model: model) { commands.run(.projectSearch) }.padding(.horizontal, SenkoSpace.s12)
            }
        case .search:
            SenkoStageBar(line: .bottom) {
                heading("Search").padding(.leading, SenkoSpace.s16)
                Spacer(minLength: SenkoSpace.s0)
                SenkoIconButton("xmark", label: "Close search", action: commands.closeSearch)
                    .accessibilityIdentifier("code.search.close")
            }
        case .replacePreview:
            SenkoStageBar(line: .bottom) {
                SenkoIconButton("chevron.backward", label: "Back to results") { commands.search.cancelPreview() }
                    .disabled(commands.search.applying)
                    .accessibilityIdentifier("code.replace.back")
                heading("Replace preview")
            }
        case .git:
            if let git = model.git, git.phase == .ready { CodeGitBar(git: git) }
        case .run:
            if let run = model.run { CodeRunBar(run: run, openTerminal: openTerminal) }
        }
    }

    private func heading(_ title: LocalizedStringKey) -> some View {
        Text(title).senkoType(.headline).foregroundStyle(SenkoColor.ink).lineLimit(1).accessibilityAddTraits(.isHeader)
    }
}

/// The context bar, above the strip: the banner for a request that waits while Senko is away, in every mode, then the
/// editor's status line.
struct CodePhoneContextBar: View {
    let commands: CodeCommands
    let keyboardUp: Bool

    var body: some View {
        if !commands.model.senkoOpen, let request = commands.model.senko?.agentTools.broker.current {
            CodeApprovalBanner(request: request) { commands.showApproval() }
                .padding(.bottom, SenkoSpace.s6)
                .background(SenkoColor.paper)
        }
        if commands.showsStatusLine(keyboardUp: keyboardUp) { CodeStatusLine(commands: commands, showsPath: true) }
    }
}
