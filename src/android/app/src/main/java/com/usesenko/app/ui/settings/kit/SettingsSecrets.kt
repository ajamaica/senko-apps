package com.usesenko.app.ui.settings.kit

import com.usesenko.app.ui.components.SenkoIconTone
import com.usesenko.app.ui.components.SenkoIconButton
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.os.PersistableBundle
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Visibility
import androidx.compose.material.icons.outlined.VisibilityOff
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation
import com.usesenko.app.R

/*
 * Secrets in settings forms.
 *
 * - SecretFieldRow: a TextFieldRow that draws dots until its eye is tapped.
 * - SecretFieldKeyboard: the keyboard such a field asks for.
 * - copySensitive: puts text on the clipboard without a system preview.
 */

/** A password keyboard: no autocorrect, no suggestions, nothing for the keyboard to learn. */
val SecretFieldKeyboard: KeyboardOptions = KeyboardOptions(
    capitalization = KeyboardCapitalization.None,
    autoCorrectEnabled = false,
    keyboardType = KeyboardType.Password,
)

/**
 * A [TextFieldRow] for a value that must not be read over a shoulder: a stored
 * value opens masked and a typed one is masked as it is typed. The eye at the
 * end shows it and hides it again. Showing is not kept: a recreated or reopened
 * form is masked.
 *
 * The field holds and hands back the text as typed; only its drawing changes.
 *
 * @param identity What the field belongs to (the edited entry, the provider). When a row is reused for another
 *   one, the new value starts masked whatever the last one was.
 * @param showLabel What the eye says while the value is masked.
 * @param hideLabel What the eye says while the value is shown.
 */
@Composable
fun SecretFieldRow(
    value: String,
    onValueChange: (String) -> Unit,
    label: String,
    modifier: Modifier = Modifier,
    placeholder: String? = null,
    enabled: Boolean = true,
    singleLine: Boolean = true,
    maxLines: Int = if (singleLine) 1 else Int.MAX_VALUE,
    identity: Any? = null,
    showLabel: String = stringResource(R.string.show),
    hideLabel: String = stringResource(R.string.hide),
) {
    var shown by remember(identity) { mutableStateOf(false) }
    TextFieldRow(
        value = value,
        onValueChange = onValueChange,
        label = label,
        modifier = modifier,
        placeholder = placeholder,
        enabled = enabled,
        singleLine = singleLine,
        maxLines = maxLines,
        monospace = true,
        keyboardOptions = SecretFieldKeyboard,
        visualTransformation = if (shown) VisualTransformation.None else PasswordVisualTransformation(),
        trailingIcon = {
            SenkoIconButton(if (shown) Icons.Outlined.VisibilityOff else Icons.Outlined.Visibility, if (shown) hideLabel else showLabel, onClick = { shown = !shown }, selected = null, tone = SenkoIconTone.Muted)
        },
    )
}

/**
 * The extra that marks a clip as sensitive. The platform published it as `ClipDescription.EXTRA_IS_SENSITIVE` in
 * API 33 and reads the same key on the versions before that honour it, so one name serves every version.
 */
private const val EXTRA_IS_SENSITIVE = "android.content.extra.IS_SENSITIVE"

/** A plain-text clip the system does not show in its clipboard preview. */
fun sensitiveClip(text: String): ClipData = ClipData.newPlainText("", text).apply {
    description.extras = PersistableBundle().apply { putBoolean(EXTRA_IS_SENSITIVE, true) }
}

/** Copies [text] as a [sensitiveClip]: for anything that holds or may hold a secret. */
fun Context.copySensitive(text: String): Boolean {
    val clipboard = getSystemService(ClipboardManager::class.java) ?: return false
    clipboard.setPrimaryClip(sensitiveClip(text))
    return true
}
