package com.usesenko.app.ui.components

import androidx.compose.material3.Text
import com.usesenko.app.R
import androidx.compose.material.icons.outlined.Language
import androidx.compose.material.icons.outlined.Layers
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.style.TextDirection
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.KeyboardArrowDown
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ProvideTextStyle
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import com.usesenko.app.ui.theme.*

/** Center the heading in the pane. Give it a second line when the wider action group crowds it.
 * Set [insetTop] to false inside a host that already applied the system insets. */
@Composable
fun SenkoNavigationBar(
    title: @Composable () -> Unit,
    modifier: Modifier = Modifier,
    navigationIcon: @Composable () -> Unit = {},
    insetTop: Boolean = true,
    actions: @Composable RowScope.() -> Unit = {},
) {
    val gap = SenkoSpace.s8
    val target = SenkoControl.hitArea
    Layout(
        modifier = modifier.fillMaxWidth()
            .then(if (insetTop) Modifier.windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Top + WindowInsetsSides.Horizontal)) else Modifier)
            .padding(horizontal = SenkoSpace.s16, vertical = gap),
        content = {
            Box { navigationIcon() }
            Box(Modifier.semantics { heading() }, contentAlignment = Alignment.Center) {
                ProvideTextStyle(SenkoType.headline.copy(textAlign = TextAlign.Center)) { title() }
            }
            Row(verticalAlignment = Alignment.CenterVertically, content = actions)
        },
    ) { children, constraints ->
        val width = constraints.maxWidth
        val loose = constraints.copy(minWidth = 0, minHeight = 0)
        val start = children[0].measure(loose)
        val end = children[2].measure(loose.copy(maxWidth = (width - start.width).coerceAtLeast(0)))
        val caption = children[1].measure(loose)
        val room = width - 2 * (maxOf(start.width, end.width) + gap.roundToPx())
        val stacked = caption.width > room && caption.width > 0 && (start.width + end.width > 0)
        val row = maxOf(target.roundToPx(), start.height, end.height, if (stacked) 0 else caption.height)
        val below = if (stacked) gap.roundToPx() + caption.height else 0
        layout(width, (row + below).coerceIn(constraints.minHeight, constraints.maxHeight)) {
            start.placeRelative(0, (row - start.height) / 2)
            caption.placeRelative((width - caption.width) / 2, if (stacked) row + gap.roundToPx() else (row - caption.height) / 2)
            end.placeRelative(width - end.width, (row - end.height) / 2)
        }
    }
}

/** A disclosure around a title that opens a picker. Static headings have no outline. */
@Composable
fun SenkoNavigationPicker(onClick: () -> Unit, content: @Composable () -> Unit) {
    val face = RoundedCornerShape(SenkoRadius.xl)
    val colors = MaterialTheme.colorScheme
    Row(
        Modifier.heightIn(min = SenkoControl.hitArea).clip(face).background(colors.surfaceContainer)
            .border(SenkoBorder.hairline, colors.outlineVariant, face)
            .clickable(role = Role.Button, onClick = onClick)
            .padding(horizontal = SenkoSpace.s14, vertical = SenkoSpace.s4),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s6),
    ) {
        Box(Modifier.weight(1f, fill = false)) { content() }
        Icon(Icons.Outlined.KeyboardArrowDown, null, Modifier.size(SenkoIconSize.inline))
    }
}

/** Keep the observed host above any page-supplied title. The local label is reserved for files. */
@Composable
fun SenkoPreviewTitle(name: String, local: Boolean, detail: String? = null) {
    Column(horizontalAlignment = Alignment.CenterHorizontally) {
        Text(name, maxLines = 2, textAlign = TextAlign.Center, overflow = TextOverflow.Ellipsis,
            style = if (local) SenkoType.headline else SenkoType.headline.copy(textDirection = TextDirection.Ltr))
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s4)) {
            Icon(if (local) Icons.Outlined.Layers else Icons.Outlined.Language, null,
                Modifier.size(SenkoIconSize.small), tint = MaterialTheme.colorScheme.primary)
            Text(if (local) stringResource(R.string.preview_local_app) else detail ?: stringResource(R.string.preview_web),
                maxLines = 1, overflow = TextOverflow.Ellipsis, style = SenkoType.caption,
                color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}
