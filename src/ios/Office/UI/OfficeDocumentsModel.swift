import Foundation
import Observation

/// State and actions behind the Documents screen (design spec §6). All file
/// work goes through `DocumentStore`, so naming and safety rules live in Core.
@MainActor
@Observable
final class OfficeDocumentsModel {
    struct Template: Identifiable {
        let id: String
        let symbol: String

        /// The template's name in the user's language; also a new document's first title (plan ruling 4).
        var title: String {
            switch id {
            case "blank": AppLocalized("Blank")
            case "letter": AppLocalized("Letter")
            // Its own key: the catalog's "Resume" is the verb (continue).
            case "resume": AppLocalized("Resume (template)")
            case "report": AppLocalized("Report")
            default: id
            }
        }
    }

    static let templates = [
        Template(id: "blank", symbol: "doc"),
        Template(id: "letter", symbol: "envelope"),
        Template(id: "resume", symbol: "person.text.rectangle"),
        Template(id: "report", symbol: "chart.bar.doc.horizontal"),
    ]

    /// The Docs | Sheets | Slides switch under the title; the last one picked comes back.
    enum Tab: String, CaseIterable {
        case docs, sheets, slides
    }

    /// Picks that Import hands to Slides (DeckCraft) rather than to Docs or Sheets.
    static let presentationExtensions: Set<String> = ["pptx", "potx", "ppsx", "deckcraft"]

    static let tabKey = "officeDocumentsTab"
    private static var sweptStaging = false

    private(set) var documents: [DocSummary] = []
    private(set) var spreadsheets: [DocSummary] = []
    /// Slides' presentations, newest first: the folder's `.deckcraft` files, listed by `DeckWorker`, which
    /// keeps each one's project id.
    private(set) var presentations: [DeckProject] = []
    var errorMessage: String?
    var tab: Tab {
        didSet { defaults.set(tab.rawValue, forKey: Self.tabKey) }
    }

    private let store: DocumentStore
    private let loadTemplate: (String) throws -> Data
    private let blankSpreadsheet: () async throws -> Data
    private let defaults: UserDefaults

    init(store: DocumentStore = OfficeEnvironment.store,
         defaults: UserDefaults = OfficeEnvironment.preferences,
         loadTemplate: @escaping (String) throws -> Data = OfficeEnvironment.template,
         blankSpreadsheet: @escaping () async throws -> Data = OfficeDocumentsModel.blankWorkbook) {
        self.store = store
        self.loadTemplate = loadTemplate
        self.blankSpreadsheet = blankSpreadsheet
        self.defaults = defaults
        tab = defaults.string(forKey: Self.tabKey).flatMap(Tab.init(rawValue:)) ?? .docs
    }

    func refresh() {
        // Once per launch: staging files a killed import left behind.
        if !Self.sweptStaging {
            Self.sweptStaging = true
            store.removeStaleStaging()
        }
        perform {
            documents = try store.list(.documents)
            spreadsheets = try store.list(.spreadsheets)
        }
    }

    /// The rows the current tab lists (Slides lists `presentations`).
    var rows: [DocSummary] { tab == .docs ? documents : tab == .sheets ? spreadsheets : [] }

    func refreshPresentations() async {
        do { presentations = try await DeckWorker.shared.list() } catch { errorMessage = error.localizedDescription }
    }

    /// A new presentation, "Untitled Presentation"; the caller opens it.
    func createPresentation() async -> UUID? {
        await presentationWork { worker in try await worker.create(title: "").projectID }
    }

    /// Imports a picked `.pptx`, `.potx`, `.ppsx` or `.deckcraft`; DeckCraft must open it first.
    func importPresentation(at source: URL) async -> UUID? {
        await presentationWork { worker in try await worker.importFile(source).projectID }
    }

    func renamePresentation(_ project: DeckProject, to title: String) async {
        _ = await presentationWork { worker in try await worker.rename(project, title: title); return nil }
    }

    func duplicatePresentation(_ project: DeckProject) async {
        _ = await presentationWork { worker in _ = try await worker.duplicate(project); return nil }
    }

    func deletePresentation(_ project: DeckProject) async {
        _ = await presentationWork { worker in try await worker.delete(project); return nil }
    }

    /// Runs a Slides store change, then lists again. Creating or importing leaves the worker's
    /// session open, so it closes here: the Slides screen reopens the project from its cache.
    private func presentationWork(_ work: @Sendable (DeckWorker) async throws -> UUID?) async -> UUID? {
        let worker = DeckWorker.shared
        var id: UUID?
        do {
            id = try await work(worker)
            if let id { await worker.close(projectID: id); tab = .slides }
        } catch {
            errorMessage = error.localizedDescription
        }
        await refreshPresentations()
        return id
    }

    /// A blank workbook from the Sheets engine, as `.xlsx` bytes.
    nonisolated static func blankWorkbook() async throws -> Data {
        let engine = try await SheetsEngine()
        let saved = try await engine.save(as: "xlsx")
        try await engine.close()
        return saved.bytes
    }

