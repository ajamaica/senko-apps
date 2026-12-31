import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

private let presentLogger = AppLogger(category: "SenkoURL")

// The chat screen's presentations, grouped in the order AIChatView attaches
// them (the order is kept: it decides which modifier wraps which).

// MARK: - Prompts: subscription, title, sync, provider import, VM alerts

struct ChatPromptsModifier: ViewModifier {
    @ObservedObject var vm: AIChatViewModel
    @Binding var sheets: ChatPresentation
    let toast: String?
    let onTitleSaved: (ChatSession, String, String?) -> Void
    let onForcePull: () -> Void
    let importProvider: (String) -> String?
    let onNewChat: () -> Void
    /// The sync note this modifier is showing, if any.
    @State private var syncNote: SenkoPassingNote.ID?

    func body(content: Content) -> some View {
        content
            .onReceive(NotificationCenter.default.publisher(for: .senkoAllowanceReached)) { _ in
                sheets.subscriptionPlans = true
            }
            .sheet(isPresented: $sheets.subscriptionPlans) { SenkoSubscriptionSheet(allowanceReached: true) }
            .sheet(item: $sheets.titleEditSession) { session in
                SessionEditSheet(session: session) { title, category in
                    onTitleSaved(session, title, category)
                    sheets.titleEditSession = nil
                }
            }
            .alert(AppLocalized("Force Pull Messages"), isPresented: $sheets.forcePullConfirm) {
                Button(AppLocalized("Pull from iCloud"), role: .destructive, action: onForcePull)
                Button(AppLocalized("Cancel"), role: .cancel) {}
            } message: {
                Text(AppLocalized("This will delete all local messages for this chat and re-download them from iCloud. Local changes that haven't synced yet will be lost. Continue?"))
            }
            // A shared or opened provider export: import it, or attach it.
            .modifier(ProviderImportPromptModifier(pending: $sheets.providerImport, result: $sheets.providerImportResult,
                                                   onImport: importProvider,
                                                   onAttach: { vm.addFileAttachment(from: $0) }))
            // The sync note: a passing note held while the text is set (the chat clears it 4 s after the outcome). Only
            // the note this code showed is taken away, so a newer note (a copy, a table) stays.
            .task(id: toast) {
                if let toast {
                    syncNote = SenkoPassingNote.show(toast, systemImage: "icloud.and.arrow.down", duration: nil)
                } else if let shown = syncNote {
                    SenkoPassingNote.dismiss(shown)
                    syncNote = nil
                }
            }
            .onDisappear {
                if let shown = syncNote { SenkoPassingNote.dismiss(shown) }
                syncNote = nil
            }
            // The floating downloads button's panel; a finished row opens
            // the file browser at the file in the session workspace.
            .sheet(isPresented: $sheets.downloadsPanel) {
                BrowserDownloadPanelSheet(sessionId: vm.sessionId ?? "") { filename in
                    sheets.downloadsPanel = false
                    sheets.locateDownload = DownloadLocateTarget(filename: filename)
                }
            }
            // Full screen, as Home's Files: a sheet stops short of the top, and on Duo the chat behind showed as a strip there.
            .fullScreenCover(item: $sheets.locateDownload) { target in
                if let sid = vm.sessionId {
                    NavigationStack {
                        FileBrowserView(rootPath: AIChatViewModel.senkoWorkspacePersistentDir(for: sid),
                                        rootLabel: "/var/senko/workspace", highlightFileName: target.filename)
                    }
                }
            }
            .alert("Enhanced Cache", isPresented: $sheets.enhancedCacheAlert) {
                Button("Enable") {
                    UserDefaults.standard.set(true, forKey: "enhancedCacheConfirmed")
                    vm.enhancedCacheEnabled = true
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Enhanced cache extends the cache TTL from 5 minutes to 1 hour. Cache writes cost more (2x vs 1.25x base price), but cache reads remain cheap (0.1x). Recommended for long coding sessions where request gaps may exceed 5 minutes.")
            }
            .modifier(ChatContextPromptAlert(vm: vm))
            // New Chat from the menu while a task runs stops it first.
            .alert(AppLocalized("Task Running"), isPresented: $sheets.newChatStopConfirm) {
                Button(AppLocalized("Stop & New Chat"), role: .destructive) {
                    vm.cancel()
                    onNewChat()
                }
                Button(AppLocalized("Cancel"), role: .cancel) {}
            } message: {
                Text(AppLocalized("A task is running in this chat. Starting a new chat will stop it."))
            }
            .alert(AppLocalized("Clear Chat"), isPresented: $sheets.clearChatConfirm) {
                Button(AppLocalized("Clear"), role: .destructive) { vm.clearChat() }
                Button(AppLocalized("Cancel"), role: .cancel) {}
            } message: {
                Text(AppLocalized("All messages in this session will be permanently deleted."))
            }
            // "/clear" asks through the VM; the menu and the command share this alert.
            .onChange(of: vm.clearChatConfirmRequested) { requested in
                guard requested else { return }
                sheets.clearChatConfirm = true
                vm.clearChatConfirmRequested = false
            }
            .alert(AppLocalized("Compact Above"), isPresented: Binding(
                get: { sheets.compactAboveMessage != nil },
                set: { if !$0 { sheets.compactAboveMessage = nil } }
            )) {
                Button(AppLocalized("Compact"), role: .destructive) {
                    if let id = sheets.compactAboveMessage { Task { await vm.compactBefore(id) } }
                }
                Button(AppLocalized("Cancel"), role: .cancel) {}
            } message: {
                Text(AppLocalized("Messages above this point will be compacted into a summary. This cannot be undone."))
            }
    }
}

// MARK: - Context prompts

/// The alert a send near the context limit raises (`contextAllowsSend` parks the message and sets the flag):
/// compact first. The chat screen and the editor's Ask Senko panel both present it.
struct ChatContextPromptAlert: ViewModifier {
    /// Observed here, so the flag presents the alert whatever the host re-renders.
    @ObservedObject var vm: AIChatViewModel

