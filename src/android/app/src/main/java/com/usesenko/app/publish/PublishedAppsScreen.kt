package com.usesenko.app.publish

import com.usesenko.app.ui.components.SenkoCloseButton
import androidx.compose.material.icons.outlined.Link
import androidx.compose.material.icons.outlined.MoreHoriz
import androidx.compose.material.icons.outlined.Share
import com.usesenko.app.ui.components.SenkoCircleButton
import com.usesenko.app.ui.components.SenkoMenu
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowForward
import androidx.compose.material.icons.outlined.CloudOff
import androidx.compose.material.icons.outlined.DeleteOutline
import androidx.compose.material.icons.outlined.Pause
import androidx.compose.material.icons.outlined.PlayArrow
import androidx.compose.material.icons.outlined.Public
import androidx.compose.material.icons.outlined.Refresh
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.viewmodel.compose.viewModel
import com.usesenko.app.R
import com.usesenko.app.managed.SenkoSubscriptionSheet
import com.usesenko.app.ui.components.SenkoActionArrangement
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoBadge
import com.usesenko.app.ui.components.SenkoSpinner
import com.usesenko.app.ui.components.SenkoTone
import com.usesenko.app.ui.settings.kit.LocalSettingsNotes
import com.usesenko.app.ui.theme.SenkoControl
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.components.SenkoSectionEmpty
import com.usesenko.app.ui.settings.kit.SettingsGroup
import com.usesenko.app.ui.settings.kit.SettingsPage
import com.usesenko.app.ui.settings.kit.SettingsPageText

/** Settings › Published apps. */
@Composable
fun PublishedAppsScreen(onBack: () -> Unit, viewModel: PublishedAppsViewModel = viewModel(), fromHome: Boolean = false) {
    val state by viewModel.model.state.collectAsState()
    val busy by viewModel.model.busy.collectAsState()
    val errors by viewModel.model.rowError.collectAsState()
    val refreshing by viewModel.refreshing.collectAsState()
    PublishedAppsContent(
        state, busy, errors, refreshing, onBack, fromHome = fromHome,
        onRefresh = viewModel::refresh, onPause = viewModel::pause, onResume = viewModel::resume, onDelete = viewModel::delete,
    )
}

/** The screen without its view model, so every state can be put on screen as it is. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun PublishedAppsContent(
    state: PublishedAppsModel.State,
    busy: Set<String>,
    errors: Map<String, String>,
    refreshing: Boolean,
    onBack: () -> Unit,
    onRefresh: () -> Unit,
    onPause: (String) -> Unit,
    onResume: (String) -> Unit,
    onDelete: (String) -> Unit,
    /** The row whose More menu is open from the start: for the debug playground's screenshots. */
    menuOpenFor: String? = null,
    fromHome: Boolean = false,
) {
    var showPlans by remember { mutableStateOf(false) }
    // The page does not scroll itself: the list does, so pulling it down can refresh.
    SettingsPage(title = stringResource(R.string.published_apps_title), onBack = onBack, scrollable = false,
        navigationIcon = if (fromHome) ({ SenkoCloseButton(onBack) }) else null) {
        PullToRefreshBox(isRefreshing = refreshing && state !is PublishedAppsModel.State.Loading, onRefresh = onRefresh, modifier = Modifier.weight(1f).fillMaxWidth()) {
            Column(
                Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(bottom = 24.dp).testTag("publishedApps"),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                when (state) {
                    PublishedAppsModel.State.Loading -> Box(Modifier.fillMaxWidth().padding(top = 96.dp), contentAlignment = Alignment.Center) {
                        SenkoSpinner()
                    }
                    is PublishedAppsModel.State.Unavailable -> SenkoSectionEmpty(
                        // One plain line; the backend's wording when it had any.
                        title = state.message.ifBlank { stringResource(R.string.published_apps_unavailable) },
                        icon = Icons.Outlined.CloudOff,
                        modifier = Modifier.padding(top = 48.dp),
                        action = { SenkoActionButton(stringResource(R.string.retry), Icons.Outlined.Refresh, onRefresh, kind = SenkoActionKind.Secondary) },
                    )
                    PublishedAppsModel.State.NoSubscription -> SenkoSectionEmpty(
                        title = stringResource(R.string.published_apps_no_subscription_title),
                        message = stringResource(R.string.published_apps_no_subscription_message),
                        icon = Icons.Outlined.Public,
                        modifier = Modifier.padding(top = 48.dp),
                        action = {
                            SenkoActionButton(stringResource(R.string.view_plans), Icons.AutoMirrored.Outlined.ArrowForward, { showPlans = true },
                                arrangement = SenkoActionArrangement.Forward, fullWidth = false)
                        },
                    )
                    is PublishedAppsModel.State.Loaded -> if (state.apps.isEmpty()) SenkoSectionEmpty(
                        title = stringResource(R.string.published_apps_empty_title),
                        message = stringResource(R.string.published_apps_empty_message),
                        icon = Icons.Outlined.Public,
                        modifier = Modifier.padding(top = 48.dp),
                    ) else {
                        if (!state.canPublish) SettingsPageText(stringResource(R.string.published_apps_no_subscription_title))
                        SettingsGroup(
                            // Without a plan the limit is zero, and "3 of 0" would only confuse.
                            header = if (state.limit > 0) stringResource(R.string.published_apps_count, state.apps.size, state.limit) else null,
                        ) {
                            Column {
                                state.apps.forEachIndexed { index, app ->
                                    if (index > 0) HorizontalDivider(Modifier.padding(horizontal = SenkoSpace.s16), color = MaterialTheme.colorScheme.outlineVariant)
                                    PublishedAppRow(app, busy = app.id in busy, error = errors[app.id], onPause, onResume, onDelete, menuOpenAtStart = app.id == menuOpenFor)
                                }
                            }
                        }
                    }
                }
            }
        }
    }
    if (showPlans) SenkoSubscriptionSheet(onDismiss = { showPlans = false; onRefresh() })
}

