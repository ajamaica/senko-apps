package com.usesenko.app.ui.components

import androidx.compose.material3.Checkbox
import androidx.compose.material3.CheckboxColors
import androidx.compose.material3.CheckboxDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier

/**
 * Senko Style 1.0 checkbox: the platform checkbox in Style colours. Checked fills `ember` (`primary`) with an
 * `onEmber` check; unchecked is a `secondary` (`onSurfaceVariant`) outline; disabled is Material's dimmed form.
 * [destructive] fills `error` with an `onError` check, for a choice of what an action will delete (History's delete
 * list). [onCheckedChange] null makes it a picture of the state for a row that is itself the toggle (the row carries
 * the role and the click). With [onCheckedChange] it is its own touch target, Material's minimum interactive size where
 * the theme gives one (`LocalMinimumInteractiveComponentSize`).
 */
@Composable
fun SenkoCheckbox(
    checked: Boolean,
    onCheckedChange: ((Boolean) -> Unit)?,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
    destructive: Boolean = false,
) {
    Checkbox(checked, onCheckedChange, modifier, enabled, colors = senkoCheckboxColors(destructive))
}

/** The checkbox's colours: [SenkoCheckbox]'s roles, for a test or a caller that reads them. */
@Composable
fun senkoCheckboxColors(destructive: Boolean = false): CheckboxColors {
    val colors = MaterialTheme.colorScheme
    return CheckboxDefaults.colors(
        checkedColor = if (destructive) colors.error else colors.primary,
        uncheckedColor = colors.onSurfaceVariant,
        checkmarkColor = if (destructive) colors.onError else colors.onPrimary,
    )
}
