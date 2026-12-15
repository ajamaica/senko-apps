package com.usesenko.app.ui.chat

import com.usesenko.app.wait.ComposerState
import com.usesenko.app.wait.TurnComposer

internal fun ChatViewModel.turnComposer() = ComposerState(
    draft = _inputText.value, attachments = _attachments.value,
    cardNotes = pendingCardActionNotes.toList(), editingId = _editingMessageId.value,
    pastedTexts = _pastedTexts.value,
)

internal fun ChatViewModel.restoreTurnComposer(value: ComposerState<InputAttachment>) {
    _inputText.value = value.draft
    _attachments.value = value.attachments
    pendingCardActionNotes.clear()
    pendingCardActionNotes.addAll(value.cardNotes)
    _editingMessageId.value = value.editingId
    _pastedTexts.value = value.pastedTexts
}

internal fun ChatViewModel.turnComposerPort(): TurnComposer<InputAttachment> = object : TurnComposer<InputAttachment> {
    override var composer: ComposerState<InputAttachment>
        get() = turnComposer()
        set(value) { restoreTurnComposer(value) }
    override var pendingNote: String?
        get() = pendingTurnSourceNote
        set(value) { pendingTurnSourceNote = value }
}
