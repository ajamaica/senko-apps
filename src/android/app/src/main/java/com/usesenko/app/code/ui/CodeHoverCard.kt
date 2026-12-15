package com.usesenko.app.code.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.ErrorOutline
import androidx.compose.material.icons.outlined.Info
import androidx.compose.material.icons.outlined.Lightbulb
import androidx.compose.material.icons.outlined.WarningAmber
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.components.SenkoSpinner
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.components.senkoCard
import com.usesenko.app.ui.components.SenkoActionSize
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.code.core.CodeDiagnostic
import com.usesenko.app.code.core.CodeUntrustedText

/**
 * The Info card at the caret (the keyboard bar's Info key, `code.keys.hover`) or under a resting pointer: the diagnostics
 * there and a running server's hover, its text parts plain and its code parts monospaced. Everything in it is the
 * server's text, made plain once when the answer came ([CodeHoverShown.rows], [CodeUntrustedText]): no Markdown, no
 * HTML, no link, no image, nothing acts (it is a plain `Text(String)`). With neither: "Nothing to show here." Close
 * (icon and label), Esc, any command or a caret move closes it. Ids `code.hover.card`, `.close`, `.part.<n>`,
 * `.diagnostic.<n>`, `.loading`, `.empty`. iOS twin: Code/UI/CodeHoverCard.swift.
 */
@Composable
fun CodeHoverCard(model: CodeWorkspaceModel) {
    val shown = model.hover ?: return
    if (shown.tab != model.activeTab) return
    val editor = model.editor
    val density = LocalDensity.current
    var size by remember { mutableStateOf(IntSize.Zero) }
    var card by remember { mutableStateOf(IntSize.Zero) }
    editor.version
    val (x, below) = caretAnchor(editor, shown.pos)
    val maxWidth = with(density) { 340.dp.roundToPx() }
    Box(Modifier.fillMaxSize().onSizeChanged { size = it }) {
        val width = minOf(maxWidth, maxOf(0, size.width - with(density) { 16.dp.roundToPx() }))
        val left = x.coerceIn(0, maxOf(0, size.width - width))
        val top = if (below + card.height > size.height) maxOf(0, below - editor.lineHeight.toInt() - card.height) else below
        Column(Modifier.offset { IntOffset(left, top) }.width(with(density) { width.toDp() }).onSizeChanged { card = it }
            .senkoCard()
            .testTag("code.hover.card")) {
            Row(Modifier.fillMaxWidth().padding(start = SenkoSpace.s12, end = SenkoSpace.s4), verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Outlined.Info, null, Modifier.size(SenkoIconSize.inline), tint = MaterialTheme.colorScheme.onSurfaceVariant)
                Spacer(Modifier.width(SenkoSpace.s6))
                Text(stringResource(R.string.code_hover_title), Modifier.weight(1f).semantics { heading() },
                    style = MaterialTheme.typography.titleSmall, color = MaterialTheme.colorScheme.onSurface)
                SenkoActionButton(stringResource(R.string.code_close), Icons.Outlined.Close, { model.dismissHover() }, kind = SenkoActionKind.Secondary,
                    size = SenkoActionSize.Compact, modifier = Modifier.testTag("code.hover.close"))
            }
            Column(Modifier.heightIn(max = 260.dp).verticalScroll(rememberScrollState()).padding(start = 12.dp, end = 12.dp, bottom = 12.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp)) {
                shown.diagnostics.forEachIndexed { index, diagnostic -> DiagnosticLine(diagnostic, Modifier.testTag("code.hover.diagnostic.$index")) }
                shown.rows.forEachIndexed { index, row ->
                    if (row.code) {
                        // The server's code block on its own well.
                        Text(row.text, Modifier.fillMaxWidth().background(MaterialTheme.colorScheme.surfaceContainerHighest, RoundedCornerShape(SenkoRadius.sm))
                            .padding(SenkoSpace.s8).testTag("code.hover.part.$index"),
                            style = serverTextStyle(MaterialTheme.typography.bodySmall, mono = true), color = MaterialTheme.colorScheme.onSurface)
                    } else {
                        Text(row.text, Modifier.fillMaxWidth().testTag("code.hover.part.$index"),
                            style = serverTextStyle(MaterialTheme.typography.bodyMedium), color = MaterialTheme.colorScheme.onSurface)
                    }
                }
                when {
                    shown.loading -> Box(Modifier.fillMaxWidth().testTag("code.hover.loading"), contentAlignment = Alignment.Center) {
                        SenkoSpinner()
                    }
                    shown.diagnostics.isEmpty() && shown.rows.isEmpty() ->
                        Text(stringResource(R.string.code_hover_nothing), Modifier.testTag("code.hover.empty"),
                            style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            }
        }
    }
}

/** A diagnostic on the card: its severity's icon and name, then the message (plain). */
@Composable
private fun DiagnosticLine(diagnostic: CodeDiagnostic, modifier: Modifier) {
    val title = stringResource(diagnostic.severity.title())
    val message = CodeUntrustedText.shown(diagnostic.message, CodeUntrustedText.DIAGNOSTIC_BYTES)
    Row(modifier.semantics(mergeDescendants = true) { contentDescription = "$title: $message" }, verticalAlignment = Alignment.Top) {
        Icon(diagnostic.severity.icon(), null, Modifier.size(SenkoIconSize.inline).padding(top = 2.dp),
            tint = diagnostic.severity.color(MaterialTheme.colorScheme.background.luminanceDark(), MaterialTheme.colorScheme.onSurfaceVariant))
        Spacer(Modifier.width(6.dp))
        Column {
            Text(title, style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurface)
            Text(message, style = serverTextStyle(MaterialTheme.typography.bodySmall), color = MaterialTheme.colorScheme.onSurface)
        }
    }
}

internal fun androidx.compose.ui.graphics.Color.luminanceDark(): Boolean = luminance() < 0.5f

/** The severity's icon. */
internal fun CodeDiagnostic.Severity.icon(): ImageVector = when (this) {
    CodeDiagnostic.Severity.ERROR -> Icons.Outlined.ErrorOutline
    CodeDiagnostic.Severity.WARNING -> Icons.Outlined.WarningAmber
    CodeDiagnostic.Severity.INFO -> Icons.Outlined.Info
    CodeDiagnostic.Severity.HINT -> Icons.Outlined.Lightbulb
}

/** The severity as read aloud and on the card. */
internal fun CodeDiagnostic.Severity.title(): Int = when (this) {
    CodeDiagnostic.Severity.ERROR -> R.string.code_severity_error
    CodeDiagnostic.Severity.WARNING -> R.string.code_severity_warning
    CodeDiagnostic.Severity.INFO -> R.string.code_severity_info
    CodeDiagnostic.Severity.HINT -> R.string.code_severity_hint
}