    /// A new blank spreadsheet, "Spreadsheet" (then "Spreadsheet 2", …), saved atomically; the
    /// caller opens it.
    func createSpreadsheet() async -> URL? {
        do {
            let bytes = try await blankSpreadsheet()
            let url = try store.create(title: AppLocalized("Spreadsheet"), template: bytes, extension: "xlsx")
            tab = .sheets
            refresh()
            return url
        } catch let error as SheetsEngine.BridgeError {
            errorMessage = SheetsScreen.message(for: error)
        } catch {
            errorMessage = error.localizedDescription
        }
        return nil
    }

    /// The largest spreadsheet Import takes (Android's cap too).
    static let maxImportBytes = 64 * 1024 * 1024

    /// Imports a picked `.docx`, `.xlsx`, `.xlsm`, `.csv` or `.tsv`. A document must open in WordCraft and
    /// a spreadsheet in the Sheets engine first, so a bad file never enters the list.
    func importFile(at source: URL) async -> URL? {
        guard !Self.presentationExtensions.contains(source.pathExtension.lowercased()) else { return nil }
        guard DocumentStore.Kind.of(source) == .spreadsheets else {
            let url = await importDocument(at: source)
            if url != nil { tab = .docs }
            return url
        }
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        // An import the app was killed in left its staging file: remove those first.
        store.removeStaleStaging()
        let tooLarge = AppLocalized("This spreadsheet is larger than 64 MB, so Senko can't import it.")
        func size(_ url: URL) -> Int { (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0 }
        guard size(source) <= Self.maxImportBytes else {
            errorMessage = tooLarge
            return nil
        }
        do {
            // Stream-copy into a hidden file beside the documents, check that copy, then move that
            // same copy into place: what is checked is what is kept, and nothing is read whole twice.
            let staged = try store.stagingURL()
            defer { try? FileManager.default.removeItem(at: staged) }
            try await Task.detached { try FileManager.default.copyItem(at: source, to: staged) }.value
            guard size(staged) <= Self.maxImportBytes else {
                errorMessage = tooLarge
                return nil
            }
            let data = try await Task.detached { try Data(contentsOf: staged, options: .mappedIfSafe) }.value
            let engine = try await SheetsEngine(name: source.lastPathComponent, file: data)
            try await engine.close()
            let url = try store.adopt(staged, title: source.deletingPathExtension().lastPathComponent,
                                      extension: source.pathExtension.lowercased())
            tab = .sheets
            refresh()
            return url
        } catch let error as SheetsEngine.BridgeError {
            errorMessage = SheetsScreen.message(for: error, url: source)
        } catch {
            errorMessage = error.localizedDescription
        }
        refresh()
        return nil
    }

    /// R5: the text spreadsheets "Import into New Spreadsheet" takes.
    static let textSpreadsheetExtensions: Set<String> = ["csv", "tsv"]

    /// R5, Import into New Spreadsheet: a picked `.csv` or `.tsv` becomes a new `.xlsx` named after it
    /// (GridCraft reads the text, `SS_SAVE_AS xlsx` writes the workbook), so sheets can be added. The
    /// picked file isn't kept. Nil, with `errorMessage`, when it is too large or isn't a spreadsheet.
    func importAsSpreadsheet(at source: URL) async -> URL? {
        guard Self.textSpreadsheetExtensions.contains(source.pathExtension.lowercased()) else {
            errorMessage = AppLocalized("Pick a CSV or TSV file to make a spreadsheet from.")
            return nil
        }
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        let size = (try? source.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        guard size <= Self.maxImportBytes else {
            errorMessage = AppLocalized("This spreadsheet is larger than 64 MB, so Senko can't import it.")
            return nil
        }
        do {
            // A copy is read, as Import does: a provider's file that changes meanwhile can't fault the read (M7).
            store.removeStaleStaging()
            let staged = try store.stagingURL()
            defer { try? FileManager.default.removeItem(at: staged) }
            try await Task.detached { try FileManager.default.copyItem(at: source, to: staged) }.value
            let data = try await Task.detached { try Data(contentsOf: staged) }.value
            guard data.count <= Self.maxImportBytes else {
                errorMessage = AppLocalized("This spreadsheet is larger than 64 MB, so Senko can't import it.")
                return nil
            }
            let engine = try await SheetsEngine(name: source.lastPathComponent, file: data)
            let saved: SheetsEngine.Saved
            do {
                saved = try await engine.save(as: "xlsx")
            } catch {
                try? await engine.close()
                throw error
            }
            try await engine.close()
            let url = try store.create(title: source.deletingPathExtension().lastPathComponent, template: saved.bytes, extension: "xlsx")
            tab = .sheets
            refresh()
            return url
        } catch let error as SheetsEngine.BridgeError {
            errorMessage = SheetsScreen.message(for: error)
        } catch {
            errorMessage = error.localizedDescription
        }
        return nil
    }

    /// Creates a document from a template and returns it so the caller can open it. The list
    /// switches to Docs, so the new document is there on the way back.
    func create(from template: Template) async -> URL? {
        let title = template.id == "blank" ? AppLocalized("Untitled") : template.title
        var bytes = perform { try loadTemplate(template.id) }
        #if DEBUG
        if template.id == "blank", let blank = bytes { bytes = await Self.landscapeForUITest(blank) }
        #endif
        let url = bytes.flatMap { bytes in perform { try store.create(title: title, template: bytes) } }
        if url != nil { tab = .docs }
        refresh()
        return url
    }

    #if DEBUG
    /// UI tests pass `-officeTestLandscapeSection YES` (plan ruling 19): a new Blank document gets a
    /// 15840-twip landscape page, so an 834-wide iPad is the phone layout (zoom 0.73) and 1194 the page view.
    /// A number instead of YES is the page width in twips (18000: 0.64 in portrait, 0.94 in landscape).
    /// WordCraft sets the page (`layout.orientation`, then `layout.size` in points, which keeps the orientation).
    private static func landscapeForUITest(_ blank: Data) async -> Data {
        let arguments = ProcessInfo.processInfo.arguments
        guard let flag = arguments.firstIndex(of: "-officeTestLandscapeSection"), flag + 1 < arguments.count,
              let width = arguments[flag + 1] == "YES" ? 15840 : Int(arguments[flag + 1]), width >= 720 else { return blank }
        do {
            let engine = try await DocsEngine(name: "blank.docx", file: blank)
            let landscape = try JSONSerialization.data(withJSONObject: ["id": "layout.orientation", "params": ["value": "landscape"]])
            _ = try await engine.run(landscape, revision: 1)
            let size = try JSONSerialization.data(withJSONObject: [
                "id": "layout.size", "params": ["width": Double(width) / 20, "height": 612.0],
            ])
            _ = try await engine.run(size, revision: 2)
            let saved = try await engine.save(as: "docx").bytes
            try await engine.close()
            return saved
        } catch {
            return blank
        }
    }
    #endif

    /// Imports a picked Word document once WordCraft opened it.
    func importDocument(at source: URL) async -> URL? {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        do {
            let data = try await Task.detached(priority: .userInitiated) { try Data(contentsOf: source) }.value
            let engine = try await DocsEngine(name: source.lastPathComponent, file: data)
            try? await engine.close()
        } catch let error as DocsEngine.BridgeError {
            errorMessage = Self.unreadableDocument(error)
            return nil
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
        let url = perform { try store.importCopy(checked: source) }
        refresh()
        return url
    }

    /// The import's message for a file WordCraft refused.
    private static func unreadableDocument(_ error: DocsEngine.BridgeError) -> String {
        error.code == "unsupported" ? AppLocalized("This file type isn't supported here. Open it in another app.")
            : AppLocalized("This file isn't a Word document Senko can open.")
    }

    /// A spreadsheet open in a Sheets screen (another iPad window) can't be renamed or deleted
    /// from here: that screen would save to the old place, or bring the file back.
    func blockedBecauseOpen(_ url: URL) -> Bool {
        guard DocumentStore.Kind.of(url) == .spreadsheets, OfficeOpenDocuments.isSheetOpen(url) else { return false }
        errorMessage = AppLocalized("This spreadsheet is open in another window. Close it there first.")
        return true
    }

    func rename(url: URL, to title: String) {
        guard !blockedBecauseOpen(url) else { return }
        perform { _ = try store.rename(url, to: title) }
        refresh()
    }

    func duplicate(_ document: DocSummary) {
        perform { _ = try store.duplicate(document.url) }
        refresh()
    }

    func delete(_ document: DocSummary) {
        guard !blockedBecauseOpen(document.url) else { return }
        perform { try store.delete(document.url) }
        refresh()
    }

    /// Writes the document as Markdown (WordCraft's `WD_MARKDOWN`) to a temporary file for the share sheet.
    func markdownExport(of document: DocSummary) async -> URL? {
        do {
            let data = try await Task.detached(priority: .userInitiated) { try Data(contentsOf: document.url) }.value
            let engine = try await DocsEngine(name: document.url.lastPathComponent, file: data)
            let markdown = try await engine.markdown()
            try? await engine.close()
            return perform { try OfficeExport.file(Data(markdown.utf8), title: document.title, extension: "md") }
        } catch let error as DocsEngine.BridgeError {
            errorMessage = Self.unreadableDocument(error)
        } catch {
            errorMessage = error.localizedDescription
        }
        return nil
    }

    @discardableResult
    private func perform<T>(_ work: () throws -> T) -> T? {
        do {
            return try work()
        } catch {
            errorMessage = error.localizedDescription
        }
        return nil
    }
}
