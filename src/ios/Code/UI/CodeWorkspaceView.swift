import SwiftUI

/// The open project's screen, in the studio app shell (docs/design/senko-style.md, "Studio app shell"): the shell's bar and
/// Project menu over one mode at a time with the tool strip (the phone layout), or over the wide panes (`CodeWidePanes`), as
/// `CodeLayout` decides from the window. Everything shown (tabs, cursors, the mode, Senko's panel, pane widths) lives in
/// `CodeWorkspaceModel`, so a fold, an unfold or the Duo's brief background layout loses nothing; layout switches wait for
/// the foreground. The library (or `CodeProjectScreen`) opened the project and holds it while this shows; the workspace model
/// takes its own hold, flushes autosave and closes its buffers before ✕ dismisses; the library closes it when its cover goes
/// any other way (`CodeOpenWorkspace`), never this view on disappearing.
struct CodeWorkspaceView: View {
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
    /// Tests: the Duo side rail as given instead of the window's.
    private let sideRailOverride: Bool?
    /// The Project menu is out of the way of what the workspace presents (`ShellPanelGate`).
    @State private var menuGone = false
    /// Delete, or a Remove from recents that would discard kept edits, waits for the person's answer.
    @State private var confirming: CodeRemoval?
    /// The whole window, keyboard included, and the hinge: what `CodeLayout` reads.
    @State private var windowSize: CGSize = .zero
    /// Which measured window sizes the layout takes (never the Duo's background snapshot size).
    @State private var sizeGate = CodeWindowSizeGate()
    /// The window this screen is in (its scene's activation state gates layout changes).
    @State private var windowRef = CodeWindowRef()
    @State private var posture: HingePosture = .unavailable
    /// The software keyboard is up (a hardware keyboard's bar alone doesn't count).
    @State private var keyboardUp = false
    /// Phones: any keyboard's frame in the window, a hardware one's bar included.
    @State private var keyboardFrame: CGRect?
    /// Wide panes: how far the content keeps up from the bottom for that keyboard (`CodeLayout.keyboardInset`), in whole
    /// points so the keyboard's own small frame changes don't lay the workspace out again.
    @State private var keyboardInset: CGFloat = 0
    @State private var terminal = false

    /// A workspace over `model`. Its owner closes the model when the workspace goes for good (the library's
    /// `CodeOpenWorkspace`; tests close their own).
    init(model: CodeWorkspaceModel, sideRailOverride: Bool? = nil, onClose: (() -> Void)? = nil) {
        self.onClose = onClose
        self.sideRailOverride = sideRailOverride
        _model = State(initialValue: model)
        _commands = State(initialValue: CodeCommands(model: model))
    }

    private var fold: CodeFold? { CodeLayout.fold(posture: posture, size: windowSize) }

    var body: some View { presenting }

    /// The shell in its place in the window.
    private var placed: some View {
        let wide = model.layout == .wide
        return shell
            .overlayPreferenceValue(CodeSenkoPlace.self) { place in
                if let place { CodePhoneSenko(commands: commands, keyboard: keyboardFrame, sideRail: sideRailOverride, place: place) }
            }
            // On a book fold the phone layout keeps to the side before it.
            .frame(width: phoneWidth)
            .frame(maxWidth: .infinity, alignment: .leading)
            // Wide panes: the keyboard's room comes from its frame, not SwiftUI's keyboard safe area. A hardware keyboard's
            // bar (or a frame left over from before a fold) otherwise held an empty band across the bottom of every pane on
            // the unfolded Duo. The phone layout keeps SwiftUI's keyboard avoidance.
            .padding(.bottom, wide ? keyboardInset : 0)
            .ignoresSafeArea(wide ? .keyboard : [], edges: .bottom)
            .background(CodeKeyHost(commands: commands).frame(width: 0, height: 0).accessibilityHidden(true))
            .background(SenkoColor.paper.ignoresSafeArea())
            // No top scroll edge effect (the panes' lists; the editor's text view turns its own off): on Duo's outer
            // display its soft band showed as a lighter line across the top, over the bar's paper.
            .scrollEdgeEffectHidden(true, for: .top)
            .tint(SenkoColor.ember).foregroundStyle(SenkoColor.ink)
    }

