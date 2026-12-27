import SwiftUI

// Docs in the Office app shell (docs/design/senko-style.md, "Office app shell"): what the document puts in the shell's
// slots, and the commands that live in its Document menu.

extension OfficeEditorModel {
    // MARK: The slots

    /// The document bar's title: the name (a new one waiting for Senko included) and its save state.
    var shellDocument: OfficeShellDocument {
        let state: String, failed: Bool
        switch session.state {
        case .saved: (state, failed) = (AppLocalized("Saved"), false)
        case .dirty: (state, failed) = (AppLocalized("Editing…"), false)
        case .conflict: (state, failed) = (AppLocalized("Changed elsewhere"), true)
        case .failed: (state, failed) = (AppLocalized("Not saved"), true)
        }
        return OfficeShellDocument(app: .docs, name: heldRename ?? title, state: state, stateIsError: failed)
    }

    /// The dock's groups; the Format panel also holds the Layout tools.
    static let shellGroups: [OfficeToolGroup] = [
        OfficeToolGroup(id: "format", title: "Format", symbol: "textformat"),
        OfficeToolGroup(id: "insert", title: "Insert", symbol: "plus"),
        OfficeToolGroup(id: "styles", title: "Styles", symbol: "list.bullet.indent"),
        OfficeToolGroup(id: "review", title: "Review", symbol: "pencil.and.outline"),
    ]

    /// The groups as they are now. While Ask Senko holds the document nothing can be inserted or restyled; Format and
    /// Review stay open to look at (their controls say what is on, and stepping through changes still works).
    var shellToolGroups: [OfficeToolGroup] {
        Self.shellGroups.map { group in
            var group = group
            group.enabled = ["format", "review"].contains(group.id) || acceptsInput
            return group
        }
    }

    /// Ask Senko takes the text selection along, when there is one.
    func shellCommands(close: @escaping () -> Void) -> OfficeShellCommands {
        OfficeShellCommands(close: close, undo: { [weak self] in self?.undo() }, redo: { [weak self] in self?.redo() },
                            canUndo: canPerform(.undo), canRedo: canPerform(.redo),
                            ask: { [weak self] in self?.requestAsk(withSelection: true) },
                            askWorking: askMinimized && askWorking, askOpen: askOpen)
    }

    /// The Document menu; `pageMode`: the page view, where the page has a zoom. Its rows can't be disabled, so while Ask
    /// Senko holds the document what changes it says so instead, and a new name waits (`heldRename`).
    func shellMenu(pageMode: Bool, share: @escaping () -> Void, exportPDF: @escaping () -> Void,
                   exportMarkdown: @escaping () -> Void, print: @escaping () -> Void) -> OfficeDocumentMenu {
        OfficeDocumentMenu(
            rename: { [weak self] in self?.renameFromMenu(to: $0) },
            share: share,
            export: [OfficeMenuRow(id: "docs.menu.exportPDF", title: "PDF", symbol: "doc.richtext", action: exportPDF),
                     OfficeMenuRow(id: "docs.menu.exportMarkdown", title: "Markdown", symbol: "text.document", action: exportMarkdown)],
            print: print,
            copy: { [weak self] in
                guard let self else { return }
                Task { await self.duplicateDocument() }
            },
            zoom: pageMode ? shellZoom : nil,
            view: [viewRow("readingView", tool: "reading", title: "Reading View", symbol: "book"),
                   viewRow("outline", tool: "outline", title: "Outline", symbol: "list.bullet.indent")],
            find: { [weak self] in self?.perform(.find) },
            info: { [weak self] in self?.shellInfo ?? [] },
            delete: { [weak self] in
                guard let self, !saysSenkoIsWorking() else { return }
                confirmingDelete = true
            })
    }

    /// Info's lines. The counts are the latest ones made (`documentCounts`); the file's date and size are read now.
    private var shellInfo: [(label: LocalizedStringKey, value: String)] {
        let file = try? FileManager.default.attributesOfItem(atPath: session.url.path)
        let modified = (file?[.modificationDate] as? Date)?.formatted(date: .abbreviated, time: .shortened)
        let size = (file?[.size] as? Int64)?.formatted(.byteCount(style: .file))
        return [("Words", documentCounts?.words.formatted() ?? "–"), ("Characters", documentCounts?.characters.formatted() ?? "–"),
                ("Paragraphs", documentCounts?.paragraphs.formatted() ?? "–"), ("Modified", modified ?? "–"), ("Size", size ?? "–")]
    }

    /// While Ask Senko holds the document: a note says so, for a command that can't be shown as off.
    private func saysSenkoIsWorking() -> Bool {
        guard askHolding else { return false }
        SenkoPassingNote.show(Self.askBusyMessage, systemImage: "hourglass", duration: .seconds(4))
        return true
    }

    // MARK: View

    /// A switch of WordCraft's between the page and another view of the same document; it changes nothing in the file, so it
    /// works while Ask Senko holds the document too.
    private func viewRow(_ id: String, tool: String, title: LocalizedStringKey, symbol: String) -> OfficeMenuRow {
        let isOn = tools(.view).first { $0.id == tool }?.on ?? false
        return OfficeMenuRow(id: id, title: title, symbol: symbol, isOn: isOn) { [weak self] in
            guard let self, let tool = tools(.view).first(where: { $0.id == tool }) else { return }
            run(tool)
        }
    }

    /// The tools of the view that is on (Reading View's text and page, Outline's levels); the switches are in the menu.
    var viewOptions: [DocsEditorTool] { tools(.view).filter { !["reading", "outline"].contains($0.id) } }

    static let zoomStep: CGFloat = 0.1

