package com.usesenko.app.ui.preview

import android.view.View
import android.view.Window
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.FullscreenExit
import androidx.compose.material.icons.outlined.MoreHoriz
import androidx.compose.material.icons.outlined.OpenInBrowser
import androidx.compose.material.icons.outlined.Refresh
import androidx.compose.material.icons.outlined.Stop
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.compose.ui.window.DialogWindowProvider
import androidx.core.view.WindowCompat
import com.usesenko.app.R
import com.usesenko.app.ui.browser.BrowserWebView
import com.usesenko.app.ui.components.SenkoMenu
import com.usesenko.app.ui.components.SenkoPassingNoteHost
import com.usesenko.app.ui.theme.SenkoControl
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoType
import com.usesenko.app.ui.theme.ChatColors

@Composable
fun WebPreviewFullscreenScreen(
    holder: WebViewHolder,
    onDismiss: () -> Unit,
    onCollapseToSheet: (() -> Unit)? = null,
    fallbackTitle: String = "",
    sessionId: String? = null,
    onOpenInBrowser: ((String) -> Unit)? = null,
) {
    var leaving by remember(holder) { mutableStateOf(false) }
    val close = {
        if (!leaving) {
            leaving = true
            holder.destroy()
            onDismiss()
        }
    }
    val collapse = onCollapseToSheet?.let { action ->
        {
            if (!leaving) {
                leaving = true
                holder.detach()
                action()
            }
        }
    }
    val back = collapse ?: close
    Dialog(onDismissRequest = back, properties = DialogProperties(
        usePlatformDefaultWidth = false, decorFitsSystemWindows = false,
        dismissOnBackPress = true, dismissOnClickOutside = false,
    )) {
        FullscreenWindowAppearance()
        val context = LocalContext.current
        var menuOpen by remember { mutableStateOf(false) }
        val publish = com.usesenko.app.publish.rememberPublishFromPreview(sessionId, holder.safeUrl())
        Box(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.background)) {
            BrowserWebView(holder.webView, Modifier.fillMaxSize())
            // Full screen has no toolbar to sit under, so the result goes at the top, below the status bar.
            com.usesenko.app.publish.PublishPreviewStatus(publish, holder.notes, Modifier.align(Alignment.TopCenter).windowInsetsPadding(WindowInsets.statusBars))
            PreviewOpenPrompt(holder, onOpenInBrowser, Modifier.align(Alignment.TopCenter).windowInsetsPadding(WindowInsets.statusBars))
            PreviewBlockedNotice(holder, Modifier.align(Alignment.Center))
            // Above the corner buttons, clear of the navigation bar.
            SenkoPassingNoteHost(holder.notes, Modifier.align(Alignment.BottomCenter).windowInsetsPadding(WindowInsets.navigationBars)
                .padding(bottom = SenkoControl.hitArea + SenkoSpace.s32))
            Row(Modifier.align(Alignment.BottomEnd).windowInsetsPadding(WindowInsets.navigationBars).padding(16.dp),
                horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                // style: exception (Camera and media overlays: white controls over the full-screen page)
                CompositionLocalProvider(LocalContentColor provides Color.White) {
                    // style: exception (Camera and media overlays: the pin's black circle over the full-screen page)
                    Box(Modifier.size(48.dp).clip(CircleShape).background(Color.Black.copy(alpha = 0.55f))) {
                        ArtifactPinButton(holder.safeUrl(), holder.pageTitle.ifBlank { fallbackTitle }, holder, overGlass = true)
                    }
                }
                Box {
                    // style: exception (Camera and media overlays: the menu control over the full-screen page)
                    IconButton(onClick = { menuOpen = true }, modifier = Modifier.size(48.dp)
                        // style: exception (Camera and media overlays: the menu's black circle over the full-screen page)
                        .clip(CircleShape).background(Color.Black.copy(alpha = 0.55f))) {
                        // style: exception (Camera and media overlays: the menu glyph drawn white over the full-screen page)
                        Icon(Icons.Outlined.MoreHoriz, stringResource(R.string.webpreview_more), tint = Color.White)
                    }
                    SenkoMenu(expanded = menuOpen, onDismissRequest = { menuOpen = false }, alignEnd = true) {
                        fun action(callback: () -> Unit): () -> Unit = { menuOpen = false; callback() }
                        collapse?.let { FullscreenAction(Icons.Outlined.FullscreenExit, R.string.webapp_action_exit_fullscreen, onClick = action(it)) }
                        if (holder.isLoading) FullscreenAction(Icons.Outlined.Stop, R.string.webpreview_stop, onClick = action(holder::stopLoading))
                        else FullscreenAction(Icons.Outlined.Refresh, R.string.webpreview_reload, onClick = action(holder::reload))
                        FullscreenAction(Icons.Outlined.OpenInBrowser, R.string.webpreview_open_external,
                            onClick = action { openExternalFromSheet(context, holder) })
                        com.usesenko.app.publish.PublishPreviewMenuItems(publish, holder.notes) { menuOpen = false }
                        HorizontalDivider(Modifier.padding(horizontal = 12.dp, vertical = 4.dp), color = MaterialTheme.colorScheme.onSurface.copy(alpha = 0.12f))
                        FullscreenAction(Icons.Outlined.Close, R.string.webpreview_close, destructive = true, onClick = action(close))
                    }
                }
            }
        }
        LaunchedEffect(holder) { holder.startIfNeeded() }
    }
}

@Composable
private fun FullscreenAction(icon: ImageVector, label: Int, destructive: Boolean = false, onClick: () -> Unit) {
    Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).clickable(onClick = onClick).padding(12.dp),
        verticalAlignment = Alignment.CenterVertically) {
        Icon(icon, null, Modifier.size(SenkoIconSize.large), tint = if (destructive) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurfaceVariant)
        Spacer(Modifier.width(12.dp))
        Text(stringResource(label), style = SenkoType.emphasis(SenkoType.body),
            color = if (destructive) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurface)
    }
}

@Suppress("DEPRECATION")
@Composable
private fun FullscreenWindowAppearance() {
    val view = LocalView.current
    val dark = ChatColors.isDark
    DisposableEffect(view, dark) {
        val window = fullscreenDialogWindow(view)
        val controller = window?.let { WindowCompat.getInsetsController(it, it.decorView) }
        val oldStatusAppearance = controller?.isAppearanceLightStatusBars
        val oldNavigationAppearance = controller?.isAppearanceLightNavigationBars
        val oldStatusColor = window?.statusBarColor
        val oldNavigationColor = window?.navigationBarColor
        window?.statusBarColor = android.graphics.Color.TRANSPARENT
        window?.navigationBarColor = android.graphics.Color.TRANSPARENT
        controller?.isAppearanceLightStatusBars = false
        controller?.isAppearanceLightNavigationBars = !dark
        onDispose {
            if (oldStatusAppearance != null) controller?.isAppearanceLightStatusBars = oldStatusAppearance
            if (oldNavigationAppearance != null) controller?.isAppearanceLightNavigationBars = oldNavigationAppearance
            if (oldStatusColor != null) window?.statusBarColor = oldStatusColor
            if (oldNavigationColor != null) window?.navigationBarColor = oldNavigationColor
        }
    }
}

private fun fullscreenDialogWindow(view: View): Window? {
    var parent = view.parent
    while (parent != null) {
        if (parent is DialogWindowProvider) return parent.window
        parent = parent.parent
    }
    return null
}
