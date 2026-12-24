import CoreGraphics
import Foundation
import Observation

/// What the canvas redraws after the session changed.
struct DocsCanvasUpdate {
    /// Tiles from this page and top (page points) to the end are stale (`DocsTileInvalidation`).
    var invalidate: (page: Int, top: CGFloat)?
    /// Page sizes changed (open, or the page count changed).
    var pagesChanged = false
    /// Scroll the caret or selection into view (a find).
    var reveal = false
}

/// One WordCraft document behind the canvas prototype (D2b). Every engine call goes through
/// `DocsEngine`'s serial queue (`await`), never the main thread; the session runs its own calls one
/// after another (`enqueue`), so each sees the revision the one before it left. The canvas reads the
/// state it keeps (selection, carets, page sizes, the text index, the ribbon's format) synchronously.
@MainActor @Observable
final class DocsCanvasSession {
    private(set) var engine: DocsEngine?
    private(set) var title = ""
    private(set) var loading = true
    var failure: String?
    private(set) var revision: UInt64 = 1
    /// How many times `reload` opened the file again in this session. A reload starts the revision over at 1, so a
    /// revision read before it says nothing about the document after it (Ask Senko's panel Undo checks both).
    private(set) var reloads = 0
    private(set) var pages: [CGSize] = []
    /// The text column and the top and bottom margins (points), from the first section.
    private(set) var column: ClosedRange<CGFloat> = 72...540
    private(set) var margins: (top: CGFloat, bottom: CGFloat) = (72, 720)
    private(set) var anchor = DocsPos(path: [0], off: 0)
    private(set) var focus = DocsPos(path: [0], off: 0)
    private(set) var anchorCaret: DocsCaret?
    private(set) var focusCaret: DocsCaret?
    /// The selection's rectangles from WordCraft (empty for a caret).
    private(set) var selectionRects: [(page: Int, rect: CGRect)] = []
    @ObservationIgnored private(set) var textIndex = DocsTextIndex(blocks: [])

    /// A body paragraph for VoiceOver: its text, heading level, and the carets at its start and end
    /// (its frame runs from the first line's top to the last line's bottom across the text column).
    struct Paragraph {
        let block: Int
        let text: String
        let heading: Int?
        let first: DocsCaret
        let last: DocsCaret
        /// Its lines as WordCraft laid them out (review I-7): VoiceOver reads and moves by line.
        var lines: [Line] = []
    }

    /// One laid-out line of a paragraph: where it is (page points) and its text, by UTF-8 offsets in the paragraph.
    struct Line: Equatable {
        let page: Int
        let rect: CGRect
        let start: Int
        let end: Int
        let text: String
    }
    /// Read only while `wantsParagraphs` (VoiceOver is running): two carets per paragraph per refresh.
    @ObservationIgnored private(set) var paragraphs: [Paragraph] = []
    @ObservationIgnored var wantsParagraphs = false {
        didSet { if wantsParagraphs && !oldValue { enqueue { [self] in try await refresh() } } }
    }
    /// Most paragraphs VoiceOver gets elements for (the rest are read from the document's text).
    static let maxAccessibleParagraphs = 400
    /// The format at the selection (`format.state`), for the ribbon's toggles.
    private(set) var bold = false
    private(set) var italic = false
    private(set) var underline = false
    private(set) var strike = false
    /// "superscript", "subscript" or nil, as the Docs model names them.
    private(set) var vertAlign: String?
    /// The font every selected character has (nil: mixed).
    private(set) var font: String?
    /// The size every selected character has, in half points as the Docs model counts (nil: mixed).
    private(set) var halfPoints: Int?
    private(set) var style = "Normal"
    /// The paragraph style's id ("Heading1"), as the Docs model names styles.
    private(set) var styleID = "Normal"
    /// The caret paragraph's alignment in the Docs model's words ("left", "center", "right", "both").
    private(set) var align: String?
    /// The caret paragraph's list kind and level (nil: not in a list).
    private(set) var list: DocsListKind?
    private(set) var listLevel: Int?
    /// What the contextual tools go by (the inspection's `editor` object): the story the caret is in, the view,
    /// the content control, chart or diagram at the selection.
    private(set) var context = DocsEditorContext()
    /// The page is drawn dark (WordCraft's Switch Modes, `view.darkMode`).
    private(set) var dark = false
    /// The page view's zoom over the fit (pinch to zoom, Make Larger and Make Smaller), kept while the document is
    /// open: a canvas made again for it (a layout change) starts there. Display only, never saved. Set when a
    /// gesture ends, not on every frame of it.
    var zoom: CGFloat = 1
    private(set) var canUndo = false
    private(set) var canRedo = false
    /// Ask Senko holds the document (OfficeEditorModel.holdForAsk): every change the user starts is refused when it is
    /// asked for (typing, delete, paste, cut, formatting, styles, pictures, replace, Undo and Redo), so none
    /// lands inside the message's Undo step. Changes asked for before the lock still run, ahead of the history mark.
    /// Selecting, moving the caret, find and the view's own state stay allowed. Ask Senko's own steps (`agentApply`,
    /// `agentAppend`, the history mark, squash and Undo) aren't the user's and go through.
    var askLocked = false

