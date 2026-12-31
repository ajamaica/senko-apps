package com.usesenko.app.ui.chat

import com.usesenko.app.browser.CheckoutHold
import com.usesenko.app.wait.ComposerState
import com.usesenko.app.wait.TurnComposer

/**
 * State consumed by one send, including an edit anchor and hidden source note. [checkoutTap] is on the person's own
 * message: the checkout hold it ends when it is sent.
 */
internal data class ChatTurnSnapshot<A>(
    val text: String,
    val composer: ComposerState<A>,
    val sourceNote: String?,
    val checkoutTap: CheckoutHold.Tap? = null,
)

/** A turn waiting for the context decision or asynchronous compaction. */
internal class PendingChatTurn<A> private constructor(private val snapshot: ChatTurnSnapshot<A>) {
    val text: String get() = snapshot.text
    /**
     * A task handed over from the main chat (`senko-code ask`), not the person's message: Cancel drops it rather than
     * putting it in the composer, and it goes when its chat lets go of the editor. It lives on this one parked turn, so a
     * send parked later is never taken for it.
     */
    var handOff = false
    companion object {
        fun <A> capture(text: String, composer: ComposerState<A>, sourceNote: String?, checkoutTap: CheckoutHold.Tap? = null): PendingChatTurn<A> = PendingChatTurn(
            ChatTurnSnapshot(text, composer.copy(attachments = composer.attachments.toList(), cardNotes = composer.cardNotes.toList(), pastedTexts = composer.pastedTexts.toList()), sourceNote, checkoutTap),
        )
    }

    // Live composer changes must never replace a parked turn's immutable state.
    fun resolve(): ChatTurnSnapshot<A> = snapshot
}

internal fun deferredSendAccepted(streaming: Boolean, hasPendingTurn: Boolean): Boolean = streaming || hasPendingTurn

/** The send funnel's actual capture/clear operation, before it returns to the caller. */
internal fun <A> parkChatTurn(text: String, chat: TurnComposer<A>, checkoutTap: CheckoutHold.Tap? = null): PendingChatTurn<A> {
    val pending = PendingChatTurn.capture(text, chat.composer, chat.pendingNote, checkoutTap)
    chat.composer = chat.composer.copy(draft = "", attachments = emptyList(), cardNotes = emptyList(), editingId = null, pastedTexts = emptyList())
    chat.pendingNote = null
    return pending
}

/** Consume a fresh send or use an already captured turn without touching the live composer. */
internal fun <A> consumeChatTurn(
    text: String,
    chat: TurnComposer<A>,
    snapshot: ChatTurnSnapshot<A>?,
    checkoutTap: CheckoutHold.Tap? = null,
): ChatTurnSnapshot<A> {
    if (snapshot != null) return snapshot
    val turn = ChatTurnSnapshot(text, chat.composer, chat.pendingNote, checkoutTap)
    chat.composer = chat.composer.copy(attachments = emptyList(), editingId = null)
    chat.pendingNote = null
    return turn
}
