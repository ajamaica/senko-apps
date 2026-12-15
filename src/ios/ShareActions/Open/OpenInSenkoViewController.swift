import UIKit

/// The share sheet's "Open in Senko" row: the item opens in the Senko app that edits it (Docs, Sheets,
/// Slides, Photos, Videos, the browser); what none of them takes goes to a new chat.
final class OpenInSenkoViewController: ShareViewController {
    override var shareAction: PendingShare.Action? { .open }

    override func viewDidLoad() {
        showShareAction(ShareActionStatusView(phase: .working, message: String(localized: "Opening in Senko…")))
        super.viewDidLoad()
    }
}