    @ObservationIgnored var onUpdate: ((DocsCanvasUpdate) -> Void)?
    /// The document changed and was saved as `.docx` (after the last of a burst of queued calls): the
    /// Docs model hands the bytes to its DocumentSession, which writes them (autosave, Done, rename).
    @ObservationIgnored var onSaved: ((Data) -> Void)?
    /// Commits the view's IME composition (the view sets it): an agent edit first takes what the user sees (M-7).
    @ObservationIgnored var commitComposition: (() -> Void)?
    /// WordCraft couldn't save the document as `.docx` (review I-1): the editor shows the failure.
    @ObservationIgnored var onSaveFailed: ((String) -> Void)?
    /// The last change is saved (handed to `onSaved`).
    var isSaved: Bool { revision == savedRevision }
    /// The document opened in WordCraft (after `open` ran).
    var isOpen: Bool { engine != nil }

    /// The revision the last `.docx` handed to `onSaved` had.
    @ObservationIgnored private var savedRevision: UInt64 = 1
    /// Calls queued and not finished yet.
    @ObservationIgnored private var queued = 0
    /// The selection's format or undo state may have changed (the Docs model mirrors it for its chrome).
    @ObservationIgnored var onState: (() -> Void)?
    @ObservationIgnored private var tail: Task<Void, Never>?
    @ObservationIgnored let metrics = DocsCanvasMetrics()

    var isCollapsed: Bool { anchor == focus }
    /// The caret is in a table cell (its paragraph's path is `[block, row, cell, block…]`).
    var inTable: Bool { focus.path.count > 1 }
    var selectionStart: DocsPos { min(anchor, focus) }
    var selectionEnd: DocsPos { max(anchor, focus) }

    // MARK: Opening

    func open(name: String, data: Data) {
        title = (name as NSString).deletingPathExtension
        enqueue { [self] in
            let started = Date()
            do {
                let engine = try await DocsEngine(name: name, file: data)
                self.engine = engine
                (revision, savedRevision) = (1, 1)
                metrics.record("open", Date().timeIntervalSince(started))
                if dark { try await run("view.darkMode", ["value": true], refreshing: false) }
                try await refresh(pagesChanged: true)
                // Fonts on demand (D2 gate a): the scripts this document needs that no fed font covers.
                if try await engine.feedMissingFonts() != nil { try await refresh(invalidate: (0, 0), pagesChanged: true) }
            } catch {
                failure = Self.describe(error)
            }
            loading = false
        }
    }

    func create() {
        title = "Document1"
        enqueue { [self] in
            do {
                engine = try await DocsEngine()
                try await refresh(pagesChanged: true)
            } catch {
                failure = Self.describe(error)
            }
            loading = false
        }
    }

    func close() {
        let engine = engine
        self.engine = nil
        Task { try? await engine?.close() }
    }

    /// The file changed on disk and the user took its version: open it again in place of this one.
    func reload(name: String, data: Data) {
        reloads += 1
        let old = engine
        engine = nil
        loading = true
        Task { try? await old?.close() }
        open(name: name, data: data)
    }

    // MARK: Pointer

    /// Tap: the position under the point (`WD_HIT`) becomes the caret.
    func tap(page: Int, at point: CGPoint) {
        enqueue { [self] in
            guard let engine else { return }
            let out = try await engine.hit(try JSONSerialization.data(withJSONObject: ["page": page, "x": point.x, "y": point.y]))
            let answer = try out.json() as? [String: Any]
            // A tap on a picture selects it (its U+FFFC), so Replace, Alt Text and Delete reach it (review I-9).
            let kind = (answer?["object"] as? [String: Any])?["kind"] as? String
            // A chart or a diagram is selected the same way, for its contextual tools.
            if let object = answer?["object"] as? [String: Any], kind == "chart" || kind == "diagram", let at = DocsPos(json: object["pos"]) {
                let end = DocsPos(story: at.story, path: at.path, off: at.off + 3)
                try await run("select.range", ["anchor": at.json, "focus": end.json])
                return
            }
            if let object = answer?["object"] as? [String: Any], kind == "picture",
               let at = DocsPos(json: object["pos"]) {
                let end = DocsPos(story: at.story, path: at.path, off: at.off + 3)
                try await run("select.range", ["anchor": at.json, "focus": end.json], refreshing: false)
                let frame = CGRect(x: (object["x"] as? NSNumber)?.doubleValue ?? 0, y: (object["y"] as? NSNumber)?.doubleValue ?? 0,
                                   width: (object["width"] as? NSNumber)?.doubleValue ?? 0,
                                   height: (object["height"] as? NSNumber)?.doubleValue ?? 0)
                try await refresh()
                selectedPicture = Picture(pos: at, alt: object["alt"] as? String ?? "", page: object["page"] as? Int ?? page, frame: frame)
                return
            }
            guard let pos = DocsPos(json: answer?["pos"]) else { return }
            try await run("caret.set", ["pos": pos.json])
            // A tap on a form field fills it in (a check box flips, a list or a date asks).
            if let control = context.control { onControlTap?(control) }
        }
    }

    /// A tap put the caret in (or right beside) a content control.
    @ObservationIgnored var onControlTap: ((DocsEditorContext.Control) -> Void)?

