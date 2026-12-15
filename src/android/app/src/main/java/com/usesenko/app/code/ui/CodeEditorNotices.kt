package com.usesenko.app.code.ui

import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.HelpOutline
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material.icons.outlined.History
import androidx.compose.material.icons.outlined.Lock
import androidx.compose.material.icons.outlined.Refresh
import androidx.compose.material.icons.outlined.Save
import androidx.compose.material.icons.outlined.WarningAmber
import androidx.compose.material3.Icon
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import com.usesenko.app.R
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoEmptyState
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.components.SenkoBannerAction
import com.usesenko.app.ui.components.SenkoBanner

/**
 * What the editor tells the person about the open file. The cases carry what the sentence is made from, not the
 * sentence: the composables below turn them into strings (iOS keeps the localized sentence in the case). iOS twin:
 * Code/UI/CodeEditorNotices.swift.
 */
sealed interface CodeNotice {
    /** The engine opened the file read-only, for [reason]. */
    data class ReadOnly(val reason: Reason) : CodeNotice

    /** Not text: no editor, an empty state instead. */
    data object Binary : CodeNotice

    /** The file changed on disk while the buffer had unsaved edits: Reload or Keep mine. */
    data object DiskChanged : CodeNotice

    /** The last save failed; the edits are kept in the buffer. The sentence names the tab's file as it is now. */
    data object SaveFailed : CodeNotice

    /**
     * The file was deleted outside the app while the tab had unsaved edits: they stay here, and Save again writes the
     * file again.
     */
    data object DeletedOnDisk : CodeNotice

    /**
     * Unsaved edits from last time (a recovery copy; the app went away before they could be saved) wait for an answer:
     * Keep mine puts them in the buffer to be saved, Discard drops the copy. The tab takes no typing until then, so
     * nothing removes the copy before the person answers.
     */
    data object Recovered : CodeNotice

    /**
     * The save wrote nothing: a folder on the way to the file (or the file) is a link now (engine `linkInPath`). The text
     * stays in the buffer, unsaved; Try again saves through the folders as they are then.
     */
    data object LinkInPath : CodeNotice

    enum class Reason { TOO_LARGE, LONG_LINE, OTHER }

    /** The test tag, the same id iOS uses. */
    val tag: String
        get() = when (this) {
            is ReadOnly -> "code.editor.readOnly"
            Binary -> "code.editor.binary"
            DiskChanged -> "code.editor.diskChanged"
            SaveFailed -> "code.editor.saveFailed"
            DeletedOnDisk -> "code.editor.deletedOnDisk"
            Recovered -> "code.editor.recovered"
            LinkInPath -> "code.editor.linkInPath"
        }

    companion object {
        /** The engine's read-only reason code (`readOnlyReason`, senko_code.h SE_OPEN_FILE) as a case. */
        fun readOnly(engineReason: String?): ReadOnly = ReadOnly(
            when (engineReason) {
                "tooLarge" -> Reason.TOO_LARGE
                "longLine" -> Reason.LONG_LINE
                else -> Reason.OTHER
            },
        )
    }
}

/** Code's banner sentences wrap to this many lines, the actions under them. */
private const val BANNER_LINES = 3

/** The sentence for a read-only reason. */
@Composable
internal fun readOnlySentence(reason: CodeNotice.Reason): String = stringResource(
    when (reason) {
        CodeNotice.Reason.TOO_LARGE -> R.string.code_editor_read_only_large
        CodeNotice.Reason.LONG_LINE -> R.string.code_editor_read_only_long_line
        CodeNotice.Reason.OTHER -> R.string.code_editor_read_only
    },
)

/**
 * The banner over the editor for a read-only file, a file changed on disk (Reload / Keep mine), a failed save or a file
 * deleted on disk (Save again), recovered edits (Keep mine / Discard), in the shared [com.usesenko.app.ui.components.SenkoBanner]. Nothing for a binary file (it has [CodeBinaryNotice] instead of the editor).
 */