@Composable
private fun PublishedAppRow(
    app: PublishedAppsModel.App, busy: Boolean, error: String?,
    onPause: (String) -> Unit, onResume: (String) -> Unit, onDelete: (String) -> Unit,
    menuOpenAtStart: Boolean = false,
) {
    val context = LocalContext.current
    val notes = LocalSettingsNotes.current
    var menu by remember { mutableStateOf(menuOpenAtStart) }
    val url = app.url
    Column(Modifier.fillMaxWidth().padding(horizontal = SenkoSpace.s16, vertical = SenkoSpace.s14).testTag("publishedApps.row")) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            // The name gives way to the pill, never the other way round.
            Text(
                app.name, Modifier.weight(1f, fill = false), style = MaterialTheme.typography.titleMedium.ofOwnersText(),
                color = MaterialTheme.colorScheme.onSurface, maxLines = 2, overflow = TextOverflow.Ellipsis,
            )
            Spacer(Modifier.width(SenkoSpace.s8))
            PublishedAppStatusBadge(app.status)
            if (busy) {
                Spacer(Modifier.width(SenkoSpace.s12))
                SenkoSpinner(size = SenkoControl.Spinner.small)
            }
        }
        Spacer(Modifier.height(SenkoSpace.s2))
        Text(
            url?.removePrefix("https://") ?: stringResource(R.string.published_apps_no_address),
            style = MaterialTheme.typography.bodyMedium.ofOwnersText(), maxLines = 1, overflow = TextOverflow.MiddleEllipsis,
            color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.fillMaxWidth(),
        )
        if (error != null) {
            Spacer(Modifier.height(SenkoSpace.s6))
            Text(error, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.error)
        }
        Spacer(Modifier.height(SenkoSpace.s12))
        Row(verticalAlignment = Alignment.CenterVertically) {
            SenkoActionButton(stringResource(R.string.published_apps_open), Icons.Outlined.Public, { url?.let { openLink(context, it, notes) } },
                enabled = url != null, modifier = Modifier.testTag("publishedApps.open"))
            Spacer(Modifier.weight(1f))
            // Nothing to offer: a taken-down app that never had an address.
            if (url != null || app.canChange) Box {
                SenkoCircleButton(
                    Icons.Outlined.MoreHoriz, stringResource(R.string.webpreview_more), onClick = { menu = true },
                    modifier = Modifier.testTag("publishedApps.more"),
                )
                SenkoMenu(expanded = menu, onDismissRequest = { menu = false }, alignEnd = true) {
                    if (url != null) {
                        PublishMenuRow(Icons.Outlined.Link, R.string.publish_copy_link, tag = "publishedApps.menu.copy") { menu = false; copyLink(context, url, notes) }
                        PublishMenuRow(Icons.Outlined.Share, R.string.common_share, tag = "publishedApps.menu.share") { menu = false; shareLink(context, url, notes) }
                    }
                    // A taken-down app can only be looked at.
                    if (app.canChange) {
                        if (app.status == PublishedAppsModel.Status.LIVE) {
                            PublishMenuRow(Icons.Outlined.Pause, R.string.published_apps_pause, enabled = !busy, tag = "publishedApps.menu.pause") { menu = false; onPause(app.id) }
                        } else {
                            PublishMenuRow(Icons.Outlined.PlayArrow, R.string.published_apps_resume, enabled = !busy, tag = "publishedApps.menu.resume") { menu = false; onResume(app.id) }
                        }
                        PublishMenuRow(Icons.Outlined.DeleteOutline, R.string.common_delete, enabled = !busy, tag = "publishedApps.menu.delete", destructive = true) { menu = false; onDelete(app.id) }
                    }
                }
            }
        }
    }
}

/** Live is active (ember); paused and plan ended are neutral, as before; taken down failed (error). */
@Composable
internal fun PublishedAppStatusBadge(status: PublishedAppsModel.Status, modifier: Modifier = Modifier) {
    val tone = when (status) {
        PublishedAppsModel.Status.LIVE -> SenkoTone.Ember
        PublishedAppsModel.Status.PAUSED -> SenkoTone.Neutral
        // Needs attention: the app comes back with a plan.
        PublishedAppsModel.Status.PLAN_ENDED -> SenkoTone.Warning
        PublishedAppsModel.Status.TAKEN_DOWN -> SenkoTone.Error
    }
    SenkoBadge(
        stringResource(when (status) {
            PublishedAppsModel.Status.LIVE -> R.string.published_apps_status_live
            PublishedAppsModel.Status.PAUSED -> R.string.published_apps_status_paused
            PublishedAppsModel.Status.PLAN_ENDED -> R.string.published_apps_status_plan_ended
            PublishedAppsModel.Status.TAKEN_DOWN -> R.string.published_apps_status_taken_down
        }),
        tone, modifier.testTag("publishedApps.status"),
    )
}
