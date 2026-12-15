package com.usesenko.app.ui.settings.kit

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.Check
import androidx.compose.material3.Icon
import androidx.compose.material3.LocalMinimumInteractiveComponentSize
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchColors
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.usesenko.app.ui.direction.inAppDirection
import com.usesenko.app.ui.direction.leftToRight
import com.usesenko.app.ui.direction.typesLeftToRight
import com.usesenko.app.ui.direction.withContentDirection
import com.usesenko.app.ui.components.SenkoField
import com.usesenko.app.ui.theme.SenkoControl
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoIconSize

/*
 * Rows for a SettingsGroup. Every row is at least 60dp tall, keeps its label
 * aligned whether or not it has an icon, and draws no divider of its own.
 *
 * - SettingsItem: the base row (info rows, status rows, custom trailing).
 * - NavigationRow: opens another screen or system page; shows a chevron.
 * - ValueRow: label with a current value on the trailing edge.
 * - SwitchRow: the whole row toggles; the switch is decorative.
 * - ChoiceRow: one option of a single-choice list; ember check when selected.
 * - DestructiveRow: an irreversible action, in the error colour.
 * - TextFieldRow: an editable text field inside a card.
 */

/**
 * Base settings row: optional neutral [icon], [title], optional [subtitle] and a
 * [trailing] slot. Clickable when [onClick] is set.
 *
 * @param leading Replaces the icon frame with custom art (a painter, a mark).
 *   It is placed in the same 30dp frame so labels stay aligned.
 * @param iconTint Defaults to ink. Only pass `colorScheme.error` (destructive)
 *   or `onSurfaceVariant` (a disabled or neutral state); never a hex colour.
 * @param showChevron Draws the disclosure chevron. [NavigationRow] sets it.
 * @param onClickLabel Accessibility verb for the click action, when the title
 *   alone doesn't say what tapping does.
 * @param userContent The title, subtitle and value are user or data content (a chat title, a path, a model name):
 *   each reads in its own direction. Off for localized chrome, which follows the app direction even when it starts
 *   with a Latin brand ("GitHub …" in Arabic).
 */
@Composable
fun SettingsItem(
    title: String,
    modifier: Modifier = Modifier,
    subtitle: String? = null,
    icon: ImageVector? = null,
    iconTint: Color = MaterialTheme.colorScheme.onSurface,
    leading: (@Composable () -> Unit)? = null,
    titleColor: Color = MaterialTheme.colorScheme.onSurface,
    enabled: Boolean = true,
    onClick: (() -> Unit)? = null,
    onClickLabel: String? = null,
    showChevron: Boolean = false,
    minHeight: Dp = SettingsMetrics.RowMinHeight,
    userContent: Boolean = false,
    trailing: (@Composable () -> Unit)? = null,
) {
    RowFrame(
        modifier = modifier.then(
            if (onClick != null) {
                Modifier.clickable(enabled = enabled, onClickLabel = onClickLabel, onClick = onClick)
            } else {
                Modifier
            },
        ),
        hasLeading = icon != null || leading != null,
        minHeight = minHeight,
        enabled = enabled,
        leading = {
            if (leading != null) leading() else if (icon != null) RowIcon(icon, iconTint)
        },
        label = { RowLabel(title, subtitle, titleColor, userContent) },
        trailing = {
            if (trailing != null) {
                Spacer(Modifier.width(12.dp))
                trailing()
            }
            if (showChevron) {
                Spacer(Modifier.width(4.dp))
                Icon(
                    imageVector = Icons.AutoMirrored.Filled.KeyboardArrowRight,
                    contentDescription = null,
                    modifier = Modifier.size(SenkoIconSize.control),
                    tint = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.5f),
                )
            }
        },
    )
}

/**
 * Opens another screen, sheet or system page. Shows a chevron and, optionally,
 * the current [value] before it.
 */
@Composable
fun NavigationRow(
    title: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    subtitle: String? = null,
    icon: ImageVector? = null,
    value: String? = null,
    enabled: Boolean = true,
    leading: (@Composable () -> Unit)? = null,
    userContent: Boolean = false,
) {
    SettingsItem(
        title = title,
        modifier = modifier,
        subtitle = subtitle,
        icon = icon,
        leading = leading,
        enabled = enabled,
        onClick = onClick,
        showChevron = true,
        userContent = userContent,
        trailing = value?.let { { ValueText(it, MaterialTheme.colorScheme.onSurfaceVariant, userContent) } },
    )
}

/**
 * A label with its current value on the trailing edge. Read-only unless
 * [onClick] is set, in which case it shows a chevron.
 */
@Composable
fun ValueRow(
    title: String,
    value: String,
    modifier: Modifier = Modifier,
    subtitle: String? = null,
    icon: ImageVector? = null,
    valueColor: Color = MaterialTheme.colorScheme.onSurfaceVariant,
    onClick: (() -> Unit)? = null,
    userContent: Boolean = false,
) {
    SettingsItem(
        title = title,
        modifier = modifier,
        subtitle = subtitle,
        icon = icon,
        onClick = onClick,
        showChevron = onClick != null,
        userContent = userContent,
        trailing = { ValueText(value, valueColor, userContent) },
    )
}

