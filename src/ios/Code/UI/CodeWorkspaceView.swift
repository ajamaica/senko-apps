import SwiftUI

/// The open project's screen: the project's title and branch, ✕, Go to file and ⋯ (and Search on wide windows), over
/// the phone tabs (`CodePhoneTabs`) or the wide panes (`CodeWidePanes`), as `CodeLayout` decides from the window. On the
/// folded iPhone Duo, ✕, Go to file and ⋯ go to the side rail (`CodeChrome`). Everything shown (tabs, cursors, the phone
/// tab, pane widths) lives in `CodeWorkspaceModel`, so a fold, an unfold or the Duo's brief background layout loses
/// nothing; layout switches wait for the foreground. The library (or `CodeProjectScreen`) opened the project and holds it while this shows; the
/// workspace model takes its own hold, flushes autosave and closes its buffers before ✕ dismisses; the library closes it
/// when its cover goes any other way (`CodeOpenWorkspace`), never this view on disappearing.
struct CodeWorkspaceView: View {
    let project: CodeRecent
    /// Leaves the workspace once its project has closed; nil dismisses it (the library's cover).
    private let onClose: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var model: CodeWorkspaceModel
    @State private var closing = false
    /// Shortcuts, keyboard-bar keys and palette rows, and which of Go to file and the palette is up.
    @State private var commands: CodeCommands
    @State private var hardwareKeyboard = OfficeHardwareKeyboard()
    /// iPhone Duo's side rail (see `tracksSideRail`).
    @State private var sideRail = WindowMetrics.hasSideRail()
    /// The whole window, keyboard included, and the hinge: what `CodeLayout` reads.
    @State private var windowSize: CGSize = .zero
    /// Which measured window sizes the layout takes (never the Duo's background snapshot size).
    @State private var sizeGate = CodeWindowSizeGate()
    /// The window this screen is in (its scene's activation state gates layout changes).
    @State private var windowRef = CodeWindowRef()
    @State private var posture: HingePosture = .unavailable
    /// The software keyboard is up (a hardware keyboard's bar alone doesn't count).
    @State private var keyboardUp = false
    /// Wide panes: how far the content keeps up from the bottom for that keyboard (`CodeLayout.keyboardInset`), in whole
    /// points so the keyboard's own small frame changes don't lay the workspace out again.
    @State private var keyboardInset: CGFloat = 0
    @State private var terminal = false

    /// A workspace over `model`. Its owner closes the model when the workspace goes for good (the library's
    /// `CodeOpenWorkspace`; tests close their own).
    init(model: CodeWorkspaceModel, onClose: (() -> Void)? = nil) {
        self.onClose = onClose
        project = model.project
        _model = State(initialValue: model)
        _commands = State(initialValue: CodeCommands(model: model))
    }

    private var fold: CodeFold? { CodeLayout.fold(posture: posture, size: windowSize) }
    /// A book fold down the window: the bar's title and actions keep to either side of it.
    private var bookFold: CodeFold? {
        guard let fold, fold.isBook, fold.rect.minX > 0, fold.rect.maxX < windowSize.width else { return nil }
        return fold
    }

