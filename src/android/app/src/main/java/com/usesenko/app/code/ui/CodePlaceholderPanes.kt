package com.usesenko.app.code.ui

import android.content.Context
import android.content.Intent
import android.net.Uri
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.PlayArrow
import androidx.compose.material.icons.outlined.Terminal
import androidx.compose.material.icons.outlined.WarningAmber
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.res.vectorResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoBanner
import com.usesenko.app.ui.components.SenkoBannerAction
import com.usesenko.app.ui.components.SenkoEmptyState
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.theme.SenkoSpace

/** The Git pane until Phase 4: an empty state with the current branch (`.git/HEAD`) when the project has one. */
@Composable
fun CodeGitPane(branch: String?, modifier: Modifier = Modifier) {
    SenkoEmptyState(stringResource(R.string.code_git_title), stringResource(R.string.code_git_message),
        ImageVector.vectorResource(R.drawable.ic_code_branch), modifier.testTag("code.git.empty")) {
        if (branch != null) {
            val label = stringResource(R.string.code_git_branch, branch)
            Row(Modifier.background(MaterialTheme.colorScheme.surfaceContainerHigh, RoundedCornerShape(SenkoRadius.sm))
                .padding(horizontal = SenkoSpace.s10, vertical = SenkoSpace.s6).semantics(mergeDescendants = true) { contentDescription = label }
                .testTag("code.git.branch"), verticalAlignment = Alignment.CenterVertically) {
                Icon(ImageVector.vectorResource(R.drawable.ic_code_branch), null, Modifier.size(SenkoIconSize.inline), tint = MaterialTheme.colorScheme.onSurfaceVariant)
                Spacer(Modifier.width(6.dp))
                Text(branch, style = MaterialTheme.typography.bodyMedium.copy(fontFamily = FontFamily.Monospace),
                    color = MaterialTheme.colorScheme.onSurface, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
    }
}

/** The Run pane until Phase 4: an empty state whose Open Terminal opens the app's Terminal. */
@Composable
fun CodeRunPane(onOpenTerminal: () -> Unit, modifier: Modifier = Modifier) {
    SenkoEmptyState(stringResource(R.string.code_run_title), stringResource(R.string.code_run_message), Icons.Outlined.PlayArrow,
        modifier.testTag("code.run.empty")) {
        CodeFilledAction(stringResource(R.string.code_open_terminal), Icons.Outlined.Terminal, onOpenTerminal, "code.run.openTerminal")
    }
}

/** Under the wide editor: the terminal's slot, collapsed (Phase 4 fills it), with Open Terminal. */
@Composable
fun CodeTerminalSlot(onOpenTerminal: () -> Unit, modifier: Modifier = Modifier, problems: (@Composable () -> Unit)? = null) {
    Box(modifier.fillMaxWidth().testTag("code.terminal.slot")) {
        HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
        Row(Modifier.fillMaxWidth().heightIn(min = 56.dp).padding(horizontal = 14.dp, vertical = 4.dp),
            verticalAlignment = Alignment.CenterVertically) {
            // The buttons name the slot; a "Terminal" caption beside them wrapped to one letter per line in a narrow pane.
            Spacer(Modifier.weight(1f))
            if (problems != null) {
                problems()
                Spacer(Modifier.width(8.dp))
            }
            CodeBarAction(stringResource(R.string.code_open_terminal), Icons.Outlined.Terminal, "code.terminal.open", circle = false, onOpenTerminal)
        }
    }
}

/** A wide pane's header: its icon (primary for the Senko mark) and title, then its buttons. */
@Composable
fun CodePaneHeader(title: String, icon: ImageVector, modifier: Modifier = Modifier, senkoMark: Boolean = false,
                   actions: @Composable () -> Unit = {}) {
    Box(modifier.fillMaxWidth()) {
        Row(Modifier.fillMaxWidth().heightIn(min = 52.dp).padding(start = 14.dp, end = 4.dp), verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Icon(icon, null, Modifier.size(SenkoIconSize.control), tint = if (senkoMark) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant)
            Text(title, Modifier.weight(1f).semantics { heading() }, style = MaterialTheme.typography.titleSmall,
                color = MaterialTheme.colorScheme.onSurface, maxLines = 1, overflow = TextOverflow.Ellipsis)
            actions()
        }
        HorizontalDivider(Modifier.align(Alignment.BottomCenter), color = MaterialTheme.colorScheme.outlineVariant)
    }
}

/** Files that were open last time and couldn't be opened again (gone, unreadable, refused): their tabs were closed. Shown until dismissed. */
@Composable
fun CodeRestoreNotice(names: List<String>, onDismiss: () -> Unit) {
    SenkoBanner(stringResource(R.string.code_restore_dropped, names.joinToString(", ")),
        icon = { Icon(Icons.Outlined.WarningAmber, null, Modifier.size(SenkoIconSize.control), tint = MaterialTheme.colorScheme.primary) },
        tag = "code.workspace.restoreNotice") {
        SenkoBannerAction(stringResource(R.string.code_dismiss), Icons.Outlined.Close, enabled = true,
            tag = "code.workspace.restoreNotice.dismiss", onClick = onDismiss)
    }
}

/** A filled icon-and-label action (an empty state's main action). */
@Composable
internal fun CodeFilledAction(label: String, icon: ImageVector, onClick: () -> Unit, tag: String) {
    SenkoActionButton(label, icon, onClick, modifier = Modifier.testTag(tag))
}

/**
 * Opens the app's Terminal: MainActivity's terminal route (the kept session), through its `senko://open_terminal` link.
 * MainActivity is single-task, so Code finishes on the way (ON_STOP has saved its files and state; the project reopens
 * where it was).
 */
fun openCodeTerminal(context: Context, directory: String? = null) {
    val link = Uri.parse("senko://open_terminal").buildUpon()
    // The project's folder in the environment: the shell starts there.
    if (directory != null) link.appendQueryParameter("directory", directory)
    context.startActivity(Intent(Intent.ACTION_VIEW, link.build()).setPackage(context.packageName))
}
