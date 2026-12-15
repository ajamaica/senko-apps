import AppIntents
import Foundation

/// "Share → Senko" as a Shortcuts action. Stages text and files exactly the
/// way the Share Extension does (SharedContainerStore's staging helpers, same
/// PendingShare record), then opens the app so the shared content lands in
/// the composer for the user to add a prompt and send.
///
/// Unlike the Share Extension this needs no workaround to reach the app:
/// `openAppWhenRun` is the supported way for an intent to foreground it.
/// Use it from a "Receive input from Share Sheet" shortcut to get a share
/// entry point that doesn't depend on the extension's redirect.
struct ShareToSenkoIntent: AppIntent {
    static var title: LocalizedStringResource = "Share to Senko"
    static var description = IntentDescription("Opens Senko with text, links, images, or files ready to send, just like sharing to Senko from the Share sheet.")
    static var openAppWhenRun = true

    @Parameter(title: "Files", description: "Images, videos, or documents to share. Accepts output from previous Shortcuts actions, including Shortcut Input.",
               supportedTypeIdentifiers: ["public.item"],
               inputConnectionBehavior: .connectToPreviousIntentResult)
    var files: [IntentFile]?

    @Parameter(title: "Text", description: "Text or a link to share.")
    var text: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Share \(\.$files) to Senko") {
            \.$text
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        var items: [PendingShare.Item] = []
        if let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           let item = SharedContainerStore.stageText(text) {
            items.append(item)
        }
        for file in files ?? [] {
            let name = SendPromptIntent.resolvedFileName(for: file)
            if let item = SharedContainerStore.stageAttachment(
                file.data, fileName: "shared-\(UUID().uuidString.prefix(8))_\(name)") {
                items.append(item)
            }
        }

        guard SharedContainerStore.commitPendingShare(items) else {
            throw $files.needsValueError("What would you like to share with Senko?")
        }
        ShareCoordinator.shared.raisePendingShare()
        return .result()
    }
}
