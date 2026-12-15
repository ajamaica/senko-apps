package com.usesenko.app.code.run

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.ContentCopy
import androidx.compose.material.icons.outlined.Dns
import androidx.compose.material.icons.outlined.Info
import androidx.compose.material.icons.outlined.Lock
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.style.Hyphens
import androidx.compose.ui.text.style.LineBreak
import androidx.compose.ui.text.style.TextDirection
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoSpinner
import com.usesenko.app.ui.theme.SenkoBorder
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.code.core.CodeCoordinator
import com.usesenko.app.code.senko.cards.CodeLeftToRight
import com.usesenko.app.code.senko.cards.CodeVisibleText
import com.usesenko.app.ui.settings.kit.SettingsBlock
import com.usesenko.app.ui.settings.kit.SettingsGroup
import com.usesenko.app.ui.settings.kit.SettingsItem
import com.usesenko.app.ui.settings.kit.SettingsPage
import java.util.UUID

/**
 * Settings › Build machines (reached only while CodeFeature.isEnabled): the app's model on the app's store, the app's device
 * key and the engine, configured for the app ([CodeCoordinator.prepareEngine]) before the first SSH action.
 */
@Composable
fun BuildMachinesRoute(onBack: () -> Unit) {
    val context = LocalContext.current.applicationContext
    val model = remember {
        BuildMachinesModel(
            store = BuildMachineStore.application(context),
            engine = CodeBuildMachineEngine({ CodeCoordinator.prepareEngine(context) }),
            ensureKey = { CodeDeviceKey.app(context).ensure() },
            comment = CodeDeviceKey.comment(CodeDeviceKey.deviceName(context)),
            copy = { line -> copyPublicKey(context, line) },
        )
    }
    BuildMachinesScreen(model, onBack)
}

/** The public key's line on the clipboard (the public half only; never the seed). */
fun copyPublicKey(context: Context, line: String) {
    val clipboard = context.getSystemService(ClipboardManager::class.java) ?: return
    clipboard.setPrimaryClip(ClipData.newPlainText(context.getString(R.string.code_machines_device_key), line))
}

/**
 * The Build machines page: the person's machines with their address and last test, Add, and this device's public key with
 * Copy; a machine's page ([BuildMachineEditor]) opens in place (Back returns here). The device key is made on first open
 * ([BuildMachinesModel.load]), which also configures the engine. Machines' names, hosts and users are the person's text
 * and shown as plain text ([CodeVisibleText]). iOS twin: Code/Run/BuildMachinesView.swift.
 */
@Composable
fun BuildMachinesScreen(model: BuildMachinesModel, onBack: () -> Unit) {
    // The page shown: null the list, NEW a new machine, else that machine's id.
    var page by rememberSaveable { mutableStateOf<String?>(null) }
    androidx.compose.runtime.LaunchedEffect(model) { model.load() }
    val current = page
    if (current != null) {
        BackHandler { page = null }
        val id = if (current == NEW) null else runCatching { UUID.fromString(current) }.getOrNull()
        BuildMachineEditor(model, id, onBack = { page = null }, onSaved = { saved -> page = saved.toString() })
        return
    }
    val machines by model.store.machines.collectAsState()
    val tests by model.store.lastTests.collectAsState()
    val testing by model.testing.collectAsState()
    SettingsPage(title = stringResource(R.string.code_machines_title), onBack = onBack, modifier = Modifier.testTag("code.machines.list")) {
        SettingsGroup(header = stringResource(R.string.code_machines_yours), footer = stringResource(R.string.code_machines_footer)) {
            if (machines.isEmpty()) {
                SettingsBlock {
                    Text(stringResource(R.string.code_machines_empty), style = MaterialTheme.typography.bodyMedium,
                        color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.testTag("code.machines.empty"))
                }
            }
            for (machine in machines) {
                val status = when {
                    machine.id in testing -> stringResource(R.string.code_machines_testing)
                    tests[machine.id]?.passed == true -> stringResource(R.string.code_connected)
                    tests[machine.id]?.passed == false -> stringResource(R.string.code_machines_couldnt_connect)
                    else -> stringResource(R.string.code_machines_not_tested)
                }
                val failed = tests[machine.id]?.passed == false && machine.id !in testing
                SettingsItem(
                    title = CodeVisibleText.plain(machine.name),
                    subtitle = CodeVisibleText.plain(machine.address),
                    icon = Icons.Outlined.Dns,
                    userContent = true,
                    showChevron = true,
                    onClick = { page = machine.id.toString() },
                    modifier = Modifier.testTag("code.machines.row.${machine.name}"),
                    trailing = {
                        Text(status, style = MaterialTheme.typography.labelMedium,
                            color = if (failed) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant)
                    },
                )
            }
            SettingsItem(
                title = stringResource(R.string.code_machines_add),
                icon = Icons.Outlined.Add,
                iconTint = MaterialTheme.colorScheme.primary,
                titleColor = MaterialTheme.colorScheme.primary,
                onClick = { page = NEW },
                modifier = Modifier.testTag("code.machines.add"),
            )
        }
        SettingsGroup(header = stringResource(R.string.code_machines_device_key)) {
            SettingsBlock { BuildMachineKeyView(model, user = null) }
        }
    }
}

