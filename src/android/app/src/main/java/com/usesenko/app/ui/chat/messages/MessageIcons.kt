package com.usesenko.app.ui.chat.messages

import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.Article
import androidx.compose.material.icons.automirrored.filled.InsertDriveFile
import androidx.compose.material.icons.automirrored.filled.NoteAdd
import androidx.compose.material.icons.filled.AudioFile
import androidx.compose.material.icons.filled.Cancel
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.CloseFullscreen
import androidx.compose.material.icons.filled.ContentCopy
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Description
import androidx.compose.material.icons.filled.Edit
import androidx.compose.material.icons.filled.Error
import androidx.compose.material.icons.filled.FolderZip
import androidx.compose.material.icons.filled.Info
import androidx.compose.material.icons.filled.Lightbulb
import androidx.compose.material.icons.filled.PictureAsPdf
import androidx.compose.material.icons.filled.Psychology
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Schedule
import androidx.compose.material.icons.filled.Terminal
import androidx.compose.material.icons.filled.VideoFile
import androidx.compose.material.icons.outlined.Public
import androidx.compose.ui.graphics.vector.ImageVector
import com.usesenko.app.R

/** The Material glyphs and labels behind the message views' enums. */
internal object MessageIcons {

    fun sheetStatus(glyph: ToolStatusLook.SheetGlyph): ImageVector = when (glyph) {
        ToolStatusLook.SheetGlyph.CHECK_CIRCLE -> Icons.Default.CheckCircle
        ToolStatusLook.SheetGlyph.ERROR -> Icons.Default.Error
        ToolStatusLook.SheetGlyph.CANCEL -> Icons.Default.Cancel
        ToolStatusLook.SheetGlyph.CLOCK -> Icons.Default.Schedule
    }

    fun sheetAction(kind: ToolSheetAction.Kind): ImageVector = when (kind) {
        ToolSheetAction.Kind.TERMINAL -> Icons.Default.Terminal
        ToolSheetAction.Kind.BROWSER -> Icons.Outlined.Public
        ToolSheetAction.Kind.COPY -> Icons.Default.ContentCopy
    }

    fun sheetActionLabel(kind: ToolSheetAction.Kind): Int = when (kind) {
        ToolSheetAction.Kind.TERMINAL -> R.string.chat_tool_open_in_terminal
        ToolSheetAction.Kind.BROWSER -> R.string.chat_tool_open_in_session_browser
        ToolSheetAction.Kind.COPY -> R.string.common_copy
    }

    fun editor(glyph: ToolSheetBody.EditorGlyph): ImageVector = when (glyph) {
        ToolSheetBody.EditorGlyph.READ -> Icons.Default.Description
        ToolSheetBody.EditorGlyph.WRITE -> Icons.AutoMirrored.Filled.NoteAdd
        ToolSheetBody.EditorGlyph.MEMORY -> Icons.Default.Psychology
    }

    fun file(glyph: FileGlyph): ImageVector = when (glyph) {
        FileGlyph.PDF -> Icons.Default.PictureAsPdf
        FileGlyph.DOCUMENT -> Icons.AutoMirrored.Filled.Article
        FileGlyph.VIDEO -> Icons.Default.VideoFile
        FileGlyph.AUDIO -> Icons.Default.AudioFile
        FileGlyph.ARCHIVE -> Icons.Default.FolderZip
        FileGlyph.OTHER -> Icons.AutoMirrored.Filled.InsertDriveFile
    }

    fun notice(glyph: InfoDivider.Glyph): ImageVector = when (glyph) {
        InfoDivider.Glyph.COMPACT -> Icons.Default.CloseFullscreen
        InfoDivider.Glyph.MEMORY -> Icons.Default.Psychology
        InfoDivider.Glyph.THINKING -> Icons.Default.Lightbulb
        InfoDivider.Glyph.INFO -> Icons.Default.Info
    }

    /** Label and leading glyph of a long-press menu entry. */
    fun menuLabel(item: MessageMenuItem): Int = when (item) {
        MessageMenuItem.COPY -> R.string.chat_longpress_copy
        MessageMenuItem.RETRY -> R.string.chat_longpress_retry
        MessageMenuItem.EDIT -> R.string.chat_longpress_edit
        MessageMenuItem.DELETE_FROM_HERE -> R.string.chat_longpress_delete_from_here
        MessageMenuItem.RERUN_FROM_HERE -> R.string.tool_longpress_rerun_from_here
        MessageMenuItem.COPY_TOOL_DETAILS -> R.string.tool_longpress_copy_details
    }

    fun menuIcon(item: MessageMenuItem): ImageVector = when (item) {
        MessageMenuItem.COPY, MessageMenuItem.COPY_TOOL_DETAILS -> Icons.Default.ContentCopy
        MessageMenuItem.RETRY, MessageMenuItem.RERUN_FROM_HERE -> Icons.Default.Refresh
        MessageMenuItem.EDIT -> Icons.Default.Edit
        MessageMenuItem.DELETE_FROM_HERE -> Icons.Default.Delete
    }

    /** Only "Delete from here" is destructive and drawn in the error colour. */
    fun menuIsDestructive(item: MessageMenuItem): Boolean = item == MessageMenuItem.DELETE_FROM_HERE
}
