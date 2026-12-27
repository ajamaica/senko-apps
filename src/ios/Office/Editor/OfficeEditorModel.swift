import Observation
import UIKit

/// The editor for one document (design spec §5–6). WordCraft edits the document (`DocsCanvasSession`,
/// attached with `attachWordCraft`, drawn by `DocsCanvasView`); this model holds what the chrome shows
/// (the format at the selection, undo, find, the banners, Ask Senko's panel, the sheets and pickers), runs the
/// chrome's commands on WordCraft, and hands WordCraft's `.docx` to the autosaving session.
@MainActor
@Observable
final class OfficeEditorModel {
    enum Trait: CaseIterable {
        case bold, italic, underline, strike
    }

    /// What the formatting sheet shows: each value is the one shared by the whole selection (or at the
    /// caret), as WordCraft reports it, or nil when it is the default or mixed.
    struct SelectionFormat: Equatable {
        var traits: Set<Trait> = []
        var font: String?
        var size: Int?
        var color: String?
        var highlight: String?
        var vertAlign: String?
        var align: String?
        var style: String?
        var indent: Int?
        /// The caret paragraph's list kind, and its level.
        var list: DocsListKind?
        var listLevel: Int?
    }

    /// The paragraph styles of the Styles gallery, in order; nil is Normal.
    /// The names are in the user's language (the ids are Word's).
    static var galleryStyles: [(id: String?, name: String)] {
        [
            ("Title", AppLocalized("Title")), ("Subtitle", AppLocalized("Subtitle")), ("Heading1", AppLocalized("Heading 1")),
            ("Heading2", AppLocalized("Heading 2")), ("Heading3", AppLocalized("Heading 3")), (nil, AppLocalized("Normal")),
            ("Quote", AppLocalized("Quote")),
        ]
    }

    let session: DocumentSession

    // MARK: The WordCraft page

    /// The WordCraft session editing the document; nil only until `attachWordCraft` runs (right after init).
    @ObservationIgnored private(set) var wordcraft: DocsCanvasSession?
    /// The canvas showing it, once the screen made it (`DocsCanvasRepresentable`).
    @ObservationIgnored weak var wordcraftCanvas: DocsCanvasView?
    /// Whether the page holds the focus (its keyboard bar is up, with the software keyboard or a hardware one): the
    /// phone's bottom tool bar stays down under it meanwhile.
    var pageFocused = false
    /// Docs' keyboard bar above the software keyboard (phones and the phone layout).
    @ObservationIgnored private(set) lazy var keyboardBar = DocsKeyboardBar(editor: self)

    func attachWordCraft(_ session: DocsCanvasSession) {
        wordcraft = session
        // WordCraft's `.docx` is what DocumentSession writes (autosave, Done, backgrounding, rename).
        session.onSaved = { [weak self] bytes in self?.session.externalEdit(bytes) }
        // A failed WordCraft save shows as the session's failure (review I-1), never as "Saved".
        session.onSaveFailed = { [weak self] message in self?.session.externalSaveFailed(message) }
        session.onControlTap = { [weak self] control in self?.tapped(control) }
        session.onState = { [weak self, weak session] in
            guard let self, let session else { return }
            let input = DocsTools.Input(context: session.context, hasSelection: !session.isCollapsed, inTable: session.inTable)
            if toolInput != input { toolInput = input }
            var next = SelectionFormat()
            next.traits = Set([session.bold ? Trait.bold : nil, session.italic ? .italic : nil, session.underline ? .underline : nil,
                               session.strike ? .strike : nil].compactMap { $0 })
            next.style = session.styleID == "Normal" ? nil : session.styleID
            next.font = session.font
            next.size = session.halfPoints
            next.vertAlign = session.vertAlign
            next.align = session.align
            next.list = session.list
            next.listLevel = session.listLevel
            if format != next { format = next }
            canUndo = session.canUndo
            canRedo = session.canRedo
            countText(session)
            // The "Updated by Senko" banner hides on the next local edit (SPEC F.4): the document moved on from the agent's.
            if agentUpdate != nil, session.revision != agentRevision { agentUpdate = nil }
            keyboardBar.refresh()
        }
    }

    private(set) var format = SelectionFormat()
    /// The traits on at the caret or across the whole selection.
    var traits: Set<Trait> { format.traits }
    /// The tool panel's open group (`shellGroups`); nil while it is closed.
    var openGroup: String?
    /// The tool panel sits beside the page (`OfficeShellRules.panelIsSide`) and leaves the page in use; set by the view.
    @ObservationIgnored var panelIsSide = false
    /// An Ask Senko entry point (the top bar, the keyboard bar, the ribbon) asked for the panel; the view opens it.
    /// `withSelection`: the text selection goes on the chip.
    var askRequest: AskRequest?
    struct AskRequest: Equatable {
        var withSelection: Bool
        /// Each request is new, so asking twice still opens the panel.
        let id = UUID()
    }
    /// `perform(.find)` asked for the find bar; the view opens it once the tool panel is out of the way.
    var findRequested = false
    /// The find bar's field takes the focus each time this changes.
    private(set) var findFocusRequest = 0
    /// The page takes the keyboard once the tool panel is out of the way: a new table's caret is in its first cell.
    var focusRequested = false
    /// Delete was chosen in the Document menu: the view asks first.
    var confirmingDelete = false
    /// A new name typed while Ask Senko held the document (`applyHeldRename`); the title shows it meanwhile.
    var heldRename: String?

