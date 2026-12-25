import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// One group chat: everyone's messages, the server's event lines, Senko's answers, and the composer.
struct PeopleChatScreen: View {
    let chatID: String
    let close: () -> Void
    @ObservedObject var store: PeopleChatStore

    @State private var draft = ""
    @State private var focused = false
    @State private var hasSelection = false
    @State private var scrollable = false
    @State private var atScrollBottom = true
    @State private var showingInvite = false
    @State private var showingPeople = false
    @State private var loadingEarlier = false
    @State private var sideRail = WindowMetrics.hasSideRail()
    /// The chat's own attachment holder: pictures and files picked for the next message, added, drawn and removed as
    /// in a Senko chat. Nothing else of it is used.
    @StateObject private var picked = AIChatViewModel()
    @State private var gridHeight: CGFloat = 0
    /// The regular chat's own picker state: its "Add attachment" sheet, then the camera, the library or Files.
    @State private var sheets = ChatPresentation()
    @State private var photos: [PhotosPickerItem] = []

    init(chatID: String, store: PeopleChatStore = .shared, close: @escaping () -> Void) {
        self.chatID = chatID
        self.store = store
        self.close = close
    }

    #if DEBUG
    private static var openedRequestedSheet = false
    #endif
    private var chat: PeopleChat? { store.chat(chatID) }
    private var messages: [PeopleChatMessage] { store.messages[chatID] ?? [] }
    private var waiting: [PeopleChatOutgoing] { store.outgoing[chatID] ?? [] }
    private var isEmpty: Bool { store.messages[chatID] != nil && messages.isEmpty && waiting.isEmpty }
    /// The rail's slot height and the gap under it, for the icons below the ✕.
    private var railStep: CGFloat {
        (WindowMetrics.keyWindow.map { WindowMetrics.sideRailSlot($0).height } ?? SenkoControl.hitArea) + SenkoSpace.s12
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: SenkoSpace.s0) {
                if store.messages[chatID] == nil {
                    SenkoSpinner().frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if isEmpty {
                    emptyState
                } else {
                    transcript
                }
                activityLine
                composer
            }
            .background(SenkoColor.paper)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) { titleButton }
            }
            .senkoSheetClose(accessibilityID: "People chat close", action: close)
            .tracksSideRail($sideRail)
            // With the side rail the bar holds only the title, which floats over the messages as a bubble: the bar
            // itself draws nothing, as in the regular chat.
            .modifier(PeopleChatFloatingTitleBar(floating: sideRail))
        }
        .tint(SenkoColor.ember).foregroundStyle(SenkoColor.ink)
        // Links and pictures in a group chat never resolve against the person's own private chat.
        .environment(\.chatSessionId, "people-chat-\(chatID)")
        .environment(\.chatLinksGated, ChatLinksGate { true })
        .task(id: chatID) {
            await store.show(chatID)
            #if DEBUG
            if ["people", "profile"].contains(PeopleChatLaunch.requestedScreen), !Self.openedRequestedSheet { Self.openedRequestedSheet = true; showingPeople = true }
            if PeopleChatLaunch.requestedScreen == "invite", !Self.openedRequestedSheet { Self.openedRequestedSheet = true; showingInvite = true }
            if PeopleChatLaunch.requestedScreen == "attach", !Self.openedRequestedSheet { Self.openedRequestedSheet = true; sheets.attachmentMenu = true }
            if PeopleChatLaunch.requestedScreen == "senko", !Self.openedRequestedSheet {
                Self.openedRequestedSheet = true
                store.send("@senko when should we leave on Saturday?", in: chatID)
            }
            #endif
        }
        .onDisappear { store.hide(chatID) }
        .onChange(of: draft) { _, text in store.typed(in: chatID, empty: text.isEmpty) }
        .onReceive(NotificationCenter.default.publisher(for: .dismissAllImmersivePresentations)) { _ in close() }
        // The native picker opens only after the sheet has gone, as in the regular chat.
        .sheet(isPresented: $sheets.attachmentMenu, onDismiss: { sheets.openPendingSource() }) {
            SenkoAttachmentSourceSheet { sheets.choose($0) }
        }
        .fullScreenCover(isPresented: $sheets.camera) {
            CameraPicker { picked.addImageAttachment($0) }.ignoresSafeArea()
        }
        .photosPicker(isPresented: $sheets.photoPicker, selection: $photos, maxSelectionCount: PeopleChatSenko.maxFiles,
                      matching: .any(of: [.images, .videos]))
        .onChange(of: photos) { _, items in
            guard !items.isEmpty else { return }
            picked.addPickedMedia(items)
            photos = []
        }
        .fileImporter(isPresented: $sheets.documentPicker, allowedContentTypes: EditorChatComposer.fileTypes,
                      allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { for url in urls { picked.addFileAttachment(from: url) } }
        }
        // After the change is in place: the holder publishes before it stores.
        .onReceive(picked.$attachments) { _ in Task { @MainActor in keepWithinLimits() } }
        .sheet(isPresented: $showingInvite) { PeopleChatInviteSheet(chatID: chatID, store: store) }
        .sheet(isPresented: $showingPeople) { PeopleChatPeopleSheet(chatID: chatID, store: store) }
        .accessibilityIdentifier("People chat screen")
    }

    private var title: Text {
        if let shown = chat?.shownTitle { Text(verbatim: shown) } else { Text("Group chat") }
    }

    /// The regular chat's title pill: the chat's name over a second line (there, the model; here, who is online). It
    /// opens the one sheet with everything about the chat: its people, the invitation, its name, the person's cat.
    private var titleButton: some View {
        Button { showingPeople = true } label: {
            VStack(spacing: SenkoSpace.s2) {
                HStack(spacing: SenkoSpace.s4) {
                    title.senkoType(.headline).lineLimit(1).truncationMode(.tail)
                    Image(systemName: "chevron.down").senkoIcon(SenkoIconSize.small).accessibilityHidden(true)
                }
                // Who is writing, or Senko at work for someone, shows here as it happens; otherwise who is online.
                Group {
                    if let line = Self.activityText(store.activity[chatID] ?? [:], chat: chat) { Text(verbatim: line) }
                    else if let online = chat?.othersOnline, online > 0 { Text("\(online) online") } else { Text("Group chat") }
                }
                .senkoType(.caption).foregroundStyle(SenkoColor.secondary).lineLimit(1)
                .accessibilityIdentifier("People chat online")
            }
            .foregroundStyle(SenkoColor.ink)
            .modifier(SenkoNavigationPicker(floating: sideRail))
        }
        .buttonStyle(.plain)
        .accessibilityHint(Text("People, invitation and settings"))
        .accessibilityIdentifier("People chat people")
    }

    private var emptyState: some View {
        SenkoEmptyState(title: "Invite people",
                        message: "Share a link that works for 24 hours. Up to 8 people can chat here, each with a cat name and picture just for this chat.",
                        symbol: "person.2") {
            Button { showingInvite = true } label: { Label("Invite people", systemImage: "square.and.arrow.up") }
                .buttonStyle(.senko(.primary, fullWidth: false))
        }
    }

    // MARK: Messages

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: SenkoSpace.s0) {
                    if !store.reachedStart.contains(chatID) {
                        Button {
                            guard !loadingEarlier else { return }
                            loadingEarlier = true
                            Task { await store.loadEarlier(chatID); loadingEarlier = false }
                        } label: { Label("Earlier messages", systemImage: "arrow.up") }
                            .buttonStyle(.senko(.secondary, size: .compact, fullWidth: false))
                            .senkoLoading(loadingEarlier)
                            .frame(maxWidth: .infinity).padding(.bottom, SenkoSpace.s12)
                    }
                    ForEach(Array(messages.enumerated()), id: \.element.id) { index, message in
                        PeopleChatMessageRow(message: message, chat: chat,
                                             startsRun: index == 0 || !Self.sameRun(messages[index - 1], message),
                                             store: store)
                            .id(message.id)
                    }
                    ForEach(waiting) { item in
                        PeopleChatOutgoingRow(item: item, names: chat?.members.map(\.name) ?? [],
                                              retry: { store.retry(item, in: chatID) },
                                              discard: { store.discard(item, in: chatID) })
                            .id(item.id.uuidString)
                    }
                    // What Senko is doing, in the flow of the chat: only this person sees it, since it can show their
                    // own files and commands.
                    if store.senkoWorking.contains(chatID) {
                        let grew = { withSenkoAnimation(.standard) { proxy.scrollTo(Self.bottom, anchor: .bottom) } }
                        if let run = store.senkoRun[chatID] {
                            PeopleChatSenkoRun(message: run.reply, model: run.model, grew: grew)
                        } else {
                            // Before the run has anything to show: the regular chat's working line.
                            PeopleChatSenkoRunCard { TypingIndicator() }.onAppear(perform: grew)
                        }
                    }
                    Color.clear.frame(height: SenkoSpace.s8).id(Self.bottom)
                }
                .padding(.horizontal, SenkoSpace.s16).padding(.top, SenkoSpace.s12)
                .frame(maxWidth: OfficeLayout.listMaxWidth)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .defaultScrollAnchor(.bottom)
            .onChange(of: messages.last?.id) { _, _ in withSenkoAnimation(.standard) { proxy.scrollTo(Self.bottom, anchor: .bottom) } }
            .onChange(of: waiting.count) { _, _ in withSenkoAnimation(.standard) { proxy.scrollTo(Self.bottom, anchor: .bottom) } }
        }
    }

    private static let bottom = "people-chat-bottom"

    /// Two messages in a row from one person read as one run: the name and picture show once.
    static func sameRun(_ earlier: PeopleChatMessage, _ later: PeopleChatMessage) -> Bool {
        earlier.known == .text && later.known == .text && earlier.sender == later.sender
    }

    /// Something only this person is told about their Senko request.
    @ViewBuilder private var activityLine: some View {
        if let notice = store.senkoNotice[chatID] {
            HStack(spacing: SenkoSpace.s8) {
                Text(verbatim: notice).senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                SenkoIconButton("xmark", label: "Dismiss") { store.senkoNotice[chatID] = nil }
            }
            .padding(.leading, SenkoSpace.s20).padding(.trailing, SenkoSpace.s8)
            .accessibilityIdentifier("People chat Senko notice")
        }
    }

    /// "Juniper Paws is typing…", or who Senko is working for: the second line of the title.

    static func activityText(_ states: [String: PeopleChatActivity], chat: PeopleChat?) -> String? {
        let named = states.compactMap { id, state in chat?.member(id).map { (name: $0.name, state: state) } }
            .sorted { $0.name < $1.name }
        if let asking = named.first(where: { $0.state == .senko }) {
            return AppLocalized("Senko is working for \(asking.name)…")
        }
        let typing = named.filter { $0.state == .typing }.map(\.name)
        switch typing.count {
        case 0: return nil
        case 1: return AppLocalized("\(typing[0]) is typing…")
        default: return AppLocalized("Several people are typing…")
        }
    }

    // MARK: Composer

    private var hasWords: Bool { !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    /// Words or a ready file, and nothing still being read from the library.
    private var canSend: Bool {
        !picked.hasLoadingAttachments && (hasWords || picked.attachments.contains { $0.loadState == .ready })
    }

    private static func mime(of file: InputAttachment) -> String {
        UTType(filenameExtension: file.cacheURL.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
    }

    private func send() {
        guard canSend else { return }
        let files = picked.attachments.filter { $0.loadState == .ready }.map { file in
            PeopleChatSenkoFile(name: file.fileName, mime: Self.mime(of: file), url: file.cacheURL)
        }
        // The store owns the copies from here; the holder only forgets them.
        store.send(draft, files: files, in: chatID)
        picked.clearAttachments()
        draft = ""
    }

    /// A message carries what the server takes: a few files, none too large. What is over is taken back out, and the
    /// person is told why.
    private func keepWithinLimits() {
        for (index, file) in picked.attachments.enumerated() {
            if index >= PeopleChatSenko.maxFiles {
                picked.removeAttachment(file)
                store.senkoNotice[chatID] = AppLocalized("A message can carry up to \(PeopleChatSenko.maxFiles) pictures or files.")
                return
            }
            guard file.loadState == .ready else { continue }
            // A picture is made smaller before it is sent, so its size now is not what goes up.
            if file.kind == .image, PeopleChatSenko.isSlimmedPicture(Self.mime(of: file)) { continue }
            let size = (try? file.cacheURL.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
            if size > PeopleChatSenko.maxFileBytes {
                picked.removeAttachment(file)
                let limit = ByteCountFormatter.string(fromByteCount: Int64(PeopleChatSenko.maxFileBytes), countStyle: .file)
                store.senkoNotice[chatID] = AppLocalized("\(file.fileName) is too large to send here. The limit is \(limit).")
                return
            }
        }
    }

    /// Starts the message with the mention, once.
    private func callSenko() {
        if !PeopleChatSenko.calls(draft) { draft = PeopleChatSenko.mention + " " + draft }
        focused = true
    }

    /// The picked pictures and files, as the chat's composer draws them.
    private var attachmentStrip: AnyView? {
        guard !picked.attachments.isEmpty || picked.loadingVideoCount > 0 else { return nil }
        return AnyView(ComposerAttachmentStrip(
            attachments: picked.attachments, loadingVideoCount: picked.loadingVideoCount, gridHeight: $gridHeight,
            onRemove: { picked.removeAttachment($0) },
            onMove: { from, to in withSenkoAnimation(.standard) { picked.moveAttachment(fromID: from, toID: to) } }
        ))
    }

    /// The chat composer's own parts: attachment tiles, the field, then + and Ask Senko, and send.
    private var composer: some View {
        ChatComposerBox(
            attachments: attachmentStrip,
            field: AnyView(
                PastableTextView(text: $draft, isFocused: $focused, hasSelection: $hasSelection,
                                 isScrollable: $scrollable, isAtScrollBottom: $atScrollBottom,
                                 placeholder: AppLocalized("Message everyone, or @senko…"),
                                 onPasteImage: { picked.addImageAttachment($0) },
                                 onPasteFile: { picked.addFileAttachment(from: $0) },
                                 accessibilityIdentifier: "People chat field",
                                 accessibilityLabel: AppLocalized("Message"))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, SenkoSpace.s16)
                    .padding(.top, ChatLayoutRules.fieldTopPadding(hasAttachments: !picked.attachments.isEmpty,
                                                                   loadingVideos: picked.loadingVideoCount))
                    .padding(.bottom, SenkoSpace.s10)),
            leading: AnyView(HStack(spacing: ComposerMetrics.rowSpacing) {
                // The regular chat's +: its "Add attachment" sheet (camera, photo library or a file).
                ComposerCircleButton(systemImage: "plus", label: Text("Add attachment"), id: "People chat attach") {
                    focused = false
                    sheets.pendingSource = nil
                    sheets.attachmentMenu = true
                }
                SenkoIconButton(label: Text("Ask Senko")) { callSenko() } glyph: {
                    SenkoMark.image(size: .large).foregroundStyle(SenkoColor.ember)
                }
                .accessibilityIdentifier("People chat ask Senko")
            }),
            // With nothing to send while Senko works, the button stops it, as the regular chat's does.
            trailing: AnyView(ComposerSendButton(state: store.senkoWorking.contains(chatID) && !canSend ? .stop : .send(enabled: canSend),
                                                 sendID: "People chat send", stopID: "People chat stop",
                                                 onSend: send, onStop: { store.stopSenko(in: chatID) })))
            .modifier(ComposerSurface())
            .frame(maxWidth: OfficeLayout.listMaxWidth)
            .padding(.horizontal, SenkoSpace.s12).padding(.bottom, SenkoSpace.s8)
    }
}

/// Hides the navigation bar's own background while its title floats as a bubble (the regular chat's
/// `NavBarStyleModifier` does the same for its bar).
private struct PeopleChatFloatingTitleBar: ViewModifier {
    let floating: Bool

    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            // The messages' own edge effect would draw the same band the bar's background does.
            content.toolbarBackgroundVisibility(floating ? .hidden : .visible, for: .navigationBar)
                .scrollEdgeEffectHidden(floating, for: .top)
        } else {
            content
        }
    }
}

