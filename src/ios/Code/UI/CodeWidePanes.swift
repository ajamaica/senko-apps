import SwiftUI

/// The wide layout (iPad, the unfolded Duo): Files (or project search, until it closes) | the middle column (Code with
/// the collapsed terminal slot under it, Git or Run; the replace preview while it is open) | Senko. Widths come from
/// `CodeLayout.columns`; the dividers drag and save to the project's pane widths. A book fold keeps every pane and
/// divider off it. Android twin: code/ui/CodeWidePanes.kt.
struct CodeWidePanes: View {
    let model: CodeWorkspaceModel
    let commands: CodeCommands
    let hardwareKeyboard: Bool
    /// The window's fold, in window coordinates.
    let fold: CodeFold?
    let openMatch: (CodeSearchMatch) -> Void
    let openTerminal: () -> Void
    let closeSearch: () -> Void

    var body: some View {
        GeometryReader { proxy in
            let frame = proxy.frame(in: .global)
            let local = fold.map { fold in
                var moved = fold
                moved.rect = fold.rect.offsetBy(dx: -frame.minX, dy: -frame.minY)
                return moved
            }
            let searching = commands.search.shown
            let columns = CodeLayout.columns(width: frame.width, filesOpen: !model.panes.filesHidden || searching,
                                             files: model.panes.files.map { CGFloat($0) }, senko: model.panes.senko.map { CGFloat($0) },
                                             fold: local)
            HStack(spacing: 0) {
                leading(searching: searching).frame(width: max(0, columns.files))
                gap(columns.filesGap, divider: columns.filesDrags && !searching ? filesDivider(columns) : nil)
                middle(columns).frame(width: max(0, columns.editor))
                if columns.senko > 0 {
                    gap(columns.senkoGap, divider: columns.senkoDrags ? senkoDivider(columns, width: frame.width) : nil)
                    senko.frame(width: columns.senko)
                }
            }
            .frame(width: frame.width, height: frame.height, alignment: .leading)
            .onChange(of: columns.senkoInMiddle, initial: true) { _, inMiddle in
                if model.senkoInMiddle != inMiddle { model.senkoInMiddle = inMiddle }
            }
        }
    }

    // MARK: Columns

    /// Project search while it shows; else Files, or the strip with Show files while Files is hidden.
    @ViewBuilder private func leading(searching: Bool) -> some View {
        if searching {
            VStack(spacing: 0) {
                CodePaneHeader(title: "Search", symbol: "magnifyingglass") {
                    Button(action: closeSearch) { SenkoCircleLabel(symbol: "xmark") }
                        .buttonStyle(.senkoCircle)
                        .accessibilityLabel(Text("Close search")).accessibilityIdentifier("code.search.close")
                }
                CodeSearchPane(search: commands.search, commands: commands, open: openMatch, close: closeSearch)
            }
        } else if model.panes.filesHidden {
            VStack(spacing: 8) {
                Button { model.panes.filesHidden = false } label: { SenkoCircleLabel(symbol: "sidebar.leading") }
                    .buttonStyle(.senkoCircle)
                    .accessibilityLabel(Text("Show files")).accessibilityIdentifier("code.files.expand")
                Spacer()
            }
            .padding(.top, 4)
            .frame(maxWidth: .infinity)
        } else {
            VStack(spacing: 0) {
                CodePaneHeader(title: "Files", symbol: "folder") {
                    Button { model.panes.filesHidden = true } label: { SenkoCircleLabel(symbol: "sidebar.leading") }
                        .buttonStyle(.senkoCircle)
                        .accessibilityLabel(Text("Hide files")).accessibilityIdentifier("code.files.collapse")
                }
                CodeFileTree(model: model, search: { commands.run(.projectSearch) }, opened: { model.phoneTab = .code })
            }
        }
    }