@Composable
// style: exception (Style composition: composes SenkoBanner and its actions per notice; draws no control look of its own)
fun CodeEditorBanner(notice: CodeNotice, fileName: String, onReload: () -> Unit, onKeepMine: () -> Unit, onRetry: () -> Unit = {}) {
    when (notice) {
        is CodeNotice.ReadOnly -> SenkoBanner(readOnlySentence(notice.reason), { Icon(Icons.Outlined.Lock, null, Modifier.size(SenkoIconSize.control)) },
            tag = notice.tag, wrapLines = BANNER_LINES) {}
        CodeNotice.DiskChanged -> SenkoBanner(stringResource(R.string.code_editor_changed_on_disk, fileName),
            { Icon(Icons.Outlined.Refresh, null, Modifier.size(SenkoIconSize.control)) }, tag = notice.tag, wrapLines = BANNER_LINES) {
            SenkoBannerAction(stringResource(R.string.code_editor_reload), Icons.Outlined.Refresh, enabled = true,
                tag = "code.editor.reload", onClick = onReload)
            SenkoBannerAction(stringResource(R.string.code_editor_keep_mine), Icons.Outlined.Check, enabled = true,
                tag = "code.editor.keepMine", onClick = onKeepMine)
        }
        CodeNotice.SaveFailed -> SenkoBanner(stringResource(R.string.code_editor_save_failed, fileName),
            { Icon(Icons.Outlined.WarningAmber, null, Modifier.size(SenkoIconSize.control)) }, tag = notice.tag, wrapLines = BANNER_LINES) {
            SenkoBannerAction(stringResource(R.string.code_try_again), Icons.Outlined.Refresh, enabled = true,
                tag = "code.editor.retry", onClick = onRetry)
        }
        CodeNotice.LinkInPath -> SenkoBanner(stringResource(R.string.code_editor_link_in_path, fileName),
            { Icon(Icons.Outlined.WarningAmber, null, Modifier.size(SenkoIconSize.control)) }, tag = notice.tag, wrapLines = BANNER_LINES) {
            SenkoBannerAction(stringResource(R.string.code_try_again), Icons.Outlined.Refresh, enabled = true,
                tag = "code.editor.retrySave", onClick = onRetry)
        }
        CodeNotice.Recovered -> SenkoBanner(stringResource(R.string.code_editor_recovered, fileName),
            { Icon(Icons.Outlined.History, null, Modifier.size(SenkoIconSize.control)) }, tag = notice.tag, wrapLines = BANNER_LINES) {
            SenkoBannerAction(stringResource(R.string.code_editor_keep_mine), Icons.Outlined.Check, enabled = true,
                tag = "code.editor.recovered.keep", onClick = onKeepMine)
            SenkoBannerAction(stringResource(R.string.code_editor_discard), Icons.Outlined.Delete, enabled = true,
                tag = "code.editor.recovered.discard", onClick = onReload)
        }
        CodeNotice.DeletedOnDisk -> SenkoBanner(stringResource(R.string.code_editor_deleted_on_disk, fileName),
            { Icon(Icons.Outlined.Delete, null, Modifier.size(SenkoIconSize.control)) }, tag = notice.tag, wrapLines = BANNER_LINES) {
            SenkoBannerAction(stringResource(R.string.code_editor_save_again), Icons.Outlined.Save, enabled = true,
                tag = "code.editor.saveAgain", onClick = onKeepMine)
        }
        CodeNotice.Binary -> Unit
    }
}

/** A binary file: no editor, the shared empty state with Close tab. */
@Composable
fun CodeBinaryNotice(onClose: () -> Unit, modifier: Modifier = Modifier) {
    SenkoEmptyState(stringResource(R.string.code_editor_binary_title), stringResource(R.string.code_editor_binary_message),
        Icons.AutoMirrored.Outlined.HelpOutline, modifier.testTag(CodeNotice.Binary.tag)) {
        SenkoActionButton(stringResource(R.string.code_editor_close_tab), Icons.Outlined.Close, onClose, kind = SenkoActionKind.Secondary,
            modifier = Modifier.testTag("code.editor.binary.close"))
    }
}