/// The card a private Senko run sits in, in the flow of the messages.
struct PeopleChatSenkoRunCard<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: SenkoSpace.s8) {
            Label("Only you see this", systemImage: "lock").senkoType(.caption, emphasis: true)
                .foregroundStyle(SenkoColor.secondary)
            content
        }
        .padding(SenkoSpace.s12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .senkoCard()
        .padding(.top, SenkoSpace.s12)
    }
}

/// Senko at work for the person who asked, drawn as any Senko chat draws a reply in progress (its thinking, tool rows
/// and words). On their phone only: nothing of it is posted.
struct PeopleChatSenkoRun: View {
    @ObservedObject var message: ChatMessage
    /// The run's own chat model: the tool rows read it, as they do in a Senko chat.
    let model: AIChatViewModel
    /// The run grew: the list keeps its end in view.
    let grew: () -> Void
    @State private var detail: AssistantBlock?

    var body: some View {
        PeopleChatSenkoRunCard {
            ForEach(message.blocks) { block in
                AssistantBlockView(block: block, message: message, isActiveMessage: true, detailBlock: $detail)
            }
            // The regular chat's working line, under the same conditions as its reply in progress.
            if message.shouldShowTypingIndicator { TypingIndicator() }
        }
        .environmentObject(model)
        .environment(\.chatSessionId, model.sessionId)
        .accessibilityIdentifier("People chat Senko run")
        .onAppear(perform: grew)
        .onChange(of: message.blocks.count) { _, _ in grew() }
    }
}