/**
 * A setting that is on or off. The whole row is one toggle for touch and
 * TalkBack; the switch is drawn at its natural size without inflating the row
 * (see [RowSwitch]).
 */
@Composable
fun SwitchRow(
    title: String,
    checked: Boolean,
    onCheckedChange: (Boolean) -> Unit,
    modifier: Modifier = Modifier,
    subtitle: String? = null,
    icon: ImageVector? = null,
    enabled: Boolean = true,
) {
    RowFrame(
        modifier = modifier.toggleable(
            value = checked,
            enabled = enabled,
            role = Role.Switch,
            onValueChange = onCheckedChange,
        ),
        hasLeading = icon != null,
        enabled = enabled,
        leading = { if (icon != null) RowIcon(icon, MaterialTheme.colorScheme.primary) },
        label = { RowLabel(title, subtitle, MaterialTheme.colorScheme.onSurface) },
        trailing = {
            Spacer(Modifier.width(12.dp))
            RowSwitch(checked = checked, onCheckedChange = null, enabled = enabled)
        },
    )
}

/**
 * One option in a single-choice list. Put the options of one question in the
 * same [SettingsGroup] (add `Modifier.selectableGroup()` to the group for
 * TalkBack). The selected option shows an ember check. [selected] null is the
 * action form: a row that acts at once (insert this chart, go to this slide),
 * read as a button with no selected state, no check frame, its icon muted
 * (`onSurfaceVariant`), and a 48 dp minimum height (a list in a dialog, not a
 * Settings row's 60).
 */
@Composable
fun ChoiceRow(
    title: String,
    selected: Boolean?,
    onSelect: () -> Unit,
    modifier: Modifier = Modifier,
    subtitle: String? = null,
    icon: ImageVector? = null,
    leading: (@Composable () -> Unit)? = null,
    userContent: Boolean = false,
    enabled: Boolean = true,
) {
    val action = selected == null
    RowFrame(
        modifier = if (action) modifier.clickable(enabled = enabled, role = Role.Button, onClick = onSelect)
            else modifier.selectable(selected = selected == true, enabled = enabled, role = Role.RadioButton, onClick = onSelect),
        hasLeading = icon != null || leading != null,
        // The action form: 48 dp, with the padding that lets a one-line row with its icon frame stay at 48.
        minHeight = if (action) SenkoControl.hitArea else SettingsMetrics.RowMinHeight,
        verticalPadding = if (action) SenkoSpace.s8 else SettingsMetrics.RowVerticalPadding,
        enabled = enabled,
        leading = {
            if (leading != null) leading()
            else if (icon != null) RowIcon(icon, if (action) MaterialTheme.colorScheme.onSurfaceVariant else MaterialTheme.colorScheme.primary)
        },
        label = { RowLabel(title, subtitle, MaterialTheme.colorScheme.onSurface, userContent) },
        trailing = {
            if (!action) {
                Spacer(Modifier.width(12.dp))
                // The frame is always there, so the label does not reflow when the selection moves.
                Box(modifier = Modifier.size(22.dp), contentAlignment = Alignment.Center) {
                    if (selected == true) {
                        Icon(
                            imageVector = Icons.Filled.Check,
                            contentDescription = null,
                            modifier = Modifier.size(SenkoIconSize.large),
                            tint = MaterialTheme.colorScheme.primary,
                        )
                    }
                }
            }
        },
    )
}

/**
 * An irreversible or data-removing action (clear, delete, reset). Title and
 * icon use the error colour. Confirm with a `SenkoDialog` first.
 */
@Composable
fun DestructiveRow(
    title: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    subtitle: String? = null,
    icon: ImageVector? = null,
    enabled: Boolean = true,
) {
    SettingsItem(
        title = title,
        modifier = modifier,
        subtitle = subtitle,
        icon = icon,
        iconTint = MaterialTheme.colorScheme.error,
        titleColor = MaterialTheme.colorScheme.error,
        enabled = enabled,
        onClick = onClick,
    )
}

/**
 * An editable value inside a card: a Style [SenkoField], its label above the box.
 *
 * @param monospace For keys, paths and other literal tokens.
 * @param maxLines Cap for a multi-line field before it scrolls internally.
 * @param supportingText Help or error text under the field.
 */
