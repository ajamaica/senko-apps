import UIKit

/// The share sheet's "Save to Senko Files" row: the items go into Senko's shared folder, where every chat
/// can read them, and the person stays in the app they were in. The folder is the app's to place and to
/// name files in, so the row leaves them in an inbox and Senko moves them in when it next opens
/// (`SavedFilesInbox`).
final class SaveToSenkoFilesViewController: ShareViewController {
    override var handsOffOnLoad: Bool { false }

    override func viewDidLoad() {
        super.viewDidLoad()
        showShareAction(ShareActionStatusView(phase: .working, message: String(localized: "Saving to Senko Files…")))
        Task { @MainActor in
            let collector = ShareViewModel(mode: .save(batch: UUID().uuidString))
            await collector.processExtensionItems(extensionContext?.inputItems as? [NSExtensionItem] ?? [])
            let outcome = Self.outcome(saved: collector.savedCount, shared: collector.sharedCount)
            showShareAction(ShareActionStatusView(phase: outcome.phase, message: outcome.message))
            UIAccessibility.post(notification: .announcement, argument: outcome.message)
            // A failure stays long enough to read.
            try? await Task.sleep(for: .seconds(outcome.phase == .done ? 1.2 : 3))
            finish()
        }
    }

    /// What the row says: all saved, none saved, or how many of them were.
    static func outcome(saved: Int, shared: Int) -> (phase: ShareActionStatusView.Phase, message: String) {
        if saved <= 0 { return (.failed, String(localized: "Senko couldn't save this.")) }
        if saved >= shared { return (.done, String(localized: "Saved to Senko Files")) }
        return (.failed, String(localized: "Saved \(saved) of \(shared) to Senko Files. Share the rest again."))
    }
}
