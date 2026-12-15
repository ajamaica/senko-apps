package com.usesenko.app.ui.preview

import android.app.Activity
import android.content.Context
import android.content.ContextWrapper
import android.content.Intent
import android.net.Uri
import android.view.View
import android.view.Window
import android.webkit.MimeTypeMap
import android.widget.Toast
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.AddToHomeScreen
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoActionSize
import com.usesenko.app.ui.components.SenkoPassingNoteHost
import com.usesenko.app.ui.components.SenkoPassingNoteState
import com.usesenko.app.ui.components.SenkoSpinner
import com.usesenko.app.ui.theme.SenkoControl
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoType
import androidx.compose.ui.window.DialogWindowProvider
import androidx.core.content.FileProvider
import androidx.core.view.WindowCompat
import com.usesenko.app.R
import com.usesenko.app.logging.AppLogger
import com.usesenko.app.ui.browser.BrowserWebView
import com.usesenko.app.ui.components.SenkoMenu
import com.usesenko.app.ui.theme.ChatColors
import java.io.File
import java.util.Locale

// Retain the existing product gate; the general toolbar still supports an explicit pin action.
private const val SHORTCUT_MENU_ENABLED = false

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun WebPreviewBottomSheet(
    holder: WebViewHolder,
    onDismiss: () -> Unit,
    onExpandFullscreen: (() -> Unit)? = null,
    fallbackTitle: String = "",
    pinSessionId: String? = null,
    onOpenInBrowser: ((String) -> Unit)? = null,
) {
    val context = LocalContext.current
    val close = { holder.destroy(); onDismiss() }
    val uri = Uri.parse(holder.currentUrl)
    val title = holder.pageTitle.ifBlank { fallbackTitle.ifBlank { uri.host ?: holder.currentUrl } }
    val subtitle = if (uri.scheme.equals("file", true)) "" else uri.host.orEmpty()
    val state = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    val publish = com.usesenko.app.publish.rememberPublishFromPreview(pinSessionId, holder.safeUrl())
    ModalBottomSheet(onDismissRequest = close, sheetState = state, dragHandle = null,
        contentWindowInsets = { WindowInsets(0, 0, 0, 0) }) {
        PreviewSystemBars()
        Box(Modifier.fillMaxWidth().fillMaxHeight()) {
        Column(Modifier.fillMaxWidth().fillMaxHeight()) {
            WebPreviewToolbar(title, subtitle, holder.isLoading, holder.desktopMode,
                onClose = close, onReload = holder::reload, onStop = holder::stopLoading,
                onOpenExternal = { openExternalFromSheet(context, holder) },
                onToggleDesktop = holder::toggleDesktopMode,
                onPinToHome = if (SHORTCUT_MENU_ENABLED && pinSessionId != null) {
                    { WebPreviewShortcut.pin(context, holder.notes, pinSessionId, holder.safeUrl(), title, holder.pageFavicon) }
                } else null,
                onExpand = onExpandFullscreen?.let { expand -> { holder.detach(); expand() } },
                topInsetPadding = true, artifactUrl = holder.safeUrl(), artifactHolder = holder, publish = publish)
            com.usesenko.app.publish.PublishPreviewStatus(publish, holder.notes)
            if (holder.isPrivate) PrivatePreviewBar(onOpenInBrowser?.let { open -> { val url = holder.safeUrl(); close(); open(url) } })
            PreviewOpenPrompt(holder, onOpenInBrowser)
            PreviewBlockedNotice(holder)
            BrowserWebView(holder.webView, Modifier.fillMaxWidth().weight(1f))
        }
        SenkoPassingNoteHost(holder.notes, Modifier.align(Alignment.BottomCenter).navigationBarsPadding().padding(bottom = SenkoSpace.s24))
        }
        LaunchedEffect(holder) { holder.startIfNeeded() }
    }
}

