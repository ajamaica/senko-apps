import SwiftUI

/// Where this window's Senko Docs screens are (final review 1 and 12): Documents (Home › Office) and an
/// editor opened from a chat link, a card or `senko-docs open`. One per window (scene), so closing Documents
/// in one iPad window leaves another window's Documents, and the editor on it, alone.
struct OfficePresentation: Equatable {
    /// Home › Office.
    var showingDocuments = false
    /// The editor over the window's content, opened while Documents was closed.
    var document: URL?
    /// A document for Documents to open in its own editor: Documents was up when it came, and a second
    /// full-screen cover can't show beside it.
    var documentsInbox: URL?

    /// A link, a card or `senko-docs open` asks for `url`.
    mutating func open(_ url: URL) {
        if showingDocuments { documentsInbox = url } else { document = url }
    }

    /// Documents closed; a document still waiting for it opens over the window's content instead.
    mutating func documentsClosed() {
        showingDocuments = false
        if let url = documentsInbox {
            documentsInbox = nil
            document = url
        }
    }
}

/// A document in the Senko Docs editor, or a spreadsheet in the Sheets screen, by its extension.
struct OfficeFileScreen: View {
    let url: URL
    let onClose: () -> Void

    var body: some View {
        if DocumentStore.Kind.of(url) == .spreadsheets {
            SheetsScreen(url: url, onClose: onClose)
        } else {
            OfficeDocumentScreen(url: url, onClose: onClose)
        }
    }
}

extension EnvironmentValues {
    /// Shows this window's Documents screen (Home › Office). Set by OfficeDocumentPresenter.
    @Entry var showOfficeDocuments: @MainActor @Sendable () -> Void = {}
}

/// Shows `DeepLinkCoordinator.pendingOfficeDocument` in the Senko Docs editor, full screen, and
/// clears it when the editor closes. Chat links, ```document cards and `senko-docs open` set it.
/// Also this window's Documents screen, which `\.showOfficeDocuments` opens.
struct OfficeDocumentPresenter: ViewModifier {
    @ObservedObject private var deepLink = DeepLinkCoordinator.shared
    @Environment(\.senkoWindow) private var window
    @Environment(\.openWindow) private var openWindow
    @State private var presentation = OfficePresentation()
    /// Nothing is presented while App Lock is on; it shows once after unlock (R5b fix round 2).
    @State private var gate = OfficePresentationGate()
    #if DEBUG
    /// UI tests pass `-officeTestChatMarkdown <markdown>`: a chat-free sheet renders it, so a
    /// test can tap a card without a model.
    @State private var testMarkdown: TestMarkdown?
    @State private var testMarkdownShown = false

    private struct TestMarkdown: Identifiable {
        let text: String
        var id: String { text }
    }
    #endif

    /// "Open in Senko": the import, then the editor (both after unlock while App Lock is on).
    private func importOpened(_ request: OfficeOpenWith.Request) {
        Task { @MainActor in
            if deepLink.pendingOfficeImport == request { deepLink.pendingOfficeImport = nil }
            // Progress over whatever shows, if the import takes a moment; a failure as an alert on
            // top of everything (fix round 1, M1).
            let done = OfficeOpenWithFeedback.progress(request.url.lastPathComponent)
            let app = OfficeApp.of(request.url)
            if app == .slides {
                // A preview's "Open in Slides": the Slides presenter shows the project (and holds it while locked).
                let result = await OfficeOpenWith.importPresentation(request)
                done()
                if let id = result.id {
                    NotificationCenter.default.post(.senkoDecksOpen(id, from: request.origin))
                } else {
                    OfficeOpenWithFeedback.failure(result.problem ?? AppLocalized("Senko couldn't open this file."),
                                                   title: AppLocalized("Can't Open This File"))
                }
                return
            }
            let result = await OfficeOpenWith.importFile(request)
            done()
            if let url = result.url {
                #if targetEnvironment(macCatalyst)
                gate.run("document") { openWindow(value: SenkoAppWindowRoute.officeDocument(url: url)) }
                #else
                gate.run("document") { presentation.open(url) }
                #endif
            } else if app == .docs {
                OfficeOpenWithFeedback.failure(result.problem ?? AppLocalized("Senko couldn't open this file."),
                                               title: AppLocalized("Can't Open This File"))
            } else {
                OfficeOpenWithFeedback.failure(result.problem ?? AppLocalized("Senko couldn't open this spreadsheet."))
            }
        }
    }

