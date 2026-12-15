package com.usesenko.app.ui.components

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.ui.semantics.Role
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Search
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
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.error
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.ImeAction
import com.usesenko.app.ui.theme.SenkoControl
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoType
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.platform.testTag
import com.usesenko.app.ui.theme.SenkoOpacity

/**
 * Senko Style 1.0 labelled field: label above, then a 48 dp `surface` box (radius 12, 1 dp `line` border, 2 dp ember while
 * focused, `error` when [isError]), then [supportingText]. [enabled] false dims the field to 0.4 and stops input.
 * [textStyle] replaces `body` for the typed text (a monospace field passes its own); [visualTransformation] masks a
 * password; [keyboardActions] answers the IME action; [testTag] tags the text field itself, and [modifier] (with any test tag in it) goes on the text field too: the label, the box and [supportingText] are drawn in its decoration, so they are the field's own semantics, and with [isError] the help line is the field's error. [maxLines] caps a
 * multi-line field's growth and [minLines] its starting height; [readOnly] shows a value that can be selected and
 * copied but not changed; [trailing] sits at the end inside the box (a show/hide toggle for a secret).
 * [onClick] (read-only only) makes the field a picker: the value is shown, not editable, and a tap on the field (label
 * or box, never [trailing]) runs [onClick] as a normal click (touch slop, cancelled when a scrolling parent takes the
 * drag, the box fills `raised` while pressed, TalkBack hears the label and value with "double-tap to activate"); the
 * keyboard never shows. [showsLabel] false is the inline form for a field that takes a row's place (renaming a layer
 * in its list): the box alone, the label read by TalkBack as the field's description. [fillsHeight] makes the box fill
 * the height [modifier] gives the field (a fixed height or a weight), the text starting at its top: a page-filling
 * editor (a memory or skill file) or a fixed-height paste box.
 */
@Composable
fun SenkoField(
    label: String,
    value: String,
    onValueChange: (String) -> Unit,
    placeholder: String = "",
    singleLine: Boolean = true,
    keyboardOptions: KeyboardOptions = KeyboardOptions.Default,
    isError: Boolean = false,
    supportingText: String? = null,
    enabled: Boolean = true,
    textStyle: TextStyle = SenkoType.body,
    visualTransformation: VisualTransformation = VisualTransformation.None,
    keyboardActions: KeyboardActions = KeyboardActions.Default,
    testTag: String? = null,
    modifier: Modifier = Modifier,
    maxLines: Int = if (singleLine) 1 else Int.MAX_VALUE,
    minLines: Int = 1,
    readOnly: Boolean = false,
    trailing: (@Composable () -> Unit)? = null,
    onClick: (() -> Unit)? = null,
    showsLabel: Boolean = true,
    fillsHeight: Boolean = false,
) {
    val colors = MaterialTheme.colorScheme
    var focused by remember { mutableStateOf(false) }
    if (onClick != null) {
        require(readOnly) { "SenkoField's onClick is for a read-only picker field" }
        val interaction = remember { MutableInteractionSource() }
        val pressed by interaction.collectIsPressedAsState()
        Box(
            modifier.fillMaxWidth().then(if (testTag != null) Modifier.testTag(testTag) else Modifier)
                .alpha(if (enabled) 1f else SenkoOpacity.disabled)
                .clickable(interaction, indication = null, enabled = enabled, role = Role.Button, onClickLabel = label, onClick = onClick)
                .semantics(mergeDescendants = true) { if (isError) error(supportingText ?: label) },
        ) {
            FieldDecoration(label, value.isEmpty(), placeholder, textStyle, isError, focused = false, supportingText, trailing, pressed = pressed) {
                Text(value, style = textStyle, color = colors.onSurface, maxLines = maxLines, minLines = minLines)
            }
        }
        return
    }
    BasicTextField(
        value, onValueChange, enabled = enabled, singleLine = singleLine, maxLines = maxLines, minLines = minLines, readOnly = readOnly, keyboardOptions = keyboardOptions,
        keyboardActions = keyboardActions, visualTransformation = visualTransformation,
        textStyle = textStyle.copy(color = colors.onSurface), cursorBrush = SolidColor(colors.primary),
        modifier = fieldModifier(modifier, testTag, enabled, isError, supportingText, label) { focused = it }
            .then(if (showsLabel) Modifier else Modifier.semantics { contentDescription = label }),
        decorationBox = { inner -> FieldDecoration(label, value.isEmpty(), placeholder, textStyle, isError, focused, supportingText, trailing,
            showsLabel = showsLabel, fillsHeight = fillsHeight, inner = inner) },
    )
}

/**
 * The same field over a [TextFieldValue], for a caller that sets the text and the cursor together (a suggested name
 * filled in with the cursor at its end). Look, semantics and parameters as the [String] form.
 */
