package com.usesenko.app.office.sheets

import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.foundation.layout.padding
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoType

/**
 * A Sheets field's refusal under its [com.usesenko.app.ui.components.SenkoField] (`caption`, `error`), as the field's
 * help line looks, tagged [tag] so the UI tests find the message, and read out politely when it appears.
 */
@Composable
internal fun SheetsFieldError(text: String, tag: String) {
    Text(text, color = MaterialTheme.colorScheme.error, style = SenkoType.caption,
        modifier = Modifier.padding(top = SenkoSpace.s8).testTag(tag).semantics { liveRegion = LiveRegionMode.Polite })
}
