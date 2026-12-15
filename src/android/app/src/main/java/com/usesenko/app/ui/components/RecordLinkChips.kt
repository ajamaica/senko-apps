package com.usesenko.app.ui.components

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.LinkOff
import androidx.compose.material.icons.filled.OpenInBrowser
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.theme.SenkoType
import com.usesenko.app.terminal.RecordWebOpen
import com.usesenko.app.terminal.SenkoOpenUrlBroker

/** The record chips a chat or the terminal holds: the newest [MAX], one per address. */
object RecordChipList {
    const val MAX = 3

    fun add(chips: MutableList<String>, url: String) {
        chips.remove(url)
        chips.add(url)
        while (chips.size > MAX) chips.removeAt(0)
    }
}

/**
 * A guest record's web page where the WebView has no private profiles ([RecordWebOpen.Mode.CHIP]): never opened by
 * itself, only when the user taps its chip, "Open <host>" with an icon, the host whole and left to right. Tapping it
 * calls [onOpen] and removes it; its close icon removes it unopened.
 */
@Composable
fun RecordLinkChips(chips: MutableList<String>, modifier: Modifier = Modifier, browserSession: Boolean = false, onOpen: (String) -> Unit) {
    if (chips.isEmpty()) return
    Column(modifier.padding(horizontal = 12.dp, vertical = 8.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
        chips.toList().forEach { url ->
            Surface(shape = RoundedCornerShape(SenkoRadius.lg), color = MaterialTheme.colorScheme.secondaryContainer, tonalElevation = 2.dp,
                modifier = Modifier.widthIn(max = 560.dp).testTag("record.chip")) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Row(Modifier.weight(1f, fill = false).heightIn(min = 48.dp).clickable { chips.remove(url); onOpen(url) }
                        .padding(start = 14.dp, end = 6.dp, top = 8.dp, bottom = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                        Icon(Icons.Default.OpenInBrowser, null, Modifier.size(SenkoIconSize.control), tint = MaterialTheme.colorScheme.onSecondaryContainer)
                        Spacer(Modifier.width(8.dp))
                        Column {
                            Text(stringResource(R.string.record_link_open, RecordWebOpen.isolatedLtr(RecordWebOpen.chipHost(url))),
                                style = SenkoType.emphasis(SenkoType.body), color = MaterialTheme.colorScheme.onSecondaryContainer)
                            // The tap opens it in the default profile (no private profiles here): the chip says so first.
                            if (browserSession) Text(stringResource(R.string.record_chip_browser_session), style = SenkoType.caption,
                                color = MaterialTheme.colorScheme.onSecondaryContainer)
                        }
                    }
                    SenkoIconButton(Icons.Default.Close, stringResource(R.string.webpreview_close), { chips.remove(url) },
                        selected = null, modifier = Modifier.testTag("record.chip.close"))
                }
            }
        }
    }
}

/**
 * A note, in the chat or the terminal whose record was refused for its host ([key]: the chat's id, or
 * [SenkoOpenUrlBroker.TERMINAL_KEY]): such a page is not opened, and this says why instead of nothing happening. It
 * shows whenever that chat is open, until its close icon is tapped.
 */
@Composable
fun RecordRefusedNote(key: String?, modifier: Modifier = Modifier) {
    val notes by SenkoOpenUrlBroker.refusalNotes.collectAsState()
    val problem = key?.let { notes[it] } ?: return
    Surface(shape = RoundedCornerShape(SenkoRadius.lg), color = MaterialTheme.colorScheme.errorContainer,
        modifier = modifier.padding(horizontal = 12.dp, vertical = 4.dp).widthIn(max = 560.dp).testTag("record.refused")) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Row(Modifier.weight(1f, fill = false).padding(start = 14.dp, end = 6.dp, top = 8.dp, bottom = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Default.LinkOff, null, Modifier.size(SenkoIconSize.control), tint = MaterialTheme.colorScheme.onErrorContainer)
                Spacer(Modifier.width(8.dp))
                Text(stringResource(refusedText(problem)), style = SenkoType.body, color = MaterialTheme.colorScheme.onErrorContainer)
            }
            SenkoIconButton(Icons.Default.Close, stringResource(R.string.webpreview_close), { SenkoOpenUrlBroker.acknowledgeRefusal(key) },
                selected = null, modifier = Modifier.testTag("record.refused.close"))
        }
    }
}

/**
 * Asked when a record chip's page can have no private profile: it would open with the user's browser session, so the
 * dialog says that and shows the whole address, and opens it only on "Open in browser" (icon + label).
 */
// style: exception (Style composition: composes SenkoDialog with two SenkoDialogActions; draws no control look of its own)
@Composable fun RecordBrowserDialog(url: String, onOpen: () -> Unit, onDismiss: () -> Unit) {
    SenkoDialog(
        title = stringResource(R.string.record_open_browser_title),
        text = stringResource(R.string.record_open_browser_message, RecordWebOpen.isolatedLtr(url)),
        actions = listOf(
            SenkoDialogAction(stringResource(R.string.cancel), Icons.Default.Close, onClick = onDismiss),
            SenkoDialogAction(stringResource(R.string.webpreview_open_in_browser), Icons.Default.OpenInBrowser,
                SenkoActionKind.Primary, onClick = onOpen),
        ),
        onDismiss = onDismiss,
        modifier = Modifier.testTag("record.askBrowser"),
    )
}

/** The note's text for what was wrong with a refused record's address. */
private fun refusedText(problem: RecordWebOpen.HostProblem): Int = when (problem) {
    RecordWebOpen.HostProblem.NON_ASCII -> R.string.record_refused_non_ascii
    RecordWebOpen.HostProblem.USER_NAME -> R.string.record_refused_user_name
    RecordWebOpen.HostProblem.ESCAPE -> R.string.record_refused_escape
    RecordWebOpen.HostProblem.PORT -> R.string.record_refused_port
    RecordWebOpen.HostProblem.NUMBER -> R.string.record_refused_number
    RecordWebOpen.HostProblem.OTHER -> R.string.record_refused_host
}