@Composable
fun SenkoField(
    label: String,
    value: TextFieldValue,
    onValueChange: (TextFieldValue) -> Unit,
    placeholder: String = "",
    singleLine: Boolean = true,
    keyboardOptions: KeyboardOptions = KeyboardOptions.Default,
    isError: Boolean = false,
    supportingText: String? = null,
    enabled: Boolean = true,
    textStyle: TextStyle = SenkoType.body,
    keyboardActions: KeyboardActions = KeyboardActions.Default,
    testTag: String? = null,
    modifier: Modifier = Modifier,
    maxLines: Int = if (singleLine) 1 else Int.MAX_VALUE,
    minLines: Int = 1,
    trailing: (@Composable () -> Unit)? = null,
) {
    val colors = MaterialTheme.colorScheme
    var focused by remember { mutableStateOf(false) }
    BasicTextField(
        value, onValueChange, enabled = enabled, singleLine = singleLine, maxLines = maxLines, minLines = minLines, keyboardOptions = keyboardOptions,
        keyboardActions = keyboardActions,
        textStyle = textStyle.copy(color = colors.onSurface), cursorBrush = SolidColor(colors.primary),
        modifier = fieldModifier(modifier, testTag, enabled, isError, supportingText, label) { focused = it },
        decorationBox = { inner -> FieldDecoration(label, value.text.isEmpty(), placeholder, textStyle, isError, focused, supportingText, trailing, inner = inner) },
    )
}

private fun fieldModifier(modifier: Modifier, testTag: String?, enabled: Boolean, isError: Boolean, supportingText: String?,
    label: String, onFocus: (Boolean) -> Unit): Modifier =
    modifier.fillMaxWidth().then(if (testTag != null) Modifier.testTag(testTag) else Modifier)
        .alpha(if (enabled) 1f else SenkoOpacity.disabled)
        .onFocusChanged { onFocus(it.isFocused) }
        .then(if (isError) Modifier.semantics { error(supportingText ?: label) } else Modifier)

/**
 * The label, the box and the help line, drawn inside the text field's decoration so they belong to its own
 * accessibility node: TalkBack reads the label on the field, and an error is the field's error.
 */
@Composable
private fun FieldDecoration(label: String, empty: Boolean, placeholder: String, textStyle: TextStyle, isError: Boolean,
    focused: Boolean, supportingText: String?, trailing: (@Composable () -> Unit)?, pressed: Boolean = false, showsLabel: Boolean = true,
    fillsHeight: Boolean = false, inner: @Composable () -> Unit) {
    val colors = MaterialTheme.colorScheme
    val shape = RoundedCornerShape(SenkoControl.Field.radius)
    val edge = when { isError -> colors.error; focused -> colors.primary; else -> colors.outlineVariant }
    Column(if (fillsHeight) Modifier.fillMaxHeight() else Modifier,
        verticalArrangement = androidx.compose.foundation.layout.Arrangement.spacedBy(SenkoControl.Field.labelGap)) {
        if (showsLabel) Text(label, style = SenkoType.emphasis(SenkoType.footnote), color = colors.onSurfaceVariant)
        Row(
            Modifier.fillMaxWidth().then(if (fillsHeight) Modifier.weight(1f) else Modifier).heightIn(min = SenkoControl.Field.height)
                .background(if (pressed) colors.surfaceContainerHigh else colors.surfaceContainer, shape)
                .border(if (focused) SenkoControl.Field.borderWidthFocused else SenkoControl.Field.borderWidth, edge, shape),
            verticalAlignment = if (fillsHeight) Alignment.Top else Alignment.CenterVertically,
        ) {
            Box(
                Modifier.weight(1f).padding(start = SenkoControl.Field.paddingHorizontal, top = SenkoSpace.s12, bottom = SenkoSpace.s12,
                    end = if (trailing == null) SenkoControl.Field.paddingHorizontal else SenkoSpace.s0),
                contentAlignment = if (fillsHeight) Alignment.TopStart else Alignment.CenterStart,
            ) {
                if (empty && placeholder.isNotEmpty()) Text(placeholder, style = textStyle, color = colors.onSurfaceVariant)
                inner()
            }
            if (trailing != null) trailing()
        }
        if (supportingText != null) Text(supportingText, style = SenkoType.caption, color = if (isError) colors.error else colors.onSurfaceVariant)
    }
}

/**
 * Senko Style 1.0 search field: a 48 dp `surface` box with a leading search glyph and a placeholder. [trailing] sits at
 * the end inside the box (a clear button). [icon] replaces the glyph (a replace field's); [keyboardActions] answers
 * the keyboard's [imeAction] key (Search; a replace field's Done); [fieldModifier] goes on the editable field itself
 * (a focus requester, hardware keys).
 */
