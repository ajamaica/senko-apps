package com.usesenko.app.ui.components

import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import com.usesenko.app.ui.preview.WebPreviewBottomSheet
import com.usesenko.app.ui.preview.WebViewHolder
import com.usesenko.app.ui.preview.rememberWebViewHolder

/**
 * [fromRecord]: whether the address came from a guest's record. Unknown means yes: the terminal's
 * record preview (whose page is not edited here) gets the agent's navigation rules by default.
 * [isolated]: a guest record's web page in a private profile ([com.usesenko.app.terminal.RecordWebOpen]), shown as a
 * private preview whose "Open in browser" hands the page's address to [onOpenInBrowser] (the in-app browser, with
 * the user's cookies, on the user's own tap).
 */
@Composable
fun UrlPreviewSheet(
    url: String,
    fromRecord: Boolean = true,
    isolated: Boolean = false,
    onOpenInBrowser: ((String) -> Unit)? = null,
    /** False for a page the guest wrote but hosted elsewhere (a published app). */
    thirdPartyCookies: Boolean = true,
    /** With [isolated]: the shared overflow profile instead of a fresh one ([com.usesenko.app.ui.preview.ProfileBook.overflow]). */
    overflow: Boolean = false,
    /** The chat's link gate, read when a page's link is used: true, the page's links never open Senko itself. */
    linksGated: () -> Boolean = { false },
    onDismiss: () -> Unit,
) {
    OwnedPreviewSheet(rememberWebViewHolder(url, fromRecord, isolated, thirdPartyCookies, overflow, linksGated), onOpenInBrowser, onDismiss)
}

/** The sheet destroys [holder] on dismiss. The effect covers leaving composition any other way. */
@Composable
internal fun OwnedPreviewSheet(holder: WebViewHolder, onOpenInBrowser: ((String) -> Unit)? = null, onDismiss: () -> Unit) {
    DisposableEffect(holder) { onDispose(holder::destroy) }
    WebPreviewBottomSheet(holder = holder, onDismiss = onDismiss, onOpenInBrowser = onOpenInBrowser)
}