    func body(content: Content) -> some View {
        content
            .alert(AppLocalized("Context Near Capacity"), isPresented: Binding(get: { vm.showCompactBeforeSendPrompt }, set: { vm.showCompactBeforeSendPrompt = $0 })) {
                Button(AppLocalized("Compact & Send")) { vm.compactAndSend() }
                // Compact now and from now on ("autoCompactOnThreshold").
                Button(AppLocalized("Compact & Enable Auto-Compact")) {
                    vm.autoCompactEnabled = true
                    vm.compactAndSend()
                }
                Button(AppLocalized("Cancel"), role: .cancel) { vm.cancelCompactBeforeSend() }
            } message: {
                Text(AppLocalized("Conversation context is nearly full. Compact the history to free up space before sending. Enabling auto-compact will do this automatically from now on."))
            }
    }
}

// MARK: - Resources: links, previews, galleries, listeners

struct ChatResourcesModifier: ViewModifier {
    let vm: AIChatViewModel
    @Binding var previews: ChatPreviews
    @Binding var inputFocused: Bool
    /// Opens a tapped link (preview, route or nothing).
    let openLink: (URL) -> OpenURLAction.Result
    let onMarkdownImage: (Notification) -> Void
    let openRichBlockURL: (URL) -> Void
    let openInChatBrowser: (URL) -> Bool
    let chatBrowserOpen: Bool
    let dismissCovers: () -> Void
    let routeBrokerURL: (SenkoOpenURLBroker.Offer) -> Void

    /// Opens the full browser 0.4 s after its preview sheet has gone.
    private func expand(_ url: URL, local: Bool) {
        previews.fullBrowserIsLocal = local
        if local { previews.html = nil } else { previews.web = nil }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { previews.fullBrowser = url }
    }

