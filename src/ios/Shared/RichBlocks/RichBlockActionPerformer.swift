import Foundation

/// Checks and performs card actions. Dependencies are injected so the rules are testable
/// without a chat; `AIChatViewModel+RichBlockActions` supplies the real ones.
/// Contract: src/shared/blocks/README.md ("Card actions").
@MainActor
struct RichBlockActionPerformer {
    var isProcessing: () -> Bool
    var ownsMessage: (UUID) -> Bool
    /// True when the message was produced since the chat was opened (not loaded from history).
    var isLiveMessage: (UUID) -> Bool
    var sendPrompt: (String) -> Void
    /// Hands the URL to the chat's link handler; false when there is none (chat not visible).
    var openURL: (URL) -> Bool
    /// Shows the URL in the chat's browser; false when the chat is not visible.
    var openInBrowser: (URL) -> Bool
    var checkPermission: (_ command: String, _ shellLine: String) async -> PermissionResult
    var execute: (_ shellLine: String) async -> (output: String, exitCode: Int)
    var recordNote: (String) -> Void
    var allowlist: RichBlockAllowlist = RichBlockCommandPolicy.allowlist

    /// Rejection for history cards that haven't been enabled; `RichCardActions` matches it to show the button.
    static var enableActionsRejection: String { AppLocalized("Tap Enable actions to use this card.") }

    func perform(_ request: RichBlockActionRequest) async -> RichBlockActionResult {
        guard ownsMessage(request.messageId) else {
            return .rejected(AppLocalized("This card belongs to another chat."))
        }
        switch request.action {
        case .sendPrompt(let text):
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return .rejected(AppLocalized("Nothing to send.")) }
            guard !isProcessing() else { return .rejected(AppLocalized("Can't send from this card right now.")) }
            sendPrompt(trimmed)
            return .sent
        case .openURL(let url):
            guard openURL(url) else { return .rejected(AppLocalized("Open the chat to use this card.")) }
            return .opened
        case .openInBrowser(let url):
            guard CheckoutBlock.isShop(url), openInBrowser(url) else { return .rejected(AppLocalized("Open the chat to use this card.")) }
            return .opened
        case .runCommand(let command, let args):
            guard isLiveMessage(request.messageId) || request.userEnabledActions else {
                return .rejected(Self.enableActionsRejection)
            }
            guard let line = RichBlockCommandPolicy.shellLine(language: request.language, command: command,
                                                              args: args, allowlist: allowlist),
                  OffloadPermissionManager.extractOffloadCommand(from: line) == command else {
                return .rejected(AppLocalized("This card can't run that command."))
            }
            if case .denied(let reason) = await checkPermission(command, line) { return .rejected(reason) }
            let result = await execute(line)
            recordNote(RichBlockNotes.cardAction(line: line, exitCode: result.exitCode))
            return .commandOutput(output: result.output, exitCode: result.exitCode)
        }
    }
}
