package com.usesenko.app.ui.browser

import com.usesenko.app.ui.theme.senkoItemMotion
import androidx.compose.foundation.Image
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.runtime.*
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.Bookmark
import androidx.compose.material.icons.outlined.BookmarkBorder
import androidx.compose.material.icons.outlined.Bookmarks
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material.icons.outlined.DesktopWindows
import androidx.compose.material.icons.outlined.Download
import androidx.compose.material.icons.outlined.FindInPage
import androidx.compose.material.icons.outlined.History
import androidx.compose.material.icons.outlined.PhoneAndroid
import androidx.compose.material.icons.outlined.Settings
import androidx.compose.material.icons.outlined.Share
import androidx.compose.material.icons.outlined.TextFields
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.res.painterResource
import androidx.compose.material.icons.outlined.Forum
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.browser.BrowserBookmark
import com.usesenko.app.browser.BrowserTabPool
import com.usesenko.app.ui.components.SenkoIconButton
import com.usesenko.app.ui.components.SenkoSectionEmpty
import com.usesenko.app.ui.theme.SenkoBorder
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoRadius
import kotlinx.coroutines.launch

private val GroupShape = RoundedCornerShape(SenkoRadius.lg)

/**
 * The ≡ menu: quick tiles (New Tab, Ask Senko, which opens the panel, Settings), page actions, then bookmarks / history /
 * downloads and, in the Home browser, Chats ([onChats]).
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun BrowserMenuSheet(
    title: String?,
    host: String?,
    hasPage: Boolean,
    isBookmarked: Boolean,
    isDesktop: Boolean,
    canAddTab: Boolean,
    downloadCount: Int,
    onNewTab: () -> Unit,
    onAskSenko: (() -> Unit)?,
    onSettings: () -> Unit,
    onToggleBookmark: () -> Unit,
    onShare: () -> Unit,
    onFind: () -> Unit,
    onZoom: () -> Unit,
    onToggleDesktop: () -> Unit,
    onBookmarks: () -> Unit,
    onHistory: () -> Unit,
    onDownloads: () -> Unit,
    onDismiss: () -> Unit,
    /** The chat list (the Home browser): the browser closes on it. */
    onChats: (() -> Unit)? = null,
    // Off while Senko is browsing: clearing would close the tab it is using.
    canClearData: Boolean = true,
    onClearData: () -> Unit = {},
) {
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    val scope = rememberCoroutineScope()
    // Animate the sheet away, then run the action (which may open another sheet).
    fun pick(action: () -> Unit): () -> Unit = {
        scope.launch { sheetState.hide() }.invokeOnCompletion { onDismiss(); action() }
    }

    ModalBottomSheet(onDismissRequest = onDismiss, sheetState = sheetState) {
        Column(
            Modifier
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 16.dp)
                .padding(bottom = 16.dp)
                .navigationBarsPadding(),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                SiteTile(host ?: "senko", size = 48.dp)
                Column(Modifier.weight(1f).padding(horizontal = 14.dp)) {
                    Text(
                        title ?: host ?: stringResource(R.string.browser_title),
                        style = MaterialTheme.typography.titleMedium,
                        fontWeight = FontWeight.SemiBold,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    if (host != null) {
                        Text(host, style = MaterialTheme.typography.bodyMedium,
                            color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                }
                com.usesenko.app.ui.components.SenkoCloseButton(pick {})
            }

            Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                val tile = Modifier.weight(1f)
                MenuTile(stringResource(R.string.browser_new_tab), tile, enabled = canAddTab, onClick = pick(onNewTab)) {
                    Icon(Icons.Outlined.Add, contentDescription = null)
                }
                if (onAskSenko != null) {
                    MenuTile(stringResource(R.string.browser_ask_senko), tile.testTag("browser.menu.askSenko"), onClick = pick(onAskSenko)) {
                        AskSenkoIcon(contentDescription = null)
                    }
                }
                MenuTile(stringResource(R.string.settings_title), tile, onClick = pick(onSettings)) {
                    Icon(Icons.Outlined.Settings, contentDescription = null)
                }
            }

            if (hasPage) {
                MenuGroup {
                    MenuRow(
                        if (isBookmarked) Icons.Outlined.Bookmark else Icons.Outlined.BookmarkBorder,
                        stringResource(if (isBookmarked) R.string.browser_remove_bookmark else R.string.browser_add_bookmark),
                        onClick = pick(onToggleBookmark),
                    )
                    MenuRow(Icons.Outlined.Share, stringResource(R.string.browser_share), onClick = pick(onShare))
                    MenuRow(Icons.Outlined.FindInPage, stringResource(R.string.browser_find_in_page), onClick = pick(onFind))
                    MenuRow(Icons.Outlined.TextFields, stringResource(R.string.browser_zoom), onClick = pick(onZoom))
                    MenuRow(
                        if (isDesktop) Icons.Outlined.PhoneAndroid else Icons.Outlined.DesktopWindows,
                        stringResource(if (isDesktop) R.string.browser_mobile_site else R.string.browser_desktop_site),
                        onClick = pick(onToggleDesktop),
                        last = true,
                    )
                }
            }

            MenuGroup {
                MenuRow(Icons.Outlined.Bookmarks, stringResource(R.string.browser_bookmarks), onClick = pick(onBookmarks))
                MenuRow(Icons.Outlined.History, stringResource(R.string.browser_history_action), onClick = pick(onHistory))
                MenuRow(
                    Icons.Outlined.Download,
                    stringResource(R.string.browser_downloads_title),
                    trailing = downloadCount.takeIf { it > 0 }?.toString(),
                    onClick = pick(onDownloads),
                    last = onChats == null,
                )
                if (onChats != null) {
                    MenuRow(Icons.Outlined.Forum, stringResource(R.string.browser_chats), onClick = pick(onChats), last = true,
                        modifier = Modifier.testTag("browser.menu.chats"))
                }
            }

            // Destructive and rare, so it lives at the end of the menu rather than in the toolbar.
            MenuGroup {
                MenuRow(Icons.Outlined.Delete, stringResource(R.string.browser_fire), onClick = pick(onClearData),
                    last = true, enabled = canClearData, tint = MaterialTheme.colorScheme.error,
                    modifier = Modifier.testTag("browser.clearData"))
            }
        }
    }
}

