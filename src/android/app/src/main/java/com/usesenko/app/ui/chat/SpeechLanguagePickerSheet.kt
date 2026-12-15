package com.usesenko.app.ui.chat

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.speech.SpeechRecognitionManager
import com.usesenko.app.ui.theme.ChatColors
import java.text.Collator
import java.util.Locale

/**
 * The rows to offer: the device's language first, then by name as the device spells it. An engine
 * that reports nothing stays empty so the sheet can say so; otherwise the current locale is always
 * there, and a tag appears once because rows are keyed on it.
 */
internal fun speechLocaleChoices(supported: List<Locale>, current: Locale, device: Locale): List<Locale> {
    if (supported.isEmpty()) return emptyList()
    val collator = Collator.getInstance(device)
    return (supported + current)
        .distinctBy { it.toLanguageTag() }
        .sortedWith(
            compareBy<Locale> { it.language != device.language }
                .thenComparator { a, b -> collator.compare(a.getDisplayName(device), b.getDisplayName(device)) },
        )
}

@Composable
fun SpeechLanguagePickerSheet(onDismiss: () -> Unit) {
    val supported by SpeechRecognitionManager.supportedLocales.collectAsState()
    val current by SpeechRecognitionManager.locale.collectAsState()
    val choices = remember(supported, current) { speechLocaleChoices(supported, current, Locale.getDefault()) }
    StandardChatSheet(title = stringResource(R.string.speech_lang_picker_title), onDismiss = onDismiss) {
        if (choices.isEmpty()) {
            Text(
                stringResource(R.string.speech_lang_picker_empty),
                style = MaterialTheme.typography.bodyMedium,
                color = ChatColors.secondaryText,
                modifier = Modifier.fillMaxWidth().padding(24.dp),
            )
        } else {
            LazyColumn(Modifier.fillMaxWidth().selectableGroup()) {
                items(choices, key = { it.toLanguageTag() }) { locale ->
                    SpeechLocaleRow(locale, selected = locale.toLanguageTag() == current.toLanguageTag()) {
                        SpeechRecognitionManager.selectLocale(locale)
                        onDismiss()
                    }
                }
            }
        }
    }
}

@Composable
private fun SpeechLocaleRow(locale: Locale, selected: Boolean, onSelect: () -> Unit) {
    val tag = locale.toLanguageTag()
    val name = locale.getDisplayName(locale).ifEmpty { tag }
    val row = Modifier
        .fillMaxWidth()
        .heightIn(min = 56.dp)
        .selectable(selected = selected, role = Role.RadioButton, onClick = onSelect)
        .padding(horizontal = 20.dp, vertical = 8.dp)
    Row(row, Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
        LanguageInitials(locale)
        Column(Modifier.weight(1f)) {
            Text(name, color = ChatColors.primaryText, style = MaterialTheme.typography.bodyLarge)
            Text(tag, color = ChatColors.secondaryText, style = MaterialTheme.typography.bodySmall)
        }
        if (selected) {
            Icon(Icons.Outlined.Check, stringResource(R.string.speech_lang_picker_selected), tint = MaterialTheme.colorScheme.primary)
        }
    }
}

/** The language's first two letters, upper case, in a small round badge. */
@Composable
private fun LanguageInitials(locale: Locale) {
    val initials = locale.language.take(2).uppercase(Locale.ROOT)
    Box(Modifier.size(30.dp).background(ChatColors.secondaryBg, CircleShape), contentAlignment = Alignment.Center) {
        Text(initials, color = ChatColors.secondaryText, style = MaterialTheme.typography.labelSmall)
    }
}