    /// The find bar opens; already open, its field takes the focus.
    func openFind() {
        findRequested = false
        if showingFind { findFocusRequest += 1 } else { showingFind = true }
    }

    /// The point size the selection shows: its own, or its paragraph style's.
    var displayedPoints: Int? {
        if let size = format.size { return size / 2 }
        return Int(OfficeChrome.look(for: format.style).points)
    }

    private(set) var canUndo = false
    private(set) var canRedo = false
    var errorMessage: String?
    var title: String { session.url.deletingPathExtension().lastPathComponent }

    /// The page the page view lays out (SPEC "Wide layout, ribbon, shortcuts and pointer" 2), in twips:
    /// WordCraft's first page and text column; a Letter page until WordCraft has laid it out.
    var page: OfficeLayout.Page {
        guard let wordcraft, let first = wordcraft.pages.first, first.width > 0 else { return OfficeLayout.letterPage }
        let width = Int((first.width * 20).rounded())
        let left = Int((wordcraft.column.lowerBound * 20).rounded())
        let right = Int(((first.width - wordcraft.column.upperBound) * 20).rounded())
        guard left >= 0, right >= 0, width - left - right > 0 else { return OfficeLayout.letterPage }
        return OfficeLayout.Page(width: width, left: left, right: right)
    }

    /// The body's text width in twips (SPEC "Section width"), which sizes the page column.
    var textWidth: Int { page.width - page.left - page.right }

    @ObservationIgnored let store: DocumentStore

    init(url: URL, store: DocumentStore = OfficeEnvironment.store, scheduler: DocAutosaveScheduler? = nil) {
        session = DocumentSession(url: url, scheduler: scheduler ?? TaskAutosaveScheduler())
        self.store = store
        OfficeOpenDocuments.register(self)
    }

    isolated deinit {
        OfficeOpenDocuments.unregister(self)
    }

    // MARK: The page view's zoom (SPEC "Wide layout, ribbon, shortcuts and pointer" 4)

    /// The page view's zoom (plan ruling 5); 1 until the page view sets it. Display only: no edit, nothing saved.
    private(set) var pageZoom: Double = 1

    /// A zoom that lands after Done leaves the closed document alone (final review 6).
    func setPageZoom(_ zoom: Double) {
        guard !closed, zoom != pageZoom else { return }
        pageZoom = zoom
    }

    /// Whether the canvas holds marked text (an input method's composition): shortcuts leave it to the input method then.
    var isComposing: Bool { wordcraftCanvas?.markedTextRange != nil }

    // MARK: Test seams

    #if DEBUG
    /// Commands run that WordCraft can undo, less those undone, plus those redone (the DEBUG title-row probe).
    private(set) var undoDepth = 0
    #endif

    // MARK: Formatting

    /// Setting a family; Default (nil) removes it.
    func setFont(_ family: String?) {
        if let command = DocsWordCraftCommand.font(family) { apply(command) }
    }

    /// `halfPoints` as Word counts them; nil is the style's size.
    func setSize(_ halfPoints: Int?) {
        if let command = DocsWordCraftCommand.size(halfPoints: halfPoints) { apply(command) }
    }

    /// A hex colour such as "C00000"; nil is automatic.
    func setColor(_ hex: String?) { apply(.color(hex)) }

    /// A highlight name such as "yellow"; nil removes it.
    func setHighlight(_ name: String?) { apply(.highlight(name)) }

    /// Word's Clear Formatting.
    func clearFormatting() { apply(.clearFormatting) }

    /// A paragraph style id such as "Heading1"; nil is Normal.
    func applyStyle(_ id: String?) {
        guard acceptsInput else { return }
        wordcraft?.applyStyle(id)
        countStep()
    }

    /// The gallery styles: WordCraft knows Word's built-in styles by name (`para.style`), whatever the file defines.
    var availableStyles: [(id: String?, name: String)] { Self.galleryStyles }

    private func apply(_ command: DocsWordCraftCommand) {
        guard let wordcraft, acceptsInput else { return }
        wordcraft.apply(command)
        countStep()
    }

    private func countStep() {
        #if DEBUG
        undoDepth += 1
        #endif
    }

    // MARK: Tables

    /// The ribbon's Table tab and the Insert panel's table commands (WordCraft's `table.*`).
    enum TableCommand: CaseIterable {
        case insertRowAbove, insertRowBelow, insertColumnLeft, insertColumnRight, deleteRow, deleteColumn, deleteTable

        var title: String {
            switch self {
            case .insertRowAbove: AppLocalized("Insert Row Above")
            case .insertRowBelow: AppLocalized("Insert Row Below")
            case .insertColumnLeft: AppLocalized("Insert Column Left")
            case .insertColumnRight: AppLocalized("Insert Column Right")
            case .deleteRow: AppLocalized("Delete Row")
            case .deleteColumn: AppLocalized("Delete Column")
            case .deleteTable: AppLocalized("Delete Table")
            }
        }

