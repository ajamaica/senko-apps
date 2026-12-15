package com.usesenko.app.code.senko.cards

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.CheckCircle
import androidx.compose.material.icons.outlined.HighlightOff
import androidx.compose.material.icons.outlined.PhoneAndroid
import androidx.compose.material.icons.outlined.Dns
import androidx.compose.material.icons.outlined.StopCircle
import androidx.compose.material.icons.outlined.Terminal
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.usesenko.app.R
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoIconSize

/**
 * A command Senko ran: the command as it ran (monospaced, 3 lines at most, hidden characters escaped), where ("This
 * device", or the build machine's name and `user@host:port`), its exit status and the last 12 lines of its output. A tap
 * shows the whole output ([CodeTranscriptSheet]); Open in Run shows the command in the Run tab without running it ([openInRun];
 * the output sheet when there is none). All of it is plain text. iOS twin: CodeCommandCardView.swift.
 */
@Composable
fun CodeCommandCardView(card: CodeCommandCard, transcript: () -> String?, openInRun: (() -> Unit)? = null) {
    var showing by rememberSaveable { mutableStateOf(false) }
    val secondary = MaterialTheme.colorScheme.onSurfaceVariant
    Column(Modifier.codeCardSurface().clickable { showing = true }.testTag("code.card.command"), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Row(verticalAlignment = Alignment.Top) {
            Icon(Icons.Outlined.Terminal, null, Modifier.size(SenkoIconSize.inline).padding(top = 1.dp), tint = secondary)
            Spacer(Modifier.width(8.dp))
            CodeLeftToRight {
                Text(CodeVisibleText.annotated(card.command, MaterialTheme.colorScheme.primary), Modifier.weight(1f).testTag("code.card.command.text"),
                    // style: exception (Markdown and code: the command that ran, in its monospaced 13 on 18 face)
                    fontFamily = FontFamily.Monospace, fontWeight = FontWeight.Medium, fontSize = 13.sp, lineHeight = 18.sp, maxLines = 3,
                    overflow = TextOverflow.Ellipsis, color = MaterialTheme.colorScheme.onSurface)
            }
        }
        Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
            if (card.target == CodeCommandCard.DEVICE_TARGET) {
                Label(Icons.Outlined.PhoneAndroid, stringResource(R.string.code_card_this_device), "code.card.command.target")
            } else {
                // A build machine: its name and user@host:port as when it ran (the person's own text), left to right.
                CodeLeftToRight {
                    Label(Icons.Outlined.Dns, CodeVisibleText.plain(listOfNotNull(card.machineName, card.machineAddress).joinToString(" · ")),
                        "code.card.command.target")
                }
            }
            val code = card.exitCode
            Label(
                when { code == null -> Icons.Outlined.StopCircle; code == 0 -> Icons.Outlined.CheckCircle; else -> Icons.Outlined.HighlightOff },
                if (code == null) stringResource(R.string.code_card_stopped) else stringResource(R.string.code_card_exit_code, code),
                "code.card.command.exit",
            )
        }
        if (card.tail.isNotEmpty()) {
            CodeLeftToRight {
                Column(Modifier.fillMaxWidth().background(MaterialTheme.colorScheme.surfaceContainerHigh, RoundedCornerShape(SenkoRadius.sm)).padding(SenkoSpace.s8)
                    .semantics(mergeDescendants = true) {}.testTag("code.card.command.tail"), verticalArrangement = Arrangement.spacedBy(1.dp)) {
                    for (line in card.tail) {
                        // style: exception (Terminal: the output's last lines as the command wrote them, monospaced 12 on 16)
                        Text(line.ifEmpty { " " }, fontFamily = FontFamily.Monospace, fontSize = 12.sp, lineHeight = 16.sp, maxLines = 1, softWrap = false,
                            overflow = TextOverflow.Ellipsis, color = MaterialTheme.colorScheme.onSurface)
                    }
                }
            }
        }
        // Open in Run: the Run tab shows the command and where it ran (nothing runs); with no Run tab, the whole output here.
        CodeCardButtonRow { CodeCardButton(CodeCardAction.COMMAND_RUN) { if (openInRun != null) openInRun() else showing = true } }
    }
    if (showing) CodeTranscriptSheet(card.command, transcript() ?: card.tail.joinToString("\n")) { showing = false }
}

@Composable
private fun Label(icon: androidx.compose.ui.graphics.vector.ImageVector, text: String, tag: String) {
    Row(Modifier.testTag(tag), verticalAlignment = Alignment.CenterVertically) {
        Icon(icon, null, Modifier.size(SenkoIconSize.inline), tint = MaterialTheme.colorScheme.onSurfaceVariant)
        Spacer(Modifier.width(4.dp))
        Text(text, style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

/** A command's whole output (Phase 4's Run tab replaces this), selectable, plain text, with Close (icon and label). */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun CodeTranscriptSheet(command: String, text: String, onClose: () -> Unit) {
    ModalBottomSheet(onDismissRequest = onClose, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = MaterialTheme.colorScheme.background, modifier = Modifier.testTag("code.transcript")) {
        Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(stringResource(R.string.code_card_output), Modifier.weight(1f).semantics { heading() },
                    style = MaterialTheme.typography.titleMedium, color = MaterialTheme.colorScheme.onSurface)
                CodeCardButton(CodeCardAction.TRANSCRIPT_CLOSE, onClick = onClose)
            }
            Spacer(Modifier.size(8.dp))
            SelectionContainer {
                CodeLeftToRight {
                    Column(Modifier.fillMaxWidth().heightIn(max = 560.dp).verticalScroll(rememberScrollState()).padding(bottom = 24.dp),
                        verticalArrangement = Arrangement.spacedBy(12.dp)) {
                        // style: exception (Markdown and code: the command line over its output, monospaced 13)
                        Text("$ " + CodeVisibleText.plain(command), fontFamily = FontFamily.Monospace, fontWeight = FontWeight.SemiBold, fontSize = 13.sp,
                            color = MaterialTheme.colorScheme.onSurface)
                        Text(text.ifEmpty { stringResource(R.string.code_card_no_output) }, Modifier.testTag("code.transcript.text"),
                            // style: exception (Terminal: a command's whole output, monospaced 13 on 18)
                            fontFamily = FontFamily.Monospace, fontSize = 13.sp, lineHeight = 18.sp,
                            color = if (text.isEmpty()) MaterialTheme.colorScheme.onSurfaceVariant else MaterialTheme.colorScheme.onSurface)
                    }
                }
            }
        }
    }
}
