import Foundation

extension Notification.Name {
    /// The Browser chat's row was tapped: the Home browser on screen opens its Ask Senko panel.
    static let senkoBrowserOpenAsk = Notification.Name("senkoBrowserOpenAsk")
}

/// The Browser in the chat list (spec 2026-11-25 §4.1): the Home browser's chat lists `senko_browser` while the browser
/// is closed (a call answers "The Browser is closed. Ask the user to open it."), and a tap on it opens the Home browser
/// with the Ask Senko panel up. Registered by the app shell, which knows how to show the browser.
/// Android twin: browser/ask/BrowserEditorDocuments.kt.
@MainActor
enum BrowserEditorDocuments {
    static let kind = BrowserEditorHost.documentRef.kind

    /// When the chat list asked for the panel: the Home browser takes it when it shows (or at once, through
    /// `senkoBrowserOpenAsk`). It expires after `askRequestLifetime`, so a browser that never showed doesn't pop the
    /// panel at the next ordinary open.
    private static var pendingAsk: Date?
    static let askRequestLifetime: TimeInterval = 5

    /// `openHome` shows the Home browser with the panel open; false when it can't.
    static func register(openHome: @escaping () -> Bool) {
        EditorDocumentCatalog.register(kind: kind, stubTools: [BrowserAsk.tool], stubText: BrowserAsk.Refusal.closed) { ref in
            ref == BrowserEditorHost.documentRef ? openHome() : false
        }
    }

    /// The app's `openHome`: asks for the panel, then for the Home browser (Siri's presenter shows it in the window
    /// that owns it). False while no window has a Home browser yet.
    static func openHomeWithAsk() -> Bool {
        guard SenkoSuiteSiriNavigation.shared.browserPool != nil else { return false }
        noteAskRequest(at: Date())
        NotificationCenter.default.post(name: .senkoBrowserOpenAsk, object: nil)
        SenkoSuiteSiriNavigation.shared.showBrowser()
        return true
    }

    static func noteAskRequest(at date: Date) { pendingAsk = date }

    /// The Home browser takes the panel request: true once, and only within its lifetime.
    static func takeAskRequest(now: Date = Date()) -> Bool {
        defer { pendingAsk = nil }
        guard let asked = pendingAsk else { return false }
        return now.timeIntervalSince(asked) <= askRequestLifetime
    }
}
