package com.usesenko.app.ui.chat

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.ScrollState
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.ChatBubbleOutline
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Dns
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.offload.OffloadPermissionManager
import com.usesenko.app.offload.OffloadPermissionManager.Response
import com.usesenko.app.security.AppLock
import com.usesenko.app.security.DeviceAuth
import com.usesenko.app.ui.theme.SenkoIconSize
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import com.usesenko.app.ui.components.SenkoDialog
import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoType

/**
 * Hosts [OffloadPermissionPrompt] at an activity's root, so an Ask Once prompt shows over any
 * screen of that activity (a chat, the terminal, the Senko Docs editor), not only over a chat.
 * MainActivity and OfficeEditorActivity each host one; only an activity that is at least
 * started shows it, so the prompt appears on the activity the user sees. The publish sheet
 * (senko-publish) is hosted the same way, by every activity that hosts this.
 */
@Composable
fun OffloadPermissionHost() {
    val lifecycle = androidx.lifecycle.compose.LocalLifecycleOwner.current.lifecycle
    val state by lifecycle.currentStateFlow.collectAsState()
    if (state.isAtLeast(androidx.lifecycle.Lifecycle.State.STARTED)) {
        OffloadPermissionPrompt()
        ActionConfirmationPrompt()
    }
    // Outside the check: it has to know when this activity stops, to take its sheet down.
    com.usesenko.app.publish.PublishConsentHost()
}

/**
 * Shows exactly what the agent is about to do: the title, the app, the subject and the detail, with Allow (check) and
 * Don't allow (close), each an icon and a label. Answers one action, and leaving it refuses. Start-aligned rows and
 * buttons, so it mirrors in RTL. The browser's cards (BrowserActionGuard.card), the notification replies and
 * `senko-machines` use it. A card with [OffloadPermissionManager.ActionConfirmation.code] shows that text whole, in the
 * code face, and keeps Allow off until its end has been on screen. iOS twin: ActionConfirmationContent.
 */
