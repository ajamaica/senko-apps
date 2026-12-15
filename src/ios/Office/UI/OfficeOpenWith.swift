import Foundation
import UIKit

/// The Senko editor that takes a file, by its extension: what a file preview's "Open in …" offers.
enum OfficeApp: Equatable {
    case docs, sheets, slides

    /// What Documents › Slides imports (OfficeDocumentsModel.presentationExtensions).
    static let presentationExtensions: Set<String> = ["pptx", "potx", "ppsx", "deckcraft"]

    static func of(_ url: URL) -> OfficeApp? {
        guard url.isFileURL else { return nil }
        if presentationExtensions.contains(url.pathExtension.lowercased()) { return .slides }
        switch DocumentStore.Kind.of(url) {
        case .documents?: return .docs
        case .spreadsheets?: return .sheets
        case nil: return nil
        }
    }

    var name: String {
        switch self {
        case .docs: AppLocalized("Docs")
        case .sheets: AppLocalized("Sheets")
        case .slides: AppLocalized("Slides")
        }
    }

    /// "Open in Sheets".
    var openTitle: String { String(format: AppLocalized("Open in %@"), name) }
}

/// R5: "Open in Senko" for spreadsheets (`.xlsx`, `.xlsm`, `.csv`, `.tsv`, declared in Info.plist), as
/// Android's "Open with". The file is imported into Documents the way Import does it (the Sheets engine
/// must open it first) and then opens in the Sheets screen; a spreadsheet already in Documents just
/// opens. Every other file keeps the chat's attachment pipeline (`ExternalFileImporter`).
@MainActor
enum OfficeOpenWith {
    /// One file another app handed over, claimed by the first window that sees it.
    struct Request: Equatable {
        let id = UUID()
        let url: URL
        /// The chat that asked, so the editor shows in its window; nil for the key window.
        var origin: String?
    }

    private static var claimed: Set<UUID> = []

    /// Takes `url` when it is a spreadsheet file; false leaves it to the other routes.
    @discardableResult
    static func handle(_ url: URL, coordinator: DeepLinkCoordinator? = nil) -> Bool {
        guard url.isFileURL, DocumentStore.Kind.of(url) == .spreadsheets else { return false }
        let coordinator = coordinator ?? .shared
        if let document = OfficeLinks.editableDocument(url) {
            coordinator.requestDocument(document)
        } else {
            coordinator.pendingOfficeImport = Request(url: url)
        }
        return true
    }

    /// A file preview's "Open in Docs / Sheets / Slides". A document or spreadsheet already in Documents
    /// opens as it is; any other file is imported as a copy first, the way Import does it, and then
    /// opens. `afterDismissal` lets the preview sheet that asked finish closing, so the editor can show.
    static func open(_ url: URL, from session: String? = nil, afterDismissal: Bool = false) {
        guard OfficeApp.of(url) != nil else { return }
        Task { @MainActor in
            if afterDismissal { try? await Task.sleep(for: .milliseconds(600)) }
            let coordinator = DeepLinkCoordinator.shared
            if let document = OfficeLinks.editableDocument(url) {
                coordinator.requestDocument(document, from: session)
            } else {
                coordinator.pendingOfficeImport = Request(url: url, origin: session)
            }
        }
    }

    /// The request's presentation as a Slides project: the one it already is (a `.deckcraft` in the
    /// library), else a new one imported from it. Nil with the reason when DeckCraft can't open it.
    static func importPresentation(_ request: Request) async -> (id: UUID?, problem: String?) {
        let wanted = request.url.standardizedFileURL.resolvingSymlinksInPath().path
        let projects = (try? await DeckWorker.shared.list()) ?? []
        if let existing = projects.first(where: { $0.url.standardizedFileURL.resolvingSymlinksInPath().path == wanted }) {
            return (existing.id, nil)
        }
        let documents = OfficeDocumentsModel(store: OfficeEnvironment.store)
        let id = await documents.importPresentation(at: request.url)
        removeInboxCopy(request.url)
        return (id, id == nil ? documents.errorMessage : nil)
    }