    func body(content: Content) -> some View {
        content
            // Permission prompts (senko-docs asks at dispatch) show over the editor and the terminal too.
            .onAppear { OffloadPermissionWindow.shared.install() }
            // Every assignment, also of the same URL again after a cover that couldn't show.
            .onReceive(deepLink.$pendingOfficeDocument) { url in
                guard let url, deepLink.claim(.document, for: window) else { return }
                #if DEBUG
                // One presentation at a time: the test sheet goes first, and its dismissal shows the editor.
                if testMarkdown != nil {
                    testMarkdown = nil
                    return
                }
                #endif
                #if targetEnvironment(macCatalyst)
                gate.run("document") { openWindow(value: SenkoAppWindowRoute.officeDocument(url: url)) }
                #else
                gate.run("document") { presentation.open(url) }
                #endif
            }
            // R5: a spreadsheet opened from another app ("Open in Senko"): imported, then shown.
            .onReceive(deepLink.$pendingOfficeImport) { request in
                guard let request, window?.isTarget(origin: request.origin) ?? true, OfficeOpenWith.claim(request) else { return }
                gate.run("import \(request.id)") { importOpened(request) }
            }
            // App Lock went off: what was held shows now, once. The published value lands after this
            // sink, so it waits for the next turn of the main actor.
            .onReceive(SessionLockStore.shared.$appIsLocked) { locked in
                guard !locked else { return }
                Task { @MainActor in gate.unlocked() }
            }
            .fullScreenCover(item: $presentation.document, onDismiss: { deepLink.pendingOfficeDocument = nil }) { url in
                OfficeFileScreen(url: url) { presentation.document = nil }
                    .siriOnScreen(SenkoSiriOnScreen.officeEntity(for: url), title: url.deletingPathExtension().lastPathComponent)
            }
            // Home › Office, presented here rather than by the Home view: on an iPad a rotation swaps
            // ContentView's split and stack layouts (and their Home views), which closed it and the editor.
            // This window's own state, not the shared coordinator's (final review 1).
            .background {
                Color.clear.fullScreenCover(isPresented: $presentation.showingDocuments,
                                            onDismiss: { presentation.documentsClosed() }) {
                    OfficeDocumentsView(inbox: $presentation.documentsInbox) { deepLink.pendingOfficeDocument = nil }
                }
            }
            .environment(\.showOfficeDocuments) {
                #if targetEnvironment(macCatalyst)
                gate.run("documents") { openWindow(value: SenkoAppWindowRoute.office) }
                #else
                gate.run("documents") { presentation.showingDocuments = true }
                #endif
            }
            #if DEBUG
            .sheet(item: $testMarkdown, onDismiss: {
                if let url = deepLink.pendingOfficeDocument { gate.run("document") { presentation.open(url) } }
            }) { item in
                ScrollView {
                    SelectableMarkdownView(markdown: item.text)
                        .frame(maxWidth: .infinity, minHeight: 240, alignment: .topLeading)
                        .padding(16)
                }
                .accessibilityIdentifier("office.test.chatMarkdown")
            }
            .onAppear {
                let arguments = ProcessInfo.processInfo.arguments
                guard !testMarkdownShown, let flag = arguments.firstIndex(of: "-officeTestChatMarkdown"),
                      flag + 1 < arguments.count else { return }
                testMarkdownShown = true
                // XCUIApplication drops what follows a line break in an argument, so `\n` stands for one.
                testMarkdown = TestMarkdown(text: arguments[flag + 1].replacingOccurrences(of: "\\n", with: "\n"))
            }
            // UI tests pass `-uiTestShowDocument <name>`: a few seconds after launch, the agent's
            // `senko-docs open` asks for that Documents file (R5b fix round 2: while locked it waits).
            .task {
                let arguments = ProcessInfo.processInfo.arguments
                guard let flag = arguments.firstIndex(of: "-uiTestShowDocument"), flag + 1 < arguments.count else { return }
                try? await Task.sleep(for: .seconds(3))
                _ = DocsOffloadBridge.show(OfficeEnvironment.documentsURL.appendingPathComponent(arguments[flag + 1]))
            }
            #endif
    }
}
