import SwiftUI
import UniformTypeIdentifiers

/// The Office home: Docs, Sheets and Slides tabs, new from template, a blank spreadsheet or a blank
/// presentation, import (design spec §6; R2). Opening a file shows its screen (`OfficeFileScreen`);
/// a presentation opens in Slides (`DeckScreen`).
struct OfficeDocumentsView: View {
    /// A document a link, a card or `senko-docs open` asked for while this screen was up: it opens in
    /// this screen's editor, after the one already open closes (final review 12).
    @Binding var inbox: URL?
    /// The inbox's document closed (the presenter clears the request).
    var inboxClosed: () -> Void = {}
    @Environment(\.dismiss) private var dismiss
    @Environment(\.senkoIsStandaloneWindow) private var isStandaloneWindow
    @Environment(\.senkoCloseWindow) private var closeWindow
    @Environment(\.openWindow) private var openWindow
    @Environment(\.scenePhase) private var scenePhase
    @State private var model = OfficeDocumentsModel()
    @State private var choosingTemplate = false
    @State private var importing = false
    /// R5: the picker is for Import into New Spreadsheet (CSV and TSV only).
    @State private var importingAsSpreadsheet = false
    @State private var opened: DocumentRef?
    /// The open document came from the inbox.
    @State private var openedFromInbox = false
    @State private var sharing: DocumentRef?
    @State private var renaming: DocumentRef?
    @State private var deleting: DocSummary?
    // Set while a sheet is closing; acted on in that sheet's onDismiss so the
    // next presentation (preview, error alert) never overlaps the dismissal.
    @State private var pendingTemplate: OfficeDocumentsModel.Template?
    @State private var pendingRename: (document: DocumentRef, title: String)?
    @State private var openedDeck: DeckRef?
    @State private var renamingDeck: DeckProject?
    @State private var pendingDeckRename: (project: DeckProject, title: String)?
    @State private var deletingDeck: DeckProject?
    /// iPhone Duo's outer display (see `tracksSideRail`).
    @State private var sideRail = WindowMetrics.hasSideRail()

    private struct DocumentRef: Identifiable {
        let url: URL
        var id: URL { url }
    }

    private struct DeckRef: Identifiable {
        let id: UUID
    }

    private static let importTypes = (["docx", "xlsx", "xlsm", "csv", "tsv", "xls", "xlt"] + OfficeDocumentsModel.presentationExtensions.sorted())
        .compactMap { UTType(filenameExtension: $0) }
    /// R5: Import into New Spreadsheet's picker.
    private static let textSpreadsheetTypes = OfficeDocumentsModel.textSpreadsheetExtensions.sorted()
        .compactMap { UTType(filenameExtension: $0) }

    /// Opens the inbox's document once nothing else is open here.
    private func openInbox() {
        guard opened == nil, let url = inbox else { return }
        inbox = nil
        openedFromInbox = true
        opened = DocumentRef(url: url)
    }

