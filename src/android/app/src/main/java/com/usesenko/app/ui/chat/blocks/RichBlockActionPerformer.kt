package com.usesenko.app.ui.chat.blocks

import com.usesenko.app.ui.chat.blocks.checkout.CheckoutBlock

/**
 * Checks and performs card actions. Dependencies are injected so the rules are testable without
 * a chat; ChatViewModel supplies the real ones. Contract: src/shared/blocks/README.md.
 */
class RichBlockActionPerformer(
    private val isStreaming: () -> Boolean,
    private val ownsMessage: (String) -> Boolean,
    /** True when the message was produced since the chat was opened (not loaded from history). */
    private val isLiveMessage: (String) -> Boolean,
    private val sendPrompt: (String) -> Unit,
    /** Hands the URL to the chat's link handler; false when there is none (chat not visible). */
    private val openUrl: (String) -> Boolean,
    /** Shows the URL in the chat's Senko browser; false when the chat isn't visible. */
    private val openInBrowser: (String) -> Boolean,
    private val isRegisteredOffload: (String) -> Boolean,
    /** Offload permission manager check (allow / ask / deny); false = denied. */
    private val checkPermission: suspend (command: String) -> Boolean,
    /** Runs the offload handler with [argv]; returns exit code and output. */
    private val execute: suspend (argv: List<String>) -> Pair<Int, String>,
    private val recordNote: (String) -> Unit,
    private val allowlist: RichBlockAllowlist = RichBlockCommandPolicy.allowlist,
) {
    suspend fun perform(request: RichBlockActionRequest): RichBlockActionResult {
        if (!ownsMessage(request.messageId)) return RichBlockActionResult.Rejected("This card belongs to another chat.")
        return when (val action = request.action) {
            is RichBlockAction.SendPrompt -> {
                val text = action.text.trim()
                when {
                    text.isEmpty() -> RichBlockActionResult.Rejected("Nothing to send.")
                    isStreaming() -> RichBlockActionResult.Rejected("Can't send from this card right now.")
                    else -> { sendPrompt(text); RichBlockActionResult.Sent }
                }
            }
            is RichBlockAction.OpenUrl ->
                if (openUrl(action.url)) RichBlockActionResult.Opened
                else RichBlockActionResult.Rejected("Open the chat to use this card.")
            is RichBlockAction.OpenInBrowser ->
                if (CheckoutBlock.shopHost(action.url) != null && openInBrowser(action.url)) RichBlockActionResult.Opened
                else RichBlockActionResult.Rejected("Open the chat to use this card.")
            is RichBlockAction.RunCommand -> {
                if (!isLiveMessage(request.messageId) && !request.userEnabledActions) {
                    return RichBlockActionResult.Rejected(ENABLE_ACTIONS_REJECTION)
                }
                val argv = RichBlockCommandPolicy.argv(request.language, action.command, action.args, allowlist)
                    ?.takeIf { isRegisteredOffload(action.command) }
                    ?: return RichBlockActionResult.Rejected("This card can't run that command.")
                if (!checkPermission(action.command)) {
                    return RichBlockActionResult.Rejected(
                        "Permission denied: the user has not allowed '${action.command}'. " +
                            "To change permissions: [Open Permissions](senko://settings/permissions)"
                    )
                }
                val (exit, output) = execute(argv)
                // Second line of defence: the handler's own OffloadGate may still refuse.
                if (exit == 126 && "permission_denied" in output) return RichBlockActionResult.Rejected(output)
                recordNote(RichBlockNotes.cardAction(RichBlockCommandPolicy.display(argv), exit))
                RichBlockActionResult.CommandOutput(output, exit)
            }
        }
    }

    companion object {
        /** Rejection for history cards that haven't been enabled; RichCardActions matches it to show the button. */
        const val ENABLE_ACTIONS_REJECTION = "Tap Enable actions to use this card."
    }
}
