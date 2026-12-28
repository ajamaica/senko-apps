import QuickLook
import SwiftUI
import UniformTypeIdentifiers
import WebKit

/// How a file is shown (§8.7), chosen by the lowercased extension of the link-resolved file.
enum FilePreviewKind: Equatable {
    case markdown, html, text, quickLook, info

    static let markdownExtensions: Set<String> = ["md", "markdown", "mdown", "mkd"]
    static let htmlExtensions: Set<String> = ["html", "htm", "xhtml"]
    static let textExtensions: Set<String> = [
        "txt", "log", "json", "xml", "yaml", "yml", "toml", "ini", "conf", "cfg", "sh", "bash", "zsh", "fish", "py", "rb",
        "js", "mjs", "cjs", "ts", "tsx", "jsx", "swift", "c", "cc", "cpp", "cxx", "h", "hh", "hpp", "m", "mm", "go", "rs",
        "java", "kt", "kts", "gradle", "groovy", "scala", "clj", "php", "pl", "lua", "r", "sql", "css", "scss", "less",
        "vue", "svelte", "dart", "ex", "exs", "erl", "hs", "ml", "fs", "fsx", "csv", "tsv", "env", "dockerfile",
        "makefile", "mk", "cmake", "patch", "diff",
    ]
    /// Extensionless names shown as text (compared lowercased).
    static let textNames: Set<String> = [
        "dockerfile", "makefile", "readme", "license", "licence", "changelog", "authors", "copying", "notice", "todo",
    ]

    static func defaultCanQuickLook(_ url: URL) -> Bool {
        #if targetEnvironment(macCatalyst)
        guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
        let supported: [UTType] = [.pdf, .image, .audiovisualContent, .rtf, .rtfd, .spreadsheet, .presentation, .usd, .usdz]
        return supported.contains { type.conforms(to: $0) }
        #else
        return QLPreviewController.canPreview(url as NSURL)
        #endif
    }

    static func resolve(_ url: URL, isDirectory: Bool,
                        canQuickLook: (URL) -> Bool = FilePreviewKind.defaultCanQuickLook) -> FilePreviewKind {
        guard !isDirectory else { return .info }
        let resolved = url.resolvingSymlinksInPath()
        let ext = resolved.pathExtension.lowercased()
        if markdownExtensions.contains(ext) { return .markdown }
        if htmlExtensions.contains(ext) { return .html }
        if textExtensions.contains(ext) { return .text }
        if ext.isEmpty, textNames.contains(resolved.lastPathComponent.lowercased()) { return .text }
        return canQuickLook(resolved) ? .quickLook : .info
    }
}

enum FilePreviewText {
    /// Plain text previews read at most this much.
    static let textLimit = 2 << 20

    /// Reads up to `limit` bytes (nil = whole file) as UTF-8, else Latin-1. A cut through a UTF-8
    /// sequence at the limit does not demote the whole preview to Latin-1.
    static func read(_ url: URL, limit: Int?) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let data = try (limit.map { try handle.read(upToCount: $0) } ?? handle.readToEnd()) ?? Data()
        return decode(data, truncated: limit.map { data.count >= $0 } ?? false)
    }

    static func decode(_ data: Data, truncated: Bool) -> String {
        if let text = String(data: data, encoding: .utf8) { return text }
        if truncated {
            for drop in 1...3 where data.count > drop {
                if let text = String(data: data.dropLast(drop), encoding: .utf8) { return text }
            }
        }
        return String(data: data, encoding: .isoLatin1) ?? ""
    }
}

/// The preview sheet for a staged (host) copy of a file.
struct FilePreviewSheet: View {
    let item: FileItem
    let displayPath: String
    /// "Open in Docs / Sheets / Slides", for a file one of Senko's editors takes; the presenter closes the sheet.
    var openInApp: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @State private var kind: FilePreviewKind?
    @State private var text: String?
    @State private var failure: String?
    @State private var showSource = false
    /// A website the HTML page's tapped link tried to go to, to confirm before it opens in the browser.
    @State private var browserRequest: URL?
    /// The host of a website the page tried to go to by itself: a note, not a prompt.
    @State private var blockedHost: String?
    @State private var leaving = LeavingPageGate()

