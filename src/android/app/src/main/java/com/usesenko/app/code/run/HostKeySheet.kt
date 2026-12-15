package com.usesenko.app.code.run

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material.icons.outlined.VerifiedUser
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import com.usesenko.app.R
import com.usesenko.app.ui.theme.SenkoIconSize
import androidx.compose.foundation.layout.size
import androidx.compose.material3.Icon
import androidx.compose.material.icons.outlined.GppMaybe
import com.usesenko.app.code.senko.cards.CodeLeftToRight
import com.usesenko.app.code.senko.cards.CodeVisibleText
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoDialog
import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.theme.SenkoSpace
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.launch

/** A connection's host-key question: what the shared sheet shows. */
sealed interface CodeHostKeyQuestion {
    data class Unknown(val key: BuildMachineHostKey) : CodeHostKeyQuestion
    data class Changed(val host: String, val port: Int, val expected: String, val actual: String) : CodeHostKeyQuestion

    companion object {
        /** A git job's or call's host-key failure with the detail the person checks; null for any other code or a bare one. */
        fun of(code: String?, detail: kotlinx.serialization.json.JsonObject?): CodeHostKeyQuestion? =
            when (val check = BuildMachineCheck.of(code, detail?.toString())) {
                is BuildMachineCheck.HostKeyUnknown -> if (code == "hostKeyUnknown") Unknown(check.key) else null
                is BuildMachineCheck.HostKeyChanged -> if (code == "hostKeyChanged") Changed(check.host, check.port, check.expected, check.actual) else null
                else -> null
            }
    }
}

/** Whose key it is: the words name a build machine (Settings › Build machines) or a server (the Git tab's remote). */
enum class CodeHostKeySubject { MACHINE, SERVER }

/** The question a Build machines prompt shows. */
val BuildMachineHostKeyPrompt.question: CodeHostKeyQuestion
    get() = when (this) {
        is BuildMachineHostKeyPrompt.Unknown -> CodeHostKeyQuestion.Unknown(key)
        is BuildMachineHostKeyPrompt.Changed -> CodeHostKeyQuestion.Changed(host, port, expected, actual)
    }

/** Settings › Build machines' host-key question: the shared sheet for [prompt] (the one on screen, handed over by value). */
@Composable
fun BuildMachineHostKeySheet(prompt: BuildMachineHostKeyPrompt, model: BuildMachinesModel, scope: CoroutineScope) {
    CodeHostKeySheet(prompt.question, CodeHostKeySubject.MACHINE,
        onTrust = { scope.launch { model.trust(prompt) } },
        onForget = { scope.launch { model.forgetFromPrompt(prompt) } },
        onDismiss = model::dismissPrompt)
}

/**
 * A connection's host-key question, as a dialog: Settings › Build machines asks it after a connection test, the Git tab
 * after a fetch, pull or push to an SSH remote ([CodeHostKeySubject.SERVER]: the words name a server, never a build
 * machine).
 * - First connection ([CodeHostKeyQuestion.Unknown]): the fingerprint, how to check it, Cancel and Trust. Only Trust pins
 *   it, and exactly the question shown here: [onTrust] gets it by value, and the model pins it only while it is still the
 *   current one.
 * - Changed key ([CodeHostKeyQuestion.Changed]): why that matters, the saved and the new fingerprints, and only Forget
 *   saved key (asked again in its own confirmation) and Close. There is no way to connect anyway from here: trusting the
 *   new key needs another try, which asks again.
 * Hosts and fingerprints come from the machine: plain text ([CodeVisibleText]), left to right, never hyphenated.
 * Dismissing (back, outside) is Cancel/Close: nothing pinned. The callers run Trust and Forget in a scope of their own
 * (never the dialog's, which ends as soon as it closes). iOS twin: Code/Run/HostKeySheet.swift.
 */