    /// A tool's commands, one after another, as one step of the queue; then every page is read and drawn again (a
    /// view change resizes the pages; an insert can move anything). A command WordCraft refuses ("already fits on
    /// one page") ends the tool: `failed` gets its message, and the document shows what ran before it.
    func runTool(_ steps: [DocsToolStep], edits: Bool, failed: @escaping (String) -> Void = { _ in }) {
        if askLocked, edits { return }
        enqueue { [self] in
            var message: String?
            do {
                // An insert with a chart or a diagram selected goes after it, not over it.
                if context.chart != nil || context.diagram != nil, let first = steps.first?.id,
                   first.hasPrefix("insert.") || first.hasPrefix("developer.") {
                    let end = focus.off >= anchor.off ? focus : anchor
                    try await run("select.range", ["anchor": end.json, "focus": end.json], refreshing: false)
                }
                for step in steps { try await run(step.id, step.params, refreshing: false) }
            } catch {
                message = Self.describe(error)
            }
            try await refresh(invalidate: (0, 0), pagesChanged: true)
            onUpdate?(DocsCanvasUpdate(reveal: true))
            if let message { failed(message) }
        }
    }

    /// A picture the user selected by tapping it (review I-9): where it is, its alt text and its frame (page points).
    struct Picture: Equatable {
        var pos: DocsPos
        var alt: String
        var page: Int
        var frame: CGRect
    }

    /// The picture a tap selected; nil once the selection is anything else.
    private(set) var selectedPicture: Picture?

    /// Resizes the selected picture to `width` points, keeping its proportions (WordCraft's `picture.size`, one undo
    /// step), then reads its new frame (review I-9: the resize handle).
    func resizeSelectedPicture(toWidth width: Double) {
        guard !askLocked, let picture = selectedPicture else { return }
        enqueue { [self] in
            try await editing { try await run("picture.size", ["width": width, "lockAspect": true], refreshing: false) }
            guard let engine else { return }
            let out = try await engine.hit(try JSONSerialization.data(withJSONObject: [
                "page": picture.page, "x": picture.frame.minX + 1, "y": picture.frame.minY + 1,
            ]))
            if let object = (try out.json() as? [String: Any])?["object"] as? [String: Any], DocsPos(json: object["pos"]) == picture.pos {
                let frame = CGRect(x: (object["x"] as? NSNumber)?.doubleValue ?? 0, y: (object["y"] as? NSNumber)?.doubleValue ?? 0,
                                   width: (object["width"] as? NSNumber)?.doubleValue ?? 0,
                                   height: (object["height"] as? NSNumber)?.doubleValue ?? 0)
                selectedPicture = Picture(pos: picture.pos, alt: picture.alt, page: object["page"] as? Int ?? picture.page, frame: frame)
                onUpdate?(DocsCanvasUpdate(invalidate: nil, pagesChanged: false))
            }
        }
    }

    /// Double tap: the word under the point.
    func selectWord(page: Int, at point: CGPoint) {
        enqueue { [self] in
            // On a table's column border it fits the column to its contents, as Word's double click does.
            if !askLocked, textIndex.hasTable,
               (try? await run("table.fitColumn", ["page": page, "x": point.x, "y": point.y, "reach": Self.borderReach], refreshing: false)) != nil {
                try await refresh(invalidate: (0, 0))
                return
            }
            guard let pos = try await hit(page: page, at: point) else { return }
            try await run("caret.set", ["pos": pos.json], refreshing: false)
            try await run("select.word", [:])
        }
    }

    /// How near a table border (page points) a double tap must be to fit its column.
    static let borderReach = 6.0

    /// Drag: from the drag's first point (the anchor) to this one. Drops points while one is pending.
    @ObservationIgnored private var dragPending = false
    func drag(from start: (page: Int, point: CGPoint), to end: (page: Int, point: CGPoint)) {
        guard !dragPending else { return }
        dragPending = true
        enqueue { [self] in
            defer { dragPending = false }
            guard let a = try await hit(page: start.page, at: start.point), let b = try await hit(page: end.page, at: end.point) else { return }
            try await run("select.range", ["anchor": a.json, "focus": b.json])
        }
    }

    /// Hardware arrow keys.
    func move(_ id: String, extend: Bool) {
        enqueue { [self] in try await run(id, ["extend": extend]) }
    }

    /// The keyboard set the selection (UITextInput's `selectedTextRange`).
    func select(anchor: DocsPos, focus: DocsPos) {
        enqueue { [self] in try await run("select.range", ["anchor": anchor.json, "focus": focus.json]) }
    }

    // MARK: Typing and commands

    /// Typed or committed text: one `text.insert` per line, `text.newParagraph` between lines.
    func insert(_ text: String) {
        guard !askLocked else { return }
        let typed = Date()
        enqueue { [self] in
            let lines = text.components(separatedBy: "\n")
            try await editing {
                for (index, line) in lines.enumerated() {
                    if index > 0 { try await self.run("text.newParagraph", [:], refreshing: false) }
                    if !line.isEmpty { try await self.run("text.insert", ["text": line], refreshing: false) }
                }
            }
            metrics.record("type", Date().timeIntervalSince(typed))
        }
    }

    func backspace() {
        guard !askLocked else { return }
        enqueue { [self] in try await editing { try await self.run("text.backspace", [:], refreshing: false) } }
    }

    func canPerform(_ command: OfficeCommand) -> Bool {
        guard engine != nil, DocsWordCraftCommand.for(command) != nil else { return false }
        switch command {
        case .undo: return canUndo
        case .redo: return canRedo
        case .nextCell, .previousCell: return inTable
        default: return true
        }
    }

