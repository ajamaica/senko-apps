package com.usesenko.app.ui.components

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTagsAsResourceId
import androidx.compose.ui.unit.dp
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoType

/**
 * Senko Style 1.0 task sheet: a full-height sheet (radius 28) with a leading title and the ✕ circle, the body on the paper,
 * and an optional pinned [footer] action above the keyboard (no footer, no space). The title is a heading.
 * [fitsContent] makes the sheet only as tall as its body and footer need (a short form); the sheet still rises over the
 * keyboard, as every Material sheet does.
 */
@OptIn(ExperimentalMaterial3Api::class, androidx.compose.ui.ExperimentalComposeUiApi::class)
@Composable
fun SenkoSheetScaffold(
    title: String,
    closeTag: String,
    onDismiss: () -> Unit,
    footer: (@Composable () -> Unit)? = null,
    fitsContent: Boolean = false,
    content: @Composable ColumnScope.() -> Unit,
) {
    ModalBottomSheet(
        onDismissRequest = onDismiss, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        shape = RoundedCornerShape(topStart = SenkoRadius.sheet, topEnd = SenkoRadius.sheet),
        containerColor = MaterialTheme.colorScheme.background,
    ) {
        // A sheet is a window of its own: its test tags are resource ids there too.
        Column(
            (if (fitsContent) Modifier.fillMaxWidth() else Modifier.fillMaxSize()).imePadding()
                .semantics { testTagsAsResourceId = true },
        ) {
            Row(Modifier.fillMaxWidth().padding(start = SenkoSpace.s20, end = SenkoSpace.s8), verticalAlignment = Alignment.CenterVertically) {
                Text(title, Modifier.weight(1f).semantics { heading() }, style = SenkoType.title, color = MaterialTheme.colorScheme.onSurface)
                SenkoCloseButton(onDismiss, Modifier.testTag(closeTag))
            }
            Column(
                Modifier.weight(1f, fill = !fitsContent).fillMaxWidth().verticalScroll(rememberScrollState())
                    .padding(horizontal = SenkoSpace.s20, vertical = SenkoSpace.s8)
                    .align(Alignment.CenterHorizontally).widthIn(max = SenkoSheetContentMaxWidth),
                verticalArrangement = Arrangement.spacedBy(SenkoSpace.s16), content = content,
            )
            if (footer != null) {
                Column(Modifier.fillMaxWidth().padding(horizontal = SenkoSpace.s20, vertical = SenkoSpace.s12)) { footer() }
            }
        }
    }
}

/** The widest a sheet's body grows on a tablet. */
private val SenkoSheetContentMaxWidth = 640.dp