        var isColumnCommand: Bool { [.insertColumnLeft, .insertColumnRight, .deleteColumn].contains(self) }
    }

    /// The ribbon's Table tab shows while WordCraft's caret is in a table.
    var tableTabAvailable: Bool { wordcraft?.inTable == true }

    /// Whether `command` can run now: the caret is in a table.
    func canRun(_ command: TableCommand) -> Bool { acceptsInput && wordcraft?.inTable == true }

    func run(_ command: TableCommand) {
        guard canRun(command) else { return }
        apply(.table(command))
    }

    /// Insert › Table: a new `rows` × `columns` table at the caret (WordCraft's `table.insert`).
    func insertTable(rows: Int, columns: Int) {
        apply(.table(rows: rows, columns: columns))
        guard !panelIsSide, openGroup != nil else { return }
        openGroup = nil
        focusRequested = true
    }

    // MARK: Tools (Review, Layout, View, the contextual tab, and the extra ones of Home and Insert)

    /// What the tools are built from, as of WordCraft's last read.
    private(set) var toolInput = DocsTools.Input()
    /// A tool's form to show; the view takes it (after the tool panel stepped aside).
    var formRequest: DocsToolForm?

    func tools(_ group: DocsToolGroup) -> [DocsEditorTool] { DocsTools.tools(group, toolInput) }

    /// The contextual tab's title (Chart, Diagram, Form Field, Header & Footer, WordArt); nil when there is none.
    var contextTitle: String? { DocsTools.contextTitle(toolInput.context) }

    /// Whether `tool` can run now: one that changes the document waits while Ask Senko holds it.
    func canRun(_ tool: DocsEditorTool) -> Bool { wordcraft?.isOpen == true && !closed && (!tool.edits || acceptsInput) }

    /// A tool's button: its commands run, or its form opens. (A menu's entries come here one by one.)
    func run(_ tool: DocsEditorTool) {
        guard canRun(tool) else { return }
        switch tool.action {
        case .run(let steps): run(steps, edits: tool.edits)
        case .form(let form): formRequest = form
        case .menu: break
        }
    }

    /// A form's Done: false (the form stays) when what was typed can't be used.
    func submit(_ form: DocsToolForm, values: [String: String]) -> Bool {
        guard let steps = form.steps(values) else { return false }
        run(steps, edits: true)
        return true
    }

    private func run(_ steps: [DocsToolStep], edits: Bool) {
        guard let wordcraft, !edits || acceptsInput else { return }
        wordcraft.runTool(steps, edits: edits) { [weak self] message in self?.errorMessage = message }
        if edits { countStep() }
        keyboardBar.refresh()
    }

    /// A tap on a form field fills it in: a check box flips, a drop-down list offers its entries and a date asks for
    /// the day. The others (text, a combo box) take typing.
    private func tapped(_ control: DocsEditorContext.Control) {
        guard acceptsInput else { return }
        switch control.type {
        case "checkBox":
            if let tool = DocsTools.controlTools(control).first { run(tool) }
        case "dropDown":
            guard !control.items.isEmpty else { return }
            let at: [String: Any] = control.at.map { ["at": $0.json] } ?? [:]
            let choices = control.items.enumerated().map { DocsToolChoice(value: String($0.offset), title: $0.element) }
            formRequest = DocsToolForm(id: "field.choose", title: control.title.isEmpty ? AppLocalized("Choose") : control.title, fields: [
                .init(key: "index", label: AppLocalized("Choices"), kind: .choice(choices),
                      value: control.items.firstIndex(of: control.text).map(String.init) ?? ""),
            ], steps: { values in
                Int(values["index"] ?? "").map { [DocsToolStep(id: "developer.chooseItem", params: at.merging(["index": $0]) { $1 })] }
            })
        case "date":
            run(DocsTools.dateForm(control))
        default:
            break
        }
    }

    // MARK: Find and replace

    /// The find bar (spec §6 top bar): WordCraft's own search selects each match.
    var showingFind = false
    var findQuery = "" {
        didSet { if findQuery != oldValue { findStatus = "" } }
    }
    private(set) var findStatus = ""
    /// Match Case, Whole Words and Wildcards (WordCraft's own search options); a change starts the search over.
    var findOptions = DocsFindOptions() {
        didSet { if findOptions != oldValue { findStatus = "" } }
    }

    func findNext() { find(forward: true) }
    func findPrevious() { find(forward: false) }

    /// WordCraft's search selects the match; the status follows its count.
    private func find(forward: Bool) {
        guard let wordcraft, !findQuery.isEmpty else { return }
        let query = findQuery
        wordcraft.find(query, options: findOptions, forward: forward) { [weak self] index, count in
            guard let self, self.findQuery == query else { return }
            self.findStatus = count == 0 ? AppLocalized("\(count) matches") : AppLocalized("\(index) of \(count)")
        }
    }

    /// Done in the find bar.
    func closeFind() {
        showingFind = false
        findQuery = ""
    }