private const val NEW = "new"

/**
 * A build machine's fingerprints and the public key line: monospace, left to right, never hyphenated, wrapping only where
 * the line runs out (no character is ever added: every glyph shown is part of the value), selectable.
 */
@Composable
internal fun codeValueStyle(base: TextStyle = MaterialTheme.typography.bodyMedium): TextStyle = base.copy(
    fontFamily = FontFamily.Monospace,
    hyphens = Hyphens.None,
    lineBreak = LineBreak(LineBreak.Strategy.Simple, LineBreak.Strictness.Loose, LineBreak.WordBreak.Default),
    textDirection = TextDirection.Ltr,
)

/** [value] (the machine's or the engine's text) as plain text in a framed monospace box. */
@Composable
internal fun CodeValueBox(value: String, tag: String, modifier: Modifier = Modifier) {
    CodeLeftToRight {
        SelectionContainer {
            Box(modifier.fillMaxWidth()
                .background(MaterialTheme.colorScheme.background, RoundedCornerShape(SenkoRadius.md))
                .border(SenkoBorder.regular, MaterialTheme.colorScheme.outlineVariant, RoundedCornerShape(SenkoRadius.md))
                .padding(SenkoSpace.s10)) {
                CodeBalancedText(CodeVisibleText.plain(value), codeValueStyle(), MaterialTheme.colorScheme.onSurface, Modifier.testTag(tag))
            }
        }
    }
}

/** This device's public key: the `authorized_keys` line, its fingerprint and Copy. Only the public half exists here. */
@Composable
internal fun BuildMachineKeyView(model: BuildMachinesModel, user: String?) {
    val key by model.key.collectAsState()
    val copied by model.copiedKey.collectAsState()
    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        when (val state = key) {
            BuildMachinesModel.KeyState.Loading -> SenkoSpinner()
            BuildMachinesModel.KeyState.Unavailable -> Notice(Icons.Outlined.Lock, stringResource(R.string.code_machines_key_unavailable),
                MaterialTheme.colorScheme.primary, "code.machines.keyUnavailable")
            is BuildMachinesModel.KeyState.Ready -> {
                if (state.newKey) {
                    Notice(Icons.Outlined.Info, stringResource(R.string.code_machines_new_key), MaterialTheme.colorScheme.primary,
                        "code.machines.newKey")
                }
                Text(
                    if (!user.isNullOrEmpty()) stringResource(R.string.code_machines_key_help_user, CodeVisibleText.plain(user))
                    else stringResource(R.string.code_machines_key_help),
                    style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
                CodeValueBox(state.key.openssh, "code.machines.publicKey")
                CodeLeftToRight {
                    Text(CodeVisibleText.plain(state.key.fingerprint), style = codeValueStyle(MaterialTheme.typography.labelSmall),
                        color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.testTag("code.machines.deviceFingerprint"))
                }
                Row(verticalAlignment = Alignment.CenterVertically) {
                    SenkoActionButton(stringResource(R.string.code_machines_copy), Icons.Outlined.ContentCopy, model::copyKey,
                        kind = SenkoActionKind.Secondary, modifier = Modifier.testTag("code.machines.copyKey"))
                    if (copied) {
                        Spacer(Modifier.width(12.dp))
                        Row(Modifier.testTag("code.machines.copied").semantics(mergeDescendants = true) {}, verticalAlignment = Alignment.CenterVertically) {
                            Icon(Icons.Outlined.Check, null, Modifier.size(SenkoIconSize.inline), tint = MaterialTheme.colorScheme.onSurfaceVariant)
                            Spacer(Modifier.width(4.dp))
                            Text(stringResource(R.string.code_machines_copied), style = MaterialTheme.typography.labelMedium,
                                color = MaterialTheme.colorScheme.onSurfaceVariant)
                        }
                    }
                }
            }
        }
    }
}

