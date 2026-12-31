import SwiftUI

// Videos in the studio app shell (docs/design/senko-style.md, "Studio app shell"): what the editor puts in the shell's
// bar, Project menu and tools, and the form its layout mode takes. The slots' views are VideosEditor's.

extension ShellIDs {
    /// `menu` isn't "videos.menu", whose Copy and Delete are the clip's own menu's.
    static let videos = ShellIDs(close: "videos.editor.done", title: "videos.editor.title", undo: "videos.undo",
                                 redo: "videos.redo", ask: "videos.ask", action: "videos.action", menu: "videos.projectMenu",
                                 keyboard: "videos.keyboard")
}

/// What the Project menu and the tools open in the editor's screen.
struct VideosShellActions {
    /// Media's sheet or the Clip panel, or in wide their inspector tab.
    let show: (VideoPanel) -> Void
    /// A command's form, in place of what is open.
    let choose: (String) -> Void
    let history: () -> Void
    let delete: () -> Void
}

extension VideosModel {
    // MARK: The bar

    var shellDocument: ShellDocument {
        let state = saveState
        return ShellDocument(app: .videos, name: shownTitle,
                             state: AppLocalized(String.LocalizationValue(EditorHeaderRules.saveStateText(busy: state.busy, saved: state.saved, failed: state.failed))),
                             stateIsError: state.failed)
    }

    /// Undo and Redo wait for the work running, and for a form's change (`formChangeWaits`), in the bar, on the rail and for the
    /// keys.
    var canUndo: Bool { !editsRefused && !formChangeWaits && snapshot["canUndo"].flag }
    var canRedo: Bool { !editsRefused && !formChangeWaits && snapshot["canRedo"].flag }

    /// Close would lose a voice-over still recording: off until it is stopped or discarded.
    var shellCommands: ShellCommands {
        ShellCommands(close: { [weak self] in Task { await self?.leave() } }, canClose: recordingSince == nil,
                      undo: { [weak self] in
                          self?.dismissSenkoUpdate()
                          self?.undo()
                      },
                      redo: { [weak self] in self?.redo() },
                      canUndo: canUndo, canRedo: canRedo,
                      canAsk: askEntryEnabled, ask: { [weak self] in self?.openAsk() },
                      askWorking: askMinimized && askWorking, askOpen: askOpen)
    }

    // MARK: The Project menu

    /// While a voice-over records, what would end it or need the editor is off; the name and Info are not.
    func shellMenu(_ actions: VideosShellActions) -> ShellMenu {
        let recording = recordingSince != nil
        let empty = snapshot["sequence"]["durationFrames"].int == 0
        return ShellMenu(
            rename: { [weak self] name in Task { await self?.rename(name) } },
            share: { [weak self] in self?.whenAvailable { $0.share(.h264) } },
            // Every format, the MP4 that Share sends first: someone looking for the finished video looks under Export too.
            export: shareFormats.map { format in
                ShellMenuRow(id: format.testID, title: format.title, symbol: format.symbol, enabled: !empty || !format.isVideo) { [weak self] in
                    self?.whenAvailable { $0.share(format) }
                }
            },
            exportNote: empty ? "Add a clip to export a video" : nil,
            copy: { [weak self] in self?.whenAvailable { $0.duplicateProject() } },
            appSection: ShellMenuSection(title: "Video", rows: videoRows(actions, enabled: !recording)),
            info: { [weak self] in self?.shellInfo ?? [] },
            projectRows: layoutMode == .wide ? [] : [
                ShellMenuRow(id: "videos.menu.history", title: "History", symbol: "clock.arrow.circlepath", enabled: !recording && !formChangeWaits,
                             action: actions.history),
            ],
            delete: { [weak self] in self?.whenAvailable { _ in actions.delete() } },
            canDelete: !recording,
            tilesOff: recording ? [.share, .export, .copy] : empty ? [.share] : [])
    }