    /// What the workspace follows: the window, the keyboard, the modes and the scene.
    private var following: some View {
        // Read here, in the view itself, so the screen comes back for them.
        let stage = commands.stage
        let searching = commands.search.shown
        let editing = commands.editorShows
        return placed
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
            commands.followModes()
            applyLayout()
            settleSize()
        }
        .onChange(of: windowSize) { applyLayout() }
        .onChange(of: posture) { applyLayout() }
        .onChange(of: typeSize) { applyLayout() }
        .onChange(of: model.layout) { commands.reclaimKeys() }
        .onChange(of: model.activeTab) { commands.reclaimKeys() }
        .onChange(of: stage) { _, stage in
            commands.reclaimKeys()
            // A shell may have made or removed files since the list was read: Files shows the folder as it is now.
            if stage == .files { Task { await model.foregrounded() } }
        }
        // The editor's lists and cards go with it: left open unseen, one would take the next Escape.
        .onChange(of: editing) { _, editing in if !editing { model.dismissPopups() } }
        .onChange(of: model.phoneTab) { commands.reclaimKeys() }
        // A finished run usually leaves files behind (a build, a migration): the tree and the open tabs follow.
        .onChange(of: model.run?.state.isActive) { _, active in
            if active == false { Task { await model.foregrounded() } }
        }
        .onChange(of: searching) { commands.reclaimKeys() }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { note in
            let frame = model.layout == .phone ? Self.windowFrame(note, in: windowRef.window) : nil
            if keyboardFrame != frame { keyboardFrame = frame }
            keyboard(softwareKeyboard(note))
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            if keyboardFrame != nil { keyboardFrame = nil }
            keyboard(nil)
        }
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
    }

    /// The sheets, the Terminal and the alerts, each after the Project menu has gone.
    private var presenting: some View {
        following
        // No close on disappearing: the Terminal's full-screen cover takes this view off screen while the project stays
        // open. ✕ closes it (requestClose), and the library closes it when its cover goes (CodeOpenWorkspace).
        .sheet(isPresented: clear($commands.quickOpen), onDismiss: { commands.reclaimKeys() }) {
            CodeQuickOpen(model: model) { path in
                commands.quickOpen = false
                Task {
                    await model.open(path, preview: true)
                    if model.active?.path == path { model.choose(.code) }
                }
            }
        }
        .sheet(isPresented: clear($commands.palette), onDismiss: { commands.paletteDismissed() }) {
            CodeCommandPalette(commands: commands)
        }
        .sheet(isPresented: clear($commands.outline), onDismiss: { commands.reclaimKeys() }) {
            CodeOutlineSheet(model: model)
        }
        .sheet(isPresented: clear($commands.problems), onDismiss: { commands.reclaimKeys() }) {
            CodeProblemsSheet(model: model)
        }
        .sheet(item: clear($model.locations), onDismiss: { commands.reclaimKeys() }) { shown in
            CodeLocationsSheet(model: model, shown: shown)
        }
        .sheet(item: clear($model.renaming), onDismiss: { commands.reclaimKeys() }) { rename in
            CodeRenameSheet(rename: rename)
        }
        .sheet(item: clear($model.codeActions), onDismiss: { commands.reclaimKeys() }) { actions in
            CodeActionsSheet(actions: actions)
        }
        .sheet(isPresented: clear($commands.languageServer), onDismiss: {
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
        .fullScreenCover(isPresented: clear($terminal), onDismiss: {
            commands.reclaimKeys()
            // What the person did in the Terminal shows in the project at once.
            Task { await model.foregrounded() }
        }) { CodeTerminalScreen(title: model.run?.title, directory: model.run?.guestRoot) }
        .confirmationDialog("Unsaved changes", isPresented: clear(Self.unsavedShown(model)),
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
        .alert("Delete project?", isPresented: clear(asking(.delete))) {
            Button("Delete", role: .destructive) { close(removing: .delete) }
                .accessibilityIdentifier("code.workspace.delete.confirm")
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("“\(model.title)” and its files are removed from this device.")
        }
        .alert(Text("Remove “\(model.title)” from recents?"), isPresented: clear(asking(.forget))) {
            Button("Cancel", role: .cancel) {}
            Button(role: .destructive) { close(removing: .forget) } label: { Label("Remove from recents", systemImage: "xmark.circle") }
                .accessibilityIdentifier("code.workspace.forget.confirm")
        } message: {
            Text("Unsaved edits kept from last time will be discarded. The project’s folder stays.")
        }
        .alert("Code (app name)", isPresented: clear(Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } }))) {
            Button("OK", role: .cancel) {}
        } message: { Text(verbatim: model.error ?? "") }
    }

    // MARK: The shell

    private var shell: some View {
        let wide = model.layout == .wide
        let actions = CodeShellActions(delete: { confirming = .delete }, forget: forget)
        return StudioShell(document: model.shellDocument, commands: commands.shellCommands { close() },
                           menu: commands.shellMenu(actions, keyboardUp: keyboardUp), ids: .code, form: wide ? .wide : .compact,
                           tools: commands.shellTools, columnTools: [], toolsLabel: "Code (app name)", toolsID: "code.tabs.modes",
                           stageBarEdge: .top, keyboardUp: !wide && keyboardUp, openInWindow: newWindow,
                           sideRailOverride: sideRailOverride) {
            if !model.droppedAtRestore.isEmpty {
                CodeRestoreNotice(names: model.droppedAtRestore.map { ($0 as NSString).lastPathComponent }) {
                    model.dismissRestoreNotice()
                }
                .padding(.vertical, SenkoSpace.s4)
                // In book posture it keeps to the side before the fold.
                .frame(width: wide ? bookFold.map { max(0, $0.rect.minX - SenkoSpace.s8) } : nil)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        } stage: {
            Group {
                if wide {
                    CodeWidePanes(model: model, commands: commands, hardwareKeyboard: hardwareKeyboard.attached, fold: fold,
                                  openMatch: openMatch, openTerminal: { terminal = true }, closeSearch: commands.closeSearch)
                } else {
                    CodePhoneStage(commands: commands, hardwareKeyboard: hardwareKeyboard.attached,
                                   openMatch: openMatch, openTerminal: { terminal = true })
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .environment(\.codePresents, menuGone)
            .modifier(ShellPanelGate(wanted: wantsToPresent, open: $menuGone))
            .modifier(CodeFilePromptSheets(model: model, open: menuGone))
        } stageBar: {
            if !wide { CodePhoneStageBar(commands: commands) { terminal = true } }
        } workspace: {
            EmptyView()
        } contextBar: {
            if !wide { CodePhoneContextBar(commands: commands, keyboardUp: keyboardUp) }
        } panelAccessory: {
            EmptyView()
        } panelBody: {
            EmptyView()
        } columnFoot: {
            EmptyView()
        } leadingPane: {
            EmptyView()
        } inspector: {
            EmptyView()
        }
    }

    /// Something of the workspace's own is to be presented: it waits for the Project menu to go.
    private var wantsToPresent: Bool {
        commands.quickOpen || commands.palette || commands.outline || commands.problems || commands.languageServer
            || model.locations != nil || model.renaming != nil || model.codeActions != nil || terminal || model.unsaved != nil
            || confirming != nil || model.error != nil || model.filePrompts.isAsking || commands.modeAsks
    }

    /// `shown` once the Project menu has gone.
    private func clear(_ shown: Binding<Bool>) -> Binding<Bool> {
        Binding(get: { menuGone && shown.wrappedValue }, set: { shown.wrappedValue = $0 })
    }

    private func clear<Item>(_ shown: Binding<Item?>) -> Binding<Item?> {
        Binding(get: { menuGone ? shown.wrappedValue : nil }, set: { shown.wrappedValue = $0 })
    }

    private func asking(_ removal: CodeRemoval) -> Binding<Bool> {
        Binding(get: { confirming == removal }, set: { if !$0, confirming == removal { confirming = nil } })
    }

    // MARK: Layout

    /// A book fold down the window: the notice keeps to the side before it.
    private var bookFold: CodeFold? {
        guard let fold, fold.isBook, fold.rect.minX > 0, fold.rect.maxX < windowSize.width else { return nil }
        return fold
    }

    /// The phone layout's width: the window, or the side before a book fold.
    private var phoneWidth: CGFloat? {
        guard model.layout == .phone, windowSize.width > 0, let fold, fold.isBook else { return nil }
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
        return Self.windowFrame(note, in: windowRef.window)
    }

    /// The keyboard's end frame in `window`: the notification's is in screen coordinates, and the content measures itself in
    /// the window's.
    private static func windowFrame(_ note: Notification, in window: UIWindow?) -> CGRect? {
        guard let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return nil }
        guard let window else { return frame }
        return window.convert(frame, from: window.screen.coordinateSpace)
    }

    // MARK: Leaving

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

    /// ✕, and the Project menu's Delete and Remove from recents (`removal`, done by the screen that opened the project once
    /// it is let go). Waits for a replace that is writing files; Delete then closes without asking about edits, which go with
    /// the files.
    private func close(removing removal: CodeRemoval? = nil) {
        guard !closing else {
            SenkoPassingNote.show(CodeWorkspaceModel.stillWorking, systemImage: "hourglass")
            return
        }
        closing = true
        Task {
            defer { closing = false }
            guard await commands.replaceSettled() else { return }
            model.removal = removal
            if removal == .delete { await model.close(answered: true) } else if await !model.requestClose() { return }
            leave()
        }
    }

    /// Remove from recents, asked about first when it would discard edits kept from an earlier close, as in the library.
    private func forget() {
        Task {
            if await model.coordinator.forgetDiscardsEdits(model.project.id) { confirming = .forget } else { close(removing: .forget) }
        }
    }

    private var newWindow: ShellWindow {
        ShellWindow(route: {
            guard let root = await model.coordinator.nextRoot(model.project.id) else { return nil }
            return .code(projectURL: root)
        }, leave: {
            guard !closing else { return false }
            closing = true
            defer { closing = false }
            guard await commands.replaceSettled(), await model.requestClose() else { return false }
            leave()
            // The project is one window's at a time: the new one opens it once this one has let go.
            let id = model.project.id
            for _ in 0..<250 where CodeLiveWorkspaces.isLive(id) { try? await Task.sleep(for: .milliseconds(20)) }
            return !CodeLiveWorkspaces.isLive(id)
        })
    }

    // MARK: Search

    /// A tapped result: the file in the editor with the match selected (the phone leaves Search; wide keeps it beside).
    private func openMatch(_ match: CodeSearchMatch) {
        let selection = CodeSel(anchor: CodePos(line: match.line, col: match.start), head: CodePos(line: match.line, col: match.end))
        Task {
            await model.show(match.path, selection: selection)
            guard model.active?.path == match.path else { return }
            if model.layout == .phone { commands.search.hide() }
            model.choose(.code)
        }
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
