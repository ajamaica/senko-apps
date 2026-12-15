package com.usesenko.app.publish

import com.usesenko.app.ui.direction.startsOnRight
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.net.Uri
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.height
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.CheckCircle
import androidx.compose.material.icons.outlined.Link
import androidx.compose.material.icons.outlined.Public
import androidx.compose.material.icons.outlined.Refresh
import androidx.compose.material.icons.outlined.Share
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import kotlinx.coroutines.delay
import androidx.compose.foundation.clickable
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDirection
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.ContentCopy
import androidx.compose.material.icons.outlined.OpenInBrowser
import androidx.compose.material.icons.outlined.Publish
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.produceState
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.style.TextOverflow
import com.usesenko.app.R
import com.usesenko.app.ui.components.SenkoCloseButton
import androidx.compose.material.icons.outlined.ErrorOutline
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoPassingNoteState
import com.usesenko.app.ui.components.SenkoMenuDivider
import com.usesenko.app.ui.components.SenkoSpinner
import com.usesenko.app.ui.theme.SenkoControl
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoOpacity
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoType
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** Publishing outlives the menu and the sheet it was started from, so it runs here, not in their scope. */
private val publishing = CoroutineScope(SupervisorJob() + Dispatchers.Default)

/** The publish state for the page a preview shows; null while it is being worked out or when there is none. */
@Composable
internal fun rememberPublishFromPreview(session: String?, url: String): PublishFromPreview? {
    val context = LocalContext.current.applicationContext
    val holder by produceState<PublishFromPreview?>(null, session, url) {
        value = withContext(Dispatchers.IO) { runCatching { PublishFromPreview.forPreview(context, session, url) }.getOrNull() }
    }
    return holder
}

/** The preview menu's publishing rows: Publish, or Update, Copy link and Open in browser. Nothing when hidden. */
@Composable
internal fun PublishPreviewMenuItems(model: PublishFromPreview?, notes: SenkoPassingNoteState, dismissMenu: () -> Unit) {
    model ?: return
    val state by model.state.collectAsState()
    val context = LocalContext.current
    // Link actions close the menu first, which would cancel anything launched in the menu's own
    // scope before the address had been fetched. They run in the same long-lived scope as a publish.
    val working = state is PublishFromPreview.State.Working
    val published = when (val shown = state) {
        PublishFromPreview.State.Hidden -> return
        PublishFromPreview.State.CanPublish -> false
        is PublishFromPreview.State.Published, is PublishFromPreview.State.Done -> true
        is PublishFromPreview.State.Working -> shown.updating
        is PublishFromPreview.State.Failed -> shown.published
    }
    val publish = { dismissMenu(); publishing.launch { model.publish() }; Unit }
    SenkoMenuDivider()
    if (!published) {
        PublishMenuRow(Icons.Outlined.Publish, R.string.publish_sheet_action_publish, enabled = !working, tag = "publish.menu.publish", onClick = publish)
    } else {
        PublishMenuRow(Icons.Outlined.Publish, R.string.publish_menu_update, enabled = !working, tag = "publish.menu.update", onClick = publish)
        PublishMenuRow(Icons.Outlined.ContentCopy, R.string.publish_copy_link, tag = "publish.menu.copy") {
            dismissMenu()
            publishing.launch(Dispatchers.Main) { withLink(context, model, notes) { copyLink(context, it, notes) } }
        }
        PublishMenuRow(Icons.Outlined.OpenInBrowser, R.string.publish_open_in_browser, tag = "publish.menu.open") {
            dismissMenu()
            publishing.launch(Dispatchers.Main) { withLink(context, model, notes) { openLink(context, it, notes) } }
        }
    }
}