    /// Code, Git or Run (Senko too when its column doesn't fit); the replace preview while it is open.
    @ViewBuilder private func middle(_ columns: CodeColumns) -> some View {
        VStack(spacing: 0) {
            if let plan = commands.search.plan {
                CodePaneHeader(title: "Replace preview", symbol: "arrow.2.squarepath") {
                    Button { commands.search.cancelPreview() } label: { SenkoCircleLabel(symbol: "xmark") }
                        .buttonStyle(.senkoCircle).disabled(commands.search.applying)
                        .accessibilityLabel(Text("Back to results")).accessibilityIdentifier("code.replace.back")
                }
                CodeReplacePreview(search: commands.search, plan: plan)
            } else {
                let tabs = CodeMiddleTab.tabs(senkoInMiddle: columns.senkoInMiddle)
                let shown = CodeLayout.middle(for: model.phoneTab, senkoInMiddle: columns.senkoInMiddle)
                EditorPanelTabs(tabs: tabs, selection: Binding(get: { CodeMiddleTab(tab: shown) },
                                                               set: { model.phoneTab = $0.tab }))
                    .padding(.horizontal, 10).padding(.vertical, 6)
                switch shown {
                case .git:
                    if let git = model.git { CodeGitTab(git: git) } else { CodeGitPane(branch: model.gitBranch) }
                case .run:
                    if let run = model.run { CodeRunTab(run: run, openTerminal: openTerminal) } else { CodeRunPane(openTerminal: openTerminal) }
                case .senko: senkoChat
                case .code, .files: code
                }
                // Senko is a tab of this column and another tab shows: the bar that takes the person to the request.
                if columns.senkoInMiddle, shown != .senko, let senko = model.senko,
                   let request = senko.agentTools.broker.current {
                    CodeApprovalBanner(request: request) { model.phoneTab = .senko; senko.revealApproval() }.padding(.bottom, 6)
                }
            }
        }
        .background(SenkoColor.paper)
    }

    @ViewBuilder private var code: some View {
        if !model.tabs.isEmpty || model.peek != nil { CodeTabStrip(model: model) }
        // The peek (a file outside the project) has no place in the project's folders.
        if let active = model.active, !model.peekShown {
            CodeBreadcrumb(path: active.path) { path in
                model.panes.filesHidden = false
                model.tree.reveal(path)
            }
        }
        CodeEditorView(model: model, commands: commands, hardwareKeyboard: hardwareKeyboard)
        // Problems opens under the editor, above the terminal's slot (its toggle sits in the slot).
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

    /// The Senko column: Code sizes it (`CodeLayout.columns`), so the panel fills it (not the shared 360–420 side panel).
    /// The panel's own header carries the Senko mark and title.
    private var senko: some View { senkoChat }

    @ViewBuilder private var senkoChat: some View {
        if let senko = model.senko { CodeSenkoView(host: senko) } else { CodeSenkoLoading(loading: model.loading) }
    }

    // MARK: Dividers

    /// A divider, or (at a fold) the fold's width of paper.
    /// Runs to the window's bottom edge, under the home indicator, like the panes' backgrounds.
    @ViewBuilder private func gap(_ width: CGFloat, divider: CodePaneDivider?) -> some View {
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

    private func filesDivider(_ columns: CodeColumns) -> CodePaneDivider {
        CodePaneDivider(id: "code.pane.divider.files", width: columns.files, range: CodeLayout.filesMin...CodeLayout.filesMax,
                        grows: .towardEnd) { model.panes.files = Double($0) }
    }

    private func senkoDivider(_ columns: CodeColumns, width: CGFloat) -> CodePaneDivider {
        CodePaneDivider(id: "code.pane.divider.senko", width: columns.senko,
                        range: CodeLayout.senkoMin...max(CodeLayout.senkoMin, (width / 2).rounded(.down)),
                        grows: .towardStart) { model.panes.senko = Double($0) }
    }
}

/// A tab of the wide middle column (`EditorPanelTabs`): Code, Git, Run, and Senko when its column doesn't fit.
struct CodeMiddleTab: EditorPanelTab {
    let tab: CodePhoneTab
    var id: CodePhoneTab { tab }

    var title: String {
        switch tab {
        case .code, .files: AppLocalized("Code (app name)")
        case .git: AppLocalized("Git")
        case .run: AppLocalized("Run")
        case .senko: AppLocalized("Senko")
        }
    }

    var symbol: String {
        switch tab {
        case .code, .files: "chevron.left.forwardslash.chevron.right"
        case .git: "arrow.triangle.branch"
        case .run: "play"
        case .senko: ""
        }
    }

    var testID: String { "code.pane.\(tab == .files ? "code" : tab.rawValue)" }
    var senkoMark: Bool { tab == .senko }

    static func tabs(senkoInMiddle: Bool) -> [CodeMiddleTab] {
        ([.code, .git, .run] + (senkoInMiddle ? [.senko] : [])).map(CodeMiddleTab.init(tab:))
    }
}