@Composable
fun CodeHostKeySheet(question: CodeHostKeyQuestion, subject: CodeHostKeySubject, onTrust: (CodeHostKeyQuestion) -> Unit,
                     onForget: (CodeHostKeyQuestion) -> Unit, onDismiss: () -> Unit) {
    val machine = subject == CodeHostKeySubject.MACHINE
    when (question) {
        is CodeHostKeyQuestion.Unknown -> SenkoDialog(
            stringResource(if (machine) R.string.code_machines_check_title else R.string.code_hostkey_server_check_title), null, listOf(
                SenkoDialogAction(stringResource(R.string.code_cancel), Icons.Outlined.Close, tag = "code.machines.cancel", onClick = onDismiss),
                // The question on screen, by value: a different one by the time this runs pins nothing.
                SenkoDialogAction(stringResource(R.string.code_machines_trust), Icons.Outlined.VerifiedUser, SenkoActionKind.Primary,
                    tag = "code.machines.trust") { onTrust(question) },
            ), onDismiss = onDismiss, modifier = Modifier.testTag("code.machines.hostKey"),
        ) {
            Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(SenkoSpace.s14)) {
                // The shield the system dialog drew over its title (a key to check), in the dialog icon's colour.
                Icon(Icons.Outlined.VerifiedUser, null, Modifier.size(SenkoIconSize.large).testTag("code.machines.hostKey.icon"),
                    tint = MaterialTheme.colorScheme.secondary)
                Text(stringResource(if (machine) R.string.code_machines_unknown_message else R.string.code_hostkey_server_unknown,
                    isolated(place(question.key.host, question.key.port))), style = MaterialTheme.typography.bodyMedium)
                Fingerprint(stringResource(R.string.code_machines_fingerprint), question.key.fingerprint, "code.machines.hostKey.fingerprint")
                Text(stringResource(if (machine) R.string.code_machines_check_hint else R.string.code_hostkey_server_hint),
                    style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
        is CodeHostKeyQuestion.Changed -> {
            var confirmForget by remember(question) { mutableStateOf(false) }
            SenkoDialog(
                stringResource(if (machine) R.string.code_machines_changed_title else R.string.code_hostkey_server_changed_title), null, listOf(
                    SenkoDialogAction(stringResource(R.string.code_close), Icons.Outlined.Close, tag = "code.machines.hostKeyChanged.close",
                        onClick = onDismiss),
                    SenkoDialogAction(stringResource(R.string.code_machines_forget), Icons.Outlined.Delete,
                        tag = "code.machines.hostKeyChanged.forget") { confirmForget = true },
                ), onDismiss = onDismiss, modifier = Modifier.testTag("code.machines.hostKeyChanged"),
            ) {
                Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(SenkoSpace.s14)) {
                    // The warning glyph the system dialog drew over its title, kept in its error colour (a changed key is a warning).
                    Icon(Icons.Outlined.GppMaybe, null, Modifier.size(SenkoIconSize.large).testTag("code.machines.hostKeyChanged.icon"),
                        tint = MaterialTheme.colorScheme.error)
                    Text(stringResource(if (machine) R.string.code_machines_changed_explanation else R.string.code_hostkey_server_changed_explanation),
                        style = MaterialTheme.typography.bodyMedium, modifier = Modifier.testTag("code.machines.hostKeyChanged.explanation"))
                    CodeLeftToRight {
                        Text(place(question.host, question.port), style = codeValueStyle(MaterialTheme.typography.bodySmall),
                            color = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                    Fingerprint(stringResource(R.string.code_machines_saved_key), question.expected, "code.machines.hostKeyChanged.expected")
                    Fingerprint(stringResource(R.string.code_machines_key_now), question.actual, "code.machines.hostKeyChanged.actual")
                    Text(stringResource(if (machine) R.string.code_machines_changed_hint else R.string.code_hostkey_server_changed_hint),
                        style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            }
            if (confirmForget) {
                // Forgetting is its own confirmed step; it never connects or pins anything by itself.
                SenkoDialog(stringResource(R.string.code_hostkey_forget_title, isolated(place(question.host, question.port))),
                    stringResource(R.string.code_hostkey_forget_message), listOf(
                        SenkoDialogAction(stringResource(R.string.code_cancel), Icons.Outlined.Close,
                            tag = "code.machines.hostKeyChanged.forget.cancel") { confirmForget = false },
                        SenkoDialogAction(stringResource(R.string.code_machines_forget), Icons.Outlined.Delete, SenkoActionKind.Primary,
                            tag = "code.machines.hostKeyChanged.forget.confirm") { confirmForget = false; onForget(question) },
                    ), onDismiss = { confirmForget = false }, modifier = Modifier.testTag("code.machines.hostKeyChanged.forgetAsk"))
            }
        }
    }
}

/** A left-to-right run (a host, a path) inside a sentence that may read right to left: first-strong isolate … pop isolate. */
internal fun isolated(code: String): String = "\u2068" + code + "\u2069"

/** `host:port`, an IPv6 address in brackets, as the machine's text. */
private fun place(host: String, port: Int): String {
    val shown = CodeVisibleText.plain(host)
    return if (':' in shown) "[$shown]:$port" else "$shown:$port"
}

@Composable
private fun Fingerprint(title: String, value: String, tag: String) {
    Column(verticalArrangement = Arrangement.spacedBy(SenkoSpace.s6)) {
        Text(title, style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
        CodeValueBox(value, tag)
    }
}