    var body: some View {
        NavigationStack {
            content
                .navigationTitle(item.name)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .principal) {
                        if kind == .html {
                            SenkoPreviewTitle(local: item.name)
                        } else {
                            Text(verbatim: item.name).senkoType(.headline).lineLimit(1).truncationMode(.middle)
                        }
                    }
                }
                .previewDetailBar(onClose: { dismiss() }) {
                    if let openInApp, !item.isDirectory, let app = OfficeApp.of(item.url.resolvingSymlinksInPath()) {
                        Button(action: openInApp) { SenkoCircleLabel(symbol: "arrow.up.forward.app") }
                            .buttonStyle(.senkoCircle)
                            .accessibilityLabel(Text(verbatim: app.openTitle))
                            .accessibilityIdentifier("files.preview.openInApp")
                    }
                    if kind == .markdown, failure == nil {
                        Button { showSource.toggle() } label: {
                            SenkoCircleLabel(symbol: showSource ? "doc.richtext" : "chevron.left.forwardslash.chevron.right")
                        }
                        .buttonStyle(.senkoCircle)
                        .accessibilityLabel(showSource ? Text("Show formatted") : Text("Show source"))
                    }
                }
        }
        .task(id: item.url) { await load() }
        .openInBrowserFlow($browserRequest, onCancel: { leaving.cancelled(now: ProcessInfo.processInfo.systemUptime) })
    }

    @ViewBuilder private var content: some View {
        if let failure {
            SenkoSectionEmpty(title: Text("Couldn't read this file"), systemImage: "exclamationmark.triangle",
                              message: Text(verbatim: failure))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            switch kind {
            case nil: SenkoSpinner().frame(maxWidth: .infinity, maxHeight: .infinity)
            case .markdown?:
                if showSource {
                    // Markdown source reads left to right; a plain text file (below) follows the app.
                    MonospacedTextView(text: text ?? "").keepsLeftToRight()
                } else {
                    ScrollView {
                        SelectableMarkdownView(markdown: text ?? "").padding(16)
                    }
                }
            case .text?: MonospacedTextView(text: text ?? "")
            case .html?:
                LocalHTMLView(fileURL: file) { url, tapped in
                    switch leaving.route(url, tapped: tapped, now: ProcessInfo.processInfo.systemUptime) {
                    case .ask(let url): browserRequest = url
                    case .note(let host): blockedHost = host
                    }
                }
                .ignoresSafeArea(edges: .bottom)
                .safeAreaInset(edge: .top, spacing: 0) { PreviewBarNotes(blockedHost: blockedHost) }
            case .quickLook?: QuickLookView(url: file).ignoresSafeArea(edges: .bottom)
            case .info?: FileInfoList(item: item, displayPath: displayPath)
            }
        }
    }

    /// The file behind a link. Viewers need it: a web view only reads inside its folder.
    private var file: URL { item.url.resolvingSymlinksInPath() }

    private func load() async {
        let resolved = FilePreviewKind.resolve(item.url, isDirectory: item.isDirectory)
        let url = item.url
        do {
            switch resolved {
            case .markdown:
                text = try await FileBrowserViewModel.offMain { try FilePreviewText.read(url, limit: nil) }
            case .text:
                text = try await FileBrowserViewModel.offMain { try FilePreviewText.read(url, limit: FilePreviewText.textLimit) }
            default: break
            }
        } catch {
            guard !Task.isCancelled else { return }
            failure = error.localizedDescription
        }
        guard !Task.isCancelled else { return }
        kind = resolved
    }
}

