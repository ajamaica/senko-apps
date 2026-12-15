import Combine
import SwiftUI
import QuickLook

struct SenkoImageFilePreviewView: View {
    let fileURL: URL
    @Environment(\.dismiss) private var dismiss
    @State private var image: UIImage?
    @State private var sideRail = WindowMetrics.hasSideRail()
    var body: some View {
        ZStack(alignment: .topLeading) {
            // style: exception (Camera and media overlays: the image preview's black backdrop)
            Color.black.ignoresSafeArea()
            if let image { ImagePreviewView(image: image) }
            else {
                // While the image loads, its ✕ sits in iPhone Duo's side rail when that shows, like the loaded
                // preview's (see ImagePreviewView).
                // style: exception (Camera and media overlays: a white spinner on the black backdrop)
                ProgressView().tint(.white).frame(maxWidth: .infinity, maxHeight: .infinity)
                    .sideRailActions(sideRail) {
                        Button { dismiss() } label: { Image(systemName: "xmark").sideRailCircle() }
                            .buttonStyle(.plain).accessibilityLabel(Text(AppLocalized("Close")))
                    }
                if !sideRail {
                    Button { dismiss() } label: {
                        // style: exception (Camera and media overlays: the preview's white close over the black backdrop)
                        Image(systemName: "xmark").font(.system(size: SenkoControl.Circle.glyph)).foregroundStyle(.white)
                            // style: exception (Camera and media overlays: the close's light circle over the black backdrop)
                            .frame(width: SenkoControl.Circle.diameter, height: SenkoControl.Circle.diameter).background(.white.opacity(0.15), in: Circle())
                            .frame(width: SenkoControl.hitArea, height: SenkoControl.hitArea).contentShape(Rectangle())
                            .accessibilityLabel(Text(AppLocalized("Close")))
                    }.padding()
                }
            }
        }
        .tracksSideRail($sideRail)
        .task(id: fileURL) {
            let url = fileURL
            let decoded = await Task.detached(priority: .userInitiated) { () -> UIImage? in
                guard let data = try? Data(contentsOf: url) else { return nil }
                return UIImage(data: data)
            }.value
            if !Task.isCancelled { image = decoded }
        }
    }
}

/// The preview's title: the file name, or its whole path while toggled on.
struct PreviewTitleToggle: View {
    let fileURL: URL
    @Binding var showFullPath: Bool
    var body: some View {
        Button { showFullPath.toggle() } label: {
            Text(verbatim: showFullPath ? fileURL.path : fileURL.lastPathComponent)
                .senkoType(.headline)
                .foregroundStyle(ChatColors.primaryText)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .buttonStyle(.plain)
    }
}

/// "Open in Docs / Sheets / Slides" in a preview's More menu, for a file one of Senko's editors takes
/// (a `.csv`, a Word document outside Documents, a PowerPoint file); nothing for any other file.
/// The preview closes first: the editor is a cover over the chat's window.
// style: exception (System alerts, menus and lists: a row inside the preview's system More menu)
struct PreviewOpenInAppButton: View {
    let fileURL: URL
    let close: () -> Void
    @Environment(\.chatSessionId) private var chatSessionId
    var body: some View {
        if let app = OfficeApp.of(fileURL) {
            Button {
                let session = chatSessionId
                close()
                OfficeOpenWith.open(fileURL, from: session, afterDismissal: true)
            } label: { Label(app.openTitle, systemImage: "arrow.up.forward.app") }
        }
    }
}

struct WideSheetSizingModifier: ViewModifier {
    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 18.0, *) { content.presentationSizing(.page) }
        else { content }
    }
}

private func previewContentKey(_ url: URL) -> String {
    guard let stamp = chatFileFingerprint(url) else { return url.absoluteString }
    return url.absoluteString + "|" + stamp
}