    func perform(_ command: OfficeCommand) {
        guard let wordcraft = DocsWordCraftCommand.for(command) else { return }
        apply(wordcraft)
    }

    /// Runs one WordCraft command after the queued ones: an edit redraws from the paragraph it
    /// touched; undo and redo (which can change anything) redraw every page; the rest (select all)
    /// only move the selection.
    func apply(_ command: DocsWordCraftCommand) {
        if askLocked, command.changesDocument { return }
        enqueue { [self] in
            if command.edits {
                try await editing { try await self.run(command.id, command.params, refreshing: false) }
            } else if command.id == "edit.undo" || command.id == "edit.redo" {
                try await run(command.id, command.params, refreshing: false)
                try await refresh(invalidate: (0, 0))
            } else {
                try await run(command.id, command.params)
            }
        }
    }

    // MARK: Find and Replace (the editor's find bar, on WordCraft)

    /// The text WordCraft last searched for (`edit.find`); later steps use `edit.findNext`/`findPrevious`.
    @ObservationIgnored private var findText: String?
    @ObservationIgnored private var findOptions = DocsFindOptions()

    /// Selects the next (or previous) match of `text` and reveals it; `done` gets (match number from 1, count).
    func find(_ text: String, options: DocsFindOptions = .init(), forward: Bool, done: @escaping (Int, Int) -> Void) {
        enqueue { [self] in
            var result: [String: Any]?
            if text != findText || options != findOptions {
                (findText, findOptions) = (text, options)
                result = try await run("edit.find", options.params(["text": text]), refreshing: forward)
                if !forward { result = try await run("edit.findPrevious", [:]) }
            } else {
                result = try await run(forward ? "edit.findNext" : "edit.findPrevious", [:])
            }
            let count = result?["count"] as? Int ?? 0
            let index = (result?["index"] as? Int).map { $0 + 1 } ?? (count > 0 ? 1 : 0)
            onUpdate?(DocsCanvasUpdate(reveal: true))
            done(index, count)
        }
    }

    /// Replaces the selected match (when it is one) and goes to the next; `done` gets the matches left.
    func replace(_ text: String, with replacement: String, options: DocsFindOptions = .init(), done: @escaping (Int) -> Void) {
        guard !askLocked else { return }
        enqueue { [self] in
            if text != findText || options != findOptions {
                (findText, findOptions) = (text, options)
                try await run("edit.find", options.params(["text": text]), refreshing: false)
            }
            var remaining = 0
            try await editing { remaining = try await self.run("edit.replace", options.params(["text": text, "with": replacement]), refreshing: false)?["remaining"] as? Int ?? 0 }
            onUpdate?(DocsCanvasUpdate(reveal: true))
            done(remaining)
        }
    }

    /// Replaces every match as one undo step; `done` gets how many.
    func replaceAll(_ text: String, with replacement: String, options: DocsFindOptions = .init(), done: @escaping (Int) -> Void) {
        guard !askLocked else { return }
        enqueue { [self] in
            var replaced = 0
            try await editing { replaced = try await self.run("edit.replaceAll", options.params(["text": text, "with": replacement]), refreshing: false)?["replaced"] as? Int ?? 0 }
            findText = nil
            done(replaced)
        }
    }

    /// A paragraph style by id (the Docs gallery's; nil is Normal).
    func applyStyle(_ id: String?) {
        apply(.style(id ?? "Normal"))
    }

    /// Dark mode: WordCraft draws the page dark (lightness inverted, hues and pictures kept), so every tile again.
    func setDark(_ on: Bool) {
        guard on != dark else { return }
        dark = on
        enqueue { [self] in
            try await run("view.darkMode", ["value": on], refreshing: false)
            try await refresh(invalidate: (0, 0))
        }
    }

    /// The document's plain text (tests, the report).
    func text() async throws -> String {
        guard let engine else { return "" }
        let ran = try await engine.run(try JSONSerialization.data(withJSONObject: ["id": "document.text", "params": [:]]), revision: revision)
        return ((try ran.json() as? [String: Any])?["result"] as? [String: Any])?["text"] as? String ?? ""
    }

    // MARK: Drawing

    /// One tile at `scale` pixels per point, as premultiplied RGBA.
    func tile(_ key: DocsTileKey, area: CGRect, scale: CGFloat) async throws -> CGImage? {
        guard let engine else { return nil }
        let started = Date()
        let raster = try await engine.raster(page: key.page, x: area.minX, y: area.minY, width: area.width, height: area.height, scale: scale)
        metrics.record("tile", Date().timeIntervalSince(started), pixels: raster.width * raster.height)
        return Self.image(raster)
    }