/// The pictures and files a Senko answer carries, in its card. Each is read from the server once, by people in the
/// chat only. A picture opens large; a file opens in the app's own preview.
struct PeopleChatAnswerFiles: View {
    let chatID: String
    let files: [PeopleChatFile]
    let store: PeopleChatStore
    @State private var picture: URL?
    @State private var document: URL?

    var body: some View {
        VStack(alignment: .leading, spacing: SenkoSpace.s8) {
            ForEach(files.filter(\.isPicture)) { file in
                PeopleChatAnswerPicture(chatID: chatID, file: file, store: store) { picture = $0 }
            }
            ForEach(files.filter { !$0.isPicture }) { file in
                PeopleChatFileTile(file: file) {
                    Task { document = await store.localFile(chat: chatID, file: file) }
                }
            }
        }
        .fullScreenCover(item: $picture) { SenkoImageFilePreviewView(fileURL: $0) }
        .sheet(item: $document) { SenkoDocumentPreviewView(fileURL: $0) }
    }
}

/// One picture of an answer, drawn once it is on this phone.
struct PeopleChatAnswerPicture: View {
    let chatID: String
    let file: PeopleChatFile
    let store: PeopleChatStore
    let open: (URL) -> Void
    @State private var image: UIImage?
    @State private var url: URL?
    @State private var failed = false