struct SenkoTextPreviewView: View {
    let fileURL: URL
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var loading = true
    @State private var share = false
    @State private var fullPath = false
    var body: some View {
        NavigationStack {
            ZStack {
                ChatColors.secondaryBg.ignoresSafeArea()
                if loading { SenkoSpinner() }
                else { ChatFileTextView(text: text) }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .principal) { PreviewTitleToggle(fileURL: fileURL, showFullPath: $fullPath) } }
            .previewDetailBar(onClose: { dismiss() }) {
                Menu {
                    Button { PrintHelper.printText(text, jobName: fileURL.lastPathComponent) }
                        label: { Label(AppLocalized("Print"), systemImage: "printer") }.disabled(text.isEmpty)
                    Button { share = true } label: { Label(AppLocalized("Share"), systemImage: "square.and.arrow.up") }
                    PreviewOpenInAppButton(fileURL: fileURL) { dismiss() }
                } label: { PreviewMoreIcon() }
            }
        }
        .sheet(isPresented: $share) { SenkoShareSheet(url: fileURL) }
        .task(id: previewContentKey(fileURL)) {
            let url = fileURL
            let value = await Task.detached(priority: .userInitiated) {
                guard let bytes = try? Data(contentsOf: url) else { return "Unable to read file." }
                return String(data: bytes, encoding: .utf8) ?? String(data: bytes, encoding: .ascii) ?? "Unable to decode file content."
            }.value
            guard !Task.isCancelled else { return }
            text = value; loading = false
        }
    }
}

private struct ChatFileTextView: UIViewRepresentable {
    let text: String
    func makeUIView(context: Context) -> UITextView {
        let view = UITextView(usingTextLayoutManager: true)
        view.isEditable = false
        view.isSelectable = true
        view.backgroundColor = .clear
        // style: exception (Document and canvas content: a text file's own text, monospaced as written)
        view.font = .monospacedSystemFont(ofSize: UIFont.preferredFont(forTextStyle: .caption1).pointSize, weight: .regular)
        view.textContainerInset = UIEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        view.dataDetectorTypes = []
        return view
    }
    func updateUIView(_ view: UITextView, context: Context) {
        if view.text != text { view.text = text }
    }
}

struct SenkoMarkdownPreviewView: View {
    let fileURL: URL
    @Environment(\.dismiss) private var dismiss
    @State private var markdown = ""
    @State private var loading = true
    @State private var share = false
    @State private var fullPath = false
    var body: some View {
        NavigationStack {
            ZStack {
                ChatColors.background.ignoresSafeArea()
                if loading { SenkoSpinner() }
                else { PaginatedMarkdownView(markdown: markdown) }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .principal) { PreviewTitleToggle(fileURL: fileURL, showFullPath: $fullPath) } }
            .previewDetailBar(onClose: { dismiss() }) {
                Menu {
                    Button { PrintHelper.printText(markdown, jobName: fileURL.lastPathComponent) }
                        label: { Label(AppLocalized("Print"), systemImage: "printer") }.disabled(markdown.isEmpty)
                    Button { share = true } label: { Label(AppLocalized("Share"), systemImage: "square.and.arrow.up") }
                    Button {
                        VoiceOutputPlayer.shared.stopAll()
                        VoiceOutputPlayer.shared.enqueueSegmented(markdown, sessionId: VoiceOutputPlayer.manualOwnerId)
                    } label: { Label(AppLocalized("Read Aloud"), systemImage: "speaker.wave.2") }.disabled(markdown.isEmpty)
                } label: { PreviewMoreIcon() }
            }
        }
        .sheet(isPresented: $share) { SenkoShareSheet(url: fileURL) }
        .modifier(WideSheetSizingModifier())
        .task(id: previewContentKey(fileURL)) {
            let url = fileURL
            let value = await Task.detached(priority: .userInitiated) {
                (try? String(contentsOf: url, encoding: .utf8)) ?? "Unable to read file."
            }.value
            guard !Task.isCancelled else { return }
            markdown = value; loading = false
        }
    }
}

