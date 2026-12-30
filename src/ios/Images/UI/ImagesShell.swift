import SwiftUI

// Photos in the studio app shell (docs/design/senko-style.md, "Studio app shell"): what the editor puts in the shell's
// bar, Project menu, tools and panel, and the form its layout mode takes. The slots' views are ImagesEditorView's.

extension ShellIDs {
    /// `menu` isn't "images.menu", whose Copy and Delete are the canvas's own menu's.
    static let images = ShellIDs(close: "images.editor.done", title: "images.editor.title", undo: "images.undo",
                                 redo: "images.redo", ask: "images.ask", action: "images.action", menu: "images.project",
                                 keyboard: "images.keyboard")
}

/// What the Project menu opens in the editor's screen. `share` takes the format.
struct ImagesShellActions {
    let share: @MainActor (String) async -> Void
    let imageSize: () -> Void
    let history: () -> Void
    let delete: () -> Void
}

extension ImagesEditorModel {
    // MARK: The bar

    var shellDocument: ShellDocument {
        ShellDocument(app: .photos, name: snapshot.title,
                      state: AppLocalized(String.LocalizationValue(ImagesChrome.saveStateText(busy: busy, saved: snapshot.isSaved, failed: saveFailed))),
                      stateIsError: saveFailed)
    }

    func shellCommands(close: @escaping () -> Void) -> ShellCommands {
        ShellCommands(close: close,
                      undo: { [weak self] in
                          Task {
                              self?.agentNotice = false
                              await self?.apply(.undo)
                          }
                      },
                      redo: { [weak self] in Task { await self?.apply(.redo) } },
                      canUndo: canUndoNow && !busy, canRedo: canRedoNow && !busy,
                      // With the selection on its chip when there is one.
                      ask: { [weak self] in self?.openAsk(withSelection: true) },
                      askWorking: askMinimized && askWorking, askOpen: askOpen)
    }

    // MARK: The Project menu

    func shellMenu(_ actions: ImagesShellActions) -> ShellMenu {
        ShellMenu(
            rename: { [weak self] name in Task { await self?.rename(to: name) } },
            share: { [weak self] in self?.export(ImagesChrome.shareFormat, actions.share) },
            export: ImagesChrome.exportFormats.map { format in
                ShellMenuRow(id: format, title: LocalizedStringKey(format.uppercased()), symbol: "photo") { [weak self] in
                    self?.export(format, actions.share)
                }
            },
            copy: { [weak self] in self?.whenAvailable { await self?.duplicateProject() } },
            appSection: ShellMenuSection(title: "Image", rows: imageRows(actions)),
            info: { [weak self] in self?.shellInfo ?? [] },
            projectRows: projectRows(actions),
            delete: { [weak self] in self?.whenAvailable(actions.delete) })
    }

    /// They change the image: not under a command's settings that hold a change.
    private func imageRows(_ actions: ImagesShellActions) -> [ShellMenuRow] {
        let size = ShellMenuRow(id: "images.menu.imageSize", title: "Image Size…", symbol: "arrow.up.left.and.arrow.down.right",
                                value: ImagesNoToolPane.sizeText(width: snapshot.width, height: snapshot.height),
                                enabled: !formChangeWaits) { [weak self] in
            self?.whenAvailable(actions.imageSize)
        }
        return [size] + ImagesCommand.supported.filter { $0.inspector == .image }.map { command in
            ShellMenuRow(id: "images.menu.\(command.id)", title: LocalizedStringKey(command.title), symbol: command.symbol,
                         enabled: !formChangeWaits) { [weak self] in
                self?.whenAvailable { await self?.apply(command.operation) }
            }
        }
    }

    /// History where the inspector doesn't have it, and Save while there is something to save.
    private func projectRows(_ actions: ImagesShellActions) -> [ShellMenuRow] {
        var rows: [ShellMenuRow] = []
        if layoutMode != .wide {
            rows.append(ShellMenuRow(id: "images.menu.history", title: "History", symbol: "clock.arrow.circlepath",
                                     enabled: !formChangeWaits, action: actions.history))
        }
        if !snapshot.isSaved {
            rows.append(ShellMenuRow(id: "images.menu.save", title: "Save", symbol: "square.and.arrow.down") { [weak self] in
                Task { await self?.save() }
            })
        }
        return rows
    }