/** Where the preview says how a publish is going and how it went. Takes no room when there is nothing to say. */
@Composable
internal fun PublishPreviewStatus(model: PublishFromPreview?, notes: SenkoPassingNoteState, modifier: Modifier = Modifier) {
    model ?: return
    val state by model.state.collectAsState()
    val context = LocalContext.current
    val shown = state
    // "Copied" belongs to the result it was tapped on: a new result starts without it.
    var copied by remember(shown) { mutableStateOf(false) }
    LaunchedEffect(copied) {
        if (copied) { delay(COPIED_SHOWN_MS); copied = false }
    }
    val url = (shown as? PublishFromPreview.State.Done)?.url
    PublishStatusBar(
        shown, copied, modifier,
        onOpen = { url?.let { openLink(context, it, notes) } },
        onCopy = { url?.let { copyLink(context, it, notes, quiet = true); copied = true } },
        onShare = { url?.let { shareLink(context, it, notes) } },
        onRetry = { publishing.launch { model.publish() } },
        onClose = model::dismissResult,
    )
}

private const val COPIED_SHOWN_MS = 2_000L

/** The bar for one state, with nothing of its own to remember, so every state can be put on screen as it is. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun PublishStatusBar(
    state: PublishFromPreview.State, copied: Boolean, modifier: Modifier = Modifier,
    onOpen: () -> Unit, onCopy: () -> Unit, onShare: () -> Unit, onRetry: () -> Unit, onClose: () -> Unit,
) {
    if (state !is PublishFromPreview.State.Working && state !is PublishFromPreview.State.Done && state !is PublishFromPreview.State.Failed) return
    Surface(modifier.fillMaxWidth().testTag("publish.status"), color = MaterialTheme.colorScheme.surfaceContainerHigh) {
        if (state is PublishFromPreview.State.Working) {
            Row(Modifier.padding(horizontal = SenkoSpace.s16, vertical = SenkoSpace.s8).heightIn(min = SenkoControl.hitArea), verticalAlignment = Alignment.CenterVertically) {
                SenkoSpinner(size = SenkoControl.Spinner.small)
                Spacer(Modifier.width(SenkoSpace.s12))
                Text(
                    stringResource(if (state.updating) R.string.publish_status_updating else R.string.publish_status_publishing),
                    Modifier.weight(1f), style = MaterialTheme.typography.bodyMedium,
                )
            }
            return@Surface
        }
        Box {
            // The first line keeps clear of the ✕, which sits in the top trailing corner.
            Column(Modifier.fillMaxWidth().padding(start = SenkoSpace.s16, end = SenkoSpace.s16, top = SenkoSpace.s4, bottom = SenkoSpace.s12)) {
                when (state) {
                    is PublishFromPreview.State.Done -> {
                        Row(Modifier.heightIn(min = SenkoControl.hitArea).padding(end = SenkoSpace.s32 + SenkoSpace.s8), verticalAlignment = Alignment.CenterVertically) {
                            Icon(Icons.Outlined.CheckCircle, contentDescription = null, Modifier.size(SenkoIconSize.control), tint = MaterialTheme.colorScheme.primary)
                            Spacer(Modifier.width(SenkoSpace.s8))
                            Text(
                                stringResource(if (state.updated) R.string.publish_status_updated else R.string.publish_status_done),
                                Modifier.testTag("publish.status.title"), style = MaterialTheme.typography.titleSmall,
                                color = MaterialTheme.colorScheme.onSurface,
                            )
                        }
                        state.url?.let { url ->
                            Text(
                                url.removePrefix("https://"), Modifier.fillMaxWidth().testTag("publish.status.host"),
                                style = MaterialTheme.typography.bodyMedium.ofOwnersText(), color = MaterialTheme.colorScheme.onSurfaceVariant,
                                maxLines = 1, overflow = TextOverflow.MiddleEllipsis,
                            )
                            Spacer(Modifier.height(SenkoSpace.s12))
                            FlowRow(horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s8), verticalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
                                SenkoActionButton(stringResource(R.string.published_apps_open), Icons.Outlined.Public, onOpen,
                                    modifier = Modifier.testTag("publish.status.open"))
                                SenkoActionButton(
                                    stringResource(if (copied) R.string.voice_copied else R.string.publish_copy_link),
                                    if (copied) Icons.Outlined.Check else Icons.Outlined.Link, onCopy,
                                    kind = SenkoActionKind.Secondary, modifier = Modifier.testTag("publish.status.copy"),
                                )
                                SenkoActionButton(stringResource(R.string.common_share), Icons.Outlined.Share, onShare,
                                    kind = SenkoActionKind.Secondary, modifier = Modifier.testTag("publish.status.share"))
                            }
                        }
                    }
                    is PublishFromPreview.State.Failed -> {
                        // The backend's own words: they say what to fix.
                        Text(
                            state.message, Modifier.padding(top = SenkoSpace.s14, end = SenkoSpace.s32 + SenkoSpace.s8),
                            style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.error,
                        )
                        Spacer(Modifier.height(SenkoSpace.s12))
                        SenkoActionButton(stringResource(R.string.publish_try_again), Icons.Outlined.Refresh, onRetry,
                            kind = SenkoActionKind.Secondary, modifier = Modifier.testTag("publish.status.retry"))
                    }
                    else -> Unit
                }
            }
            SenkoCloseButton(onClick = onClose, modifier = Modifier.align(Alignment.TopEnd).padding(top = SenkoSpace.s4, end = SenkoSpace.s4).testTag("publish.status.close"))
        }
    }
}

/**
 * For an app's name and address, which are the owner's own text and not the interface's: each is
 * laid out in the direction of its own letters and still sits on the leading side of the screen.
 * Without this an address in an Arabic interface is cut at its start instead of ellipsized.
 */