struct SenkoHTMLPreviewView: View {
    let fileURL: URL
    var onExpand: ((WebViewHolder) -> Void)?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.chatSessionId) private var chatSessionId
    @StateObject private var holder: WebViewHolder
    @State private var share = false
    @State private var addToHome = false
    @State private var desktop = false
    @State private var fullPath = false
    /// Made when the sheet appears, once the chat it belongs to is known.
    @State private var publish: PublishFromPreview?
    /// The folder `publish` was made for, so moving between pages of one app keeps its state.
    @State private var publishedFolder: URL?

    /// The chat or terminal whose record opened it: the bar notes pages its records asked for that were not opened.
    let recordScope: String?
    @ObservedObject private var broker = SenkoOpenURLBroker.shared

    init(fileURL: URL, onExpand: ((WebViewHolder) -> Void)? = nil, recordScope: String? = nil) {
        self.fileURL = fileURL; self.onExpand = onExpand; self.recordScope = recordScope
        _holder = StateObject(wrappedValue: WebViewHolder(url: fileURL, localFile: true))
    }
    private var title: String { holder.pageTitle.isEmpty ? fileURL.lastPathComponent : holder.pageTitle }

    /// The name the title shows when tapped: the page's place in the chat
    /// (`workspace/site/index.html`), never a path on this device; a file outside
    /// the chat's folders shows its own name only.
    static func chatRelativeName(_ file: URL) -> String {
        guard let address = SenkoWebResource.address(of: file), let host = address.host else { return file.lastPathComponent }
        return host + address.path
    }

    /// Publishing follows the page on screen. A link inside the app can lead to another folder, or
    /// out to the web; Publish and Update must then mean that page's folder, or nothing at all, and
    /// never the folder the preview happened to open with.
    /// The file Publish follows for the page shown: a file URL, or nil (a web page).
    static func publishTarget(_ shown: String) -> URL? {
        guard let url = URL(string: shown), url.isFileURL else { return nil }
        return url
    }

    private func retargetPublish(to shown: String) {
        guard !shown.isEmpty, publish?.state != .working else { return }
        guard let url = Self.publishTarget(shown) else { publish = nil; publishedFolder = nil; return }
        let folder = url.standardizedFileURL.deletingLastPathComponent()
        guard folder != publishedFolder else { return }
        publishedFolder = folder
        publish = PublishFromPreview(fileURL: url, chat: chatSessionId ?? AIChatViewModel.activeSessionId)
    }

    /// Fires each time the current publish stops working (done, failed or cancelled).
    private var publishFinished: AnyPublisher<Void, Never> {
        guard let publish else { return Empty().eraseToAnyPublisher() }
        return publish.$state.removeDuplicates().filter { $0 != .working }.map { _ in () }.eraseToAnyPublisher()
    }

    var body: some View {
        NavigationStack {
            ReusableWebView(webView: holder.webView)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .principal) {
                        Button { fullPath.toggle() } label: {
                            Text(verbatim: fullPath ? Self.chatRelativeName(fileURL) : title).senkoType(.headline).foregroundStyle(ChatColors.primaryText)
                                .lineLimit(1).truncationMode(.middle)
                        }.buttonStyle(.plain)
                    }
                }
                .previewDetailBar(onClose: { dismiss() }) {
                    SenkoArtifactPinButton(url: fileURL, title: title, webView: holder.webView)
                    WebPreviewMoreMenu(url: fileURL, holder: holder, allowOpenInSafari: false,
                        desktopMode: $desktop, showShareSheet: $share,
                        onExpand: onExpand.map { action in { action(holder) } },
                        onAddToHomeScreen: { addToHome = true }, publish: publish)
                }
                .safeAreaInset(edge: .top, spacing: 0) {
                    PreviewBarNotes(blockedHost: holder.blockedHost, droppedPages: broker.droppedPageCount(recordScope))
                }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if let publish { PublishResultBar(model: publish) }
                }
        }
        .openInBrowserFlow($holder.browserRequest, onCancel: { holder.promptCancelled() })
        .onAppear {
            holder.startIfNeeded()
            if publish == nil {
                publishedFolder = fileURL.standardizedFileURL.deletingLastPathComponent()
                publish = PublishFromPreview(fileURL: fileURL, chat: chatSessionId ?? AIChatViewModel.activeSessionId)
            }
        }
        // The page's real file: a chat page is shown from its senko:// address.
        .onChange(of: holder.currentURL) { _, _ in retargetPublish(to: holder.currentPage) }
        // A publish that was running while the page changed kept its folder until it finished.
        // When it does, catch up with the page that is on screen now.
        .onReceive(publishFinished) { retargetPublish(to: holder.currentPage) }
        .sheet(isPresented: $share) { SenkoShareSheet(url: fileURL) }
        .sheet(isPresented: $addToHome) { WebAppAddToHomeSheet(htmlURL: fileURL, sourceSessionId: chatSessionId ?? AIChatViewModel.activeSessionId) }
        .presentationDetents([.large]).presentationDragIndicator(.hidden)
        .modifier(WideSheetSizingModifier())
    }
}