    private var shellInfo: [(label: LocalizedStringKey, value: String)] {
        [("Size", ImagesNoToolPane.sizeText(width: snapshot.width, height: snapshot.height)),
         ("Layers", ImagesNoToolPane.layerCount(snapshot.document).formatted()),
         ("File size", coordinator.fileSize(id).map { Int64($0).formatted(.byteCount(style: .file)) } ?? "–")]
    }

    /// Copy: the image as it is now, saved and duplicated as "‹title› copy". The original stays open.
    func duplicateProject() async {
        guard await prepareForExport() else { return }
        if !snapshot.isSaved { await save() }
        // The file on disk is an older image: the save failed and said why, or other work kept it from running.
        guard snapshot.isSaved else {
            if error == nil { sayStillWorking() }
            return
        }
        do {
            let copy = try await coordinator.duplicate(id)
            SenkoPassingNote.show(String(format: AppLocalized("Saved a copy: %@"), copy), systemImage: "plus.square.on.square")
        } catch { self.error = Self.message(error) }
    }

    /// Share and Export. Close waits for one from the tap on, so it isn't dropped while it waits for other work.
    private func export(_ format: String, _ share: @escaping @MainActor (String) async -> Void) {
        guard let work = whenAvailable({ await share(format) }) else { return }
        exports += 1
        Task {
            await work.value
            exports -= 1
        }
    }

    /// Runs a menu command that needs the image: after the work running now, or not at all, with a note while Ask Senko
    /// holds it and an error when the work outlasts the wait: a command that is on always answers.
    @discardableResult private func whenAvailable(_ command: @escaping @MainActor () async -> Void) -> Task<Void, Never>? {
        guard !closing, !isEnded, !saysSenkoIsWorking() else { return nil }
        return Task {
            await waitUntilIdle()
            guard !closing, !isEnded else { return }
            guard !busy else {
                if !saysSenkoIsWorking() { sayStillWorking() }
                return
            }
            await command()
        }
    }

    private func saysSenkoIsWorking() -> Bool {
        guard askHolding else { return false }
        SenkoPassingNote.show(OfficeEditorModel.askBusyMessage, systemImage: "hourglass", duration: .seconds(4))
        return true
    }

    // MARK: Tools and panel

    /// All off, for VoiceOver too, while a command's settings hold a change another tool would lose: their Cancel and Apply
    /// come first.
    func shellTools(compact: Bool) -> [SenkoToolStrip.Item] {
        ImagesTool.visible(compact: compact).map { tool in
            let selected = selectedTool == tool.id
            return SenkoToolStrip.Item(id: "images.tool.\(tool.id.rawValue)", title: LocalizedStringKey(tool.title), symbol: tool.symbol,
                                       selected: selected, enabled: !formChangeWaits) { [weak self] in
                self?.openTool(selected ? nil : tool.id)
            }
        }
    }

    /// The open command's settings, or the open tool's panel. Move and Crop have none: their context bar leaves the canvas
    /// its room.
    func shellPanel(room: StudioPanelRoom) -> StudioPanel? {
        if let settings = commandSettings {
            return StudioPanel(id: "images.inspector.settings", title: ImagesCommandLabels.shared.titleKey(for: settings.command),
                               kind: .command(canApply: settings.canApply, apply: { [weak self] in Task { await self?.applyCommand() } }),
                               room: room) { [weak self] in self?.cancelCommand() }
        }
        guard let tool = selectedTool, tool != .move, tool != .crop else { return nil }
        return StudioPanel(id: "images.inspector.\(tool.rawValue)", title: toolTitle(tool), room: room) { [weak self] in
            self?.openTool(nil)
        }
    }

    /// A panel's title: the tool's name, or what it is about to do.
    func toolTitle(_ tool: ImagesTool.Inspector?) -> LocalizedStringKey {
        switch tool {
        case .text: snapshot.document?.active?.text == nil ? "Add text" : "Edit text"
        case .commands: "More"
        case nil: "Image tools"
        case let tool?: LocalizedStringKey(ImagesTool.supported.first { $0.id == tool }?.title ?? "")
        }
    }
}

/// How the editor lays out in the shell's box: the form, and what the panel and the canvas may take. A pure function of
/// that box, so a fold, a rotation or the keyboard never changes what is being edited.
struct ImagesShellLayout: Equatable {
    let mode: ImagesLayoutMode
    let form: StudioForm
    let keyboardUp: Bool
    /// The room under the bar, and on a fold the flat half's.
    private let editor: CGFloat, flat: CGFloat
    /// The window's height under the status bar, the keyboard's and the home indicator's included.
    private let window: CGFloat

