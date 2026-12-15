package com.usesenko.app.ui.components

import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import com.usesenko.app.ui.settings.kit.ChoiceRow

/** Senko Style 1.0 pick-one row. The Settings kit row already shows the trailing ember check (Q15), so this forwards to it. */
@Composable
fun SenkoChoiceRow(
    title: String,
    selected: Boolean,
    onSelect: () -> Unit,
    modifier: Modifier = Modifier,
    subtitle: String? = null,
    icon: ImageVector? = null,
    leading: (@Composable () -> Unit)? = null,
    userContent: Boolean = false,
) = ChoiceRow(title, selected, onSelect, modifier, subtitle, icon, leading, userContent)

/**
 * The action form: a row that acts at once when tapped (insert this chart type, go to this slide), not a choice that
 * stays picked. TalkBack reads it as a button with no selected state; no check frame; [icon] muted (`onSurfaceVariant`);
 * a 48 dp minimum height (the Settings selection form keeps its 60). [enabled] false dims it and ignores taps.
 */
@Composable
fun SenkoChoiceRow(
    title: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    subtitle: String? = null,
    icon: ImageVector? = null,
    userContent: Boolean = false,
    enabled: Boolean = true,
) = ChoiceRow(title, null, onClick, modifier, subtitle, icon, null, userContent, enabled)