    nonisolated static func image(_ raster: DocsEngine.Raster) -> CGImage? {
        guard let provider = CGDataProvider(data: raster.pixels as CFData) else { return nil }
        let alpha: CGImageAlphaInfo = raster.premultiplied ? .premultipliedLast : .last
        return CGImage(width: raster.width, height: raster.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: raster.width * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: alpha.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    // MARK: Engine plumbing

    /// Runs `work` after every call queued before it.
    private func enqueue(_ work: @escaping @MainActor () async throws -> Void) {
        let previous = tail
        queued += 1
        tail = Task { [weak self] in
            await previous?.value
            do { try await work() } catch { self?.failure = Self.describe(error) }
            guard let self else { return }
            queued -= 1
            if queued == 0 {
                // An edit whose read was folded into a later one, with no later read: read now (review I-4).
                if pendingInvalidate != nil {
                    do { try await refresh() } catch { failure = Self.describe(error) }
                }
                // The last of a burst: hand the changed document over to be written.
                await saveIfChanged()
            }
        }
    }

    /// Saves the document as `.docx` for `onSaved` when its revision moved since the last save.
    private func saveIfChanged() async {
        guard let engine, revision != savedRevision, onSaved != nil else { return }
        let revision = revision
        do {
            let saved = try await engine.save(as: "docx")
            savedRevision = revision
            onSaved?(saved.bytes)
        } catch {
            failure = Self.describe(error)
            onSaveFailed?(Self.describe(error))
        }
    }

    /// Runs `work` after every call queued before it and returns its result; its error goes to the
    /// caller (not to `failure`), so the caller decides what to show.
    func queued<T>(_ work: @escaping @MainActor (DocsEngine) async throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<T, Error>) in
            enqueue { [self] in
                guard let engine else {
                    continuation.resume(throwing: DocsEngine.BridgeError(status: 2, code: "", message: "The document is closed."))
                    return
                }
                do { continuation.resume(returning: try await work(engine)) } catch { continuation.resume(throwing: error) }
            }
        }
    }

    // MARK: D3's actions on the editor's session (the agent tool)

    /// The agent's prepared edit on the editor's document: the summary and the `.docx` to persist,
    /// then `agentCommit` (or `agentCancel`).
    func agentPrepare(ops: Data) async throws -> DocsEngine.PreparedEdit {
        try await queued { [self] engine in
            try refuseIfLocked(owner: false)
            return try await engine.prepareAgentEdit(ops: ops, revision: revision)
        }
    }

    /// Review M2: an agent write that isn't Ask Senko's own (`owner`) is refused `busy` inside its queued step while the
    /// document is held, so one checked before the hold and queued after the history mark never lands inside the
    /// message's "Senko Edit" step.
    private func refuseIfLocked(owner: Bool) throws {
        if askLocked, !owner { throw DocsCoreError(code: "busy", message: DocsAsk.Refusal.busy) }
    }

    /// Keeps the prepared edit: one "Senko Edit" undo step; the canvas redraws every page.
    func agentCommit() async throws {
        try await queued { [self] engine in
            revision = try await engine.commitEdit(revision: revision).revision
            savedRevision = revision
            try await refresh(invalidate: (0, 0), pagesChanged: true)
        }
    }

    /// The agent's edit as one queued step (review I-2): prepare, `beforeWrite` (the editor holds its
    /// autosave), `write` the prepared .docx, commit as one "Senko Edit" undo step and redraw. Nothing
    /// queued after it (typing, taps) runs in between, so no call meets the pending edit's `stale`.
    /// `owner`: Ask Senko's host, holding the document (OfficeEditorModel.askStep); any other write is refused while held.
    func agentApply(ops: Data, owner: Bool = false, beforeWrite: @escaping @MainActor () -> Void,
                    write: @escaping (Data) throws -> Void) async throws -> Data {
        try await queued { [self] engine in
            try refuseIfLocked(owner: owner)
            return try await applyPrepared(engine, ops: ops, beforeWrite: beforeWrite, write: write)
        }
    }

    /// `append`'s edit as one queued step: the last block's id is read in the same step as the edit, so typing into
    /// that block meanwhile can't make the id stale (review I-2).
    func agentAppend(markdown: String, owner: Bool = false, beforeWrite: @escaping @MainActor () -> Void,
                     write: @escaping (Data) throws -> Void) async throws -> Data {
        try await queued { [self] engine in
            try refuseIfLocked(owner: owner)
            let read = try (try await engine.readBlocks(format: "markdown", blocks: nil)).json() as? [String: Any]
            let last = (read?["ids"] as? [String])?.last ?? "start"
            let ops = try JSONSerialization.data(withJSONObject: [["op": "insert_after", "id": last, "markdown": markdown]])
            return try await applyPrepared(engine, ops: ops, beforeWrite: beforeWrite, write: write)
        }
    }

    /// Prepare, write, commit and redraw (inside a queued step).
    private func applyPrepared(_ engine: DocsEngine, ops: Data, beforeWrite: @MainActor () -> Void,
                               write: (Data) throws -> Void) async throws -> Data {
        let prepared = try await engine.prepareAgentEdit(ops: ops, revision: revision)
        do {
            beforeWrite()
            try write(prepared.docx)
        } catch {
            try? await engine.cancelEdit()
            throw error
        }
        revision = try await engine.commitEdit(revision: revision).revision
        savedRevision = revision
        try await refresh(invalidate: (0, 0), pagesChanged: true)
        return prepared.summary
    }

    func agentCancel() async {
        _ = try? await queued { engine in try await engine.cancelEdit() }
    }

    // MARK: Ask Senko's one Undo per message (queued, so each sees the edits queued before it)

    /// Marks the undo history at Senko's first change of a message.
    func historyMark() async throws {
        try await queued { engine in _ = try await engine.historyMark() }
    }

    /// Folds every change since the mark into one undo step at the current revision, then reads
    /// the undo state again. Returns the revision after it (the Undo guard's).
    @discardableResult
    func historySquash(label: String = "Senko Edit") async throws -> UInt64 {
        try await queued { [self] engine in
            revision = UInt64(try await engine.historySquash(expected: Int(revision), label: label))
            try await refresh()
            return revision
        }
    }