@Composable
fun TextFieldRow(
    value: String,
    onValueChange: (String) -> Unit,
    label: String,
    modifier: Modifier = Modifier,
    placeholder: String? = null,
    supportingText: String? = null,
    isError: Boolean = false,
    enabled: Boolean = true,
    singleLine: Boolean = true,
    maxLines: Int = if (singleLine) 1 else Int.MAX_VALUE,
    monospace: Boolean = false,
    keyboardOptions: KeyboardOptions = KeyboardOptions.Default,
    keyboardActions: KeyboardActions = KeyboardActions.Default,
    visualTransformation: VisualTransformation = VisualTransformation.None,
    trailingIcon: (@Composable () -> Unit)? = null,
) {
    val textStyle: TextStyle = if (monospace) {
        MaterialTheme.typography.bodyMedium.copy(fontFamily = FontFamily.Monospace)
    } else {
        MaterialTheme.typography.bodyLarge
    }.let { style ->
        // Keys, tokens, URLs and numbers read left-to-right in every app language; the row around them mirrors.
        // Prose (a name, instructions) reads in its own direction: English instructions stay left-to-right in Arabic.
        if (monospace || keyboardOptions.keyboardType.typesLeftToRight()) style.leftToRight() else style.withContentDirection()
    }
    SenkoField(
        label = label,
        value = value,
        onValueChange = onValueChange,
        placeholder = placeholder.orEmpty(),
        singleLine = singleLine,
        maxLines = maxLines,
        keyboardOptions = keyboardOptions,
        isError = isError,
        supportingText = supportingText,
        enabled = enabled,
        textStyle = textStyle,
        visualTransformation = visualTransformation,
        keyboardActions = keyboardActions,
        trailing = trailingIcon,
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = SettingsMetrics.RowHorizontalPadding, vertical = SenkoSpace.s10),
    )
}

/**
 * A [Switch] that does not inflate the row it sits in.
 *
 * Compose applies `LocalMinimumInteractiveComponentSize` (48dp) to Switch, so
 * although it draws at 32dp it measures at 48. Inside a padded row that made
 * every switch row taller than its neighbours (measured on a Pixel 6: 190px vs
 * 147px, a visible 16dp step in the same card). iOS has no equivalent, so it
 * was an Android-only artefact.
 *
 * Waiving the minimum is safe only when the switch sits inside a larger
 * surface that toggles the same state, as in [SwitchRow], where the whole
 * 60dp row is the touch target. Do NOT use it for a standalone switch that is
 * the only touch target.
 */
@Composable
fun RowSwitch(
    checked: Boolean,
    onCheckedChange: ((Boolean) -> Unit)?,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
    colors: SwitchColors = SwitchDefaults.colors(),
) {
    CompositionLocalProvider(LocalMinimumInteractiveComponentSize provides Dp.Unspecified) {
        Switch(
            checked = checked,
            onCheckedChange = onCheckedChange,
            modifier = modifier,
            enabled = enabled,
            colors = colors,
        )
    }
}

// ─── Internals ─────────────────────────────────────────────────────────────────

@Composable
internal fun RowFrame(
    modifier: Modifier,
    hasLeading: Boolean,
    minHeight: Dp = SettingsMetrics.RowMinHeight,
    enabled: Boolean = true,
    verticalPadding: Dp = SettingsMetrics.RowVerticalPadding,
    leading: @Composable () -> Unit,
    label: @Composable () -> Unit,
    trailing: @Composable () -> Unit,
) {
    Row(
        modifier = Modifier
            .defaultSettingsDividerInset(if (hasLeading) SettingsMetrics.LabelInsetWithIcon else SettingsMetrics.RowHorizontalPadding)
            .then(modifier)
            .fillMaxWidth()
            .heightIn(min = minHeight)
            .padding(horizontal = SettingsMetrics.RowHorizontalPadding, vertical = verticalPadding)
            .then(if (enabled) Modifier else Modifier.alpha(0.5f)),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (hasLeading) {
            Box(Modifier.size(SettingsMetrics.IconFrame), contentAlignment = Alignment.Center) { leading() }
            Spacer(Modifier.width(SettingsMetrics.IconGap))
        }
        Box(Modifier.weight(1f)) { label() }
        trailing()
    }
}

@Composable
private fun RowIcon(icon: ImageVector, tint: Color) {
    Icon(icon, contentDescription = null, tint = tint, modifier = Modifier.size(SettingsMetrics.IconSize))
}

@Composable
private fun RowLabel(title: String, subtitle: String?, titleColor: Color, userContent: Boolean = false) {
    // User content (chat titles, paths, model names) reads in its own direction, so "/var/senko/shared" keeps its
    // leading slash in Arabic; chrome keeps the app direction. The column still starts on the reading start edge.
    Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
        Text(title, style = MaterialTheme.typography.bodyLarge.inOwnDirectionIf(userContent), color = titleColor)
        if (subtitle != null) {
            Text(subtitle, style = MaterialTheme.typography.bodySmall.inOwnDirectionIf(userContent), color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}

@Composable
private fun ValueText(value: String, color: Color, userContent: Boolean = false) {
    Text(
        value,
        modifier = Modifier.widthIn(max = 160.dp),
        style = MaterialTheme.typography.bodyMedium.inOwnDirectionIf(userContent),
        color = color,
        maxLines = 1,
        overflow = TextOverflow.Ellipsis,
    )
}

/**
 * Content direction for user content; localized chrome in the app direction. Compose's own default follows the locale's
 * direction rather than the layout's (an English test host resolved an Arabic label as left-to-right), so chrome sets it.
 */
@Composable
private fun TextStyle.inOwnDirectionIf(userContent: Boolean): TextStyle = if (userContent) withContentDirection() else inAppDirection()