@Composable
internal fun WebPreviewToolbar(
    title: String,
    subtitle: String,
    isLoading: Boolean,
    desktopMode: Boolean,
    onClose: () -> Unit,
    onReload: () -> Unit,
    onStop: () -> Unit,
    onOpenExternal: () -> Unit,
    onToggleDesktop: () -> Unit,
    onPinToHome: (() -> Unit)? = null,
    onExpand: (() -> Unit)?,
    topInsetPadding: Boolean = false,
    artifactUrl: String? = null,
    artifactHolder: WebViewHolder? = null,
    publish: com.usesenko.app.publish.PublishFromPreview? = null,
) {
    // The publish rows show their notes on the preview's own host, so a caller that offers publishing gives the holder.
    require(publish == null || artifactHolder != null) { "publish needs the artifactHolder whose notes it shows" }
    var menuOpen by remember { mutableStateOf(false) }
    val inset = if (topInsetPadding) Modifier.windowInsetsPadding(WindowInsets.statusBars) else Modifier
    Row(Modifier.fillMaxWidth().background(MaterialTheme.colorScheme.surface).then(inset)
        .heightIn(min = 60.dp).padding(horizontal = 4.dp, vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) {
        PreviewIcon(Icons.Default.Close, stringResource(R.string.webpreview_close), onClose)
        Spacer(Modifier.width(8.dp))
        Column(Modifier.weight(1f)) {
            Text(title, style = SenkoType.emphasis(SenkoType.body),
                maxLines = 1, overflow = TextOverflow.Ellipsis, color = MaterialTheme.colorScheme.onSurface)
            if (subtitle.isNotBlank()) Text(subtitle, style = SenkoType.micro,
                maxLines = 1, overflow = TextOverflow.Ellipsis, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        if (artifactUrl != null) ArtifactPinButton(artifactUrl, title, artifactHolder)
        // Loading with no measure: the Style spinner beside Stop (the page had a thin bar under the toolbar).
        if (isLoading) {
            SenkoSpinner(size = SenkoControl.Spinner.small)
            PreviewIcon(Icons.Default.Stop, stringResource(R.string.webpreview_stop), onStop)
        }
        Box {
            PreviewIcon(Icons.Default.MoreVert, stringResource(R.string.webpreview_more)) { menuOpen = true }
            SenkoMenu(expanded = menuOpen, onDismissRequest = { menuOpen = false }) {
                val dismissThen: (() -> Unit) -> () -> Unit = { action -> { menuOpen = false; action() } }
                PreviewMenuAction(Icons.Default.OpenInBrowser, R.string.webpreview_open_external, dismissThen(onOpenExternal))
                PreviewMenuAction(Icons.Default.Refresh, R.string.webpreview_reload, dismissThen(onReload))
                PreviewMenuAction(if (desktopMode) Icons.Default.PhoneAndroid else Icons.Default.DesktopWindows,
                    if (desktopMode) R.string.webpreview_mobile_site else R.string.webpreview_desktop_site, dismissThen(onToggleDesktop))
                onExpand?.let { PreviewMenuAction(Icons.Default.Fullscreen, R.string.webpreview_open_fullscreen, dismissThen(it)) }
                onPinToHome?.let { PreviewMenuAction(Icons.AutoMirrored.Filled.AddToHomeScreen, R.string.webpreview_pin_to_home, dismissThen(it)) }
                if (publish != null) com.usesenko.app.publish.PublishPreviewMenuItems(publish, artifactHolder!!.notes) { menuOpen = false }
            }
        }
    }
}

/**
 * Under a private preview's toolbar: the "Private preview" marker (lock icon + label), and "Open in browser" (icon +
 * label), which hands the page to the in-app browser with the user's cookies, on the user's own tap.
 */
@Composable
private fun PrivatePreviewBar(onOpenInBrowser: (() -> Unit)?) {
    Row(Modifier.fillMaxWidth().background(MaterialTheme.colorScheme.surfaceVariant).padding(horizontal = 12.dp, vertical = 4.dp)
        .testTag("webpreview.private"), verticalAlignment = Alignment.CenterVertically) {
        Icon(Icons.Default.Lock, null, Modifier.size(SenkoIconSize.control), tint = MaterialTheme.colorScheme.onSurfaceVariant)
        Spacer(Modifier.width(8.dp))
        Text(stringResource(R.string.webpreview_private), style = SenkoType.emphasis(SenkoType.footnote),
            color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.weight(1f))
        if (onOpenInBrowser != null) {
            SenkoActionButton(stringResource(R.string.webpreview_open_in_browser), Icons.Default.OpenInBrowser, onOpenInBrowser,
                kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact,
                modifier = Modifier.testTag("webpreview.private.openInBrowser"))
        }
    }
}

/**
 * "Open <host> in browser" (icon + label), shown when a guest's page tried to leave for a web address it may not
 * load by itself ([WebViewHolder.pendingOpen]): the address opens only on this tap, in the in-app browser
 * ([onOpenInBrowser]) or, without one here, the system browser; Google sign-in goes to its Custom Tab. The close icon
 * forgets it.
 */
@Composable
internal fun PreviewOpenPrompt(holder: WebViewHolder, onOpenInBrowser: ((String) -> Unit)?, modifier: Modifier = Modifier) {
    val url = holder.pendingOpen ?: return
    OpenInBrowserPrompt(url, { holder.pendingOpen }, { holder.takePendingOpen() }, onOpenInBrowser, holder.notes, modifier)
}

/**
 * The prompt for an address [url] a guest's page tried to leave for: [current] is the address waiting now, [forget]
 * drops it. Used by the preview sheet and full screen ([PreviewOpenPrompt]) and the Files screen's HTML preview.
 */
@Composable
internal fun OpenInBrowserPrompt(url: String, current: () -> String?, forget: () -> Unit, onOpenInBrowser: ((String) -> Unit)?,
    notes: SenkoPassingNoteState, modifier: Modifier = Modifier) {
    val context = LocalContext.current
    // When this address appeared: a tap opens only it, and only once it could be read (PreviewNavigation.promptTap).
    val shownAt = remember(url) { android.os.SystemClock.uptimeMillis() }
    Row(modifier.fillMaxWidth().background(MaterialTheme.colorScheme.secondaryContainer).padding(horizontal = 8.dp, vertical = 4.dp)
        .testTag("webpreview.openPrompt"), verticalAlignment = Alignment.CenterVertically) {
        SenkoActionButton(stringResource(R.string.webpreview_open_host_in_browser,
            com.usesenko.app.terminal.RecordWebOpen.isolatedLtr(com.usesenko.app.terminal.RecordWebOpen.chipHost(url))),
            Icons.Default.OpenInBrowser, {
                val address = PreviewNavigation.promptTap(url, current(), shownAt, android.os.SystemClock.uptimeMillis())
                if (address != null) {
                    forget()
                    when {
                        com.usesenko.app.browser.GoogleAuthRouter.shouldRouteExternally(address) -> com.usesenko.app.browser.GoogleAuthRouter.openInCustomTab(context, address)
                        onOpenInBrowser != null -> onOpenInBrowser(address)
                        else -> openExternalFromSheet(context, address, notes)
                    }
                }
            }, kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact,
            modifier = Modifier.weight(1f).testTag("webpreview.openPrompt.open"))
        PreviewIcon(Icons.Default.Close, stringResource(R.string.webpreview_close)) { forget() }
    }
}

/** Shown when the page could not be opened privately ([WebViewHolder.blocked]): nothing loaded, and this says so. */
@Composable
internal fun PreviewBlockedNotice(holder: WebViewHolder, modifier: Modifier = Modifier) {
    if (!holder.blocked) return
    Row(modifier.fillMaxWidth().background(MaterialTheme.colorScheme.errorContainer).padding(horizontal = 12.dp, vertical = 10.dp)
        .testTag("webpreview.privateFailed"), verticalAlignment = Alignment.CenterVertically) {
        Icon(Icons.Default.Lock, null, Modifier.size(SenkoIconSize.control), tint = MaterialTheme.colorScheme.onErrorContainer)
        Spacer(Modifier.width(8.dp))
        Text(stringResource(R.string.webpreview_private_failed), style = SenkoType.footnote, color = MaterialTheme.colorScheme.onErrorContainer)
    }
}

@Composable
private fun PreviewIcon(image: ImageVector, description: String, onClick: () -> Unit) {
    Box(Modifier.size(40.dp).clip(CircleShape).clickable(onClick = onClick), contentAlignment = Alignment.Center) {
        Icon(image, description, Modifier.size(SenkoIconSize.large), tint = MaterialTheme.colorScheme.onSurface)
    }
}

@Composable
private fun PreviewMenuAction(image: ImageVector, label: Int, action: () -> Unit) {
    Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).clickable(onClick = action).padding(12.dp),
        verticalAlignment = Alignment.CenterVertically) {
        Icon(image, null, Modifier.size(SenkoIconSize.large), tint = MaterialTheme.colorScheme.onSurfaceVariant)
        Spacer(Modifier.width(12.dp))
        Text(stringResource(label), style = SenkoType.emphasis(SenkoType.body), color = MaterialTheme.colorScheme.onSurface)
    }
}

@Composable
private fun PreviewSystemBars() {
    val view = LocalView.current
    val dark = ChatColors.isDark
    DisposableEffect(view, dark) {
        val window = previewWindow(view)
        val controller = window?.let { WindowCompat.getInsetsController(it, it.decorView) }
        val status = controller?.isAppearanceLightStatusBars
        val navigation = controller?.isAppearanceLightNavigationBars
        controller?.isAppearanceLightStatusBars = !dark
        controller?.isAppearanceLightNavigationBars = !dark
        onDispose {
            if (status != null) controller?.isAppearanceLightStatusBars = status
            if (navigation != null) controller?.isAppearanceLightNavigationBars = navigation
        }
    }
}

private fun previewWindow(view: View): Window? {
    var parent = view.parent
    while (parent != null) {
        if (parent is DialogWindowProvider) return parent.window
        parent = parent.parent
    }
    var context = view.context
    while (context is ContextWrapper) {
        if (context is Activity) return context.window
        context = context.baseContext
    }
    return null
}

/**
 * Opens the page outside the app. A local page goes out only as the file its folder origin serves
 * right now ([WebViewHolder.localFile]): never a path read back from an address.
 */
internal fun openExternalFromSheet(context: Context, holder: WebViewHolder) =
    openExternal(context, holder.safeUrl(), holder.notes) { holder.shareCopy(context.cacheDir) }

/**
 * A web address only: a `file://` address read from anywhere but a holder is refused. A failure shows in [notes]; a
 * caller with no note host (the terminal's link prompt, which closes as the link opens) passes none.
 */
internal fun openExternalFromSheet(context: Context, url: String, notes: SenkoPassingNoteState? = null) = openExternal(context, url, notes) { null }

/** [localCopy]: a private copy of the checked file, the only file a `file://` address may hand out. */
private fun openExternal(context: Context, url: String, notes: SenkoPassingNoteState?, localCopy: () -> File?) {
    try {
        val uri = Uri.parse(url)
        val intent = Intent(Intent.ACTION_VIEW).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        if (uri.scheme.equals("file", true)) {
            val file = requireNotNull(localCopy()) { "Preview file is unavailable" }
            val content = FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", file)
            val mime = MimeTypeMap.getSingleton().getMimeTypeFromExtension(file.extension.lowercase(Locale.ROOT)) ?: "text/html"
            intent.setDataAndType(content, mime).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        } else intent.data = uri
        context.startActivity(intent)
    } catch (failure: Exception) {
        AppLogger.warning("WebPreview", "Unable to open external preview: ${failure.javaClass.simpleName}")
        if (notes != null) notes.show(context.getString(R.string.webpreview_open_external_failed), Icons.Default.ErrorOutline)
        // style: exception (System alerts, menus and lists: a toast with no screen; the caller's link prompt has already closed)
        else Toast.makeText(context, R.string.webpreview_open_external_failed, Toast.LENGTH_SHORT).show()
    }
}
