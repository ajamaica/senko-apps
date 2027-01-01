package com.usesenko.app.code.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.SubcomposeLayout
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.clearAndSetSemantics
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoActionSize
import com.usesenko.app.ui.components.SenkoCircleButton
import com.usesenko.app.ui.theme.SenkoSpace

/**
 * The first of [forms] whose [content] fits the width, or [last] where none does. Each is measured once out of the semantics
 * tree (a copy never placed), then the one that fits is composed. [content] hears whether it is the copy: what fills the
 * room that is left takes only its least there.
 */
@Composable
internal fun <Form : Any> CodeFitting(forms: List<Form>, modifier: Modifier = Modifier, last: @Composable () -> Unit,
                                      content: @Composable (form: Form, measuring: Boolean) -> Unit) {
    SubcomposeLayout(modifier) { constraints ->
        // A wide but bounded width: a capsule's label is weighted, and a Row gives weighted children nothing when unbounded.
        val wide = constraints.copy(minWidth = 0, minHeight = 0, maxWidth = MEASURE_WIDTH)
        val fits = forms.firstOrNull { form ->
            subcompose("measure" to form) { Row(Modifier.clearAndSetSemantics {}) { content(form, true) } }.single().measure(wide).width <= constraints.maxWidth
        }
        val placeable = subcompose("shown" to fits) { Row { if (fits == null) last() else content(fits, false) } }.single()
            .measure(constraints.copy(minWidth = constraints.maxWidth, minHeight = 0))
        layout(placeable.width, placeable.height) { placeable.placeRelative(0, 0) }
    }
}

/** Wider than any row, in px, so the measuring pass sees each label's full width. */
private const val MEASURE_WIDTH = 100_000

/** How a [CodeBarRow] shows its actions: as [circles] where the labelled ones don't fit, and whether it is only [measuring]. */
internal class CodeBarForm(val circles: Boolean, val measuring: Boolean)

/** The actions of a stage bar in a row: with their labels while all of them fit, else as circles that speak theirs. */
@Composable
internal fun CodeBarRow(modifier: Modifier = Modifier, content: @Composable RowScope.(CodeBarForm) -> Unit) {
    @Composable fun row(form: CodeBarForm) = Row((if (form.measuring) Modifier else Modifier.fillMaxWidth()).padding(horizontal = SenkoSpace.s12),
        Arrangement.spacedBy(SenkoSpace.s8), Alignment.CenterVertically) { content(form) }
    CodeFitting(listOf(false), modifier, last = { row(CodeBarForm(circles = true, measuring = false)) }) { circles, measuring ->
        row(CodeBarForm(circles, measuring))
    }
}

/** One action of a [CodeBarRow]: the dense compact capsule, or a circle. */
@Composable
// style: exception (Style composition: SenkoActionButton's dense compact form, or a SenkoCircleButton where the labels don't fit; draws no control look of its own)
internal fun CodeBarAction(label: String, icon: ImageVector, tag: String, circle: Boolean, onClick: () -> Unit, modifier: Modifier = Modifier,
                           enabled: Boolean = true, kind: SenkoActionKind = SenkoActionKind.Secondary) {
    if (circle) SenkoCircleButton(icon, label, onClick, modifier.testTag(tag), enabled)
    else SenkoActionButton(label, icon, onClick, kind = kind, size = SenkoActionSize.Compact, enabled = enabled, dense = true, singleLine = true,
        modifier = modifier.testTag(tag))
}