    /// Replaces the current match and goes to the next one.
    func replaceCurrent(with replacement: String) {
        guard let wordcraft, acceptsInput, !findQuery.isEmpty else { return }
        let query = findQuery
        wordcraft.replace(query, with: replacement, options: findOptions) { [weak self] remaining in
            guard let self, self.findQuery == query else { return }
            self.findStatus = AppLocalized("\(remaining) matches")
        }
        countStep()
    }

    /// Replaces every match as one undo step. The count arrives later (WordCraft runs off the main
    /// thread); the status shows what is left.
    func replaceAll(with replacement: String) {
        guard let wordcraft, acceptsInput, !findQuery.isEmpty else { return }
        wordcraft.replaceAll(findQuery, with: replacement, options: findOptions) { [weak self] _ in
            let none = 0
            self?.findStatus = AppLocalized("\(none) matches")
        }
        countStep()
    }

    /// Done: the keyboard goes.
    func endEditing() {
        _ = wordcraftCanvas?.resignFirstResponder()
    }

    // MARK: Pictures and page breaks

    /// What the Insert tab or a picture's menu asks the screen to present (a picker or the alt text
    /// field); the screen clears it once it has it.
    enum PictureRequest: Equatable {
        case photos, camera, files
        /// The alt text of the picture WordCraft has selected.
        case altText
        /// Replace the picture WordCraft has selected: the new one goes in over the selection.
        case replace(Source)

        enum Source: Equatable { case photos, files }
    }

    var pictureRequest: PictureRequest?

    static var pictureUnreadable: String { AppLocalized("This picture can't be read.") }

    /// Inserts a picture at the caret (or in place of the selection, the selected picture included) as one
    /// undo step. The bytes are prepared off the main thread (DocImageImport).
    func insertImage(data: Data) async {
        await insertImage { DocImageImport.prepare(data) }
    }

    /// A camera capture.
    func insertImage(photo: UIImage) async {
        await insertImage { DocImageImport.prepare(photo: photo) }
    }

    /// An insert from Files: the bytes are read off the main thread too.
    func insertImage(reading read: @escaping @Sendable () -> Data?) async {
        await insertImage { read().flatMap { DocImageImport.prepare($0) } }
    }

    func insertImage(_ prepare: @escaping @Sendable () -> DocImageImport.Prepared?) async {
        guard acceptsInput else { return }
        guard let prepared = await Task.detached(priority: .userInitiated, operation: prepare).value else {
            errorMessage = Self.pictureUnreadable
            return
        }
        apply(.picture(prepared.data, width: OfficeChrome.pictureWidth(pixelWidth: prepared.pixelWidth)))
    }

    /// Word's Insert › Page Break.
    func insertPageBreak() { apply(.pageBreak) }

    /// The alt text of the picture WordCraft has selected.
    func altText() -> String { wordcraft?.selectedPicture?.alt ?? "" }

    /// Empty removes the alt text.
    func setAltText(_ alt: String) {
        apply(DocsWordCraftCommand(id: "picture.altText", params: ["text": alt]))
    }

    // MARK: File

    /// What `documentInfo` reads.
    struct DocumentInfo: Equatable {
        var words: Int
        var characters: Int
        var paragraphs: Int
        var modified: Date?
        var bytes: Int?
    }

    /// The counts of WordCraft's text (D2 review C-2), made now.
    func documentInfo() -> DocumentInfo {
        let counts = DocsTextCounts(paragraphs: wordcraft?.textIndex.paragraphTexts ?? [])
        let attributes = try? FileManager.default.attributesOfItem(atPath: session.url.path)
        return DocumentInfo(words: counts.words, characters: counts.characters, paragraphs: counts.paragraphs,
                            modified: attributes?[.modificationDate] as? Date,
                            bytes: (attributes?[.size] as? NSNumber)?.intValue)
    }

    /// The counts the Document menu shows, made off the main thread a moment after the text changes: the menu's rows are
    /// built again with every change of the editor, and a long document takes too long to count for each.
    private(set) var documentCounts: DocsTextCounts?
    /// The text `documentCounts` was last asked for.
    @ObservationIgnored private var countedText: (reloads: Int, revision: UInt64)?
    @ObservationIgnored private var counting: Task<Void, Never>?

    private func countText(_ session: DocsCanvasSession) {
        guard session.isOpen, countedText.map({ $0 == (session.reloads, session.revision) }) != true else { return }
        countedText = (session.reloads, session.revision)
        counting?.cancel()
        counting = Task { [weak self, weak session] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled, let texts = session?.textIndex.paragraphTexts else { return }
            let counts = await Task.detached(priority: .utility) { DocsTextCounts(paragraphs: texts) }.value
            guard !Task.isCancelled, let self, documentCounts != counts else { return }
            documentCounts = counts
        }
    }

    /// The saved `.docx`, for sharing, after WordCraft's queued edits. Nil (with a message) when it couldn't be saved.
    func exportDocx() async -> URL? {
        guard let url = await savedDocument() else { return nil }
        return export { try OfficeExport.copy(url) }
    }

