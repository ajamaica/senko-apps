package com.usesenko.app.ui.chat.blocks

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Surface
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.usesenko.app.ui.components.LocalSenkoPassingNotes
import com.usesenko.app.ui.components.SenkoPassingNoteHost
import com.usesenko.app.ui.components.rememberSenkoPassingNoteState
import com.usesenko.app.ui.components.senkoCard
import com.usesenko.app.ui.theme.SenkoSpace

/**
 * Card chrome shared by rich blocks: fixed-height body with a transparent tap target on top
 * (the body never sees the touch, so vertical drags keep scrolling the chat), optional 28dp footer.
 */
@Composable
fun RichCard(
    openLabel: String,
    bodyHeight: Dp,
    onOpen: () -> Unit,
    modifier: Modifier = Modifier,
    footer: (@Composable RowScope.() -> Unit)? = null,
    body: @Composable BoxScope.() -> Unit,
) {
    Column(modifier.fillMaxWidth().padding(bottom = 8.dp).senkoCard()) {
        Box(Modifier.fillMaxWidth().height(bodyHeight)) {
            body()
            Box(
                Modifier.matchParentSize()
                    .semantics { contentDescription = openLabel; role = Role.Button }
                    .clickable(onClickLabel = openLabel, onClick = onOpen),
            )
        }
        if (footer != null) {
            Row(
                Modifier.fillMaxWidth().height(28.dp).clickable(onClickLabel = openLabel, onClick = onOpen)
                    .padding(horizontal = 10.dp),
                verticalAlignment = Alignment.CenterVertically,
                content = footer,
            )
        }
    }
}

/**
 * Full-screen dialog for an opened card. Keep card state in the caller's composition. The dialog is its own window
 * over the chat, so it hosts its own passing notes: content inside it reads [LocalSenkoPassingNotes] and its notes
 * show above the dialog, not under it.
 */
@Composable
// style: exception (System alerts, menus and lists: the platform's full-screen dialog window, as iOS fullScreenCover)
fun RichFullScreenDialog(onDismiss: () -> Unit, content: @Composable ColumnScope.() -> Unit) {
    Dialog(onDismissRequest = onDismiss, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        val notes = rememberSenkoPassingNoteState()
        CompositionLocalProvider(LocalSenkoPassingNotes provides notes) {
            Surface(Modifier.fillMaxSize()) {
                Box(Modifier.fillMaxSize()) {
                    Column(Modifier.fillMaxSize(), content = content)
                    SenkoPassingNoteHost(notes, Modifier.align(Alignment.BottomCenter).navigationBarsPadding().padding(bottom = SenkoSpace.s24))
                }
            }
        }
    }
}
