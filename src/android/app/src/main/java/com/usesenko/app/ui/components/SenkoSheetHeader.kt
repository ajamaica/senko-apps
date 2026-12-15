package com.usesenko.app.ui.components

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ProvideTextStyle
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.usesenko.app.ui.theme.SenkoSpace

/**
 * The media editors' sheet header (Photos and Videos): a [leading] action at the start, the [title] centred, a
 * [trailing] action at the end (✕ · title · Create, or title · Done), at least 56 tall. The title keeps 96 clear on
 * each side so it never runs under an action, in `titleMedium` (its type before Style 1.0). iOS twin: the sheets'
 * toolbar with cancellation and confirmation actions.
 */
@Composable
fun SenkoSheetHeader(title: @Composable () -> Unit, leading: @Composable () -> Unit = {}, trailing: @Composable () -> Unit = {},
                     modifier: Modifier = Modifier) {
    Box(modifier.fillMaxWidth().heightIn(min = SheetHeaderMinHeight).padding(horizontal = SenkoSpace.s8), contentAlignment = Alignment.Center) {
        Box(Modifier.align(Alignment.CenterStart)) { leading() }
        Box(Modifier.padding(horizontal = SheetHeaderTitleInset).testTag("senko-sheet-title")) {
            ProvideTextStyle(MaterialTheme.typography.titleMedium.copy(textAlign = TextAlign.Center)) { title() }
        }
        Box(Modifier.align(Alignment.CenterEnd)) { trailing() }
    }
}

/** A section's label inside a media sheet or panel ("Format"): `titleSmall` in `secondary`, 12 above and 2 below. */
@Composable
fun SenkoSectionLabel(text: String, modifier: Modifier = Modifier) {
    Text(text, modifier.padding(top = SenkoSpace.s12, bottom = SenkoSpace.s2), style = MaterialTheme.typography.titleSmall,
        color = MaterialTheme.colorScheme.onSurfaceVariant)
}

/** A note under a sheet's or panel's field ("1920 × 1080"): `bodySmall` in `secondary`. */
@Composable
fun SenkoFootnote(text: String, modifier: Modifier = Modifier) {
    Text(text, modifier, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
}

private val SheetHeaderMinHeight = 56.dp
private val SheetHeaderTitleInset = 96.dp