    /// The document's file once it holds every edit; nil, with `refusal` as the message, when it couldn't be saved.
    func savedDocument(refusal: String = AppLocalized("Save or resolve the changes before sharing.")) async -> URL? {
        if let wordcraft { await wordcraft.idle() }
        guard saveNow() else {
            errorMessage = refusal
            return nil
        }
        return session.url
    }

    /// WordCraft's own Markdown of what the editor shows (WD_MARKDOWN), after its queued edits.
    func exportMarkdown() async -> URL? {
        guard let wordcraft else { return nil }
        do {
            let markdown = try await wordcraft.queued { try await $0.markdown() }
            return try OfficeExport.file(Data(markdown.utf8), title: title, extension: "md")
        } catch {
            errorMessage = AppLocalized("Couldn't export: \(error.localizedDescription)")
            return nil
        }
    }

    /// The document as a PDF file, for sharing.
    func exportPDF() async -> URL? {
        guard let pdf = await makePDF() else { return nil }
        return export { try OfficeExport.file(pdf, title: title, extension: "pdf") }
    }

    /// WordCraft's PDF of what the editor shows (WD_SAVE_AS pdf), after its queued edits; nil, with a message, when it
    /// couldn't be made.
    func makePDF() async -> Data? {
        guard let wordcraft else { return nil }
        do {
            return try await wordcraft.queued { try await $0.save(as: "pdf").bytes }
        } catch {
            errorMessage = AppLocalized("Couldn't export: \(error.localizedDescription)")
            return nil
        }
    }

    private func export(_ work: () throws -> URL) -> URL? {
        do {
            return try work()
        } catch {
            errorMessage = AppLocalized("Couldn't export: \(error.localizedDescription)")
            return nil
        }
    }

    /// Deletes the file after the user confirmed; nothing pending is saved afterwards.
    func deleteDocument() -> Bool {
        // Ask Senko's message holds the document: its host would write the file again (review M4). Stop it first.
        guard !askHolding else {
            errorMessage = Self.askBusyMessage
            return false
        }
        // A document being deleted is not open (SPEC F.6): the agent can't edit it any more.
        OfficeOpenDocuments.unregister(self)
        do {
            try store.delete(session.url)
            session.discard()
            heldRename = nil
            closed = true
            // Its WordCraft session goes now, not at deinit (D2 review M-8).
            wordcraft?.close()
            dropAsk()
            return true
        } catch {
            OfficeOpenDocuments.register(self)
            errorMessage = error.localizedDescription
            return false
        }
    }