    /// They open another form: not over one that holds a change.
    private func videoRows(_ actions: VideosShellActions, enabled: Bool) -> [ShellMenuRow] {
        let enabled = enabled && !closingLosesChange
        var rows = [ShellMenuRow(id: "videos.menu.settings", title: "Project settings…", symbol: "gearshape", value: shellFormat, enabled: enabled) { [weak self] in
            self?.whenAvailable { _ in actions.choose("sequence.settings") }
        }]
        if !missingMedia.isEmpty {
            rows.append(ShellMenuRow(id: "videos.menu.relink", title: "Relink media (\(missingMedia.count))", symbol: "exclamationmark.triangle",
                                     enabled: enabled) { [weak self] in self?.whenAvailable { $0.openTools() } })
        }
        return rows
    }

    /// The sequence's frame and rate: "1920 × 1080 · 30 fps".
    private var shellFormat: String {
        let settings = snapshot["sequence"]["settings"]
        return VideosChrome.formatText(width: settings["width"].int, height: settings["height"].int,
                                       rateNum: settings["frame_rate"]["num"].int, rateDen: settings["frame_rate"]["den"].int)
    }

    private var shellInfo: [(label: LocalizedStringKey, value: String)] {
        let sequence = snapshot["sequence"], rate = sequence["settings"]["frame_rate"]
        return [("Length", VideosChrome.durationText(frames: sequence["durationFrames"].int, rateNum: rate["num"].int, rateDen: rate["den"].int)),
                ("Format", shellFormat),
                ("File size", projectSize().map { $0.formatted(.byteCount(style: .file)) } ?? "–")]
    }

    /// Runs a menu command that needs the project: after a title being typed and the work running now, or not at all, with
    /// a note while Ask Senko holds it and an error when the work outlasts the wait.
    private func whenAvailable(_ command: @escaping @MainActor (VideosModel) -> Void) {
        guard open, !saysSenkoIsWorking() else { return }
        let project = projectID
        settleTitle()
        Task {
            await waitUntilIdle()
            guard open, projectID == project else { return }
            guard !editsRefused else {
                if !saysSenkoIsWorking() { sayStillWorking() }
                return
            }
            command(self)
        }
    }

    private func saysSenkoIsWorking() -> Bool {
        guard askHolding else { return false }
        SenkoPassingNote.show(OfficeEditorModel.askBusyMessage, systemImage: "hourglass", duration: .seconds(4))
        return true
    }

    // MARK: Tools

    /// The six tools; `column`: wide's, whose inspector has its own Media tab and shows the clip in Properties. A tool opens in
    /// place of the one that is open, and its tile, tapped again, closes it. All off, for VoiceOver too, while work runs and
    /// while closing the open form would lose a change: its Cancel and Apply come first.
    func shellTools(column: Bool, _ actions: VideosShellActions) -> [SenkoToolStrip.Item] {
        let free = !editsRefused && !closingLosesChange, clip = selectedClip != .null
        func tool(_ id: String, _ title: LocalizedStringKey, _ symbol: String, selected: Bool = false, needsClip: Bool = false,
                  action: @escaping () -> Void) -> SenkoToolStrip.Item {
            SenkoToolStrip.Item(id: "videos.tool.\(id)", title: title, symbol: symbol, selected: selected, enabled: free && (clip || !needsClip),
                                hint: needsClip && !clip ? "Select a clip on the timeline first." : nil) { [weak self] in
                if selected { self?.closeForms() } else { action() }
            }
        }
        let form = selectedCommand?.id, ownForms = ["effects.apply", "mixer.setStrip"]
        // A form opened from the Clip panel is the clip's, but for one that has a tile of its own.
        let clipOpen = column ? inspectorTab == .properties && !formOpen && clip
            : openPanel == .clip && !toolsOpen && !(form.map(ownForms.contains) ?? false)
        let media = tool("media", "Media", "photo.on.rectangle", selected: openPanel == .media) { actions.show(.media) }
        let rest = [
            tool("clip", "Clip", "slider.horizontal.3", selected: clipOpen, needsClip: true) { actions.show(.clip) },
            tool("split", "Split (clip)", "scissors", needsClip: true) { [weak self] in
                self?.closeForms()
                self?.runEdit("sequence.addEdit")
            },
            tool("effects", "Effects", "camera.filters", selected: form == ownForms[0], needsClip: true) { actions.choose(ownForms[0]) },
            tool("audio", "Audio", "waveform", selected: form == ownForms[1]) { actions.choose(ownForms[1]) },
            tool("tools", "Tools", "wrench.and.screwdriver", selected: toolsOpen) { [weak self] in self?.openTools() },
        ]
        return column ? rest : [media] + rest
    }
}