    var body: some View {
        Group {
            if let image, let url {
                Button { open(url) } label: {
                    Image(uiImage: image).resizable().scaledToFit()
                        .frame(maxWidth: .infinity)
                        .clipShape(RoundedRectangle(cornerRadius: SenkoRadius.md, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(verbatim: file.name))
                .accessibilityIdentifier("People chat answer picture")
            } else if failed {
                // It could not be read: the tile tries again.
                PeopleChatFileTile(file: file) { Task { await load() } }
            } else {
                RoundedRectangle(cornerRadius: SenkoRadius.md, style: .continuous).fill(SenkoColor.surface)
                    .frame(maxWidth: .infinity).frame(height: SenkoSpace.s32 * 4)
            }
        }
        .task(id: file.id) { await load() }
    }

    private func load() async {
        failed = false
        guard let kept = await store.localFile(chat: chatID, file: file) else { failed = true; return }
        let drawn = await Task.detached(priority: .userInitiated) {
            (try? Data(contentsOf: kept)).flatMap { downsampleImageData($0) }
        }.value
        guard let drawn else { failed = true; return }
        url = kept
        image = drawn
    }
}

/// One file of an answer: what it is called and how large it is.
struct PeopleChatFileTile: View {
    let file: PeopleChatFile
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: SenkoSpace.s12) {
                Image(systemName: AttachmentFileIcon.symbol(forFileName: file.name)).senkoIcon(SenkoIconSize.inline)
                    .foregroundStyle(SenkoColor.secondary).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: SenkoSpace.s2) {
                    Text(verbatim: file.name).senkoType(.body, emphasis: true).foregroundStyle(SenkoColor.ink).lineLimit(1)
                    Text(verbatim: ByteCountFormatter.string(fromByteCount: Int64(file.size), countStyle: .file))
                        .senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(SenkoSpace.s12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .senkoCard()
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("People chat answer file")
    }
}

/// The pictures and files a person's message carries, as the regular chat draws a sent message's: its tiles, above
/// the words, with its gallery, player and preview. Pictures and videos are read from the server as the row shows;
/// any other file when it is opened.
struct PeopleChatSentFiles: View {
    let chatID: String
    let files: [PeopleChatFile]
    let store: PeopleChatStore
    var edge: AttachmentTileFlow.Edge = .trailing
    @State private var local: [String: URL] = [:]
    @State private var gallery: GalleryPresentation?
    @State private var video: URL?
    @State private var document: URL?

    static func kind(of file: PeopleChatFile) -> InputAttachment.Kind {
        file.isPicture ? .image : file.mime.hasPrefix("video/") ? .video : .document
    }

    private var tiles: [SentLocalAttachment] {
        files.map { SentLocalAttachment(id: "people-chat-file:\(chatID)/\($0.id)", fileName: $0.name,
                                        kind: Self.kind(of: $0), file: local[$0.id]) }
    }

    var body: some View {
        SentLocalAttachmentList(attachments: tiles, edge: edge) { tile in
            guard let file = files.first(where: { tile.id.hasSuffix("/\($0.id)") }) else { return }
            open(file)
        }
        .task(id: files.map(\.id)) {
            for file in files where Self.kind(of: file) != .document {
                if let kept = await store.localFile(chat: chatID, file: file) { local[file.id] = kept }
            }
        }
        .fullScreenCover(item: $gallery) { MessageImageGallery(items: $0.items, startIndex: $0.startIndex) }
        .fullScreenCover(item: $video) { SenkoVideoFullscreenPlayer(fileURL: $0) }
        .sheet(item: $document) { SenkoDocumentPreviewView(fileURL: $0) }
    }

    private func open(_ file: PeopleChatFile) {
        switch Self.kind(of: file) {
        case .image: openGallery(at: file)
        case .video: Task { video = await store.localFile(chat: chatID, file: file) }
        case .document: Task { document = await store.localFile(chat: chatID, file: file) }
        }
    }

    /// The gallery over this message's pictures, from the tapped one.
    private func openGallery(at file: PeopleChatFile) {
        let pictures = files.filter(\.isPicture)
        let chatID = chatID, store = store
        let items = pictures.map { picture in
            GalleryItem(id: "people-chat-file:\(chatID)/\(picture.id)", title: picture.name) {
                await Self.page(of: picture, chatID: chatID, store: store)
            }
        }
        gallery = GalleryPresentation(items: items, startIndex: pictures.firstIndex { $0.id == file.id } ?? 0)
    }

    /// One gallery page, at the size the regular chat's gallery draws.
    private static func page(of file: PeopleChatFile, chatID: String, store: PeopleChatStore) async -> UIImage? {
        let cacheKey = "gallery:people-chat-file:\(chatID)/\(file.id)"
        if let hit = NativeMediaImageCache.shared.image(for: cacheKey) { return hit }
        guard let kept = await store.localFile(chat: chatID, file: file) else { return nil }
        let image = await Task.detached(priority: .userInitiated) { () -> UIImage? in
            guard let data = try? Data(contentsOf: kept) else { return nil }
            return downsampleImageData(data, maxPixelSize: 2048)
        }.value
        if let image { NativeMediaImageCache.shared.set(image, for: cacheKey) }
        return image
    }
}

/// One stored message, drawn by its kind.
struct PeopleChatMessageRow: View {
    let message: PeopleChatMessage
    let chat: PeopleChat?
    /// The first of a run from one person: it carries the name and the picture.
    let startsRun: Bool
    /// Reads the files an answer carries. Nil: they are not drawn.
    var store: PeopleChatStore?

    private var sender: PeopleChatMember? { chat?.member(message.sender) }
    private var names: [String] { chat?.members.map(\.name) ?? [] }
    private var mine: Bool { sender?.isYou ?? false }

    var body: some View {
        switch message.known {
        case .event: event
        case .senko: senko
        case .text: mine ? AnyView(own) : AnyView(theirs)
        // A kind this version does not know (a newer app's): nothing of it is shown.
        case nil: EmptyView()
        }
    }

    private var event: some View {
        Text(verbatim: message.text).senkoType(.caption).foregroundStyle(SenkoColor.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity).padding(.vertical, SenkoSpace.s8)
    }

    /// The pictures and files a person's message carries, above its words as in the regular chat.
    @ViewBuilder private func carried(_ edge: AttachmentTileFlow.Edge) -> some View {
        if let store, let chat, let files = message.files, !files.isEmpty {
            PeopleChatSentFiles(chatID: chat.id, files: files, store: store, edge: edge)
        }
    }

    private var own: some View {
        VStack(alignment: .trailing, spacing: UserAttachmentTileMetrics.vStackSpacing) {
            carried(.trailing)
            // A message of pictures or files only has no words to draw.
            if !message.text.isEmpty {
                PeopleChatBubbleText(text: message.text, fill: ChatColors.userBubble, names: names)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(Text("You: \(message.text)"))
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.leading, SenkoSpace.s32 + SenkoSpace.s16)
        .padding(.top, startsRun ? SenkoSpace.s12 : SenkoSpace.s4)
    }

    private var theirs: some View {
        HStack(alignment: .top, spacing: SenkoSpace.s8) {
            Group {
                if startsRun, let sender { PeopleCatPicture(cat: sender.cat, size: .message, online: sender.isOnline) }
                else { Color.clear.frame(width: PeopleCatPicture.Size.message.points, height: SenkoSpace.s0) }
            }
            VStack(alignment: .leading, spacing: SenkoSpace.s4) {
                if startsRun {
                    Text(verbatim: sender?.name ?? AppLocalized("Someone who left"))
                        .senkoType(.caption, emphasis: true).foregroundStyle(SenkoColor.secondary)
                }
                VStack(alignment: .leading, spacing: UserAttachmentTileMetrics.vStackSpacing) {
                    carried(.leading)
                    if !message.text.isEmpty { PeopleChatBubbleText(text: message.text, fill: SenkoColor.surface, names: names) }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.trailing, SenkoSpace.s32)
        .padding(.top, startsRun ? SenkoSpace.s12 : SenkoSpace.s4)
        // The files stay their own buttons.
        .accessibilityElement(children: message.files?.isEmpty == false ? .contain : .combine)
    }

    /// The answer's text with its emphasis, code and links, and nothing that loads: this text came from another
    /// person's phone, so a picture in it (which would be fetched from an address they chose) stays as written.
    static func answer(_ text: String) -> AttributedString {
        let bulleted = text.split(separator: "\n", omittingEmptySubsequences: false).map { line -> String in
            let trimmed = line.drop(while: { $0 == " " })
            return trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") ? "•  " + trimmed.dropFirst(2) : String(line)
        }.joined(separator: "\n")
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        guard var answer = try? AttributedString(markdown: bulleted, options: options) else { return AttributedString(text) }
        for run in answer.runs where run.imageURL != nil { answer[run.range].imageURL = nil }
        return answer
    }

    /// Senko's answer, posted by the phone of the person who asked: its text, and the cards that only draw what is
    /// written in them (`PeopleChatSenko.cardLanguages`). Pictures stay as their words.
    private var senko: some View {
        VStack(alignment: .leading, spacing: SenkoSpace.s8) {
            HStack(spacing: SenkoSpace.s8) {
                SenkoMark.image(size: .inline).foregroundStyle(SenkoColor.ember).accessibilityHidden(true)
                Text("Senko").senkoType(.caption, emphasis: true).foregroundStyle(SenkoColor.ink)
                if let sender {
                    Text("asked by \(sender.name)").senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                }
            }
            // The chat's own answer text, with the cards an answer may carry to other phones.
            SelectableMarkdownView(markdown: PeopleChatSenko.shareable(message.text, cards: PeopleChatSenko.knownCards))
                .fixedSize(horizontal: false, vertical: true)
                // Another person's phone wrote this: only web links open.
                .environment(\.openURL, OpenURLAction { url in
                    ["http", "https"].contains(url.scheme?.lowercased() ?? "") ? .systemAction : .discarded
                })
            if let store, let chat, let files = message.files, !files.isEmpty {
                PeopleChatAnswerFiles(chatID: chat.id, files: files, store: store)
            }
        }
        .padding(SenkoSpace.s14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .senkoCard(accent: true)
        .padding(.top, SenkoSpace.s12)
    }
}

/// A person's words in a bubble, on the text's own reading side. The shape, padding and outline are the
/// regular chat's message bubble (`UserMessageRow`), so the two read as one app.
struct PeopleChatBubbleText: View {
    let text: String
    let fill: Color
    /// The chat's people: "@" and one of their names, or "@senko", is drawn in bold.
    var names: [String] = []

    /// The words as written, with who is called in bold. Nothing else in them is read as formatting.
    private var words: AttributedString {
        var words = AttributedString(text)
        for mention in PeopleChatSenko.mentions(in: text, names: names) {
            guard let from = AttributedString.Index(mention.lowerBound, within: words),
                  let to = AttributedString.Index(mention.upperBound, within: words) else { continue }
            words[from..<to].inlinePresentationIntent = .stronglyEmphasized
        }
        return words
    }

    @ObservedObject private var fontSettings = FontSettings.shared

    var body: some View {
        // style: exception (Chat content: message rows)
        let shape = RoundedRectangle(cornerRadius: 18, style: .circular)
        Text(words)
            // The regular chat's message size, with the person's text size setting.
            // style: exception (Chat content: message rows)
            .font(.system(size: fontSettings.scaledMessage(16.5)))
            .foregroundStyle(ChatColors.primaryText)
            .readsInOwnDirection(text)
            .padding(.horizontal, SenkoSpace.s14).padding(.vertical, SenkoSpace.s10)
            .background(shape.fill(fill))
            // style: exception (Chat content: message rows)
            .overlay { shape.strokeBorder(ChatColors.toolBorder, lineWidth: 1).allowsHitTesting(false) }
            .contentShape(.contextMenuPreview, shape)
            // The regular chat's long press: copy the message.
            .contextMenu {
                Button { UIPasteboard.general.string = text } label: { Label(AppLocalized("Copy"), systemImage: "doc.on.doc") }
            } preview: {
                MessageContextMenuPreview(text: text)
            }
    }
}

/// A message on its way, or one that did not get through.
struct PeopleChatOutgoingRow: View {
    let item: PeopleChatOutgoing
    var names: [String] = []
    let retry: () -> Void
    let discard: () -> Void

    /// The message's files as the composer's own kind, each with the same identity every time the row is drawn.
    private var waiting: [InputAttachment] {
        item.files.enumerated().map { index, file in
            var id = item.id.uuid
            id.15 &+= UInt8(truncatingIfNeeded: index + 1)
            let kind = PeopleChatSentFiles.kind(of: PeopleChatFile(id: "", name: file.name, mime: file.mime, size: 0))
            return InputAttachment(id: UUID(uuid: id), fileName: file.name, cacheURL: file.url, kind: kind)
        }
    }

    var body: some View {
        VStack(alignment: .trailing, spacing: UserAttachmentTileMetrics.vStackSpacing) {
            // What it carries, as the regular chat draws a message still waiting to go.
            if !item.files.isEmpty { QueuedAttachmentPreview(attachments: waiting) }
            if !item.text.isEmpty {
                PeopleChatBubbleText(text: item.text, fill: ChatColors.userBubble, names: names)
                    .opacity(item.failed ? 1 : SenkoOpacity.disabled)
            }
            if item.failed {
                HStack(spacing: SenkoSpace.s8) {
                    Text("Not sent").senkoType(.caption).foregroundStyle(SenkoColor.error)
                    Button(action: retry) { Label("Try again", systemImage: "arrow.clockwise") }
                        .buttonStyle(.senko(.secondary, size: .compact, fullWidth: false))
                    Button(action: discard) { Label("Delete", systemImage: "trash") }
                        .buttonStyle(.senko(.secondary, size: .compact, fullWidth: false))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.leading, SenkoSpace.s32 + SenkoSpace.s16)
        .padding(.top, SenkoSpace.s4)
    }
}
