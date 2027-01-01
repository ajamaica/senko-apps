package com.usesenko.app.ui.components

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import com.usesenko.app.ui.theme.SenkoBorder
import com.usesenko.app.ui.theme.SenkoControl

enum class SenkoStageBarForm { Bar, Status }

/**
 * The frame of a studio editor's row (docs/design/senko-style.md, "Studio chrome"): [SenkoStageBarForm.Bar], 48 tall, for
 * the stage bar and the context bar; `Status`, 30 tall, for a line of small text and chips. `surface`, with a `line`
 * hairline on its top edge, or its bottom one with [lineBelow]. The row brings its controls and side padding, and the bar
 * grows only for a row that needs more height. iOS twin: SenkoStageBar.
 */
@Composable
fun SenkoStageBar(
    modifier: Modifier = Modifier,
    form: SenkoStageBarForm = SenkoStageBarForm.Bar,
    lineBelow: Boolean = false,
    content: @Composable RowScope.() -> Unit,
) {
    val colors = MaterialTheme.colorScheme
    Column(modifier.fillMaxWidth().background(colors.surfaceContainer)) {
        if (!lineBelow) HorizontalDivider(thickness = SenkoBorder.regular, color = colors.outlineVariant)
        Row(
            Modifier.fillMaxWidth().heightIn(min = if (form == SenkoStageBarForm.Bar) SenkoControl.hitArea else StatusHeight),
            verticalAlignment = Alignment.CenterVertically, content = content,
        )
        if (lineBelow) HorizontalDivider(thickness = SenkoBorder.regular, color = colors.outlineVariant)
    }
}

private val StatusHeight = 30.dp