    func body(content: Content) -> some View {
        content
            .offloadPermissionDialog()
            .environment(\.openSenkoURL, SenkoURLAction { openLink($0) })
            .environment(\.openImageGallery, OpenImageGalleryAction { previews.gallery = $0 })
            .fullScreenCover(item: $previews.image) { SenkoImageFilePreviewView(fileURL: $0) }
            .alert(AppLocalized("File Not Found"),
                   isPresented: Binding(get: { previews.missingFileName != nil },
                                        set: { if !$0 { previews.missingFileName = nil } }),
                   presenting: previews.missingFileName) { _ in
                Button(AppLocalized("OK"), role: .cancel) { previews.missingFileName = nil }
            } message: { name in
                Text(AppLocalized("\(name) is unavailable. It may have been deleted or not yet synced from iCloud."))
            }
            // A record's private copy goes when its preview closes, not on a timer.
            .onChange(of: previews.shownFiles) { old, new in
                SenkoOpenRecord.discardCopies(Set(old).subtracting(new))
            }
            .alert(AppLocalized("Can't Open This File"), isPresented: $previews.cannotOpenFile) {
                Button(AppLocalized("OK"), role: .cancel) { previews.cannotOpenFile = false }
            } message: {
                Text(AppLocalized("Senko couldn't open this file."))
            }
            .fullScreenCover(item: $previews.gallery) { MessageImageGallery(items: $0.items, startIndex: $0.startIndex) }
            .onReceive(NotificationCenter.default.publisher(for: MarkdownImageTapRouter.tappedNotification), perform: onMarkdownImage)
            .modifier(RichBlockActionBinding(vm: vm, browserOpen: chatBrowserOpen, openURL: openRichBlockURL,
                                             openInBrowser: openInChatBrowser))
            .modifier(DismissImmersiveCoversListener(onDismiss: dismissCovers))
            // Filled programmatically (e.g. a /skill tap): bring the keyboard up.
            .onReceive(vm.requestComposerFocusSignal) { inputFocused = true }
            .modifier(ChatInputAppendListener(vm: vm, inputFocused: $inputFocused))
            .modifier(RerunFromToolBlockListener(vm: vm))
            .fullScreenCover(item: $previews.video) { SenkoVideoFullscreenPlayer(fileURL: $0) }
            .sheet(item: $previews.audio) { url in
                SenkoAudioPreviewView(fileURL: url)
                    .presentationDetents([.large])
                    .presentationDragIndicator(.hidden)
            }
            .sheet(item: $previews.text) { SenkoTextPreviewView(fileURL: $0) }
            .sheet(item: $previews.markdown) { SenkoMarkdownPreviewView(fileURL: $0) }
            .sheet(item: $previews.document) { SenkoDocumentPreviewView(fileURL: $0) }
            .sheet(item: $previews.share) { SenkoShareSheet(url: $0) }
            .sheet(item: $previews.web) { url in
                previews.webPreview(url, browserPool: vm.browserTabPool, onExpand: { _ in expand(url, local: false) })
            }
            // A shell tool printing a SenkoOpenURL marker (senko-open):
            // web pages preview here unless the tool sheet or the terminal
            // is on top (they present it themselves); senko:// resources go
            // through the link handler. dropFirst skips @Published's replay.
            .onReceive(SenkoOpenURLBroker.shared.$pendingOffer.dropFirst().compactMap { $0 }, perform: routeBrokerURL)
            .sheet(item: $previews.html) { url in
                previews.htmlPreview(url, onExpand: { _ in expand(url, local: true) })
            }
            .fullScreenCover(item: $previews.fullBrowser) { url in
                let local = previews.fullBrowserIsLocal
                SenkoSafariView(url: url, localFile: local, privateData: !local && previews.webFromRecord, onCollapse: {
                    previews.fullBrowser = nil
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                        if local { previews.html = url } else { previews.web = url }
                    }
                })
            }
    }
}

// MARK: - Tools: files, browser, model, session panels, terminal, attachments

struct ChatToolSheetsModifier: ViewModifier {
    @ObservedObject var vm: AIChatViewModel
    @Binding var sheets: ChatPresentation
    @Binding var selectedPhotos: [PhotosPickerItem]
    let onMoveDraft: (String) -> Void
    let onPhotosPicked: ([PhotosPickerItem]) -> Void
    #if targetEnvironment(macCatalyst)
    @Environment(\.openWindow) private var openWindow
    #endif