    /// True for the first caller only: several windows observe the same request.
    static func claim(_ request: Request) -> Bool { claimed.insert(request.id).inserted }

    /// Imports the request's file into Documents; the imported file, or nil with the reason.
    static func importFile(_ request: Request, store: DocumentStore = OfficeEnvironment.store) async -> (url: URL?, problem: String?) {
        let documents = OfficeDocumentsModel(store: store)
        let url = await documents.importFile(at: request.url)
        removeInboxCopy(request.url)
        if let url { return (url, nil) }
        return (nil, documents.errorMessage ?? AppLocalized("Senko couldn't open this spreadsheet."))
    }

    /// iOS copies a file opened from another app into the app's Documents/Inbox; once imported (or
    /// refused) that copy is removed. Files anywhere else are never touched.
    static func removeInboxCopy(_ url: URL) {
        // The share sheet's "Open in Senko" hands over a copy of its own.
        ShareOpenRouter.discard(url)
        guard let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        let inbox = documents.appendingPathComponent("Inbox", isDirectory: true).standardizedFileURL.resolvingSymlinksInPath().path
        let parent = url.standardizedFileURL.deletingLastPathComponent().resolvingSymlinksInPath().path
        guard parent == inbox else { return }
        try? FileManager.default.removeItem(at: url)
    }
}

/// What "Open in Senko" shows outside any one screen (fix round 1, M1): progress while a file takes
/// a moment to import, and a failure as an alert over whatever is on top (Documents, an editor, a
/// sheet), so it is never lost behind a cover.
@MainActor
enum OfficeOpenWithFeedback {
    /// Shows "Importing “name”…" over the key window if the import is still running after `delay`;
    /// call the returned closure when it ends.
    static func progress(_ name: String, after delay: Duration = .milliseconds(400)) -> @MainActor () -> Void {
        var view: UIView?
        var finished = false
        Task { @MainActor in
            try? await Task.sleep(for: delay)
            guard !finished, let window = keyWindow else { return }
            view = hud(String(format: AppLocalized("Importing “%@”…"), name), in: window)
        }
        return {
            finished = true
            view?.removeFromSuperview()
            view = nil
        }
    }

    /// The failure as an alert on the top-most view controller.
    static func failure(_ message: String, title: String = AppLocalized("Can't Open This Spreadsheet")) {
        guard var top = keyWindow?.rootViewController else { return }
        while let presented = top.presentedViewController, !presented.isBeingDismissed { top = presented }
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: AppLocalized("OK"), style: .cancel))
        alert.view.accessibilityIdentifier = "office.openIn.failure"
        top.present(alert, animated: true)
    }

    private static var keyWindow: UIWindow? {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
    }

    private static func hud(_ text: String, in window: UIWindow) -> UIView {
        let container = UIView()
        container.backgroundColor = UIColor(SenkoColor.overlay)
        container.layer.cornerRadius = SenkoRadius.md
        container.accessibilityIdentifier = "office.openIn.progress"
        container.isAccessibilityElement = true
        container.accessibilityLabel = text
        let spinner = UIActivityIndicatorView(style: .medium)
        spinner.color = UIColor(SenkoColor.onOverlay)
        spinner.startAnimating()
        let label = UILabel()
        label.text = text
        label.font = SenkoType.body.uiFont(emphasis: true)
        label.textColor = UIColor(SenkoColor.onOverlay)
        label.numberOfLines = 2
        let stack = UIStackView(arrangedSubviews: [spinner, label])
        stack.spacing = 10
        stack.alignment = .center
        container.addSubview(stack)
        window.addSubview(container)
        stack.translatesAutoresizingMaskIntoConstraints = false
        container.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: container.topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -12),
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),
            container.centerXAnchor.constraint(equalTo: window.centerXAnchor),
            container.centerYAnchor.constraint(equalTo: window.centerYAnchor),
            container.widthAnchor.constraint(lessThanOrEqualTo: window.widthAnchor, constant: -48),
        ])
        return container
    }
}