/// A document (PDF, Word, …) from a chat card: Quick Look under the same header as the
/// other previews, so it always has a close button.
struct SenkoDocumentPreviewView: View {
    let fileURL: URL
    @Environment(\.dismiss) private var dismiss
    @State private var share = false
    @State private var fullPath = false
    var body: some View {
        NavigationStack {
            SenkoQuickLookContent(fileURL: fileURL)
                .ignoresSafeArea(edges: .bottom)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .principal) { PreviewTitleToggle(fileURL: fileURL, showFullPath: $fullPath) } }
                .previewDetailBar(onClose: { dismiss() }) {
                    Menu {
                        Button { share = true } label: { Label(AppLocalized("Share"), systemImage: "square.and.arrow.up") }
                        PreviewOpenInAppButton(fileURL: fileURL) { dismiss() }
                    } label: { PreviewMoreIcon() }
                }
        }
        .accessibilityIdentifier("chat.documentPreview")
        .sheet(isPresented: $share) { SenkoShareSheet(url: fileURL) }
    }
}

private struct SenkoQuickLookContent: UIViewControllerRepresentable {
    let fileURL: URL
    func makeCoordinator() -> SenkoDocumentPreviewView.Coordinator { .init(fileURL: fileURL) }
    func makeUIViewController(context: Context) -> QLPreviewController {
        let preview = QLPreviewController()
        preview.dataSource = context.coordinator
        context.coordinator.lastFingerprint = context.coordinator.currentFingerprint()
        return preview
    }
    func updateUIViewController(_ controller: QLPreviewController, context: Context) {
        let stamp = context.coordinator.currentFingerprint()
        guard stamp != context.coordinator.lastFingerprint else { return }
        context.coordinator.lastFingerprint = stamp
        controller.reloadData()
    }
}

extension SenkoDocumentPreviewView {
    /// The Quick Look data source; it also notices when the file changes on disk.
    class Coordinator: NSObject, QLPreviewControllerDataSource {
        let fileURL: URL
        var lastFingerprint = ""
        init(fileURL: URL) { self.fileURL = fileURL }
        func currentFingerprint() -> String {
            var state = stat()
            guard stat(fileURL.path, &state) == 0 else { return fileURL.absoluteString }
            return "\(state.st_size)|\(state.st_mtimespec.tv_sec).\(state.st_mtimespec.tv_nsec)"
        }
        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem { fileURL as NSURL }
    }
}

private func previewCloseButton(_ action: @escaping () -> Void) -> some View {
    Button(action: action) { SenkoCircleLabel(symbol: "xmark") }.buttonStyle(.plain).accessibilityLabel(Text(AppLocalized("Close")))
}

/// The ⋯ of a preview sheet's More menu: a bare glyph in the bar, the rail's icon circle on iPhone Duo's outer display.
struct PreviewMoreIcon: View {
    @Environment(\.isInSideRail) private var inSideRail
    var body: some View {
        Group {
            if inSideRail { SenkoCircleLabel(symbol: "ellipsis") }
            else { Image(systemName: "ellipsis.circle") }
        }
        .accessibilityLabel(Text(AppLocalized("More")))
    }
}

extension View {
    /// The bar of a chat preview sheet: a Close circle leading and `trailing` actions trailing. On iPhone Duo's outer
    /// display every one of them moves into the side rail instead (see `sideRailActions`), where the system would
    /// otherwise move only the trailing group and leave Close in the bar.
    func previewDetailBar<Trailing: View>(onClose: @escaping () -> Void, @ViewBuilder trailing: () -> Trailing) -> some View {
        modifier(PreviewDetailBar(onClose: onClose, trailing: trailing()))
    }
}

private struct PreviewDetailBar<Trailing: View>: ViewModifier {
    let onClose: () -> Void
    let trailing: Trailing
    @State private var sideRail = WindowMetrics.hasSideRail()

    func body(content: Content) -> some View {
        content
            .toolbar {
                if !sideRail {
                    ToolbarItem(placement: .topBarLeading) { previewCloseButton(onClose) }.sharedBackgroundVisibility(.hidden)
                    ToolbarItemGroup(placement: .topBarTrailing) { trailing }
                }
            }
            .sideRailActions(sideRail) {
                previewCloseButton(onClose)
                trailing
            }
            .tracksSideRail($sideRail)
    }
}