    func body(content: Content) -> some View {
        content
            #if targetEnvironment(macCatalyst)
            .onChange(of: sheets.fileBrowser) { _, open in
                guard open else { return }
                sheets.fileBrowser = false
                let root = RuntimeBrowserFiles.root(chat: vm.sessionId)
                openWindow(value: SenkoAppWindowRoute.files(
                    rootPath: root.path,
                    initialPath: root.appendingPathComponent("var/senko").path,
                    rootLabel: "/",
                    chatId: vm.sessionId
                ))
            }
            .onChange(of: sheets.terminal) { _, open in
                guard open else { return }
                let command = sheets.terminalCommand
                sheets.terminal = false
                sheets.terminalCommand = nil
                if let sid = vm.sessionId {
                    MacAppWindowBridge.shared.registerTerminalMount(sessionId: sid) { [weak vm] in
                        vm?.mountSenko(for: sid)
                    }
                }
                openWindow(value: SenkoAppWindowRoute.terminal(keptId: nil, sessionId: vm.sessionId, initCommand: command))
            }
            .onChange(of: sheets.browser) { _, open in
                guard open else { return }
                sheets.browser = false
                let sid = vm.sessionId ?? "draft-\(ObjectIdentifier(vm).hashValue)"
                MacAppWindowBridge.shared.registerChatBrowser(
                    sessionId: sid,
                    pool: vm.browserTabPool,
                    askTarget: BrowserAskModel.Target.forChat(vm),
                    onTakeover: { [weak vm] in vm?.browserTakeoverActive = true },
                    onTakeoverDone: { [weak vm] in vm?.resumeFromBrowserTakeover() }
                )
                openWindow(value: SenkoAppWindowRoute.chatBrowser(sessionId: sid))
            }
            #else
            // Full screen, as Home's Files: a sheet stops short of the top, and on Duo the chat behind showed as a strip there.
            .fullScreenCover(isPresented: $sheets.fileBrowser) {
                NavigationStack {
                    // The chat's own folders are only there when the runtime opens for this chat.
                    let root = RuntimeBrowserFiles.root(chat: vm.sessionId)
                    FileBrowserView(rootPath: root, initialPath: root.appendingPathComponent("var/senko"), rootLabel: "/")
                }
            }
            // Closing it hands the browser back after "Take control" or a card's "Pay in browser".
            .sheet(isPresented: $sheets.browser, onDismiss: { vm.resumeFromBrowserTakeover() }) {
                // Ask Senko here lends the browser's tools to this chat (tools-only, spec 2026-11-25 §4.1). Not from an
                // editor's panel: that chat is already the editor's.
                BrowserSheetView(pool: vm.browserTabPool, isAgentBusy: vm.browserTabPool.isAgentBrowsing,
                                 askTarget: BrowserAskModel.Target.forChat(vm), onTakeover: { vm.browserTakeoverActive = true })
            }
            #endif
            .sheet(isPresented: $sheets.modelPicker) {
                NavigationStack {
                    SessionModelPicker(sessionId: vm.sessionId) { await vm.ensureSessionReturningId() }
                }
                .presentationDetents([.large])
            }
            .sheet(isPresented: $sheets.tokenUsage) {
                TokenUsageSheet(vm: vm)
                    .presentationDetents([.fraction(0.8), .large])
            }
            .sheet(item: $sheets.screenshot) { ChatScreenshotPreviewSheet(image: $0.image) }
            // The real id (nil for a draft) plus a way to create the session,
            // so a toggle before the first message binds to the session the
            // chat will persist under.
            .sheet(isPresented: $sheets.sessionSkills) {
                SessionSkillsView(sessionId: vm.sessionId) { await vm.ensureSessionReturningId() }
            }
            .sheet(isPresented: $sheets.sessionMCPs) {
                SessionMCPsView(sessionId: vm.sessionId) { await vm.ensureSessionReturningId() }
            }
            .sheet(isPresented: $sheets.sessionMemory) { SessionMemoryView(vm: vm) }
            .sheet(isPresented: $sheets.moveDraft) { MoveToSessionSheet(currentSessionId: vm.sessionId, onSelect: onMoveDraft) }
            #if !targetEnvironment(macCatalyst)
            .fullScreenCover(isPresented: $sheets.terminal) {
                sheets.terminalCommand = nil
            } content: {
                NavigationStack {
                    LinuxTerminalView(sessionId: vm.sessionId, showCloseButton: true, initCommand: sheets.terminalCommand)
                        .onAppear {
                            if let sid = vm.sessionId {
                                presentLogger.info("🔍MOUNT Terminal onAppear — re-mounting senko for session \(sid)")
                                vm.mountSenko(for: sid)
                            } else {
                                presentLogger.info("🔍MOUNT Terminal onAppear — no sessionId, skipping mount")
                            }
                        }
                }
            }
            #endif
            .fullScreenCover(isPresented: $sheets.camera, onDismiss: {
                presentLogger.info("[QuickAction] fullScreenCover(camera) onDismiss showCamera=\(sheets.camera)")
            }) {
                // Type-erased: the camera cover's tree inline once pushed the
                // body's mangled type past the runtime decoder's recursion
                // limit on cold launch (SIGSEGV via the quick-action path).
                AnyView(
                    CameraPicker { image in
                        presentLogger.info("[QuickAction] CameraPicker onCapture size=\(Int(image.size.width))x\(Int(image.size.height))")
                        vm.addImageAttachment(image)
                    }
                    .ignoresSafeArea()
                    .onAppear {
                        presentLogger.info("[QuickAction] fullScreenCover(camera) content onAppear — notifying workflow")
                        QuickActionWorkflow.shared.markCoverPresented()
                    }
                )
            }
            // The native picker opens only after this sheet has gone.
            .sheet(isPresented: $sheets.attachmentMenu, onDismiss: { sheets.openPendingSource() }) {
                AnyView(SenkoAttachmentSourceSheet { sheets.choose($0) })
            }
            .photosPicker(isPresented: $sheets.photoPicker, selection: $selectedPhotos,
                          maxSelectionCount: 50, matching: .any(of: [.images, .videos]))
            .onChange(of: selectedPhotos, perform: onPhotosPicked)
            .fileImporter(isPresented: $sheets.documentPicker,
                          allowedContentTypes: [.image, .pdf, .plainText, .json, .sourceCode, .presentation, .spreadsheet, .data],
                          allowsMultipleSelection: true) { result in
                switch result {
                case .success(let urls):
                    for url in urls { vm.addFileAttachment(from: url) }
                case .failure(let error):
                    presentLogger.error("File import failed: \(error.localizedDescription)")
                }
            }
    }
}
