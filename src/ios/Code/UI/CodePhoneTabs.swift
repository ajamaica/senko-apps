import SwiftUI

/// The phone layout: one tab at a time, Files · Code · Senko · Git · Run, chosen in the bottom tab bar (`code.tab.<name>`);
/// a project opens on Senko. While the software keyboard is up the tab bar and the breadcrumb step aside, so the editor
/// keeps usable room even on the folded Duo with the find bar open. Search shows in place of the tabs (the tab bar
/// marks Files). Android twin: code/ui/CodePhoneTabs.kt.
struct CodePhoneTabs: View {
    let model: CodeWorkspaceModel
    let commands: CodeCommands
    let hardwareKeyboard: Bool
    /// The software keyboard is up.
    let keyboardUp: Bool
    let openMatch: (CodeSearchMatch) -> Void
    let openTerminal: () -> Void
    let closeSearch: () -> Void

    var body: some View {
        // Read here, in the body itself, so a change brings the screen back.
        let searching = commands.search.shown
        let plan = commands.search.plan
        VStack(spacing: 0) {
            if searching {
                if let plan {
                    CodeReplacePreview(search: commands.search, plan: plan)
                } else {
                    CodeSearchPane(search: commands.search, commands: commands, open: openMatch, close: closeSearch)
                }
            } else {
                tab(model.phoneTab)
            }
            // Senko waits for an answer while another tab shows: a bar that takes the person to the request's card.
            if let senko = model.senko, let request = senko.agentTools.broker.current, searching || model.phoneTab != .senko {
                CodeApprovalBanner(request: request) {
                    commands.search.hide()
                    model.phoneTab = .senko
                    senko.revealApproval()
                }
            }
            if !keyboardUp {
                SenkoModeControl(modes: Self.modes, selection: Binding(get: { searching ? .files : model.phoneTab },
                                                                      set: { commands.search.hide(); model.phoneTab = $0 }))
                    .padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 4)
                    // Five one-word labels across a phone: each stays on one line, shrinking to fit at the largest sizes
                    // rather than breaking mid-word (German "Ausführen" at AX3). VoiceOver reads every tab's name.
                    .lineLimit(1).senkoFit(.most)
            }
        }
    }

    @ViewBuilder private func tab(_ tab: CodePhoneTab) -> some View {
        switch tab {
        case .files:
            CodeFileTree(model: model, search: { commands.run(.projectSearch) }, opened: { model.phoneTab = .code })
        case .code:
            if !model.tabs.isEmpty || model.peek != nil { CodeTabStrip(model: model) }
            // The peek (a file outside the project) has no place in the project's folders.
            if let active = model.active, !keyboardUp, !model.peekShown {
                CodeBreadcrumb(path: active.path) { path in
                    model.tree.reveal(path)
                    model.phoneTab = .files
                }
            }
            CodeEditorView(model: model, commands: commands, hardwareKeyboard: hardwareKeyboard)
        case .senko:
            if let senko = model.senko { CodeSenkoView(host: senko) } else { CodeSenkoLoading(loading: model.loading) }
        case .git:
            // Phase 4: the Git tab (CodeFeature on); the Phase 2 empty state otherwise.
            if let git = model.git { CodeGitTab(git: git) } else { CodeGitPane(branch: model.gitBranch) }
        case .run:
            // Phase 4: the Run tab (CodeFeature on); the Phase 2 empty state otherwise.
            if let run = model.run { CodeRunTab(run: run, openTerminal: openTerminal) } else { CodeRunPane(openTerminal: openTerminal) }
        }
    }

    static var modes: [SenkoMode<CodePhoneTab>] {
        [SenkoMode(id: .files, title: AppLocalized("Files"), symbol: "folder", accessibilityID: "code.tab.files"),
         SenkoMode(id: .code, title: AppLocalized("Code (app name)"), symbol: "chevron.left.forwardslash.chevron.right",
                   accessibilityID: "code.tab.code"),
         SenkoMode(id: .senko, title: AppLocalized("Senko"), symbol: "", accessibilityID: "code.tab.senko", senkoMark: true),
         SenkoMode(id: .git, title: AppLocalized("Git"), symbol: "arrow.triangle.branch", accessibilityID: "code.tab.git"),
         SenkoMode(id: .run, title: AppLocalized("Run"), symbol: "play", accessibilityID: "code.tab.run")]
    }
}