    /// The user's zoom over the page's automatic fit (100%), as pinching sets it. WordCraft's session holds it, so it goes
    /// with the document.
    private var shellZoom: OfficeZoom {
        let zoom = wordcraft?.zoom ?? 1
        return OfficeZoom(percent: Int((zoom * 100).rounded()),
                          canZoomOut: zoom > DocsPageGeometry.minUserScale + 0.001,
                          canZoomIn: zoom < DocsPageGeometry.maxUserScale - 0.001,
                          zoomOut: { [weak self] in self?.stepZoom(-Self.zoomStep) },
                          zoomIn: { [weak self] in self?.stepZoom(Self.zoomStep) })
    }

    private func stepZoom(_ step: CGFloat) { setUserZoom((wordcraft?.zoom ?? 1) + step) }

    /// Within the page's range; the canvas, when there is one, draws it.
    func setUserZoom(_ zoom: CGFloat) {
        guard let wordcraft else { return }
        let zoom = DocsPageGeometry.clampedScale(zoom)
        if let wordcraftCanvas { wordcraftCanvas.scale(by: zoom / wordcraft.zoom) } else { wordcraft.zoom = zoom }
    }

    // MARK: The file

    /// Copy: the saved file duplicated beside the original as "‹name› copy". The original stays open. While Ask Senko holds
    /// the document it is between two states, so the copy waits.
    @discardableResult
    func duplicateDocument() async -> URL? {
        guard !saysSenkoIsWorking() else { return nil }
        guard let url = await savedDocument(refusal: AppLocalized("Save or resolve the changes before copying.")) else { return nil }
        do {
            let copy = try store.duplicate(url)
            SenkoPassingNote.show(String(format: AppLocalized("Saved a copy: %@"), copy.deletingPathExtension().lastPathComponent),
                                  systemImage: "plus.square.on.square")
            return copy
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    /// The Document menu's name field. The menu can still be up (Return renames in place), so a failure is a passing note:
    /// an alert would be under it.
    private func renameFromMenu(to name: String) {
        guard !askHolding else {
            heldRename = name == title ? nil : name
            guard heldRename != nil else { return }
            SenkoPassingNote.show(AppLocalized("Senko is changing this document. It will be renamed when it's done."),
                                  systemImage: "hourglass", duration: .seconds(4))
            return
        }
        heldRename = nil
        rename(to: name)
        guard let message = errorMessage else { return }
        errorMessage = nil
        Self.noteRenameFailure(message)
    }

    /// A rename typed while Ask Senko held the document goes in once it can: Senko let go and the document is saved. Until
    /// then (a conflict, a failed save) the name waits in the title.
    func applyHeldRename() {
        guard !askHolding, let name = heldRename, session.close() else { return }
        heldRename = nil
        renameFile(to: name)
    }

    /// Moves the saved file; a name that can't be used says so.
    func renameFile(to name: String) {
        do {
            session.relocate(to: try store.rename(session.url, to: name))
        } catch {
            Self.noteRenameFailure(error.localizedDescription)
        }
    }

    private static func noteRenameFailure(_ message: String) {
        SenkoPassingNote.show(message, systemImage: "exclamationmark.triangle", duration: .seconds(4))
    }

    /// The file "Open in new window" opens, read before the editor closes: a waiting rename goes first (Senko stops, as it
    /// does for the close), so closing doesn't move the file. Nil when the save it needs failed, which says so: nothing
    /// opens and the editor stays.
    func fileForNewWindow() async -> URL? {
        guard heldRename != nil else { return session.url }
        if !(await stopAsk()) { await holdingHost?.abandonHold() }
        await releaseOrphanedAsk()
        await wordcraft?.idle()
        applyHeldRename()
        guard heldRename == nil else {
            errorMessage = AppLocalized("Save or resolve the changes before renaming.")
            return nil
        }
        return session.url
    }
}

/// Info's counts of the document's text.
struct DocsTextCounts: Equatable, Sendable {
    var words = 0
    var characters = 0
    var paragraphs = 0

    init(paragraphs texts: [String]) {
        let string = texts.joined(separator: "\n")
        var count = 0
        string.enumerateSubstrings(in: string.startIndex..., options: [.byWords, .substringNotRequired]) { _, _, _, _ in count += 1 }
        words = count
        characters = string.unicodeScalars.filter { $0 != "\n" && $0 != "\u{FFFC}" }.count
        paragraphs = texts.filter { !$0.isEmpty }.count
    }
}

/// Keeps Docs' UIKit keyboard bar in step with the rail: the tools the keyboard leaves no room for are in the bar. In a
/// slot of the shell, where they can be read.
struct DocsKeyboardBarTools: ViewModifier {
    let bar: DocsKeyboardBar
    @Environment(\.officeShellDroppedRailTools) private var dropped

    func body(content: Content) -> some View {
        content.onChange(of: dropped, initial: true) { _, dropped in bar.dropped = dropped }
    }
}

/// The shell's keyboard bar while a field of the find bar is edited (the page has its own, `DocsKeyboardBar`): what the
/// rail has no room for, and Hide Keyboard.
struct DocsFindKeyboardBar: View {
    let commands: OfficeShellCommands
    let isEditing: Bool
    let softwareKeyboardUp: Bool
    let hide: () -> Void
    @Environment(\.officeShellDroppedRailTools) private var dropped

    var body: some View {
        if OfficeShellRules.showsKeyboardBar(isEditingText: isEditing, softwareKeyboardUp: softwareKeyboardUp, dropped: dropped,
                                             hasAppTools: false) {
            // The strip it is in has a hairline over it: the bar's own lies on that one.
            OfficeKeyboardBar(dropped: dropped, commands: commands, hide: hide) {}
                .padding(.top, -SenkoBorder.regular)
        }
    }
}