@Composable
fun SenkoSearchField(
    text: String,
    onChange: (String) -> Unit,
    placeholder: String,
    modifier: Modifier = Modifier,
    trailing: (@Composable () -> Unit)? = null,
    testTag: String? = null,
    icon: androidx.compose.ui.graphics.vector.ImageVector = Icons.Outlined.Search,
    keyboardActions: KeyboardActions = KeyboardActions.Default,
    fieldModifier: Modifier = Modifier,
    imeAction: ImeAction = ImeAction.Search,
) {
    val colors = MaterialTheme.colorScheme
    var focused by remember { mutableStateOf(false) }
    val shape = RoundedCornerShape(SenkoControl.Field.radius)
    Row(
        modifier.fillMaxWidth().heightIn(min = SenkoControl.Field.height).background(colors.surfaceContainer, shape)
            .border(if (focused) SenkoControl.Field.borderWidthFocused else SenkoControl.Field.borderWidth,
                if (focused) colors.primary else colors.outlineVariant, shape)
            .padding(start = SenkoControl.Field.paddingHorizontal, end = if (trailing == null) SenkoControl.Field.paddingHorizontal else SenkoSpace.s0),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(icon, null, Modifier.size(SenkoIconSize.control), tint = colors.onSurfaceVariant)
        Spacer(Modifier.width(SenkoSpace.s8))
        Box(Modifier.weight(1f), contentAlignment = Alignment.CenterStart) {
            // The editable node carries the placeholder as its description: the drawn hint is not a second TalkBack stop.
            if (text.isEmpty()) Text(placeholder, Modifier.clearAndSetSemantics {}, style = SenkoType.body, color = colors.onSurfaceVariant, maxLines = 1)
            BasicTextField(
                text, onChange, singleLine = true, textStyle = SenkoType.body.copy(color = colors.onSurface),
                cursorBrush = SolidColor(colors.primary),
                keyboardOptions = KeyboardOptions(imeAction = imeAction), keyboardActions = keyboardActions,
                modifier = fieldModifier.fillMaxWidth().onFocusChanged { focused = it.isFocused }.semantics { contentDescription = placeholder }
                    .then(if (testTag != null) Modifier.testTag(testTag) else Modifier),
            )
        }
        if (trailing != null) trailing()
    }
}

/**
 * The same search field over a [TextFieldValue], for a field that keeps an IME composition to itself (Code's find and
 * search: only committed text is a query). [icon] null draws no glyph (Code's find bar); [textStyle] sets the face (Code's
 * monospaced queries at `body` size); [keyboardOptions] replace the plain search keyboard (no autocorrect, no capitals).
 * Frame, height, focus border and placeholder are the search field's.
 */
@Composable
fun SenkoSearchField(
    value: TextFieldValue,
    onValueChange: (TextFieldValue) -> Unit,
    placeholder: String,
    modifier: Modifier = Modifier,
    trailing: (@Composable () -> Unit)? = null,
    testTag: String? = null,
    icon: androidx.compose.ui.graphics.vector.ImageVector? = Icons.Outlined.Search,
    keyboardOptions: KeyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
    keyboardActions: KeyboardActions = KeyboardActions.Default,
    fieldModifier: Modifier = Modifier,
    textStyle: TextStyle = SenkoType.body,
) {
    val colors = MaterialTheme.colorScheme
    var focused by remember { mutableStateOf(false) }
    val shape = RoundedCornerShape(SenkoControl.Field.radius)
    Row(
        modifier.heightIn(min = SenkoControl.Field.height).background(colors.surfaceContainer, shape)
            .border(if (focused) SenkoControl.Field.borderWidthFocused else SenkoControl.Field.borderWidth,
                if (focused) colors.primary else colors.outlineVariant, shape)
            .padding(start = SenkoControl.Field.paddingHorizontal, end = if (trailing == null) SenkoControl.Field.paddingHorizontal else SenkoSpace.s0),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (icon != null) {
            Icon(icon, null, Modifier.size(SenkoIconSize.control), tint = colors.onSurfaceVariant)
            Spacer(Modifier.width(SenkoSpace.s8))
        }
        Box(Modifier.weight(1f), contentAlignment = Alignment.CenterStart) {
            if (value.text.isEmpty()) Text(placeholder, Modifier.clearAndSetSemantics {}, style = SenkoType.body, color = colors.onSurfaceVariant, maxLines = 1)
            BasicTextField(
                value, onValueChange, singleLine = true, textStyle = textStyle.copy(color = colors.onSurface),
                cursorBrush = SolidColor(colors.primary), keyboardOptions = keyboardOptions, keyboardActions = keyboardActions,
                modifier = fieldModifier.fillMaxWidth().onFocusChanged { focused = it.isFocused }.semantics { contentDescription = placeholder }
                    .then(if (testTag != null) Modifier.testTag(testTag) else Modifier),
            )
        }
        if (trailing != null) trailing()
    }
}
