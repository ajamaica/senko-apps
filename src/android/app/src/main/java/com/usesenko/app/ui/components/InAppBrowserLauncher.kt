package com.usesenko.app.ui.components

import android.content.Context
import android.content.Intent
import android.net.Uri
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import com.usesenko.app.deeplink.DeepLinkCoordinator
import com.usesenko.app.logging.AppLogger
import com.usesenko.app.ui.preview.ArtifactPreviews
import com.usesenko.app.ui.preview.ArtifactStore
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/** Hands [url] to whichever app the system picks. A failure is logged and otherwise ignored. */
fun openExternalUrl(context: Context, url: String) {
    try {
        context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    } catch (e: Exception) {
        AppLogger.warning("InAppBrowser", "Unable to open external URL: ${e.javaClass.simpleName}")
    }
}

/** Shows the pinned artifact a widget tap asked for, in a preview sheet above [content]. */
@Composable
fun InAppBrowserHost(context: Context, content: @Composable () -> Unit) {
    var previewUrl by remember { mutableStateOf<String?>(null) }
    val pending by DeepLinkCoordinator.pendingArtifact.collectAsState()
    LaunchedEffect(pending) {
        val request = pending ?: return@LaunchedEffect
        val url = request.first?.let { id -> withContext(Dispatchers.IO) { pinnedUrl(context, id) } }
        if (url != null) previewUrl = url else AppLogger.warning("InAppBrowser", "Artifact tap matched no pinned item")
        // A tap that landed during the read is not ours to clear: its own run of this effect does.
        if (DeepLinkCoordinator.pendingArtifact.value === request) DeepLinkCoordinator.consumeArtifact()
    }
    content()
    // A pinned artifact the user tapped: their page.
    previewUrl?.let { url ->
        UrlPreviewSheet(url, fromRecord = false, thirdPartyCookies = !com.usesenko.app.publish.PublishedApps.isPublishedApp(context, url)) { previewUrl = null }
    }
}

private fun pinnedUrl(context: Context, id: String): String? =
    ArtifactStore(context).items.firstOrNull { ArtifactPreviews.id(it.url) == id }?.url