/// How the editor lays out in the shell's box: the form, and the monitor's height. A pure function of that box, so a fold, a
/// rotation or the keyboard never changes what is being edited. The mode is `VideosLayout.mode` for the room under the bar.
struct VideosShellLayout: Equatable {
    let mode: VideosLayoutMode
    let form: StudioForm
    let keyboardUp: Bool
    /// The viewer's bar and the timeline scroll together: a fold's flat half too short for them, and large text.
    let scrolls: Bool
    /// The monitor's greatest height; the stage's own where there is none.
    let monitorMax: CGFloat
    /// Tabletop: the sheets' height, at most the flat half. From the split at rest, so typing never resizes a sheet.
    let sheetHeight: CGFloat?
    let landscapeStageWidth: CGFloat
    /// Landscape: the most Ask Senko's sheet takes from the stage, which keeps 48 above its bar.
    let askReserveMax: CGFloat

    /// `size`: the shell's box above the keyboard, which is `keyboard` tall (0 when there is none). `crease`: a half-open
    /// fold's, from the box's top. `textScale`: the caption's Dynamic Type scale.
    init(size: CGSize, keyboard: CGFloat, crease: CGFloat?, accessibility: Bool, textScale: CGFloat = 1,
         minWidth: CGFloat = VideosLayout.wideMinWidth, forceCompact: Bool = false) {
        let bar = ShellMetrics.bar
        let visible = max(0, size.height - bar), height = VideosLayout.layoutHeight(visible: visible, keyboard: keyboard)
        let crease = crease.map { $0 - bar }
        let mode = forceCompact ? .compact : VideosLayout.mode(width: size.width, height: height, accessibility: accessibility, crease: crease,
                                                               minWidth: minWidth)
        self.mode = mode
        keyboardUp = keyboard > 0
        landscapeStageWidth = size.width * 0.42
        askReserveMax = max(0, visible - StudioShellMetrics.stageBar - Self.askStageMin)
        switch mode {
        case .compact:
            form = .compact
            scrolls = accessibility
            let room = visible - (keyboard > 0 ? 0 : StudioShellMetrics.strip)
            monitorMax = accessibility ? min(200, room * 0.3)
                // The context bar counts whether or not it shows, so selecting a clip never moves the monitor.
                : VideosLayout.compactMonitorHeight(width: size.width, height: room - StudioShellMetrics.contextBar, textScale: textScale)
            sheetHeight = nil
        case .wide:
            form = .wide
            scrolls = false
            let monitor = VideosLayout.wideMonitorHeight(column: VideosLayout.wideMonitorColumn(width: size.width), height: visible)
            monitorMax = VideosLayout.wideTopHeight(monitor: monitor, height: visible) - StudioShellMetrics.stageBar
            sheetHeight = nil
        case .landscape:
            form = .landscape
            scrolls = false
            monitorMax = .infinity
            sheetHeight = nil
        case .tabletop:
            let crease = crease ?? 0
            let split = VideosLayout.tabletopSplit(crease: crease, visible: visible, keyboard: keyboard)
            form = .tabletop(upper: split.upper + bar, flatTop: split.flatTop + bar)
            scrolls = VideosLayout.tabletopFlatScrolls(height: height, crease: crease, accessibility: accessibility)
            monitorMax = .infinity
            sheetHeight = VideosLayout.tabletopSheetHeight(
                areaHeight: height, flatTop: VideosLayout.tabletopSplit(crease: crease, visible: height, keyboard: 0).flatTop)
        }
    }

    private static let askStageMin: CGFloat = 48

    /// `typingInInspector`: a form there has the keyboard, and takes the timeline's height beside the picture.
    func wide(typingInInspector: Bool) -> StudioWide {
        StudioWide(inspectorWidth: VideosLayout.debugWideInspectorWidth, workspaceUnderInspector: !(keyboardUp && typingInInspector),
                   landscapeStageWidth: landscapeStageWidth)
    }
}