    /// Drops the mark (nothing changed, or the message ended without folding).
    func historyUnmark() async throws {
        try await queued { engine in try await engine.historyUnmark() }
    }

    /// Ask Senko's panel Undo: one `edit.undo` while the document is still at `expected` (the squash's revision), then
    /// every page redraws. False, with nothing undone, when anything changed the document since.
    func undoSenkoStep(at expected: UInt64) async throws -> Bool {
        try await queued { [self] _ in
            guard revision == expected, canUndo else { return false }
            try await run("edit.undo", [:], refreshing: false)
            try await refresh(invalidate: (0, 0))
            return revision != expected
        }
    }

    // MARK: Clipboard (WordCraft's edit.copy, edit.cut, edit.paste and edit.pasteSpecial)

    /// What a paste brings from the system clipboard: HTML or RTF from another app (kept formatted by
    /// WordCraft's importers), else plain text. WordCraft's own copy keeps its formatting when the
    /// clipboard's text is still that copy's.
    struct Clipboard: Equatable {
        var html: String?
        var rtf: String?
        var text: String?
        var isEmpty: Bool { html == nil && rtf == nil && text == nil }
    }

    /// The selection's text for the system clipboard (WordCraft keeps the formatted copy); nil for a caret.
    func copySelection() async throws -> String? {
        try await queued { [self] _ in
            // A caret copies nothing (WordCraft refuses the command without a selection).
            guard !isCollapsed else { return nil }
            let text = try await run("edit.copy", [:], refreshing: false)?["text"] as? String
            return text?.isEmpty == false ? text : nil
        }
    }

    /// Copies the selection, then deletes it (one undo step); its text for the system clipboard.
    func cutSelection() async throws -> String? {
        if askLocked { return nil }
        return try await queued { [self] _ in
            guard !isCollapsed else { return nil }
            var text: String?
            try await editing { text = try await run("edit.cut", [:], refreshing: false)?["text"] as? String }
            return text?.isEmpty == false ? text : nil
        }
    }

    /// Pastes at the selection: HTML, then RTF, then plain text (one undo step).
    func paste(_ clipboard: Clipboard) {
        guard !clipboard.isEmpty, !askLocked else { return }
        enqueue { [self] in
            try await editing {
                if let html = clipboard.html {
                    var params: [String: Any] = ["as": "html", "html": html]
                    if let text = clipboard.text { params["text"] = text }
                    try await run("edit.pasteSpecial", params, refreshing: false)
                } else if let rtf = clipboard.rtf {
                    try await run("edit.pasteSpecial", ["as": "rtf", "rtf": rtf], refreshing: false)
                } else if let text = clipboard.text {
                    try await run("edit.paste", ["text": text], refreshing: false)
                }
            }
        }
    }

    /// Waits for every queued call (tests).
    func idle() async {
        while let current = tail {
            await current.value
            if tail == current { break }
        }
    }

    private func hit(page: Int, at point: CGPoint) async throws -> DocsPos? {
        guard let engine else { return nil }
        let out = try await engine.hit(try JSONSerialization.data(withJSONObject: ["page": page, "x": point.x, "y": point.y]))
        return DocsPos(json: (try out.json() as? [String: Any])?["pos"])
    }

    private func caret(_ pos: DocsPos, hint: Int?) async throws -> DocsCaret? {
        guard let engine else { return nil }
        var request: [String: Any] = ["pos": pos.json]
        if let hint { request["pageHint"] = hint }
        let out = try await engine.hit(try JSONSerialization.data(withJSONObject: request))
        return DocsCaret(json: (try out.json() as? [String: Any])?["caret"])
    }

    /// Runs one command at the current revision and takes its revision and selection; returns its result.
    @discardableResult
    private func run(_ id: String, _ params: [String: Any], refreshing: Bool = true) async throws -> [String: Any]? {
        guard let engine else { return nil }
        let out = try await engine.run(try JSONSerialization.data(withJSONObject: ["id": id, "params": params]), revision: revision)
        let answer = try out.json() as? [String: Any]
        if let next = answer?["revision"] as? NSNumber { revision = next.uint64Value }
        if let result = answer?["result"] as? [String: Any], let a = DocsPos(json: result["anchor"]), let f = DocsPos(json: result["focus"]) {
            (anchor, focus) = (a, f)
        }
        if refreshing { try await refresh() }
        return answer?["result"] as? [String: Any]
    }

    /// An edit: the paragraph tops before and after it bound what must be drawn again.
    private func editing(_ work: () async throws -> Void) async throws {
        let before = try await paragraphTop(of: selectionStart)
        try await work()
        // Review I-4: with more calls waiting (a typing burst), this edit's read is folded into the next one: only
        // where its redraw starts is kept, so the document is read once per burst, not once per keystroke.
        if queued > 1 {
            pendingInvalidate = Self.earlier(pendingInvalidate, before.map { ($0.page, $0.top) } ?? (0, 0))
            return
        }
        let after = try await paragraphTop(of: selectionStart)
        let tops = [before, after].compactMap { $0 }.min { ($0.page, $0.top) < ($1.page, $1.top) }
        try await refresh(invalidate: tops.map { ($0.page, $0.top) } ?? (0, 0))
    }