    var body: some View {
        // Read here, in the body itself: the navigation stack's content alone doesn't bring the screen back for them.
        let searching = commands.search.shown
        let placement = CodeChrome.actions(mode: model.layout, sideRail: sideRail)
        NavigationStack {
            VStack(spacing: 0) {
                if !model.droppedAtRestore.isEmpty {
                    CodeRestoreNotice(names: model.droppedAtRestore.map { ($0 as NSString).lastPathComponent }) {
                        model.dismissRestoreNotice()
                    }
                    .padding(.vertical, 4)
                    // In book posture it keeps to the side before the fold.
                    .frame(width: bookFold.map { max(0, $0.rect.minX - 8) })
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                if model.layout == .wide {
                    CodeWidePanes(model: model, commands: commands, hardwareKeyboard: hardwareKeyboard.attached, fold: fold,
                                  openMatch: openMatch, openTerminal: { terminal = true }, closeSearch: closeSearch)
                        // Rules frame the panes: one under the bar, and one closing them off from the side rail (the
                        // rail is on the right in every language).
                        .overlay(alignment: .top) {
                            Rectangle().fill(SenkoColor.line).frame(height: CodeLayout.divider)
                                .allowsHitTesting(false).accessibilityHidden(true)
                        }
                        .overlay {
                            if sideRail {
                                HStack(spacing: 0) {
                                    Spacer(minLength: 0)
                                    Rectangle().fill(SenkoColor.line).frame(width: CodeLayout.divider)
                                }
                                .environment(\.layoutDirection, .leftToRight)
                                .allowsHitTesting(false).accessibilityHidden(true)
                            }
                        }
                } else {
                    CodePhoneTabs(model: model, commands: commands, hardwareKeyboard: hardwareKeyboard.attached,
                                  keyboardUp: keyboardUp, openMatch: openMatch, openTerminal: { terminal = true },
                                  closeSearch: closeSearch)
                        .frame(width: phoneWidth)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                // Wide panes: the keyboard's room comes from its frame, not SwiftUI's keyboard safe area. A hardware
                // keyboard's bar (or a frame left over from before a fold) otherwise held an empty band across the bottom
                // of every pane on the unfolded Duo. The phone layout keeps SwiftUI's keyboard avoidance (its tab bar
                // and Senko's composer are built around it).
                .padding(.bottom, model.layout == .wide ? keyboardInset : 0)
                .ignoresSafeArea(model.layout == .wide ? .keyboard : [], edges: .bottom)
                .background(CodeKeyHost(commands: commands).frame(width: 0, height: 0).accessibilityHidden(true))
                .background(SenkoColor.paper)
                // No top scroll edge effect (the panes' lists; the editor's text view turns its own off): on Duo's
                // outer display its soft band showed as a lighter line across the top, over the bar's paper.
                .scrollEdgeEffectHidden(true, for: .top)
                .toolbar {
                    // A fold splits the panes. Never center a heading across the hinge.
                    ToolbarItem(placement: .principal) {
                        if bookFold == nil || placement.leading.isEmpty { title }
                    }
                    if !placement.leading.isEmpty {
                        ToolbarItem(placement: .topBarLeading) {
                            HStack(spacing: 12) {
                                ForEach(placement.leading, id: \.self) { action($0, inBar: true) }
                                if let bookFold {
                                    title.frame(maxWidth: max(0, bookFold.rect.minX - 80), alignment: .center)
                                }
                            }
                        }.sharedBackgroundVisibility(.hidden)
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        HStack(spacing: 4) { ForEach(placement.trailing, id: \.self) { action($0, inBar: true) } }
                    }.sharedBackgroundVisibility(.hidden)
                }
                .navigationBarTitleDisplayMode(.inline)
                // Paper on every tab, as the other editors' bars: the editor's text view otherwise turns the bar to its
                // scrolled (lighter, ruled) look on the Code tab only.
                .toolbarBackground(SenkoColor.paper, for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
                .sideRailActions(sideRail) {
                    ForEach(placement.rail, id: \.self) { action($0, inBar: false).buttonStyle(.plain) }
                }
                .tracksSideRail($sideRail)
        }
        .tint(SenkoColor.ember).foregroundStyle(SenkoColor.ink)
        .background {
            // The window's own bounds (not the content's, which the Duo's rail, the bars and the keyboard cut into).
            CodeWindowSizeReader(window: windowRef) { size, scene in
                if sizeGate.observe(size, active: CodeWindowSizeGate.isActive(scene)) {
                    windowSize = sizeGate.applied
                }
            }
            .accessibilityHidden(true)
        }
        .onHingePostureChange { posture = $0 }
        .task { await model.load() }
        #if DEBUG
        .task { await CodeGateFixture.run(model) }
        #endif
        .onAppear {
            hardwareKeyboard.start()
            applyLayout()
            settleSize()
        }
        .onChange(of: windowSize) { applyLayout() }
        .onChange(of: posture) { applyLayout() }
        .onChange(of: typeSize) { applyLayout() }
        .onChange(of: model.layout) { commands.reclaimKeys() }
        .onChange(of: model.activeTab) { commands.reclaimKeys() }
        .onChange(of: model.phoneTab) { _, tab in
            commands.reclaimKeys()
            // A shell may have made or removed files since the list was read: Files shows the folder as it is now.
            if tab == .files { Task { await model.foregrounded() } }
        }
        // A finished run usually leaves files behind (a build, a migration): the tree and the open tabs follow.
        .onChange(of: model.run?.state.isActive) { _, active in
            if active == false { Task { await model.foregrounded() } }
        }
        .onChange(of: searching) { commands.reclaimKeys() }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { note in
            keyboard(softwareKeyboard(note))
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in keyboard(nil) }
        .onChange(of: scenePhase) { _, phase in
            // Sizes seen while away (the Duo's switcher snapshot) never apply; a real change while away does, a moment
            // after the return, unless a newer size came.
            if phase == .active { settleSize() }
            // Leaving the foreground saves what is pending before the app can be suspended.
            let background = CodeBackgroundTask(name: "code.autosave")
            Task {
                await model.scenePhaseChanged(phase)
                background.end()
            }
        }
        // No close on disappearing: the Terminal's full-screen cover takes this view off screen while the project stays
        // open. ✕ closes it (requestClose), and the library closes it when its cover goes (CodeOpenWorkspace).
        .sheet(isPresented: $commands.quickOpen, onDismiss: { commands.reclaimKeys() }) {
            CodeQuickOpen(model: model) { path in
                commands.quickOpen = false
                Task {
                    await model.open(path, preview: true)
                    if model.active?.path == path { model.phoneTab = .code }
                }
            }
        }
        .sheet(isPresented: $commands.palette, onDismiss: { commands.paletteDismissed() }) {
            CodeCommandPalette(commands: commands)
        }
        .sheet(isPresented: $commands.outline, onDismiss: { commands.reclaimKeys() }) {
            CodeOutlineSheet(model: model)
        }
        .sheet(isPresented: $commands.problems, onDismiss: { commands.reclaimKeys() }) {
            CodeProblemsSheet(model: model)
        }
        .sheet(item: $model.locations, onDismiss: { commands.reclaimKeys() }) { shown in
            CodeLocationsSheet(model: model, shown: shown)
        }
        .sheet(item: $model.renaming, onDismiss: { commands.reclaimKeys() }) { rename in
            CodeRenameSheet(rename: rename)
        }
        .sheet(item: $model.codeActions, onDismiss: { commands.reclaimKeys() }) { actions in
            CodeActionsSheet(actions: actions)
        }
        .sheet(isPresented: $commands.languageServer, onDismiss: {
            if commands.outlineAfterServer {
                commands.outlineAfterServer = false
                commands.run(.outline)
            }
            commands.reclaimKeys()
        }) {
            if let language = model.language, let tab = model.active {
                CodeServerSheet(service: language, language: tab.language) { commands.outlineAfterServer = true }
            }
        }
        .fullScreenCover(isPresented: $terminal, onDismiss: {
            commands.reclaimKeys()
            // What the person did in the Terminal shows in the project at once.
            Task { await model.foregrounded() }
        }) { CodeTerminalScreen(title: model.run?.title, directory: model.run?.guestRoot) }
        .confirmationDialog("Unsaved changes", isPresented: Self.unsavedShown(model),
                            titleVisibility: .visible) {
            Button { answer(.saveMine) } label: { Label("Save my version", systemImage: "checkmark") }
                .accessibilityIdentifier("code.editor.unsaved.save")
            Button(role: .destructive) { answer(.discard) } label: { Label("Discard", systemImage: "trash") }
                .accessibilityIdentifier("code.editor.unsaved.discard")
            Button(role: .cancel) { answer(.cancel) } label: { Label("Cancel", systemImage: "xmark") }
                .accessibilityIdentifier("code.editor.unsaved.cancel")
        } message: {
            Text("Some edits aren’t saved in their files yet. Choose what happens to them.")
        }
        .alert("Code (app name)", isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(verbatim: model.error ?? "") }
    }

    // MARK: Layout

    /// The phone layout's width: the window, or the side before a book fold.
    private var phoneWidth: CGFloat? {
        guard windowSize.width > 0, let fold, fold.isBook else { return nil }
        return CodeLayout.phoneWidth(width: windowSize.width, fold: fold)
    }

    /// A moment after (re)appearing or coming back: a size the window took while away applies if nothing newer came.
    private func settleSize() {
        sizeGate.becameActive()
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(500))
            if sizeGate.settle() { windowSize = sizeGate.applied }
            // A posture or text size that changed while away applies now.
            applyLayout()
        }
    }

    /// Takes the layout the window calls for, from the sizes `sizeGate` let through (never the Duo's background
    /// snapshot size), so a background pass never rebuilds the workspace.
    private func applyLayout() {
        // Not while the scene isn't active (a posture or text-size change there applies on the return, `settleSize`).
        guard windowSize.width > 0, CodeWindowSizeGate.isActive(windowRef.window?.windowScene?.activationState) else { return }
        let mode = CodeLayout.mode(width: windowSize.width, height: windowSize.height, idiom: UIDevice.current.userInterfaceIdiom,
                                   accessibility: typeSize.isAccessibilitySize, fold: fold)
        guard mode != model.layout else { return }
        model.layout = mode
        if mode == .phone { model.senkoInMiddle = false }
    }

    /// Takes the software keyboard's frame (nil: none) and the room the content keeps for it, from the window alone (the
    /// content ends at the window's bottom safe area), so no measured layout feeds back into it.
    private func keyboard(_ frame: CGRect?) {
        let up = frame != nil
        if keyboardUp != up { keyboardUp = up }
        var inset: CGFloat = 0
        if model.layout == .wide, let window = windowRef.window {
            var content = window.bounds
            content.size.height -= window.safeAreaInsets.bottom
            inset = CodeLayout.keyboardInset(keyboard: frame, container: content).rounded()
        }
        if keyboardInset != inset { keyboardInset = inset }
    }

    /// The software keyboard's end frame in window coordinates while it covers part of the screen; nil when it hides or
    /// for a hardware keyboard's bar alone.
    private func softwareKeyboard(_ note: Notification) -> CGRect? {
        guard let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return nil }
        let screen = WindowMetrics.bounds()
        guard frame.height > CodeLayout.softwareKeyboardMin, frame.minY < screen.maxY - 1 else { return nil }
        // The notification's frame is in screen coordinates; the panes measure themselves in the window's.
        guard let window = windowRef.window else { return frame }
        return window.convert(frame, from: window.screen.coordinateSpace)
    }

    // MARK: Bar

    /// Whether the unsaved-changes dialog shows. It going away without an answer (a tap outside its iPad popover)
    /// counts as Cancel, so commands run again and the next ✕ asks again.
    static func unsavedShown(_ model: CodeWorkspaceModel) -> Binding<Bool> {
        Binding(get: { model.unsaved != nil }, set: { shown in if !shown { model.unsavedDismissed() } })
    }

    private func leave() { if let onClose { onClose() } else { dismiss() } }

    /// Unsaved changes answered: a project close that went ahead dismisses the workspace.
    private func answer(_ choice: CodeUnsavedChoice) {
        let request = model.unsaved
        Task {
            if await model.resolveUnsaved(choice), request == .project { leave() }
        }
    }

    /// The title sits at the bar's leading edge (wide panes, book posture) rather than in its centre.

    /// The project's title and branch, or Search / Replace preview over it while the phone shows Search.
    @ViewBuilder private var title: some View {
        if commands.search.shown, model.layout == .phone {
            VStack(spacing: 0) {
                Text(commands.search.plan == nil ? LocalizedStringKey("Search") : LocalizedStringKey("Replace preview"))
                    .senkoType(.headline).foregroundStyle(SenkoColor.ink)
                    .accessibilityAddTraits(.isHeader)
                Text(verbatim: project.title).senkoType(.caption).foregroundStyle(SenkoColor.secondary)
            }
            .lineLimit(1)
        } else {
            VStack(spacing: 0) {
                Text(verbatim: project.title).senkoType(.headline)
                    .foregroundStyle(SenkoColor.ink).lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("code.workspace.title")
                if let branch = model.gitBranch {
                    // Title and icon: a bar's Label otherwise draws its icon alone.
                    Label { Text(verbatim: branch) } icon: { Image(systemName: "arrow.triangle.branch") }
                        .labelStyle(.titleAndIcon)
                        .senkoType(.caption).foregroundStyle(SenkoColor.secondary).lineLimit(1)
                        .accessibilityLabel(Text("Branch \(branch)"))
                }
            }
        }
    }

    @ViewBuilder private func action(_ action: CodeChrome.Action, inBar: Bool) -> some View {
        switch action {
        case .close: leadingButton
        case .quickOpen:
            if !(commands.search.shown && model.layout == .phone) {
                quickOpenButton(capsule: inBar && model.layout == .wide && bookFold == nil)
            }
        case .search:
            if bookFold == nil {
                Button { commands.run(.projectSearch) } label: { Label("Search", systemImage: "magnifyingglass") }
                    .labelStyle(.titleAndIcon)
                    .buttonStyle(.senko(.secondary))
                    .accessibilityIdentifier(action.accessibilityID)
            } else {
                // After a book fold the actions are circles, so they fit the side after it.
                Button { commands.run(.projectSearch) } label: { SenkoCircleLabel(symbol: "magnifyingglass") }
                    .accessibilityLabel(Text("Search")).accessibilityIdentifier(action.accessibilityID)
            }
        case .more: moreMenu
        }
    }

    /// ✕ for the project; on the phone, ✕ for Search and ‹ back to the results from the replace preview.
    @ViewBuilder private var leadingButton: some View {
        if model.layout == .phone, commands.search.plan != nil {
            Button { commands.search.cancelPreview() } label: { SenkoCircleLabel(symbol: "chevron.backward") }
                .disabled(commands.search.applying)
                .accessibilityLabel(Text("Back to results")).accessibilityIdentifier("code.replace.back")
        } else if model.layout == .phone, commands.search.shown {
            Button(action: closeSearch) { SenkoCircleLabel(symbol: "xmark") }
                .accessibilityLabel(Text("Close search")).accessibilityIdentifier("code.search.close")
        } else {
            closeButton
        }
    }

    private func closeSearch() {
        commands.search.hide()
        commands.reclaimKeys()
    }

    /// A tapped result: the file in the editor with the match selected (the phone leaves Search; wide keeps it beside).
    private func openMatch(_ match: CodeSearchMatch) {
        let selection = CodeSel(anchor: CodePos(line: match.line, col: match.start), head: CodePos(line: match.line, col: match.end))
        Task {
            await model.show(match.path, selection: selection)
            guard model.active?.path == match.path else { return }
            if model.layout == .phone { commands.search.hide() }
            model.phoneTab = .code
        }
    }

    @ViewBuilder private func quickOpenButton(capsule: Bool) -> some View {
        if capsule {
            Button { commands.quickOpen = true } label: { Label("Go to file", systemImage: "doc.text.magnifyingglass") }
                .labelStyle(.titleAndIcon)
                .buttonStyle(.senko(.secondary))
                .disabled(model.session == nil)
                .accessibilityIdentifier("code.workspace.quickOpen")
        } else {
            Button { commands.quickOpen = true } label: { SenkoCircleLabel(symbol: "doc.text.magnifyingglass") }
                .disabled(model.session == nil)
                .accessibilityLabel(Text("Go to file")).accessibilityIdentifier("code.workspace.quickOpen")
        }
    }

    /// ⋯: the command palette, project search (the phone's bar has no Search) and the Terminal.
    private var moreMenu: some View {
        Menu {
            Button { commands.run(.commandPalette) } label: { Label("Command palette", systemImage: "command") }
                .accessibilityIdentifier("code.workspace.more.palette")
            if model.layout == .phone {
                Button { commands.run(.projectSearch) } label: { Label("Search in project", systemImage: "magnifyingglass") }
                    .accessibilityIdentifier("code.workspace.more.search")
            }
            Button { terminal = true } label: { Label("Open Terminal", systemImage: "terminal") }
                .accessibilityIdentifier("code.workspace.more.terminal")
        } label: { SenkoCircleLabel(symbol: "ellipsis") }
            .disabled(model.session == nil)
            .accessibilityLabel(Text("More")).accessibilityIdentifier(CodeChrome.Action.more.accessibilityID)
    }

    private var closeButton: some View {
        Button {
            guard !closing else { return }
            closing = true
            Task {
                if await model.requestClose() { leave() } else { closing = false }
            }
        } label: { SenkoCircleLabel(symbol: "xmark") }
            .accessibilityLabel(Text("Close project")).accessibilityIdentifier(CodeChrome.Action.close.accessibilityID)
            .opensInWindow(leave: {
                guard !closing else { return false }
                closing = true
                guard await model.requestClose() else { closing = false; return false }
                leave()
                // The project is one window's at a time: the new one opens it once this one has let go.
                let id = model.project.id
                for _ in 0..<250 where CodeLiveWorkspaces.isLive(id) { try? await Task.sleep(for: .milliseconds(20)) }
                return !CodeLiveWorkspaces.isLive(id)
            }, route: {
                guard let root = await model.coordinator.root(model.project.id) else { return nil }
                return .code(projectURL: root)
            })
    }
}

/// Reports the size of the window it is in whenever it lays out (a fold, a rotation, a resize), from UIKit: the whole
/// window, whatever safe area the content keeps out of.
private struct CodeWindowSizeReader: UIViewRepresentable {
    let window: CodeWindowRef
    let changed: (CGSize, UIScene.ActivationState?) -> Void

