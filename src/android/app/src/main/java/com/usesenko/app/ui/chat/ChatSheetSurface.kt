package com.usesenko.app.ui.chat

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material3.BottomSheetDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.ui.theme.ChatColors
import com.usesenko.app.ui.theme.SenkoType

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun StandardChatSheet(
    title: String,
    onDismiss: () -> Unit,
    leadingAction: (@Composable () -> Unit)? = null,
    heightFraction: Float = 0.9f,
    showHeader: Boolean = true,
    content: @Composable () -> Unit,
) {
    val fraction = if (heightFraction.isFinite()) heightFraction.coerceIn(0.1f, 1f) else 0.9f
    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = ChatColors.background,
        contentColor = ChatColors.primaryText,
        contentWindowInsets = { WindowInsets.safeDrawing },
        dragHandle = { BottomSheetDefaults.DragHandle(color = ChatColors.secondaryText) },
        modifier = Modifier.fillMaxHeight(fraction),
    ) {
        Column(modifier = Modifier.fillMaxWidth()) {
            if (showHeader) {
                StandardChatSheetHeader(title, onDismiss, leadingAction)
                HorizontalDivider(color = ChatColors.separator)
            }
            content()
        }
    }
}

@Composable
fun StandardChatSheetHeader(title: String, onDismiss: () -> Unit, leadingAction: (@Composable () -> Unit)? = null) {
    Column(modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(title, style = SenkoType.title, color = ChatColors.primaryText,
                modifier = Modifier.weight(1f).padding(vertical = 8.dp).semantics { heading() })
            com.usesenko.app.ui.components.SenkoCloseButton(onClick = onDismiss, description = stringResource(R.string.standard_sheet_close))
        }
        // Give translated actions their own row instead of competing with the title.
        if (leadingAction != null) leadingAction()
    }
}