    /// Where a folded edit's redraw starts (review I-4); the next read takes it.
    @ObservationIgnored private var pendingInvalidate: (page: Int, top: CGFloat)?

    private static func earlier(_ a: (page: Int, top: CGFloat)?, _ b: (page: Int, top: CGFloat)?) -> (page: Int, top: CGFloat)? {
        guard let a else { return b }
        guard let b else { return a }
        return (a.page, a.top) < (b.page, b.top) ? a : b
    }

    /// `WD_INSPECT`'s answer and the text index built from it, read off the main actor (review I-4).
    private struct Inspected: @unchecked Sendable {
        let json: [String: Any]
        let index: DocsTextIndex
    }

    private func paragraphTop(of pos: DocsPos) async throws -> DocsCaret? {
        try await caret(DocsPos(story: pos.story, path: pos.path, off: 0), hint: focusCaret?.page)
    }

    /// Reads the document's state after a change: pages, undo, the text index, the selection's
    /// carets and format.
    private func refresh(invalidate asked: (page: Int, top: CGFloat)? = nil, pagesChanged: Bool = false) async throws {
        guard let engine else { return }
        let invalidate = Self.earlier(asked, pendingInvalidate)
        pendingInvalidate = nil
        let output = try await engine.inspect()
        // The answer grows with the document: parse it and index its text off the main actor.
        let parsed = try await Task.detached(priority: .userInitiated) { () throws -> Inspected in
            let json = try output.json() as? [String: Any] ?? [:]
            let blocks = (json["document"] as? [String: Any])?["blocks"] as? [[String: Any]] ?? []
            return Inspected(json: json, index: DocsTextIndex(blocks: blocks))
        }.value
        let inspected = parsed.json
        let document = inspected["document"] as? [String: Any] ?? [:]
        let blocks = document["blocks"] as? [[String: Any]] ?? []
        textIndex = parsed.index
        canUndo = document["canUndo"] as? Bool ?? false
        canRedo = document["canRedo"] as? Bool ?? false
        context = DocsEditorContext(json: inspected["editor"] as? [String: Any])
        if let selection = inspected["selection"] as? [String: Any], let a = DocsPos(json: selection["anchor"]),
           let f = DocsPos(json: selection["focus"]) {
            (anchor, focus) = (a, f)
        }
        if let picture = selectedPicture, min(anchor, focus) != picture.pos || max(anchor, focus).off != picture.pos.off + 3 {
            selectedPicture = nil
        }
        if let section = (document["sections"] as? [[String: Any]])?.first?["props"] as? [String: Any] {
            let number = { (key: String) in (section[key] as? NSNumber).map { CGFloat($0.doubleValue) } }
            if let left = number("marginLeft"), let right = number("marginRight"), let width = number("pageW"), width - right > left {
                column = left...(width - right)
            }
            if let top = number("marginTop"), let bottom = number("marginBottom"), let height = number("pageH") {
                margins = (top, height - bottom)
            }
        }
        let count = inspected["pages"] as? Int ?? pages.count
        var changed = pagesChanged
        if count != pages.count || pagesChanged {
            var sizes: [CGSize] = []
            for index in 0..<count {
                if !pagesChanged, index < pages.count {
                    sizes.append(pages[index])
                    continue
                }
                let page = try (try await engine.page(index)).json() as? [String: Any] ?? [:]
                sizes.append(CGSize(width: (page["width"] as? NSNumber)?.doubleValue ?? 612, height: (page["height"] as? NSNumber)?.doubleValue ?? 792))
            }
            pages = sizes
            changed = true
        }
        paragraphs = wantsParagraphs ? try await readParagraphs(blocks) : []
        focusCaret = try await caret(focus, hint: focusCaret?.page)
        anchorCaret = anchor == focus ? focusCaret : try await caret(anchor, hint: anchorCaret?.page)
        if anchor == focus {
            selectionRects = []
        } else {
            var request: [String: Any] = ["anchor": anchor.json, "focus": focus.json]
            request["pageHint"] = min(anchorCaret?.page ?? 0, focusCaret?.page ?? 0)
            selectionRects = DocsSelectionRects.parse(try (try await engine.hit(try JSONSerialization.data(withJSONObject: request))).json())
        }
        let state = try await engine.run(Data(#"{"id":"format.state","params":{}}"#.utf8), revision: revision)
        if let result = (try state.json() as? [String: Any])?["result"] as? [String: Any] {
            bold = result["bold"] as? Bool ?? false
            italic = result["italic"] as? Bool ?? false
            underline = result["underline"] as? Bool ?? false
            style = result["styleName"] as? String ?? result["style"] as? String ?? "Normal"
            styleID = result["style"] as? String ?? "Normal"
            strike = result["strike"] as? Bool ?? false
            vertAlign = DocsParagraphState.vertAlign(superscript: result["superscript"] as? Bool, subscript: result["subscript"] as? Bool)
            font = result["font"] as? String
            halfPoints = DocsParagraphState.halfPoints(result["size"] as? Double)
        }
        // The caret paragraph's alignment and list (WordCraft's resolved paragraph properties).
        let paragraph = try await engine.run(try JSONSerialization.data(withJSONObject: [
            "id": "document.paragraph", "params": ["path": focus.path, "story": focus.json["story"] ?? "body"],
        ]), revision: revision)
        let resolved = (((try? paragraph.json()) as? [String: Any])?["result"] as? [String: Any])?["resolved"] as? [String: Any]
        align = DocsParagraphState.align(resolved?["align"] as? String)
        if let numbering = resolved?["numbering"] as? [String: Any], let num = numbering["num"] as? Int, num != 0 {
            let level = numbering["level"] as? Int ?? 0
            let definition = try? await engine.run(try JSONSerialization.data(withJSONObject: ["id": "list.get", "params": ["num": num]]),
                                                   revision: revision)
            let levels = (((try? definition?.json()) as? [String: Any])?["result"] as? [String: Any])?["levels"] as? [[String: Any]]
            list = DocsParagraphState.listKind(levels.flatMap { level < $0.count ? $0[level]["format"] as? String : nil })
            listLevel = level
        } else {
            (list, listLevel) = (nil, nil)
        }
        onUpdate?(DocsCanvasUpdate(invalidate: invalidate, pagesChanged: changed))
        onState?()
    }

    private func readParagraphs(_ blocks: [[String: Any]]) async throws -> [Paragraph] {
        var out: [Paragraph] = []
        // Empty paragraphs have nothing to read.
        for (fallback, block) in blocks.enumerated() where block["type"] as? String == "paragraph" && !(block["text"] as? String ?? "").isEmpty {
            if out.count >= Self.maxAccessibleParagraphs { break }
            let index = block["index"] as? Int ?? fallback
            let length = block["len"] as? Int ?? 0
            let hint = out.last?.last.page
            guard let first = try await caret(DocsPos(path: [index], off: 0), hint: hint),
                  let last = try await caret(DocsPos(path: [index], off: length), hint: first.page) else { continue }
            let text = block["text"] as? String ?? ""
            out.append(Paragraph(block: index, text: text, heading: DocsAccessibility.headingLevel(style: block["style"] as? String),
                                 first: first, last: last, lines: try await readLines(block: index, text: text, length: length, page: first.page)))
        }
        return out
    }

    /// A paragraph's lines (review I-7): WordCraft's selection rectangles over the whole paragraph are its lines; a
    /// point hit at each end gives the line's text.
    private func readLines(block: Int, text: String, length: Int, page: Int) async throws -> [Line] {
        guard let engine else { return [] }
        let request: [String: Any] = ["anchor": DocsPos(path: [block], off: 0).json, "focus": DocsPos(path: [block], off: length).json,
                                      "pageHint": page]
        let rects = DocsSelectionRects.parse(try (try await engine.hit(try JSONSerialization.data(withJSONObject: request))).json())
        let bytes = Array(text.utf8)
        // Each line starts where a point hit at its left edge lands; it ends where the next one starts, so the spaces
        // a line wraps at stay with it and the lines together are the paragraph.
        var starts: [Int] = []
        for (index, piece) in rects.enumerated() {
            guard index > 0 else {
                starts.append(0)
                continue
            }
            let out = try await engine.hit(try JSONSerialization.data(withJSONObject: ["page": piece.page, "x": piece.rect.minX + 0.5,
                                                                                        "y": piece.rect.midY]))
            let pos = DocsPos(json: (try out.json() as? [String: Any])?["pos"])
            let start = pos?.path == [block] ? min(pos?.off ?? 0, bytes.count) : starts[index - 1]
            starts.append(max(starts[index - 1], start))
        }
        return rects.enumerated().map { index, piece in
            let start = starts[index], end = index + 1 < starts.count ? starts[index + 1] : bytes.count
            return Line(page: piece.page, rect: piece.rect, start: start, end: end, text: String(decoding: bytes[start..<end], as: UTF8.self))
        }
    }

    /// VoiceOver activated a line: the caret goes to `offset` (UTF-8) in paragraph `block`.
    func placeCaret(atBlock block: Int, offset: Int) {
        enqueue { [self] in try await run("caret.set", ["pos": DocsPos(path: [block], off: offset).json]) }
    }

    private static func describe(_ error: Error) -> String {
        (error as? DocsEngine.BridgeError)?.message ?? error.localizedDescription
    }
}

/// Timings the prototype keeps for the report (Debug: also appended to Caches/docs-canvas-metrics.txt).
final class DocsCanvasMetrics: @unchecked Sendable {
    private let lock = NSLock()
    private(set) var samples: [(kind: String, seconds: TimeInterval, pixels: Int)] = []

    func record(_ kind: String, _ seconds: TimeInterval, pixels: Int = 0) {
        lock.lock()
        samples.append((kind, seconds, pixels))
        lock.unlock()
        #if DEBUG
        let line = String(format: "%@ %.2f ms %d px\n", kind, seconds * 1000, pixels)
        let url = URL.cachesDirectory.appendingPathComponent("docs-canvas-metrics.txt")
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(Data(line.utf8))
            try? handle.close()
        } else {
            try? Data(line.utf8).write(to: url)
        }
        #endif
    }
}

/// The find bar's options (WordCraft's `edit.find`, `edit.replace` and `edit.replaceAll` take the same ones).
struct DocsFindOptions: Equatable {
    var matchCase = false
    var wholeWord = false
    var wildcards = false

    var isDefault: Bool { self == DocsFindOptions() }

    /// `params` with the options that are on.
    func params(_ params: [String: Any]) -> [String: Any] {
        var out = params
        if matchCase { out["matchCase"] = true }
        if wholeWord { out["wholeWord"] = true }
        if wildcards { out["wildcards"] = true }
        return out
    }
}