    func makeUIView(context: Context) -> ReaderView {
        let view = ReaderView()
        view.isUserInteractionEnabled = false
        view.changed = changed
        view.ref = window
        return view
    }

    func updateUIView(_ view: ReaderView, context: Context) {
        view.changed = changed
        view.ref = window
    }

    final class ReaderView: UIView {
        var changed: ((CGSize, UIScene.ActivationState?) -> Void)?
        var ref: CodeWindowRef?
        private var reported: CGSize = .zero

        override func didMoveToWindow() {
            super.didMoveToWindow()
            report()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            report()
        }

        private func report() {
            ref?.window = window
            guard let size = window?.bounds.size, size != reported, size.width > 0 else { return }
            reported = size
            let scene = window?.windowScene?.activationState
            // Out of the layout pass: the change re-renders the workspace.
            DispatchQueue.main.async { [weak self] in self?.changed?(size, scene) }
        }
    }
}

/// The window a workspace screen is in, weakly (its scene's activation state gates layout changes).
@MainActor final class CodeWindowRef {
    weak var window: UIWindow?
}

/// A background task for the last saves before suspension. iOS calling time ends it (an expiration handler), so a slow
/// flush never gets the app killed; `end` ends it once.
@MainActor final class CodeBackgroundTask {
    private var id: UIBackgroundTaskIdentifier = .invalid

    init(name: String) {
        id = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            MainActor.assumeIsolated { self?.end() }
        }
    }

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