@Composable
internal fun TextStyle.ofOwnersText(): TextStyle = copy(
    textDirection = TextDirection.Content,
    textAlign = if (LocalLayoutDirection.current.startsOnRight) TextAlign.Right else TextAlign.Left,
)

/** A row of a publish menu (a [com.usesenko.app.ui.components.SenkoMenu]): icon and label, the whole row tappable. */
@Composable
internal fun PublishMenuRow(image: ImageVector, label: Int, enabled: Boolean = true, tag: String, destructive: Boolean = false, onClick: () -> Unit) {
    Row(
        Modifier.fillMaxWidth().heightIn(min = SenkoControl.hitArea).alpha(if (enabled) 1f else SenkoOpacity.disabled)
            .clickable(enabled = enabled, role = Role.Button, onClick = onClick).padding(SenkoSpace.s12).testTag(tag),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(image, null, Modifier.size(SenkoIconSize.large), tint = if (destructive) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurfaceVariant)
        Spacer(Modifier.width(SenkoSpace.s12))
        Text(
            stringResource(label), style = SenkoType.emphasis(SenkoType.body),
            color = if (destructive) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurface,
        )
    }
}

private suspend fun withLink(context: Context, model: PublishFromPreview, notes: SenkoPassingNoteState, use: (String) -> Unit) {
    val link = try {
        withContext(Dispatchers.IO) { model.link() }
    } catch (e: CancellationException) {
        throw e
    } catch (e: Exception) {
        notes.show(e.message ?: context.getString(R.string.published_apps_unavailable), Icons.Outlined.ErrorOutline)
        return
    }
    if (link != null) use(link) else notes.show(context.getString(R.string.published_apps_no_address), Icons.Outlined.ErrorOutline)
}

/** [quiet] when the button that was tapped says "Copied" itself. */
internal fun copyLink(context: Context, url: String, notes: SenkoPassingNoteState, quiet: Boolean = false) {
    context.getSystemService(ClipboardManager::class.java)?.setPrimaryClip(ClipData.newPlainText(url, url))
    // Android 13 and later show their own "copied" note.
    if (!quiet && android.os.Build.VERSION.SDK_INT < 33) notes.show(context.getString(R.string.publish_link_copied), Icons.Outlined.ContentCopy)
}

/** The system share sheet, with the address as plain text. */
internal fun shareLink(context: Context, url: String, notes: SenkoPassingNoteState) {
    val send = Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, url)
    runCatching { context.startActivity(Intent.createChooser(send, null).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) }
        .onFailure { notes.show(context.getString(R.string.webpreview_open_external_failed), Icons.Outlined.ErrorOutline) }
}

internal fun openLink(context: Context, url: String, notes: SenkoPassingNoteState) {
    runCatching { context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) }
        .onFailure { notes.show(context.getString(R.string.webpreview_open_external_failed), Icons.Outlined.ErrorOutline) }
}