@Composable
private fun MenuTile(
    label: String,
    modifier: Modifier,
    enabled: Boolean = true,
    onClick: () -> Unit,
    icon: @Composable () -> Unit,
) {
    Column(
        modifier
            .clip(GroupShape)
            .background(MaterialTheme.colorScheme.surfaceContainerHigh)
            .clickable(enabled = enabled, onClick = onClick)
            .heightIn(min = 88.dp)
            .padding(vertical = 14.dp, horizontal = 8.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterVertically),
    ) {
        val alpha = if (enabled) 1f else 0.38f
        androidx.compose.runtime.CompositionLocalProvider(
            androidx.compose.material3.LocalContentColor provides MaterialTheme.colorScheme.onSurface.copy(alpha = alpha),
        ) {
            icon()
            Text(label, style = MaterialTheme.typography.labelLarge, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
}

@Composable
private fun MenuGroup(content: @Composable ColumnScope.() -> Unit) {
    Column(Modifier.fillMaxWidth().clip(GroupShape).background(MaterialTheme.colorScheme.surfaceContainerHigh), content = content)
}

@Composable
private fun MenuRow(
    icon: ImageVector,
    label: String,
    onClick: () -> Unit,
    trailing: String? = null,
    last: Boolean = false,
    enabled: Boolean = true,
    tint: androidx.compose.ui.graphics.Color = androidx.compose.ui.graphics.Color.Unspecified,
    modifier: Modifier = Modifier,
) {
    val color = (if (tint == androidx.compose.ui.graphics.Color.Unspecified) androidx.compose.material3.LocalContentColor.current else tint)
        .copy(alpha = if (enabled) 1f else 0.38f)
    Row(
        modifier
            .fillMaxWidth()
            .clickable(enabled = enabled, onClick = onClick)
            .heightIn(min = 56.dp)
            .padding(horizontal = 16.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(16.dp),
    ) {
        Icon(icon, contentDescription = null, tint = color)
        Text(label, style = MaterialTheme.typography.bodyLarge, modifier = Modifier.weight(1f), color = color)
        if (trailing != null) {
            Text(trailing, style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.primary)
        }
    }
    if (!last) HorizontalDivider(Modifier.padding(start = 56.dp))
}

/** Open tabs: tap to switch, X to close, plus New Tab. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun BrowserTabsSheet(tabPool: BrowserTabPool, selectedTabId: Int, onDismiss: () -> Unit) {
    val tabs = tabPool.tabs.collectAsState().value
    val scope = rememberCoroutineScope()
    ModalBottomSheet(onDismissRequest = onDismiss, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true), containerColor = MaterialTheme.colorScheme.background) {
        Column(Modifier.fillMaxWidth().padding(horizontal = 18.dp).padding(bottom = 16.dp).navigationBarsPadding(), verticalArrangement = Arrangement.spacedBy(16.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                com.usesenko.app.ui.components.SenkoCloseButton(onDismiss)
                Text(stringResource(R.string.browser_tabs_title), Modifier.weight(1f), textAlign = androidx.compose.ui.text.style.TextAlign.Center, style = MaterialTheme.typography.titleMedium)
                com.usesenko.app.ui.components.SenkoCircleButton(Icons.Outlined.Add, stringResource(R.string.browser_new_tab),
                    { scope.launch { tabPool.newTabFromUI(); onDismiss() } }, enabled = tabs.size < BrowserTabPool.MAX_TABS && !tabPool.isAgentBusy)
            }
            LazyVerticalGrid(columns = GridCells.Adaptive(148.dp), horizontalArrangement = Arrangement.spacedBy(12.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
                items(tabs, key = { it.id }) { tab ->
                    val url = tab.manager.currentURL.collectAsState().value
                    val title = tab.manager.pageTitle.collectAsState().value
                    val loading = tab.manager.isLoading.collectAsState().value
                    val host = BrowserInputResolver.displayHost(url)
                    val selectedTab = tab.id == selectedTabId
                    var preview by remember(tab.id, url) { mutableStateOf<android.graphics.Bitmap?>(null) }
                    LaunchedEffect(tab.id, url, loading) { if (!loading && url.isNotBlank() && url != "about:blank") preview = tab.manager.tabPreview() }
                    Box(Modifier.senkoItemMotion(this).clip(RoundedCornerShape(SenkoRadius.md)).background(MaterialTheme.colorScheme.surfaceContainer)
                        .border(if(selectedTab) SenkoBorder.strong else SenkoBorder.regular, if(selectedTab) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.outlineVariant, RoundedCornerShape(SenkoRadius.md))) {
                        val senkoUsing = stringResource(R.string.browser_tab_senko_using)
                        Column(Modifier.fillMaxWidth().clickable(enabled = !tabPool.isAgentBusy) { tabPool.selectTab(tab.id); onDismiss() }.semantics {
                            selected = selectedTab
                            if (tab.inUse) stateDescription = senkoUsing
                        }) {
                            Box(Modifier.fillMaxWidth().aspectRatio(1f).clip(RoundedCornerShape(topStart = SenkoRadius.md, topEnd = SenkoRadius.md)).background(MaterialTheme.colorScheme.surfaceContainerHigh), contentAlignment = Alignment.Center) {
                                if (preview != null) Image(preview!!.asImageBitmap(), null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop, alignment = Alignment.TopCenter)
                                else SiteTile(host ?: "+", size = 40.dp)
                                // Senko is on this tab (spec 2026-11-25 §4.5): the ember mark and "Senko" over the preview.
                                if (tab.inUse) SenkoTabBadge(Modifier.align(Alignment.TopStart).padding(6.dp))
                            }
                            Column(Modifier.padding(10.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                                Text(title.takeUnless { it.isBlank() || it == "about:blank" } ?: host ?: stringResource(R.string.browser_new_tab), style = MaterialTheme.typography.labelLarge, maxLines = 2, overflow = TextOverflow.Ellipsis)
                                Text(host ?: stringResource(R.string.browser_new_tab), style = MaterialTheme.typography.bodySmall, maxLines = 1, color = MaterialTheme.colorScheme.onSurfaceVariant, overflow = TextOverflow.Ellipsis)
                            }
                        }
                        com.usesenko.app.ui.components.SenkoCircleButton(Icons.Outlined.Close, stringResource(R.string.browser_close_tab),
                            { scope.launch { tabPool.closeTabFromUI(tab.id); if(tabPool.tabs.value.isEmpty()) tabPool.ensureTabForUI() } },
                            Modifier.align(Alignment.TopEnd).padding(4.dp).testTag("browser.closeTab.${tab.id}"), enabled = !tabPool.isAgentBusy)
                    }
                }
            }
        }
    }
}

/** The tab switcher's badge on the tab Senko is using: read through the card's state, so hidden from TalkBack itself. */
@Composable
private fun SenkoTabBadge(modifier: Modifier) {
    Row(
        modifier.clip(RoundedCornerShape(50)).background(MaterialTheme.colorScheme.surface)
            .border(SenkoBorder.hairline, MaterialTheme.colorScheme.outlineVariant, RoundedCornerShape(50))
            .padding(horizontal = 8.dp, vertical = 4.dp).clearAndSetSemantics {},
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        Icon(painterResource(R.drawable.senko_mark), null, Modifier.size(SenkoIconSize.small), tint = MaterialTheme.colorScheme.primary)
        Text(stringResource(R.string.browser_tab_senko), style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.primary)
    }
}

/** Saved bookmarks: tap to open, trash to remove. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun BrowserBookmarksSheet(
    bookmarks: List<BrowserBookmark>,
    onOpen: (String) -> Unit,
    onDelete: (BrowserBookmark) -> Unit,
    onDismiss: () -> Unit,
) {
    ModalBottomSheet(onDismissRequest = onDismiss, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)) {
        Column(
            Modifier
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 16.dp)
                .padding(bottom = 16.dp)
                .navigationBarsPadding(),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Text(stringResource(R.string.browser_bookmarks), style = MaterialTheme.typography.titleLarge)
            if (bookmarks.isEmpty()) {
                SenkoSectionEmpty(title = stringResource(R.string.browser_no_bookmarks), modifier = Modifier.fillMaxWidth())
            } else {
                MenuGroup {
                    bookmarks.forEachIndexed { index, bookmark ->
                        val host = BrowserInputResolver.displayHost(bookmark.url) ?: bookmark.url
                        Row(
                            Modifier
                                .fillMaxWidth()
                                .clickable { onOpen(bookmark.url) }
                                .heightIn(min = 64.dp)
                                .padding(start = 16.dp, end = 4.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(14.dp),
                        ) {
                            SiteTile(host, size = 36.dp)
                            Column(Modifier.weight(1f)) {
                                Text(bookmark.title.ifBlank { host }, style = MaterialTheme.typography.bodyLarge,
                                    maxLines = 1, overflow = TextOverflow.Ellipsis)
                                Text(host, style = MaterialTheme.typography.bodySmall,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1)
                            }
                            SenkoIconButton(Icons.Outlined.Delete, stringResource(R.string.browser_delete_bookmark), { onDelete(bookmark) },
                                selected = null)
                        }
                        if (index < bookmarks.lastIndex) HorizontalDivider()
                    }
                }
            }
            Spacer(Modifier.height(8.dp))
        }
    }
}
