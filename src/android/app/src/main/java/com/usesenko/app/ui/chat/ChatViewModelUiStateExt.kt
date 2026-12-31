package com.usesenko.app.ui.chat

import kotlinx.coroutines.flow.update

internal fun ChatViewModel.openToolDetail(toolBlockId: String) {
    _selectedToolDetailId.value = toolBlockId
}

internal fun ChatViewModel.closeToolDetail() {
    _selectedToolDetailId.value = null
}

/** Opening touches the lazy pool on the main thread; closing must not build one. */
internal fun ChatViewModel.toggleBrowserSheet() {
    if (!_showBrowserSheet.value) browserTabPool.ensureTabForUI()
    _showBrowserSheet.update { !it }
}

internal fun ChatViewModel.dismissBrowserSheet() {
    _showBrowserSheet.value = false
}

/** Reuses a page the agent already has open. The sheet opens last, so it never binds to an empty pool. */
internal fun ChatViewModel.openBrowserSheetForUrl(url: String) {
    if (url.isBlank()) browserTabPool.ensureTabForUI() else browserTabPool.selectOrCreateTabForURL(url)
    _showBrowserSheet.value = true
}

/** A checkout card's page: stays on a tab that already has the shop open. The sheet opens last, as above. */
internal fun ChatViewModel.openBrowserSheetForCheckout(url: String) {
    browserTabPool.showCheckout(url)
    _showBrowserSheet.value = true
}

internal fun ChatViewModel.toggleMemorySheet() {
    _showMemorySheet.update { !it }
}

internal fun ChatViewModel.dismissMemorySheet() {
    _showMemorySheet.value = false
}

internal fun ChatViewModel.addAttachment(attachment: InputAttachment) {
    _attachments.update { it + attachment }
}

internal fun ChatViewModel.removeAttachment(id: String) {
    _attachments.update { current -> current.filterNot { it.id == id } }
}

internal fun ChatViewModel.clearAttachments() {
    _attachments.value = emptyList()
}
