package com.usesenko.app.publish

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Link
import androidx.compose.material.icons.outlined.OpenInBrowser
import androidx.compose.material.icons.outlined.Public
import androidx.compose.material.icons.outlined.Share
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.vectorResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import com.usesenko.app.R
import com.usesenko.app.ui.components.SenkoActionArrangement
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoActionSize
import com.usesenko.app.ui.components.SenkoMenu
import com.usesenko.app.ui.components.SenkoPassingNoteState
import com.usesenko.app.ui.theme.SenkoBorder
import com.usesenko.app.ui.theme.SenkoControl
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoType
import com.usesenko.app.ui.components.UrlPreviewSheet

/** How many apps Home lists; the rest are behind "View all". */
private const val HOME_ROWS = 3

/**
 * Home's "On the web": the owner's published apps, newest first. Draws nothing until there is at
 * least one, and never a spinner or an error: the list is whatever [PublishedAppsHomeStore] last had.
 */
@Composable
internal fun HomePublishedApps(onViewAll: () -> Unit, notes: SenkoPassingNoteState, modifier: Modifier = Modifier) {
    val context = LocalContext.current
    val store = remember(context) { PublishedAppsHomeStore.get(context) }
    val apps by store.apps.collectAsState()
    val owner = LocalLifecycleOwner.current
    // Every time Home is in front again; the store itself keeps it to once a minute.
    LaunchedEffect(owner, store) {
        owner.lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) { store.homeVisible() }
    }
    var opened by remember { mutableStateOf<String?>(null) }
    HomePublishedAppsSection(apps, notes, onViewAll = onViewAll, onOpen = { opened = it }, modifier = modifier)
    // The same in-app preview Home opens a pinned page in.
    opened?.let { url -> UrlPreviewSheet(url, fromRecord = false, thirdPartyCookies = false) { opened = null } }
}

/** The section for a given list, so it can be put on screen with made-up apps. */
@Composable
internal fun HomePublishedAppsSection(
    apps: List<PublishedAppsModel.App>, notes: SenkoPassingNoteState, onViewAll: () -> Unit, onOpen: (String) -> Unit,
    modifier: Modifier = Modifier,
) {
    val shown = apps.filter { it.url != null }.take(HOME_ROWS)
    if (shown.isEmpty()) return
    Column(modifier.fillMaxWidth().testTag("home.published")) {
        HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            Text(
                stringResource(R.string.home_published_title), Modifier.weight(1f).semantics { heading() },
                style = SenkoType.emphasis(SenkoType.footnote),
                color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis,
            )
            SenkoActionButton(stringResource(R.string.home_artifacts_view_all), ImageVector.vectorResource(R.drawable.home_chevron),
                onViewAll, kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact,
                arrangement = SenkoActionArrangement.Forward, fullWidth = false, modifier = Modifier.testTag("home.published.viewAll"))
        }
        shown.forEach { app -> key(app.id) { HomePublishedAppRow(app, notes, onOpen) } }
        Spacer(Modifier.size(SenkoSpace.s6))
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun HomePublishedAppRow(app: PublishedAppsModel.App, notes: SenkoPassingNoteState, onOpen: (String) -> Unit) {
    val url = app.url ?: return
    val context = LocalContext.current
    var menu by remember { mutableStateOf(false) }
    val live = app.status == PublishedAppsModel.Status.LIVE
    Box {
        Row(
            Modifier.fillMaxWidth().heightIn(min = SenkoControl.hitArea)
                .combinedClickable(
                    onClick = { onOpen(url) }, onLongClick = { menu = true },
                    onLongClickLabel = stringResource(R.string.webpreview_more),
                )
                .padding(vertical = SenkoSpace.s6).testTag("home.published.row"),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Box(
                Modifier.size(36.dp).background(MaterialTheme.colorScheme.surfaceContainer, RoundedCornerShape(SenkoRadius.md))
                    .border(SenkoBorder.hairline, MaterialTheme.colorScheme.outlineVariant, RoundedCornerShape(SenkoRadius.md)),
                contentAlignment = Alignment.Center,
            ) {
                Icon(
                    Icons.Outlined.Public, contentDescription = null, Modifier.size(SenkoIconSize.control),
                    tint = if (live) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
            Spacer(Modifier.width(SenkoSpace.s12))
            Column(Modifier.weight(1f)) {
                Text(
                    app.name, Modifier.fillMaxWidth(), style = SenkoType.emphasis(SenkoType.body).ofOwnersText(),
                    color = MaterialTheme.colorScheme.onSurface, maxLines = 1, overflow = TextOverflow.Ellipsis,
                )
                Text(
                    url.removePrefix("https://"), Modifier.fillMaxWidth(), style = SenkoType.footnote.ofOwnersText(),
                    color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.MiddleEllipsis,
                )
            }
            if (!live) {
                Spacer(Modifier.width(SenkoSpace.s12))
                Text(
                    stringResource(if (app.status == PublishedAppsModel.Status.TAKEN_DOWN) R.string.published_apps_status_taken_down else R.string.published_apps_status_paused),
                    style = SenkoType.micro, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1,
                )
            }
        }
        SenkoMenu(expanded = menu, onDismissRequest = { menu = false }) {
            PublishMenuRow(Icons.Outlined.OpenInBrowser, R.string.webpreview_open_in_browser, tag = "home.published.menu.open") { menu = false; openLink(context, url, notes) }
            PublishMenuRow(Icons.Outlined.Link, R.string.publish_copy_link, tag = "home.published.menu.copy") { menu = false; copyLink(context, url, notes) }
            PublishMenuRow(Icons.Outlined.Share, R.string.common_share, tag = "home.published.menu.share") { menu = false; shareLink(context, url, notes) }
        }
    }
}