/** An icon and a sentence, merged for TalkBack. */
@Composable
internal fun Notice(icon: androidx.compose.ui.graphics.vector.ImageVector, text: String, tint: Color, tag: String) {
    Row(Modifier.fillMaxWidth().testTag(tag).semantics(mergeDescendants = true) {}, verticalAlignment = Alignment.Top) {
        Icon(icon, null, Modifier.size(SenkoIconSize.control).padding(top = 1.dp), tint = tint)
        Spacer(Modifier.width(8.dp))
        Text(text, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurface)
    }
}

// Wording

internal val BuildMachineIssue.message: Int
    get() = when (this) {
        BuildMachineIssue.EMPTY_NAME -> R.string.code_machines_issue_empty_name
        BuildMachineIssue.BAD_NAME -> R.string.code_machines_issue_bad_name
        BuildMachineIssue.BAD_HOST -> R.string.code_machines_issue_bad_host
        BuildMachineIssue.BAD_PORT -> R.string.code_machines_issue_bad_port
        BuildMachineIssue.EMPTY_USER -> R.string.code_machines_issue_empty_user
        BuildMachineIssue.BAD_USER -> R.string.code_machines_issue_bad_user
        BuildMachineIssue.WORK_FOLDER_UNSAFE -> R.string.code_machines_issue_work_folder
    }

/** The failed test's sentence; `auth` names the machine's account (shown plain). */
@Composable
internal fun BuildMachineProblem.message(user: String): String = when (this) {
    BuildMachineProblem.AUTH -> stringResource(R.string.code_machines_problem_auth, CodeVisibleText.plain(user))
    BuildMachineProblem.NETWORK -> stringResource(R.string.code_machines_problem_network)
    BuildMachineProblem.INVALID -> stringResource(R.string.code_machines_problem_invalid)
    BuildMachineProblem.CANCELLED -> stringResource(R.string.code_machines_problem_cancelled)
    BuildMachineProblem.IO -> stringResource(R.string.code_machines_problem_io)
    BuildMachineProblem.NOT_CONFIGURED -> stringResource(R.string.code_machines_problem_not_configured)
    BuildMachineProblem.BAD_REQUEST -> stringResource(R.string.code_machines_problem_bad_request)
    BuildMachineProblem.LIMIT -> stringResource(R.string.code_machines_problem_limit)
    BuildMachineProblem.OTHER -> stringResource(R.string.code_machines_problem_other)
}

/**
 * A value that may wrap (a fingerprint, a commit id): when it needs more than one line its width is narrowed so the lines
 * come out even, never a last line of one or two characters. Nothing is inserted: the text is the value's, it only wraps
 * at a narrower width.
 */
@Composable
internal fun CodeBalancedText(text: String, style: androidx.compose.ui.text.TextStyle, color: androidx.compose.ui.graphics.Color,
                              modifier: Modifier = Modifier) {
    val measurer = androidx.compose.ui.text.rememberTextMeasurer()
    val density = androidx.compose.ui.platform.LocalDensity.current
    androidx.compose.foundation.layout.BoxWithConstraints(Modifier.fillMaxWidth()) {
        val available = constraints.maxWidth
        val width = remember(text, style, available) {
            val whole = measurer.measure(text, style.copy(textDirection = androidx.compose.ui.text.style.TextDirection.Ltr), softWrap = false).size.width
            if (available <= 0 || whole <= available || text.length < 4) null else {
                val lines = (whole + available - 1) / available
                val perChar = whole.toFloat() / text.length
                // Even lines, plus one character of room so a line never spills a single character.
                ((whole.toFloat() / lines) + perChar * 1.5f).toInt().coerceAtMost(available)
            }
        }
        Text(text, style = style, color = color,
            modifier = if (width == null) modifier else modifier.width(with(density) { width.toDp() }))
    }
}