/// Read-only, selectable monospaced text that scales with Dynamic Type.
private struct MonospacedTextView: UIViewRepresentable {
    let text: String

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.isEditable = false
        view.isSelectable = true
        view.alwaysBounceVertical = true
        view.adjustsFontForContentSizeCategory = true
        view.font = UIFontMetrics(forTextStyle: .body)
            // style: exception (Document and canvas content: a text file's own text, monospaced as written)
            .scaledFont(for: .monospacedSystemFont(ofSize: 13, weight: .regular))
        view.textContainerInset = UIEdgeInsets(top: 16, left: 12, bottom: 16, right: 12)
        view.backgroundColor = .clear
        view.dataDetectorTypes = []
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        if view.text != text { view.text = text }
    }
}

/// A local HTML file with JavaScript, read access to its folder, and Senko's `senko:` scheme.
private struct LocalHTMLView: UIViewRepresentable {
    let fileURL: URL
    let onLeave: (URL, Bool) -> Void

    func makeCoordinator() -> LocalPageNavigationDelegate {
        LocalPageNavigationDelegate(grant: SenkoWebResource.address(of: fileURL) == nil ? fileURL.deletingLastPathComponent() : nil)
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = PreviewDataStore.store(forPageAt: fileURL)
        configuration.setURLSchemeHandler(SenkoURLSchemeHandler(sessionID: SenkoWebResource.owningChat(of: fileURL)),
                                          forURLScheme: "senko")
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        // A chat page sees no location API (`PrivatePageGuard.locationScript`).
        configuration.userContentController.addUserScript(PrivatePageGuard.locationScript)
        let view = WKWebView(frame: .zero, configuration: configuration)
        context.coordinator.onLeave = onLeave
        context.coordinator.taps.attach(to: view)
        view.navigationDelegate = context.coordinator
        if let address = SenkoWebResource.address(of: fileURL) { view.load(URLRequest(url: address)) }
        else { view.loadFileURL(fileURL, allowingReadAccessTo: fileURL.deletingLastPathComponent()) }
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {}
}

/// The system previewer for one file.
private struct QuickLookView: UIViewControllerRepresentable {
    let url: URL

    func makeCoordinator() -> Source { Source(url: url) }

    func makeUIViewController(context: Context) -> QLPreviewController {
        let controller = QLPreviewController()
        controller.dataSource = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: QLPreviewController, context: Context) {
        guard context.coordinator.url != url else { return }
        context.coordinator.url = url
        controller.reloadData()
    }

    final class Source: NSObject, QLPreviewControllerDataSource {
        var url: URL
        init(url: URL) { self.url = url }
        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> any QLPreviewItem {
            url as NSURL
        }
    }
}

/// "Preview not available" plus the file's facts.
private struct FileInfoList: View {
    let item: FileItem
    let displayPath: String
    @State private var created: Date?

    var body: some View {
        List {
            Section {
                VStack(spacing: 12) {
                    Image(systemName: item.iconName).senkoIcon(SenkoIconSize.display).foregroundStyle(SenkoColor.ember)
                        .accessibilityHidden(true)
                    Text("Preview not available").senkoType(.headline)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 12)
            }
            Section {
                row("Name", item.name)
                if !item.isDirectory { row("Size", ByteCountFormatter.string(fromByteCount: item.size, countStyle: .file)) }
                row("Type", item.isDirectory ? AppLocalized("Folder") : (item.fileExtension.isEmpty ? "—" : item.fileExtension.uppercased()))
                if let created { row("Created", created.formatted(date: .abbreviated, time: .shortened)) }
                if let modified = item.modified { row("Modified", modified.formatted(date: .abbreviated, time: .shortened)) }
                row("Path", displayPath)
            }
        }
        .senkoSettingsPage()
        .task {
            let url = item.url.resolvingSymlinksInPath()
            created = try? await FileBrowserViewModel.offMain { try url.resourceValues(forKeys: [.creationDateKey]).creationDate }
        }
    }

    private func row(_ title: LocalizedStringKey, _ value: String) -> some View {
        LabeledContent(title) {
            Text(value).textSelection(.enabled).multilineTextAlignment(.trailing)
        }
        .frame(minHeight: 48)
        .accessibilityElement(children: .combine)
    }
}