    /// Rename from the Document menu; the session keeps saving to the new name.
    func rename(to title: String) {
        // Ask Senko's message holds the document (final review I2): the close would save mid-message and the move would
        // pull the file out from under Senko's queued steps. Stop it first, as Delete.
        guard !askHolding else {
            errorMessage = Self.askBusyMessage
            return
        }
        guard session.close() else {
            errorMessage = AppLocalized("Save or resolve the changes before renaming.")
            return
        }
        do {
            session.relocate(to: try store.rename(session.url, to: title))
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// When the app comes back: WordCraft opens the file again if it changed and we had no edits.
    /// While Ask Senko holds the document the check waits for the hold to end (review M1): a reload would replace
    /// WordCraft's document, and its history mark, under the message. Checked then, an outside change meets the message's
    /// save as a conflict, so neither the user's nor Senko's text is lost.
    func checkForExternalChange() {
        guard !askHolding else {
            externalCheckPending = true
            return
        }
        if session.checkForExternalChange() == .reloaded { reloadWordCraft() }
    }

    /// Why Delete, Rename or Use the File's Version waits: Ask Senko holds the document.
    static var askBusyMessage: String { AppLocalized("Senko is changing this document. Try again when it's done.") }

    /// Ask Senko found the file changed outside Senko (fix round 2): the check runs now, or once the hold ends, so the
    /// user gets the reload (nothing unsaved) or the conflict banner (unsaved edits) instead of Senko being refused for
    /// good until the next foreground event.
    func outsideChangeNoticed() {
        if askHolding { externalCheckPending = true } else { checkForExternalChange() }
    }

    /// An outside-change check asked for while Ask Senko held the document.
    @ObservationIgnored private var externalCheckPending = false

    /// The agent tool's view of this document: the editor's own WordCraft session (`DocsOpenDocument`).
    /// While Ask Senko holds the document, a write through it is refused busy (reads go on): the holder's own chat writes
    /// through the host instead (DocsEditorHost.messageHost, DocsOffloadBridge).
    var coreSession: (any DocsCoreSession)? {
        wordcraft.map { canvas in
            DocsCanvasCore(canvas: canvas, prepare: { [weak self] in self?.prepareForAgent() },
                           beforeWrite: { [weak self] in self?.session.holdAutosave() },
                           canWrite: { [weak self] in
                               self?.askHolding == true ? DocsCoreError(code: "busy", message: DocsAsk.Refusal.busy) : nil
                           },
                           edited: { [weak self] in self?.wordcraftAgentEdited() })
        }
    }

    /// The agent's edit was written to the file and kept on WordCraft: the session takes the
    /// file as saved, and the "Updated by Senko" banner shows.
    func wordcraftAgentEdited() {
        session.adoptWrittenFile()
        agentRevision = wordcraft?.revision
        agentUpdate = Date()
        countStep()
    }

    /// The file on disk replaced the document (an outside change, Use the File's Version): WordCraft opens it again.
    private func reloadWordCraft() {
        guard let wordcraft, let data = try? Data(contentsOf: session.url) else { return }
        wordcraft.reload(name: session.url.lastPathComponent, data: data)
    }

    func keepMine() {
        if !session.keepMine() {
            var detail = AppLocalized("Try again.")
            if case .failed(let message) = session.state { detail = message }
            errorMessage = AppLocalized("Couldn't save your version. \(detail)")
        }
        applyHeldRename()
    }

    /// Use the File's Version. Not while Ask Senko holds the document (review M1): the conflict stays until the message
    /// ends, so its reload never lands under the message.
    func takeTheirs() {
        guard !askHolding else {
            errorMessage = Self.askBusyMessage
            return
        }
        session.takeTheirs()
        reloadWordCraft()
        applyHeldRename()
    }

    /// Backgrounding and sharing: save now, keeping the editor open. False when something is left unsaved.
    @discardableResult
    func saveNow() -> Bool {
        session.close()
    }

    /// Done: save now. Once saved, the document is no longer open to `senko-docs` (SPEC F).
    /// False when something is left unsaved (a failed WordCraft save too, D2 review I-1), and the editor stays open.
    @discardableResult
    func close() -> Bool {
        // Ask Senko's message still holds the document: its squash needs WordCraft (`closeStoppingAsk` lets it go first).
        if askHolding { return false }
        if let wordcraft, !wordcraft.isSaved { return false }
        guard saveNow() else { return false }
        applyHeldRename()
        OfficeOpenDocuments.unregister(self)
        closed = true
        // WordCraft's session goes with the editor (the core keeps a few open at most).
        wordcraft?.close()
        dropAsk()
        return true
    }

    /// Close Without Saving: what isn't saved is dropped. A new name that waited still goes on the file.
    func closeWithoutSaving() {
        if let name = heldRename {
            heldRename = nil
            session.discard()
            renameFile(to: name)
        }
        OfficeOpenDocuments.unregister(self)
        dropAsk()
    }

    /// Done closed the document: the editor is on its way out.
    @ObservationIgnored private(set) var closed = false

    // MARK: Ask Senko's panel

    /// Ask Senko's chat panel shows (the bar or the rail, the keyboard bar, the ribbon, a document chat).
    private(set) var askOpen = false
    /// Ask Senko on this document (phase 5): the chat engine's host, made when the panel first opens and dropped when the
    /// editor closes. The host holds this model strongly.
    private(set) var askHost: DocsEditorHost?
    /// The panel's hold on the document's chat: open while the panel shows; closing it stops a running message.
    private(set) var askSession: EditorChatSession?
    /// The panel's Minimize: the panel is hidden (`askOpen` false) and its chat stays attached, so a running message goes
    /// on; the top bar's Ask Senko brings it back (`openAsk`). Every other way the panel opens or goes clears it.
    private(set) var askMinimized = false
    /// The panel's chat is running a message (EditorAskWatch): the Ask button's ring while the panel is minimized.
    private(set) var askWorking = false
    @ObservationIgnored private var askWatch: EditorAskWatch?
    /// Tests: where the panel's chat comes from (nil: the document's own chat, or the `-docsAskFake` scripted chat).
    @ObservationIgnored var askLoadVM: ((DocumentRef) async -> AIChatViewModel)?
    /// How long backgrounding waits for Ask to settle its message and let go of the document (tests shorten it).
    @ObservationIgnored var askStopBound: Duration = .seconds(3)

    // MARK: Ask Senko's editor lock (phase 5 plan, editor lock)

    /// Ask Senko holds the document from Senko's first change in a message until the message ends: typing, formatting,
    /// paste, the ribbon and tool panel, keyboard-bar edits, Undo and Redo are refused (WordCraft's own lock,
    /// `DocsCanvasSession.askLocked`, refuses them at the canvas too). Scrolling, selecting, zooming and find stay allowed.
    /// The autosave is held; the document saves once when the hold ends. The holder's steps go through `askStep`.
    private(set) var askHolding = false
    /// The Ask Senko host holding the document now: only it may let go.
    @ObservationIgnored private var askHolder: ObjectIdentifier?
    /// The host holding the document, for a close that must make it let go (`closeStoppingAsk`).
    @ObservationIgnored private(set) weak var holdingHost: DocsEditorHost?

    /// Whether the editor takes the user's edits now: WordCraft has the document open, Done hasn't closed it and Ask Senko
    /// doesn't hold it.
    var acceptsInput: Bool { !closed && !askHolding && wordcraft?.isOpen == true }

    /// The editor is closed (Done, or the document was deleted): Ask Senko's host no longer shows it.
    var isClosed: Bool { closed }

    /// `owner` (the Ask Senko host) holds the document: false once it closed or while another host holds it. What the
    /// user was composing is committed first (find stays open: it is allowed under the lock), and an "Updated by Senko"
    /// banner goes (its Undo would reach into the message's step).
    func holdForAsk(_ owner: AnyObject) -> Bool {
        guard !closed, !askHolding, let wordcraft, wordcraft.isOpen else { return false }
        wordcraft.commitComposition?()
        askHolding = true
        askHolder = ObjectIdentifier(owner)
        holdingHost = owner as? DocsEditorHost
        wordcraft.askLocked = true
        session.holdsAutosave = true
        agentUpdate = nil
        keyboardBar.refresh()
        return true
    }

    /// `owner`'s hold is over (after its squash). Nothing when another host holds the document. The document saves now,
    /// once, if anything is waiting to be written.
    func releaseAsk(_ owner: AnyObject) {
        guard askHolding, askHolder == ObjectIdentifier(owner) else { return }
        endAskHold()
    }

    /// The hold ends: the lock and the autosave hold go, the document saves once, and a deferred outside-change check runs.
    private func endAskHold() {
        askHolding = false
        askHolder = nil
        holdingHost = nil
        wordcraft?.askLocked = false
        session.holdsAutosave = false
        if session.state == .dirty { session.save() }
        keyboardBar.refresh()
        if externalCheckPending {
            externalCheckPending = false
            checkForExternalChange()
        }
        applyHeldRename()
    }

    /// The host holding the document went away without letting go (review M3): what it changed since its mark is folded
    /// into one step (a squash without a mark is refused and changes nothing), and the lock and the autosave hold go, so
    /// the editor never stays locked. Nothing while a live host holds it.
    func releaseOrphanedAsk() async {
        guard askHolding, holdingHost == nil, let wordcraft else { return }
        _ = try? await wordcraft.historySquash()
        await wordcraft.idle()
        guard askHolding, holdingHost == nil else { return }
        endAskHold()
    }

    /// One Ask Senko step while `owner` holds the document: `work` runs on WordCraft. Errors go back to the host.
    func askStep<T>(_ owner: AnyObject, _ work: (DocsCanvasSession) async throws -> T) async throws -> T {
        guard askHolding, askHolder == ObjectIdentifier(owner), let wordcraft else {
            throw DocsCoreError(code: "busy", message: DocsAsk.Refusal.busy)
        }
        return try await work(wordcraft)
    }

    /// Done or close while Ask Senko holds the document: the message gets `bound` to end on its own (its squash and
    /// release), then the host squashes what landed and lets go now (`DocsEditorHost.abandonHold`), and the editor
    /// closes as `close()` does. False when something is left unsaved.
    /// The panel's chat closes first (a running message stops, as Stop does), and Ask is dropped once the editor closed.
    func closeStoppingAsk(bound: Duration = .seconds(3)) async -> Bool {
        closeAsk()
        let end = ContinuousClock.now + bound
        while askHolding, ContinuousClock.now < end { try? await Task.sleep(for: .milliseconds(30)) }
        if askHolding { await holdingHost?.abandonHold() }
        await releaseOrphanedAsk()
        if let wordcraft { await wordcraft.idle() }
        return close()
    }

    /// "Updated by Senko" shows for an agent write the editor didn't ask for, never while Ask Senko holds the document
    /// (its writes are the panel's, with its own Undo).
    var showsAgentBanner: Bool { agentUpdate != nil && !askHolding }

    // MARK: Agent edits

    /// How long the "Updated by Senko" banner shows (SPEC F.4).
    static let agentBannerSeconds: TimeInterval = 6
    static var agentEditName: String { AppLocalized("Senko Edit") }

    /// Set when an agent edit lands; the view hides the banner after `agentBannerSeconds` or on the next edit.
    private(set) var agentUpdate: Date?
    /// WordCraft's revision right after the agent's edit: a later one is a local edit.
    @ObservationIgnored private var agentRevision: UInt64?

    /// The banner's timer ran out: it ends only the update it was started for.
    func agentUpdateExpired(_ update: Date) {
        if agentUpdate == update { agentUpdate = nil }
    }

    /// The banner's Undo. While it shows, the agent's step is the latest one, so this is the editor's Undo.
    func undoAgentEdit() {
        guard agentUpdate != nil, acceptsInput else { return }
        agentUpdate = nil
        perform(.undo)
    }
}

extension OfficeEditorModel: DocsOpenDocument {
    /// SPEC F.2 (D2 review M-7): the canvas's composition is committed and find closes, so the edit
    /// is computed on what the user sees.
    func prepareForAgent() {
        wordcraft?.commitComposition?()
        if showingFind { closeFind() }
    }
}

// MARK: Ask Senko's panel (phase 5 plan Task 3)

extension OfficeEditorModel {
    /// The bar or the rail, the keyboard bar and the ribbon: asks the view for the panel (`askRequest`). `withSelection`: a
    /// text selection goes on the chip.
    func requestAsk(withSelection: Bool) {
        askRequest = AskRequest(withSelection: withSelection)
    }

    /// Opens Ask Senko's panel on this document: one host and one chat per open document, made on the first open. With
    /// `withSelection` the text selection (none for a caret) goes on the chip, else the chip goes; a message still
    /// running keeps the chip it was sent with. A host that abandoned its hold (Done or backgrounding past the bound)
    /// never holds again: a fresh one replaces it.
    func openAsk(withSelection: Bool) async {
        if askHost?.detached == true { dropAsk() }
        if askHost == nil {
            guard let host = DocsEditorHost(editor: self) else { return }
            let session: EditorChatSession
            if let load = askLoadVM ?? DocsAskLaunch.loadVM() {
                session = EditorChatSession(ref: host.documentRef, host: host, loadVM: load)
            } else {
                session = EditorChatSession(ref: host.documentRef, host: host)
            }
            // senko-docs from the panel's own chat joins its message (DocsEditorHost.messageHost(for:session:)).
            host.chatSessionID = { [weak session] in session?.vm?.sessionId }
            askHost = host
            askSession = session
            askWatch = EditorAskWatch(session: session, working: { [weak self] in self?.askWorking = $0 },
                                      closed: { [weak self] in self?.askMinimized = false })
        }
        guard let host = askHost else { return }
        if askSession?.vm?.isProcessing != true {
            let chip = withSelection ? await DocsEditorHost.selectionChip(for: self) : nil
            if askHost === host, askSession?.vm?.isProcessing != true { host.setChip(selection: chip) }
        }
        guard askHost === host, !closed else { return }
        askMinimized = false
        askOpen = true
    }

    /// The panel's Minimize: the panel goes and its chat stays attached (a running message goes on, Senko keeps holding
    /// the document); `openAsk` brings it back on the same chat, with Stop. The page doesn't take the keyboard back, as
    /// it does on the user's ✕: Senko may be mid-edit. No-op while closed.
    func minimizeAsk() {
        guard askOpen else { return }
        askOpen = false
        askMinimized = true
    }

    /// The panel's ✕ (or the panel closing itself, as the app goes to the background): a running message stops (same as
    /// Stop), and the host squashes its changes into one step and lets go of the document on its own way out.
    func closeAsk() {
        askSession?.close()
        askOpen = false
        askMinimized = false
    }

    /// Lets go of Ask for good (the editor closed): the host holds this editor strongly, so the two keep each other alive
    /// until it is dropped.
    func dropAsk() {
        askSession?.close()
        askSession = nil
        askHost = nil
        askWatch = nil
        askOpen = false
        askMinimized = false
        askWorking = false
    }

    /// Stops Ask's running message (the chat detaches, so the message ends `.stopped`) and waits, up to `bound`, until the
    /// host has squashed it and let go of the document. True when Ask no longer holds it.
    @discardableResult
    func stopAsk(bound: Duration? = nil) async -> Bool {
        closeAsk()
        let end = ContinuousClock.now + (bound ?? askStopBound)
        while askHolding, ContinuousClock.now < end { try? await Task.sleep(for: .milliseconds(30)) }
        return !askHolding
    }

    /// The app is leaving the foreground: a save now, before `enteredBackground`'s awaits, which iOS may not give time.
    /// Skipped while Ask Senko holds the document: the file would get a half-done message, and `enteredBackground` saves
    /// once the message is squashed and let go (phase 5 ruling R6).
    func saveBeforeBackground() {
        guard !askHolding else { return }
        saveNow()
    }

    /// The app left the foreground: the panel closes and its running message stops, squashing what it did into one step
    /// and letting go of the document (past the bound, the host squashes what landed and lets go now), then the document
    /// saves, after WordCraft's queued edits. The editor stays open.
    func enteredBackground() async {
        if !(await stopAsk()) { await holdingHost?.abandonHold() }
        await releaseOrphanedAsk()
        saveNow()
        if let wordcraft {
            await wordcraft.idle()
            saveNow()
        }
    }
}

// MARK: Commands (plan ruling 8)

extension OfficeEditorModel {
    /// Whether `command` can run now: false exactly where its button is disabled (nothing to undo or
    /// redo, a cell command outside a table). Find always runs.
    func canPerform(_ command: OfficeCommand) -> Bool {
        if command == .find { return true }
        _ = format
        // Ask Senko holds the document: only what leaves it as it is (select all) still runs.
        if !acceptsInput, DocsWordCraftCommand.for(command)?.changesDocument != false { return false }
        return wordcraft?.canPerform(command) ?? false
    }

    /// Runs `command` as its button does: the tool panel, the ribbon, the keyboard bar, the document bar
    /// and the shortcuts all come here. Nothing happens when `canPerform` is false.
    func perform(_ command: OfficeCommand) {
        guard canPerform(command) else { return }
        if command == .find {
            findRequested = true
            return
        }
        wordcraft?.perform(command)
        #if DEBUG
        switch command {
        case .undo: undoDepth -= 1
        case .redo: undoDepth += 1
        case .selectAll, .previousCell: break
        default: undoDepth += 1
        }
        #endif
        // The keyboard bar shows what the command did, whatever ran it.
        keyboardBar.refresh()
    }

    func undo() { perform(.undo) }
    func redo() { perform(.redo) }
}