    /// Tabletop with the keyboard up: what the flat half keeps above it (a few rows and the field).
    static let tabletopTyping: CGFloat = 220
    /// A bottom inset above this is an on-screen keyboard (the home indicator and a hardware keyboard's shortcut bar stay
    /// under it).
    private static let keyboardInset: CGFloat = 100
    /// The least share of the room under the bar that the canvas keeps.
    static let stageShare: CGFloat = ImagesLayersPanel.phoneMinCanvasShare

    /// `size`: the shell's box above the bottom inset, which is the keyboard's while it is up. `crease`: a half-open fold's,
    /// from the box's top.
    init(size: CGSize, bottomInset: CGFloat, crease: CGFloat?, accessibility: Bool, minWidth: CGFloat = ImagesLayout.wideMinWidth) {
        let bar = ShellMetrics.bar
        // The inset counts: a keyboard must not turn a wide window compact.
        mode = ImagesLayout.mode(width: size.width, height: size.height + bottomInset - bar, accessibility: accessibility,
                                 crease: crease.map { $0 - bar }, minWidth: minWidth)
        keyboardUp = bottomInset > Self.keyboardInset
        editor = max(0, size.height - bar)
        window = size.height + bottomInset
        switch mode {
        case .compact: (form, flat) = (.compact, 0)
        case .wide: (form, flat) = (.wide, 0)
        case .tabletop:
            let crease = crease ?? 0
            // The keyboard rises over the flat half: where that leaves too little of it, the canvas gives up height, so the
            // panel and the field in it stay above the keyboard. The split returns when the keyboard goes.
            let upper = keyboardUp && size.height - crease < StudioShellMetrics.strip + Self.tabletopTyping
                ? max(0, min(crease, size.height - Self.tabletopTyping)) : crease
            (form, flat) = (.tabletop(upper: upper, flatTop: upper), max(0, size.height - upper))
        }
    }

    /// The strip steps aside for the keyboard.
    private var strip: CGFloat { keyboardUp ? 0 : StudioShellMetrics.strip }
    /// The canvas's bar, which leads a fold's flat half, gives the typed-in panel its room.
    private var stageBarFits: Bool { !(mode == .tabletop && keyboardUp) }
    /// The flat half around the panel: the canvas's bar over it, the strip under it.
    private var flatPanel: CGFloat { flat - (stageBarFits ? StudioShellMetrics.stageBar : 0) - strip }

    func showsCanvasBar(_ tool: ImagesTool.Inspector?) -> Bool {
        stageBarFits && ImagesCanvasBarRules.shows(layout: mode, tool: tool)
    }

    /// The panel's room: a share of the editor, Layers a larger one, header included. On a fold, the flat half.
    func panelRoom(_ tool: ImagesTool.Inspector?) -> StudioPanelRoom {
        if mode == .tabletop { return .replacesWorkspace }
        if tool == .layers { return .fromStage(limit: ImagesLayersPanel.phoneMaxHeight(editor: editor, strip: strip, window: window)) }
        return .fromStage(limit: ImagesLayersPanel.panelHeader + max(88, min(280, editor * 0.42 - 48)))
    }

    /// The canvas never gets less than this, whatever the panel holds.
    var stageMinHeight: CGFloat { mode == .compact ? editor * Self.stageShare : 0 }

    /// The most the Layers panel's rows take; they scroll on their own.
    var layersRowsMax: CGFloat {
        guard mode == .tabletop else { return ImagesLayersPanel.phoneRowsMaxHeight(editor: editor, strip: strip, window: window) }
        return max(ImagesLayersPanel.rowHeight * (keyboardUp ? 1 : 3), flatPanel - ImagesLayersPanel.phoneChrome)
    }

    /// On a fold, the room for Adjust's content: it decides whether its looks fit above the dials. Nil elsewhere.
    var adjustRoom: CGFloat? { mode == .tabletop ? flatPanel - ImagesLayersPanel.panelHeader - SenkoSpace.s24 : nil }

    /// Wide: the most the always-open Layers rows take, about half the inspector with their header and toolbar, three at
    /// least.
    var wideLayersRowsMax: CGFloat {
        max(ImagesLayersPanel.rowHeight * 3, editor * 0.5 - ImagesLayersPanel.wideChrome)
    }
}