    var body: some View {
        baseBody
            .sheet(item: $sharing) { document in
                DocumentExportView(fileURL: document.url)
                    .senkoMacSheet(width: 480, height: 420)
            }
            .sheet(item: $renaming, onDismiss: {
                if let request = pendingRename {
                    pendingRename = nil
                    model.rename(url: request.document.url, to: request.title)
                }
            }) { document in
                OfficeRenameSheet(title: document.url.deletingPathExtension().lastPathComponent) { title in
                    pendingRename = (document, title)
                }
                .senkoMacSheet(width: 440, height: 280, minWidth: 380, minHeight: 240)
            }
            .alert(deleting.map { DocumentStore.Kind.of($0.url) == .spreadsheets } == true ? "Delete Spreadsheet?" : "Delete Document?",
                   isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                   presenting: deleting) { document in
                Button("Delete", role: .destructive) { model.delete(document) }
                Button("Cancel", role: .cancel) {}
            } message: { document in
                Text("“\(document.title)” will be deleted. This can't be undone.")
            }
            #if !targetEnvironment(macCatalyst)
            // Slides: its editor, rename and delete. A second full-screen cover can't sit on the same view.
            .background {
                Color.clear.fullScreenCover(item: $openedDeck, onDismiss: {
                    Task { await model.refreshPresentations() }
                }) { deck in
                    DeckScreen(initialProject: deck.id, audioSession: DeckPresenter.appAudioSession)
                }
            }
            #endif
            .sheet(item: $renamingDeck, onDismiss: {
                if let request = pendingDeckRename {
                    pendingDeckRename = nil
                    Task { await model.renamePresentation(request.project, to: request.title) }
                }
            }) { project in
                OfficeRenameSheet(title: project.title, heading: "Rename Presentation") { title in
                    pendingDeckRename = (project, title)
                }
                .senkoMacSheet(width: 440, height: 280, minWidth: 380, minHeight: 240)
            }
            .alert("Delete Presentation?",
                   isPresented: Binding(get: { deletingDeck != nil }, set: { if !$0 { deletingDeck = nil } }),
                   presenting: deletingDeck) { project in
                Button("Delete", role: .destructive) { Task { await model.deletePresentation(project) } }
                Button("Cancel", role: .cancel) {}
            } message: { project in
                Text("“\(project.title)” will be deleted. This can't be undone.")
            }
            .alert("Can't Do That", isPresented: Binding(get: { model.errorMessage != nil },
                                                        set: { if !$0 { model.errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(model.errorMessage ?? "")
            }
    }

    private var baseBody: some View {
        NavigationStack {
            content
                // D2 (review M-1): WordCraft warms up when Office opens, as on Android, not for every launch.
                .task { DocsEditorSetup.warmUp() }
                .senkoNavigationTitle(model.tab == .docs ? Text("Documents") : model.tab == .sheets ? Text("Spreadsheets") : Text("Presentations"))
                #if targetEnvironment(macCatalyst)
                .toolbarBackground(SenkoColor.paper, for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
                #endif
                .toolbar {
                    // Close and New move to the Duo's side rail on its outer display (see `sideRailActions`).
                    ToolbarItem(placement: .topBarLeading) {
                        if !sideRail && !isStandaloneWindow { closeButton.opensInWindow(.office) }
                    }.sharedBackgroundVisibility(.hidden)
                    ToolbarItem(placement: .topBarTrailing) {
                        if !sideRail { addMenu }
                    }.sharedBackgroundVisibility(.hidden)
                }
                .sideRailActions(sideRail) { closeButton; addMenu }
                .tracksSideRail($sideRail)
        }
        .tint(SenkoColor.ember)
        .background { OfficeDocumentsMarker.Mark() }
        .onAppear {
            model.refresh()
            openInbox()
        }
        .task { await model.refreshPresentations() }
        .onReceive(NotificationCenter.default.publisher(for: .senkoDecksChanged)) { _ in
            Task { await model.refreshPresentations() }
        }
        .onChange(of: inbox) { _, _ in openInbox() }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active, opened == nil, openedDeck == nil else { return }
            model.refresh()
            Task { await model.refreshPresentations() }
        }
        .sheet(isPresented: $choosingTemplate, onDismiss: {
            if let template = pendingTemplate {
                pendingTemplate = nil
                Task { if let url = await model.create(from: template) { opened = DocumentRef(url: url) } }
            }
        }) {
            OfficeTemplatePicker(templates: OfficeDocumentsModel.templates) { template in
                guard pendingTemplate == nil else { return }
                pendingTemplate = template
                choosingTemplate = false
            }
            .senkoMacSheet(width: 560, height: 520)
        }
        .fileImporter(isPresented: $importing,
                      allowedContentTypes: importingAsSpreadsheet ? Self.textSpreadsheetTypes : Self.importTypes) { result in
            guard case .success(let source) = result else { return }
            picked(source, asSpreadsheet: importingAsSpreadsheet)
        }
        #if targetEnvironment(macCatalyst)
        .onChange(of: opened?.url) { _, url in
            guard let url else { return }
            opened = nil
            openWindow(value: SenkoAppWindowRoute.officeDocument(url: url))
        }
        .onChange(of: openedDeck?.id) { _, id in
            guard let id else { return }
            openedDeck = nil
            openWindow(value: SenkoAppWindowRoute.deck(projectId: id, opensAsk: false))
        }
        #else
        .fullScreenCover(item: $opened, onDismiss: {
            model.refresh()
            if openedFromInbox {
                openedFromInbox = false
                inboxClosed()
            }
            openInbox()
        }) { document in
            OfficeFileScreen(url: document.url) { opened = nil }
        }
        #endif
    }

    /// An X like Voice, Camera and Files: every screen Home opens closes the same way.
    private var closeButton: some View {
        Button { dismiss() } label: { SenkoCircleLabel(symbol: "xmark") }.buttonStyle(.senkoCircle)
            .accessibilityLabel("Close")
            .accessibilityIdentifier("office.documents.close")
            #if targetEnvironment(macCatalyst)
            .keyboardShortcut(.escape, modifiers: [])
            #endif
    }

    private var addMenu: some View {
        Menu {
            Button { choosingTemplate = true } label: {
                Label("New Document", systemImage: "doc.badge.plus")
            }
            .accessibilityIdentifier("office.add.newDocument")
            Button(action: newSpreadsheet) {
                Label("New Spreadsheet", systemImage: "tablecells.badge.ellipsis")
            }
            .accessibilityIdentifier("office.add.newSpreadsheet")
            Button(action: newPresentation) {
                Label("New Presentation", systemImage: "rectangle.on.rectangle")
            }
            .accessibilityIdentifier("office.add.newPresentation")
            Divider()
            Button { pick(asSpreadsheet: false) } label: {
                Label("Import…", systemImage: "square.and.arrow.down")
            }
            .accessibilityIdentifier("office.add.import")
            Button { pick(asSpreadsheet: true) } label: {
                Label(AppLocalized("Import into New Spreadsheet…"), systemImage: "tablecells.badge.ellipsis")
            }
            .accessibilityIdentifier("office.add.importSpreadsheet")
        } label: {
            SenkoCircleLabel(symbol: "plus")
        }
        .accessibilityLabel("New or Import")
        .accessibilityIdentifier("office.add")
    }

    /// Import… or Import into New Spreadsheet…: the system's file picker. DEBUG UI tests pass
    /// `-officeTestPickedFile <path>` to stand in for the picker's choice.
    private func pick(asSpreadsheet: Bool) {
        importingAsSpreadsheet = asSpreadsheet
        #if DEBUG
        if let path = UserDefaults.standard.string(forKey: "officeTestPickedFile"), !path.isEmpty {
            picked(URL(fileURLWithPath: path), asSpreadsheet: asSpreadsheet)
            return
        }
        #endif
        importing = true
    }

    private func picked(_ source: URL, asSpreadsheet: Bool) {
        Task {
            if asSpreadsheet {
                // A CSV or TSV made into a new .xlsx, which can hold more sheets (R5).
                if let url = await model.importAsSpreadsheet(at: source) { opened = DocumentRef(url: url) }
            } else if OfficeDocumentsModel.presentationExtensions.contains(source.pathExtension.lowercased()) {
                if let id = await model.importPresentation(at: source) { openedDeck = DeckRef(id: id) }
            } else if let url = await model.importFile(at: source) {
                opened = DocumentRef(url: url)
            }
        }
    }

    private func newSpreadsheet() {
        Task {
            if let url = await model.createSpreadsheet() { opened = DocumentRef(url: url) }
        }
    }

    private func newPresentation() {
        Task {
            if let id = await model.createPresentation() { openedDeck = DeckRef(id: id) }
        }
    }

    private var content: some View {
        list
            .safeAreaInset(edge: .top, spacing: 0) {
                SenkoModeControl(modes: [
                    SenkoMode(id: OfficeDocumentsModel.Tab.docs, title: AppLocalized("Docs (Office tab)"), symbol: "doc.text", accessibilityID: "office.tab.docs"),
                    SenkoMode(id: .sheets, title: AppLocalized("Sheets (Office tab)"), symbol: "tablecells", accessibilityID: "office.tab.sheets"),
                    SenkoMode(id: .slides, title: AppLocalized("Slides (Office tab)"), symbol: "rectangle.on.rectangle", accessibilityID: "office.tab.slides")
                ], selection: $model.tab)
                .frame(maxWidth: OfficeLayout.listMaxWidth)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity)
                // Only behind the switch: a background reaching into the safe area hides the large title.
                .background(SenkoColor.paper, ignoresSafeAreaEdges: [])
                .accessibilityIdentifier("office.kind")
            }
    }

    @ViewBuilder private var list: some View {
        if model.tab == .slides && model.presentations.isEmpty {
            SenkoEmptyState(title: "No presentations yet", message: "Build slides for a talk or a class, or import a PowerPoint file.", symbol: "rectangle.on.rectangle") { // l10n-ok: SenkoEmptyState takes LocalizedStringKeys
                Button(action: newPresentation) { Label("New Presentation", systemImage: "plus") }
                    .buttonStyle(.senko(.primary))
                    .accessibilityIdentifier("office.empty.newPresentation")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(SenkoColor.paper.ignoresSafeArea())
        } else if model.tab == .sheets && model.spreadsheets.isEmpty {
            SenkoEmptyState(title: "No spreadsheets yet", message: "Keep budgets, lists and numbers in a spreadsheet.", symbol: "tablecells") { // l10n-ok: SenkoEmptyState takes LocalizedStringKeys
                Button(action: newSpreadsheet) { Label("New Spreadsheet", systemImage: "plus") }
                    .buttonStyle(.senko(.primary))
                    .accessibilityIdentifier("office.empty.newSpreadsheet")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(SenkoColor.paper.ignoresSafeArea())
        } else if model.tab == .docs && model.documents.isEmpty {
            SenkoEmptyState(title: "No documents yet", message: "Write letters, reports and notes. Senko can draft them with you.", symbol: "doc.text") { // l10n-ok: SenkoEmptyState takes LocalizedStringKeys
                Button { choosingTemplate = true } label: { Label("New Document", systemImage: "plus") }
                    .buttonStyle(.senko(.primary))
                    .accessibilityIdentifier("office.empty.new")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(SenkoColor.paper.ignoresSafeArea())
        } else {
            List {
                if model.tab == .slides {
                    ForEach(model.presentations) { project in
                        row(project)
                    }
                } else {
                    ForEach(model.rows, id: \.url) { document in
                        row(document)
                    }
                }
            }
            .listStyle(.plain)
            .senkoSettingsPage()
            // Plan ruling 7: at most 720 wide, centered on wide windows.
            .frame(maxWidth: OfficeLayout.listMaxWidth)
            .frame(maxWidth: .infinity)
            .background(SenkoColor.paper.ignoresSafeArea())
        }
    }

    private func row(_ document: DocSummary) -> some View {
        let sheet = DocumentStore.Kind.of(document.url) == .spreadsheets
        return HStack(spacing: 8) {
            Button { opened = DocumentRef(url: document.url) } label: {
            HStack(spacing: 12) {
                SuiteFileThumbnail(url: document.url, modified: document.modified, symbol: sheet ? "tablecells" : "doc.text")
                VStack(alignment: .leading, spacing: 2) {
                    Text(document.title)
                        .senkoType(.body, emphasis: true)
                        .foregroundStyle(SenkoColor.ink)
                        .lineLimit(2)
                    // Sheets rows name their type: "Data" can be a .csv and an .xlsx side by side.
                    HStack(spacing: 0) {
                        if sheet { Text(verbatim: document.url.pathExtension.uppercased() + " · ") }
                        Text(document.modified, format: .relative(presentation: .named))
                    }
                        .senkoType(.micro)
                        .foregroundStyle(SenkoColor.secondary)
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(sheet ? "office.sheet.\(document.url.lastPathComponent)" : "office.document.\(document.title)")
        Menu { actions(for: document) } label: { SenkoCircleLabel(symbol: "ellipsis") }
            .accessibilityLabel("More").accessibilityIdentifier("office.row.actions")
        }
        .frame(minHeight: 88)
        .listRowInsets(EdgeInsets(top: 0, leading: 18, bottom: 0, trailing: 18))
        .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
        .listRowSeparatorTint(SenkoColor.line)
        .listRowBackground(SenkoColor.paper)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) { if !model.blockedBecauseOpen(document.url) { deleting = document } } label: {
                Label("Delete", systemImage: "trash")
            }
                .accessibilityIdentifier("office.row.delete")
        }
        .contextMenu { actions(for: document) }
    }

    private func row(_ project: DeckProject) -> some View {
        HStack(spacing: 8) {
            Button { openedDeck = DeckRef(id: project.id) } label: {
            HStack(spacing: 12) {
                SuiteFileThumbnail(url: project.url, modified: project.modified, symbol: "rectangle.on.rectangle", deckID: project.id)
                VStack(alignment: .leading, spacing: 2) {
                    Text(project.title)
                        .senkoType(.body, emphasis: true)
                        .foregroundStyle(SenkoColor.ink)
                        .lineLimit(2)
                    Text(project.modified, format: .relative(presentation: .named))
                        .senkoType(.micro)
                        .foregroundStyle(SenkoColor.secondary)
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("office.presentation.\(project.title)")
        Menu { presentationActions(project) } label: { SenkoCircleLabel(symbol: "ellipsis") }.accessibilityLabel("More")
        }
        .frame(minHeight: 88)
        .listRowInsets(EdgeInsets(top: 0, leading: 18, bottom: 0, trailing: 18))
        .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
        .listRowSeparatorTint(SenkoColor.line)
        .listRowBackground(SenkoColor.paper)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) { deletingDeck = project } label: {
                Label("Delete", systemImage: "trash")
            }
        }
        .contextMenu { presentationActions(project) }
    }

    @ViewBuilder private func presentationActions(_ project: DeckProject) -> some View {
            Button { renamingDeck = project } label: { Label("Rename", systemImage: "pencil") }
            Button { Task { await model.duplicatePresentation(project) } } label: {
                Label("Duplicate", systemImage: "plus.square.on.square")
            }
            Button { sharing = DocumentRef(url: project.url) } label: {
                Label("Share", systemImage: "square.and.arrow.up")
            }
            Divider()
            Button(role: .destructive) { deletingDeck = project } label: { Label("Delete", systemImage: "trash") }
    }

    @ViewBuilder private func actions(for document: DocSummary) -> some View {
        Button { if !model.blockedBecauseOpen(document.url) { renaming = DocumentRef(url: document.url) } } label: {
            Label("Rename", systemImage: "pencil")
        }
        Button { model.duplicate(document) } label: { Label("Duplicate", systemImage: "plus.square.on.square") }
        Button { sharing = DocumentRef(url: document.url) } label: {
            Label("Share", systemImage: "square.and.arrow.up")
        }
        if DocumentStore.Kind.of(document.url) == .documents {
            Button {
                Task { if let url = await model.markdownExport(of: document) { sharing = DocumentRef(url: url) } }
            } label: { Label("Export as Markdown", systemImage: "text.document") }
        }
        Divider()
        Button(role: .destructive) { if !model.blockedBecauseOpen(document.url) { deleting = document } } label: {
            Label("Delete", systemImage: "trash")
        }
    }
}

/// Marks the Documents screen, so `senko-docs open` knows a document can still show while it is up: it
/// opens in Documents' own editor (`OfficeDocumentsView.inbox`, final review 12).
@MainActor
enum OfficeDocumentsMarker {
    private static let marks = NSHashTable<UIView>.weakObjects()

    /// Whether `controller` shows the Documents screen.
    static func shows(_ controller: UIViewController) -> Bool {
        guard let root = controller.viewIfLoaded else { return false }
        return marks.allObjects.contains { $0.window != nil && $0.isDescendant(of: root) }
    }

    struct Mark: UIViewRepresentable {
        func makeUIView(context: Context) -> UIView {
            let view = UIView()
            view.isUserInteractionEnabled = false
            view.isAccessibilityElement = false
            OfficeDocumentsMarker.marks.add(view)
            return view
        }

        func updateUIView(_ uiView: UIView, context: Context) {}
    }
}