@Composable
fun ActionConfirmationPrompt() {
    val pending by OffloadPermissionManager.pendingConfirmation.collectAsState()
    val request = pending ?: return
    val answer = { allowed: Boolean -> OffloadPermissionManager.respondToConfirmation(allowed, request.id) }
    val context = androidx.compose.ui.platform.LocalContext.current
    val scope = androidx.compose.runtime.rememberCoroutineScope()
    val code = request.code
    // Each card its own scroll and its own "read": the next card starts unread, at its top.
    val scroll = remember(request.id) { ScrollState(0) }
    var readToEnd by remember(request.id) { mutableStateOf(false) }
    if (code != null) {
        // Nothing left below: the end of the text is on screen (at once when it all fits).
        LaunchedEffect(request.id) {
            snapshotFlow { scroll.canScrollForward }.first { !it }
            readToEnd = true
        }
    }
    val canAllow = code == null || readToEnd

    SenkoDialog(
        title = request.title,
        text = null,
        actions = listOf(
            SenkoDialogAction(request.denyLabel ?: stringResource(R.string.browser_confirm_dont_allow), Icons.Outlined.Close, tag = "confirmation.deny",
                onClick = { answer(false) }),
            // With the app lock on, the person approving has to be the device's owner too.
            SenkoDialogAction(request.allowLabel ?: stringResource(R.string.browser_confirm_allow), Icons.Outlined.Check, SenkoActionKind.Primary,
                enabled = canAllow, tag = "confirmation.allow", onClick = {
                    scope.launch {
                        val proven = !AppLock.enabled.value || !DeviceAuth.isAvailable(context) ||
                            DeviceAuth.authenticate(context, request.title)
                        answer(proven)
                    }
                }),
        ),
        onDismiss = { answer(false) },
    ) {
        Column(verticalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
            Column(Modifier.weight(1f, fill = false).verticalScroll(scroll)) {
                com.usesenko.app.ui.components.ObscuredTouchGuard.Guard()
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s6)) {
                    confirmationIcon(request.icon)?.let { Icon(it, contentDescription = null, modifier = Modifier.size(SenkoIconSize.inline)) }
                    Text(request.app, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
                }
                if (request.subject.isNotBlank()) {
                    Spacer(Modifier.height(4.dp))
                    Text(
                        request.subject,
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
                // A detail that only repeats the subject (a browser card's site) shows once.
                if (request.detail.isNotBlank() && request.detail != request.subject) {
                    Spacer(Modifier.height(12.dp))
                    Text(request.detail, style = MaterialTheme.typography.bodyMedium)
                }
                if (code != null) {
                    Spacer(Modifier.height(SenkoSpace.s12))
                    // A command reads left to right in every language.
                    CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Ltr) {
                        SelectionContainer {
                            Text(code, style = SenkoType.headlinePlain.copy(fontFamily = FontFamily.Monospace),
                                color = MaterialTheme.colorScheme.onSurface,
                                modifier = Modifier.fillMaxWidth().testTag("confirmation.code"))
                        }
                    }
                }
            }
            if (!canAllow) {
                Text(stringResource(R.string.confirmation_scroll_to_end), style = SenkoType.caption,
                    color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
    }
}

/** The picture beside the card's app name (Build machines: Settings' own). */
private fun confirmationIcon(icon: OffloadPermissionManager.ConfirmationIcon): androidx.compose.ui.graphics.vector.ImageVector? = when (icon) {
    OffloadPermissionManager.ConfirmationIcon.NONE -> null
    OffloadPermissionManager.ConfirmationIcon.BUILD_MACHINE -> Icons.Outlined.Dns
}

/**
 * The Ask Once prompt for the pending tool request. Its three answers last for this session or this
 * call; none changes the stored level. Each carries the id of the request on screen, so an answer
 * that arrives late cannot land on a newer one, and each request gets its own dialog, so a press
 * begun on one prompt cannot be released on the next. Leaving it denies for the session: a silent
 * dismiss must not invite the agent to retry.
 */
@Composable
fun OffloadPermissionPrompt() {
    val pending by OffloadPermissionManager.pendingRequest.collectAsState()
    val req = pending ?: return
    val answer = { response: Response -> OffloadPermissionManager.respondToRequest(response, req.id) }
    key(req.id) {
        // Three answers stack full width under the request, so the dialog's own action row stays empty.
        SenkoDialog(
            title = stringResource(R.string.offload_perm_dialog_title),
            text = null,
            actions = emptyList(),
            onDismiss = { answer(Response.DENY_SESSION) },
        ) {
            Column(verticalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
                // The request scrolls in what is left; the three answers always stay in view.
                PermissionRequestBody(req, Modifier.weight(1f, fill = false))
                SenkoActionButton(stringResource(R.string.offload_perm_allow_session), Icons.Outlined.Check, { answer(Response.ALLOW_SESSION) },
                    fillWidth = true, modifier = Modifier.fillMaxWidth().testTag("permission.allowSession"))
                SenkoActionButton(stringResource(R.string.offload_perm_allow_once), Icons.Outlined.Check, { answer(Response.ALLOW_ONCE) },
                    kind = SenkoActionKind.Secondary, fillWidth = true, modifier = Modifier.fillMaxWidth().testTag("permission.allowOnce"))
                SenkoActionButton(stringResource(R.string.offload_perm_deny_session), Icons.Outlined.Close, { answer(Response.DENY_SESSION) },
                    kind = SenkoActionKind.Destructive, fillWidth = true, modifier = Modifier.fillMaxWidth().testTag("permission.deny"))
            }
        }
    }
}

@Composable
private fun PermissionRequestBody(req: OffloadPermissionManager.PermissionRequest, modifier: Modifier = Modifier) {
    val type = MaterialTheme.typography
    val muted = MaterialTheme.colorScheme.onSurfaceVariant
    val context = androidx.compose.ui.platform.LocalContext.current
    // Which chat is asking: a prompt from a background run can appear over any screen.
    val chat by androidx.compose.runtime.produceState<String?>(null, req.sessionId) {
        if (req.sessionId == OffloadPermissionManager.OFFLOAD_GLOBAL_SESSION_ID) return@produceState
        val session = runCatching {
            (context.applicationContext as? com.usesenko.app.SenkoApp)?.chatRepositoryOrNull?.getSession(req.sessionId)
        }.getOrNull() ?: return@produceState
        value = session.title?.takeIf { it.isNotBlank() } ?: context.getString(R.string.move_to_sheet_untitled)
    }
    Column(modifier.verticalScroll(rememberScrollState())) {
        com.usesenko.app.ui.components.ObscuredTouchGuard.Guard()
        chat?.let { title ->
            androidx.compose.foundation.layout.Row(verticalAlignment = androidx.compose.ui.Alignment.CenterVertically) {
                Icon(Icons.Outlined.ChatBubbleOutline, contentDescription = stringResource(R.string.sessionlist_category_chat),
                    tint = muted, modifier = Modifier.size(SenkoIconSize.inline))
                Spacer(Modifier.width(6.dp))
                Text(title, color = muted, style = type.bodySmall, maxLines = 1,
                    overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis)
            }
            Gap(8)
        }
        Text(stringResource(R.string.offload_perm_dialog_intro), color = muted, style = type.bodyMedium)
        Gap(8)
        Text(req.toolTitle, fontWeight = FontWeight.SemiBold, style = type.titleMedium)
        Gap(4)
        Text(stringResource(R.string.offload_perm_dialog_tool_label, req.toolName), color = muted, style = type.bodySmall)
        Gap(12)
        Text(req.description, style = type.bodyMedium)
    }
}

/** Vertical space between the request's lines. */
@Composable
private fun Gap(dp: Int) {
    Spacer(Modifier.height(dp.dp))
}

