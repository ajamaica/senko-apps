import SwiftUI

// The stage of the studio shell and its bar, on phones and on wide, and the phone's other slots (docs/design/senko-style.md,
// "Studio app shell"): one mode at a time, with Senko's panel, project search or the replace preview in its place
// (`CodeStage`). Android twin: code/ui/CodePhoneTabs.kt.

/// The stage. The editor stays there under everything else, so a change of mode or a fold keeps its caret, its scroll place
/// and what is being typed; covered, it is unseen, untouchable and out of the accessibility tree.
struct CodeStageView: View {
    let commands: CodeCommands
    let hardwareKeyboard: Bool
    let openMatch: (CodeSearchMatch) -> Void
    let openTerminal: () -> Void

    private var model: CodeWorkspaceModel { commands.model }

    var body: some View {
        let stage = commands.stage
        ZStack {
            CodeEditorView(model: model, commands: commands, hardwareKeyboard: hardwareKeyboard,
                           showsStatusLine: model.layout == .wide, onScreen: stage == .code)
                .opacity(stage == .code ? 1 : 0)
                .disabled(stage != .code)
                .allowsHitTesting(stage == .code)
                .accessibilityHidden(stage != .code)
            CodeStageCover(commands: commands, stage: stage, openMatch: openMatch, openTerminal: openTerminal)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(SenkoColor.paper, ignoresSafeAreaEdges: [])
    }
}

/// What `stage` shows over the editor. A wide window's pane has Files and project search from here too.
struct CodeStageCover: View {
    let commands: CodeCommands
    let stage: CodeStage
    let openMatch: (CodeSearchMatch) -> Void
    let openTerminal: () -> Void

    private var model: CodeWorkspaceModel { commands.model }

    var body: some View {
        switch stage {
        case .code: EmptyView()
        case .senko:
            if model.layout == .phone {
                SenkoColor.paper.anchorPreference(key: CodeSenkoPlace.self, value: .bounds) { $0 }
            } else if let senko = model.senko {
                CodeSenkoView(host: senko, minimize: { commands.toggleSenko() }, sideRail: false)
            } else {
                CodeSenkoLoading(loading: model.loading)
            }
        case .search:
            CodeSearchPane(search: commands.search, commands: commands, open: openMatch, close: commands.closeSearch)
        case .replacePreview:
            if let plan = commands.search.plan { CodeReplacePreview(search: commands.search, plan: plan) }
        case .files:
            CodeFileTree(model: model, opened: { model.choose(.code) })
        case .git:
            if let git = model.git { CodeGitTab(git: git) } else { CodeGitPane(branch: model.gitBranch) }
        case .run:
            if let run = model.run {
                CodeRunTab(run: run)
            } else {
                CodeRunPane(openTerminal: openTerminal)
            }
        }
    }
}

/// Where the stage leaves room for Senko's panel.
struct CodeSenkoPlace: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = value ?? nextValue() }
}

/// Senko's panel over the phone's stage. It lies over the shell, not in the stage: the shell draws nothing of its zones under
/// the Duo's side rail, and the panel has its model and Minimize there.
struct CodePhoneSenko: View {
    let commands: CodeCommands
    let sideRail: Bool?
    let place: Anchor<CGRect>

    @State private var onRail = WindowMetrics.hasSideRail()
    @Environment(\.layoutDirection) private var direction

    var body: some View {
        GeometryReader { shell in
            let stage = shell[place]
            // The stage ends at the keyboard (`askCovers`), and the panel with it.
            panel
                // The shell's hairline beside the rail is under the panel's paper: it goes on over it.
                .overlay(alignment: screenRightAlignment(in: direction)) {
                    if sideRail ?? onRail {
                        Rectangle().fill(SenkoColor.line).frame(width: SenkoBorder.regular)
                            .accessibilityHidden(true).allowsHitTesting(false)
                    }
                }
                .frame(height: stage.height)
                .padding(.top, stage.minY)
        }
        .tracksSideRail($onRail)
    }

    @ViewBuilder private var panel: some View {
        if let senko = commands.model.senko {
            CodeSenkoView(host: senko, minimize: { commands.toggleSenko() }, sideRail: sideRail)
        } else {
            CodeSenkoLoading(loading: commands.model.loading)
        }
    }
}

/// The bar over `stage`: the open files and Go to file, or the top actions of Files, Git or Run; none under Senko's panel.
struct CodeStageBar: View {
    let commands: CodeCommands
    let stage: CodeStage
    let openTerminal: () -> Void

    private var model: CodeWorkspaceModel { commands.model }

    var body: some View {
        switch stage {
        case .senko: EmptyView()
        case .code: CodeTabStrip(model: model) { commands.run(.quickOpen) }
        case .files:
            SenkoStageBar(line: .bottom) {
                CodeFileActions(model: model) { commands.run(.projectSearch) }.padding(.horizontal, SenkoSpace.s12)
            }
            .environment(\.codeCompactActions, true)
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
        if commands.showsStatusLine(keyboardUp: keyboardUp) { CodeStatusLine(commands: commands) }
    }
}
